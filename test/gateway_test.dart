import 'dart:io';
import 'dart:typed_data';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/core/wire.dart';
import 'package:bridge_one/gateway/gateway.dart';
import 'package:bridge_one/gateway/gateway_http.dart';
import 'package:flutter_test/flutter_test.dart';

const uid = '11111111-1111-1111-1111-111111111111';

/// A database with one account (phone 01700000000, password "right") and an audit log.
class GatewayDb {
  final audits = <Map<String, Object?>>[];
  final ran = <String>[];
  bool active = true;
  int failedRecently = 0;

  Future<List<Map<String, dynamic>>> run(String sql, [Map<String, Object?> params = const {}]) async {
    ran.add(sql);
    if (sql.contains('FROM users u') && sql.contains('phone = @login')) {
      return params['login'] == '01700000000'
          ? [
              {'id': uid, 'name': 'Mamun', 'passwordHash': 'hash', 'isActive': active, 'isMaster': false, 'erpAccess': true, 'status': 'ACTIVE'},
            ]
          : [];
    }
    if (sql.contains('count(*)::int AS n')) {
      return [
        {'n': failedRecently, 'wait': failedRecently >= 5 ? 600 : 0},
      ];
    }
    if (sql.contains('INSERT INTO audit_logs')) {
      audits.add(params);
      if (params['status'] == 401 && params['userId'] == uid) failedRecently++;
      return [];
    }
    if (sql.contains('SELECT "isActive" FROM users')) {
      return [
        {'isActive': active},
      ];
    }
    return [
      {'echo': params['x'], 'when': DateTime.utc(2026, 12, 26, 9, 30), 'price': 2.0, 'tags': ['a', 'b'], 'meta': {'#': 'not a tag'}},
    ];
  }
}

class FakeTx implements GatewayTx {
  final steps = <String>[];
  @override
  Future<List<Map<String, dynamic>>> query(String sql, Map<String, Object?> params) async {
    steps.add(sql);
    return [
      {'n': 1},
    ];
  }

  @override
  Future<void> commit() async => steps.add('COMMIT');
  @override
  Future<void> rollback() async => steps.add('ROLLBACK');
}

