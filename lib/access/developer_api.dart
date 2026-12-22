import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:mailer/mailer.dart' as mail;
import 'package:mailer/smtp_server.dart';

import '../core/config.dart';
import '../core/database.dart';
import '../core/password.dart';

/// A developer sign-in that did not succeed, with the message to show.
class DeveloperException implements Exception {
  DeveloperException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The mail server the sign-in codes go out from (env/db.env.json: SMTP_HOST, SMTP_PORT,
/// SMTP_USERNAME, SMTP_PASSWORD, SMTP_FROM_NAME). With Gmail, the password is an app password.
class SmtpConfig {
  const SmtpConfig({required this.host, required this.port, required this.ssl, required this.username, required this.password, this.fromName = 'Bridge One'});
  final String host, username, password, fromName;
  final int port;
  final bool ssl;

  /// Null when the env file has no username or password.
  static SmtpConfig? fromJson(Map<String, dynamic> env) {
    String text(String key) => (env[key]?.toString() ?? '').trim();
    final user = text('SMTP_USERNAME'), password = text('SMTP_PASSWORD');
    if (user.isEmpty || password.isEmpty) return null;
    final port = int.tryParse(text('SMTP_PORT')) ?? 465;
    return SmtpConfig(
      host: text('SMTP_HOST').isEmpty ? 'smtp.gmail.com' : text('SMTP_HOST'),
      port: port,
      ssl: text('SMTP_SSL').isEmpty ? port == 465 : text('SMTP_SSL') == 'true',
      username: user,
      password: password,
      fromName: text('SMTP_FROM_NAME').isEmpty ? 'Bridge One' : text('SMTP_FROM_NAME'),
    );
  }

  /// Sends one plain-text email.
  Future<void> send({required String to, required String subject, required String text}) async {
    final server = SmtpServer(host, port: port, ssl: ssl, username: username, password: password);
    final message = mail.Message()
      ..from = mail.Address(username, fromName)
      ..recipients.add(to)
      ..subject = subject
      ..text = text;
    await mail.send(message, server, timeout: const Duration(seconds: 30));
  }
}

typedef MailSender = Future<void> Function({required String to, required String subject, required String text});

/// What the CPanel shows about the system.
typedef SystemHealth = ({
  int pingMs,
  String database,
  DateTime serverTime,
  int users,
  int canSignIn,
  int masters,
  int employees,
  int branches,
  int offices,
  bool mail,
  List<({String who, String action, String agent, DateTime at, int status})> signIns,
});

/// Bridge One developers sign in to the CPanel with their ERP master login (CPanel ID = its
/// phone), its password and a code sent to the email of its employee profile. The ERP has no
/// table of its own for developers: a master login is one.
class DeveloperApi {
  DeveloperApi(this.db, {MailSender? send, Future<bool> Function(String hash, String password)? check, Random? random, DateTime Function()? now})
    : _send = send ?? smtp?.send,
      _check = check ?? verifyPassword,
      _random = random ?? Random.secure(),
      _now = now ?? DateTime.now;

  /// Set from env/db.env.json when the app starts.
  static SmtpConfig? smtp;

  final Database db;
  final MailSender? _send;
  final Future<bool> Function(String, String) _check;
  final Random _random;
  final DateTime Function() _now;

  static const codeMinutes = 10, maxTries = 5, resendSeconds = 60, lockMinutes = 15;
  static final _email = RegExp(r"^[A-Za-z0-9_+'.-]+@([A-Za-z0-9-]+\.)+[A-Za-z]{2,}$");

  // Kept for the app's life, so opening the page again does not reset the count.
  static var _fails = 0;
  static DateTime? _lockedUntil;
  static ({String user, String name, String code, DateTime ends, int tries, DateTime sent})? _pending;

  @visibleForTesting
  static void reset() {
    _fails = 0;
    _lockedUntil = null;
    _pending = null;
  }

  bool get mailReady => _send != null;

  /// a****@gmail.com
  static String mask(String email) {
    final at = email.indexOf('@');
    if (at < 1) return email;
    return '${email[0]}${'*' * min(at - 1, 6)}${email.substring(at)}';
  }

  void _lockCheck() {
    final until = _lockedUntil;
    if (until != null && until.isAfter(_now())) {
      throw DeveloperException('Too many wrong tries. Try again in ${until.difference(_now()).inMinutes + 1} minutes.');
    }
  }

  Future<Never> _refuse(String message, {String? user, String? name}) async {
    if (++_fails >= maxTries) {
      _fails = 0;
      _lockedUntil = _now().add(const Duration(minutes: lockMinutes));
    }
    await _audit('CPANEL_LOGIN_FAILED', 401, user, name);
    throw DeveloperException(message);
  }

  /// Checks the CPanel ID, password and email, and emails a 6-digit code. Gives the masked email.
  Future<String> sendCode({required String id, required String password, required String email}) async {
    _lockCheck();
    id = id.replaceAll(RegExp(r'[\s()-]'), '');
    email = email.trim().toLowerCase();
    if (id.isEmpty) throw DeveloperException('Enter your CPanel ID.');
    if (password.isEmpty) throw DeveloperException('Enter the password.');
    if (!_email.hasMatch(email)) throw DeveloperException('Enter a valid email address.');
    final Map<String, dynamic>? row;
    try {
      row = await db.one(
        '''
        SELECT u.id::text AS id, u.name, u."passwordHash", u."isActive", u."isMaster",
               (SELECT lower(btrim(e.email)) FROM employees e WHERE e."userId" = u.id AND btrim(coalesce(e.email, '')) <> '' ORDER BY e."isActive" DESC LIMIT 1) AS email
          FROM users u WHERE u.phone = @phone LIMIT 1''',
        {'phone': id},
      );
    } on DbException catch (e) {
      throw DeveloperException(e.message);
    }
    final user = row?['id'] as String?, name = row?['name'] as String?;
    // One answer for an unknown ID, a wrong password and a login that is not a master.
    if (row == null || row['isActive'] != true || row['isMaster'] != true || !await _check(row['passwordHash'] as String, password)) {
      await _refuse('Wrong CPanel ID or password.', user: user, name: name);
    }
    final saved = row['email'] as String?;
    if (saved == null) throw DeveloperException('No email is saved for this CPanel ID. Add one to its employee profile in the ERP first.');
    if (saved != email) await _refuse('This is not the email saved for this CPanel ID.', user: user, name: name);
    final last = _pending;
    if (last != null && last.user == user && _now().difference(last.sent).inSeconds < resendSeconds) {
      throw DeveloperException('Wait ${resendSeconds - _now().difference(last.sent).inSeconds} seconds before asking for another code.');
    }
    final send = _send;
    if (send == null) throw DeveloperException('The email server is not set up. Add SMTP_USERNAME and SMTP_PASSWORD to env/db.env.json.');
    final code = (_random.nextInt(900000) + 100000).toString();
    try {
      await send(to: email, subject: 'Bridge One CPanel code: $code', text: 'Your Bridge One CPanel sign-in code is $code.\n\nIt works for $codeMinutes minutes. If you did not ask for it, someone has your CPanel password: change it now.');
    } catch (e) {
      debugPrint('Could not send the CPanel code: $e');
      throw DeveloperException('Could not send the email. Check the internet and the email server settings.');
    }
    _fails = 0;
    _pending = (user: user!, name: name ?? '', code: code, ends: _now().add(const Duration(minutes: codeMinutes)), tries: 0, sent: _now());
    await _audit('CPANEL_CODE_SENT', 200, user, name);
    return mask(email);
  }

  /// Checks the code; gives the master login's id.
  Future<String> verify(String code) async {
    final p = _pending;
    code = code.trim();
    if (p == null) throw DeveloperException('Ask for a code first.');
    if (!p.ends.isAfter(_now())) {
      _pending = null;
      throw DeveloperException('The code has run out. Ask for a new one.');
    }
    if (code != p.code) {
      final tries = p.tries + 1;
      if (tries >= maxTries) {
        _pending = null;
        await _audit('CPANEL_LOGIN_FAILED', 401, p.user, p.name);
        throw DeveloperException('Too many wrong codes. Ask for a new one.');
      }
      _pending = (user: p.user, name: p.name, code: p.code, ends: p.ends, tries: tries, sent: p.sent);
      throw DeveloperException('Wrong code. ${maxTries - tries} tries left.');
    }
    _pending = null;
    await _audit('CPANEL_LOGIN', 200, p.user, p.name);
    return p.user;
  }

  /// The database, the logins and the last sign-ins, read only.
  Future<SystemHealth> health() async {
    try {
      final watch = Stopwatch()..start();
      final now = await db.one('SELECT now() AS at, current_setting(\'server_version\') AS version');
      final ping = watch.elapsedMilliseconds;
      final c = (await db.one('''
        SELECT (SELECT count(*) FROM users)::int AS users,
               (SELECT count(*) FROM users WHERE "isActive" AND "erpAccess" AND status::text = 'ACTIVE')::int AS open,
               (SELECT count(*) FROM users WHERE "isMaster")::int AS masters,
               (SELECT count(*) FROM employees WHERE "isActive")::int AS employees,
               (SELECT count(*) FROM business_units)::int AS branches,
               (SELECT count(*) FROM offices)::int AS offices'''))!;
      final logs = await db.query('''
        SELECT "userName", "actionType", coalesce("userAgent", '') AS agent, "createdAt", status FROM audit_logs
         WHERE feature = 'Authentication' ORDER BY "createdAt" DESC LIMIT 15''');
      return (
        pingMs: ping,
        database: 'PostgreSQL ${now?['version'] ?? ''}'.trim(),
        serverTime: (now?['at'] as DateTime? ?? _now()).toLocal(),
        users: c['users'] as int,
        canSignIn: c['open'] as int,
        masters: c['masters'] as int,
        employees: c['employees'] as int,
        branches: c['branches'] as int,
        offices: c['offices'] as int,
        mail: mailReady,
        signIns: [for (final r in logs) (who: r['userName'] as String? ?? '', action: r['actionType'] as String? ?? '', agent: r['agent'] as String, at: (r['createdAt'] as DateTime).toLocal(), status: (r['status'] as num?)?.toInt() ?? 0)],
      );
    } on DbException catch (e) {
      throw DeveloperException(e.message);
    }
  }

  /// A row in the ERP's audit log, as the app's own sign-in writes. Never fails the sign-in.
  Future<void> _audit(String action, int status, String? userId, String? userName) async {
    try {
      await db.query(
        '''
        INSERT INTO audit_logs (id, feature, "actionType", "userId", "userName", method, path, status, "userAgent")
        VALUES (gen_random_uuid(), 'Authentication', @action, @userId, @userName, 'POST', '/mobile-app/cpanel-login', @status, @agent)''',
        {'action': action, 'userId': userId, 'userName': userName ?? 'Unknown user', 'status': status, 'agent': 'Bridge One Mobile ${AppConfig.version} (CPanel)'},
      );
    } catch (e) {
      debugPrint('Could not write the audit log: $e');
    }
  }
}
