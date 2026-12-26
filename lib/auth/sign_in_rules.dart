// Sign-in rules shared by the app and the database gateway (plain Dart, no Flutter).
import '../core/database.dart';

/// Wrong passwords in a row (on the website or this app) that lock an account for [lockMinutes].
const maxFailedSignIns = 5;
const lockMinutes = 15;

/// The login's account: by ERP phone number, or by the employee ID of the employee linked to it.
/// The phone number wins when both match; an active account wins over an inactive one (old
/// inactive accounts carry employee IDs as their phone number).
const accountSql = '''
        SELECT u.id, u.name, u."passwordHash", u."isActive", u."isMaster", u."erpAccess", u.status::text AS status
          FROM users u
          JOIN (SELECT id, 0 AS via FROM users WHERE phone = @login
                UNION ALL
                SELECT e."userId", 1 FROM employees e WHERE e."userId" IS NOT NULL AND trim(e."employeeCode") <> '' AND lower(trim(e."employeeCode")) = lower(@login)) m ON m.id = u.id
         ORDER BY u."isActive" DESC, m.via
         LIMIT 1''';

/// The same answer for an unknown phone or ID and a wrong password, as the ERP.
const invalidSignIn = 'Invalid phone number, ID or password.';

/// How long [userId] must still wait after [maxFailedSignIns] wrong passwords, or null.
///
/// Counts the account's wrong passwords (status 401, from the website or this app) in the last
/// [lockMinutes], since its last successful sign-in; the lock ends [lockMinutes] after the
/// latest one. Database time, so a phone's wrong clock changes nothing.
Future<Duration?> lockedFor(Query q, String userId) async {
  try {
    final rows = await q('''
        SELECT count(*)::int AS n, ceil(extract(epoch FROM max("createdAt") + make_interval(mins => @mins) - now()))::int AS wait
          FROM audit_logs
         WHERE "userId" = @id AND feature = 'Authentication' AND "actionType" = 'LOGIN_FAILED' AND status = 401
           AND "createdAt" > now() - make_interval(mins => @mins)
           AND "createdAt" > coalesce((SELECT max("createdAt") FROM audit_logs WHERE "userId" = @id AND feature = 'Authentication' AND "actionType" = 'LOGIN'), '-infinity')''', {'id': userId, 'mins': lockMinutes});
    final r = rows.isEmpty ? null : rows.first;
    final n = r?['n'] as int? ?? 0;
    final wait = r?['wait'] as int? ?? 0;
    return n >= maxFailedSignIns && wait > 0 ? Duration(seconds: wait) : null;
  } on DbException {
    return null; // the log cannot be read: the password check still runs
  }
}

/// The lock's message, in whole minutes.
String lockMessage(Duration wait) {
  final m = (wait.inSeconds / 60).ceil().clamp(1, lockMinutes);
  return 'Too many wrong passwords. For your safety this account is locked for $m minute${m == 1 ? '' : 's'}. Try again later.';
}

/// Writes one sign-in to the ERP's audit log (Settings › Sign-in activity). Never throws.
Future<void> auditSignIn(Query q, {required String action, required int status, String? userId, String? userName, required String agent}) async {
  try {
    await q('''
        INSERT INTO audit_logs (id, feature, "actionType", "userId", "userName", method, path, status, "userAgent")
        VALUES (gen_random_uuid(), 'Authentication', @action, @userId, @userName, 'POST', '/mobile-app/login', @status, @agent)''', {
      'action': action,
      'userId': userId,
      'userName': userName ?? 'Unknown user',
      'status': status,
      'agent': agent,
    });
  } catch (_) {
    // The sign-in itself goes on.
  }
}