void main() {
  final secret = List.generate(32, (i) => i);
  late GatewayDb db;
  late FakeTx tx;
  late DateTime now;
  late Gateway gw;

  setUp(() {
    db = GatewayDb();
    tx = FakeTx();
    now = DateTime.utc(2026, 12, 26, 10);
    gw = Gateway(run: db.run, begin: () async => tx, secret: secret, now: () => now, verify: (hash, password) async => password == 'right');
  });

  Future<GatewayAnswer> signIn(String password, {String login = '01700000000', String ip = '1.1.1.1'}) =>
      gw.handle('POST', '/v1/session', {'login': login, 'password': password, 'agent': 'Bridge One Mobile 1.0.0 (Pixel)'}, ip: ip);

  test('A right password gives a token; a wrong one or an unknown login the same refusal, logged', () async {
    final ok = await signIn('right');
    expect(ok.status, 200);
    expect(gw.userOf('Bearer ${ok.body['token']}'), uid);

    final wrong = await signIn('wrong');
    final unknown = await signIn('right', login: '01999999999');
    expect((wrong.status, wrong.body['error']), (401, 'Invalid phone number, ID or password.'));
    expect((unknown.status, unknown.body['error']), (401, 'Invalid phone number, ID or password.'));
    expect(db.audits.map((a) => (a['status'], a['userId'], a['agent'])), [(401, uid, 'Bridge One Mobile 1.0.0 (Pixel)'), (401, null, 'Bridge One Mobile 1.0.0 (Pixel)')]);
  });

  test('Five wrong passwords lock the account, even with the right one after', () async {
    for (var i = 0; i < 4; i++) {
      expect((await signIn('wrong')).body['error'], 'Invalid phone number, ID or password.');
    }
    expect((await signIn('wrong')).body['error'], contains('locked for 10 minutes'));
    final locked = await signIn('right');
    expect(locked.status, 401);
    expect(locked.body['error'], contains('locked'));
    expect(db.audits.last['status'], 429);
  });

  test('An inactive account cannot sign in; one deactivated later loses its token within a minute', () async {
    final token = (await signIn('right')).body['token'];
    db.active = false;
    expect((await signIn('right')).status, 401);
    // Still remembered as active for up to a minute.
    expect((await gw.handle('POST', '/v1/q', {'sql': 'SELECT 1'}, authorization: 'Bearer $token')).status, 200);
    now = now.add(const Duration(seconds: 61));
    expect((await gw.handle('POST', '/v1/q', {'sql': 'SELECT 1'}, authorization: 'Bearer $token')).status, 401);
  });

  test('Tokens: forged, changed or expired ones are refused', () async {
    final token = (await signIn('right')).body['token'] as String;
    expect(gw.userOf('Bearer $token'), uid);
    expect(gw.userOf(token), isNull);
    expect(gw.userOf('Bearer ${token.replaceFirst(uid, '22222222-2222-2222-2222-222222222222')}'), isNull);
    final other = Gateway(run: db.run, begin: () async => tx, secret: List.filled(32, 7), now: () => now);
    expect(other.userOf('Bearer $token'), isNull);
    now = now.add(Gateway.tokenLife);
    expect(gw.userOf('Bearer $token'), isNull);
  });

  test('No token, no query', () async {
    final r = await gw.handle('POST', '/v1/q', {'sql': 'SELECT 1'});
    expect((r.status, r.body['error']), (401, 'Your login has ended. Please sign in again.'));
    expect(db.ran, isEmpty);
  });

  test('Too many sign-in tries from one address are slowed down', () async {
    for (var i = 0; i < Gateway.maxTries; i++) {
      await signIn('wrong', login: '0180000000$i');
    }
    expect((await signIn('right', ip: '1.1.1.1')).status, 429);
    expect((await signIn('right', ip: '2.2.2.2')).status, 200);
    now = now.add(const Duration(minutes: 11));
    expect((await signIn('right', ip: '1.1.1.1')).status, 200);
  });

  test('Rows and parameters keep their types on the wire', () async {
    final token = (await signIn('right')).body['token'];
    final r = await gw.handle('POST', '/v1/q', {'sql': 'SELECT @x', 'params': paramsToWire({'x': DateTime.utc(2026, 1, 2)})}, authorization: 'Bearer $token');
    expect(r.status, 200);
    final rows = rowsFromWire(Map<String, dynamic>.from(r.body));
    expect(rows.single['echo'], DateTime.utc(2026, 1, 2));
    expect(rows.single['when'], DateTime.utc(2026, 12, 26, 9, 30));
    expect(rows.single['price'], isA<double>());
    expect(rows.single['tags'], isA<List<String>>());
    expect(rows.single['meta'], {'#': 'not a tag'});
  });

  test('The wire keeps doubles, dates, bytes and JSON as they were', () {
    final values = <Object?>[null, true, 3, 2.0, -0.5, 'text', DateTime(2026, 12, 26, 15, 4), DateTime.utc(2026), Uint8List.fromList([1, 2, 255]), const Duration(minutes: 5), ['x', 'y'], {'a': 1.0, '#': 't'}];
    for (final v in values) {
      final back = typedList(fromWire(toWire(v)));
      expect(back, v);
      expect(back.runtimeType == v.runtimeType || v is Map || v is List || v is Uint8List, isTrue, reason: '$v');
    }
    expect(typedList(fromWire(toWire(DateTime(2026, 12, 26)))) is DateTime, isTrue);
  });

  test('A transaction holds its queries until commit; another login cannot use it', () async {
    final a = 'Bearer ${(await signIn('right')).body['token']}';
    final begun = await gw.handle('POST', '/v1/tx', {'op': 'begin'}, authorization: a);
    final id = begun.body['tx'] as String;
    expect((await gw.handle('POST', '/v1/q', {'sql': 'UPDATE t SET x = 1', 'tx': id}, authorization: a)).status, 200);

    final b = 'Bearer ${gw.tokenFor('33333333-3333-3333-3333-333333333333')}';
    expect((await gw.handle('POST', '/v1/q', {'sql': 'SELECT 1', 'tx': id}, authorization: b)).status, 400);

    expect((await gw.handle('POST', '/v1/tx', {'op': 'commit', 'tx': id}, authorization: a)).status, 200);
    expect(tx.steps, ['UPDATE t SET x = 1', 'COMMIT']);
    expect(gw.openTransactions, 0);
    expect((await gw.handle('POST', '/v1/tx', {'op': 'commit', 'tx': id}, authorization: a)).status, 400);
  });

  test('A forgotten transaction is rolled back after a while', () async {
    final quick = Gateway(run: db.run, begin: () async => tx, secret: secret, verify: (h, p) async => true, txIdle: const Duration(milliseconds: 50));
    final auth = 'Bearer ${quick.tokenFor(uid)}';
    final id = (await quick.handle('POST', '/v1/tx', {'op': 'begin'}, authorization: auth)).body['tx'];
    await quick.handle('POST', '/v1/q', {'sql': 'UPDATE t SET x = 1', 'tx': id}, authorization: auth);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(tx.steps, ['UPDATE t SET x = 1', 'ROLLBACK']);
    expect(quick.openTransactions, 0);
  });

  test('Structure changes, several statements and server functions are refused', () {
    for (final sql in [
      'DROP TABLE users',
      'drop table users',
      'TRUNCATE audit_logs',
      'ALTER TABLE users ADD COLUMN x int',
      'GRANT ALL ON users TO public',
      'CREATE TABLE t (id int)',
      'CREATE ROLE x',
      'CREATE EXTENSION dblink',
      "COPY users TO '/tmp/x'",
      'SELECT 1; DELETE FROM users',
      'SET ROLE postgres',
      'BEGIN',
      "DO \$\$ BEGIN PERFORM 1; END \$\$",
      "SELECT pg_read_file('/etc/passwd')",
      'SELECT pg_terminate_backend(1)',
      "SELECT set_config('role', 'x', false)",
      "SELECT lo_import('/etc/passwd')",
    ]) {
      expect(Gateway.refusal(sql), isNotNull, reason: sql);
    }
    for (final sql in [
      'SELECT 1',
      "SELECT * FROM t WHERE status = 'DROPPED' AND note = 'drop table'",
      'SELECT "copy", "alter" FROM t',
      'INSERT INTO t (a) VALUES (1) ON CONFLICT DO NOTHING',
      'UPDATE users SET "updatedAt" = now() WHERE id = @id;',
      'CREATE TABLE IF NOT EXISTS app_push_log (key text PRIMARY KEY)',
      'CREATE INDEX IF NOT EXISTS i ON t (a)',
      'WITH x AS (SELECT 1) SELECT * FROM x FOR UPDATE SKIP LOCKED',
    ]) {
      expect(Gateway.refusal(sql), isNull, reason: sql);
    }
  });

  test('No SQL the app sends is refused', () {
    // Every multi-line SQL string in lib/ (the app's queries): none may trip the rules.
    final sqlLike = RegExp(r'^\s*(SELECT|INSERT|UPDATE|DELETE|WITH|CREATE)\b', caseSensitive: false);
    var checked = 0;
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart') && !f.path.contains('gateway'))) {
      final text = file.readAsStringSync();
      for (final m in RegExp(r"'''([\s\S]*?)'''").allMatches(text)) {
        final sql = m[1]!.replaceAll(RegExp(r'\$\{[^}]*\}|\$\w+'), 'x');
        if (!sqlLike.hasMatch(sql)) continue;
        checked++;
        expect(Gateway.refusal(sql), isNull, reason: '${file.path}: ${sql.trim().split('\n').first}');
      }
    }
    expect(checked, greaterThan(200));
  });

  group('End to end', endToEnd);
}

