import '../core/database.dart';

/// The app's own push tables (not in the ERP's Prisma schema; the app and the push sender make
/// them when missing, as the ERP never touches them):
///
/// - `app_device_tokens`: each phone's Firebase token, the login on it, and the notification
///   kinds switched off in that phone's Settings › Notifications.
/// - `app_push_users`: when a login first got push on a phone (`since`): nothing older is sent.
///   `seeded`: what was already waiting for it then (approvals, notices) is marked sent.
/// - `app_push_log`: every push made (`key`), so none goes twice.
class PushStore {
  PushStore(this.db);
  final Database db;

  static const tables = [
    '''CREATE TABLE IF NOT EXISTS app_device_tokens (
         token       text PRIMARY KEY,
         "userId"    uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
         platform    varchar(20) NOT NULL DEFAULT 'android',
         muted       text[] NOT NULL DEFAULT '{}',
         "createdAt" timestamptz NOT NULL DEFAULT now(),
         "updatedAt" timestamptz NOT NULL DEFAULT now())''',
    'CREATE INDEX IF NOT EXISTS app_device_tokens_user ON app_device_tokens ("userId")',
    '''CREATE TABLE IF NOT EXISTS app_push_users (
         "userId" uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
         since    timestamptz NOT NULL DEFAULT now(),
         seeded   boolean NOT NULL DEFAULT false)''',
    '''CREATE TABLE IF NOT EXISTS app_push_log (
         key      text PRIMARY KEY,
         "userId" uuid NOT NULL,
         status   varchar(20) NOT NULL,
         "sentAt" timestamptz NOT NULL DEFAULT now())''',
    'CREATE INDEX IF NOT EXISTS app_push_log_sent ON app_push_log ("sentAt")',
  ];

  bool _ready = false;

  Future<void> ensureTables() async {
    if (_ready) return;
    for (final sql in tables) {
      await db.query(sql);
    }
    _ready = true;
  }

  /// This phone now gets the pushes of [userId] (a phone moves to whoever signs in on it).
  Future<void> saveToken({required String token, required String userId, required String platform, required Set<String> muted}) async {
    await ensureTables();
    await db.query(
      '''INSERT INTO app_device_tokens (token, "userId", platform, muted) VALUES (@token, @user::uuid, @platform, @muted::text[])
         ON CONFLICT (token) DO UPDATE SET "userId" = EXCLUDED."userId", platform = EXCLUDED.platform, muted = EXCLUDED.muted, "updatedAt" = now()''',
      {'token': token, 'user': userId, 'platform': platform, 'muted': muted.toList()..sort()},
    );
    await db.query('INSERT INTO app_push_users ("userId") VALUES (@user::uuid) ON CONFLICT DO NOTHING', {'user': userId});
  }

  /// The kinds this phone no longer wants (Settings › Notifications).
  Future<void> setMuted(String token, Set<String> muted) async {
    await ensureTables();
    await db.query('UPDATE app_device_tokens SET muted = @muted::text[], "updatedAt" = now() WHERE token = @token', {'token': token, 'muted': muted.toList()..sort()});
  }

  /// Signed out: this phone gets nobody's pushes.
  Future<void> removeToken(String token) async {
    await ensureTables();
    await db.query('DELETE FROM app_device_tokens WHERE token = @token', {'token': token});
  }
}
