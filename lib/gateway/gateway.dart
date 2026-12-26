// The database gateway's rules: who may run what (plain Dart, no Flutter; bin/db_gateway.dart
// serves it over HTTP on the VPS). The app sends its SQL here instead of to the database, so
// the database password stays on the server.
//
//   GET  /v1/health                         is it up
//   POST /v1/session {login, password, agent}  sign in: the token, or why not
//   POST /v1/q       {sql, params, tx?}      one query, with the token
//   POST /v1/tx      {op: begin|commit|rollback, tx?}  a transaction across several queries
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import '../auth/sign_in_rules.dart';
import '../core/database.dart';
import '../core/password.dart';
import '../core/wire.dart';

/// One open transaction, held by the server between calls.
abstract class GatewayTx {
  Future<List<Map<String, dynamic>>> query(String sql, Map<String, Object?> params);
  Future<void> commit();
  Future<void> rollback();
}

/// An answer: HTTP status and JSON body.
class GatewayAnswer {
  const GatewayAnswer(this.status, this.body);
  final int status;
  final Map<String, Object?> body;
  static GatewayAnswer error(int status, String message) => GatewayAnswer(status, {'error': message});
}

class Gateway {
  Gateway({required this.run, required this.begin, required List<int> secret, DateTime Function()? now, Future<bool> Function(String hash, String password)? verify, this.txIdle = const Duration(seconds: 60)})
    : _key = Uint8List.fromList(secret),
      _now = now ?? DateTime.now,
      _verify = verify ?? verifyPassword {
    if (secret.length < 32) throw ArgumentError('The gateway secret needs at least 32 bytes.');
  }

  /// Runs one query on the database (any pooled connection).
  final Query run;

  /// Opens a transaction on one connection.
  final Future<GatewayTx> Function() begin;

  final Uint8List _key;
  final DateTime Function() _now;
  final Future<bool> Function(String hash, String password) _verify;

  /// How long a token works: a working day and then some (the app's own login lasts 12 hours).
  static const tokenLife = Duration(hours: 24);

  /// A transaction nobody touched for this long is rolled back.
  final Duration txIdle;

  /// Sign-in tries from one address in [_triesWindow].
  static const maxTries = 30;
  static const _triesWindow = Duration(minutes: 10);

  /// How long an account's "still active" answer is kept.
  static const _activeFor = Duration(seconds: 60);

  final _txs = <String, _OpenTx>{};
  final _tries = <String, List<DateTime>>{};
  final _active = <String, (bool, DateTime)>{};
  final _random = Random.secure();

  Future<GatewayAnswer> handle(String method, String path, Map<String, dynamic>? body, {String? authorization, String ip = ''}) async {
    try {
      if (method == 'GET' && path == '/v1/health') return const GatewayAnswer(200, {'ok': true});
      if (method != 'POST') return GatewayAnswer.error(404, 'Not found.');
      if (path == '/v1/session') return await _session(body ?? const {}, ip);
      final userId = userOf(authorization);
      if (userId == null || !await _stillActive(userId)) return GatewayAnswer.error(401, 'Your login has ended. Please sign in again.');
      return switch (path) {
        '/v1/q' => await _query(userId, body ?? const {}),
        '/v1/tx' => await _tx(userId, body ?? const {}),
        _ => GatewayAnswer.error(404, 'Not found.'),
      };
    } on DbException catch (e) {
      return GatewayAnswer.error(400, e.message);
    } on FormatException catch (e) {
      return GatewayAnswer.error(400, 'Bad request: ${e.message}');
    } on TypeError {
      return GatewayAnswer.error(400, 'Bad request.');
    }
  }

  // ── Sign-in ──────────────────────────────────────────────────────────────

