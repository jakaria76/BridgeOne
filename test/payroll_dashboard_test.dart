import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/hr/payroll_dashboard_api.dart';
import 'package:bridge_one/hr/payroll_dashboard_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

/// 21 Dec 2026, 10:00 in Dhaka (a Monday).
final now = DateTime.utc(2026, 12, 21, 4);
final today = DateTime.utc(2026, 12, 21);
final yesterday = DateTime.utc(2026, 12, 20);

/// Three employees: e1 on time today, e2 late today (General-G, grace 09:15), e3 absent and on leave.
FakeDb dashboardDb({bool master = true}) => FakeDb((sql, p) {
      if (sql.contains('SELECT "isMaster" FROM users')) return [{'isMaster': master}];
      if (sql.contains('FROM employees WHERE "userId" = @user')) {
        return [
          {'id': 'e1', 'name': 'Md. Usuf Ali', 'officeId': 'o1', 'joiningDate': DateTime.utc(2025, 9, 22), 'confirmationDate': null, 'supervisor': 'Shamim Ahmed(01742161920)', 'lineManager': 'Shamim Ahmed(01742161920)'},
        ];
      }
      if (sql.contains('min("punchTime") AS first, max("punchTime") AS last')) {
        return [{'first': DateTime.utc(2026, 12, 21, 3), 'last': DateTime.utc(2026, 12, 21, 4, 30), 'n': 3}];
      }
      if (sql.contains("tab = 'calendar-setup'")) {
        return [
          {'id': 'g', 'officeId': null, 'data': {'name': 'General-G', 'shortCode': 'G', 'startTime': '09:00', 'endTime': '18:00', 'graceTime': '09:15'}},
        ];
      }
      if (sql.contains('SELECT date, code, "calendarId" FROM employee_calendar_days')) return [{'date': today, 'code': 'G', 'calendarId': 'g'}];
      if (sql.contains('FROM employees e LEFT JOIN employee_salaries s')) {
        return [
          {'id': 'e1', 'office': 'o1', 'department': 'HR & Admin', 'type': 'Permanent', 'option': 'gross', 'grossOnly': 50000.0, 'structGross': null, 'sgGross': null},
          {'id': 'e2', 'office': 'o1', 'department': null, 'type': 'Probation', 'option': 'structure-gross', 'grossOnly': null, 'structGross': 0.0, 'sgGross': 30000.0},
          {'id': 'e3', 'office': 'o1', 'department': 'Accounts & Finance', 'type': 'Permanent', 'option': null, 'grossOnly': null, 'structGross': null, 'sgGross': null},
        ];
      }
      if (sql.contains('AS day, min("punchTime") AS first')) {
        return [
          {'id': 'e1', 'day': today, 'first': DateTime.utc(2026, 12, 21, 3, 5)}, // 09:05
          {'id': 'e2', 'day': today, 'first': DateTime.utc(2026, 12, 21, 3, 40)}, // 09:40, late
          {'id': 'e1', 'day': yesterday, 'first': DateTime.utc(2026, 12, 20, 3)},
          {'id': 'x9', 'day': today, 'first': DateTime.utc(2026, 12, 21, 3)}, // not active here
        ];
      }
      if (sql.contains('"employeeId"::text AS id, date, code, "calendarId"::text AS calendar FROM employee_calendar_days')) {
        return [
          {'id': 'e1', 'date': today, 'code': 'G', 'calendar': 'g'},
          {'id': 'e2', 'date': today, 'code': 'G', 'calendar': null},
          {'id': 'e1', 'date': yesterday, 'code': 'G', 'calendar': 'g'},
        ];
      }
      if (sql.contains('FROM leave_applications WHERE status')) return [{'id': 'e3', 'fromDate': today, 'toDate': DateTime.utc(2026, 12, 22)}];
      if (sql.contains('FROM movement_applications WHERE status')) return [{'id': 'e2', 'fromDate': yesterday, 'toDate': yesterday}];
      return const [];
    });

AuthService auth(FakeDb db) => AuthService(db, ApiClient())
  ..user = AppUser(id: 'u1', name: 'Md. Usuf Ali', phone: '01700000000', role: 'USER', initials: 'MU')
  ..expiresAt = DateTime.now().add(const Duration(hours: 12));

