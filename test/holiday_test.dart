import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/hr/holiday_api.dart';
import 'package:bridge_one/hr/holiday_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

/// 13 Dec 2026, 10:00 in Dhaka.
final now = DateTime.utc(2026, 12, 13, 4);

Map<String, dynamic> record(String tab, Map<String, Object?> data, {String? office, String? officeName, String? employee, DateTime? from, DateTime? to}) => {
      'id': 'r${data.hashCode}',
      'tab': tab,
      'officeId': office,
      'office': officeName,
      'employeeId': employee,
      'effectiveFrom': from,
      'effectiveTo': to,
      'data': data,
    };

/// Employee e1 in office o1 (Bogura Depot); records of o1, of every office and of another office o2.
FakeDb holidayDb({bool linked = true, List<Map<String, dynamic>> extra = const []}) => FakeDb((sql, params) {
      if (sql.contains('FROM employees e JOIN offices o')) return linked ? [{'id': 'e1', 'officeId': 'o1', 'office': 'Bogura Depot'}] : const [];
      if (sql.contains('FROM hr_policy_records r')) {
        return [
          ...extra,
          record('holidays', {
            'name': 'National 2026',
            'year': 2026,
            'holidays': [
              {'date': '2026-12-16', 'title': 'Victory Day', 'holidayType': 'Public'},
              {'date': '2026-03-26', 'title': 'Independence Day', 'holidayType': 'Public'},
            ],
          }),
          record('holidays', {
            'name': 'Bogura 2026',
            'year': 2026,
            'holidays': [
              {'date': '2026-12-16', 'title': 'Victory Day', 'holidayType': 'Public'},
              {'date': '2026-12-25', 'title': 'Christmas', 'holidayType': 'Religious'},
            ],
          }, office: 'o1', officeName: 'Bogura Depot'),
          record('holidays', {
            'name': 'Sirajganj 2026',
            'year': 2026,
            'holidays': [
              {'date': '2026-06-01', 'title': 'Factory Day', 'holidayType': 'Company'},
            ],
          }, office: 'o2', officeName: 'Sirajganj Factory'),
          record('holidays', {
            'name': 'National 2027',
            'year': 2027,
            'holidays': [
              {'date': '2027-02-21', 'title': 'Language Martyrs Day', 'holidayType': 'Public'},
            ],
          }),
          record('policy', {'name': 'Leave Policy', 'category': 'Leave', 'description': 'Apply three days ahead.'}, from: DateTime.utc(2026, 1, 1)),
          record('policy', {'name': 'Factory Safety', 'category': 'Conduct', 'description': 'Helmets on.'}, office: 'o2', officeName: 'Sirajganj Factory', from: DateTime.utc(2026, 1, 1)),
          record('off-day', {'days': ['Friday', 'Saturday']}, office: 'o1', officeName: 'Bogura Depot', from: DateTime.utc(2026, 1, 1)),
          record('off-day', {'days': ['Friday']}, from: DateTime.utc(2025, 1, 1)),
        ];
      }
      return const [];
    });

void main() {
  test("this office's and every office's holidays, once each, in order; another office's left out", () async {
    final data = await HolidayApi(holidayDb(), userId: 'u1', now: now).load();
    expect(data.year, 2026);
    expect(data.years, [2026, 2027]);
    expect(data.holidays.map((h) => '${h.date.month}/${h.date.day} ${h.title}'), ['3/26 Independence Day', '12/16 Victory Day', '12/25 Christmas']);
    expect(data.holidays.last.type, 'Religious');
    expect(data.policies.map((p) => p.name), ['Leave Policy']);
    expect(data.weeklyOff, ['Saturday', 'Friday']);
    expect((await HolidayApi(holidayDb(), userId: 'u1', now: now).load(year: 2027)).holidays.single.title, 'Language Martyrs Day');
  });

  test('the holiday group and policy HR assigned count too', () async {
    final assign = record('employee-assign', {'calendar': 'General', 'holidayGroup': 'Sirajganj 2026', 'policy': 'Factory Safety'}, employee: 'e1', from: DateTime.utc(2026, 1, 1));
    final data = await HolidayApi(holidayDb(extra: [assign]), userId: 'u1', now: now).load();
    expect(data.holidays.map((h) => h.title), contains('Factory Day'));
    expect(data.policies.first.name, 'Factory Safety');
    expect(data.policies.first.assigned, isTrue);

    // An assignment that has ended does not.
    final ended = record('employee-assign', {'holidayGroup': 'Sirajganj 2026'}, employee: 'e1', from: DateTime.utc(2025, 1, 1), to: DateTime.utc(2025, 12, 31));
    expect((await HolidayApi(holidayDb(extra: [ended]), userId: 'u1', now: now).load()).holidays.map((h) => h.title), isNot(contains('Factory Day')));
  });

  test('without an employee record only every office is shown', () async {
    final data = await HolidayApi(holidayDb(linked: false), userId: 'u1', now: now).load();
    expect(data.linked, isFalse);
    expect(data.holidays.map((h) => h.title), ['Independence Day', 'Victory Day']);
    expect(data.weeklyOff, ['Friday']);
  });

  testWidgets('the page shows the next holiday, the policy and the holidays by month', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final auth = AuthService(holidayDb(), ApiClient())..user = AppUser(id: 'u1', name: 'Md. Rubel', phone: '01700000000', role: 'STAFF', initials: 'MR');
    await tester.pumpWidget(MaterialApp(home: HolidayPolicyScreen(auth: auth, now: now)));
    await tester.pumpAndSettle();

    expect(find.text('Holidays & Policy'), findsOneWidget);
    expect(find.text('NEXT HOLIDAY'), findsOneWidget);
    expect(find.text('In 3 days'), findsOneWidget);
    expect(find.text('Saturday, Friday'), findsOneWidget);
    expect(find.text('Company Policy'), findsOneWidget);
    expect(find.text('Leave Policy'), findsOneWidget);
    expect(find.text('3 in 2026'), findsOneWidget);
    expect(find.text('MARCH'), findsOneWidget);
    expect(find.text('Passed'), findsOneWidget);

    await tester.tap(find.text('Leave Policy'));
    await tester.pumpAndSettle();
    expect(find.text('Apply three days ahead.'), findsOneWidget);
    Navigator.of(tester.element(find.text('Apply three days ahead.'))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Next year'));
    await tester.pumpAndSettle();
    expect(find.text('Language Martyrs Day'), findsWidgets);
    expect(find.text('No policy found'), findsNothing);
  });

  testWidgets('nothing set up: the empty notes', (tester) async {
    final auth = AuthService(FakeDb(), ApiClient())..user = AppUser(id: 'u1', name: 'Md. Rubel', phone: '01700000000', role: 'STAFF', initials: 'MR');
    await tester.pumpWidget(MaterialApp(home: HolidayPolicyScreen(auth: auth, now: now)));
    await tester.pumpAndSettle();
    expect(find.text('No policy found'), findsOneWidget);
    expect(find.text('No holidays for 2026'), findsOneWidget);
  });
}
