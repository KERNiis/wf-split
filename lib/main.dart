import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'models/models.dart';
import 'models/settings.dart';
import 'services/backend.dart';
import 'services/native_bridge.dart';
import 'services/paths.dart';
import 'services/warp_generator.dart';
import 'widgets/components.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(WfBypassApp(initialArgs: args));
}

class WfBypassApp extends StatefulWidget {
  const WfBypassApp({super.key, this.initialArgs = const []});

  final List<String> initialArgs;

  @override
  State<WfBypassApp> createState() => _WfBypassAppState();
}

class _WfBypassAppState extends State<WfBypassApp> {
  late AppSettings _settings;

  @override
  void initState() {
    super.initState();
    _settings = AppSettings.loadFromFile(AppPaths.settingsFile);
    AppColors.applyPreset(AccentPreset.byKey(_settings.accentKey));
    NativeBridge.setMinimizeToTray(_settings.minimizeToTray);
  }

  void _updateSettings(AppSettings next) {
    setState(() {
      _settings = next;
      AppColors.applyPreset(AccentPreset.byKey(next.accentKey));
    });
    try {
      next.saveToFile(AppPaths.settingsFile);
    } catch (_) {}
    NativeBridge.setMinimizeToTray(next.minimizeToTray);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'wf-split ${AppConstants.version}',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: AppColors.bg,
        fontFamily: AppFonts.body,
        colorScheme: ColorScheme.dark(
          surface: AppColors.surface,
          primary: AppColors.accent,
          onPrimary: AppColors.bg,
          onSurface: AppColors.text,
          error: AppColors.bad,
        ),
        scrollbarTheme: ScrollbarThemeData(
          thumbColor: WidgetStateProperty.all(const Color(0xFF3B3529)),
          thickness: WidgetStateProperty.all(6),
          radius: const Radius.circular(99),
        ),
      ),
      home: HomeScreen(
        initialArgs: widget.initialArgs,
        settings: _settings,
        onSettingsChanged: _updateSettings,
      ),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.initialArgs = const [],
    required this.settings,
    required this.onSettingsChanged,
  });

  final List<String> initialArgs;
  final AppSettings settings;
  final ValueChanged<AppSettings> onSettingsChanged;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final BypassBackend _backend;
  final List<LogEntry> _logs = [];
  final ScrollController _logCtrl = ScrollController();
  late final TextEditingController _discordIdCtrl;
  final int _sessionStartUnix = DateTime.now().millisecondsSinceEpoch ~/ 1000;

  NavSection _section = NavSection.overview;
  AppSnapshot? _snap;
  ServerScanResult? _scan;
  ({String tag, String url})? _updateInfo;
  String _discordStatus = 'выключено';
  bool _busy = false;
  bool _scanning = false;
  bool _refreshing = false;
  bool _autoArgHandled = false;
  String _busyTask = '';

  AppSettings get _settings => widget.settings;

  @override
  void initState() {
    super.initState();
    _backend = BypassBackend(onLog: _appendLog);
    _discordIdCtrl = TextEditingController(text: _settings.discordClientId);
    _init();
  }

  Future<void> _init() async {
    await _refresh();
    await _syncDiscordRpc();
    if (_settings.checkUpdatesOnStart) {
      _backend.checkLatestRelease().then((info) {
        if (mounted && info != null) {
          setState(() => _updateInfo = info);
        }
      });
    }
    if (!_autoArgHandled && widget.initialArgs.isNotEmpty) {
      _autoArgHandled = true;
      final flags = widget.initialArgs.map((e) => e.toLowerCase()).toSet();
      if (flags.contains('--play')) {
        final mode = flags.contains('--relays')
            ? BypassMode.relaysAndChat
            : _settings.defaultBypassMode;
        await _runAction(
          'Launch',
          () => _backend.launchWarframeAndWatch(
            mode: mode,
            launcherWaitSec: _settings.launcherWaitSec,
            autoStopOnGameExit: _settings.autoStopOnGameExit,
          ),
        );
      } else if (flags.contains('--relays')) {
        await _runAction(
          'Relays',
          () => _backend.startBypass(mode: BypassMode.relaysAndChat),
        );
      } else if (flags.contains('--cdn')) {
        await _runAction(
          'CDN',
          () => _backend.startBypass(mode: BypassMode.cdnOnly),
        );
      }
    }
  }

  Future<void> _syncDiscordRpc() async {
    if (!_settings.discordRpcEnabled) {
      await NativeBridge.clearDiscordRpc();
      if (mounted) setState(() => _discordStatus = 'выключено');
      return;
    }
    if (_settings.discordClientId.trim().isEmpty) {
      await NativeBridge.clearDiscordRpc();
      if (mounted) setState(() => _discordStatus = 'не указан Client ID');
      return;
    }
    final s = _snap;
    final details = s?.warframeRunning == true
        ? 'Warframe · без Strict NAT'
        : 'wf-split ${AppConstants.version} · обход ТСПУ';
    final modeText = s?.tunnel.mode == 'RELAYS' ? 'CDN + релеи' : 'CDN';
    final natText = (s != null && s.nat.status != 'UNKNOWN')
        ? ' · NAT ${s.nat.status}'
        : '';
    final state = s?.tunnel.running == true
        ? 'wf_split: ON ($modeText)$natText'
        : 'Низкий пинг · открытый NAT';
    final status = await NativeBridge.updateDiscordRpc(
      clientId: _settings.discordClientId,
      details: details,
      state: state,
      startTimestamp: _sessionStartUnix,
      btn1Label: 'wf-split на GitHub',
      btn1Url: 'https://github.com/KERNiis/wf-split',
      btn2Label: 'Скачать релиз',
      btn2Url: 'https://github.com/KERNiis/wf-split/releases/latest',
    );
    final label = switch (status) {
      'ok' => 'подключено',
      'no_discord' => 'Discord не найден',
      'no_client_id' => 'не указан Client ID',
      _ => 'ошибка IPC',
    };
    if (mounted) setState(() => _discordStatus = label);
  }

  MimicProfile? _selectedMimic() => switch (_settings.preferredMimic) {
        'stun' => MimicProfile.stun,
        'quic' => MimicProfile.quic,
        'sip' => MimicProfile.sip,
        'dns' => MimicProfile.dns,
        _ => null,
      };

  void _applySettings(AppSettings next, {bool syncRpc = false}) {
    widget.onSettingsChanged(next);
    if (syncRpc) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncDiscordRpc());
    }
  }

  @override
  void dispose() {
    _backend.cancelWatchdog();
    NativeBridge.clearDiscordRpc();
    _discordIdCtrl.dispose();
    _logCtrl.dispose();
    super.dispose();
  }

  void _appendLog(String level, String message) {
    if (!mounted) return;
    setState(() {
      _logs.add(LogEntry(time: DateTime.now(), level: level, message: message));
      if (_logs.length > 500) {
        _logs.removeRange(0, _logs.length - 500);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_logCtrl.hasClients) {
        _logCtrl.jumpTo(_logCtrl.position.maxScrollExtent);
      }
    });
  }

  Future<void> _refresh({bool pingConfigs = false}) async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      final snap = await _backend.loadSnapshot(pingConfigs: pingConfigs);
      if (mounted) {
        setState(() => _snap = snap);
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _runAction(String taskName, Future<void> Function() fn) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyTask = taskName;
    });
    try {
      await fn();
    } catch (e) {
      _appendLog('ERR', '$e');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyTask = '';
        });
      }
      await _refresh();
      await _syncDiscordRpc();
    }
  }

  Future<void> _runScan() async {
    if (_scanning) return;
    setState(() => _scanning = true);
    try {
      final res = await _backend.runServerScan();
      if (mounted) setState(() => _scan = res);
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Row(
        children: [
          _buildSidebar(),
          _buildSoftSidebarDivider(),
          Expanded(
            child: Column(
              children: [
                _buildTopBar(),
                Container(
                  height: 1,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [
                        Colors.transparent,
                        AppColors.border,
                        AppColors.border,
                      ],
                      stops: [0.0, 0.14, 1.0],
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: _buildCurrentView(),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Soft feathered blur transition instead of a hard 1px vertical seam.
  Widget _buildSoftSidebarDivider() {
    return SizedBox(
      width: 24,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [
                  AppColors.sidebar,
                  Color(0xFF15120D),
                  AppColors.bg,
                ],
                stops: [0.0, 0.45, 1.0],
              ),
            ),
          ),
          // Subtle blurred bronze sheen dissolving toward top and bottom edges.
          Center(
            child: Container(
              width: 1,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    AppColors.borderAccent.withValues(alpha: 0.42),
                    AppColors.borderAccent.withValues(alpha: 0.42),
                    Colors.transparent,
                  ],
                  stops: const [0.0, 0.22, 0.78, 1.0],
                ),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.accentMuted.withValues(alpha: 0.16),
                    blurRadius: 14,
                    spreadRadius: 2,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSidebar() {
    return Container(
      width: 212,
      color: AppColors.sidebar,
      padding: const EdgeInsets.fromLTRB(14, 22, 14, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const FramedEmblem(size: 52),
                const SizedBox(height: 14),
                Text(
                  'WARFRAME',
                  style: AppFonts.title(
                    size: 13.5,
                    weight: 700,
                    letterSpacing: 1.2,
                    color: AppColors.accent,
                  ),
                ),
                const SizedBox(height: 3),
                const Text(
                  'wf-split ${AppConstants.version}',
                  style: TextStyle(
                    fontFamily: AppFonts.mono,
                    fontSize: 11,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 26),
          _navItem(NavSection.overview, Icons.tune_rounded, 'Обзор'),
          _navItem(NavSection.servers, Icons.dns_outlined, 'Серверы'),
          _navItem(NavSection.configs, Icons.vpn_key_outlined, 'Конфиги'),
          _navItem(NavSection.zapret, Icons.shield_outlined, 'Zapret'),
          _navItem(NavSection.log, Icons.terminal_rounded, 'Лог'),
          _navItem(NavSection.settings, Icons.settings_outlined, 'Настройки'),
          const Spacer(),
          if (_updateInfo != null) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Material(
                color: const Color(0xFF1F1B14),
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => _backend.openUrl(_updateInfo!.url),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.borderAccent),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.upgrade_rounded, size: 14, color: AppColors.accent),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Доступна ${_updateInfo!.tag}',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: AppColors.accent,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
          Container(height: 1, color: AppColors.border),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StatusDotText(
                  text: _snap?.tunnel.running == true ? 'wf_split: ON' : 'wf_split: OFF',
                  tone: _snap?.tunnel.running == true ? StatusTone.ok : StatusTone.idle,
                ),
                const SizedBox(height: 6),
                const Text(
                  'P2P UDP 4950-4995 напрямую',
                  style: TextStyle(fontSize: 10.5, color: AppColors.textMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _navItem(NavSection section, IconData icon, String label) {
    final active = _section == section;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: active ? AppColors.surfaceHover : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          hoverColor: AppColors.surface,
          onTap: () => setState(() => _section = section),
          child: Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: active ? AppColors.borderAccent : Colors.transparent,
                width: 1,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: active ? AppColors.accent : AppColors.textMuted,
                ),
                const SizedBox(width: 10),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                    color: active ? AppColors.accent : AppColors.textSub,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    final title = switch (_section) {
      NavSection.overview => 'Обзор',
      NavSection.servers => 'Серверы и NAT',
      NavSection.configs => 'Конфиги WARP / AWG',
      NavSection.zapret => 'Zapret и брандмауэр',
      NavSection.log => 'Лог',
      NavSection.settings => 'Настройки',
    };
    return Container(
      height: 60,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      color: AppColors.bg,
      child: Row(
        children: [
          Text(
            title,
            style: AppFonts.title(
              size: 15,
              weight: 600,
              letterSpacing: -0.2,
              color: AppColors.text,
            ),
          ),
          if (_busy && _busyTask.isNotEmpty) ...[
            const SizedBox(width: 14),
            SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 1.5, color: AppColors.accent),
            ),
            const SizedBox(width: 8),
            Text(
              _busyTask,
              style: const TextStyle(
                fontFamily: 'Consolas',
                fontSize: 11.5,
                color: AppColors.textSub,
              ),
            ),
          ],
          const Spacer(),
          FlatButton(
            label: 'Ярлык',
            icon: Icons.shortcut_rounded,
            onPressed: _busy
                ? null
                : () => _runAction('Ярлык...', _backend.createDesktopShortcut),
          ),
          const SizedBox(width: 8),
          FlatButton(
            label: 'Обновить',
            icon: Icons.refresh_rounded,
            busy: _refreshing,
            onPressed: _busy ? null : () => _refresh(pingConfigs: _section == NavSection.configs),
          ),
        ],
      ),
    );
  }

  Widget _buildCurrentView() {
    final snap = _snap;
    if (snap == null) {
      return Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 1.8, color: AppColors.accent),
        ),
      );
    }
    return switch (_section) {
      NavSection.overview => _buildOverview(snap),
      NavSection.servers => _buildServers(snap),
      NavSection.configs => _buildConfigs(snap),
      NavSection.zapret => _buildZapret(snap),
      NavSection.log => _buildLogView(),
      NavSection.settings => _buildSettings(),
    };
  }

  Widget _buildOverview(AppSnapshot snap) {
    final tunTone = !snap.awgInstalled
        ? StatusTone.bad
        : (snap.tunnel.running ? StatusTone.ok : StatusTone.idle);
    final tunVal = !snap.awgInstalled
        ? 'AmneziaWG не найден'
        : (snap.tunnel.running ? 'ON' : 'OFF');
    final hsLabel = snap.tunnel.handshakeText == 'нет'
        ? 'ожидание handshake'
        : snap.tunnel.handshakeText;
    final tunSub = snap.tunnel.running
        ? '${snap.tunnel.configName} · $hsLabel'
        : 'маршрут не активен';

    final zapTone = !snap.zapret.installed
        ? StatusTone.warn
        : (snap.zapret.safe ? StatusTone.ok : StatusTone.bad);
    final zapVal = !snap.zapret.installed
        ? 'не найден'
        : (snap.zapret.safe ? 'SAFE' : 'CONFLICT');
    final zapSub = snap.zapret.installed
        ? '${snap.zapret.running ? 'running' : 'stopped'} · IPSet ${snap.zapret.ipsetStatus}'
        : 'опционально';

    final natTone = switch (snap.nat.status) {
      'OPEN' => StatusTone.ok,
      'SYMMETRIC' || 'STRICT' => StatusTone.warn,
      _ => StatusTone.idle,
    };
    final natVal = snap.nat.status == 'UNKNOWN' ? 'нет данных' : snap.nat.status;
    final natSub = snap.nat.serverBind.isNotEmpty
        ? '${snap.nat.serverPort} / ${snap.nat.clientPort}'
        : 'порты ${snap.nat.localPorts.join(', ')}';

    final warpTone = snap.warpFullConnected ? StatusTone.bad : StatusTone.ok;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!snap.awgInstalled || !snap.zapret.installed) ...[
          _buildMissingDepsBanner(snap),
          const SizedBox(height: 14),
        ],
        if (snap.tunnel.otherTunnels.isNotEmpty) ...[
          FlatPanel(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            borderColor: const Color(0xFF5A4924),
            child: Row(
              children: [
                const Icon(Icons.warning_amber_rounded, size: 16, color: AppColors.warn),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Запущен сторонний туннель AmneziaWG: ${snap.tunnel.otherTunnels.join(', ')}. Два туннеля сразу ломают DNS и интернет.',
                    style: const TextStyle(fontSize: 12, color: AppColors.warn),
                  ),
                ),
                const SizedBox(width: 10),
                FlatButton(
                  label: 'Выключить',
                  danger: true,
                  onPressed: _busy
                      ? null
                      : () => _runAction(
                            'StopOther',
                            _backend.stopOtherAmneziaTunnels,
                          ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        const SectionLabel('Состояние'),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: MetricTile(
                label: 'Split-tunnel',
                value: tunVal,
                sub: tunSub,
                tone: tunTone,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: MetricTile(
                label: 'Zapret',
                value: zapVal,
                sub: zapSub,
                tone: zapTone,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: MetricTile(
                label: 'NAT (EE.log)',
                value: natVal,
                sub: natSub,
                tone: natTone,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: MetricTile(
                label: 'Cloudflare WARP',
                value: snap.warpFullConnected ? 'FULL (мешает)' : 'OFF',
                sub: snap.warpFullConnected ? 'будет отключён' : 'ок',
                tone: warpTone,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: MetricTile(
                label: 'Warframe',
                value: snap.warframeRunning ? 'RUNNING' : 'closed',
                sub: 'UDP ${snap.nat.localPorts.join(', ')}',
                tone: snap.warframeRunning ? StatusTone.ok : StatusTone.idle,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: MetricTile(
                label: 'Конфиги',
                value: '${snap.configs.length} шт.',
                sub: 'Vault ${snap.vaultCount} · configs\\ ${snap.localConfigsCount}',
                tone: snap.configs.isNotEmpty ? StatusTone.ok : StatusTone.warn,
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        const SectionLabel('Действия'),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FlatButton(
              label: 'Обход + Warframe',
              primary: true,
              icon: Icons.play_arrow_rounded,
              busy: _busy && _busyTask == 'Launch',
              onPressed: _busy
                  ? null
                  : () => _runAction(
                        'Launch',
                        () => _backend.launchWarframeAndWatch(
                          mode: _settings.defaultBypassMode,
                          launcherWaitSec: _settings.launcherWaitSec,
                          autoStopOnGameExit: _settings.autoStopOnGameExit,
                        ),
                      ),
            ),
            FlatButton(
              label: 'Только CDN',
              icon: Icons.bolt_rounded,
              busy: _busy && _busyTask == 'CDN',
              onPressed: _busy
                  ? null
                  : () => _runAction(
                        'CDN',
                        () => _backend.startBypass(mode: BypassMode.cdnOnly),
                      ),
            ),
            FlatButton(
              label: 'CDN + релеи и чат',
              icon: Icons.hub_outlined,
              busy: _busy && _busyTask == 'Relays',
              onPressed: _busy
                  ? null
                  : () => _runAction(
                        'Relays',
                        () => _backend.startBypass(mode: BypassMode.relaysAndChat),
                      ),
            ),
            FlatButton(
              label: 'Остановить',
              icon: Icons.stop_rounded,
              danger: snap.tunnel.running,
              busy: _busy && _busyTask == 'Stop',
              onPressed: _busy
                  ? null
                  : () => _runAction('Stop', () async {
                        _backend.cancelWatchdog();
                        await _backend.stopTunnel();
                      }),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          snap.tunnel.running && snap.tunnel.routes.isNotEmpty
              ? 'Маршруты wf_split: ${snap.tunnel.routes.join(', ')}  ·  RX ${BypassBackend.formatBytes(snap.tunnel.rxBytes)} / TX ${BypassBackend.formatBytes(snap.tunnel.txBytes)}'
              : '«Обход + Warframe» включает wf_split (23.216.134.0/24, OPEN NAT) и сразу открывает игру. «CDN + релеи и чат» добавляет 172.232.0.0/13 — может дать Strict NAT.',
          style: const TextStyle(
            fontFamily: 'Consolas',
            fontSize: 11,
            color: AppColors.textMuted,
          ),
        ),
        const SizedBox(height: 20),
        SectionLabel(
          'Последние события',
          trailing: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() => _section = NavSection.log),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Text(
                'весь лог',
                style: TextStyle(fontSize: 11, color: AppColors.textSub),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: FlatPanel(
            padding: const EdgeInsets.all(12),
            child: _logs.isEmpty
                ? const Align(
                    alignment: Alignment.topLeft,
                    child: Text(
                      'Готово. Выбери действие выше.',
                      style: TextStyle(
                        fontFamily: 'Consolas',
                        fontSize: 11.5,
                        color: AppColors.textMuted,
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _logCtrl,
                    itemCount: _logs.length,
                    itemBuilder: (_, i) => LogLine(_logs[i]),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildMissingDepsBanner(AppSnapshot snap) {
    return FlatPanel(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      borderColor: const Color(0xFF5A4924),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded, size: 16, color: AppColors.warn),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              !snap.awgInstalled
                  ? 'AmneziaWG не установлен. Без него сплит-туннель не запустится.'
                  : 'Zapret не найден (нужен только если пользуешься им для Discord/YouTube).',
              style: const TextStyle(fontSize: 12, color: AppColors.text),
            ),
          ),
          const SizedBox(width: 10),
          if (!snap.awgInstalled)
            FlatButton(
              label: 'Скачать AmneziaWG',
              onPressed: () => _backend.openUrl(AppConstants.amneziaWgUrl),
            ),
          if (snap.awgInstalled && !snap.zapret.installed)
            FlatButton(
              label: 'Скачать Zapret',
              onPressed: () => _backend.openUrl(AppConstants.zapretUrl),
            ),
        ],
      ),
    );
  }

  Widget _buildServers(AppSnapshot snap) {
    final nat = snap.nat;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: FlatPanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SectionLabel('NAT / EE.log'),
                    const SizedBox(height: 8),
                    Text(
                      '${nat.status}  ·  server: ${nat.serverBind.isEmpty ? '-' : nat.serverBind}  ·  client: ${nat.clientBind.isEmpty ? '-' : nat.clientBind}',
                      style: const TextStyle(
                        fontFamily: 'Consolas',
                        fontSize: 12,
                        color: AppColors.text,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'ERROR 10054: ${nat.errors10054}   ·   unacked NAT binds: ${nat.unackedBinds}   ·   IPv6: ${snap.hasIpv6DefaultRoute ? 'есть маршрут (!)' : 'нет'}',
                      style: const TextStyle(
                        fontFamily: 'Consolas',
                        fontSize: 11,
                        color: AppColors.textSub,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            FlatButton(
              label: 'Проверить всё',
              primary: true,
              icon: Icons.radar_rounded,
              busy: _scanning,
              onPressed: _scanning ? null : _runScan,
            ),
          ],
        ),
        const SizedBox(height: 16),
        Expanded(
          child: _scan == null
              ? const FlatPanel(
                  child: Center(
                    child: Text(
                      'Нажми «Проверить всё», чтобы снять HTTP/TCP и ICMP-пинг.',
                      style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
                    ),
                  ),
                )
              : ListView(
                  children: [
                    const SectionLabel('HTTP / TCP'),
                    const SizedBox(height: 8),
                    FlatPanel(
                      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
                      child: Column(
                        children: [
                          for (final e in _scan!.endpoints) _endpointRow(e),
                          const Divider(color: AppColors.border, height: 12),
                          _chatRow(_scan!.chat),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    const SectionLabel('ICMP Ping'),
                    const SizedBox(height: 8),
                    FlatPanel(
                      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
                      child: Column(
                        children: [
                          for (final p in _scan!.pings)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              child: Row(
                                children: [
                                  StatusDotText(
                                    text: p.ok ? '${p.ms.toStringAsFixed(1)} ms' : 'timeout',
                                    tone: p.ok
                                        ? (p.ms < 60 ? StatusTone.ok : StatusTone.warn)
                                        : StatusTone.bad,
                                  ),
                                  const SizedBox(width: 16),
                                  Text(
                                    p.label,
                                    style: const TextStyle(fontSize: 12.5, color: AppColors.text),
                                  ),
                                  const Spacer(),
                                  Text(
                                    p.ip,
                                    style: const TextStyle(
                                      fontFamily: 'Consolas',
                                      fontSize: 11.5,
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _endpointRow(EndpointResult e) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 82,
            child: StatusDotText(
              text: e.ok ? 'HTTP ${e.code}' : 'TIMEOUT',
              tone: e.ok ? StatusTone.ok : StatusTone.bad,
            ),
          ),
          SizedBox(
            width: 68,
            child: Text(
              '${e.ms} ms',
              style: const TextStyle(
                fontFamily: 'Consolas',
                fontSize: 11.5,
                color: AppColors.textSub,
              ),
            ),
          ),
          Expanded(
            child: Text(
              e.target.name,
              style: const TextStyle(fontSize: 12.5, color: AppColors.text),
            ),
          ),
          Text(
            e.ips.isEmpty ? '-' : e.ips.join(', '),
            style: const TextStyle(
              fontFamily: 'Consolas',
              fontSize: 11,
              color: AppColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }

  Widget _chatRow(ChatCheckResult chat) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 82,
            child: StatusDotText(
              text: chat.ok ? 'TCP OK' : 'TCP FAIL',
              tone: chat.ok ? StatusTone.ok : StatusTone.bad,
            ),
          ),
          const SizedBox(width: 68),
          const Expanded(
            child: Text(
              'Warframe IRC Chat',
              style: TextStyle(fontSize: 12.5, color: AppColors.text),
            ),
          ),
          Text(
            '${chat.ip}:${chat.port}',
            style: const TextStyle(
              fontFamily: 'Consolas',
              fontSize: 11,
              color: AppColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConfigs(AppSnapshot snap) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FlatButton(
              label: 'Сгенерировать WARP',
              primary: true,
              icon: Icons.add_rounded,
              busy: _busy && _busyTask == 'WARP',
              onPressed: _busy
                  ? null
                  : () => _runAction(
                        'WARP',
                        () => _backend.generateAutoWarpConfig(
                          saveToLocalFolder: _settings.saveGeneratedToLocal,
                          preferredMimic: _selectedMimic(),
                        ),
                      ),
            ),
            FlatButton(
              label: 'Синхронизировать Vault',
              icon: Icons.sync_rounded,
              onPressed: _busy
                  ? null
                  : () => _runAction('Vault', () => _backend.syncVault()),
            ),
            FlatButton(
              label: 'Открыть configs\\',
              icon: Icons.folder_open_outlined,
              onPressed: () => _backend.openFolder(AppPaths.localConfigsDir),
            ),
            FlatButton(
              label: 'Пинг эндпоинтов',
              icon: Icons.speed_rounded,
              onPressed: _busy ? null : () => _refresh(pingConfigs: true),
            ),
          ],
        ),
        const SizedBox(height: 14),
        const Text(
          'Один ключ = одно устройство. Свои .conf кентам не передавай — у них батник/приложение сделает отдельные.',
          style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: snap.configs.isEmpty
              ? const FlatPanel(
                  child: Center(
                    child: Text(
                      'Конфигов нет. Нажми «Сгенерировать WARP».',
                      style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
                    ),
                  ),
                )
              : FlatPanel(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: ListView.separated(
                    itemCount: snap.configs.length,
                    separatorBuilder: (_, _) =>
                        const Divider(color: AppColors.border, height: 1),
                    itemBuilder: (_, i) {
                      final c = snap.configs[i];
                      final pingTxt = c.pingMs < 9999 ? '${c.pingMs} ms' : '-';
                      final pingTone = c.pingMs < 60
                          ? StatusTone.ok
                          : (c.pingMs < 9999 ? StatusTone.warn : StatusTone.idle);
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(
                                        c.name,
                                        style: const TextStyle(
                                          fontFamily: 'Consolas',
                                          fontSize: 12.5,
                                          color: AppColors.text,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      if (c.isAwg3) ...[
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 7, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF1F1B14),
                                            border: Border.all(color: AppColors.borderAccent),
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            '3.1',
                                            style: TextStyle(
                                              fontFamily: 'Consolas',
                                              fontSize: 9.5,
                                              color: AppColors.accent,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${c.endpoint}  ·  ${c.source}',
                                    style: const TextStyle(
                                      fontFamily: 'Consolas',
                                      fontSize: 11,
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            SizedBox(
                              width: 115,
                              child: Text(
                                'I1: ${c.i1Label}\nKA: ${c.keepalive}',
                                style: const TextStyle(
                                  fontFamily: 'Consolas',
                                  fontSize: 10.5,
                                  color: AppColors.textSub,
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 95,
                              child: Text(
                                'Jc: ${c.jc}\n${c.jmin}-${c.jmax}',
                                style: const TextStyle(
                                  fontFamily: 'Consolas',
                                  fontSize: 10.5,
                                  color: AppColors.textSub,
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 72,
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: StatusDotText(text: pingTxt, tone: pingTone),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildZapret(AppSnapshot snap) {
    final z = snap.zapret;
    return ListView(
      children: [
        FlatPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionLabel('Zapret'),
              const SizedBox(height: 10),
              _kvRow('Путь', z.installed ? z.dir : 'не найден'),
              _kvRow('Версия', z.installed ? (z.isV2 ? 'Zapret 2.0 (winws2.exe)' : 'Zapret 1.x (winws.exe)') : '-'),
              _kvRow('Процесс', z.running ? 'running (PID ${z.pids.join(', ')})' : 'stopped'),
              _kvRow('GameFilter', z.safe ? 'SAFE (исключены 4950-4995, 6695-6710)' : 'CONFLICT'),
              _kvRow('IPSet', z.ipsetStatus),
              _kvRow('Бэкап', z.hasBackup ? z.latestBackupName : 'нет'),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FlatButton(
                    label: 'Починить порты и исключения',
                    primary: true,
                    icon: Icons.build_outlined,
                    busy: _busy && _busyTask == 'ZapretFix',
                    onPressed: _busy || !z.installed
                        ? null
                        : () => _runAction('ZapretFix', () => _backend.fixZapret()),
                  ),
                  FlatButton(
                    label: z.ipsetStatus == 'ANY' ? 'IPSet -> LOADED' : 'IPSet -> ANY',
                    icon: Icons.swap_horiz_rounded,
                    busy: _busy && _busyTask == 'IPSet',
                    onPressed: _busy || !z.installed
                        ? null
                        : () => _runAction('IPSet', _backend.toggleZapretIpset),
                  ),
                  if (!z.installed)
                    FlatButton(
                      label: 'Скачать Zapret',
                      icon: Icons.open_in_new_rounded,
                      onPressed: () => _backend.openUrl(AppConstants.zapretUrl),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        FlatPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionLabel('Брандмауэр Windows'),
              const SizedBox(height: 10),
              _kvRow('Правила WarframeBypass_*', '${snap.firewallRuleCount} шт.'),
              _kvRow('Warframe', snap.warframeExe),
              _kvRow('Launcher', snap.launcherExe),
              const SizedBox(height: 14),
              FlatButton(
                label: 'Применить правила брандмауэра',
                icon: Icons.security_rounded,
                busy: _busy && _busyTask == 'FW',
                onPressed: _busy
                    ? null
                    : () => _runAction('FW', _backend.ensureFirewallRules),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        FlatPanel(
          child: Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionLabel('Откат'),
                    SizedBox(height: 6),
                    Text(
                      'Останавливает wf_split, удаляет правила WarframeBypass_* и восстанавливает исходные файлы Zapret из первого бэкапа.',
                      style: TextStyle(fontSize: 12, color: AppColors.textSub),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              FlatButton(
                label: 'Откатить всё',
                danger: true,
                icon: Icons.restore_rounded,
                busy: _busy && _busyTask == 'Rollback',
                onPressed: _busy
                    ? null
                    : () => _runAction('Rollback', _backend.rollbackAll),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _kvRow(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 190,
            child: Text(
              k,
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ),
          Expanded(
            child: Text(
              v,
              style: const TextStyle(
                fontFamily: 'Consolas',
                fontSize: 12,
                color: AppColors.text,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLogView() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '${_logs.length} строк',
              style: const TextStyle(
                fontFamily: 'Consolas',
                fontSize: 11.5,
                color: AppColors.textMuted,
              ),
            ),
            const Spacer(),
            FlatButton(
              label: 'Сохранить диагностику (.txt)',
              primary: true,
              icon: Icons.file_download_outlined,
              busy: _busy && _busyTask == 'Diag',
              onPressed: _busy
                  ? null
                  : () => _runAction(
                        'Diag',
                        () => _backend.exportDiagnosticFile(
                          snap: _snap,
                          scan: _scan,
                          logs: _logs,
                          settings: _settings,
                        ),
                      ),
            ),
            const SizedBox(width: 8),
            FlatButton(
              label: 'Экспорт отчёта',
              icon: Icons.summarize_outlined,
              onPressed: () {
                final s = _snap;
                final header = [
                  'wf-split ${AppConstants.version} diagnostic report',
                  if (s != null) ...[
                    'AmneziaWG: ${s.awgInstalled ? 'installed' : 'missing'}',
                    'Split-tunnel: ${s.tunnel.running ? 'ON (${s.tunnel.configName}, ${s.tunnel.mode}, hs=${s.tunnel.handshakeText})' : 'OFF'}',
                    'Routes: ${s.tunnel.routes.join(', ')}',
                    'Other AWG: ${s.tunnel.otherTunnels.isEmpty ? 'none' : s.tunnel.otherTunnels.join(', ')}',
                    'WARP full: ${s.warpFullConnected ? 'CONNECTED' : 'OFF'}',
                    'Zapret: ${s.zapret.installed ? (s.zapret.safe ? 'SAFE' : 'CONFLICT') : 'not installed'} (running=${s.zapret.running}, ipset=${s.zapret.ipsetStatus})',
                    'NAT: ${s.nat.status} (ports=${s.nat.localPorts.join(',')}, err10054=${s.nat.errors10054}, unacked=${s.nat.unackedBinds})',
                    'Firewall rules: ${s.firewallRuleCount}',
                    'IPv6 default route: ${s.hasIpv6DefaultRoute}',
                    'Configs: total=${s.configs.length} vault=${s.vaultCount} local=${s.localConfigsCount}',
                  ],
                  '--- logs (last 50) ---',
                  ..._logs
                      .skip(_logs.length > 50 ? _logs.length - 50 : 0)
                      .map((e) => '${e.formattedTime}  ${e.level.padRight(4)}  ${e.message}'),
                ].join('\n');
                final clean = BypassBackend.redactText(header);
                Clipboard.setData(ClipboardData(text: clean));
                _appendLog('OK', 'Диагностический отчёт скопирован (ключи и путь профиля скрыты).');
              },
            ),
            const SizedBox(width: 8),
            FlatButton(
              label: 'Копировать',
              icon: Icons.copy_rounded,
              onPressed: _logs.isEmpty
                  ? null
                  : () {
                      final text = _logs
                          .map((e) => '${e.formattedTime}  ${e.level.padRight(4)}  ${e.message}')
                          .join('\n');
                      Clipboard.setData(ClipboardData(text: text));
                      _appendLog('OK', 'Лог скопирован.');
                    },
            ),
            const SizedBox(width: 8),
            FlatButton(
              label: 'Очистить',
              icon: Icons.delete_outline_rounded,
              onPressed: _logs.isEmpty ? null : () => setState(() => _logs.clear()),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: FlatPanel(
            padding: const EdgeInsets.all(14),
            child: _logs.isEmpty
                ? const Align(
                    alignment: Alignment.topLeft,
                    child: Text(
                      'Пусто.',
                      style: TextStyle(
                        fontFamily: 'Consolas',
                        fontSize: 11.5,
                        color: AppColors.textMuted,
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _logCtrl,
                    itemCount: _logs.length,
                    itemBuilder: (_, i) => LogLine(_logs[i]),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildSettings() {
    final s = _settings;
    return ListView(
      children: [
        FlatPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionLabel('Интерфейс'),
              const SizedBox(height: 12),
              const Text(
                'Акцент оформления',
                style: TextStyle(fontSize: 12.5, color: AppColors.textSub),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in AccentPreset.all)
                    _choiceChip(
                      label: preset.label,
                      selected: s.accentKey == preset.key,
                      swatch: Color(preset.accent),
                      onTap: () => _applySettings(s.copyWith(accentKey: preset.key)),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              _toggleRow(
                title: 'Сворачивать в трей при закрытии',
                sub: 'Крестик (X) прячет окно вместо полного выхода.',
                value: s.minimizeToTray,
                onChanged: (v) => _applySettings(s.copyWith(minimizeToTray: v)),
              ),
              const SizedBox(height: 8),
              _toggleRow(
                title: 'Проверять обновления при старте',
                sub: 'Тихий запрос к GitHub Releases API.',
                value: s.checkUpdatesOnStart,
                onChanged: (v) =>
                    _applySettings(s.copyWith(checkUpdatesOnStart: v)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        FlatPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionLabel('Утилита'),
              const SizedBox(height: 12),
              const Text(
                'Режим для «Обход + Warframe»',
                style: TextStyle(fontSize: 12.5, color: AppColors.textSub),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _choiceChip(
                    label: 'Только CDN (OPEN NAT)',
                    selected: s.defaultBypassMode == BypassMode.cdnOnly,
                    onTap: () => _applySettings(
                      s.copyWith(defaultBypassMode: BypassMode.cdnOnly),
                    ),
                  ),
                  _choiceChip(
                    label: 'CDN + релеи и чат',
                    selected: s.defaultBypassMode == BypassMode.relaysAndChat,
                    onTap: () => _applySettings(
                      s.copyWith(defaultBypassMode: BypassMode.relaysAndChat),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Ожидание старта лаунчера (Steam / WF): ${s.launcherWaitSec} сек',
                      style: const TextStyle(fontSize: 12.5, color: AppColors.text),
                    ),
                  ),
                ],
              ),
              Slider(
                value: s.launcherWaitSec.toDouble(),
                min: 25,
                max: 180,
                divisions: 31,
                activeColor: AppColors.accent,
                inactiveColor: AppColors.border,
                onChanged: (v) =>
                    _applySettings(s.copyWith(launcherWaitSec: v.round())),
              ),
              _toggleRow(
                title: 'Останавливать wf_split при выходе из игры',
                sub: 'После закрытия Warframe туннель выключается автоматически.',
                value: s.autoStopOnGameExit,
                onChanged: (v) =>
                    _applySettings(s.copyWith(autoStopOnGameExit: v)),
              ),
              const SizedBox(height: 14),
              const Text(
                'Профиль автогенерации I1',
                style: TextStyle(fontSize: 12.5, color: AppColors.textSub),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final m in const [
                    ('auto', 'Автоподбор'),
                    ('stun', 'STUN'),
                    ('quic', 'QUIC'),
                    ('sip', 'SIP'),
                    ('dns', 'DNS'),
                  ])
                    _choiceChip(
                      label: m.$2,
                      selected: s.preferredMimic == m.$1,
                      onTap: () =>
                          _applySettings(s.copyWith(preferredMimic: m.$1)),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              _toggleRow(
                title: 'Сохранять копию сгенерированного конфига в configs\\',
                sub: 'Основной всегда сохраняется в защищённый Vault.',
                value: s.saveGeneratedToLocal,
                onChanged: (v) =>
                    _applySettings(s.copyWith(saveGeneratedToLocal: v)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        FlatPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionLabel(
                'Discord Rich Presence',
                trailing: StatusDotText(
                  text: _discordStatus,
                  tone: switch (_discordStatus) {
                    'подключено' => StatusTone.ok,
                    'выключено' => StatusTone.idle,
                    _ => StatusTone.warn,
                  },
                ),
              ),
              const SizedBox(height: 12),
              _toggleRow(
                title: 'Включить статус в Discord',
                sub: 'Показывает статус wf_split и Warframe через локальный Discord IPC.',
                value: s.discordRpcEnabled,
                onChanged: (v) =>
                    _applySettings(s.copyWith(discordRpcEnabled: v), syncRpc: true),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _discordIdCtrl,
                      style: const TextStyle(
                        fontFamily: AppFonts.mono,
                        fontSize: 12.5,
                        color: AppColors.text,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Discord Application Client ID (цифры)',
                        hintStyle: const TextStyle(
                          fontFamily: AppFonts.body,
                          fontSize: 12,
                          color: AppColors.textMuted,
                        ),
                        isDense: true,
                        filled: true,
                        fillColor: AppColors.bg,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 11,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: AppColors.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: AppColors.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: AppColors.accent),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FlatButton(
                    label: 'Применить',
                    primary: true,
                    onPressed: () {
                      final id = _discordIdCtrl.text.trim();
                      _applySettings(
                        s.copyWith(discordClientId: id),
                        syncRpc: true,
                      );
                    },
                  ),
                  const SizedBox(width: 8),
                  FlatButton(
                    label: 'Портал',
                    icon: Icons.open_in_new_rounded,
                    onPressed: () => _backend
                        .openUrl('https://discord.com/developers/applications'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'Встроен официальный Application ID wf-split (кнопки ведут на GitHub и свежий релиз). При желании можно отключить тумблером выше или указать свой ID.',
                style: TextStyle(fontSize: 11, color: AppColors.textMuted),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _toggleRow({
    required String title,
    required String sub,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(fontSize: 12.5, color: AppColors.text),
              ),
              const SizedBox(height: 2),
              Text(
                sub,
                style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
              ),
            ],
          ),
        ),
        Switch(
          value: value,
          activeThumbColor: AppColors.bg,
          activeTrackColor: AppColors.accent,
          inactiveThumbColor: AppColors.textMuted,
          inactiveTrackColor: AppColors.bg,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _choiceChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    Color? swatch,
  }) {
    return Material(
      color: selected ? const Color(0xFF221E17) : AppColors.bg,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? AppColors.accent : AppColors.border,
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (swatch != null) ...[
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(color: swatch, shape: BoxShape.circle),
                ),
                const SizedBox(width: 7),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: selected ? AppColors.accent : AppColors.textSub,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
