import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Turns secure mode on or off for the screen being shown (Android only).
///
/// While on, Android blocks screenshots and screen recording, shows a blank card in the
/// recent-apps list, and ignores touches that pass through another app's overlay (tapjacking).
/// Used by the login screen while a password can be typed.
class SecureScreen {
  static const _channel = MethodChannel('bridge_one/secure_screen');

  static Future<void> set(bool on) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod('setSecure', on);
    } on PlatformException {
      // Not fatal: the screen still works, only without the extra protection.
    } on MissingPluginException {
      // Same, e.g. in widget tests.
    }
  }
}