  Future<GatewayAnswer> _session(Map<String, dynamic> body, String ip) async {
    if (!_allowTry(ip)) return GatewayAnswer.error(429, 'Too many sign-in tries from this network. Wait a few minutes and try again.');
    final login = (body['login'] as String? ?? '').trim();
    final password = body['password'] as String? ?? '';
    final agent = (body['agent'] as String? ?? 'Bridge One Mobile').trim();
    if (login.isEmpty || password.isEmpty) return GatewayAnswer.error(401, invalidSignIn);
    final rows = await run(accountSql, {'login': login});
    final row = rows.isEmpty ? null : rows.first;
    final id = row?['id'] as String?;
    final name = row?['name'] as String?;

    // The same rules as the app: locked accounts are refused before the password is checked.
    if (id != null) {
      final wait = await lockedFor(run, id);
      if (wait != null) {
        await auditSignIn(run, action: 'LOGIN_FAILED', status: 429, userId: id, userName: name, agent: agent);
        return GatewayAnswer.error(401, lockMessage(wait));
      }
    }
    if (row == null || row['isActive'] != true || !await _verify(row['passwordHash'] as String, password)) {
      await auditSignIn(run, action: 'LOGIN_FAILED', status: 401, userId: id, userName: name, agent: agent);
      final wait = id == null ? null : await lockedFor(run, id);
      return GatewayAnswer.error(401, wait == null ? invalidSignIn : lockMessage(wait));
    }
    // The rest (blocked accounts, the registered phone, the audit of the sign-in) the app checks
    // with this token, as before.
    _active[id!] = (true, _now());
    return GatewayAnswer(200, {'token': tokenFor(id)});
  }

  bool _allowTry(String ip) {
    final now = _now();
    final tries = (_tries[ip] ??= [])..removeWhere((t) => now.difference(t) > _triesWindow);
    if (_tries.length > 10000) _tries.removeWhere((_, t) => t.isEmpty);
    if (tries.length >= maxTries) return false;
    tries.add(now);
    return true;
  }

  Future<bool> _stillActive(String userId) async {
    final known = _active[userId];
    if (known != null && _now().difference(known.$2) < _activeFor) return known.$1;
    final rows = await run('SELECT "isActive" FROM users WHERE id::text = @id', {'id': userId});
    final active = rows.isNotEmpty && rows.first['isActive'] == true;
    _active[userId] = (active, _now());
    return active;
  }

  // ── Tokens ───────────────────────────────────────────────────────────────

  /// A signed token for [userId]: `v1.<user>.<expires, seconds>.<signature>`.
  String tokenFor(String userId) {
    final exp = _now().add(tokenLife).millisecondsSinceEpoch ~/ 1000;
    final payload = 'v1.$userId.$exp';
    return '$payload.${_sign(payload)}';
  }

  /// The user a "Bearer" [authorization] belongs to, when its token is genuine and current.
  String? userOf(String? authorization) {
    if (authorization == null || !authorization.startsWith('Bearer ')) return null;
    final parts = authorization.substring(7).trim().split('.');
    if (parts.length != 4 || parts[0] != 'v1') return null;
    final payload = parts.take(3).join('.');
    if (!_same(_sign(payload), parts[3])) return null;
    final exp = int.tryParse(parts[2]);
    if (exp == null || _now().millisecondsSinceEpoch ~/ 1000 >= exp) return null;
    return parts[1];
  }

  String _sign(String payload) {
    final mac = HMac(SHA256Digest(), 64)..init(KeyParameter(_key));
    return base64Url.encode(mac.process(Uint8List.fromList(utf8.encode(payload)))).replaceAll('=', '');
  }

