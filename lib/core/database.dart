import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:postgres/postgres.dart';

import 'config.dart';
import 'wire.dart';

export 'package:postgres/postgres.dart' show Sql, Result, ResultRow, TxSession, Session;

/// Runs one SQL query with named parameters (`@name`) and returns its rows: the
/// database's [Database.query], or [txQuery] inside a transaction.
typedef Query = Future<List<Map<String, dynamic>>> Function(String sql, [Map<String, Object?> params]);

/// [Query] on an open transaction.
Query txQuery(TxSession tx) => (sql, [params = const {}]) async => [for (final row in await tx.execute(Sql.named(sql), parameters: params)) row.toColumnMap()];

/// A database answer that is not a success, with the message to show.
class DbException implements Exception {
  DbException(this.message, [this.cause, this.signedOut = false]);
  final String message;
  final Object? cause;

  /// The gateway refused the login's token (expired, or the account can no longer sign in).
  final bool signedOut;
  @override
  String toString() => message;
}

/// The app's way to the Bridge One ERP database (PostgreSQL on Neon).
///
/// Through the database gateway when the build has one (GATEWAY_URL): the app then holds no
/// database password, only the login's token from [openSession]. Otherwise straight to the
/// database with the build's link (DATABASE_URL): one connection, opened on first use and opened
/// again after it drops (a phone loses the network often); calls wait for each other.
class Database {
  Database({String? url, String? gateway, this.token})
    : _url = url ?? AppConfig.databaseUrl,
      _gateway = (gateway ?? AppConfig.gatewayUrl).replaceAll(RegExp(r'/+$'), '');

  /// The same way to the database, in a background isolate ([handoff]).
  factory Database.fromHandoff(Map<String, dynamic> h) => Database(url: h['url'] as String? ?? '', gateway: h['gateway'] as String? ?? '', token: h['token'] as String?);

  final String _url;
  final String _gateway;
  Connection? _conn;
  Future<Connection>? _opening;
  http.Client? _client;

  /// The login's token for the gateway (from [openSession]; kept by the sign-in).
  String? token;

  /// Called when the gateway refuses the token: the sign-in ends the session.
  void Function()? onSignedOut;

  static const _connectTimeout = Duration(seconds: 20);
  static const _queryTimeout = Duration(seconds: 30);

  /// The database link (empty through the gateway).
  String get url => viaGateway ? '' : _url;

  /// Whether queries go through the database gateway.
  bool get viaGateway => _gateway.isNotEmpty;

  /// What [Database.fromHandoff] needs.
  Map<String, String?> get handoff => {'url': url, 'gateway': _gateway, 'token': token};

  /// Whether the app was built with a way to the database.
  bool get configured => viaGateway || _url.isNotEmpty;

  /// The database server's (or gateway's) address without the password, for display.
  String get host => viaGateway ? Uri.parse(_gateway).host : (configured ? Uri.parse(_url).host : '');

