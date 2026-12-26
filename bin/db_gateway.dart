// Bridge One database gateway: the app sends its queries here instead of to the database, so
// the database password lives only on this server. Runs on the VPS behind nginx (HTTPS), see
// deploy/db-gateway/setup.sh and lib/gateway/gateway.dart for the rules.
//
//   DATABASE_URL=postgresql://…  GATEWAY_SECRET=<64 hex>  PORT=3110  ./db_gateway
//
// Build: dart build cli -t bin/db_gateway.dart -o out
import 'dart:async';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/gateway/gateway.dart';
import 'package:bridge_one/gateway/gateway_http.dart';
import 'package:postgres/postgres.dart';

Future<void> main() async {
  final env = Platform.environment;
  final url = env['DATABASE_URL'] ?? '';
  final secretHex = env['GATEWAY_SECRET'] ?? '';
  if (url.isEmpty || secretHex.length < 64) {
    stderr.writeln('Set DATABASE_URL (the ERP database) and GATEWAY_SECRET (64 hex characters).');
    exit(64);
  }
  final secret = [for (var i = 0; i + 1 < secretHex.length; i += 2) int.parse(secretHex.substring(i, i + 2), radix: 16)];
  final port = int.tryParse(env['PORT'] ?? '') ?? 3110;

  final settings = connectionSettings(url, applicationName: 'bridge-one-gateway', connectTimeout: const Duration(seconds: 20), queryTimeout: const Duration(seconds: 30));
  final pool = Pool.withEndpoints(
    [endpointOf(url)],
    settings: PoolSettings(
      maxConnectionCount: 10,
      sslMode: settings.sslMode,
      applicationName: settings.applicationName,
      timeZone: settings.timeZone,
      connectTimeout: settings.connectTimeout,
      queryTimeout: settings.queryTimeout,
    ),
  );

  Future<List<Map<String, dynamic>>> run(String sql, [Map<String, Object?> params = const {}]) => _mapErrors(() async {
    final result = await pool.execute(Sql.named(sql), parameters: params);
    return [for (final row in result) row.toColumnMap()];
  });

  final gateway = Gateway(run: run, begin: () => _PoolTx.open(pool), secret: secret);

  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  server.idleTimeout = const Duration(seconds: 30);
  stdout.writeln('Bridge One database gateway on 127.0.0.1:$port');

  var stopping = false;
  for (final signal in [ProcessSignal.sigint, if (!Platform.isWindows) ProcessSignal.sigterm]) {
    signal.watch().listen((_) async {
      if (stopping) return;
      stopping = true;
      await server.close();
      await pool.close();
      exit(0);
    });
  }

  await for (final request in server) {
    unawaited(serveGateway(gateway, request));
  }
}

/// Database errors as the app shows them ("Database error: …"), like a direct connection.
Future<T> _mapErrors<T>(Future<T> Function() fn) async {
  try {
    return await fn();
  } on PgException catch (e) {
    throw DbException('Database error: ${e.message}', e);
  } on SocketException catch (e) {
    throw DbException('The server cannot reach the database. Try again.', e);
  } on TimeoutException catch (e) {
    throw DbException('The database did not answer in time. Try again.', e);
  }
}

/// A transaction on one pooled connection, held open between the app's calls: each query is
/// handed to the connection's runTx through a queue, and commit or rollback ends it.
class _PoolTx implements GatewayTx {
  _PoolTx._();

  final _queue = StreamController<_Step>();
  final _done = Completer<void>();
  Object? _failure;

  static Future<_PoolTx> open(Pool pool) async {
    final tx = _PoolTx._();
    final ready = Completer<void>();
    unawaited(
      _mapErrors(
        () => pool.runTx((session) async {
          ready.complete();
          await for (final step in tx._queue.stream) {
            switch (step.op) {
              case _Op.commit:
                step.done.complete(const []);
                return;
              case _Op.rollback:
                step.done.complete(const []);
                throw _RolledBack();
              case _Op.query:
                try {
                  final result = await session.execute(Sql.named(step.sql!), parameters: step.params);
                  step.done.complete([for (final row in result) row.toColumnMap()]);
                } on PgException catch (e) {
                  // The transaction is now aborted; the app rolls it back.
                  step.done.completeError(DbException('Database error: ${e.message}', e));
                }
            }
          }
        }),
      ).then((_) => tx._done.complete(), onError: (Object e) {
        tx._failure = e;
        if (!ready.isCompleted) ready.completeError(e);
        if (!tx._done.isCompleted) tx._done.complete();
      }),
    );
    await ready.future;
    return tx;
  }

  Future<List<Map<String, dynamic>>> _step(_Step step) {
    if (_done.isCompleted) return Future.error(DbException('The transaction has ended. Try again.'));
    _queue.add(step);
    return step.done.future;
  }

  @override
  Future<List<Map<String, dynamic>>> query(String sql, Map<String, Object?> params) => _step(_Step(_Op.query, sql, params));

  @override
  Future<void> commit() async {
    await _step(_Step(_Op.commit));
    await _done.future;
    await _queue.close();
    final failed = _failure;
    if (failed != null && failed is! _RolledBack) throw failed is DbException ? failed : DbException('Could not save. Try again.', failed);
  }

  @override
  Future<void> rollback() async {
    if (!_done.isCompleted) await _step(_Step(_Op.rollback));
    await _done.future;
    await _queue.close();
  }
}

enum _Op { query, commit, rollback }

class _Step {
  _Step(this.op, [this.sql, this.params]);
  final _Op op;
  final String? sql;
  final Map<String, Object?>? params;
  final done = Completer<List<Map<String, dynamic>>>();
}

class _RolledBack implements Exception {}
