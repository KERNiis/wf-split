import 'dart:io';

import '../models/models.dart';

class AppConstants {
  static const version = '1.1.1';
  static const tunnelName = 'wf_split';
  static const serviceName = r'AmneziaWGTunnel$wf_split';
  static const zapretSvcKey = r'HKLM:\SYSTEM\CurrentControlSet\Services\zapret';

  static const githubReleasesUrl =
      'https://github.com/KERNiis/wf-split/releases/latest';
  static const githubLatestReleaseApi =
      'https://api.github.com/repos/KERNiis/wf-split/releases/latest';

  static const amneziaWgUrl =
      'https://github.com/amnezia-vpn/amneziawg-windows-client/releases/latest';
  static const zapretUrl =
      'https://github.com/Flowseal/zapret-discord-youtube/releases/latest';

  static const warpEndpointPool = <String>[
    '162.159.192.1',
    '162.159.192.33',
    '162.159.192.165',
    '162.159.193.1',
    '162.159.193.10',
    '162.159.195.1',
    '162.159.195.10',
    '188.114.96.1',
    '188.114.97.1',
    '188.114.98.1',
    '188.114.99.1',
    '8.34.70.5',
    '8.39.125.2',
    '8.47.69.4',
  ];

  static const forcedCdnSubnets = <String>['23.216.134.0/24'];
  static const relaySubnets = <String>['172.232.0.0/13'];

  static const baseExcludeSubnets = <String>[
    '23.216.134.0/24',
    '184.51.226.0/24',
    '172.232.0.0/13',
    '172.232.25.0/24',
    '162.159.192.0/24',
    '162.159.193.0/24',
    '162.159.195.0/24',
    '188.114.96.0/24',
    '188.114.97.0/24',
    '188.114.98.0/24',
    '188.114.99.0/24',
    '8.34.70.5/32',
    '8.39.125.2/32',
    '8.47.69.4/32',
  ];

  static const baseExcludeDomains = <String>[
    'content.warframe.com',
    'api.warframe.com',
    'origin.warframe.com',
    'www.warframe.com',
    'edgesuite.net',
  ];

  static const chatFallbackIp = '172.232.25.131';
  static const warframeSteamAppId = '230410';
  static const defaultUdpPorts = <int>[4950, 4955];
  static const peerUdpStart = 4950;
  static const peerUdpEnd = 4995;
  static const chatTcpStart = 6695;
  static const chatTcpEnd = 6710;

  static const probeTargets = <EndpointTarget>[
    EndpointTarget(
      name: 'content.warframe.com',
      host: 'content.warframe.com',
      url: 'https://content.warframe.com/dynamic/worldState.php',
      group: 'WF',
    ),
    EndpointTarget(
      name: 'api.warframe.com',
      host: 'api.warframe.com',
      url: 'https://api.warframe.com/API/v1/',
      group: 'WF',
    ),
    EndpointTarget(
      name: 'origin.warframe.com',
      host: 'origin.warframe.com',
      url: 'https://origin.warframe.com/',
      group: 'WF',
    ),
    EndpointTarget(
      name: 'www.warframe.com',
      host: 'www.warframe.com',
      url: 'https://www.warframe.com/',
      group: 'WF',
    ),
    EndpointTarget(
      name: 'forums.warframe.com',
      host: 'forums.warframe.com',
      url: 'https://forums.warframe.com/',
      group: 'WF',
    ),
    EndpointTarget(
      name: 'warframe.market',
      host: 'warframe.market',
      url: 'https://warframe.market/',
      group: 'ALECA',
    ),
    EndpointTarget(
      name: 'api.warframe.market',
      host: 'api.warframe.market',
      url: 'https://api.warframe.market/',
      group: 'ALECA',
    ),
    EndpointTarget(
      name: 'alecaframe.com',
      host: 'alecaframe.com',
      url: 'https://alecaframe.com/',
      group: 'ALECA',
    ),
    EndpointTarget(
      name: 'api.alecaframe.com',
      host: 'api.alecaframe.com',
      url: 'https://api.alecaframe.com/',
      group: 'ALECA',
    ),
    EndpointTarget(
      name: 'overwolf.com',
      host: 'overwolf.com',
      url: 'https://overwolf.com/',
      group: 'ALECA',
    ),
  ];
}

class AppPaths {
  static String get userProfile => Platform.environment['USERPROFILE'] ?? r'C:\Users\Public';
  static String get localAppData =>
      Platform.environment['LOCALAPPDATA'] ?? '$userProfile\\AppData\\Local';
  static String get programData =>
      Platform.environment['ProgramData'] ?? r'C:\ProgramData';

  static String get dataDir => '$programData\\WarframeBypass';
  static String get vaultDir => '$dataDir\\configs';
  static String get splitConfPath => '$dataDir\\${AppConstants.tunnelName}.conf';
  static String get stateFile => '$dataDir\\state.json';
  static String get settingsFile => '$dataDir\\settings.json';
  static String get backupDir => '$dataDir\\zapret-backup';

  static String get downloadsDir => '$userProfile\\Downloads';
  static String get desktopDir => '$userProfile\\Desktop';
  static String get warframeLocalDir => '$localAppData\\Warframe';
  static String get warframeLog => '$warframeLocalDir\\EE.log';
  static String get bypassShortcut => '$desktopDir\\Warframe (Bypass).lnk';
  static String get alecaShortcut => '$desktopDir\\AlecaFrame.lnk';
  static String get warpCli =>
      r'C:\Program Files\Cloudflare\Cloudflare WARP\warp-cli.exe';

  static String get exeDir => File(Platform.resolvedExecutable).parent.path;

