import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/hr/movement_api.dart';
import 'package:bridge_one/hr/movement_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

/// 13 Dec 2026, 10:00 in Dhaka.
final now = DateTime.utc(2026, 12, 13, 4);

/// Movement applications kept in memory, with the live two-stage Employee Movement pipeline.
class MovementDb extends FakeDb {
  MovementDb({this.master = false});

  /// The master account: HR who apply for anyone.
  final bool master;
  final apps = <Map<String, dynamic>>[];
  final notes = <Map<String, Object?>>[];
  final deletedApprovals = <Object?>[];

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    queries.add(sql);
    if (sql.contains('WHERE e."userId" = @user')) {
      return [
        {'id': 'e1', 'employeeCode': '50067', 'name': 'Md. Rubel', 'userId': 'u1', 'businessUnitId': 'b1'},
      ];
    }
    if (sql.contains('SELECT "isMaster" FROM users')) return [{'isMaster': master}];
    if (sql.contains('WHERE e."isActive" = true')) {
      return [
        {'id': 'e1', 'employeeCode': '50067', 'name': 'Md. Rubel'},
        {'id': 'e2', 'employeeCode': '50070', 'name': 'Nasrin Akter'},
      ];
    }
    if (sql.contains('WHERE e.id::text = @id')) {
      return [
        if (params['id'] == 'e2') {'id': 'e2', 'employeeCode': '50070', 'name': 'Nasrin Akter', 'userId': 'u2', 'businessUnitId': 'b1'},
      ];
    }
    if (sql.contains('FROM movement_applications WHERE "employeeId" = @id')) return [...apps.reversed];
    if (sql.contains('DELETE FROM document_approvals')) {
      deletedApprovals.add(params['feature']);
      return const [];
    }
    if (sql.contains('FROM document_approvals')) return const [];
    if (sql.contains('SELECT st."stageNo", st.name')) {
      return [
        {'stageNo': 1, 'name': 'Employee Movement Approval'},
        {'stageNo': 2, 'name': 'Employee Movement Approval'},
      ];
    }
    if (sql.contains('INSERT INTO movement_applications')) {
      final row = {
        'id': 'mv${apps.length}',
        'employeeId': params['employee'],
        'movementType': params['type'],
        'fromDate': params['from'],
        'toDate': params['to'],
        'startTime': params['start'],
        'endTime': params['end'],
        'location': params['location'],
        'reason': params['reason'],
        'status': 'Pending',
        'createdAt': now,
        'decidedByName': null,
        'decidedAt': null,
      };
      apps.add(row);
      return [row];
    }
    if (sql.contains('FROM approval_pipelines')) {
      return [
        {'role': 'approver', 'order': 'ANY', 'sort': 0, 'userId': 'sabbir'},
        {'role': 'super', 'order': null, 'sort': 0, 'userId': 'usuf'},
      ];
    }
    if (sql.contains('INSERT INTO user_notifications')) {
      notes.add(params);
      return const [];
    }
    if (sql.contains('SELECT status FROM movement_applications')) return [for (final a in apps) if (a['id'] == params['id']) a];
    if (sql.contains('DELETE FROM movement_applications')) {
      final before = apps.length;
      apps.removeWhere((a) => a['id'] == params['id'] && a['status'] == 'Pending');
      return before == apps.length ? const [] : [{'id': params['id']}];
    }
    return const [];
  }
}