  /// Runs [sql] with named parameters (`@name`) and returns the rows as maps.
  ///
  ///   await db.query('SELECT id, name FROM rtm_outlets WHERE code = @code', {'code': 'OUT-1'});
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    if (viaGateway) return _gatewayQuery(sql, params);
    final result = await _run((c) => c.execute(Sql.named(sql), parameters: params));
    return [for (final row in result) row.toColumnMap()];
  }

  /// The first row of [query], or null.
  Future<Map<String, dynamic>?> one(String sql, [Map<String, Object?> params = const {}]) async {
    final rows = await query(sql, params);
    return rows.isEmpty ? null : rows.first;
  }

  /// Runs [fn] in one transaction: everything is saved, or nothing. Straight to the database only.
  Future<T> transaction<T>(Future<T> Function(TxSession tx) fn) {
    if (viaGateway) throw UnsupportedError('Use inTransaction through the gateway.');
    return _run((c) => c.runTx(fn));
  }

  /// One transaction for code that only runs queries: [fn] gets a [Query] on the open transaction.
  Future<T> inTransaction<T>(Future<T> Function(Query q) fn) async {
    if (!viaGateway) return transaction((tx) => fn(txQuery(tx)));
    final tx = (await _post('/v1/tx', {'op': 'begin'}))['tx'] as String;
    final T result;
    try {
      result = await fn((sql, [params = const {}]) => _gatewayQuery(sql, params, tx: tx));
    } catch (_) {
      try {
        await _post('/v1/tx', {'op': 'rollback', 'tx': tx});
      } catch (_) {
        // The gateway rolls it back by itself after a short wait.
      }
      rethrow;
    }
    await _post('/v1/tx', {'op': 'commit', 'tx': tx});
    return result;
  }

  /// Signs [login] in at the gateway, which checks the password (and the lock after wrong ones)
  /// and gives the token every later call carries. Throws [DbException] with the message to show.
  Future<void> openSession(String login, String password, {required String agent}) async {
    token = null;
    token = (await _post('/v1/session', {'login': login, 'password': password, 'agent': agent}))['token'] as String;
  }

  /// Whether the database (or the gateway) answers.
  Future<bool> reachable() async {
    if (viaGateway) {
      try {
        final r = await _http.get(Uri.parse('$_gateway/v1/health')).timeout(_connectTimeout);
        return r.statusCode == 200;
      } catch (_) {
        return false;
      }
    }
    try {
      await query('SELECT 1');
      return true;
    } on DbException {
      return false;
    }
  }

  Future<void> close() async {
    final c = _conn;
    _conn = null;
    await c?.close();
    _client?.close();
    _client = null;
  }

  http.Client get _http => _client ??= http.Client();

  Future<List<Map<String, dynamic>>> _gatewayQuery(String sql, Map<String, Object?> params, {String? tx}) async =>
      rowsFromWire(await _post('/v1/q', {'sql': sql, 'params': paramsToWire(params), 'tx': ?tx}));

  /// One call to the gateway: its JSON answer, or [DbException] with the message to show.
  Future<Map<String, dynamic>> _post(String path, Map<String, Object?> body) async {
    final http.Response r;
    try {
      r = await _http
          .post(
            Uri.parse('$_gateway$path'),
            headers: {'content-type': 'application/json', if (token != null) 'authorization': 'Bearer $token'},
            body: jsonEncode(body),
          )
          .timeout(_queryTimeout);
    } on TimeoutException catch (e) {
      throw DbException('The server did not answer in time. Check the internet and try again.', e);
    } catch (e) {
      throw DbException('Cannot reach the server. Check the internet and try again.', e);
    }
    final Map<String, dynamic> answer;
    try {
      answer = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    } catch (e) {
      throw DbException('The server gave an unexpected answer (${r.statusCode}). Try again.', e);
    }
    if (r.statusCode == 200) return answer;
    final message = answer['error'] as String? ?? 'The server refused (${r.statusCode}).';
    if (r.statusCode == 401 && path != '/v1/session') {
      onSignedOut?.call();
      throw DbException(message, null, true);
    }
    throw DbException(message);
  }

  Future<T> _run<T>(Future<T> Function(Connection c) fn) async {
    if (!configured) throw DbException('The app was built without the database link (.env).');
    for (var attempt = 0; ; attempt++) {
      final conn = await _connection();
      try {
        return await fn(conn);
      } on PgException catch (e) {
        // A dropped connection: open a new one and try once more.
        if (!conn.isOpen && attempt == 0) {
          _conn = null;
          continue;
        }
        throw DbException(_messageOf(e), e);
      } on SocketException catch (e) {
        _conn = null;
        if (attempt == 0) continue;
        throw DbException('Cannot reach the database. Check the internet and try again.', e);
      } on TimeoutException catch (e) {
        throw DbException('The database did not answer in time. Check the internet and try again.', e);
      }
    }
  }

  Future<Connection> _connection() {
    final open = _conn;
    if (open != null && open.isOpen) return Future.value(open);
    return _opening ??= _open().whenComplete(() => _opening = null);
  }

  Future<Connection> _open() async {
    try {
      return _conn = await Connection.open(endpointOf(_url), settings: connectionSettings(_url, applicationName: 'bridge-one-app', connectTimeout: _connectTimeout, queryTimeout: _queryTimeout));
    } on SocketException catch (e) {
      throw DbException('Cannot reach the database. Check the internet and try again.', e);
    } on TimeoutException catch (e) {
      throw DbException('The database did not answer in time. Check the internet and try again.', e);
    } on PgException catch (e) {
      throw DbException(_messageOf(e), e);
    }
  }

  static String _messageOf(PgException e) => 'Database error: ${e.message}';
}

/// The database server in a postgresql:// link.
Endpoint endpointOf(String url) {
  final uri = Uri.parse(url);
  final user = uri.userInfo.split(':');
  return Endpoint(
    host: uri.host,
    port: uri.hasPort ? uri.port : 5432,
    database: uri.pathSegments.isEmpty ? 'postgres' : uri.pathSegments.first,
    username: Uri.decodeComponent(user.first),
    password: user.length > 1 ? Uri.decodeComponent(user.sublist(1).join(':')) : null,
  );
}

/// The connection settings for a postgresql:// link (its sslmode), in UTC.
ConnectionSettings connectionSettings(String url, {required String applicationName, required Duration connectTimeout, required Duration queryTimeout}) =>
    ConnectionSettings(sslMode: sslModeOf(url), applicationName: applicationName, timeZone: 'UTC', connectTimeout: connectTimeout, queryTimeout: queryTimeout);

/// The link's sslmode: verify the server unless the link asks for less.
SslMode sslModeOf(String url) => switch (Uri.parse(url).queryParameters['sslmode']) {
  'disable' => SslMode.disable,
  'require' || 'prefer' || 'allow' => SslMode.require,
  _ => SslMode.verifyFull,
};
