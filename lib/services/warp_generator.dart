import 'dart:convert';
import 'dart:math';

enum MimicProfile { stun, quic, sip, dns }

extension MimicProfileLabel on MimicProfile {
  String get shortName => switch (this) {
        MimicProfile.stun => 'STUN',
        MimicProfile.quic => 'QUIC',
        MimicProfile.sip => 'SIP',
        MimicProfile.dns => 'DNS',
      };
}

class WarpProfileParams {
  const WarpProfileParams({
    required this.profile,
    required this.jc,
    required this.jmin,
    required this.jmax,
    required this.i1,
    required this.i1Bytes,
    required this.isAwg3,
    required this.isAwg2,
    required this.keepalive,
  });

  final MimicProfile profile;
  final int jc;
  final int jmin;
  final int jmax;
  final String i1;
  final int i1Bytes;
  final bool isAwg3;
  final bool isAwg2;
  final String keepalive;
}

class WarpGenerator {
  static const List<int> defaultPorts = [
    4500,
    2408,
    500,
    1701,
    890,
    7103,
    7152,
    2506,
  ];

  static const Map<String, int> preferredPortsByIp = {
    '8.34.70.5': 7103,
    '8.39.125.2': 7152,
    '8.47.69.4': 890,
    '188.114.98.2': 2506,
  };

  static const List<String> _stunSoftware = [
    'libwebrtc',
    'pjnat',
    'pion/stun',
    'coturn',
    'gstreamer',
  ];

  static const List<String> _dnsDomains = [
    'www.cloudflare.com',
    'cdn.jsdelivr.net',
    'api.github.com',
    'discord.com',
    'store.steampowered.com',
  ];

  static final List<int> _crcTable = _buildCrcTable();

  static List<int> _buildCrcTable() {
    final table = List<int>.filled(256, 0);
    for (var i = 0; i < 256; i++) {
      var c = i;
      for (var j = 0; j < 8; j++) {
        c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
      }
      table[i] = c & 0xFFFFFFFF;
    }
    return table;
  }

  /// IEEE 802.3 CRC32 used by STUN FINGERPRINT (RFC 5389 §15.5).
  static int crc32(List<int> data) {
    var crc = 0xFFFFFFFF;
    for (final b in data) {
      crc = _crcTable[(crc ^ b) & 0xFF] ^ (crc >>> 8);
    }
    return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }

  static void _addU16(List<int> out, int v) {
    out
      ..add((v >> 8) & 0xFF)
      ..add(v & 0xFF);
  }

  static void _addU32(List<int> out, int v) {
    out
      ..add((v >> 24) & 0xFF)
      ..add((v >> 16) & 0xFF)
      ..add((v >> 8) & 0xFF)
      ..add(v & 0xFF);
  }

  static void _addStunAttr(List<int> attrs, int type, List<int> value) {
    _addU16(attrs, type);
    _addU16(attrs, value.length);
    attrs.addAll(value);
    final pad = (4 - (value.length % 4)) % 4;
    for (var i = 0; i < pad; i++) {
      attrs.add(0);
    }
  }

