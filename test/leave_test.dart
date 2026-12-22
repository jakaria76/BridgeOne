import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/hr/leave_api.dart';
import 'package:bridge_one/hr/leave_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

/// 13 Dec 2026, 10:00 in Dhaka (a Sunday).
final now = DateTime.utc(2026, 12, 13, 4);

/// The ERP database for one employee's leave, kept in memory: the live policy (Casual 10,
/// Sick 10, Annual 8, Leave Without Pay 5), Friday off, Victory Day on 16 Dec.
class LeaveDb extends FakeDb {
  LeaveDb({this.leavePolicies, this.sandwich = const [], this.pipeline = true, this.master = false}) : super();

  /// The master account: HR who apply for anyone.
  final bool master;

  final List<Map<String, dynamic>>? leavePolicies;
  final List<Map<String, dynamic>> sandwich;
  final bool pipeline;
  final apps = <Map<String, dynamic>>[];
  final notes = <Map<String, Object?>>[];
  int _next = 0;

  static Map<String, dynamic> policy(String name, int? quota, {Map<String, dynamic> extra = const {}}) => {
        'officeId': null,
        'effectiveFrom': DateTime.utc(2026),
        'data': {'name': name, 'yearlyQuota': quota, 'gender': 'All', ...extra},
      };

  List<Map<String, dynamic>> get _leave => leavePolicies ?? [policy('Casual Leave', 10), policy('Sick Leave', 10), policy('Annual', 8), policy('Leave Without Pay', 5)];

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    queries.add(sql);
    DateTime d(String k) => params[k] as DateTime;
    if (sql.contains('WHERE e."userId" = @user')) {
      return [
        {'id': 'e1', 'employeeCode': '50067', 'name': 'Md. Rubel', 'officeId': 'o1', 'gender': 'Male', 'joiningDate': DateTime.utc(2025, 3, 1), 'terminationDate': null, 'isActive': true, 'userId': 'u1', 'businessUnitId': 'b1'},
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
        if (params['id'] == 'e2') {'id': 'e2', 'employeeCode': '50070', 'name': 'Nasrin Akter', 'officeId': 'o1', 'gender': 'Female', 'joiningDate': DateTime.utc(2024), 'terminationDate': null, 'isActive': true, 'userId': 'u2', 'businessUnitId': 'b1'},
      ];
    }
    if (sql.contains("count(*) AS n FROM hr_policy_records WHERE tab = 'leave'")) return [{'n': _leave.length}];
    if (sql.contains('WHERE tab = @tab')) return params['tab'] == 'leave' ? _leave : sandwich;
    if (sql.contains('tab, "officeId", "effectiveFrom", data FROM hr_policy_records')) {
      return [
        {'tab': 'off-day', 'officeId': null, 'effectiveFrom': DateTime.utc(2026), 'data': {'days': ['Friday']}},
        {'tab': 'holidays', 'officeId': null, 'effectiveFrom': null, 'data': {'year': 2026, 'holidays': [{'date': '2026-12-16', 'title': 'Victory Day'}]}},
      ];
    }
    if (sql.contains('FROM employee_calendar_days')) return const [];
    final open = apps.where((a) => a['status'] == 'Pending' || a['status'] == 'Approved');
    if (sql.contains('lower("leaveType") AS type')) {
      final sums = <(String, String), int>{};
      for (final a in open.where((a) => !(a['fromDate'] as DateTime).isBefore(d('from')) && !(a['fromDate'] as DateTime).isAfter(d('to')))) {
        final key = ((a['leaveType'] as String).toLowerCase(), a['status'] as String);
        sums[key] = (sums[key] ?? 0) + (a['days'] as int);
      }
      return [for (final e in sums.entries) {'type': e.key.$1, 'status': e.key.$2, 'days': e.value}];
    }
    if (sql.contains('"fromDate" <= @to AND "toDate" >= @from')) {
      return [for (final a in open) if (!(a['fromDate'] as DateTime).isAfter(d('to')) && !(a['toDate'] as DateTime).isBefore(d('from'))) a].take(1).toList();
    }
    if (sql.contains('SELECT id, "leaveType"')) return [...apps.reversed];
    if (sql.contains('INSERT INTO leave_applications')) {
      final row = {
        'id': 'abc123${_next++}-0000',
        'employeeId': params['employee'],
        'leaveType': params['type'],
        'fromDate': params['from'],
        'toDate': params['to'],
        'days': params['days'],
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
    if (sql.contains('SELECT st."stageNo", st.name')) {
      return pipeline ? [{'stageNo': 1, 'name': 'Employee Leave Approval'}] : const [];
    }
    if (sql.contains('FROM approval_pipelines')) {
      if (!pipeline) return const [];
      return [
        {'role': 'approver', 'order': 'ANY', 'sort': 0, 'userId': 'boss'},
        // The applicant is never asked to approve their own leave.
        {'role': 'approver', 'order': 'ANY', 'sort': 1, 'userId': 'u1'},
        {'role': 'super', 'order': null, 'sort': 0, 'userId': 'hr-head'},
      ];
    }
    if (sql.contains('INSERT INTO user_notifications')) {
      notes.add(params);
      return const [];
    }
    if (sql.contains('SELECT status FROM leave_applications')) return [for (final a in apps) if (a['id'] == params['id']) a];
    if (sql.contains("SET status = 'Cancelled'")) {
      final a = apps.where((a) => a['id'] == params['id'] && a['status'] == 'Pending').firstOrNull;
      if (a == null) return const [];
      a['status'] = 'Cancelled';
      a['decidedByName'] = params['name'];
      return [a];
    }
    return const [];
  }
}

void main() {
  group('leave rules (from the ERP)', () {
    test('weekly offs and holidays are not charged', () async {
      final api = LeaveApi(LeaveDb(), userId: 'u1', now: now);
      final p = await api.preview('Casual Leave', DateTime.utc(2026, 12, 14), DateTime.utc(2026, 12, 19));
      expect(p.calendarDays, 6);
      expect(p.days, 4);
      expect(p.excluded.map((e) => e.$2), ['Holiday', 'Weekly off']);
      expect(p.remaining, 10);
      expect(p.problems, isEmpty);
    });

    test('the sandwich rule charges an off day between leave days', () async {
      final api = LeaveApi(LeaveDb(sandwich: [LeaveDb.policy('x', null, extra: {'countOffDays': true, 'countHolidays': false, 'leaveTypes': 'Casual Leave'})]), userId: 'u1', now: now);
      // Thu 17 – Sat 19: Friday lies between two working days.
      final casual = await api.preview('Casual Leave', DateTime.utc(2026, 12, 17), DateTime.utc(2026, 12, 19));
      expect(casual.days, 3);
      // Sick Leave is not covered by the rule.
      final sick = await api.preview('Sick Leave', DateTime.utc(2026, 12, 17), DateTime.utc(2026, 12, 19));
      expect(sick.days, 2);
      // An off day at the edge is never charged.
      final edge = await api.preview('Casual Leave', DateTime.utc(2026, 12, 18), DateTime.utc(2026, 12, 19));
      expect(edge.days, 1);
    });

    test('apply holds the days; cancel gives them back', () async {
      final db = LeaveDb();
      final api = LeaveApi(db, userId: 'u1', now: now);
      final ref = await api.apply(leaveType: 'casual leave', from: DateTime.utc(2026, 12, 14), to: DateTime.utc(2026, 12, 19), location: ' Thakurgaon ', reason: ' Family ');
      expect(ref, 'LV-2026-ABC123');
      expect(db.apps.single['leaveType'], 'Casual Leave');
      expect(db.apps.single['days'], 4);
      expect(db.apps.single['location'], 'Thakurgaon');
      expect(db.queries.any((q) => q.contains('pg_advisory_xact_lock')), isTrue);

      // The applicant and the approver hear of it, the super approver not before their turn; the applicant is not asked to approve.
      expect(db.notes.map((n) => n['user']), ['u1', 'boss']);
      expect(db.notes.first['title'], 'Casual Leave application submitted');
      expect(db.notes[1]['body'], 'Md. Rubel (50067): Casual Leave, 4 day(s), 2026-12-14 to 2026-12-19.');

      var o = await api.overview();
      final casual = o.balances.firstWhere((b) => b.leaveType == 'Casual Leave');
      expect((casual.remaining, casual.pending, casual.taken), (6, 4, 0));
      expect(o.applications.single.canCancel, isTrue);
      expect(o.applications.single.stage, 'Stage 1 of 1: Employee Leave Approval');

      await api.cancel(o.applications.single.id);
      o = await api.overview();
      expect(o.applications.single.status, 'Cancelled');
      expect(o.balances.firstWhere((b) => b.leaveType == 'Casual Leave').remaining, 10);
      await expectLater(api.cancel(o.applications.single.id), throwsA(isA<LeaveException>().having((e) => e.message, 'message', contains('only a pending application'))));
    });

    test('HR apply for another employee; everyone else only for themselves', () async {
      final db = LeaveDb(master: true);
      final api = LeaveApi(db, userId: 'u1', now: now);
      expect([for (final e in await api.employees('')) e.label], ['50067 - Md. Rubel', '50070 - Nasrin Akter']);
      expect((await api.overview()).manages, isTrue);
      await api.apply(leaveType: 'Casual Leave', from: DateTime.utc(2026, 12, 14), to: DateTime.utc(2026, 12, 14), location: '', reason: 'Family', employeeId: 'e2');
      expect(db.apps.single['employeeId'], 'e2');
      // The employee hears of it, not HR who entered it.
      expect(db.notes.first['user'], 'u2');
      expect(db.notes[1]['body'], 'Nasrin Akter (50070): Casual Leave, 1 day(s), 2026-12-14 to 2026-12-14.');
      await expectLater(
        api.apply(leaveType: 'Casual Leave', from: DateTime.utc(2026, 12, 21), to: DateTime.utc(2026, 12, 21), location: '', reason: 'x', employeeId: 'e9'),
        throwsA(isA<LeaveException>().having((e) => e.message, 'message', 'This employee was not found.')),
      );

      final own = LeaveApi(LeaveDb(), userId: 'u1', now: now);
      expect(await own.employees(''), isEmpty);
      expect((await own.overview()).manages, isFalse);
      await expectLater(
        own.apply(leaveType: 'Casual Leave', from: DateTime.utc(2026, 12, 14), to: DateTime.utc(2026, 12, 14), location: '', reason: 'x', employeeId: 'e2'),
        throwsA(isA<LeaveException>().having((e) => e.message, 'message', 'You can only apply for yourself.')),
      );
    });

    test('overlap, balance, year, joining date and unknown types are refused', () async {
      final db = LeaveDb();
      final api = LeaveApi(db, userId: 'u1', now: now);
      await api.apply(leaveType: 'Sick Leave', from: DateTime.utc(2026, 12, 21), to: DateTime.utc(2026, 12, 21), location: '', reason: 'Fever');
      Future<String> refused(String type, DateTime from, DateTime to) async {
        try {
          await api.apply(leaveType: type, from: from, to: to, location: '', reason: 'x');
          return 'applied';
        } on LeaveException catch (e) {
          return e.message;
        }
      }

      expect(await refused('Annual', DateTime.utc(2026, 12, 20), DateTime.utc(2026, 12, 22)), contains('overlap Sick Leave'));
      expect(await refused('Leave Without Pay', DateTime.utc(2026, 12, 1), DateTime.utc(2026, 12, 12)), contains('Only 5 day(s) of Leave Without Pay remain'));
      expect(await refused('Annual', DateTime.utc(2026, 12, 30), DateTime.utc(2027, 1, 2)), contains('cannot cross into the next year'));
      expect(await refused('Annual', DateTime.utc(2025, 2, 26), DateTime.utc(2025, 2, 27)), contains('You joined on 2025-03-01'));
      expect(await refused('Earned Leave', DateTime.utc(2026, 12, 22), DateTime.utc(2026, 12, 22)), contains('not available to you'));
      expect(await refused('Annual', DateTime.utc(2026, 12, 18), DateTime.utc(2026, 12, 18)), contains('weekly off or holiday'));
      expect(await refused('Annual', DateTime.utc(2026, 12, 22), DateTime.utc(2026, 12, 21)), contains('To Date cannot be before'));
      expect(db.apps, hasLength(1));
    });

    test('notice and attachment rules from the policy', () async {
      final api = LeaveApi(
        LeaveDb(leavePolicies: [
          LeaveDb.policy('Casual Leave', 10, extra: {'noticeDays': 3}),
          LeaveDb.policy('Sick Leave', 10, extra: {'attachmentAfterDays': 2}),
        ]),
        userId: 'u1',
        now: now,
      );
      final early = await api.preview('Casual Leave', DateTime.utc(2026, 12, 15), DateTime.utc(2026, 12, 15));
      expect(early.problems.single, contains('at least 3 day(s) in advance (from 2026-12-16)'));
      final long = await api.preview('Sick Leave', DateTime.utc(2026, 12, 13), DateTime.utc(2026, 12, 15));
      expect(long.problems.single, contains('Apply from the ERP'));
    });

    test("without a Leave policy the ERP's built-in types apply; gender-specific types need a match", () async {
      final none = await LeaveApi(LeaveDb(leavePolicies: const []), userId: 'u1', now: now).overview();
      expect(none.types.map((t) => t.name), contains('Earned Leave'));
      final mixed = await LeaveApi(
        LeaveDb(leavePolicies: [LeaveDb.policy('Maternity Leave', 112, extra: {'gender': 'Female'}), LeaveDb.policy('Casual Leave', 10)]),
        userId: 'u1',
        now: now,
      ).overview();
      expect(mixed.types.map((t) => t.name), ['Casual Leave']);
    });
  });

  group('Leave Application screen', () {
    AuthService auth(LeaveDb db) => AuthService(db, ApiClient())
      ..user = AppUser(id: 'u1', name: 'Md. Rubel', phone: '01700000000', role: 'USER', initials: 'MR')
      ..expiresAt = DateTime.now().add(const Duration(hours: 12));

    void phone(WidgetTester tester) {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
    }

    testWidgets('HR choose the employee; (i) shows that employee\'s balance', (tester) async {
      phone(tester);
      final db = LeaveDb(master: true);
      await tester.pumpWidget(MaterialApp(home: LeaveApplicationScreen(auth: auth(db), now: now)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Leave'));
      await tester.pumpAndSettle();
      expect(find.text('Leave Application'), findsOneWidget);
      expect(find.text('50067 - Md. Rubel'), findsOneWidget, reason: 'their own employee to start with');

      await tester.tap(find.byKey(const ValueKey('leave-employee')));
      await tester.pumpAndSettle();
      expect(find.text('50067 · You'), findsOneWidget);
      await tester.tap(find.text('Nasrin Akter'));
      await tester.pumpAndSettle();
      expect(find.text('50070 - Nasrin Akter'), findsOneWidget);

      await tester.tap(find.byTooltip('Leave balance'));
      await tester.pumpAndSettle();
      expect(find.text('50070 - Nasrin Akter · 2026'), findsOneWidget);
      Navigator.of(tester.element(find.text('Leave Balance'))).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Choose'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Casual Leave'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('leave-from')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('14'));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('leave-reason')), 'Family program');
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(db.apps.single['employeeId'], 'e2');
      expect(tester.takeException(), isNull);
    });

    testWidgets('an employee applies only for themselves', (tester) async {
      phone(tester);
      await tester.pumpWidget(MaterialApp(home: LeaveApplicationScreen(auth: auth(LeaveDb()), now: now)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Leave'));
      await tester.pumpAndSettle();
      expect(find.text('50067 - Md. Rubel'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('leave-employee')));
      await tester.pumpAndSettle();
      expect(find.text('Search by code or name'), findsNothing);
    });

    testWidgets('empty list, (i) balance, then apply from the form', (tester) async {
      phone(tester);
      final db = LeaveDb();
      await tester.pumpWidget(MaterialApp(home: LeaveApplicationScreen(auth: auth(db), now: now)));
      await tester.pumpAndSettle();
      expect(find.text('No leave applications'), findsOneWidget);
      expect(find.text('Leave you apply for appears here with its approval status'), findsOneWidget);

      await tester.tap(find.byTooltip('Leave balance'));
      await tester.pumpAndSettle();
      expect(find.text('Leave Balance'), findsOneWidget);
      expect(find.text('10 Remaining'), findsNWidgets(2));
      expect(find.text('8 Remaining'), findsOneWidget);
      expect(find.text('0 Taken'), findsNWidgets(4));
      Navigator.of(tester.element(find.text('Leave Balance'))).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Leave'));
      await tester.pumpAndSettle();
      expect(find.text('Leave Type'), findsOneWidget);
      expect(find.text('Enter Location'), findsOneWidget);
      expect(find.text('Reason for leave'), findsOneWidget);

      // Apply with nothing filled in: each field says what it needs.
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(find.text('Choose a leave type'), findsOneWidget);
      expect(find.text('Enter a reason'), findsOneWidget);
      expect(db.apps, isEmpty);

      await tester.tap(find.text('Choose'));
      await tester.pumpAndSettle();
      for (final t in ['Annual', 'Casual Leave', 'Leave Without Pay', 'Sick Leave']) {
        expect(find.text(t), findsOneWidget);
      }
      await tester.tap(find.text('Casual Leave'));
      await tester.pumpAndSettle();

      // From 14 Dec: the date picker opens on today's month.
      await tester.tap(find.byKey(const ValueKey('leave-from')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('14'));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('leave-to')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('19'));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('4 days of leave (of 6 days)'), findsOneWidget);
      expect(find.text('16 Dec 2026: Holiday, not counted'), findsOneWidget);
      expect(find.text('18 Dec 2026: Weekly off, not counted'), findsOneWidget);
      expect(find.text('Balance: 10 remaining, 6 after this'), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('leave-location')), 'Thakurgaon');
      await tester.enterText(find.byKey(const ValueKey('leave-reason')), 'Family program');
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();

      expect(db.apps.single['reason'], 'Family program');
      expect(find.text('Leave applied (LV-2026-ABC123). It is waiting for approval.'), findsOneWidget);
      expect(find.text('Casual Leave'), findsOneWidget);
      expect(find.text('Pending'), findsOneWidget);
      expect(find.text('14 Dec – 19 Dec 2026  ·  4 days'), findsOneWidget);

      // Cancel it.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel application'));
      await tester.pumpAndSettle();
      expect(find.text('Cancelled'), findsOneWidget);
      expect(find.text('Cancel'), findsNothing);
    });
  });
}
