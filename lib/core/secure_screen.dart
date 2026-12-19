import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Turns secure mode on or off for the screen being shown (Android only).
///
/// While on, Android blocks screenshots and screen recording, shows a blank card in the
/// recent-apps list, and ignores touches that pass through another app's overlay (tapjacking).
/// Used by the login screen while a password can be typed, and by Settings › Block screenshots.
class SecureScreen {
  static const _channel = MethodChannel('bridge_one/secure_screen');

  static bool _page = false, _always = false;

  /// For the page being shown.
  static Future<void> set(bool on) {
    _page = on;
    return _send();
  }

  /// For the whole app (Settings › Block screenshots), whatever the page asks.
  static Future<void> setAlways(bool on) async {
    if (on == _always) return;
    _always = on;
    await _send();
  }

  static Future<void> _send() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod('setSecure', _page || _always);
    } on PlatformException {
      // Not fatal: the screen still works, only without the extra protection.
    } on MissingPluginException {
      // Same, e.g. in widget tests.
    }
  }
}
