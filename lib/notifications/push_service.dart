import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../core/app_settings.dart';
import '../core/database.dart';
import '../settings/reminders.dart';
import 'notification_api.dart';
import 'push_store.dart';

/// A push that came while the app was in the background or closed: Android shows it itself.
@pragma('vm:entry-point')
Future<void> pushInBackground(RemoteMessage message) async {
  await Firebase.initializeApp();
}

/// Push notifications (Firebase Cloud Messaging), Android for now.
///
/// After sign-in the phone's token is saved with the login (app_device_tokens), and the push
/// sender on the server (bin/push_sender.dart) sends that login what is new for it alone: its
/// own notifications, documents that have come to it for approval, and notices for its office.
/// Kinds switched off in Settings › Notifications are kept with the token, so they do not come.
/// Signing out takes the token away. A tap on a push opens the Notifications page.
///
/// Without the Firebase project's google-services.json in the build, all of this stays off and
/// the app works as before.
class PushService {
  PushService._();

  static bool _enabled = false;
  static Future<void>? _starting;
  static Database? _db;
  static String? _userId;
  static String? _token;
  static Set<String>? _muted;
  static StreamSubscription<String>? _refresh;
  static Map<String, dynamic>? _pending;

  /// Opens what a tapped push is about (the Notifications page); set by the home screen.
  static void Function(Map<String, dynamic> data)? _onOpen;

  static bool get enabled => _enabled;

  /// Shown next to the app's name, by the Notifications tab a push opens.
  static const _labels = {'approvals': 'Approvals', 'stock': 'Stock', 'system': 'Updates'};

  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// In main(), without waiting: starts Firebase when the build has it.
  static Future<void> init() => _starting ??= _start();

  static Future<void> _start() async {
    if (!_android) return;
    try {
      await Firebase.initializeApp().timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('Push notifications off (no Firebase setup in this build): $e');
      return;
    }
    _enabled = true;
    try {
      FirebaseMessaging.onBackgroundMessage(pushInBackground);
      Reminders.onTap = _openPayload;
      // While the app is open Firebase shows nothing: show it the same way.
      FirebaseMessaging.onMessage.listen((m) {
        NotificationApi.changed.value++;
        final n = m.notification;
        if (n == null) return;
        unawaited(Reminders.instance.showUpdate(id: (m.data['key'] ?? m.messageId ?? '').hashCode & 0x7fffffff, title: n.title ?? 'Bridge One', body: n.body ?? '', label: _labels[m.data['tab']], payload: jsonEncode(m.data)));
      });
      FirebaseMessaging.onMessageOpenedApp.listen((m) => _open(m.data));
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) _pending = Map<String, dynamic>.from(initial.data);
      final local = await Reminders.instance.launchPayload();
      if (local != null) _openPayload(local);
    } catch (e) {
      debugPrint('Push notifications: $e');
    }
  }

  /// After sign-in (the home screen): this phone gets [userId]'s pushes; [onOpen] opens a tapped one.
  static Future<void> register(Database db, String userId, {required void Function(Map<String, dynamic> data) onOpen}) async {
    _onOpen = onOpen;
    final pending = _pending;
    if (pending != null) {
      _pending = null;
      onOpen(pending);
    }
    await _starting;
    if (!_enabled) return;
    _db = db;
    _userId = userId;
    try {
      final permission = await FirebaseMessaging.instance.requestPermission();
      if (permission.authorizationStatus == AuthorizationStatus.denied) return;
      // The token API (deprecated for FID registration, which Android needs a separate setting for)
      // is what the server's FCM v1 token sends use.
      // ignore: deprecated_member_use
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null || token.isEmpty) return;
      _token = token;
      await _save();
      // ignore: deprecated_member_use
      _refresh ??= FirebaseMessaging.instance.onTokenRefresh.listen((t) {
        _token = t;
        unawaited(_save());
      });
      AppSettings.instance.removeListener(_mutedChanged);
      AppSettings.instance.addListener(_mutedChanged);
    } catch (e) {
      debugPrint('Push register: $e');
    }
  }

  static Future<void> _save() async {
    final db = _db, user = _userId, token = _token;
    if (db == null || user == null || token == null) return;
    final muted = {...AppSettings.instance.muted};
    try {
      await PushStore(db).saveToken(token: token, userId: user, platform: 'android', muted: muted);
      _muted = muted;
    } catch (e) {
      debugPrint('Push token not saved: $e');
    }
  }

  /// Settings › Notifications changed: the server should know which kinds to leave out.
  static void _mutedChanged() {
    final db = _db, token = _token, now = AppSettings.instance.muted;
    if (db == null || token == null || _userId == null || setEquals(now, _muted)) return;
    _muted = {...now};
    unawaited(PushStore(db).setMuted(token, now).catchError((Object e) => debugPrint('Push settings not saved: $e')));
  }

  /// Before signing out: this phone stops getting the login's pushes.
  static Future<void> unregister() async {
    final db = _db, token = _token;
    _userId = null;
    _onOpen = null;
    AppSettings.instance.removeListener(_mutedChanged);
    if (!_enabled || db == null || token == null) return;
    try {
      await PushStore(db).removeToken(token).timeout(const Duration(seconds: 8));
      // ignore: deprecated_member_use
      await FirebaseMessaging.instance.deleteToken();
      _token = null;
    } catch (e) {
      debugPrint('Push unregister: $e');
    }
  }

  static void _openPayload(String? payload) {
    if (payload == null || payload.isEmpty) return;
    try {
      final data = jsonDecode(payload);
      if (data is Map) _open(Map<String, dynamic>.from(data));
    } catch (_) {
      // Not one of ours (a reminder): nothing to open.
    }
  }

  static void _open(Map<String, dynamic> data) {
    final open = _onOpen;
    if (open == null) {
      // Not signed in yet: open it once the home screen is there.
      _pending = data;
      return;
    }
    open(data);
  }
}