  static String _toHex(List<int> bytes) {
    final sb = StringBuffer();
    for (final b in bytes) {
      sb.write((b & 0xFF).toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  static String _randAlnum(Random rnd, int len) {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return List.generate(len, (_) => chars[rnd.nextInt(chars.length)]).join();
  }

  /// Standards-compliant STUN Binding Request with RFC 5389 FINGERPRINT.
  static List<int> buildStunPacket(Random rnd) {
    final attrs = <int>[];
    final sw = _stunSoftware[rnd.nextInt(_stunSoftware.length)];
    _addStunAttr(attrs, 0x8022, ascii.encode(sw));

    final user = '${_randAlnum(rnd, 4)}:${_randAlnum(rnd, 4)}';
    _addStunAttr(attrs, 0x0006, ascii.encode(user));

    final prio = <int>[0x6E, rnd.nextInt(256), rnd.nextInt(256), rnd.nextInt(256)];
    _addStunAttr(attrs, 0x0024, prio);

    final iceCtrl = List<int>.generate(8, (_) => rnd.nextInt(256));
    _addStunAttr(attrs, 0x802A, iceCtrl);

    // Message Length includes the trailing 8-byte FINGERPRINT attribute.
    final totalMsgLen = attrs.length + 8;
    final pkt = <int>[];
    _addU16(pkt, 0x0001); // Binding Request
    _addU16(pkt, totalMsgLen);
    _addU32(pkt, 0x2112A442); // RFC 5389 magic cookie
    pkt.addAll(List<int>.generate(12, (_) => rnd.nextInt(256))); // tx id
    pkt.addAll(attrs);

    final fp = (crc32(pkt) ^ 0x5354554E) & 0xFFFFFFFF;
    _addU16(pkt, 0x8028); // FINGERPRINT
    _addU16(pkt, 4);
    _addU32(pkt, fp);
    return pkt;
  }

  /// RFC 9000 QUIC v1 Initial packet padded to 1200-1248 bytes (MTU-safe).
  static List<int> buildQuicInitialPacket(Random rnd) {
    final targetLen = 1200 + rnd.nextInt(49);
    final pkt = <int>[
      0xC0 | rnd.nextInt(16), // Long header, Fixed bit=1, Initial
      0x00, 0x00, 0x00, 0x01, // QUIC v1
      0x08, // DCID len = 8
      ...List<int>.generate(8, (_) => rnd.nextInt(256)),
      0x00, // SCID len = 0
      0x00, // Token len = 0
    ];
    final remaining = targetLen - pkt.length - 2;
    // 2-byte QUIC variable-length integer (0x4000 | len)
    _addU16(pkt, 0x4000 | (remaining & 0x3FFF));
    pkt.addAll(List<int>.generate(remaining, (_) => rnd.nextInt(256)));
    return pkt;
  }

  /// RFC 3261 SIP INVITE request with randomized identifiers.
  static List<int> buildSipInvitePacket(Random rnd) {
    final user = _randAlnum(rnd, 6);
    final caller = _randAlnum(rnd, 5);
    final domain = '${_randAlnum(rnd, 6)}.example.net';
    final branch = 'z9hG4bK${_randAlnum(rnd, 10)}';
    final tag = _randAlnum(rnd, 8);
    final callId = '${_randAlnum(rnd, 12)}@$domain';
    final localPort = 5060 + rnd.nextInt(2000);
    final sip = [
      'INVITE sip:$user@$domain SIP/2.0',
      'Via: SIP/2.0/UDP 192.0.2.${10 + rnd.nextInt(200)}:$localPort;branch=$branch',
      'Max-Forwards: 70',
      'To: <sip:$user@$domain>',
      'From: <sip:$caller@$domain>;tag=$tag',
      'Call-ID: $callId',
      'CSeq: 1 INVITE',
      'Contact: <sip:$caller@192.0.2.${10 + rnd.nextInt(200)}:$localPort>',
      'Content-Length: 0',
      '',
      '',
    ].join('\r\n');
    return ascii.encode(sip);
  }

  /// RFC 1035 DNS A-query to a benign domain.
  static List<int> buildDnsQueryPacket(Random rnd) {
    final domain = _dnsDomains[rnd.nextInt(_dnsDomains.length)];
    final pkt = <int>[
      rnd.nextInt(256), rnd.nextInt(256), // Transaction ID
      0x01, 0x00, // Standard query, recursion desired
      0x00, 0x01, // QDCOUNT = 1
      0x00, 0x00, // ANCOUNT = 0
      0x00, 0x00, // NSCOUNT = 0
      0x00, 0x00, // ARCOUNT = 0
    ];
    for (final label in domain.split('.')) {
      final bytes = ascii.encode(label);
      pkt.add(bytes.length);
      pkt.addAll(bytes);
    }
    pkt
      ..add(0x00) // Root terminator
      ..addAll([0x00, 0x01]) // QTYPE = A
      ..addAll([0x00, 0x01]); // QCLASS = IN
    return pkt;
  }

  static WarpProfileParams buildProfile(
    MimicProfile profile, {
    required bool isAwg3,
    required bool isAwg2,
    Random? rng,
  }) {
    final rnd = rng ?? Random.secure();
    final bytes = switch (profile) {
      MimicProfile.stun => buildStunPacket(rnd),
      MimicProfile.quic => buildQuicInitialPacket(rnd),
      MimicProfile.sip => buildSipInvitePacket(rnd),
      MimicProfile.dns => buildDnsQueryPacket(rnd),
    };

    final (jc, jmin, jmax) = switch (profile) {
      MimicProfile.stun => (
          6 + rnd.nextInt(5), // 6..10
          90 + rnd.nextInt(210), // 90..299
          520 + rnd.nextInt(380), // 520..899
        ),
      MimicProfile.quic => (
          3 + rnd.nextInt(4), // 3..6
          420 + rnd.nextInt(280), // 420..699
          820 + rnd.nextInt(200), // 820..1019
        ),
      MimicProfile.sip => (
          6 + rnd.nextInt(5), // 6..10
          80 + rnd.nextInt(140), // 80..219
          500 + rnd.nextInt(390), // 500..889
        ),
      MimicProfile.dns => (
          5 + rnd.nextInt(5), // 5..9
          60 + rnd.nextInt(140), // 60..199
          320 + rnd.nextInt(280), // 320..599
        ),
    };

    return WarpProfileParams(
      profile: profile,
      jc: jc,
      jmin: jmin,
      jmax: jmax,
      i1: '<b 0x${_toHex(bytes)}>',
      i1Bytes: bytes.length,
      isAwg3: isAwg3,
      isAwg2: isAwg2,
      keepalive: isAwg3 ? '25-35' : '25',
    );
  }

  /// Strict safety filter for split-tunnel AllowedIPs:
  /// blocks default routes, IPv6, LAN, loopback, and supernets broader than /13.
  static List<String> sanitizeAllowedCidrs(Iterable<String> rawCidrs) {
    final out = <String>[];
    final seen = <String>{};
    final rx = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})/(\d{1,2})$');
    for (final raw in rawCidrs) {
      final t = raw.trim();
      final m = rx.firstMatch(t);
      if (m == null) continue;
      final a = int.parse(m.group(1)!);
      final b = int.parse(m.group(2)!);
      final c = int.parse(m.group(3)!);
      final d = int.parse(m.group(4)!);
      final prefix = int.parse(m.group(5)!);
      if (a > 255 || b > 255 || c > 255 || d > 255) continue;
      if (prefix < 13 || prefix > 32) continue;
      // Block loopback, unspecified, private RFC1918, link-local, multicast.
      if (a == 0 || a == 10 || a == 127 || a >= 224) continue;
      if (a == 192 && b == 168) continue;
      if (a == 169 && b == 254) continue;
      if (a == 172 && b >= 16 && b <= 31) continue;
      final norm = '$a.$b.$c.$d/$prefix';
      if (seen.add(norm)) out.add(norm);
    }
    return out;
  }

  /// Builds a compact (<=4) diverse list of (profile, endpoint) probes to limit Wintun churn.
  static List<({MimicProfile profile, String endpoint, int pingMs})>
      buildProbeMatrix(List<({String ip, int ms})> rankedEndpoints) {
    final ips = rankedEndpoints.isNotEmpty
        ? rankedEndpoints
        : const [(ip: '162.159.192.1', ms: 9999)];

    String epFor(int idx, {int? port}) {
      final entry = ips[idx % ips.length];
      final p = port ?? preferredPortsByIp[entry.ip] ?? 4500;
      return '${entry.ip}:$p';
    }

    int msFor(int idx) => ips[idx % ips.length].ms;

    final matrix = <({MimicProfile profile, String endpoint, int pingMs})>[
      (profile: MimicProfile.stun, endpoint: epFor(0), pingMs: msFor(0)),
      (
        profile: MimicProfile.quic,
        endpoint: epFor(ips.length > 1 ? 1 : 0,
            port: ips.length > 1 ? null : 2408),
        pingMs: msFor(ips.length > 1 ? 1 : 0),
      ),
    ];

    final altEight = ips.where((e) => e.ip.startsWith('8.')).toList();
    if (altEight.isNotEmpty) {
      final a = altEight.first;
      final port = preferredPortsByIp[a.ip] ?? 7103;
      matrix.add((
        profile: MimicProfile.stun,
        endpoint: '${a.ip}:$port',
        pingMs: a.ms,
      ));
    } else {
      matrix.add((
        profile: MimicProfile.sip,
        endpoint: epFor(0, port: 2408),
        pingMs: msFor(0),
      ));
    }

    matrix.add((
      profile: altEight.isNotEmpty ? MimicProfile.sip : MimicProfile.dns,
      endpoint: epFor(ips.length > 2 ? 2 : 0,
          port: ips.length > 2 ? null : 500),
      pingMs: msFor(ips.length > 2 ? 2 : 0),
    ));

    return matrix;
  }

  static String renderConfig({
    required String privateKey,
    required String addressV4,
    required String peerPublicKey,
    required String endpoint,
    required List<String> allowedCidrs,
    required WarpProfileParams params,
  }) {
    final addr = addressV4.contains('/') ? addressV4 : '$addressV4/32';
    final lines = <String>[
      '[Interface]',
      'PrivateKey = $privateKey',
      'Address = $addr',
      'DNS = 1.1.1.1, 1.0.0.1',
      'MTU = 1280',
      'Jc = ${params.jc}',
      'Jmin = ${params.jmin}',
      'Jmax = ${params.jmax}',
      'S1 = 0',
      'S2 = 0',
      if (params.isAwg2 || params.isAwg3) ...[
        'S3 = 0',
        'S4 = 0',
      ],
      'H1 = 1',
      'H2 = 2',
      'H3 = 3',
      'H4 = 4',
      'I1 = ${params.i1}',
      if (params.isAwg3) ...[
        'ContentPaddingAddition = 10-100',
        'RekeyAfterTime = 100-120',
        'RekeyTimeout = 3-7',
        'RejectAfterTime = 150-180',
        'KeepaliveTimeout = 5-15',
        'MaxHandshakeAttempts = 15-20',
      ],
      '',
      '[Peer]',
      'PublicKey = $peerPublicKey',
      'AllowedIPs = ${allowedCidrs.toSet().join(', ')}',
      'Endpoint = $endpoint',
      'PersistentKeepalive = ${params.keepalive}',
      '',
    ];
    return lines.join('\r\n');
  }
}
