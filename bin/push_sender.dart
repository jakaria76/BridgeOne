// Bridge One push sender: sends each login's new notifications, approvals and notices to the
// phones it is signed in on, through Firebase Cloud Messaging. Runs on a server (see
// docs/push-notifications.md):
//
//   DATABASE_URL=postgresql://…  FIREBASE_SERVICE_ACCOUNT=/path/service-account.json \
//     ./push_sender            # every minute, until stopped
//     ./push_sender --once     # one run, then exit
//
// Build: dart compile exe bin/push_sender.dart -o push_sender
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/notifications/push_sender.dart';
import 'package:googleapis_auth/auth_io.dart';

const _every = Duration(minutes: 1);

Future<void> main(List<String> args) async {
  final url = Platform.environment['DATABASE_URL'] ?? '';
  final accountFile = Platform.environment['FIREBASE_SERVICE_ACCOUNT'] ?? '';
  if (url.isEmpty || accountFile.isEmpty) {
    stderr.writeln('Set DATABASE_URL (the ERP database) and FIREBASE_SERVICE_ACCOUNT (the service account JSON file).');
    exit(64);
  }
  final account = jsonDecode(await File(accountFile).readAsString()) as Map<String, dynamic>;
  final fcm = Fcm(account);
  final db = Database(url: url);
  final sender = PushSender(db, deliver: fcm.send);

  Future<void> once() async {
    final started = DateTime.now();
    try {
      final run = await sender.run();
      if (run.sent + run.failed + run.seeded + run.goneTokens > 0 || args.contains('--once')) {
        stdout.writeln('${started.toIso8601String()} $run (${DateTime.now().difference(started).inMilliseconds} ms)');
      }
    } catch (e) {
      stderr.writeln('${started.toIso8601String()} run failed: $e');
    }
  }

  if (args.contains('--once')) {
    await once();
    await db.close();
    fcm.close();
    return;
  }
  stdout.writeln('Bridge One push sender: every ${_every.inSeconds} s (Firebase project ${account['project_id']}).');
  var stopping = false;
  for (final signal in [ProcessSignal.sigint, if (!Platform.isWindows) ProcessSignal.sigterm]) {
    signal.watch().listen((_) => stopping = true);
  }
  while (!stopping) {
    final next = DateTime.now().add(_every);
    await once();
    while (!stopping && DateTime.now().isBefore(next)) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }
  await db.close();
  fcm.close();
}

/// Firebase Cloud Messaging (HTTP v1) with the project's service account.
class Fcm {
  Fcm(this._account) : _project = _account['project_id'] as String;
  final Map<String, dynamic> _account;
  final String _project;
  AutoRefreshingAuthClient? _client;

  Future<AutoRefreshingAuthClient> _http() async => _client ??= await clientViaServiceAccount(ServiceAccountCredentials.fromJson(_account), ['https://www.googleapis.com/auth/firebase.messaging']);

  Future<Delivery> send(String token, PushMessage m) async {
    try {
      final client = await _http();
      final res = await client
          .post(
            Uri.parse('https://fcm.googleapis.com/v1/projects/$_project/messages:send'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'message': {
                'token': token,
                'notification': {'title': m.title, 'body': m.body},
                'data': m.data,
                'android': {
                  'priority': 'HIGH',
                  // The app's channel, icon and colour (lib/notifications/push_service.dart).
                  'notification': {'channel_id': 'updates', 'icon': 'ic_stat_bridge', 'color': '#2563EB', 'tag': m.key, 'default_sound': true, 'notification_priority': 'PRIORITY_HIGH', 'visibility': 'PRIVATE'},
                },
              },
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) return Delivery.sent;
      // The app was removed or its data cleared: the token is dead.
      if (res.statusCode == 404 || res.body.contains('UNREGISTERED') || (res.statusCode == 400 && res.body.contains('registration token'))) return Delivery.gone;
      stderr.writeln('FCM ${res.statusCode}: ${res.body}');
      return Delivery.failed;
    } on Exception catch (e) {
      stderr.writeln('FCM: $e');
      return Delivery.failed;
    }
  }

  void close() => _client?.close();
}
