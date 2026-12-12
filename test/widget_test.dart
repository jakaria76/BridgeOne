import 'dart:convert';

import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/screens/home_screen.dart';
import 'package:bridge_one/screens/login_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A fake ERP: the mobile login refuses this phone number.
ApiClient fakeErp() => ApiClient(
  baseUrl: 'http://erp.test',
  client: MockClient((request) async {
    if (request.url.path == '/api/auth/mobile/login') {
      return http.Response(jsonEncode({'error': 'Invalid phone number or password.'}), 401);
    }
    if (request.url.path == '/api/ess/field-day') {
      // Checked in at 9:05 (Dhaka), not out yet.
      return http.Response(
        jsonEncode({
          'data': {
            'employee': {'id': 'e1', 'code': '30243', 'name': 'SR-Bogura-Md. Abdul Momin', 'designation': 'SR'},
            'checkIn': '2026-12-10T03:05:00.000Z',
            'checkOut': null,
            'punches': [
              {'id': 'p1', 'kind': 'CHECK_IN', 'at': '2026-12-10T03:05:00.000Z', 'latitude': 23.79, 'longitude': 90.40, 'distanceM': 120, 'outOfArea': false},
            ],
            'rules': {
              'inTime': '09:00',
              'outTime': '18:00',
              'checkInPlace': 'FIXED_POINT',
              'radiusM': 200,
              'outsideAction': 'FLAG',
              'maxAccuracyM': 50,
              'selfieOnCheckIn': false,
              'selfieOnCheckOut': true,
            },
          },
        }),
        200,
      );
    }
    return http.Response('{}', 404);
  }),
);