/// The app's [Database] against the gateway served on this computer.
void endToEnd() {
  late HttpServer server;
  late GatewayDb db;
  late FakeTx tx;
  late Database app;

  setUp(() async {
    db = GatewayDb();
    tx = FakeTx();
    final gw = Gateway(run: db.run, begin: () async => tx, secret: List.generate(32, (i) => i), verify: (h, p) async => p == 'right');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) => serveGateway(gw, r));
    app = Database(url: '', gateway: 'http://127.0.0.1:${server.port}/');
  });

  tearDown(() async {
    await app.close();
    await server.close(force: true);
  });

  test('The app signs in, queries and commits through the gateway, with no database link', () async {
    expect((app.viaGateway, app.configured, app.url, app.host), (true, true, '', '127.0.0.1'));
    expect(await app.reachable(), isTrue);
    await expectLater(app.openSession('01700000000', 'wrong', agent: 'x'), throwsA(isA<DbException>().having((e) => e.message, 'message', 'Invalid phone number, ID or password.')));
    await app.openSession('01700000000', 'right', agent: 'x');
    expect(app.token, startsWith('v1.$uid.'));

    final row = await app.one('SELECT @x AS echo', {'x': 1.0});
    expect(row!['echo'], 1.0);
    expect(row['when'], DateTime.utc(2026, 12, 26, 9, 30));

    final n = await app.inTransaction((q) async {
      await q('UPDATE a SET x = 1');
      return (await q('UPDATE b SET y = 2')).single['n'];
    });
    expect(n, 1);
    expect(tx.steps, ['UPDATE a SET x = 1', 'UPDATE b SET y = 2', 'COMMIT']);
  });

  test('An error inside a transaction rolls it back; a refused token ends the session', () async {
    await app.openSession('01700000000', 'right', agent: 'x');
    await expectLater(app.inTransaction((q) async {
      await q('UPDATE a SET x = 1');
      throw StateError('stop');
    }), throwsStateError);
    expect(tx.steps, ['UPDATE a SET x = 1', 'ROLLBACK']);

    await expectLater(app.query('DROP TABLE users'), throwsA(isA<DbException>().having((e) => e.message, 'message', 'This query is not allowed.')));

    var ended = false;
    app.onSignedOut = () => ended = true;
    app.token = 'v1.$uid.1.forged';
    await expectLater(app.query('SELECT 1'), throwsA(isA<DbException>().having((e) => e.signedOut, 'signedOut', isTrue)));
    expect(ended, isTrue);
  });

  test('A background isolate gets the gateway and the token, never a database link', () async {
    await app.openSession('01700000000', 'right', agent: 'x');
    final copy = Database.fromHandoff(Map<String, dynamic>.from(app.handoff));
    expect((copy.viaGateway, copy.url, copy.token), (true, '', app.token));
    expect((await copy.one('SELECT 1'))!['price'], 2.0);
    await copy.close();
  });
}