  static bool _same(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  // ── Queries ──────────────────────────────────────────────────────────────

  Future<GatewayAnswer> _query(String userId, Map<String, dynamic> body) async {
    final sql = body['sql'] as String? ?? '';
    final refused = refusal(sql);
    if (refused != null) return GatewayAnswer.error(403, refused);
    final params = paramsFromWire(body['params'] as Map<String, dynamic>?);
    final txId = body['tx'] as String?;
    if (txId == null) return GatewayAnswer(200, rowsToWire(await run(sql, params)));
    final tx = _txs[txId];
    if (tx == null || tx.userId != userId) return GatewayAnswer.error(400, 'The transaction has ended. Try again.');
    tx.touch();
    return GatewayAnswer(200, rowsToWire(await tx.tx.query(sql, params)));
  }

  Future<GatewayAnswer> _tx(String userId, Map<String, dynamic> body) async {
    final op = body['op'] as String?;
    if (op == 'begin') {
      final id = _newId();
      _txs[id] = _OpenTx(userId, await begin(), txIdle, () => _expire(id));
      return GatewayAnswer(200, {'tx': id});
    }
    final id = body['tx'] as String? ?? '';
    final tx = _txs[id];
    if (tx == null || tx.userId != userId) return GatewayAnswer.error(400, 'The transaction has ended. Try again.');
    _txs.remove(id)?.timer?.cancel();
    if (op == 'commit') {
      await tx.tx.commit();
    } else {
      await tx.tx.rollback();
    }
    return const GatewayAnswer(200, {'ok': true});
  }

  void _expire(String id) {
    final tx = _txs.remove(id);
    if (tx != null) unawaited(tx.tx.rollback().catchError((_) {}));
  }

  /// Open transactions (for the log).
  int get openTransactions => _txs.length;

  String _newId() => base64Url.encode(List.generate(18, (_) => _random.nextInt(256)));

  /// Why [sql] is refused, or null. The app reads and writes rows; it never changes the
  /// database's structure or settings, runs more than one statement, or reaches the server's files.
  static String? refusal(String sql) {
    final s = _withoutLiterals(sql);
    if (s.trim().isEmpty) return 'Empty query.';
    if (s.contains(';') && s.trim().replaceAll(RegExp(r';\s*$'), '').contains(';')) return 'One statement at a time.';
    if (_blocked.hasMatch(s)) return 'This query is not allowed.';
    return null;
  }

  /// Statements and functions the app has no use for. CREATE is allowed only for its own
  /// "CREATE TABLE/INDEX IF NOT EXISTS".
  static final _blocked = RegExp(
    r'\b(DROP|TRUNCATE|ALTER|GRANT|REVOKE|COPY|VACUUM|REINDEX|CLUSTER|LISTEN|NOTIFY|UNLISTEN|CALL|DISCARD|PREPARE|DEALLOCATE|EXECUTE|SECURITY\s+LABEL|COMMENT\s+ON|IMPORT\s+FOREIGN)\b'
    r'|^\s*(SET|RESET|BEGIN|START|COMMIT|END|ROLLBACK|SAVEPOINT|RELEASE|LOCK|DO|LOAD)\b'
    r'|\bCREATE\s+(?!(UNIQUE\s+)?(TABLE|INDEX)\s+IF\s+NOT\s+EXISTS\b)'
    r'|\b(pg_(read|ls|stat_file|terminate|cancel|reload|rotate|promote|sleep|file|write)\w*|lo_(import|export)|dblink\w*|set_config|current_setting)\s*\(',
    caseSensitive: false,
  );

  /// [sql] with its quoted strings and identifiers emptied, so their text cannot look like a
  /// statement (a status 'DROPPED' or a column "copy").
  static String _withoutLiterals(String sql) => sql.replaceAll(RegExp(r"'(?:[^']|'')*'"), "''").replaceAll(RegExp(r'"(?:[^"]|"")*"'), '""').replaceAll(RegExp(r'--[^\n]*'), '');
}

class _OpenTx {
  _OpenTx(this.userId, this.tx, this.idle, void Function() expire) : _expire = expire {
    touch();
  }
  final String userId;
  final GatewayTx tx;
  final Duration idle;
  final void Function() _expire;
  Timer? timer;

  void touch() {
    timer?.cancel();
    timer = Timer(idle, _expire);
  }
}