void main() {
  test('length of service and a month of pay, as the ERP counts them', () {
    expect(serviceLength(DateTime.utc(2025, 9, 22), today), '1 Years 2 Months 29 Days');
    expect(serviceLength(DateTime.utc(2027), today), 'N/A');
    expect(monthlySalary(option: 'gross', grossOnly: 100), 100);
    expect(monthlySalary(option: 'structure-basic', structGross: 0, sgGross: 80), 80);
    expect(monthlySalary(option: null, grossOnly: 100), 0);
  });

  test('Me: the day, the shift and the service', () async {
    final me = (await PayrollDashboardApi(dashboardDb(), userId: 'u1', now: now).me())!;
    expect(me.workMin, 90);
    expect((me.shiftLabel, me.shiftValue), ('General-G', '9:00 AM - 6:00 PM'));
    expect(me.supervisor, 'Shamim Ahmed(01742161920)');
  });

  test('Management: late after the grace time, leave and movement, status and pay', () async {
    final t = await PayrollDashboardApi(dashboardDb(), userId: 'u1', now: now).management();
    expect(t.total, 3);
    final a = t.attendance['Today']!;
    expect((a.present, a.late, a.absent), (1, 1, 1));
    final y = t.attendance['Yesterday']!;
    expect((y.present, y.late, y.absent), (1, 0, 2));
    expect(t.attendance['Last 7 Days']!.total, 21, reason: '3 employees × 7 days');
    expect([for (final d in t.leaveMovement) (d.label, d.leave, d.movement)], [('Today', 1, 0), ('Tomorrow', 1, 0), ('Yesterday', 0, 1)]);
    expect(t.statuses, [('Permanent', 2), ('Probation', 1)]);
    expect([for (final d in t.departments) (d.name, d.employees, d.salary)], [('Unassigned', 1, 30000.0), ('Accounts & Finance', 1, 0.0), ('HR & Admin', 1, 50000.0)]);

    await expectLater(PayrollDashboardApi(dashboardDb(master: false), userId: 'u1', now: now).management(), throwsA(isA<PayrollDashboardException>()));
  });

  testWidgets('Me for everyone; Management only for HR', (tester) async {
    tester.view.physicalSize = const Size(1080, 3400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: PayrollDashboardScreen(auth: auth(dashboardDb()), now: now)));
    await tester.pumpAndSettle();
    expect(find.text('Payroll Dashboard'), findsOneWidget);
    expect(find.text('Md. Usuf Ali'), findsOneWidget);
    expect(find.text('21 December, Monday'), findsOneWidget);
    expect(find.text('1h 30m'), findsOneWidget);
    expect(find.text('9:00 AM - 6:00 PM'), findsOneWidget);
    expect(find.text('22-09-2025'), findsOneWidget);
    for (final t in ['Attendance Calendar', 'Leave Balance', 'Notice Board', 'Holidays & Company Policy']) {
      expect(find.text(t), findsOneWidget, reason: t);
    }

    await tester.tap(find.text('Management'));
    await tester.pumpAndSettle();
    expect(find.text('Total employee 3'), findsOneWidget);
    expect(find.text('33.33% Present · 33.33% Late · 33.33% Absent'), findsOneWidget);
    await tester.tap(find.text('Yesterday').first);
    await tester.pumpAndSettle();
    expect(find.text('33.33% Present · 0% Late · 66.67% Absent'), findsOneWidget);
    expect(find.text('Leave 1 (33.33%)'), findsNWidgets(2));
    expect(find.text('Department Details'), findsOneWidget);
    expect(find.text('December 2026'), findsOneWidget);
    expect(find.text('50,000.00'), findsOneWidget);
    expect(find.text('80,000.00'), findsOneWidget, reason: 'the total');
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(MaterialApp(home: PayrollDashboardScreen(key: const ValueKey(2), auth: auth(dashboardDb(master: false)), now: now)));
    await tester.pumpAndSettle();
    expect(find.text('Management'), findsNothing);
    expect(find.text('Md. Usuf Ali'), findsOneWidget);
  });
}
