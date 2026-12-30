import 'dart:io';

import '../models/models.dart';

class AppConstants {
  static const version = '2.3';
  static const tunnelName = 'wf_split';
  static const serviceName = r'AmneziaWGTunnel$wf_split';
  static const zapretSvcKey = r'HKLM:\SYSTEM\CurrentControlSet\Services\zapret';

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
  ];

  static const baseExcludeDomains = <String>[
    'content.warframe.com',
    'api.warframe.com',
    'origin.warframe.com',
    'www.warframe.com',
    'edgesuite.net',
  ];

  static const chatFallbackIp = '172.232.25.131';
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

  static ({String exe, String launcher}) findWarframeExecutables({
    String? runningExePath,
  }) {
    final standaloneExe = '$warframeLocalDir\\Downloaded\\Public\\Warframe.x64.exe';
    final standaloneLauncher =
        '$warframeLocalDir\\Downloaded\\Public\\Tools\\Launcher.exe';
    if (File(standaloneExe).existsSync()) {
      return (exe: standaloneExe, launcher: standaloneLauncher);
    }
    if (runningExePath != null &&
        runningExePath.isNotEmpty &&
        File(runningExePath).existsSync()) {
      final dir = File(runningExePath).parent.path;
      final l = '$dir\\Tools\\Launcher.exe';
      return (
        exe: runningExePath,
        launcher: File(l).existsSync() ? l : standaloneLauncher,
      );
    }
    for (final base in const [
      r'C:\Program Files (x86)\Steam\steamapps\common\Warframe',
      r'D:\SteamLibrary\steamapps\common\Warframe',
      r'E:\SteamLibrary\steamapps\common\Warframe',
      r'F:\SteamLibrary\steamapps\common\Warframe',
    ]) {
      final exe = '$base\\Warframe.x64.exe';
      if (File(exe).existsSync()) {
        final l = '$base\\Tools\\Launcher.exe';
        return (exe: exe, launcher: File(l).existsSync() ? l : standaloneLauncher);
      }
    }
    return (exe: standaloneExe, launcher: standaloneLauncher);
  }
}
