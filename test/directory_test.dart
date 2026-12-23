import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/hr/directory_api.dart';
import 'package:bridge_one/hr/directory_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

final _rows = [
  {
    'id': 'a',
    'name': 'Md. Usuf Ali',
    'employeeCode': '10000',
    'designation': 'Chief Executive Officer (CEO)',
    'department': 'Administration',
    'office': 'MBB_PLC-HO',
    'phone': '01325 088120',
    'email': 'usuf@example.com',
    'supervisor': null,
    'self': false,
  },
  {
    'id': 'b',
    'name': 'Sabbir Sharon',
    'employeeCode': '10022',
    'designation': 'Manager',
    'department': 'HR & Admin',
    'office': 'MBB_PLC-HO',
    'phone': null,
    'email': null,
    'supervisor': 'Md. Usuf Ali',
    'self': false,
  },
  {
    'id': 'c',
    'name': 'SR-Thakurgaon-Md. Rubel-Horipur',
    'employeeCode': '50067',
    'designation': 'SR',
    'department': 'Rangpur Division',
    'office': 'HO-Sales and Marketing',
    'phone': '01700000000',
    'email': null,
    'supervisor': 'DSM-Rangpur',
    'self': true,
  },
];

void main() {
  test('the list goes by position, the most senior first, then by name', () async {
    // The designations HR uses today, in no order.
    const titles = [
      'Helpar', 'Officer', 'Operator', 'Manager', 'MTO', 'Jr. Developer-(officer)', 'Assistant Manager', 'Office Assistant', 'Asst. Manager', 'Managing Director', //
      'Deputy Manager', 'Cleaner', 'Account Officer', 'Chief Executive Officer (CEO)', 'Driver', 'Chairman', 'Sr. Executive', 'Senior Executive', 'NSM', 'Executive',
      'security Incharge', 'SR', 'DSM', 'TSM',
    ];
    final rows = [
      for (final (i, t) in titles.indexed) {'id': '$i', 'name': 'Person $i', 'employeeCode': '$i', 'designation': t, 'department': null, 'office': null, 'phone': null, 'email': null, 'supervisor': null, 'self': false},
      {'id': 'x', 'name': 'No Title', 'employeeCode': 'x', 'designation': null, 'department': null, 'office': null, 'phone': null, 'email': null, 'supervisor': null, 'self': false},
    ];
    final list = await DirectoryApi(FakeDb((sql, _) => rows), userId: 'u1').load();
    final order = [for (final c in list) c.designation ?? '—'];
    expect(order.take(4), ['Chairman', 'Managing Director', 'Chief Executive Officer (CEO)', 'NSM']);
    int at(String t) => order.indexOf(t);
    expect(at('Manager') < at('Deputy Manager') && at('Deputy Manager') < at('Assistant Manager'), isTrue);
    expect(designationRank('Asst. Manager'), designationRank('Assistant Manager'));
    expect(designationRank('Sr. Executive'), designationRank('Senior Executive'));
    expect(at('Assistant Manager') < at('Senior Executive') && at('Senior Executive') < at('Executive'), isTrue);
    expect(at('DSM') < at('TSM') && at('TSM') < at('SR'), isTrue);
    expect(at('Officer') < at('Operator') && at('Operator') < at('Driver') && at('Driver') < at('Helpar'), isTrue);
    expect(order.last, '—', reason: 'no designation comes last');
    // The same position goes by name.
    final managers = [for (final c in list) if (c.designation == 'Assistant Manager' || c.designation == 'Asst. Manager') c.name];
    expect(managers, [...managers]..sort());
  });

  test('initials and search', () {
    const c = Colleague(id: 'a', name: 'Md. Usuf Ali', code: '10000', designation: 'CEO', department: 'Administration', phone: '01325-088120');
    expect(c.initials, 'MU');
    expect(const Colleague(id: 'b', name: 'MD. Mizanur Rahman Roton', code: '10004').initials, 'MM');
    expect(c.matches(''), isTrue);
    expect(c.matches('usuf'), isTrue);
    expect(c.matches('ceo admin'), isTrue);
    expect(c.matches('10000'), isTrue);
    expect(c.matches('088120'), isTrue);
    expect(c.matches('sabbir'), isFalse);
    expect(c.matches('usuf hr'), isFalse);
  });

  testWidgets('Contact Book: list, search, department filter, call and details', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final db = FakeDb((sql, _) => sql.contains('FROM employees e LEFT JOIN offices') ? _rows : const []);
    final auth = AuthService(db, ApiClient())
      ..user = AppUser(id: 'u1', name: 'Md. Rubel', phone: '01700000000', role: 'USER', initials: 'MR')
      ..expiresAt = DateTime.now().add(const Duration(hours: 12));
    final opened = <Uri>[];
    await tester.pumpWidget(
      MaterialApp(
        home: DirectoryScreen(
          auth: auth,
          launcher: (uri) async {
            opened.add(uri);
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Contact Book'), findsOneWidget);
    expect(find.text('3 colleagues'), findsOneWidget);
    expect(find.text('MU'), findsOneWidget);
    expect(find.text('No number'), findsOneWidget);

    // One tap calls; spaces are dropped from the number.
    await tester.tap(find.byTooltip('Call Md. Usuf Ali'));
    expect(opened.single, Uri(scheme: 'tel', path: '01325088120'));

    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('directory-search')), 'manager');
    await tester.pumpAndSettle();
    expect(find.text('1 of 3 colleagues'), findsOneWidget);
    expect(find.textContaining('Sabbir Sharon'), findsOneWidget);
    await tester.tap(find.byTooltip('Close search'));
    await tester.pumpAndSettle();
    expect(find.text('3 colleagues'), findsOneWidget);

    final rangpur = find.widgetWithText(ChoiceChip, 'Rangpur Division');
    await tester.scrollUntilVisible(
      rangpur,
      80,
      scrollable: find.descendant(of: find.byType(ListView).first, matching: find.byType(Scrollable)).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(rangpur);
    await tester.pumpAndSettle();
    expect(find.text('1 of 3 colleagues'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.widgetWithText(ChoiceChip, 'All'),
      -80,
      scrollable: find.descendant(of: find.byType(ListView).first, matching: find.byType(Scrollable)).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('Md. Usuf Ali').first);
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(BottomSheet), matching: find.text('Administration')), findsOneWidget);
    expect(find.text('usuf@example.com'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('directory-e-mail')));
    expect(opened.last, Uri(scheme: 'mailto', path: 'usuf@example.com'));
  });
}
