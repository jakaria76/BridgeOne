import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/password.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_db.dart';

/// Five wrong passwords in 15 minutes (website or app, from audit_logs) lock the account.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late String hash;
  setUpAll(() async => hash = await hashPassword('right-password'));

  ApiClient erp() => ApiClient(baseUrl: 'http://erp.test', client: MockClient((_) async => http.Response('{}', 404)));

  /// [failures]: what the lock count answers, call by call (the last one repeats).
  (FakeDb, List<Map<String, Object?>>) db(List<(int, int)> failures) {
    final audits = <Map<String, Object?>>[];
    var call = 0;
    return (
      FakeDb((sql, p) {
        if (sql.contains('FROM users WHERE phone = @login')) {
          return [{'id': 'u1', 'name': 'Sakil', 'passwordHash': hash, 'isActive': true, 'isMaster': false, 'erpAccess': true, 'status': 'ACTIVE'}];
        }
        if (sql.contains('FROM audit_logs') && sql.contains('count(*)')) {
          final (n, wait) = failures[call < failures.length ? call++ : failures.length - 1];
          return [{'n': n, 'wait': wait}];
        }
        if (sql.contains('INSERT INTO audit_logs')) audits.add(p);
        return const [];
      }),
      audits,
    );
  }

  Future<String> refusal(FakeDb d, String password) async {
    try {
      await AuthService(d, erp()).signIn('01700000000', password);
    } on AuthException catch (e) {
      return e.message;
    }
    return 'signed in';
  }

  test('a locked account is refused before the password is checked, even the right one', () async {
    final (d, audits) = db([(5, 600)]);
    expect(await refusal(d, 'right-password'), contains('locked for 10 minutes'));
    expect(audits.single['status'], 429);
    expect(d.queries.any((q) => q.contains('"lastLoginAt" = now()')), isFalse);
  });

  test('under the limit a wrong password gets the usual answer', () async {
    final (d, audits) = db([(3, 800)]);
    expect(await refusal(d, 'wrong'), 'Invalid phone number, ID or password.');
    expect(audits.single['status'], 401);
  });

  test('the fifth wrong password says the account is now locked', () async {
    final (d, _) = db([(4, 700), (5, 900)]);
    expect(await refusal(d, 'wrong'), contains('locked for 15 minutes'));
  });

  test('the lock counts wrong passwords only, since the last sign-in, by database time', () async {
    final (d, _) = db([(0, 0)]);
    await refusal(d, 'wrong');
    final sql = d.queries.firstWhere((q) => q.contains('count(*)'));
    expect(sql, allOf(contains('status = 401'), contains("\"actionType\" = 'LOGIN'"), contains('now()')));
  });

  test('the wait is shown in whole minutes', () {
    expect(AuthService.lockMessage(const Duration(seconds: 20)), contains('locked for 1 minute.'));
    expect(AuthService.lockMessage(const Duration(seconds: 61)), contains('locked for 2 minutes.'));
  });

  test('the employee ID signs in too: the phone wins when both match, an active account over an inactive one', () async {
    final (d, _) = db([(0, 0)]);
    await refusal(d, 'wrong');
    final sql = d.queries.firstWhere((q) => q.contains('FROM users WHERE phone = @login'));
    expect(sql, contains('lower(trim(e."employeeCode")) = lower(@login)'));
    expect(sql, contains('e."userId" IS NOT NULL'), reason: 'only an employee linked to an account');
    expect(sql, contains('ORDER BY u."isActive" DESC, m.via'));
  });
}
