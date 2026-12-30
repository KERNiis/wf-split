enum NavSection { overview, servers, configs, zapret, log, settings }

enum StatusTone { ok, warn, bad, idle }

enum BypassMode { cdnOnly, relaysAndChat }

class EndpointTarget {
  const EndpointTarget({
    required this.name,
    required this.host,
    required this.url,
    required this.group,
  });

  final String name;
  final String host;
  final String url;
  final String group; // 'WF' | 'ALECA'
}

class EndpointResult {
  const EndpointResult({
    required this.target,
    required this.ok,
    required this.code,
    required this.ms,
    required this.ips,
    this.error = '',
  });

  final EndpointTarget target;
  final bool ok;
  final String code;
  final int ms;
  final List<String> ips;
  final String error;
}

class PingResult {
  const PingResult({
    required this.label,
    required this.ip,
    required this.ok,
    required this.ms,
  });

  final String label;
  final String ip;
  final bool ok;
  final double ms;
}

class ChatCheckResult {
  const ChatCheckResult({
    required this.ip,
    required this.port,
    required this.ok,
  });

  final String ip;
  final int port;
  final bool ok;
}

class NatReport {
  const NatReport({
    required this.status,
    required this.serverBind,
    required this.clientBind,
    required this.serverPort,
    required this.clientPort,
    required this.publicIp,
    required this.errors10054,
    required this.unackedBinds,
    required this.strictNat,
    required this.localPorts,
  });

  final String status; // OPEN | SYMMETRIC | STRICT | UNKNOWN
  final String serverBind;
  final String clientBind;
  final int serverPort;
  final int clientPort;
  final String publicIp;
  final int errors10054;
  final int unackedBinds;
  final bool strictNat;
  final List<int> localPorts;

  factory NatReport.empty([List<int> localPorts = const [4950, 4955]]) =>
      NatReport(
        status: 'UNKNOWN',
        serverBind: '',
        clientBind: '',
        serverPort: 0,
        clientPort: 0,
        publicIp: '',
        errors10054: 0,
        unackedBinds: 0,
        strictNat: false,
        localPorts: localPorts,
      );
}

class ZapretHealth {
  const ZapretHealth({
    required this.installed,
    required this.dir,
    required this.running,
    required this.isV2,
    required this.gameFilterOk,
    required this.servicePathOk,
    required this.ipsetStatus,
    required this.pids,
    required this.hasBackup,
    required this.latestBackupName,
  });

  final bool installed;
  final String dir;
  final bool running;
  final bool isV2;
  final bool gameFilterOk;
  final bool servicePathOk;
  final String ipsetStatus; // ANY | NONE | LOADED (N) | MISSING
  final List<int> pids;
  final bool hasBackup;
  final String latestBackupName;

  bool get safe => installed && gameFilterOk && servicePathOk;

  factory ZapretHealth.missing() => const ZapretHealth(
        installed: false,
        dir: '',
        running: false,
        isV2: false,
        gameFilterOk: false,
        servicePathOk: true,
        ipsetStatus: 'MISSING',
        pids: [],
        hasBackup: false,
        latestBackupName: '',
      );
}

class TunnelStatus {
  const TunnelStatus({
    required this.running,
    required this.configName,
    required this.mode,
    required this.routes,
    required this.handshakeText,
    required this.handshakeAgeSec,
    required this.rxBytes,
    required this.txBytes,
    required this.otherTunnels,
  });

  final bool running;
  final String configName;
  final String mode;
  final List<String> routes;
  final String handshakeText;
  final int handshakeAgeSec;
  final int rxBytes;
  final int txBytes;
  final List<String> otherTunnels;

  factory TunnelStatus.off() => const TunnelStatus(
        running: false,
        configName: '',
        mode: '',
        routes: [],
        handshakeText: '-',
        handshakeAgeSec: -1,
        rxBytes: 0,
        txBytes: 0,
        otherTunnels: [],
      );
}

class AwgConfigInfo {
  const AwgConfigInfo({
    required this.name,
    required this.path,
    required this.source,
    required this.endpoint,
    required this.endpointHost,
    required this.pingMs,
    required this.jc,
    required this.jmin,
    required this.jmax,
    required this.i1Label,
    required this.keepalive,
    required this.mtu,
    required this.isAwg3,
    required this.hasRangeKeepalive,
    required this.priority,
  });

  final String name;
  final String path;
  final String source; // configs | vault | downloads
  final String endpoint;
  final String endpointHost;
  final int pingMs; // 9999 = timeout/unknown
  final String jc;
  final String jmin;
  final String jmax;
  final String i1Label;
  final String keepalive;
  final String mtu;
  final bool isAwg3;
  final bool hasRangeKeepalive;
  final int priority;
}

class AppSnapshot {
  const AppSnapshot({
    required this.awgInstalled,
    required this.awgDir,
    required this.awgExe,
    required this.awgCli,
    required this.warpFullConnected,
    required this.warpStatusText,
    required this.warframeRunning,
    required this.warframeExe,
    required this.launcherExe,
    required this.firewallRuleCount,
    required this.vaultCount,
    required this.localConfigsCount,
    required this.hasIpv6DefaultRoute,
    required this.tunnel,
    required this.zapret,
    required this.nat,
    required this.configs,
  });

  final bool awgInstalled;
  final String awgDir;
  final String awgExe;
  final String awgCli;
  final bool warpFullConnected;
  final String warpStatusText;
  final bool warframeRunning;
  final String warframeExe;
  final String launcherExe;
  final int firewallRuleCount;
  final int vaultCount;
  final int localConfigsCount;
  final bool hasIpv6DefaultRoute;
  final TunnelStatus tunnel;
  final ZapretHealth zapret;
  final NatReport nat;
  final List<AwgConfigInfo> configs;
}

class LogEntry {
  const LogEntry({
    required this.time,
    required this.level,
    required this.message,
  });

  final DateTime time;
  final String level; // INFO | OK | WARN | ERR
  final String message;

  String get formattedTime {
    final h = time.hour.toString().padLeft(2, '0');
    final m = time.minute.toString().padLeft(2, '0');
    final s = time.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }
}

class ServerScanResult {
  const ServerScanResult({
    required this.endpoints,
    required this.chat,
    required this.pings,
  });

  final List<EndpointResult> endpoints;
  final ChatCheckResult chat;
  final List<PingResult> pings;
}