  /// Resolves configs\ next to the executable (or one level up when running from app\).
  static String get localConfigsDir {
    final direct = '$exeDir\\configs';
    if (Directory(direct).existsSync()) return direct;
    final parent = Directory(exeDir).parent.path;
    final up = '$parent\\configs';
    if (Directory(up).existsSync()) return up;
    return direct;
  }

  static String findAmneziaWgDir() {
    for (final dir in const [
      r'C:\Program Files\AmneziaWG',
      r'C:\Program Files (x86)\AmneziaWG',
    ]) {
      if (File('$dir\\amneziawg.exe').existsSync()) return dir;
    }
    final pathEnv = Platform.environment['PATH'] ?? '';
    for (final seg in pathEnv.split(';')) {
      final clean = seg.trim();
      if (clean.isEmpty) continue;
      if (File('$clean\\amneziawg.exe').existsSync()) return clean;
    }
    return '';
  }

  /// Collects all Steam library folders by parsing libraryfolders.vdf + common drives.
  static List<String> findSteamLibraries({String? steamPath}) {
    final roots = <String>{
      if (steamPath != null && steamPath.trim().isNotEmpty) steamPath.trim(),
      r'C:\Program Files (x86)\Steam',
      r'C:\Program Files\Steam',
      r'C:\Steam',
      r'D:\Steam',
      r'E:\Steam',
      r'F:\Steam',
    };

    final libs = <String>{};
    for (final root in roots) {
      final clean = root.replaceAll('/', r'\').replaceAll(RegExp(r'\\+$'), '');
      if (Directory(clean).existsSync()) libs.add(clean);
      final vdf = File('$clean\\steamapps\\libraryfolders.vdf');
      if (vdf.existsSync()) {
        try {
          final text = vdf.readAsStringSync();
          for (final m in RegExp(r'"path"\s+"([^"]+)"').allMatches(text)) {
            final raw = m.group(1)!.replaceAll(r'\\', r'\').trim();
            if (raw.isNotEmpty) libs.add(raw.replaceAll(RegExp(r'\\+$'), ''));
          }
        } catch (_) {}
      }
    }

    for (final extra in const [
      r'D:\SteamLibrary',
      r'E:\SteamLibrary',
      r'F:\SteamLibrary',
      r'G:\SteamLibrary',
    ]) {
      if (Directory(extra).existsSync()) libs.add(extra);
    }
    return libs.toList();
  }

  static bool isSteamWarframePath(String path) =>
      path.toLowerCase().contains(r'\steamapps\common\warframe');

  static ({String exe, String launcher, bool isSteam, String edition})
      findWarframeExecutables({
    String? runningExePath,
    String? steamPath,
  }) {
    final standaloneExe = '$warframeLocalDir\\Downloaded\\Public\\Warframe.x64.exe';
    final standaloneLauncher =
        '$warframeLocalDir\\Downloaded\\Public\\Tools\\Launcher.exe';

    // 1. If currently running, trust the live process path first.
    if (runningExePath != null &&
        runningExePath.isNotEmpty &&
        File(runningExePath).existsSync()) {
      final dir = File(runningExePath).parent.path;
      final l = '$dir\\Tools\\Launcher.exe';
      final isSteam = isSteamWarframePath(runningExePath);
      return (
        exe: runningExePath,
        launcher: File(l).existsSync() ? l : standaloneLauncher,
        isSteam: isSteam,
        edition: isSteam ? 'Steam' : 'Standalone',
      );
    }

    // 2. Check all Steam libraries (including libraryfolders.vdf).
    for (final lib in findSteamLibraries(steamPath: steamPath)) {
      final manifest =
          File('$lib\\steamapps\\appmanifest_${AppConstants.warframeSteamAppId}.acf');
      final base = '$lib\\steamapps\\common\\Warframe';
      final exe = '$base\\Warframe.x64.exe';
      final launcher = '$base\\Tools\\Launcher.exe';
      if (File(exe).existsSync() || manifest.existsSync()) {
        return (
          exe: File(exe).existsSync() ? exe : standaloneExe,
          launcher: File(launcher).existsSync() ? launcher : standaloneLauncher,
          isSteam: true,
          edition: 'Steam',
        );
      }
    }

    // 3. Standalone installation.
    if (File(standaloneExe).existsSync()) {
      return (
        exe: standaloneExe,
        launcher: standaloneLauncher,
        isSteam: false,
        edition: 'Standalone',
      );
    }

    return (
      exe: standaloneExe,
      launcher: standaloneLauncher,
      isSteam: false,
      edition: 'не найден',
    );
  }

  /// Returns all detected Warframe exe/launcher pairs (Standalone + Steam) for Firewall rules.
  static List<({String tag, String exe, String launcher})> findAllWarframeInstalls({
    String? steamPath,
  }) {
    final installs = <({String tag, String exe, String launcher})>[];
    final seen = <String>{};

    final standaloneExe = '$warframeLocalDir\\Downloaded\\Public\\Warframe.x64.exe';
    final standaloneLauncher =
        '$warframeLocalDir\\Downloaded\\Public\\Tools\\Launcher.exe';
    if (File(standaloneExe).existsSync() || File(standaloneLauncher).existsSync()) {
      installs.add((tag: 'Standalone', exe: standaloneExe, launcher: standaloneLauncher));
      seen.add(standaloneExe.toLowerCase());
    }

    for (final lib in findSteamLibraries(steamPath: steamPath)) {
      final base = '$lib\\steamapps\\common\\Warframe';
      final exe = '$base\\Warframe.x64.exe';
      final launcher = '$base\\Tools\\Launcher.exe';
      if ((File(exe).existsSync() || File(launcher).existsSync()) &&
          seen.add(exe.toLowerCase())) {
        installs.add((tag: 'Steam', exe: exe, launcher: launcher));
      }
    }
    return installs;
  }
}
