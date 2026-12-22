import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android's battery optimization for this app (MainActivity.kt, channel "bridge_one/battery").
/// Phones from Xiaomi, Oppo, Vivo and Realme stop background work to save battery, which
/// would end Day In tracking; leaving the app out of it keeps tracking going.
abstract final class BatteryOptimization {
  static const _channel = MethodChannel('bridge_one/battery');

  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Whether the phone leaves this app alone; true off Android, or when it cannot tell.
  static Future<bool> ignoring() async {
    if (!_android) return true;
    try {
      return await _channel.invokeMethod<bool>('ignoring') ?? true;
    } on Exception {
      return true;
    }
  }

  /// Asks to leave this app out (the phone's own prompt, else its list of apps).
  static Future<void> request() async {
    if (!_android) return;
    try {
      await _channel.invokeMethod<void>('request');
    } on Exception {
      // No such screen on this phone.
    }
  }
}
