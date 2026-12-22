import 'dart:async';
import 'dart:io';

import 'package:postgres/postgres.dart';

import 'config.dart';

export 'package:postgres/postgres.dart' show Sql, Result, ResultRow, TxSession, Session;

/// Runs one SQL query with named parameters (`@name`) and returns its rows: the
/// database's [Database.query], or [txQuery] inside a transaction.
typedef Query = Future<List<Map<String, dynamic>>> Function(String sql, [Map<String, Object?> params]);

/// [Query] on an open transaction.
Query txQuery(TxSession tx) => (sql, [params = const {}]) async => [for (final row in await tx.execute(Sql.named(sql), parameters: params)) row.toColumnMap()];

/// A database answer that is not a success, with the message to show.
class DbException implements Exception {
  DbException(this.message, [this.cause]);
  final String message;
  final Object? cause;
  @override
  String toString() => message;
}

/// The app's one connection to the Bridge One ERP database (PostgreSQL on Neon).
///
/// Opened on first use and opened again after it drops (a phone loses the network
/// often). Calls wait for each other, so there is never more than one connection.
class Database {
  Database({String? url}) : _url = url ?? AppConfig.databaseUrl;

  final String _url;
  Connection? _conn;
  Future<Connection>? _opening;

  static const _connectTimeout = Duration(seconds: 20);
  static const _queryTimeout = Duration(seconds: 30);

  /// The database link, for a background isolate that opens its own connection.
  String get url => _url;

  /// Whether the app was built with a database link.
  bool get configured => _url.isNotEmpty;

  /// The database server's address without the password, for display.
  String get host => configured ? Uri.parse(_url).host : '';

  /// Runs [sql] with named parameters (`@name`) and returns the rows as maps.
  ///
  ///   await db.query('SELECT id, name FROM rtm_outlets WHERE code = @code', {'code': 'OUT-1'});
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    final result = await _run((c) => c.execute(Sql.named(sql), parameters: params));
    return [for (final row in result) row.toColumnMap()];
  }

  /// The first row of [query], or null.
  Future<Map<String, dynamic>?> one(String sql, [Map<String, Object?> params = const {}]) async {
    final rows = await query(sql, params);
    return rows.isEmpty ? null : rows.first;
  }

  /// Runs [fn] in one transaction: everything is saved, or nothing.
  Future<T> transaction<T>(Future<T> Function(TxSession tx) fn) => _run((c) => c.runTx(fn));

  /// [transaction] for code that only runs queries: [fn] gets a [Query] on the open transaction.
  Future<T> inTransaction<T>(Future<T> Function(Query q) fn) => transaction((tx) => fn(txQuery(tx)));

  /// Whether the database answers (opens the connection if needed).
  Future<bool> reachable() async {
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
  }

  Future<T> _run<T>(Future<T> Function(Connection c) fn) async {
    if (!configured) throw DbException('The app was built without the database link (env/db.env.json).');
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
    final uri = Uri.parse(_url);
    final user = uri.userInfo.split(':');
    final sslMode = switch (uri.queryParameters['sslmode']) {
      'disable' => SslMode.disable,
      'require' || 'prefer' || 'allow' => SslMode.require,
      _ => SslMode.verifyFull,
    };
    try {
      return _conn = await Connection.open(
        Endpoint(
          host: uri.host,
          port: uri.hasPort ? uri.port : 5432,
          database: uri.pathSegments.isEmpty ? 'postgres' : uri.pathSegments.first,
          username: Uri.decodeComponent(user.first),
          password: user.length > 1 ? Uri.decodeComponent(user.sublist(1).join(':')) : null,
        ),
        settings: ConnectionSettings(
          sslMode: sslMode,
          applicationName: 'bridge-one-app',
          timeZone: 'UTC',
          connectTimeout: _connectTimeout,
          queryTimeout: _queryTimeout,
        ),
      );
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