void main() {
  group('movement rules (from the ERP)', () {
    String? problem({String? type = 'Official', DateTime? from, DateTime? to, String? start = '10:00', String? end = '13:00', String location = 'Dinajpur', String reason = 'Market visit'}) =>
        MovementApi.problemWith(type: type, from: from ?? DateTime.utc(2026, 12, 14), to: to ?? DateTime.utc(2026, 12, 14), startTime: start, endTime: end, location: location, reason: reason);

    test('the checks the ERP makes', () {
      expect(problem(), isNull);
      expect(problem(type: null), 'Select a movement type.');
      expect(problem(type: 'Out Station Duty'), 'Select a movement type.');
      expect(problem(to: DateTime.utc(2026, 12, 13)), 'To Date cannot be before From Date.');
      expect(problem(to: DateTime.utc(2027, 1, 13)), isNull);
      expect(problem(to: DateTime.utc(2027, 1, 14)), 'An application can cover at most 31 days.');
      expect(problem(end: '10:00'), 'To Time must be after From Time.');
      expect(problem(start: '9:00'), 'Choose the From and To times.');
      expect(problem(location: '  '), 'Enter a location.');
      expect(problem(reason: ''), 'Enter a reason.');
    });

    test('apply tells the approvers; delete removes a pending one', () async {
      final db = MovementDb();
      final api = MovementApi(db, userId: 'u1');
      await api.apply(type: 'Field Work', from: DateTime.utc(2026, 12, 14), to: DateTime.utc(2026, 12, 15), startTime: '10:00', endTime: '16:30', location: ' Dinajpur ', reason: ' Market survey ');
      expect(db.apps.single['location'], 'Dinajpur');
      expect(db.apps.single['startTime'], '10:00');
      expect(db.notes.map((n) => n['user']), ['sabbir']);
      expect(db.notes.first['title'], 'Movement application to approve: Field Work');
      expect(db.notes.first['body'], 'Md. Rubel (50067): Field Work, 2026-12-14 to 2026-12-15, 10:00–16:30, Dinajpur.');
      expect(db.notes.first['link'], '/hrm/self-service/leave-movement?movement=mv0');

      final o = await api.overview();
      expect(o.applications.single.stage, 'Stage 1 of 2: Employee Movement Approval');
      await api.delete('mv0');
      expect(db.apps, isEmpty);
      expect(db.deletedApprovals, ['Employee Movement']);
    });

    test('HR apply for another employee; everyone else only for themselves', () async {
      final db = MovementDb(master: true);
      final api = MovementApi(db, userId: 'u1');
      expect((await api.overview()).manages, isTrue);
      await api.apply(type: 'Client Visit', from: DateTime.utc(2026, 12, 14), to: DateTime.utc(2026, 12, 14), startTime: '10:00', endTime: '12:00', location: 'Rangpur', reason: 'Visit', employeeId: 'e2');
      expect(db.apps.single['employeeId'], 'e2');
      expect(db.notes.first['body'], 'Nasrin Akter (50070): Client Visit, 2026-12-14, 10:00–12:00, Rangpur.');

      final own = MovementApi(MovementDb(), userId: 'u1');
      expect((await own.overview()).manages, isFalse);
      await expectLater(
        own.apply(type: 'Official', from: DateTime.utc(2026, 12, 14), to: DateTime.utc(2026, 12, 14), startTime: '10:00', endTime: '12:00', location: 'X', reason: 'Y', employeeId: 'e2'),
        throwsA(isA<MovementException>().having((e) => e.message, 'message', 'You can only apply for yourself.')),
      );
    });

    test('a decided application cannot be deleted', () async {
      final db = MovementDb();
      final api = MovementApi(db, userId: 'u1');
      await api.apply(type: 'Official', from: DateTime.utc(2026, 12, 14), to: DateTime.utc(2026, 12, 14), startTime: '10:00', endTime: '12:00', location: 'Head office', reason: 'Meeting');
      db.apps.single['status'] = 'Approved';
      await expectLater(api.delete('mv0'), throwsA(isA<MovementException>().having((e) => e.message, 'message', 'Only pending applications can be deleted.')));
    });
  });

  testWidgets('Movement Application: empty list, the form, then the new application', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final db = MovementDb();
    final auth = AuthService(db, ApiClient())
      ..user = AppUser(id: 'u1', name: 'Md. Rubel', phone: '01700000000', role: 'USER', initials: 'MR')
      ..expiresAt = DateTime.now().add(const Duration(hours: 12));
    await tester.pumpWidget(MaterialApp(home: MovementApplicationScreen(auth: auth, now: now)));
    await tester.pumpAndSettle();
    expect(find.text('No movement applications'), findsOneWidget);

    await tester.tap(find.text('Movement'));
    await tester.pumpAndSettle();
    expect(find.text('Movement Application'), findsOneWidget);
    expect(find.text('50067 - Md. Rubel'), findsOneWidget, reason: 'an employee applies for themselves');
    for (final label in ['Employee', 'Movement Type', 'From Date', 'To Date', 'From Time', 'To Time', 'Location', 'Reason']) {
      expect(find.text(label), findsAtLeastNWidgets(1), reason: label);
    }
    expect(find.text('Reason for movement'), findsOneWidget);

    // Nothing filled in: each field says what it needs, and nothing is sent.
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(find.text('Choose a movement type'), findsOneWidget);
    expect(find.text('Enter a location'), findsOneWidget);
    expect(db.apps, isEmpty);

    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(find.text('Client Visit'), findsOneWidget);
    await tester.tap(find.text('Field Work'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('movement-from')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('14'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    // From 9:00 AM (the picker's start) to 5:00 PM.
    await tester.tap(find.byKey(const ValueKey('movement-start')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('movement-end')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('9:00 AM'), findsOneWidget);
    expect(find.text('5:00 PM'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('movement-location')), 'Dinajpur');
    await tester.enterText(find.byKey(const ValueKey('movement-reason')), 'Market survey');
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    expect(db.apps.single['startTime'], '09:00');
    expect(db.apps.single['endTime'], '17:00');
    expect(find.text('Movement applied. It is waiting for approval.'), findsOneWidget);
    expect(find.text('Field Work'), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget);
    expect(find.text('14 Dec 2026'), findsOneWidget);
    expect(find.text('9:00 AM – 5:00 PM'), findsOneWidget);

    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Delete').last);
    await tester.pumpAndSettle();
    expect(find.text('No movement applications'), findsOneWidget);
  });

  testWidgets('HR choose the employee in Movement Application', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final db = MovementDb(master: true);
    final auth = AuthService(db, ApiClient())
      ..user = AppUser(id: 'u1', name: 'Md. Rubel', phone: '01700000000', role: 'USER', initials: 'MR')
      ..expiresAt = DateTime.now().add(const Duration(hours: 12));
    await tester.pumpWidget(MaterialApp(home: MovementApplicationScreen(auth: auth, now: now)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Movement'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('movement-employee')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nasrin Akter'));
    await tester.pumpAndSettle();
    expect(find.text('50070 - Nasrin Akter'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

