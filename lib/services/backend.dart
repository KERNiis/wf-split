import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../models/models.dart';
import '../models/settings.dart';
import 'paths.dart';
import 'warp_generator.dart';

class BypassBackend {
  BypassBackend({required this.onLog});

  final void Function(String level, String message) onLog;

  String? _cachedZapretDir;
  final Set<String> _openedUrls = {};
  Timer? _watchdogTimer;
  DateTime? _sessionStart;
  BypassMode _watchdogMode = BypassMode.relaysAndChat;
  bool _watchdogBusy = false;

  void _info(String msg) => onLog('INFO', msg);
  void _ok(String msg) => onLog('OK', msg);
  void _warn(String msg) => onLog('WARN', msg);
  void _err(String msg) => onLog('ERR', msg);

  Future<ProcessResult> _runPs(String script, {int timeoutSec = 25}) async {
    final full = '[Console]::OutputEncoding=[Text.Encoding]::UTF8;'
        '\$ErrorActionPreference="Continue";'
        '$script';
    return Process.run(
      'powershell.exe',
      ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', full],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    ).timeout(
      Duration(seconds: timeoutSec),
      onTimeout: () => ProcessResult(0, -1, '', 'timeout'),
    );
  }

  Future<void> openUrl(String url, {bool oncePerSession = false}) async {
    if (oncePerSession && _openedUrls.contains(url)) return;
    _openedUrls.add(url);
    await Process.start(
      'cmd.exe',
      ['/c', 'start', '', url],
      runInShell: false,
      mode: ProcessStartMode.detached,
    );
  }

  Future<void> openFolder(String path) async {
    final dir = Directory(path);
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    await Process.start(
      'explorer.exe',
      [path],
      mode: ProcessStartMode.detached,
    );
  }

  Future<String> _findZapretDir({bool refresh = false}) async {
    if (!refresh &&
        _cachedZapretDir != null &&
        (_cachedZapretDir!.isEmpty || Directory(_cachedZapretDir!).existsSync())) {
      return _cachedZapretDir!;
    }
    final res = await _runPs(r'''
$zSvc = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
if ($zSvc) {
  try {
    $img = (Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\zapret' -Name 'ImagePath' -ErrorAction Stop).ImagePath
    if ($img -match '"?([A-Za-z]:\\[^"]+?\\bin\\winws2?\.exe)') {
      $cand = Split-Path -Parent (Split-Path -Parent $Matches[1])
      if (Test-Path -LiteralPath $cand) { Write-Output $cand; exit 0 }
    }
  } catch {}
}
$zp = Get-Process -Name 'winws2','winws' -ErrorAction SilentlyContinue | Where-Object { $_.Path } | Select-Object -First 1
if ($zp) {
  $cand = Split-Path -Parent (Split-Path -Parent $zp.Path)
  if (Test-Path -LiteralPath $cand) { Write-Output $cand; exit 0 }
}
foreach ($root in @("$env:USERPROFILE\Documents","$env:USERPROFILE\Desktop","$env:USERPROFILE\Downloads",'C:\')) {
  if (-not (Test-Path -LiteralPath $root)) { continue }
  $hit = Get-ChildItem -LiteralPath $root -Directory -Filter '*zapret*' -ErrorAction SilentlyContinue |
    Where-Object { (Test-Path (Join-Path $_.FullName 'bin\winws2.exe')) -or (Test-Path (Join-Path $_.FullName 'bin\winws.exe')) } |
    Select-Object -First 1
  if ($hit) { Write-Output $hit.FullName; exit 0 }
}
''');
    final found = (res.stdout as String).trim().split(RegExp(r'\r?\n')).first.trim();
    _cachedZapretDir = found;
    return found;
  }

  Future<String?> _querySteamPath() async {
    try {
      final res = await _runPs(
        r"(Get-ItemProperty -Path 'HKCU:\Software\Valve\Steam' -Name SteamPath -ErrorAction SilentlyContinue).SteamPath",
        timeoutSec: 5,
      );
      final p = '${res.stdout}'.trim();
      return p.isEmpty ? null : p;
    } catch (_) {
      return null;
    }
  }

  Future<AppSnapshot> loadSnapshot({bool pingConfigs = false}) async {
    final awgDir = AppPaths.findAmneziaWgDir();
    final awgExe = awgDir.isNotEmpty
        ? '$awgDir\\amneziawg.exe'
        : r'C:\Program Files\AmneziaWG\amneziawg.exe';
    final awgCli = awgDir.isNotEmpty
        ? '$awgDir\\awg.exe'
        : r'C:\Program Files\AmneziaWG\awg.exe';
    final awgInstalled = File(awgExe).existsSync();

    final zapretDir = await _findZapretDir(refresh: true);
    final sysFuture = _querySystemState(awgCli: awgCli, zapretDir: zapretDir);
    final warpFuture = _queryWarpFullStatus();
    final sys = await sysFuture;
    final warp = await warpFuture;

    final wfRunning = sys['wfRunning'] == true;
    final wfProcPath = sys['wfPath'] as String? ?? '';
    final steamPath = await _querySteamPath();
    final wfPaths = AppPaths.findWarframeExecutables(
      runningExePath: wfProcPath,
      steamPath: steamPath,
    );

    final livePorts = ((sys['udpPorts'] as List?) ?? const [])
        .map((e) => int.tryParse('$e') ?? 0)
        .where((p) => p >= 1024 && p <= 65535)
        .toList();
    final nat = _readNatReport(livePorts);

    final st = _loadState();
    final tunnelRunning = sys['splitRunning'] == true;
    final routes = ((sys['splitRoutes'] as List?) ?? const [])
        .map((e) => '$e')
        .where((s) => s.isNotEmpty)
        .toList();
    final otherTunnels = ((sys['otherTunnels'] as List?) ?? const [])
        .map((e) => '$e')
        .where((s) => s.isNotEmpty)
        .toList();

    var hsText = '-';
    var hsAge = -1;
    var rx = 0;
    var tx = 0;
    if (tunnelRunning && File(awgCli).existsSync()) {
      final t = await _readAwgTelemetry(awgCli);
      hsText = t.hsText;
      hsAge = t.hsAge;
      rx = t.rx;
      tx = t.tx;
    }

    final tunnel = TunnelStatus(
      running: tunnelRunning,
      configName: (st['ConfigName'] as String?) ?? '',
      mode: (st['Mode'] as String?) ?? '',
      routes: routes,
      handshakeText: hsText,
      handshakeAgeSec: hsAge,
      rxBytes: rx,
      txBytes: tx,
      otherTunnels: otherTunnels,
    );

    final zapret = _buildZapretHealth(
      zapretDir: zapretDir,
      running: sys['zapretRunning'] == true,
      pids: ((sys['zapretPids'] as List?) ?? const [])
          .map((e) => int.tryParse('$e') ?? 0)
          .where((p) => p > 0)
          .toList(),
      svcPathOk: sys['zapretSvcPathOk'] != false,
    );

    final configs = await listConfigs(skipPing: !pingConfigs);
    final vaultCount = _countConfFiles(AppPaths.vaultDir);
    final localConfigsCount = _countConfFiles(AppPaths.localConfigsDir);

    return AppSnapshot(
      awgInstalled: awgInstalled,
      awgDir: awgDir,
      awgExe: awgExe,
      awgCli: awgCli,
      warpFullConnected: warp.connected,
      warpStatusText: warp.text,
      warframeRunning: wfRunning,
      warframeExe: wfPaths.exe,
      launcherExe: wfPaths.launcher,
      firewallRuleCount: (sys['fwCount'] as int?) ?? 0,
      vaultCount: vaultCount,
      localConfigsCount: localConfigsCount,
      hasIpv6DefaultRoute: sys['hasIpv6'] == true,
      tunnel: tunnel,
      zapret: zapret,
      nat: nat,
      configs: configs,
    );
  }