void main() {
  testWidgets('login asks for phone and password', (tester) async {
    await tester.pumpWidget(MaterialApp(home: LoginScreen(auth: AuthService(fakeErp()))));
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    expect(find.text('Enter your phone number.'), findsOneWidget);
    expect(find.text('Enter your password.'), findsOneWidget);
  });

  testWidgets('a refused login shows the ERP message', (tester) async {
    await tester.pumpWidget(MaterialApp(home: LoginScreen(auth: AuthService(fakeErp()))));
    // Neither field takes system-keyboard input. The phone number opens the in-app number pad.
    await tester.tap(find.byType(TextFormField).at(0));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    expect(find.text('Bridge One secure keyboard'), findsOneWidget);
    for (final d in '017000000001234'.split('')) {
      await tester.tap(find.text(d));
    }
    await tester.pump();
    // Capped at 13 digits.
    expect(tester.widget<TextFormField>(find.byType(TextFormField).at(0)).controller!.text, '0170000000012');
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.bySemanticsLabel('Delete'));
    }
    // "Next" moves to the password, which opens the full secure keyboard.
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextFormField>(find.byType(TextFormField).at(0)).controller!.text, '01700000000');
    expect(tester.testTextInput.isVisible, isFalse);
    expect(find.text('?123'), findsOneWidget);
    for (final key in 'wrong'.split('')) {
      await tester.tap(find.text(key));
    }
    await tester.pump();
    expect(tester.widget<TextFormField>(find.byType(TextFormField).at(1)).controller!.text, 'wrong');
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(find.text('Invalid phone number or password.'), findsOneWidget);
    // A refused password is cleared, as in banking apps.
    expect(tester.widget<TextFormField>(find.byType(TextFormField).at(1)).controller!.text, isEmpty);
  });

  AuthService signedIn() => AuthService(fakeErp())
    ..user = AppUser(
      id: 'u1',
      name: 'SR-Bogura-Md. Abdul Momin',
      phone: '01700000000',
      role: 'USER',
      initials: 'SA',
      employeeCode: '30243',
      employeeName: 'SR-Bogura-Md. Abdul Momin',
      designation: 'SR',
      office: 'HO-Sales and Marketing',
      officeAddress: '10th Floor, MG SAM Center, 12 Bir Uttam A. K. Khandakar Road',
      company: 'Mariners Group',
    )
    ..expiresAt = DateTime.now().add(const Duration(hours: 12));

  void phone(WidgetTester tester, {double navBar = 0}) {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    // A 3-button navigation bar (or gesture bar) at the bottom of the screen.
    tester.view.viewPadding = FakeViewPadding(bottom: navBar * 2.75, top: 24 * 2.75);
    tester.view.padding = FakeViewPadding(bottom: navBar * 2.75, top: 24 * 2.75);
    addTearDown(tester.view.reset);
  }

  testWidgets('home shows the employee, work tiles and Profile', (tester) async {
    phone(tester);
    await tester.pumpWidget(MaterialApp(home: HomeScreen(auth: signedIn())));
    await tester.pumpAndSettle();
    expect(find.text('Mariners Group'), findsOneWidget);
    expect(find.text('30243'), findsOneWidget);
    expect(find.text('Your work'), findsOneWidget);
    expect(find.text('Retail Order'), findsOneWidget);
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('Enroll No'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Sign out'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Sign out'), findsOneWidget);
  });

  testWidgets('the sidebar lists modules, account and sign out', (tester) async {
    phone(tester, navBar: 48);
    await tester.pumpWidget(MaterialApp(home: HomeScreen(auth: signedIn())));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    final menu = find.descendant(of: find.byType(Drawer), matching: find.byType(Scrollable)).first;
    for (final text in ['MODULES', 'HR', 'Route to Market', 'Approvals', 'My profile', 'Change password', 'Settings', 'Notifications']) {
      final item = find.descendant(of: find.byType(Drawer), matching: find.text(text));
      await tester.scrollUntilVisible(item, 60, scrollable: menu);
      expect(item, findsOneWidget, reason: text);
    }
    await tester.drag(menu, const Offset(0, 600));
    await tester.pumpAndSettle();
    // Sign out stays above a 3-button navigation bar.
    final screen = tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(tester.getRect(find.text('Sign out')).bottom, lessThan(screen - 48));
    await tester.tap(find.text('My profile'));
    await tester.pumpAndSettle();
    expect(find.text('Enroll No'), findsOneWidget);
  });

  testWidgets('the bottom bar sits above a 3-button navigation bar', (tester) async {
    phone(tester, navBar: 48);
    await tester.pumpWidget(MaterialApp(home: HomeScreen(auth: signedIn())));
    await tester.pumpAndSettle();
    final screen = tester.view.physicalSize.height / tester.view.devicePixelRatio;
    for (final label in ['Home', 'Attendance', 'Create', 'RTM', 'Profile']) {
      expect(tester.getRect(find.text(label).last).bottom, lessThan(screen - 48), reason: label);
    }
    await tester.tap(find.text('RTM'));
    await tester.pumpAndSettle();
    expect(find.text('Coming next in Bridge One.'), findsOneWidget);
    // + dims the screen and offers Check In above a close button.
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(find.text('Check In'), findsWidgets);
    expect(tester.getRect(find.byIcon(Icons.close_rounded)).bottom, lessThan(screen - 48));
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Check In'), findsNothing);
  });

  testWidgets('attendance shows today from the ERP and the next punch', (tester) async {
    phone(tester, navBar: 48);
    await tester.pumpWidget(MaterialApp(home: HomeScreen(auth: signedIn())));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Attendance').last);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('In since'), findsOneWidget);
    expect(find.text('Check Out'), findsOneWidget); // checked in, so the next punch is Check Out
    expect(find.text('Within 200 m of the check-in point'), findsOneWidget);
    expect(find.text('Selfie needed'), findsOneWidget);
    // No GPS in tests: the button waits for a location.
    expect(tester.widget<FilledButton>(find.ancestor(of: find.text('Check Out'), matching: find.byType(FilledButton))).onPressed, isNull);
    await tester.scrollUntilVisible(find.text('120 m from the place'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text("TODAY'S PUNCHES"), findsOneWidget);
    expect(find.text('Check In'), findsWidgets);
  });
}
