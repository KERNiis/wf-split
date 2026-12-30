import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:wf_bypass/models/models.dart';
import 'package:wf_bypass/models/settings.dart';
import 'package:wf_bypass/services/backend.dart';
import 'package:wf_bypass/services/warp_generator.dart';

void main() {
  test('CRC32 matches IEEE 802.3 standard vector', () {
    expect(WarpGenerator.crc32(ascii.encode('123456789')), 0xCBF43926);
  });

  test('STUN packet is valid RFC 5389 Binding Request with FINGERPRINT', () {
    final pkt = WarpGenerator.buildStunPacket(Random(42));
    expect(pkt.length, greaterThan(40));
    expect(pkt.length % 4, 0);
    expect((pkt[0] << 8) | pkt[1], 0x0001);
    expect((pkt[2] << 8) | pkt[3], pkt.length - 20);
    final cookie = (pkt[4] << 24) | (pkt[5] << 16) | (pkt[6] << 8) | pkt[7];
    expect(cookie, 0x2112A442);
    final fpStart = pkt.length - 8;
    expect((pkt[fpStart] << 8) | pkt[fpStart + 1], 0x8028);
    expect((pkt[fpStart + 2] << 8) | pkt[fpStart + 3], 4);
    final actualFp = (pkt[fpStart + 4] << 24) |
        (pkt[fpStart + 5] << 16) |
        (pkt[fpStart + 6] << 8) |
        pkt[fpStart + 7];
    final expectedFp =
        (WarpGenerator.crc32(pkt.sublist(0, fpStart)) ^ 0x5354554E) &
            0xFFFFFFFF;
    expect(actualFp, expectedFp);
  });

  test('QUIC Initial packet conforms to v1 framing and MTU-safe size', () {
    final pkt = WarpGenerator.buildQuicInitialPacket(Random(7));
    expect(pkt[0] & 0xF0, 0xC0);
    expect(pkt.sublist(1, 5), [0x00, 0x00, 0x00, 0x01]);
    expect(pkt[5], 0x08);
    expect(pkt.length, inInclusiveRange(1200, 1248));
  });

  test('SIP INVITE packet is well-formed and randomized', () {
    final p1 = ascii.decode(WarpGenerator.buildSipInvitePacket(Random(1)));
    final p2 = ascii.decode(WarpGenerator.buildSipInvitePacket(Random(2)));
    expect(p1, startsWith('INVITE sip:'));
    expect(p1, contains('SIP/2.0\r\n'));
    expect(p1, endsWith('Content-Length: 0\r\n\r\n'));
    expect(p1, isNot(equals(p2)));
  });

  test('DNS A-query packet has standard header and terminates properly', () {
    final pkt = WarpGenerator.buildDnsQueryPacket(Random(9));
    expect(pkt.sublist(2, 6), [0x01, 0x00, 0x00, 0x01]);
    expect(pkt.sublist(pkt.length - 4), [0x00, 0x01, 0x00, 0x01]);
  });

  test('renderConfig adapts strictly to AWG 3.1 vs 2.x vs 1.x', () {
    final p3 = WarpGenerator.buildProfile(
      MimicProfile.stun,
      isAwg3: true,
      isAwg2: true,
      rng: Random(1),
    );
    final c3 = WarpGenerator.renderConfig(
      privateKey: 'PRIV',
      addressV4: '172.16.0.2',
      peerPublicKey: 'PUB',
      endpoint: '162.159.192.1:4500',
      allowedCidrs: const ['23.216.134.0/24'],
      params: p3,
    );
    expect(c3, contains('S3 = 0'));
    expect(c3, contains('ContentPaddingAddition = 10-100'));
    expect(c3, contains('PersistentKeepalive = 25-35'));

    final p2 = WarpGenerator.buildProfile(
      MimicProfile.quic,
      isAwg3: false,
      isAwg2: true,
      rng: Random(2),
    );
    final c2 = WarpGenerator.renderConfig(
      privateKey: 'PRIV',
      addressV4: '172.16.0.2/32',
      peerPublicKey: 'PUB',
      endpoint: '162.159.193.1:2408',
      allowedCidrs: const ['23.216.134.0/24'],
      params: p2,
    );
    expect(c2, contains('S3 = 0'));
    expect(c2, isNot(contains('ContentPaddingAddition')));
    expect(c2, contains('PersistentKeepalive = 25\r\n'));

    final p1 = WarpGenerator.buildProfile(
      MimicProfile.sip,
      isAwg3: false,
      isAwg2: false,
      rng: Random(3),
    );
    final c1 = WarpGenerator.renderConfig(
      privateKey: 'PRIV',
      addressV4: '172.16.0.2',
      peerPublicKey: 'PUB',
      endpoint: '8.34.70.5:7103',
      allowedCidrs: const ['23.216.134.0/24'],
      params: p1,
    );
    expect(c1, isNot(contains('S3 = 0')));
    expect(c1, isNot(contains('ContentPaddingAddition')));
  });

  test('buildProbeMatrix mixes protocols and prefers 8.x alternate port', () {
    final matrix = WarpGenerator.buildProbeMatrix(const [
      (ip: '162.159.192.1', ms: 22),
      (ip: '162.159.193.1', ms: 23),
      (ip: '8.34.70.5', ms: 23),
    ]);
    expect(matrix.length, lessThanOrEqualTo(4));
    expect(matrix.map((m) => m.profile).toSet().length, greaterThanOrEqualTo(3));
    expect(matrix.any((m) => m.endpoint == '8.34.70.5:7103'), isTrue);
  });

  test('sanitizeAllowedCidrs blocks default route, LAN, IPv6, and broad ranges', () {
    final safe = WarpGenerator.sanitizeAllowedCidrs(const [
      '0.0.0.0/0',
      '::/0',
      '23.0.0.0/8',
      '192.168.31.0/24',
      '10.0.0.0/8',
      '172.16.0.0/16',
      '127.0.0.0/8',
      '169.254.0.0/16',
      '23.216.134.0/24',
      '172.232.0.0/13',
      '2.16.56.0/24',
      '23.216.134.0/24',
    ]);
    expect(safe, ['23.216.134.0/24', '172.232.0.0/13', '2.16.56.0/24']);
  });

  test('redactText hides WireGuard keys, tokens, emails, and user profile paths', () {
    const sample =
        'PrivateKey = abcdefghijklmnopqrstuvwxyz0123456789+/==\n'
        '{"install_id":"abc123","fcm_token":"xyz987"} mail=user@example.com\n'
        r'Path: C:\Users\TestUser\Desktop\WarframeBypass';
    final out = BypassBackend.redactText(sample, userProfile: r'C:\Users\TestUser');
    expect(out, contains('PrivateKey = [REDACTED]'));
    expect(out, isNot(contains('abcdefghijklmnopqrstuvwxyz')));
    expect(out, isNot(contains('abc123')));
    expect(out, isNot(contains('xyz987')));
    expect(out, isNot(contains('user@example.com')));
    expect(out, contains('[EMAIL]'));
    expect(out, contains(r'%USERPROFILE%\Desktop\WarframeBypass'));
    expect(out, isNot(contains('TestUser')));
  });

  test('isNewerVersion compares semver tags cleanly', () {
    expect(BypassBackend.isNewerVersion('v1.1.0', '1.0.1'), isTrue);
    expect(BypassBackend.isNewerVersion('v1.1', '1.0.9'), isTrue);
    expect(BypassBackend.isNewerVersion('v1.1', '1.1'), isFalse);
    expect(BypassBackend.isNewerVersion('v1.0.1', '1.1'), isFalse);
  });

  test('AppSettings serializes and clamps cleanly', () {
    const src = AppSettings(
      accentKey: 'teal',
      minimizeToTray: false,
      checkUpdatesOnStart: false,
      defaultBypassMode: BypassMode.relaysAndChat,
      launcherWaitSec: 120,
      autoStopOnGameExit: false,
      preferredMimic: 'quic',
      saveGeneratedToLocal: true,
      discordRpcEnabled: true,
      discordClientId: '1234567890',
    );
    final restored = AppSettings.fromJson(src.toJson());
    expect(restored.accentKey, 'teal');
    expect(restored.minimizeToTray, isFalse);
    expect(restored.defaultBypassMode, BypassMode.relaysAndChat);
    expect(restored.launcherWaitSec, 120);
    expect(restored.preferredMimic, 'quic');
    expect(restored.discordRpcEnabled, isTrue);
    expect(restored.discordClientId, '1234567890');

    final clamped = AppSettings.fromJson({'launcherWaitSec': 5, 'accentKey': 'nope'});
    expect(clamped.launcherWaitSec, 25);
    expect(clamped.accentKey, 'gold');
    expect(clamped.discordRpcEnabled, isTrue);
    expect(clamped.discordClientId, AppSettings.defaultDiscordClientId);
  });
}