  Future<Map<String, dynamic>> _querySystemState({
    required String awgCli,
    required String zapretDir,
  }) async {
    final res = await _runPs(r'''
$wf = Get-Process -Name 'Warframe.x64' -ErrorAction SilentlyContinue | Select-Object -First 1
$wfPath = if ($wf -and $wf.Path) { $wf.Path } else { '' }
$udpPorts = @()
if ($wf) {
  $udpPorts = @(Get-NetUDPEndpoint -OwningProcess $wf.Id -ErrorAction SilentlyContinue |
    Where-Object { $_.LocalPort -ge 1024 -and $_.LocalPort -le 65535 } |
    Select-Object -ExpandProperty LocalPort -Unique | Sort-Object)
}
$splitSvc = Get-Service -Name 'AmneziaWGTunnel$wf_split' -ErrorAction SilentlyContinue
$splitRunning = [bool]($splitSvc -and $splitSvc.Status -eq 'Running')
$splitRoutes = @()
if ($splitRunning) {
  $splitRoutes = @(Get-NetRoute -InterfaceAlias 'wf_split' -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.DestinationPrefix -ne '255.255.255.255/32' -and $_.DestinationPrefix -notmatch '^224\.' } |
    Select-Object -ExpandProperty DestinationPrefix)
}
$others = @(Get-Service -Name 'AmneziaWGTunnel$*' -ErrorAction SilentlyContinue |
  Where-Object { $_.Name -ne 'AmneziaWGTunnel$wf_split' -and $_.Status -eq 'Running' } |
  ForEach-Object { $_.Name -replace '^AmneziaWGTunnel\$', '' })
$zProc = @(Get-Process -Name 'winws2','winws' -ErrorAction SilentlyContinue)
$zPids = @($zProc | Select-Object -ExpandProperty Id)
$zSvcPathOk = $true
$zSvc = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
if ($zSvc) {
  try {
    $img = (Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\zapret' -Name 'ImagePath' -ErrorAction Stop).ImagePath
    if ($img -match '1024-65535' -or ($img -match '4951-4954' -and $img -notmatch '4996')) {
      $zSvcPathOk = $false
    }
  } catch {}
}
$fwCount = 0
try { $fwCount = @(Get-NetFirewallRule -Name 'WarframeBypass_*' -ErrorAction Stop).Count } catch {}
$hasIpv6 = (@(Get-NetRoute -AddressFamily IPv6 -DestinationPrefix '::/0' -ErrorAction SilentlyContinue).Count -gt 0)
@{
  wfRunning      = [bool]$wf
  wfPath         = $wfPath
  udpPorts       = $udpPorts
  splitRunning   = $splitRunning
  splitRoutes    = $splitRoutes
  otherTunnels   = $others
  zapretRunning  = ($zProc.Count -gt 0)
  zapretPids     = $zPids
  zapretSvcPathOk = $zSvcPathOk
  fwCount        = $fwCount
  hasIpv6        = $hasIpv6
} | ConvertTo-Json -Compress -Depth 3
''');
    final out = (res.stdout as String).trim();
    if (out.isEmpty) return <String, dynamic>{};
    try {
      final line = out.split(RegExp(r'\r?\n')).lastWhere(
            (l) => l.trim().startsWith('{'),
            orElse: () => '{}',
          );
      return jsonDecode(line) as Map<String, dynamic>;
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  Future<({bool connected, String text})> _queryWarpFullStatus() async {
    if (!File(AppPaths.warpCli).existsSync()) {
      return (connected: false, text: 'не установлен');
    }
    try {
      final res = await Process.run(
        AppPaths.warpCli,
        ['status'],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(const Duration(seconds: 4));
      final txt = (res.stdout as String).replaceAll(RegExp(r'\s+'), ' ').trim();
      final connected = RegExp(r'\bConnected\b').hasMatch(txt) &&
          !RegExp(r'\bDisconnected\b').hasMatch(txt);
      return (connected: connected, text: txt.isEmpty ? 'OFF' : txt);
    } catch (_) {
      return (connected: false, text: 'OFF');
    }
  }

  Future<({String hsText, int hsAge, int rx, int tx})> _readAwgTelemetry(
    String awgCli,
  ) async {
    var hsText = 'нет';
    var hsAge = -1;
    var rx = 0;
    var tx = 0;
    try {
      final hs = await Process.run(
        awgCli,
        ['show', AppConstants.tunnelName, 'latest-handshakes'],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(const Duration(seconds: 3));
      final m = RegExp(r'\s(\d+)\s*$').firstMatch('${hs.stdout}');
      if (m != null) {
        final epoch = int.tryParse(m.group(1)!) ?? 0;
        if (epoch > 0) {
          final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
          hsAge = max(0, now - epoch);
          hsText = hsAge < 60
              ? '${hsAge}s назад'
              : '${hsAge ~/ 60}m ${hsAge % 60}s назад';
        }
      }
      final tr = await Process.run(
        awgCli,
        ['show', AppConstants.tunnelName, 'transfer'],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(const Duration(seconds: 3));
      final tm = RegExp(r'\s(\d+)\s+(\d+)\s*$').firstMatch('${tr.stdout}');
      if (tm != null) {
        rx = int.tryParse(tm.group(1)!) ?? 0;
        tx = int.tryParse(tm.group(2)!) ?? 0;
      }
    } catch (_) {}
    return (hsText: hsText, hsAge: hsAge, rx: rx, tx: tx);
  }

  ZapretHealth _buildZapretHealth({
    required String zapretDir,
    required bool running,
    required List<int> pids,
    required bool svcPathOk,
  }) {
    if (zapretDir.isEmpty || !Directory(zapretDir).existsSync()) {
      return ZapretHealth.missing();
    }
    final isV2 = File('$zapretDir\\bin\\winws2.exe').existsSync();
    var gfOk = !isV2;
    final gfFile = File('$zapretDir\\utils\\game_filter.enabled');
    if (isV2 && gfFile.existsSync()) {
      final gf = gfFile.readAsStringSync();
      gfOk = gf.contains('mode=disabled') ||
          (gf.contains('4949') &&
              gf.contains('4996') &&
              gf.contains('6694') &&
              gf.contains('6711'));
    }

    var ipsetStatus = 'MISSING';
    final ipsetFile = File('$zapretDir\\lists\\ipset-all.txt');
    if (ipsetFile.existsSync()) {
      final lines = ipsetFile
          .readAsLinesSync()
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      if (lines.isEmpty) {
        ipsetStatus = 'ANY';
      } else if (lines.contains('203.0.113.113/32')) {
        ipsetStatus = 'NONE';
      } else {
        ipsetStatus = 'LOADED (${lines.length})';
      }
    }

    var hasBackup = false;
    var latestBackup = '';
    final bDir = Directory(AppPaths.backupDir);
    if (bDir.existsSync()) {
      final dirs = bDir
          .listSync()
          .whereType<Directory>()
          .map((d) => d.path.split('\\').last)
          .toList()
        ..sort();
      if (dirs.isNotEmpty) {
        hasBackup = true;
        latestBackup = dirs.first;
      }
    }

    return ZapretHealth(
      installed: true,
      dir: zapretDir,
      running: running,
      isV2: isV2,
      gameFilterOk: gfOk,
      servicePathOk: svcPathOk,
      ipsetStatus: ipsetStatus,
      pids: pids,
      hasBackup: hasBackup,
      latestBackupName: latestBackup,
    );
  }

  List<int> _readLocalPortsFromLog() {
    final f = File(AppPaths.warframeLog);
    if (!f.existsSync()) return AppConstants.defaultUdpPorts;
    RandomAccessFile? raf;
    try {
      raf = f.openSync(mode: FileMode.read);
      final len = min(65536, raf.lengthSync());
      final bytes = raf.readSync(len);
      final head = utf8.decode(bytes, allowMalformed: true);
      final found = RegExp(r'Local binding:\s+localhost:(\d+)')
          .allMatches(head)
          .map((m) => int.tryParse(m.group(1)!) ?? 0)
          .where((p) => p >= 1024 && p <= 65535)
          .toSet()
          .toList()
        ..sort();
      if (found.isNotEmpty) return found;
    } catch (_) {
    } finally {
      raf?.closeSync();
    }
    return AppConstants.defaultUdpPorts;
  }

  NatReport _readNatReport(List<int> livePorts) {
    final localPorts = livePorts.isNotEmpty ? livePorts : _readLocalPortsFromLog();
    final f = File(AppPaths.warframeLog);
    if (!f.existsSync()) return NatReport.empty(localPorts);
    RandomAccessFile? raf;
    var tail = '';
    try {
      raf = f.openSync(mode: FileMode.read);
      final total = raf.lengthSync();
      final start = max(0, total - 524288);
      raf.setPositionSync(start);
      final bytes = raf.readSync(total - start);
      tail = utf8.decode(bytes, allowMalformed: true);
    } catch (_) {
      return NatReport.empty(localPorts);
    } finally {
      raf?.closeSync();
    }

    var publicIp = '';
    var serverPort = 0;
    var clientPort = 0;
    var serverBind = '';
    var clientBind = '';

    final sMatches =
        RegExp(r'NAT bound for server to (\d+\.\d+\.\d+\.\d+):(\d+)')
            .allMatches(tail)
            .toList();
    if (sMatches.isNotEmpty) {
      final last = sMatches.last;
      publicIp = last.group(1)!;
      serverPort = int.tryParse(last.group(2)!) ?? 0;
      serverBind = '$publicIp:$serverPort';
    }
    final cMatches =
        RegExp(r'NAT bound for client to (\d+\.\d+\.\d+\.\d+):(\d+)')
            .allMatches(tail)
            .toList();
    if (cMatches.isNotEmpty) {
      final last = cMatches.last;
      if (publicIp.isEmpty) publicIp = last.group(1)!;
      clientPort = int.tryParse(last.group(2)!) ?? 0;
      clientBind = '${last.group(1)!}:$clientPort';
    }

    final errors10054 = RegExp(r'ERROR 10054').allMatches(tail).length;
    final unacked =
        RegExp(r'Retransmitting unacked NAT bind').allMatches(tail).length;
    final strictNat =
        RegExp(r'Strict NAT|строгий NAT', caseSensitive: false).hasMatch(tail);

    var status = 'UNKNOWN';
    if (serverPort > 0 && clientPort > 0) {
      final okS = localPorts.contains(serverPort);
      final okC = localPorts.contains(clientPort);
      if (okS && okC && !strictNat) {
        status = 'OPEN';
      } else if (!okS || !okC) {
        status = 'SYMMETRIC';
      } else {
        status = 'STRICT';
      }
    }

    return NatReport(
      status: status,
      serverBind: serverBind,
      clientBind: clientBind,
      serverPort: serverPort,
      clientPort: clientPort,
      publicIp: publicIp,
      errors10054: errors10054,
      unackedBinds: unacked,
      strictNat: strictNat,
      localPorts: localPorts,
    );
  }

  int _countConfFiles(String dirPath) {
    final d = Directory(dirPath);
    if (!d.existsSync()) return 0;
    try {
      return d
          .listSync()
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.conf'))
          .length;
    } catch (_) {
      return 0;
    }
  }

  Map<String, dynamic> _loadState() {
    final f = File(AppPaths.stateFile);
    if (!f.existsSync()) return <String, dynamic>{};
    try {
      return jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  void _saveState(Map<String, dynamic> data) {
    final d = Directory(AppPaths.dataDir);
    if (!d.existsSync()) d.createSync(recursive: true);
    File(AppPaths.stateFile).writeAsStringSync(jsonEncode(data));
  }

  Future<void> _lockAdminAcl(String path) async {
    await Process.run(
      'icacls.exe',
      [path, '/inheritance:r', '/grant:r', '*S-1-5-18:(F)', '*S-1-5-32-544:(F)'],
    );
  }

  bool _isValidAwgConfig(File file) {
    try {
      final raw = file.readAsStringSync();
      return raw.contains('[Interface]') &&
          raw.contains('[Peer]') &&
          RegExp(r'^PrivateKey\s*=', multiLine: true).hasMatch(raw) &&
          RegExp(r'^Endpoint\s*=', multiLine: true).hasMatch(raw);
    } catch (_) {
      return false;
    }
  }

  Future<int> syncVault({bool quiet = false}) async {
    final vault = Directory(AppPaths.vaultDir);
    if (!vault.existsSync()) vault.createSync(recursive: true);
    await _lockAdminAcl(AppPaths.vaultDir);

    var imported = 0;
    for (final src in [AppPaths.localConfigsDir, AppPaths.downloadsDir]) {
      final d = Directory(src);
      if (!d.existsSync()) continue;
      for (final entity in d.listSync().whereType<File>()) {
        if (!entity.path.toLowerCase().endsWith('.conf')) continue;
        if (!_isValidAwgConfig(entity)) continue;
        final name = entity.path.split('\\').last;
        final dst = File('${AppPaths.vaultDir}\\$name');
        final shouldCopy = !dst.existsSync() ||
            entity
                .lastModifiedSync()
                .isAfter(dst.lastModifiedSync());
        if (shouldCopy) {
          entity.copySync(dst.path);
          await _lockAdminAcl(dst.path);
          imported++;
        }
      }
    }
    if (!quiet) {
      final total = _countConfFiles(AppPaths.vaultDir);
      if (imported > 0) {
        _ok('Vault обновлён: импортировано $imported (всего $total).');
      } else {
        _info('Vault: $total конфиг(ов).');
      }
    }
    return imported;
  }

  Future<List<AwgConfigInfo>> listConfigs({bool skipPing = false}) async {
    final sources = <(String path, String label)>[
      (AppPaths.localConfigsDir, 'configs'),
      (AppPaths.vaultDir, 'vault'),
      (AppPaths.downloadsDir, 'downloads'),
    ];
    final seen = <String>{};
    final rawInfos = <AwgConfigInfo>[];
    for (final s in sources) {
      final d = Directory(s.$1);
      if (!d.existsSync()) continue;
      List<File> files;
      try {
        files = d
            .listSync()
            .whereType<File>()
            .where((f) => f.path.toLowerCase().endsWith('.conf'))
            .toList();
      } catch (_) {
        continue;
      }
      for (final f in files) {
        if (f.path.toLowerCase() == AppPaths.splitConfPath.toLowerCase()) {
          continue;
        }
        final name = f.path.split('\\').last;
        if (!seen.add(name.toLowerCase())) continue;
        if (!_isValidAwgConfig(f)) continue;
        rawInfos.add(_parseConfigInfo(f, s.$2));
      }
    }

    List<AwgConfigInfo> out = rawInfos;
    if (!skipPing && rawInfos.isNotEmpty) {
      final hosts = rawInfos
          .map((c) => c.endpointHost)
          .where((h) => RegExp(r'^\d+\.\d+\.\d+\.\d+$').hasMatch(h))
          .toSet();
      final pingMap = <String, int>{};
      await Future.wait(
        hosts.map((ip) async {
          final ms = await _pingOnce(ip, timeoutMs: 700);
          if (ms != null) pingMap[ip] = ms;
        }),
      );
      out = rawInfos
          .map(
            (c) => AwgConfigInfo(
              name: c.name,
              path: c.path,
              source: c.source,
              endpoint: c.endpoint,
              endpointHost: c.endpointHost,
              pingMs: pingMap[c.endpointHost] ?? 9999,
              jc: c.jc,
              jmin: c.jmin,
              jmax: c.jmax,
              i1Label: c.i1Label,
              keepalive: c.keepalive,
              mtu: c.mtu,
              isAwg3: c.isAwg3,
              hasRangeKeepalive: c.hasRangeKeepalive,
              priority: c.priority,
            ),
          )
          .toList();
    }

    out.sort((a, b) {
      final p = a.priority.compareTo(b.priority);
      if (p != 0) return p;
      final r = (a.hasRangeKeepalive ? 1 : 0).compareTo(b.hasRangeKeepalive ? 1 : 0);
      if (r != 0) return r;
      final m = a.pingMs.compareTo(b.pingMs);
      if (m != 0) return m;
      return a.name.compareTo(b.name);
    });
    return out;
  }

  AwgConfigInfo _parseConfigInfo(File file, String source) {
    final name = file.path.split('\\').last;
    final raw = file.readAsStringSync();
    String grab(String key) {
      final m = RegExp('^$key\\s*=\\s*([^\\r\\n]+)',
              multiLine: true, caseSensitive: false)
          .firstMatch(raw);
      return m?.group(1)?.trim() ?? '-';
    }

    final ep = grab('Endpoint');
    final epHost = ep.contains(':') ? ep.split(':').first.trim() : '';
    final i1 = grab('I1');
    final hasI2 = RegExp(r'^I2\s*=', multiLine: true, caseSensitive: false)
        .hasMatch(raw);
    String i1Label;
    if (i1 == '-') {
      i1Label = 'нет';
    } else {
      final hm = RegExp(r'^<b 0x([0-9a-fA-F]+)>$').firstMatch(i1);
      if (hm != null) {
        final bytes = hm.group(1)!.length ~/ 2;
        i1Label = hasI2 ? '${bytes}B+I2' : '${bytes}B';
      } else {
        i1Label = '${i1.length}c';
      }
    }
    final ka = grab('PersistentKeepalive');
    final hasRangeKa = RegExp(r'^\d+\s*-\s*\d+$').hasMatch(ka);
    final isAwg3 = RegExp(
      r'^(ContentPaddingAddition|RekeyAfterTime|KeepaliveTimeout)\s*=',
      multiLine: true,
      caseSensitive: false,
    ).hasMatch(raw);
    final priority = name.startsWith('AWGWarp')
        ? 0
        : (name.toUpperCase().contains('WARP') ? 1 : 2);

    return AwgConfigInfo(
      name: name,
      path: file.path,
      source: source,
      endpoint: ep,
      endpointHost: epHost,
      pingMs: 9999,
      jc: grab('Jc'),
      jmin: grab('Jmin'),
      jmax: grab('Jmax'),
      i1Label: i1Label,
      keepalive: ka == '-' ? 'нет' : ka,
      mtu: grab('MTU'),
      isAwg3: isAwg3,
      hasRangeKeepalive: hasRangeKa,
      priority: priority,
    );
  }

  Future<int?> _pingOnce(String ip, {int timeoutMs = 600}) async {
    try {
      final res = await Process.run(
        'ping.exe',
        ['-n', '1', '-w', '$timeoutMs', ip],
      ).timeout(Duration(milliseconds: timeoutMs + 1000));
      final txt = '${res.stdout}';
      final m = RegExp(r'[=<](\d+)\s*ms', caseSensitive: false).firstMatch(txt);
      if (res.exitCode == 0 && m != null) {
        return int.tryParse(m.group(1)!);
      }
    } catch (_) {}
    return null;
  }

  Future<({int major, int minor, String raw})> detectAmneziaWgVersion(
    String awgExe,
  ) async {
    if (!File(awgExe).existsSync()) {
      return (major: 0, minor: 0, raw: 'missing');
    }
    try {
      final safe = awgExe.replaceAll("'", "''");
      final res = await _runPs(
        "(Get-Item -LiteralPath '$safe').VersionInfo.FileVersion",
        timeoutSec: 6,
      );
      final raw = '${res.stdout}'.trim();
      final m = RegExp(r'(\d+)\.(\d+)').firstMatch(raw);
      if (m != null) {
        return (
          major: int.parse(m.group(1)!),
          minor: int.parse(m.group(2)!),
          raw: raw,
        );
      }
      return (major: 2, minor: 0, raw: raw.isEmpty ? 'unknown' : raw);
    } catch (_) {
      return (major: 2, minor: 0, raw: 'unknown');
    }
  }

  /// Returns ranked WARP IPs preferring distinct /24 subnets + reachable 8.x nodes.
  Future<List<({String ip, int ms})>> findBestWarpEndpoints({
    bool quiet = false,
    int limit = 5,
  }) async {
    final samples = <({String ip, int ms})>[];
    await Future.wait(
      AppConstants.warpEndpointPool.map((ip) async {
        final ms = await _pingOnce(ip, timeoutMs: 600);
        if (ms != null) samples.add((ip: ip, ms: ms));
      }),
    );
    if (samples.isEmpty) {
      if (!quiet) _warn('ICMP закрыт — беру 162.159.192.1 и 8.34.70.5 по умолчанию.');
      return const [
        (ip: '162.159.192.1', ms: 9999),
        (ip: '162.159.193.1', ms: 9999),
        (ip: '8.34.70.5', ms: 9999),
      ];
    }

    samples.sort((a, b) => a.ms != b.ms ? a.ms.compareTo(b.ms) : a.ip.compareTo(b.ip));
    final top = samples.take(6).toList();
    final refined = <({String ip, int ms})>[];
    await Future.wait(
      top.map((s) async {
        final r2 = await _pingOnce(s.ip, timeoutMs: 600);
        final avg = r2 != null ? ((s.ms + r2) / 2).round() : s.ms;
        refined.add((ip: s.ip, ms: avg));
      }),
    );
    refined.sort((a, b) => a.ms != b.ms ? a.ms.compareTo(b.ms) : a.ip.compareTo(b.ip));

    // Keep distinct /24 prefixes first so fallback never retries the same POP.
    final out = <({String ip, int ms})>[];
    final seenPrefix = <String>{};
    for (final s in refined) {
      final p = _toSlash24(s.ip) ?? s.ip;
      if (seenPrefix.add(p)) out.add(s);
      if (out.length >= limit) break;
    }
    if (out.length < limit) {
      for (final s in refined) {
        if (!out.any((x) => x.ip == s.ip)) out.add(s);
        if (out.length >= limit) break;
      }
    }
    if (!quiet) {
      final best = out.first;
      final port = WarpGenerator.preferredPortsByIp[best.ip] ?? 4500;
      _ok('Лучшие WARP endpoints: ${out.take(3).map((e) => '${e.ip} (${e.ms} ms)').join(', ')} [первый: ${best.ip}:$port]');
    }
    return out;
  }

  Future<({String ip, int ms, String endpoint})> findBestWarpEndpoint({
    bool quiet = false,
  }) async {
    final list = await findBestWarpEndpoints(quiet: quiet);
    final best = list.first;
    final port = WarpGenerator.preferredPortsByIp[best.ip] ?? 4500;
    return (ip: best.ip, ms: best.ms, endpoint: '${best.ip}:$port');
  }

  Future<List<String>> _getOtherActiveAmneziaTunnels() async {
    final otherRes = await _runPs(r'''
Get-Service -Name 'AmneziaWGTunnel$*' -ErrorAction SilentlyContinue |
  Where-Object { $_.Name -ne 'AmneziaWGTunnel$wf_split' -and $_.Status -eq 'Running' } |
  ForEach-Object { $_.Name -replace '^AmneziaWGTunnel\$', '' }
''');
    return '${otherRes.stdout}'
        .split(RegExp(r'\r?\n'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  /// Stops competing AmneziaWG tunnel services cleanly so DNS/routes don't collide.
  Future<void> stopOtherAmneziaTunnels() async {
    final others = await _getOtherActiveAmneziaTunnels();
    if (others.isEmpty) {
      _info('Сторонних активных туннелей AmneziaWG нет.');
      return;
    }
    for (final name in others) {
      final safe = name.replaceAll("'", "''");
      await _runPs(
        "Stop-Service -Name 'AmneziaWGTunnel\$$safe' -Force -ErrorAction SilentlyContinue",
      );
      _ok('Остановлен сторонний туннель AmneziaWG: $name');
    }
    await Future.delayed(const Duration(milliseconds: 500));
  }

  Future<bool> _hasBaseInternet() async {
    final p1 = await _pingOnce('77.88.8.8', timeoutMs: 800);
    if (p1 != null) return true;
    final p2 = await _pingOnce('1.1.1.1', timeoutMs: 800);
    if (p2 != null) return true;
    final h = await _testHttp('https://ya.ru', timeoutSec: 3);
    return h.ok;
  }

  Future<({bool ok, String code, int ms, String detail})>
      _probeTunnelConfig({
    required String awgExe,
    required String awgCli,
    required String confContentPath,
    required List<String> allowedCidrs,
    required String resolveArg,
    String overrideEndpoint = '',
    bool keepIfOk = true,
  }) async {
    final safeCidrs = WarpGenerator.sanitizeAllowedCidrs(allowedCidrs);
    if (safeCidrs.isEmpty) {
      return (ok: false, code: '000', ms: 0, detail: 'нет безопасных подсетей для маршрутизации');
    }

    await stopTunnel(quiet: true);
    await Future.delayed(const Duration(milliseconds: 250));
    await _buildSplitConfig(
      sourceConf: confContentPath,
      allowedCidrs: safeCidrs,
      outPath: AppPaths.splitConfPath,
      overrideEndpoint: overrideEndpoint,
    );

    await Process.run(
      awgExe,
      ['/installtunnelservice', AppPaths.splitConfPath],
    );
    // Keep wf_split on Manual startup so a reboot can never boot into a dead tunnel.
    await Process.run(
      'sc.exe',
      const ['config', AppConstants.serviceName, 'start=', 'demand'],
    );

    var up = false;
    for (var i = 0; i < 24; i++) {
      final r = await _runPs(
        r"$s = Get-Service -Name 'AmneziaWGTunnel$wf_split' -ErrorAction SilentlyContinue; if ($s -and $s.Status -eq 'Running') { 'UP' }",
      );
      if ('${r.stdout}'.contains('UP')) {
        up = true;
        break;
      }
      await Future.delayed(const Duration(milliseconds: 300));
    }
    if (!up) {
      await stopTunnel(quiet: true);
      await Future.delayed(const Duration(milliseconds: 350));
      return (ok: false, code: '000', ms: 0, detail: 'служба wf_split не запустилась');
    }

    for (var w = 0; w < 14; w++) {
      await Future.delayed(const Duration(milliseconds: 250));
      final t = await _readAwgTelemetry(awgCli);
      if (t.hsAge >= 0) break;
    }

    var check = await _testHttp(
      'https://content.warframe.com/dynamic/worldState.php',
      timeoutSec: 5,
      resolveArg: resolveArg,
    );
    if (!check.ok) {
      await Future.delayed(const Duration(seconds: 1));
      check = await _testHttp(
        'https://content.warframe.com/dynamic/worldState.php',
        timeoutSec: 5,
        resolveArg: resolveArg,
      );
    }
    if (check.ok) {
      if (!keepIfOk) {
        await stopTunnel(quiet: true);
        await Future.delayed(const Duration(milliseconds: 350));
      }
      return (
        ok: true,
        code: check.code,
        ms: check.ms,
        detail: 'HTTP ${check.code} (${check.ms} ms)',
      );
    }

    final t = await _readAwgTelemetry(awgCli);
    await stopTunnel(quiet: true);
    await Future.delayed(const Duration(milliseconds: 450));
    return (
      ok: false,
      code: check.code,
      ms: check.ms,
      detail: 'curl=${check.exit} [${check.err}] | hs=${t.hsText} rx=${formatBytes(t.rx)} tx=${formatBytes(t.tx)}',
    );
  }

  Future<String?> generateAutoWarpConfig({
    bool saveToLocalFolder = false,
    bool verifyLive = true,
    bool keepRunningOnSuccess = false,
    List<String>? allowedCidrs,
    MimicProfile? preferredMimic,
  }) async {
    final awgDir = AppPaths.findAmneziaWgDir();
    final awgExe = '$awgDir\\amneziawg.exe';
    final awgCli = '$awgDir\\awg.exe';
    if (awgDir.isEmpty || !File(awgCli).existsSync()) {
      _err('awg.exe не найден. Установи AmneziaWG.');
      await openUrl(AppConstants.amneziaWgUrl, oncePerSession: true);
      return null;
    }

    final ver = await detectAmneziaWgVersion(awgExe);
    final isAwg3 = ver.major >= 3;
    final isAwg2 = ver.major >= 2;
    _info(
      'AmneziaWG: ${ver.raw} -> профиль ${isAwg3 ? 'AWG 3.1' : (isAwg2 ? 'AWG 2.x' : 'AWG 1.x')}',
    );

    _info('Подбираю самые быстрые endpoints Cloudflare WARP...');
    final rankedEndpoints = await findBestWarpEndpoints();

    _info('Генерирую пару ключей через awg.exe...');
    final gen = await Process.run(awgCli, ['genkey']);
    final priv = '${gen.stdout}'.trim();
    if (gen.exitCode != 0 || priv.length < 40) {
      _err('awg.exe genkey ошибка: ${gen.stderr}'.trim());
      return null;
    }

    // Raw ASCII + LF stdin avoids PowerShell encoding bugs on Windows 11.
    final pubProc = await Process.start(awgCli, ['pubkey']);
    pubProc.stdin.add(ascii.encode('$priv\n'));
    await pubProc.stdin.close();
    final pub = (await pubProc.stdout.transform(utf8.decoder).join()).trim();
    final pubErr = (await pubProc.stderr.transform(utf8.decoder).join()).trim();
    final pubCode = await pubProc.exitCode;
    if (pubCode != 0 || pub.length < 40) {
      _err('awg.exe pubkey ошибка: ${pubErr.isEmpty ? 'exit $pubCode' : pubErr}');
      return null;
    }

    final rnd = Random.secure();
    const alphabet =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    String randStr(int len) =>
        List.generate(len, (_) => alphabet[rnd.nextInt(alphabet.length)]).join();
    final installId = randStr(22);
    final payload = jsonEncode({
      'key': pub,
      'install_id': installId,
      'fcm_token': '$installId:APA91b${randStr(100)}',
      'tos': DateTime.now().toUtc().toIso8601String(),
      'model': 'PC',
      'serial_number': installId,
      'locale': 'en_US',
    });

    Map<String, dynamic>? respJson;
    for (final api in const [
      (url: 'https://api.cloudflareclient.com/v0a2158/reg', ver: 'a-6.10-2158'),
      (url: 'https://api.cloudflareclient.com/v0a4005/reg', ver: 'a-6.30-4005'),
      (url: 'https://api.cloudflareclient.com/v0a1922/reg', ver: 'a-6.3-1922'),
    ]) {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
      try {
        final req = await client.postUrl(Uri.parse(api.url));
        req.headers.set('CF-Client-Version', api.ver);
        req.headers.set('User-Agent', 'okhttp/3.12.1');
        req.headers.contentType = ContentType.json;
        req.write(payload);
        final res = await req.close().timeout(const Duration(seconds: 12));
        final text = await res.transform(utf8.decoder).join();
        if (res.statusCode >= 200 && res.statusCode < 300) {
          final parsed = jsonDecode(text) as Map<String, dynamic>;
          final cfg = parsed['config'] as Map<String, dynamic>?;
          final peers = cfg?['peers'] as List?;
          final addrs = cfg?['interface']?['addresses'] as Map<String, dynamic>?;
          if (peers != null &&
              peers.isNotEmpty &&
              addrs != null &&
              addrs['v4'] != null) {
            respJson = parsed;
            break;
          }
        } else if (res.statusCode == 429) {
          _warn('WARP API rate-limit (429) на ${api.url}, пауза 1.5с...');
          await Future.delayed(const Duration(milliseconds: 1500));
        } else {
          _warn('WARP API ${api.url}: HTTP ${res.statusCode}');
        }
      } catch (e) {
        _warn('WARP API ${api.url}: $e');
      } finally {
        client.close(force: true);
      }
    }

    if (respJson == null) {
      _err('Не удалось зарегистрировать WARP-конфиг.');
      return null;
    }

    final peerPub = (respJson['config']['peers'][0]['public_key']) as String;
    var v4 = (respJson['config']['interface']['addresses']['v4']) as String;
    if (!v4.contains('/')) v4 = '$v4/32';

    final vault = Directory(AppPaths.vaultDir);
    if (!vault.existsSync()) vault.createSync(recursive: true);
    await _lockAdminAcl(AppPaths.vaultDir);
    final outPath = '${AppPaths.vaultDir}\\warp_auto.conf';

    final probeRoutes = (allowedCidrs != null && allowedCidrs.isNotEmpty)
        ? allowedCidrs
        : AppConstants.forcedCdnSubnets;
    final rawMatrix = WarpGenerator.buildProbeMatrix(rankedEndpoints);
    final matrix = preferredMimic == null
        ? rawMatrix
        : [
            (
              profile: preferredMimic,
              endpoint: rawMatrix.first.endpoint,
              pingMs: rawMatrix.first.pingMs,
            ),
            ...rawMatrix.where((m) => m.profile != preferredMimic),
          ].take(4).toList();

    // Pre-build a default STUN config so we always have a valid fallback file.
    var chosenParams = WarpGenerator.buildProfile(
      matrix.first.profile,
      isAwg3: isAwg3,
      isAwg2: isAwg2,
      rng: rnd,
    );
    var chosenEndpoint = matrix.first.endpoint;
    var chosenPing = matrix.first.pingMs;
    var verified = false;
    var chosenHttpDetail = '';

    var doLiveVerify = verifyLive;
    if (doLiveVerify) {
      final others = await _getOtherActiveAmneziaTunnels();
      if (others.isNotEmpty) {
        _warn('Активен сторонний туннель (${others.join(', ')}) — пропускаю живой тест, чтобы не положить DNS.');
        doLiveVerify = false;
      } else if (!await _hasBaseInternet()) {
        _warn('Нет базового интернета — пропускаю живой тест, сохраняю конфиг без проверки.');
        doLiveVerify = false;
      }
    }

    if (doLiveVerify) {
      final cdnIps = await _resolveIpv4('content.warframe.com');
      final cachedCdnIp = cdnIps.isNotEmpty ? cdnIps.first : '23.216.134.9';
      final resolveArg = 'content.warframe.com:443:$cachedCdnIp';
      final liveRoutes = WarpGenerator.sanitizeAllowedCidrs({
        ...probeRoutes,
        ?_toSlash24(cachedCdnIp),
      });

      final tmpPath = '${AppPaths.vaultDir}\\warp_probe.tmp';
      try {
        for (final cand in matrix) {
          final params = WarpGenerator.buildProfile(
            cand.profile,
            isAwg3: isAwg3,
            isAwg2: isAwg2,
            rng: rnd,
          );
          final confText = WarpGenerator.renderConfig(
            privateKey: priv,
            addressV4: v4,
            peerPublicKey: peerPub,
            endpoint: cand.endpoint,
            allowedCidrs: liveRoutes,
            params: params,
          );
          File(tmpPath).writeAsStringSync(confText);
          await _lockAdminAcl(tmpPath);

          _info(
            'Автоподбор: ${cand.profile.shortName} (${params.i1Bytes}B, Jc=${params.jc}) -> ${cand.endpoint}...',
          );
          final probe = await _probeTunnelConfig(
            awgExe: awgExe,
            awgCli: awgCli,
            confContentPath: tmpPath,
            allowedCidrs: liveRoutes,
            resolveArg: resolveArg,
            keepIfOk: keepRunningOnSuccess,
          );
          if (probe.ok) {
            chosenParams = params;
            chosenEndpoint = cand.endpoint;
            chosenPing = cand.pingMs;
            chosenHttpDetail = probe.detail;
            verified = true;
            break;
          } else {
            _warn(
              'Не прошло ${cand.profile.shortName} @ ${cand.endpoint}: ${probe.detail}',
            );
          }
        }
      } finally {
        try {
          if (File(tmpPath).existsSync()) File(tmpPath).deleteSync();
        } catch (_) {}
      }
    }

    final finalConf = WarpGenerator.renderConfig(
      privateKey: priv,
      addressV4: v4,
      peerPublicKey: peerPub,
      endpoint: chosenEndpoint,
      allowedCidrs: const ['0.0.0.0/0'],
      params: chosenParams,
    );
    File(outPath).writeAsStringSync(finalConf);
    await _lockAdminAcl(outPath);

    if (saveToLocalFolder) {
      final d = Directory(AppPaths.localConfigsDir);
      if (!d.existsSync()) d.createSync(recursive: true);
      final ts = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final tag = chosenParams.profile.shortName.toLowerCase();
      File('${d.path}\\warp_auto_${tag}_$ts.conf').writeAsStringSync(finalConf);
    }

    if (verified) {
      _ok(
        'Создан и проверен warp_auto.conf [${chosenParams.profile.shortName} ${chosenParams.i1Bytes}B, ${isAwg3 ? 'AWG 3.1' : 'AWG 2.x'}, $chosenEndpoint (~${chosenPing < 9999 ? '$chosenPing ms' : 'n/a'}) -> $chosenHttpDetail].',
      );
    } else if (verifyLive) {
      _warn(
        'Ни один профиль не прошёл живой тест — сохранён warp_auto.conf [${chosenParams.profile.shortName}, $chosenEndpoint] как запасной.',
      );
    } else {
      _ok(
        'Создан warp_auto.conf [${chosenParams.profile.shortName} ${chosenParams.i1Bytes}B, $chosenEndpoint, ~${chosenPing < 9999 ? '$chosenPing ms' : 'n/a'}].',
      );
    }
    return outPath;
  }

  Future<void> _buildSplitConfig({
    required String sourceConf,
    required List<String> allowedCidrs,
    required String outPath,
    String overrideEndpoint = '',
  }) async {
    final parent = File(outPath).parent;
    if (!parent.existsSync()) parent.createSync(recursive: true);
    final lines = File(sourceConf).readAsLinesSync();
    final out = <String>[];
    var section = '';
    var hasAllowed = false;
    var hasKeepalive = false;
    final safeCidrs = WarpGenerator.sanitizeAllowedCidrs(allowedCidrs);
    if (safeCidrs.isEmpty) {
      throw StateError('Отказ записи wf_split.conf: список безопасных подсетей пуст.');
    }
    final cidrText = safeCidrs.join(', ');

    for (final line in lines) {
      final t = line.trim();
      final sm = RegExp(r'^\[(.+)\]$').firstMatch(t);
      if (sm != null) {
        section = sm.group(1)!;
        out.add(t);
        continue;
      }
      if (section == 'Interface') {
        if (RegExp(r'^DNS\s*=', caseSensitive: false).hasMatch(t)) continue;
        final am = RegExp(r'^Address\s*=\s*(.+)$', caseSensitive: false)
            .firstMatch(t);
        if (am != null) {
          final v4 = am
              .group(1)!
              .split(',')
              .map((s) => s.trim())
              .where((s) => RegExp(r'^\d+\.\d+\.\d+\.\d+').hasMatch(s))
              .map((s) => s.contains('/') ? s : '$s/32')
              .toList();
          if (v4.isNotEmpty) {
            out.add('Address = ${v4.join(', ')}');
            continue;
          }
        }
        out.add(line);
        continue;
      }
      if (section == 'Peer') {
        if (RegExp(r'^AllowedIPs\s*=', caseSensitive: false).hasMatch(t)) {
          out.add('AllowedIPs = $cidrText');
          hasAllowed = true;
          continue;
        }
        if (overrideEndpoint.isNotEmpty &&
            RegExp(r'^Endpoint\s*=', caseSensitive: false).hasMatch(t)) {
          out.add('Endpoint = $overrideEndpoint');
          continue;
        }
        if (RegExp(r'^PersistentKeepalive\s*=', caseSensitive: false)
            .hasMatch(t)) {
          hasKeepalive = true;
        }
        out.add(line);
        continue;
      }
      out.add(line);
    }
    if (!hasAllowed) out.add('AllowedIPs = $cidrText');
    if (!hasKeepalive) out.add('PersistentKeepalive = 25');

    File(outPath).writeAsStringSync('${out.join('\r\n')}\r\n');
    await _lockAdminAcl(outPath);
  }

  Future<({bool ok, String code, String exit, String err, int ms})>
      _testHttp(
    String url, {
    int timeoutSec = 4,
    String resolveArg = '',
  }) async {
    final sw = Stopwatch()..start();
    final args = <String>[
      '-sS',
      '-o',
      'NUL',
      '-w',
      '%{http_code}|%{exitcode}|%{errormsg}',
      '--max-time',
      '$timeoutSec',
      if (resolveArg.isNotEmpty) ...['--resolve', resolveArg],
      url,
    ];
    try {
      final res = await Process.run(
        'curl.exe',
        args,
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(Duration(seconds: timeoutSec + 3));
      sw.stop();
      final combined = '${res.stdout}\n${res.stderr}'.trim();
      final lines = combined.split(RegExp(r'\r?\n'));
      final marker = lines.lastWhere(
        (l) => RegExp(r'^\d{3}\|\d+\|').hasMatch(l),
        orElse: () => '',
      );
      if (marker.isNotEmpty) {
        final parts = marker.split('|');
        final code = parts[0];
        final exit = parts.length > 1 ? parts[1] : '${res.exitCode}';
        final err = parts.length > 2 ? parts.sublist(2).join('|').trim() : '';
        if (code != '000') {
          return (
            ok: true,
            code: code,
            exit: exit,
            err: '',
            ms: sw.elapsedMilliseconds,
          );
        }
        return (
          ok: false,
          code: '000',
          exit: exit,
          err: err,
          ms: sw.elapsedMilliseconds,
        );
      }
      return (
        ok: false,
        code: '000',
        exit: '${res.exitCode}',
        err: combined.replaceAll(RegExp(r'\s+'), ' ').trim(),
        ms: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      return (
        ok: false,
        code: '000',
        exit: '-1',
        err: '$e',
        ms: sw.elapsedMilliseconds,
      );
    }
  }

  Future<List<String>> _resolveIpv4(String host) async {
    try {
      final addrs = await InternetAddress.lookup(
        host,
        type: InternetAddressType.IPv4,
      ).timeout(const Duration(seconds: 3));
      return addrs.map((a) => a.address).toSet().toList();
    } catch (_) {
      return const [];
    }
  }

  String? _toSlash24(String ip) {
    final m = RegExp(r'^(\d+\.\d+\.\d+)\.\d+$').firstMatch(ip);
    return m != null ? '${m.group(1)}.0/24' : null;
  }

  Future<bool> _testTcp(String ip, int port, {int timeoutMs = 2500}) async {
    try {
      final sock = await Socket.connect(
        ip,
        port,
        timeout: Duration(milliseconds: timeoutMs),
      );
      sock.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<ServerScanResult> runServerScan() async {
    _info('Проверка серверов Warframe, чата и AlecaFrame...');
    final endpoints = await Future.wait(
      AppConstants.probeTargets.map((t) async {
        final ipsFuture = _resolveIpv4(t.host);
        final httpFuture = _testHttp(t.url, timeoutSec: 4);
        final ips = await ipsFuture;
        final http = await httpFuture;
        return EndpointResult(
          target: t,
          ok: http.ok,
          code: http.code,
          ms: http.ms,
          ips: ips,
          error: http.err,
        );
      }),
    );

    final chatRes = await _runPs(r'''
$wf = Get-Process -Name 'Warframe.x64' -ErrorAction SilentlyContinue | Select-Object -First 1
if ($wf) {
  $c = Get-NetTCPConnection -OwningProcess $wf.Id -ErrorAction SilentlyContinue |
    Where-Object { $_.RemotePort -ge 6695 -and $_.RemotePort -le 6710 -and $_.RemoteAddress -match '^\d+\.\d+\.\d+\.\d+$' } |
    Select-Object -First 1
  if ($c) { Write-Output "$($c.RemoteAddress):$($c.RemotePort)"; exit 0 }
}
Write-Output '172.232.25.131:6697'
''');
    final chatLine = '${chatRes.stdout}'.trim().split(RegExp(r'\r?\n')).last;
    final chatParts = chatLine.split(':');
    final chatIp = chatParts.isNotEmpty ? chatParts[0] : AppConstants.chatFallbackIp;
    final chatPort = chatParts.length > 1 ? (int.tryParse(chatParts[1]) ?? 6697) : 6697;
    final chatOk = await _testTcp(chatIp, chatPort);

    final pingTargets = const [
      ('Warframe API (Akamai)', '184.51.226.68'),
      ('Cloudflare / WARP Edge', '162.159.192.165'),
      ('Cloudflare DNS', '1.1.1.1'),
    ];
    final pings = await Future.wait(
      pingTargets.map((pt) async {
        final ms1 = await _pingOnce(pt.$2, timeoutMs: 800);
        final ms2 = await _pingOnce(pt.$2, timeoutMs: 800);
        final valid = [?ms1, ?ms2];
        if (valid.isEmpty) {
          return PingResult(label: pt.$1, ip: pt.$2, ok: false, ms: 0);
        }
        final avg = valid.reduce((a, b) => a + b) / valid.length;
        return PingResult(label: pt.$1, ip: pt.$2, ok: true, ms: avg);
      }),
    );

    _ok('Проверка серверов завершена.');
    return ServerScanResult(
      endpoints: endpoints,
      chat: ChatCheckResult(ip: chatIp, port: chatPort, ok: chatOk),
      pings: pings,
    );
  }

  Future<void> stopTunnel({bool quiet = false}) async {
    final awgDir = AppPaths.findAmneziaWgDir();
    final awgExe = '$awgDir\\amneziawg.exe';
    final chk = await _runPs(
      r"$s = Get-Service -Name 'AmneziaWGTunnel$wf_split' -ErrorAction SilentlyContinue; if ($s) { 'EXISTS' }",
    );
    if (!'${chk.stdout}'.contains('EXISTS')) {
      if (!quiet) _info('Туннель wf_split уже выключен.');
      return;
    }
    if (!quiet) _info('Останавливаю wf_split...');
    if (awgDir.isNotEmpty && File(awgExe).existsSync()) {
      await Process.run(awgExe, ['/uninstalltunnelservice', AppConstants.tunnelName]);
    } else {
      await _runPs(
        r"Stop-Service -Name 'AmneziaWGTunnel$wf_split' -Force -ErrorAction SilentlyContinue; sc.exe delete 'AmneziaWGTunnel$wf_split' 2>$null | Out-Null",
      );
    }
    for (var i = 0; i < 20; i++) {
      final r = await _runPs(
        r"$s = Get-Service -Name 'AmneziaWGTunnel$wf_split' -ErrorAction SilentlyContinue; if (-not $s) { 'GONE' }",
      );
      if ('${r.stdout}'.contains('GONE')) break;
      await Future.delayed(const Duration(milliseconds: 250));
    }
    if (!quiet) _ok('Туннель wf_split остановлен.');
  }

  Future<bool> startBypass({required BypassMode mode}) async {
    final awgDir = AppPaths.findAmneziaWgDir();
    if (awgDir.isEmpty) {
      _err('AmneziaWG не установлен. Открываю страницу загрузки.');
      await openUrl(AppConstants.amneziaWgUrl, oncePerSession: true);
      return false;
    }
    final awgExe = '$awgDir\\amneziawg.exe';
    final awgCli = '$awgDir\\awg.exe';

    final zapDir = await _findZapretDir(refresh: true);
    if (zapDir.isEmpty) {
      _warn('Zapret не найден (нужен только для Discord/YouTube). Продолжаю.');
    }

    await syncVault(quiet: true);

    final warp = await _queryWarpFullStatus();
    if (warp.connected) {
      _warn('Включён полный Cloudflare WARP — отключаю, чтобы не ломать P2P NAT...');
      await Process.run(AppPaths.warpCli, ['disconnect']);
      await Future.delayed(const Duration(seconds: 2));
    }

    final others = await _getOtherActiveAmneziaTunnels();
    if (others.isNotEmpty) {
      _err(
        'Остановлено ради безопасности: активен сторонний туннель AmneziaWG (${others.join(', ')}). Два туннеля сразу ломают DNS и интернет — выключи его кнопкой в баннере выше.',
      );
      return false;
    }

    if (!await _hasBaseInternet()) {
      _err('Базовый интернет недоступен (77.88.8.8 / 1.1.1.1 / ya.ru). Проверь роутер/сеть перед запуском wf_split.');
      return false;
    }

    await stopTunnel(quiet: true);

    // Resolve content.warframe.com BEFORE bringing Wintun up to avoid DNS blink.
    final cdnIps = await _resolveIpv4('content.warframe.com');
    final cachedCdnIp = cdnIps.isNotEmpty ? cdnIps.first : '23.216.134.9';
    final resolveArg = 'content.warframe.com:443:$cachedCdnIp';

    final allowed = <String>{...AppConstants.forcedCdnSubnets};
    for (final ip in cdnIps) {
      final s = _toSlash24(ip);
      if (s != null) allowed.add(s);
    }

    if (mode == BypassMode.relaysAndChat) {
      allowed.addAll(AppConstants.relaySubnets);
    }

    _info('Проверяю доступность серверов напрямую...');
    final wfTargets = mode == BypassMode.relaysAndChat
        ? AppConstants.probeTargets
        : AppConstants.probeTargets.where((t) => t.group == 'WF');
    for (final t in wfTargets) {
      final r = await _testHttp(t.url, timeoutSec: 3);
      if (!r.ok) {
        final ips = await _resolveIpv4(t.host);
        for (final ip in ips) {
          final s = _toSlash24(ip);
          if (s != null) allowed.add(s);
        }
        _warn('${t.name} недоступен напрямую -> добавлен в туннель.');
      }
    }

    final safeAllowed = WarpGenerator.sanitizeAllowedCidrs(allowed);
    if (safeAllowed.isEmpty) {
      _err('Список безопасных маршрутов пуст — отмена запуска wf_split.');
      return false;
    }
    allowed
      ..clear()
      ..addAll(safeAllowed);

    await ensureFirewallRules();

    var configs = await listConfigs();
    var generatedInThisRun = false;
    if (configs.isEmpty) {
      _warn('Конфиги не найдены — создаю и проверяю новый WARP-конфиг...');
      final auto = await generateAutoWarpConfig(
        verifyLive: true,
        keepRunningOnSuccess: true,
        allowedCidrs: allowed.toList(),
      );
      if (auto == null) return false;
      generatedInThisRun = true;
      configs = await listConfigs();
      if (configs.isEmpty) return false;
    }

    final bestWarp = await findBestWarpEndpoint(quiet: generatedInThisRun);
    final extraExcludes = <String>{
      ...allowed,
      ...AppConstants.warpEndpointPool.map(_toSlash24).whereType<String>(),
      ...configs
          .map((c) => _toSlash24(c.endpointHost))
          .whereType<String>(),
    };
    await fixZapret(extraSubnets: extraExcludes.toList());

    _info('Маршруты wf_split: ${allowed.join(', ')}');
    _info('Прямой P2P: UDP 4950-4995 и IP игроков.');

    var activeCfg = '';
    var worked = false;
    // If generateAutoWarpConfig just left a verified tunnel up, check it fast first.
    if (generatedInThisRun) {
      final fast = await _testHttp(
        'https://content.warframe.com/dynamic/worldState.php',
        timeoutSec: 5,
        resolveArg: resolveArg,
      );
      if (fast.ok) {
        _ok('content.warframe.com -> HTTP ${fast.code} (${fast.ms} ms) через warp_auto.conf');
        activeCfg = 'warp_auto.conf';
        worked = true;
      }
    }

    if (!worked) {
      for (final cfg in configs) {
        final isWarp = RegExp(r'^(162\.159\.|188\.114\.|8\.(34|39|47)\.)').hasMatch(cfg.endpointHost) ||
            cfg.endpointHost == 'engage.cloudflareclient.com';
        final overrideEp = (isWarp &&
                bestWarp.ms < 9999 &&
                (cfg.pingMs >= 9999 || bestWarp.ms < cfg.pingMs - 10))
            ? bestWarp.endpoint
            : '';
        final attempts = overrideEp.isNotEmpty ? [overrideEp, ''] : [''];

        for (final epTry in attempts) {
          final epLabel = epTry.isNotEmpty
              ? '$epTry (~${bestWarp.ms} ms)'
              : 'default (${cfg.pingMs < 9999 ? '${cfg.pingMs} ms' : 'n/a'})';
          _info('Пробую ${cfg.name} [$epLabel]...');
          final probe = await _probeTunnelConfig(
            awgExe: awgExe,
            awgCli: awgCli,
            confContentPath: cfg.path,
            allowedCidrs: allowed.toList(),
            resolveArg: resolveArg,
            overrideEndpoint: epTry,
            keepIfOk: true,
          );
          if (probe.ok) {
            _ok('content.warframe.com -> ${probe.detail} через ${cfg.name} [$epLabel]');
            activeCfg = cfg.name;
            worked = true;
            break;
          } else {
            _warn('Сбой ${cfg.name}: ${probe.detail}');
          }
        }
        if (worked) break;
      }
    }

    // Last-resort automatic recovery: if all saved configs failed, generate + live-probe a fresh one.
    if (!worked && !generatedInThisRun) {
      _warn('Старые конфиги не сработали — запускаю автогенерацию с живым подбором профиля...');
      final auto = await generateAutoWarpConfig(
        verifyLive: true,
        keepRunningOnSuccess: true,
        allowedCidrs: allowed.toList(),
      );
      if (auto != null) {
        final verify = await _testHttp(
          'https://content.warframe.com/dynamic/worldState.php',
          timeoutSec: 5,
          resolveArg: resolveArg,
        );
        if (verify.ok) {
          _ok('content.warframe.com -> HTTP ${verify.code} (${verify.ms} ms) через warp_auto.conf');
          activeCfg = 'warp_auto.conf';
          worked = true;
        }
      }
    }

    if (!worked) {
      await stopTunnel(quiet: true);
      _err('Ни один конфиг не пробил content.warframe.com.');
      return false;
    }

    _saveState({
      'ConfigName': activeCfg,
      'AllowedCidrs': allowed.toList(),
      'Mode': mode == BypassMode.relaysAndChat ? 'RELAYS' : 'CDN',
      'StartedAt': DateTime.now().toIso8601String(),
    });
    return true;
  }

  String _buildExcludedRange(List<int> excludePorts) {
    final sorted = excludePorts
        .where((p) => p >= 1024 && p <= 65535)
        .toSet()
        .toList()
      ..sort();
    final ranges = <String>[];
    var cursor = 1024;
    for (final p in sorted) {
      if (p < cursor) continue;
      if (p > cursor) {
        final hi = p - 1;
        ranges.add(cursor == hi ? '$cursor' : '$cursor-$hi');
      }
      cursor = p + 1;
    }
    if (cursor <= 65535) {
      ranges.add(cursor == 65535 ? '65535' : '$cursor-65535');
    }
    return ranges.join(',');
  }

  void _appendUniqueLines(String filePath, List<String> items) {
    final f = File(filePath);
    final existing = f.existsSync()
        ? f.readAsLinesSync().map((l) => l.trim()).where((l) => l.isNotEmpty).toList()
        : <String>[];
    var changed = false;
    for (final item in items) {
      if (item.isEmpty || existing.contains(item)) continue;
      existing.add(item);
      changed = true;
    }
    if (changed) {
      f.writeAsStringSync('${existing.join('\r\n')}\r\n');
    }
  }

  String _backupZapretFiles(List<String> files) {
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(RegExp(r'[:\.]'), '-')
        .substring(0, 19);
    final bDir = Directory('${AppPaths.backupDir}\\$stamp');
    bDir.createSync(recursive: true);
    for (final p in files) {
      final f = File(p);
      if (f.existsSync()) {
        f.copySync('${bDir.path}\\${p.split('\\').last}');
      }
    }
    return bDir.path;
  }

  Future<void> fixZapret({List<String> extraSubnets = const []}) async {
    final zDir = await _findZapretDir(refresh: true);
    if (zDir.isEmpty) {
      _warn('Zapret не найден — пропускаю.');
      return;
    }
    final isV2 = File('$zDir\\bin\\winws2.exe').existsSync();
    final gfPath = '$zDir\\utils\\game_filter.enabled';
    final ipExPath = '$zDir\\lists\\ipset-exclude-user.txt';
    final domExPath = '$zDir\\lists\\list-exclude-user.txt';

    final livePorts = _readLocalPortsFromLog();
    final udpEx = <int>{
      for (var p = AppConstants.peerUdpStart; p <= AppConstants.peerUdpEnd; p++) p,
      ...livePorts,
    }.toList();
    final tcpEx = <int>[
      for (var p = AppConstants.chatTcpStart; p <= AppConstants.chatTcpEnd; p++) p,
    ];
    final tcpRange = _buildExcludedRange(tcpEx);
    final udpRange = _buildExcludedRange(udpEx);
    final gfDesired = 'mode=all\r\ntcp=$tcpRange\r\nudp=$udpRange\r\n';
    final gfCurrent = File(gfPath).existsSync() ? File(gfPath).readAsStringSync() : '';
    final gfNeedsFix = isV2 && gfCurrent.trim() != gfDesired.trim();

    final subnets = <String>{
      ...AppConstants.baseExcludeSubnets,
      ...extraSubnets,
    }.toList();

    final imgBackupFile = '${AppPaths.backupDir}\\service-imagepath.txt';
    final patchRes = await _runPs('''
\$zSvc = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
if (-not \$zSvc) { Write-Output 'NOSVC'; exit 0 }
\$oldImg = (Get-ItemProperty -LiteralPath '${AppConstants.zapretSvcKey}' -Name 'ImagePath' -ErrorAction Stop).ImagePath
\$newImg = \$oldImg
\$newImg = [regex]::Replace(\$newImg, '(--wf-tcp-out=[^\\s]*?)(?:1024-65535|1024-6694,6711-65535)', "`\${1}$tcpRange")
\$newImg = [regex]::Replace(\$newImg, '(--filter-tcp=)(?:1024-65535|1024-6694,6711-65535)', "`\${1}$tcpRange")
\$newImg = [regex]::Replace(\$newImg, '(--wf-udp-out=[^\\s]*?)(?:1024-65535|1024-4949,4951-4954,4956-65535)', "`\${1}$udpRange")
\$newImg = [regex]::Replace(\$newImg, '(--filter-udp=)(?:1024-65535|1024-4949,4951-4954,4956-65535)', "`\${1}$udpRange")
if (\$newImg -ne \$oldImg) {
  # Sanity-check patched flags before mutating Windows service ImagePath.
  \$okTcp = (\$oldImg -notmatch '--wf-tcp-out=') -or (\$newImg -match '--wf-tcp-out=\\S+')
  \$okUdp = (\$oldImg -notmatch '--wf-udp-out=') -or (\$newImg -match '--wf-udp-out=\\S+')
  if (-not \$okTcp -or -not \$okUdp -or \$newImg -match '\\\$1') {
    Write-Output 'ABORT_SANITY'
    exit 0
  }
  \$bDir = Split-Path -Parent '${imgBackupFile.replaceAll("'", "''")}'
  if (-not (Test-Path \$bDir)) { New-Item -ItemType Directory -Force -Path \$bDir | Out-Null }
  if (-not (Test-Path '${imgBackupFile.replaceAll("'", "''")}')) {
    \$oldImg | Set-Content -LiteralPath '${imgBackupFile.replaceAll("'", "''")}' -Encoding UTF8 -NoNewline
  }
  Set-ItemProperty -LiteralPath '${AppConstants.zapretSvcKey}' -Name 'ImagePath' -Value \$newImg
  Write-Output 'PATCHED'
} else {
  Write-Output 'UNCHANGED'
}
''');
    if ('${patchRes.stdout}'.contains('ABORT_SANITY')) {
      _warn('Патч ImagePath службы zapret отменён проверкой безопасности — служба не изменена.');
    }
    final svcPatched = '${patchRes.stdout}'.contains('PATCHED');

    if (gfNeedsFix || svcPatched) {
      final b = _backupZapretFiles([gfPath, ipExPath, domExPath]);
      _info('Бэкап Zapret: $b');
    }
    if (gfNeedsFix) {
      File(gfPath).writeAsStringSync(gfDesired);
      _ok('Обновлён game_filter.enabled (исключены UDP 4950-4995 и TCP 6695-6710).');
    } else if (isV2) {
      _ok('game_filter.enabled уже не трогает порты Warframe.');
    } else {
      _info('Zapret 1.x — формат game_filter.enabled оставлен как есть.');
    }
    if (svcPatched) {
      _ok('Обновлён ImagePath службы zapret.');
    }

    _appendUniqueLines(ipExPath, subnets);
    _appendUniqueLines(domExPath, AppConstants.baseExcludeDomains);

    final restart = await _runPs(r'''
$zSvc = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
if ($zSvc -and $zSvc.Status -eq 'Running') {
  Restart-Service -Name 'zapret' -Force -ErrorAction SilentlyContinue
  Write-Output 'RESTARTED'
}
''');
    if ((gfNeedsFix || svcPatched) && '${restart.stdout}'.contains('RESTARTED')) {
      _ok('Служба zapret перезапущена.');
    } else if (!'${restart.stdout}'.contains('RESTARTED')) {
      final wp = await _runPs(
        r"if (Get-Process -Name 'winws2','winws' -ErrorAction SilentlyContinue) { 'WIN' }",
      );
      if ((gfNeedsFix || svcPatched) && '${wp.stdout}'.contains('WIN')) {
        _warn('winws2.exe запущен из окна — перезапусти свой батник Zapret.');
      }
    }
  }

  Future<void> toggleZapretIpset() async {
    final zDir = await _findZapretDir(refresh: true);
    if (zDir.isEmpty) {
      _err('Zapret не найден.');
      return;
    }
    final ipsetFile = File('$zDir\\lists\\ipset-all.txt');
    final backupFile = File('$zDir\\lists\\ipset-all.txt.backup');
    final cur = _buildZapretHealth(
      zapretDir: zDir,
      running: false,
      pids: const [],
      svcPathOk: true,
    ).ipsetStatus;

    _backupZapretFiles([ipsetFile.path]);
    if (cur == 'ANY') {
      if (!backupFile.existsSync()) {
        _err('Не найден ipset-all.txt.backup.');
        return;
      }
      backupFile.copySync(ipsetFile.path);
      _ok('IPSet переключён: ANY -> LOADED.');
    } else {
      ipsetFile.writeAsStringSync('');
      _ok('IPSet переключён: $cur -> ANY.');
    }
    await _runPs(r'''
$zSvc = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
if ($zSvc -and $zSvc.Status -eq 'Running') { Restart-Service -Name 'zapret' -Force -ErrorAction SilentlyContinue }
''');
  }

  Future<void> ensureFirewallRules() async {
    final ports = <int>{..._readLocalPortsFromLog(), ...AppConstants.defaultUdpPorts}.toList()
      ..sort();
    final portListPs = ports.map((p) => "'$p'").join(',');
    final steamPath = await _querySteamPath();
    final installs = AppPaths.findAllWarframeInstalls(steamPath: steamPath);
    final programRules = StringBuffer();
    for (var i = 0; i < installs.length; i++) {
      final inst = installs[i];
      final suffix = i == 0 ? '' : '_${inst.tag}';
      final exeEsc = inst.exe.replaceAll("'", "''");
      final lEsc = inst.launcher.replaceAll("'", "''");
      programRules.writeln("""
if (Test-Path -LiteralPath '$exeEsc') {
  \$rules += @{ Name = 'WarframeBypass_Exe${suffix}_In';  Dir = 'Inbound';  Proto = \$null; Ports = \$null; Program = '$exeEsc' }
  \$rules += @{ Name = 'WarframeBypass_Exe${suffix}_Out'; Dir = 'Outbound'; Proto = \$null; Ports = \$null; Program = '$exeEsc' }
}
if (Test-Path -LiteralPath '$lEsc') {
  \$rules += @{ Name = 'WarframeBypass_Launcher${suffix}_In';  Dir = 'Inbound';  Proto = \$null; Ports = \$null; Program = '$lEsc' }
  \$rules += @{ Name = 'WarframeBypass_Launcher${suffix}_Out'; Dir = 'Outbound'; Proto = \$null; Ports = \$null; Program = '$lEsc' }
}""");
    }
    final res = await _runPs('''
\$udpPorts = @($portListPs)
\$rules = @(
  @{ Name = 'WarframeBypass_UDP_In';       Dir = 'Inbound';  Proto = 'UDP'; Ports = \$udpPorts; Program = \$null },
  @{ Name = 'WarframeBypass_UDP_Out';      Dir = 'Outbound'; Proto = 'UDP'; Ports = \$udpPorts; Program = \$null },
  @{ Name = 'WarframeBypass_TCP_Chat_In';  Dir = 'Inbound';  Proto = 'TCP'; Ports = @('6695-6710'); Program = \$null },
  @{ Name = 'WarframeBypass_TCP_Chat_Out'; Dir = 'Outbound'; Proto = 'TCP'; Ports = @('6695-6710'); Program = \$null }
)
$programRules
\$added = 0
foreach (\$r in \$rules) {
  if (Get-NetFirewallRule -Name \$r.Name -ErrorAction SilentlyContinue) { continue }
  \$p = @{ Name = \$r.Name; DisplayName = "Warframe Bypass: \$(\$r.Name)"; Direction = \$r.Dir; Action = 'Allow'; Profile = 'Any'; Enabled = 'True' }
  if (\$r.Proto) { \$p.Protocol = \$r.Proto; \$p.LocalPort = \$r.Ports }
  if (\$r.Program) { \$p.Program = \$r.Program }
  if (\$r.Proto -eq 'TCP' -and \$r.Dir -eq 'Outbound') { \$p.Remove('LocalPort'); \$p.RemotePort = \$r.Ports }
  New-NetFirewallRule @p -ErrorAction Stop | Out-Null
  \$added++
}
\$ssdp = Get-Service -Name 'SSDPSRV' -ErrorAction SilentlyContinue
if (\$ssdp -and \$ssdp.Status -ne 'Running') { Start-Service -Name 'SSDPSRV' -ErrorAction SilentlyContinue }
Write-Output "ADDED=\$added"
''');
    final m = RegExp(r'ADDED=(\d+)').firstMatch('${res.stdout}');
    final added = m != null ? int.tryParse(m.group(1)!) ?? 0 : 0;
    if (added > 0) {
      _ok('Брандмауэр: добавлено $added правил (UDP ${ports.join(',')}, TCP 6695-6710).');
    } else {
      _ok('Брандмауэр: правила уже на месте (UDP ${ports.join(',')}, TCP 6695-6710).');
    }
  }

  Future<void> rollbackAll() async {
    await stopTunnel();
    await _runPs(
      r"Get-NetFirewallRule -Name 'WarframeBypass_*' -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue",
    );
    _ok('Правила WarframeBypass_* удалены.');

    final zDir = await _findZapretDir(refresh: true);
    final bRoot = Directory(AppPaths.backupDir);
    if (zDir.isNotEmpty && bRoot.existsSync()) {
      final dirs = bRoot.listSync().whereType<Directory>().toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      if (dirs.isNotEmpty) {
        final oldest = dirs.first.path;
        final map = {
          'game_filter.enabled': '$zDir\\utils\\game_filter.enabled',
          'ipset-exclude-user.txt': '$zDir\\lists\\ipset-exclude-user.txt',
          'list-exclude-user.txt': '$zDir\\lists\\list-exclude-user.txt',
          'ipset-all.txt': '$zDir\\lists\\ipset-all.txt',
        };
        for (final entry in map.entries) {
          final src = File('$oldest\\${entry.key}');
          if (src.existsSync()) src.copySync(entry.value);
        }
        final imgBackup = File('${AppPaths.backupDir}\\service-imagepath.txt');
        if (imgBackup.existsSync()) {
          final origImg = imgBackup.readAsStringSync().trim();
          if (origImg.isNotEmpty) {
            final safeImg = origImg.replaceAll("'", "''");
            await _runPs('''
if (Get-Service -Name 'zapret' -ErrorAction SilentlyContinue) {
  Set-ItemProperty -LiteralPath '${AppConstants.zapretSvcKey}' -Name 'ImagePath' -Value '$safeImg'
}
''');
            _ok('Восстановлен исходный ImagePath службы zapret.');
          }
        }
        await _runPs(r'''
$zSvc = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
if ($zSvc -and $zSvc.Status -eq 'Running') { Restart-Service -Name 'zapret' -Force -ErrorAction SilentlyContinue }
''');
        _ok('Файлы Zapret восстановлены из бэкапа ${oldest.split('\\').last}.');
      }
    }
  }

  Future<void> launchWarframeAndWatch({
    required BypassMode mode,
    int launcherWaitSec = 90,
    bool autoStopOnGameExit = true,
  }) async {
    _watchdogMode = mode;
    final desiredModeStr = mode == BypassMode.relaysAndChat ? 'RELAYS' : 'CDN';
    final st = _loadState();
    final svcCheck = await _runPs(
      r"$s = Get-Service -Name 'AmneziaWGTunnel$wf_split' -ErrorAction SilentlyContinue; if ($s -and $s.Status -eq 'Running') { 'UP' }",
    );
    var tunnelOk = false;
    if ('${svcCheck.stdout}'.contains('UP') && st['Mode'] == desiredModeStr) {
      final ip = (await _resolveIpv4('content.warframe.com')).firstOrNull ?? '23.216.134.9';
      final cdn = await _testHttp(
        'https://content.warframe.com/dynamic/worldState.php',
        timeoutSec: 4,
        resolveArg: 'content.warframe.com:443:$ip',
      );
      if (cdn.ok) {
        _ok('wf_split ($desiredModeStr) уже активен и отвечает — сразу запускаю Warframe.');
        tunnelOk = true;
      }
    }
    if (!tunnelOk) {
      final ok = await startBypass(mode: mode);
      if (!ok) return;
    }
    final steamPath = await _querySteamPath();
    final wfPaths = AppPaths.findWarframeExecutables(steamPath: steamPath);
    final running = await _runPs(
      r"if (Get-Process -Name 'Warframe.x64' -ErrorAction SilentlyContinue) { 'YES' }",
    );
    if (!'${running.stdout}'.contains('YES')) {
      if (wfPaths.isSteam) {
        _info('Запускаю Warframe через Steam (steam://rungameid/${AppConstants.warframeSteamAppId})...');
        await Process.start(
          'cmd.exe',
          const ['/c', 'start', '', 'steam://rungameid/${AppConstants.warframeSteamAppId}'],
          mode: ProcessStartMode.detached,
        );
      } else if (File(wfPaths.launcher).existsSync()) {
        _info('Запускаю Warframe (Standalone)...');
        await Process.start(wfPaths.launcher, const [], mode: ProcessStartMode.detached);
      } else {
        _err('Warframe не найден ни в Steam, ни по пути ${wfPaths.launcher}');
        return;
      }
    } else {
      _info('Warframe (${wfPaths.edition}) уже запущен — включаю контроль туннеля.');
    }
    _sessionStart = DateTime.now();
    _watchdogTimer?.cancel();
    var seenGame = '${running.stdout}'.contains('YES');
    var ticks = 0;
    _watchdogTimer = Timer.periodic(const Duration(seconds: 5), (timer) async {
      if (_watchdogBusy) return;
      _watchdogBusy = true;
      try {
        ticks++;
        final chk = await _runPs(
          r"$g = Get-Process -Name 'Warframe.x64' -ErrorAction SilentlyContinue; $l = Get-Process -Name 'Launcher' -ErrorAction SilentlyContinue; if ($g) { 'GAME' } elseif ($l) { 'LAUNCH' } else { 'NONE' }",
        );
        final state = '${chk.stdout}'.trim();
        if (state == 'GAME') {
          seenGame = true;
          if (ticks % 12 == 0) {
            final ip = (await _resolveIpv4('content.warframe.com')).firstOrNull ?? '23.216.134.9';
            final cdn = await _testHttp(
              'https://content.warframe.com/dynamic/worldState.php',
              timeoutSec: 5,
              resolveArg: 'content.warframe.com:443:$ip',
            );
            if (!cdn.ok) {
              _warn('CDN отвалился — переподключаю wf_split...');
              await startBypass(mode: _watchdogMode);
            }
          }
        } else if (autoStopOnGameExit &&
            (seenGame ||
                (state == 'NONE' &&
                    DateTime.now().difference(_sessionStart!).inSeconds >
                        launcherWaitSec))) {
          timer.cancel();
          _info('Warframe закрыт — отключаю wf_split.');
          await stopTunnel();
        }
      } finally {
        _watchdogBusy = false;
      }
    });
  }

  void cancelWatchdog() {
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
  }

  Future<void> createDesktopShortcut() async {
    final exe = Platform.resolvedExecutable;
    final workDir = File(exe).parent.path;
    final icon = '$exe,0';
    await _runPs('''
\$ws = New-Object -ComObject WScript.Shell
\$sc = \$ws.CreateShortcut('${AppPaths.bypassShortcut.replaceAll("'", "''")}')
\$sc.TargetPath = '${exe.replaceAll("'", "''")}'
\$sc.WorkingDirectory = '${workDir.replaceAll("'", "''")}'
\$sc.IconLocation = '${icon.replaceAll("'", "''")}'
\$sc.Description = 'wf-split ${AppConstants.version}'
\$sc.Save()
''');
    _ok('Ярлык создан: ${AppPaths.bypassShortcut}');
  }

  static String formatBytes(int bytes) {
    if (bytes >= 1048576) return '${(bytes / 1048576).toStringAsFixed(2)}\u00A0MB';
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)}\u00A0KB';
    return '$bytes\u00A0B';
  }

  /// Scrubs private/public WireGuard keys, tokens, emails, and user profile path.
  static String redactText(String input, {String? userProfile}) {
    var out = input.replaceAllMapped(
      RegExp(
        r'((?:PrivateKey|PublicKey|PresharedKey)\s*=\s*)[A-Za-z0-9+/=]{20,}',
        caseSensitive: false,
      ),
      (m) => '${m.group(1)}[REDACTED]',
    );
    out = out.replaceAllMapped(
      RegExp(r'("(?:fcm_token|install_id)"\s*:\s*")[^"]+(")', caseSensitive: false),
      (m) => '${m.group(1)}[REDACTED]${m.group(2)}',
    );
    out = out.replaceAll(
      RegExp(r'\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b'),
      '[EMAIL]',
    );
    final profile = userProfile ?? AppPaths.userProfile;
    if (profile.isNotEmpty) {
      out = out.replaceAll(
        RegExp(RegExp.escape(profile), caseSensitive: false),
        '%USERPROFILE%',
      );
      final fwd = profile.replaceAll(r'\', '/');
      out = out.replaceAll(
        RegExp(RegExp.escape(fwd), caseSensitive: false),
        '%USERPROFILE%',
      );
    }
    return out;
  }

  /// Creates a single redacted diagnostic .txt bundle on Desktop for easy sharing.
  Future<String?> exportDiagnosticFile({
    AppSnapshot? snap,
    ServerScanResult? scan,
    required List<LogEntry> logs,
    required AppSettings settings,
  }) async {
    try {
      final sysRes = await _runPs(r'''
$os = (Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue)
"OS: $($os.Caption) Build $($os.BuildNumber) ($($os.OSArchitecture))"
$awgExe = 'C:\Program Files\AmneziaWG\amneziawg.exe'
if (Test-Path $awgExe) { "AmneziaWG FileVersion: $((Get-Item $awgExe).VersionInfo.FileVersion)" } else { "AmneziaWG: not at default path" }
"Services (AWG/WARP/Zapret):"
Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(AmneziaWG|CloudflareWARP|zapret|WinDivert)' } | ForEach-Object { "  $($_.Name) = $($_.Status) ($($_.StartType))" }
"Default IPv4 routes:"
Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | ForEach-Object { "  if=$($_.InterfaceAlias) nh=$($_.NextHop) rm=$($_.RouteMetric) im=$($_.InterfaceMetric)" }
"Default IPv6 routes:"
$r6 = @(Get-NetRoute -DestinationPrefix '::/0' -ErrorAction SilentlyContinue)
if ($r6.Count -eq 0) { "  none" } else { $r6 | ForEach-Object { "  if=$($_.InterfaceAlias) nh=$($_.NextHop)" } }
"DNS servers:"
Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.ServerAddresses.Count -gt 0 } | ForEach-Object { "  $($_.InterfaceAlias): $($_.ServerAddresses -join ', ')" }
"Zapret ImagePath:"
$ip = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\zapret' -ErrorAction SilentlyContinue).ImagePath
if ($ip) { "  $ip" } else { "  (service not installed)" }
"Firewall rules (WarframeBypass_*):"
$fw = @(Get-NetFirewallRule -Name 'WarframeBypass_*' -ErrorAction SilentlyContinue)
"  count=$($fw.Count) names=$($fw.Name -join ', ')"
''', timeoutSec: 15);

      final eeLines = <String>[];
      final eeFile = File(AppPaths.warframeLog);
      if (eeFile.existsSync()) {
        try {
          final raf = eeFile.openSync();
          final len = raf.lengthSync();
          const tailBytes = 131072;
          if (len > tailBytes) raf.setPositionSync(len - tailBytes);
          final chunk = utf8.decode(raf.readSync(len > tailBytes ? tailBytes : len), allowMalformed: true);
          raf.closeSync();
          final rx = RegExp(r'Strict|NAT|ERROR 10054|Address changed|test reply|UPnP|FailedToJoin|Network analysis', caseSensitive: false);
          final matched = chunk.split(RegExp(r'\r?\n')).where(rx.hasMatch).toList();
          eeLines.addAll(matched.length > 40 ? matched.sublist(matched.length - 40) : matched);
        } catch (e) {
          eeLines.add('EE.log read error: $e');
        }
      } else {
        eeLines.add('EE.log not found');
      }

      final zFiles = StringBuffer();
      if (snap != null && snap.zapret.installed) {
        for (final rel in const [
          r'utils\game_filter.enabled',
          r'lists\ipset-exclude-user.txt',
          r'lists\list-exclude-user.txt',
        ]) {
          final f = File('${snap.zapret.dir}\\$rel');
          zFiles.writeln('  [$rel]');
          if (f.existsSync()) {
            zFiles.writeln(f.readAsStringSync().trim());
          } else {
            zFiles.writeln('  (missing)');
          }
        }
      }

      final now = DateTime.now();
      String two(int n) => n.toString().padLeft(2, '0');
      final stamp =
          '${now.year}${two(now.month)}${two(now.day)}-${two(now.hour)}${two(now.minute)}${two(now.second)}';
      final outPath = '${AppPaths.desktopDir}\\wf-split-diag-$stamp.txt';

      final sb = StringBuffer()
        ..writeln('=== wf-split ${AppConstants.version} diagnostic bundle ===')
        ..writeln('Generated: ${now.toIso8601String()}')
        ..writeln('')
        ..writeln('=== SYSTEM ===')
        ..writeln('${sysRes.stdout}'.trim())
        ..writeln('');

      if (snap != null) {
        sb
          ..writeln('=== SNAPSHOT ===')
          ..writeln('Split-tunnel: ${snap.tunnel.running ? 'ON' : 'OFF'} cfg=${snap.tunnel.configName} mode=${snap.tunnel.mode} hs=${snap.tunnel.handshakeText} rx=${snap.tunnel.rxBytes} tx=${snap.tunnel.txBytes}')
          ..writeln('Routes: ${snap.tunnel.routes.join(', ')}')
          ..writeln('Other AWG: ${snap.tunnel.otherTunnels.join(', ')}')
          ..writeln('WARP full: ${snap.warpFullConnected} (${snap.warpStatusText})')
          ..writeln('Zapret: installed=${snap.zapret.installed} v2=${snap.zapret.isV2} running=${snap.zapret.running} safe=${snap.zapret.safe} ipset=${snap.zapret.ipsetStatus} backup=${snap.zapret.hasBackup}')
          ..writeln('NAT: ${snap.nat.status} server=${snap.nat.serverBind} client=${snap.nat.clientBind} err10054=${snap.nat.errors10054} unacked=${snap.nat.unackedBinds}')
          ..writeln('Warframe: running=${snap.warframeRunning} exe=${snap.warframeExe}')
          ..writeln('Configs: total=${snap.configs.length} vault=${snap.vaultCount} local=${snap.localConfigsCount}')
          ..writeln('');

        if (snap.configs.isNotEmpty) {
          sb.writeln('=== CONFIGS (NO KEYS) ===');
          for (final c in snap.configs) {
            sb.writeln('  ${c.name} | ${c.endpoint} | ping=${c.pingMs}ms | Jc=${c.jc} (${c.jmin}-${c.jmax}) | I1=${c.i1Label} | KA=${c.keepalive} | 3.1=${c.isAwg3} | src=${c.source}');
          }
          sb.writeln('');
        }
      }

      if (zFiles.isNotEmpty) {
        sb
          ..writeln('=== ZAPRET FILES ===')
          ..writeln(zFiles.toString().trim())
          ..writeln('');
      }

      sb
        ..writeln('=== SETTINGS ===')
        ..writeln('accent=${settings.accentKey} tray=${settings.minimizeToTray} updates=${settings.checkUpdatesOnStart} mode=${settings.defaultBypassMode.name} wait=${settings.launcherWaitSec}s autoStop=${settings.autoStopOnGameExit} mimic=${settings.preferredMimic} rpc=${settings.discordRpcEnabled} clientId=${settings.discordClientId.isEmpty ? 'empty' : 'set'}')
        ..writeln('');

      if (scan != null) {
        sb.writeln('=== SERVER SCAN ===');
        for (final e in scan.endpoints) {
          sb.writeln('  ${e.target.name}: ok=${e.ok} HTTP=${e.code} ${e.ms}ms [${e.ips.join(', ')}]');
        }
        sb.writeln('  IRC Chat: ${scan.chat.ip}:${scan.chat.port} ok=${scan.chat.ok}');
        for (final p in scan.pings) {
          sb.writeln('  PING ${p.label} (${p.ip}): ok=${p.ok} ${p.ms.toStringAsFixed(1)}ms');
        }
        sb.writeln('');
      }

      sb
        ..writeln('=== EE.LOG (LAST 40 NAT/NET LINES) ===')
        ..writeln(eeLines.join('\n'))
        ..writeln('')
        ..writeln('=== APP LOGS (LAST 200) ===')
        ..writeln(
          logs
              .skip(logs.length > 200 ? logs.length - 200 : 0)
              .map((e) => '${e.formattedTime}  ${e.level.padRight(4)}  ${e.message}')
              .join('\n'),
        );

      final redacted = redactText(sb.toString());
      File(outPath).writeAsStringSync(redacted, encoding: utf8);
      _ok('Файл диагностики сохранён (ключи и профиль скрыты): $outPath');
      await Process.start('explorer.exe', ['/select,$outPath'], mode: ProcessStartMode.detached);
      return outPath;
    } catch (e) {
      _err('Ошибка экспорта диагностики: $e');
      return null;
    }
  }

  static bool isNewerVersion(String latestTag, String currentVersion) {
    List<int> parse(String v) => v
        .replaceFirst(RegExp(r'^v', caseSensitive: false), '')
        .split('.')
        .map((p) => int.tryParse(p.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();
    final a = parse(latestTag);
    final b = parse(currentVersion);
    final len = a.length > b.length ? a.length : b.length;
    for (var i = 0; i < len; i++) {
      final av = i < a.length ? a[i] : 0;
      final bv = i < b.length ? b[i] : 0;
      if (av != bv) return av > bv;
    }
    return false;
  }

  /// Silently checks GitHub Releases API once; returns (tag, url) only if newer.
  Future<({String tag, String url})?> checkLatestRelease() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await client.getUrl(Uri.parse(AppConstants.githubLatestReleaseApi));
      req.headers.set('User-Agent', 'wf-split/${AppConstants.version}');
      req.headers.set('Accept', 'application/vnd.github+json');
      final res = await req.close().timeout(const Duration(seconds: 5));
      if (res.statusCode != 200) return null;
      final body = await res.transform(utf8.decoder).join();
      final json = jsonDecode(body) as Map<String, dynamic>;
      final tag = (json['tag_name'] as String?)?.trim() ?? '';
      final url = (json['html_url'] as String?)?.trim() ?? AppConstants.githubReleasesUrl;
      if (tag.isNotEmpty && isNewerVersion(tag, AppConstants.version)) {
        return (tag: tag, url: url);
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
