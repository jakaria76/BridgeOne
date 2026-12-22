import 'package:bridge_one/attendance/attendance_view.dart';
import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/device.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_db.dart';

/// An SR with no punch today; [phones] are their employee_devices rows, [places] approved places.
AuthService srWith(List<Map<String, dynamic>> phones, {int places = 0}) {
  final db = FakeDb((sql, params) {
    if (sql.contains('to_regclass')) return [{'ok': true}];
    if (sql.contains('FROM employees e JOIN offices')) {
      return [
        {'id': 'e1', 'officeId': 'o1', 'designation': 'SR', 'isActive': true, 'terminationDate': null, 'businessUnitId': 'b1'},
      ];
    }
    if (sql.contains('SELECT "deviceId", "deviceName", status FROM employee_devices')) return phones;
    if (sql.contains('FROM employee_attendance_locations') && sql.contains('FILTER')) {
      return [
        {'approved': places, 'pending': 0},
      ];
    }
    return const [];
  });
  return AuthService(db, ApiClient(baseUrl: 'http://erp.test', client: MockClient((_) async => http.Response('{}', 404))))
    ..user = AppUser(id: 'u1', name: 'SR One', phone: '01700000000', role: 'USER', initials: 'SO', employeeCode: '30243', employeeName: 'SR One', designation: 'SR')
    ..expiresAt = DateTime.now().add(const Duration(hours: 12))
    ..device = const ThisDevice(id: 'this-phone', name: 'Pixel 8', platform: 'android');
}

Future<void> open(WidgetTester tester, AuthService auth) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(debugShowCheckedModeBanner: false, home: CheckInScreen(auth: auth)));
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
}

String chip(WidgetTester tester, String key) =>
    tester.widgetList<Text>(find.descendant(of: find.byKey(Key(key)), matching: find.byType(Text))).map((t) => t.data).join(' ');

void main() {
  testWidgets('no phone registered: the page says so and offers registration instead of Day In', (tester) async {
    await open(tester, srWith(const []));
    expect(chip(tester, 'phone-status'), 'Phone Not registered');
    expect(chip(tester, 'place-status'), 'Location Not added');
    await tester.scrollUntilVisible(find.byKey(const Key('day-in-waits')), 200, scrollable: find.byType(Scrollable).first);
    expect(find.byKey(const Key('day-in-waits')), findsOneWidget);
    expect(find.byKey(const Key('register-phone')), findsOneWidget);
    expect(find.text('Register phone'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Day In'), findsNothing);
  });

  testWidgets('this phone waiting for approval: wait, no Day In', (tester) async {
    await open(tester, srWith(const [
      {'deviceId': 'this-phone', 'deviceName': 'Pixel 8', 'status': 'Pending'},
    ]));
    expect(chip(tester, 'phone-status'), 'Phone Waiting for approval');
    expect(find.text('View registration'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Day In'), findsNothing);
  });

  testWidgets('another phone approved: names it', (tester) async {
    await open(tester, srWith(const [
      {'deviceId': 'old-phone', 'deviceName': 'Galaxy A12', 'status': 'Approved'},
    ]));
    expect(chip(tester, 'phone-status'), 'Phone Another phone');
    expect(find.textContaining('Galaxy A12'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Day In'), findsNothing);
  });

  testWidgets('this phone approved: registered status and the Day In button', (tester) async {
    await open(tester, srWith(const [
      {'deviceId': 'this-phone', 'deviceName': 'Pixel 8', 'status': 'Approved'},
    ], places: 2));
    expect(chip(tester, 'phone-status'), 'Phone Registered');
    expect(chip(tester, 'place-status'), 'Location Registered (2)');
    expect(find.byKey(const Key('register-phone')), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Day In'), findsOneWidget);
  });
}
