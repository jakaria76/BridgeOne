import 'package:bridge_one/access/developer_api.dart';
import 'package:bridge_one/access/developer_screen.dart';
import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/device.dart';
import 'package:bridge_one/core/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

/// The ERP: one master login (01700000000, email dev@bridge.one), one that is not a master.
List<Map<String, dynamic>> erp(String sql, Map<String, Object?> p) {
  if (sql.contains('u."passwordHash"') && sql.contains('lower(btrim(e.email))')) {
    return switch (p['phone']) {
      '01700000000' => [
        {'id': 'dev', 'name': 'Dev One', 'passwordHash': 'right', 'isActive': true, 'isMaster': true, 'email': 'dev@bridge.one'},
      ],
      '01800000000' => [
        {'id': 'sr', 'name': 'SR', 'passwordHash': 'right', 'isActive': true, 'isMaster': false, 'email': 'sr@bridge.one'},
      ],
      '01900000000' => [
        {'id': 'nomail', 'name': 'No Mail', 'passwordHash': 'right', 'isActive': true, 'isMaster': true, 'email': null},
      ],
      _ => const [],
    };
  }
  if (sql.contains('LEFT JOIN business_units')) {
    return [
      {'id': p['id'], 'name': p['id'] == 'dev' ? 'Dev One' : 'Rahim', 'phone': '01', 'role': 'ADMINISTRATOR', 'isActive': true, 'isMaster': p['id'] == 'dev', 'erpAccess': true, 'status': 'ACTIVE'},
    ];
  }
  if (sql.contains("current_setting('server_version')")) return [{'at': DateTime(2026, 12, 21, 10), 'version': '18.7'}];
  if (sql.contains('AS masters')) return [{'users': 104, 'open': 26, 'masters': 1, 'employees': 142, 'branches': 2, 'offices': 5}];
  if (sql.contains('FROM audit_logs')) return [{'userName': 'Master', 'actionType': 'LOGIN', 'agent': 'Mozilla/5.0', 'createdAt': DateTime(2026, 12, 21, 9), 'status': 200}];
  return const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(DeveloperApi.reset);

  final sent = <({String to, String text})>[];
  DeveloperApi api(FakeDb db, {bool mail = true, DateTime Function()? now}) => DeveloperApi(
    db,
    send: mail
        ? ({required to, required subject, required text}) async {
            sent.add((to: to, text: text));
          }
        : null,
    check: (hash, password) async => hash == 'right' && password == 'secret1',
    now: now,
  );
  String lastCode() => RegExp(r'\d{6}').firstMatch(sent.last.text)!.group(0)!;

  test('only a master login with its password and its own email gets a code', () async {
    final db = FakeDb(erp);
    final a = api(db);
    Future<String> why(String id, String password, String email) async {
      try {
        return await a.sendCode(id: id, password: password, email: email);
      } on DeveloperException catch (e) {
        return e.message;
      }
    }

    expect(await why('', 'x', 'a@b.co'), 'Enter your CPanel ID.');
    expect(await why('017', 'x', 'nope'), 'Enter a valid email address.');
    expect(await why('01600000000', 'secret1', 'dev@bridge.one'), 'Wrong CPanel ID or password.');
    expect(await why('01700000000', 'wrong', 'dev@bridge.one'), 'Wrong CPanel ID or password.');
    expect(await why('01800000000', 'secret1', 'sr@bridge.one'), 'Wrong CPanel ID or password.', reason: 'not a master');
    DeveloperApi.reset();
    expect(await why('01900000000', 'secret1', 'x@bridge.one'), contains('No email is saved'));
    expect(await why('01700000000', 'secret1', 'other@bridge.one'), contains('not the email saved'));
    expect(sent, isEmpty);
    expect(await why('017 0000-0000', 'secret1', ' Dev@Bridge.one '), 'd**@bridge.one');
    expect(sent.single.to, 'dev@bridge.one');
    expect(await why('01700000000', 'secret1', 'dev@bridge.one'), contains('Wait'), reason: 'one code a minute');
    expect(db.queries.where((q) => q.contains('INSERT INTO audit_logs')), isNotEmpty);
    sent.clear();
  });

  test('no mail server: says so; five wrong tries lock the sign-in', () async {
    final none = api(FakeDb(erp), mail: false);
    await expectLater(none.sendCode(id: '01700000000', password: 'secret1', email: 'dev@bridge.one'), throwsA(isA<DeveloperException>().having((e) => e.message, 'message', contains('email server is not set up'))));
    for (var i = 0; i < DeveloperApi.maxTries; i++) {
      await expectLater(none.sendCode(id: '01700000000', password: 'bad', email: 'dev@bridge.one'), throwsA(isA<DeveloperException>()));
    }
    await expectLater(none.sendCode(id: '01700000000', password: 'secret1', email: 'dev@bridge.one'), throwsA(isA<DeveloperException>().having((e) => e.message, 'message', contains('Too many wrong tries'))));
  });

  test('the code: wrong ones count down, it runs out, the right one gives the login', () async {
    var clock = DateTime(2026, 12, 21, 10);
    final a = api(FakeDb(erp), now: () => clock);
    await a.sendCode(id: '01700000000', password: 'secret1', email: 'dev@bridge.one');
    final code = lastCode();
    await expectLater(a.verify('000000'), throwsA(isA<DeveloperException>().having((e) => e.message, 'message', 'Wrong code. 4 tries left.')));
    expect(await a.verify(code), 'dev');
    await expectLater(a.verify(code), throwsA(isA<DeveloperException>()), reason: 'a code works once');

    clock = clock.add(const Duration(minutes: 2));
    await a.sendCode(id: '01700000000', password: 'secret1', email: 'dev@bridge.one');
    clock = clock.add(const Duration(minutes: DeveloperApi.codeMinutes + 1));
    await expectLater(a.verify(lastCode()), throwsA(isA<DeveloperException>().having((e) => e.message, 'message', contains('run out'))));
    sent.clear();
  });

  AuthService newAuth(FakeDb db) => AuthService(
    db,
    ApiClient(baseUrl: 'http://erp.test'),
    readDevice: () async => const ThisDevice(id: 'phone', name: 'Phone', platform: 'android'),
  );

  test('a developer session runs as the master and gives the phone back to its login', () async {
    final auth = newAuth(FakeDb(erp))..user = AppUser(id: 'rahim', name: 'Rahim', phone: '01', role: 'STAFF', initials: 'R', opens: const {'/sales'});
    addTearDown(auth.dispose);
    await auth.startDeveloper('dev');
    expect((auth.developer, auth.user!.id, auth.user!.opens), (true, 'dev', null), reason: 'a master opens everything');
    expect(auth.expiresAt!.difference(DateTime.now()).inMinutes, closeTo(AuthService.developerHours * 60, 1));
    await auth.signOut();
    expect((auth.developer, auth.user!.id), (false, 'rahim'));
    expect(auth.freshSignIn, isFalse, reason: "the phone's App Lock asks again");

    final empty = newAuth(FakeDb(erp));
    addTearDown(empty.dispose);
    await empty.startDeveloper('dev');
    await empty.endDeveloper('bye');
    expect((empty.signedIn, empty.notice), (false, 'bye'));
  });

  testWidgets('sign in: ID, password and email, then the code, and the CPanel opens', (tester) async {
    tester.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final db = FakeDb(erp);
    final auth = newAuth(db)..user = AppUser(id: 'boss', name: 'Boss', phone: '01', role: 'ADMINISTRATOR', initials: 'B', master: true);
    addTearDown(auth.dispose);
    final a = api(db);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Builder(
          builder: (c) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => openCpanel(c, auth, api: a),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.text('For Bridge One developers only'), findsOneWidget);

    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tester.enterText(find.byKey(const ValueKey('CPanel ID')), '01700000000');
    await tester.enterText(find.byKey(const ValueKey('Password')), 'wrong');
    await tester.enterText(find.byKey(const ValueKey('Email for the code')), 'dev@bridge.one');
    await tester.pumpAndSettle();
    await tap(find.byKey(const Key('cpanel-send')));
    expect(find.text('Wrong CPanel ID or password.'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('Password')), 'secret1');
    await tap(find.byKey(const Key('cpanel-send')));
    expect(find.textContaining('d**@bridge.one'), findsOneWidget);
    expect(find.text('Send again in 60s'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('Code')), lastCode());
    await tester.pumpAndSettle();
    await tap(find.byKey(const Key('cpanel-sign-in')));

    expect(auth.developer, isTrue);
    expect(find.text('CPanel'), findsOneWidget);
    expect(find.text('Business setup'), findsOneWidget);
    expect(find.text('104'), findsOneWidget);
    await tap(find.byKey(const Key('cpanel-end')));
    await tap(find.text('End session'));
    expect((auth.developer, auth.user!.id), (false, 'boss'));
    expect(find.text('go'), findsOneWidget, reason: 'back to the first page');
    // The resend countdown timer belongs to the closed sign-in page.
    await tester.pump(const Duration(seconds: 61));
    sent.clear();
  });

  testWidgets('a login that is not a master cannot open the CPanel', (tester) async {
    final auth = newAuth(FakeDb(erp))..user = AppUser(id: 'rahim', name: 'Rahim', phone: '01', role: 'STAFF', initials: 'R');
    addTearDown(auth.dispose);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: Builder(builder: (c) => Scaffold(body: Center(child: TextButton(onPressed: () => openCpanel(c, auth), child: const Text('go')))))));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.text('The CPanel is only for master users.'), findsOneWidget);
    expect(find.text('For Bridge One developers only'), findsNothing);
  });

  test('a master login is remembered as one', () {
    final u = AppUser.fromJson(AppUser(id: 'b', name: 'B', phone: '01', role: 'ADMINISTRATOR', initials: 'B', master: true).toJson());
    expect(u.master, isTrue);
    expect(AppUser.fromJson(const {'id': 'r', 'name': 'R'}).master, isFalse);
  });
}
