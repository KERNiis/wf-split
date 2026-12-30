import 'package:flutter/services.dart';

class NativeBridge {
  static const _channel = MethodChannel('wf_split/native');

  static Future<void> setMinimizeToTray(bool enabled) async {
    try {
      await _channel.invokeMethod<void>('setMinimizeToTray', {'enabled': enabled});
    } catch (_) {}
  }

  /// Returns: 'ok' | 'no_discord' | 'no_client_id' | 'error'
  static Future<String> updateDiscordRpc({
    required String clientId,
    required String details,
    required String state,
    int? startTimestamp,
    String btn1Label = '',
    String btn1Url = '',
    String btn2Label = '',
    String btn2Url = '',
  }) async {
    try {
      final res = await _channel.invokeMethod<String>('discordRpcUpdate', {
        'clientId': clientId.trim(),
        'details': details,
        'state': state,
        'startTimestamp': startTimestamp ?? 0,
        'btn1Label': btn1Label,
        'btn1Url': btn1Url,
        'btn2Label': btn2Label,
        'btn2Url': btn2Url,
      });
      return res ?? 'error';
    } catch (_) {
      return 'error';
    }
  }

  static Future<void> clearDiscordRpc() async {
    try {
      await _channel.invokeMethod<void>('discordRpcClear');
    } catch (_) {}
  }
}
