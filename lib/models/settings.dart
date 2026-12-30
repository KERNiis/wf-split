import 'dart:convert';
import 'dart:io';

import 'models.dart';

class AccentPreset {
  const AccentPreset({
    required this.key,
    required this.label,
    required this.accent,
    required this.hover,
    required this.muted,
    required this.border,
  });

  final String key;
  final String label;
  final int accent;
  final int hover;
  final int muted;
  final int border;

  static const List<AccentPreset> all = [
    AccentPreset(
      key: 'gold',
      label: 'Золото',
      accent: 0xFFD8C69A,
      hover: 0xFFE6D6AE,
      muted: 0xFF968666,
      border: 0xFF4A402D,
    ),
    AccentPreset(
      key: 'silver',
      label: 'Серебро',
      accent: 0xFFD4D4D8,
      hover: 0xFFE4E4E7,
      muted: 0xFF8C8C96,
      border: 0xFF3E3E46,
    ),
    AccentPreset(
      key: 'teal',
      label: 'Бирюза',
      accent: 0xFF7AC7B8,
      hover: 0xFF93D6C9,
      muted: 0xFF568B81,
      border: 0xFF2D4B45,
    ),
    AccentPreset(
      key: 'amber',
      label: 'Янтарь',
      accent: 0xFFE0A458,
      hover: 0xFFECB876,
      muted: 0xFF9C723D,
      border: 0xFF4F3B22,
    ),
  ];

  static AccentPreset byKey(String key) =>
      all.firstWhere((p) => p.key == key, orElse: () => all.first);
}

class AppSettings {
  static const String defaultDiscordClientId = '1587850115987808348';

  const AppSettings({
    this.accentKey = 'gold',
    this.minimizeToTray = true,
    this.checkUpdatesOnStart = true,
    this.defaultBypassMode = BypassMode.cdnOnly,
    this.launcherWaitSec = 90,
    this.autoStopOnGameExit = true,
    this.preferredMimic = 'auto', // auto | stun | quic | sip | dns
    this.saveGeneratedToLocal = false,
    this.discordRpcEnabled = true,
    this.discordClientId = defaultDiscordClientId,
  });

  final String accentKey;
  final bool minimizeToTray;
  final bool checkUpdatesOnStart;
  final BypassMode defaultBypassMode;
  final int launcherWaitSec;
  final bool autoStopOnGameExit;
  final String preferredMimic;
  final bool saveGeneratedToLocal;
  final bool discordRpcEnabled;
  final String discordClientId;

  AppSettings copyWith({
    String? accentKey,
    bool? minimizeToTray,
    bool? checkUpdatesOnStart,
    BypassMode? defaultBypassMode,
    int? launcherWaitSec,
    bool? autoStopOnGameExit,
    String? preferredMimic,
    bool? saveGeneratedToLocal,
    bool? discordRpcEnabled,
    String? discordClientId,
  }) {
    return AppSettings(
      accentKey: accentKey ?? this.accentKey,
      minimizeToTray: minimizeToTray ?? this.minimizeToTray,
      checkUpdatesOnStart: checkUpdatesOnStart ?? this.checkUpdatesOnStart,
      defaultBypassMode: defaultBypassMode ?? this.defaultBypassMode,
      launcherWaitSec: (launcherWaitSec ?? this.launcherWaitSec).clamp(25, 240),
      autoStopOnGameExit: autoStopOnGameExit ?? this.autoStopOnGameExit,
      preferredMimic: preferredMimic ?? this.preferredMimic,
      saveGeneratedToLocal: saveGeneratedToLocal ?? this.saveGeneratedToLocal,
      discordRpcEnabled: discordRpcEnabled ?? this.discordRpcEnabled,
      discordClientId: discordClientId ?? this.discordClientId,
    );
  }

  Map<String, dynamic> toJson() => {
        'accentKey': accentKey,
        'minimizeToTray': minimizeToTray,
        'checkUpdatesOnStart': checkUpdatesOnStart,
        'defaultBypassMode':
            defaultBypassMode == BypassMode.relaysAndChat ? 'relays' : 'cdn',
        'launcherWaitSec': launcherWaitSec,
        'autoStopOnGameExit': autoStopOnGameExit,
        'preferredMimic': preferredMimic,
        'saveGeneratedToLocal': saveGeneratedToLocal,
        'discordRpcEnabled': discordRpcEnabled,
        'discordClientId': discordClientId.trim(),
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final modeStr = '${json['defaultBypassMode'] ?? 'cdn'}';
    final rawWait = json['launcherWaitSec'];
    final wait = rawWait is int ? rawWait : int.tryParse('$rawWait') ?? 90;
    final mimic = '${json['preferredMimic'] ?? 'auto'}';
    return AppSettings(
      accentKey: AccentPreset.byKey('${json['accentKey'] ?? 'gold'}').key,
      minimizeToTray: json['minimizeToTray'] != false,
      checkUpdatesOnStart: json['checkUpdatesOnStart'] != false,
      defaultBypassMode:
          modeStr == 'relays' ? BypassMode.relaysAndChat : BypassMode.cdnOnly,
      launcherWaitSec: wait.clamp(25, 240),
      autoStopOnGameExit: json['autoStopOnGameExit'] != false,
      preferredMimic: const ['auto', 'stun', 'quic', 'sip', 'dns'].contains(mimic)
          ? mimic
          : 'auto',
      saveGeneratedToLocal: json['saveGeneratedToLocal'] == true,
      discordRpcEnabled: json['discordRpcEnabled'] != false,
      discordClientId: () {
        final v = '${json['discordClientId'] ?? ''}'.trim();
        return v.isEmpty ? defaultDiscordClientId : v;
      }(),
    );
  }

  static AppSettings loadFromFile(String path) {
    try {
      final f = File(path);
      if (!f.existsSync()) return const AppSettings();
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is Map<String, dynamic>) {
        return AppSettings.fromJson(decoded);
      }
    } catch (_) {}
    return const AppSettings();
  }

  void saveToFile(String path) {
    final f = File(path);
    if (!f.parent.existsSync()) f.parent.createSync(recursive: true);
    f.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(toJson()));
  }
}
