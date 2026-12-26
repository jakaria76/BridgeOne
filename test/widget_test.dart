import 'package:bridge_one/attendance/attendance_calendar_screen.dart';
import 'package:bridge_one/attendance/attendance_view.dart';
import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/profile/profile_screen.dart';
import 'package:bridge_one/screens/home_screen.dart';
import 'package:bridge_one/screens/login_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_db.dart';

/// The ERP API: nothing answers (sign-in and attendance use the database).
ApiClient fakeErp() => ApiClient(baseUrl: 'http://erp.test', client: MockClient((_) async => http.Response('{}', 404)));

void main() {
  testWidgets('login asks for phone and password', (tester) async {
    await tester.pumpWidget(MaterialApp(home: LoginScreen(auth: AuthService(FakeDb(), fakeErp()))));
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    expect(find.text('Enter your phone number or ID.'), findsOneWidget);
    expect(find.text('Enter your password.'), findsOneWidget);
  });

  testWidgets('a refused login shows the sign-in message', (tester) async {
    await tester.pumpWidget(MaterialApp(home: LoginScreen(auth: AuthService(FakeDb(), fakeErp()))));
    // Neither field takes system-keyboard input. The phone number opens the in-app number pad.
    await tester.tap(find.byType(TextFormField).at(0));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    expect(find.byTooltip('Hide keyboard'), findsOneWidget);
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
    expect(find.text('Invalid phone number, ID or password.'), findsOneWidget);
    // A refused password is cleared, as in banking apps.
    expect(tester.widget<TextFormField>(find.byType(TextFormField).at(1)).controller!.text, isEmpty);
  });

  /// The ERP database for a signed-in SR: checked in at 9:05 today, not out yet.
  FakeDb fieldDb() {
    final checkInAt = DateTime.now().copyWith(hour: 9, minute: 5);
    return FakeDb((sql, params) {
      if (sql.contains('FROM employees e JOIN offices')) {
        return [
          {'id': 'e1', 'officeId': 'o1', 'designation': 'SR', 'isActive': true, 'terminationDate': null, 'businessUnitId': 'b1'},
        ];
      }
      if (sql.contains('FROM rtm_visits')) {
        return [
          {'id': 'p1', 'kind': 'CHECK_IN', 'visitedAt': checkInAt, 'latitude': 23.79, 'longitude': 90.40, 'distanceM': 120, 'outOfArea': false},
        ];
      }
      if (sql.contains('(SELECT count(*)::int FROM user_office_access')) {
        return [
          {'name': 'SR-Bogura-Md. Abdul Momin', 'phone': '01700000000', 'role': 'STAFF', 'isMaster': false, 'allOffices': false, 'createdAt': DateTime.utc(2025, 3, 1), 'employeeId': 'e1', 'employeeCode': '30243', 'isSR': true, 'company': 'Mariners Group', 'joiningDate': DateTime.utc(2025, 3, 12), 'branches': 1},
        ];
      }
      if (sql.contains('FROM rtm_attendance_configs')) {
        return [
          // A unit default and a more specific SR row: the SR row applies.
          {'officeId': null, 'designation': null, 'inTime': '10:00', 'outTime': '19:00', 'checkInPlace': 'ANYWHERE', 'latitude': null, 'longitude': null, 'radiusM': null, 'outsideAction': 'FLAG', 'maxAccuracyM': null, 'selfieOnCheckIn': false, 'selfieOnCheckOut': false},
          {'officeId': null, 'designation': ' sr ', 'inTime': '09:00', 'outTime': '18:00', 'checkInPlace': 'FIXED_POINT', 'latitude': 23.79, 'longitude': 90.40, 'radiusM': 200, 'outsideAction': 'FLAG', 'maxAccuracyM': 50, 'selfieOnCheckIn': false, 'selfieOnCheckOut': true},
        ];
      }
      return const [];
    });
  }

  AuthService signedIn() => AuthService(fieldDb(), fakeErp())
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

  testWidgets('home shows the company, Quick Access and the menu; Menu lists every function', (tester) async {
    phone(tester);
    await tester.pumpWidget(MaterialApp(home: HomeScreen(auth: signedIn())));
    await tester.pumpAndSettle();
    expect(find.text('Mariners Group'), findsOneWidget);
    expect(find.text('QUICK ACCESS'), findsOneWidget);
    expect(find.text('Retail Order'), findsOneWidget);
    expect(find.text('ALL MENU'), findsOneWidget);
    await tester.tap(find.text('Menu').last);
    await tester.pumpAndSettle();
    expect(find.text('Search menu'), findsOneWidget);
    expect(find.text('Quick Access'), findsOneWidget);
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
    final profile = find.descendant(of: find.byType(Drawer), matching: find.text('My profile'));
    await tester.ensureVisible(profile);
    await tester.pumpAndSettle();
    await tester.tap(profile);
    await tester.pumpAndSettle();
    expect(find.byType(ProfileScreen), findsOneWidget);
  });

  testWidgets('HR in the sidebar opens to its options; Attendance shows the month', (tester) async {
    phone(tester, navBar: 48);
    await tester.pumpWidget(MaterialApp(home: HomeScreen(auth: signedIn())));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    final drawer = find.byType(Drawer);
    expect(find.descendant(of: drawer, matching: find.text('Leave Application')), findsNothing);
    await tester.tap(find.descendant(of: drawer, matching: find.text('HR')));
    await tester.pumpAndSettle();
    final menu = find.descendant(of: drawer, matching: find.byType(Scrollable)).first;
    for (final option in [
      'Attendance',
      'Attendance Calendar',
      'Remote Attendance',
      'Leave Application',
      'Movement Application',
      'Employee Directory',
      'Visit Tracker',
      'Notice Board',
      'Location & Device',
      'HR & Payroll',
      'My Profile',
      'Holidays & Policy',
    ]) {
      final item = find.descendant(of: drawer, matching: find.text(option));
      await tester.scrollUntilVisible(item, 60, scrollable: menu);
      expect(item, findsOneWidget, reason: option);
    }
    // Back to the top, then Attendance.
    await tester.drag(menu, const Offset(0, 2000));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: drawer, matching: find.text('Attendance')));
    await tester.pumpAndSettle();
    expect(find.text('Attendance details'), findsOneWidget);
    expect(find.text('Attendance calendar'), findsOneWidget);
    expect(find.text('Working'), findsOneWidget);
    expect(find.text('SUN'), findsOneWidget);
    expect(find.text('IN-OUT TIME DETAILS'), findsOneWidget);
    // Today's check-in at 9:05 (In Time 9:00, no grace) is Late.
    expect(find.text('9:05 AM'), findsOneWidget);
    expect(find.text('5 min late'), findsOneWidget);
  });

  testWidgets('Attendance Calendar: Monday first, arrows change the month, (i) explains the colours', (tester) async {
    phone(tester);
    await tester.pumpWidget(MaterialApp(home: AttendanceCalendarScreen(auth: signedIn(), now: DateTime.utc(2026, 12, 13, 4))));
    await tester.pumpAndSettle();
    expect(find.text('Attendance calendar'), findsOneWidget);
    expect(find.text('December 2026'), findsOneWidget);
    // 1 Dec 2026 is a Tuesday: Monday 7 sits under "M", Tuesday 1 one column right of it.
    final m = tester.getCenter(find.text('M'));
    expect(tester.getCenter(find.text('7')).dx, moreOrLessEquals(m.dx, epsilon: 1));
    expect(tester.getCenter(find.text('1')).dx, greaterThan(m.dx + 20));
    // The legend below the calendar.
    expect(find.text('Movement'), findsOneWidget);
    expect(find.text('Off day'), findsOneWidget);

    await tester.tap(find.byTooltip('Next month'));
    await tester.pumpAndSettle();
    expect(find.text('January 2027'), findsOneWidget);
    await tester.tap(find.byTooltip('Previous month'));
    await tester.pumpAndSettle();
    expect(find.text('December 2026'), findsOneWidget);

    await tester.tap(find.byTooltip('What the colours mean'));
    await tester.pumpAndSettle();
    expect(find.text('What the colours mean'), findsOneWidget);
    expect(find.text('Movement'), findsNWidgets(2));
  });

  testWidgets('the bottom bar sits above a 3-button navigation bar', (tester) async {
    phone(tester, navBar: 48);
    await tester.pumpWidget(MaterialApp(home: HomeScreen(auth: signedIn())));
    await tester.pumpAndSettle();
    final screen = tester.view.physicalSize.height / tester.view.devicePixelRatio;
    for (final label in ['Home', 'Sales', 'Create', 'HR', 'Menu']) {
      expect(tester.getRect(find.text(label).last).bottom, lessThan(screen - 48), reason: label);
    }
    // + dims the screen and offers Check In above a close button.
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(find.text('Day In'), findsWidgets);
    expect(tester.getRect(find.byIcon(Icons.close_rounded)).bottom, lessThan(screen - 48));
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Day In'), findsNothing);
  });

  testWidgets('attendance shows today from the database and the next punch', (tester) async {
    phone(tester, navBar: 48);
    await tester.pumpWidget(MaterialApp(home: CheckInScreen(auth: signedIn())));
    // Today, the registration and the area are read (real futures), then the page shows at once.
    for (var i = 0; i < 10 && find.byKey(const Key('attendance-loading')).evaluate().isNotEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    final page = find.byType(Scrollable).first;
    expect(find.textContaining('In since'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Take selfie for Day Out'), 200, scrollable: page);
    // Checked in, so the next punch is Day Out; without the selfie it stays off.
    expect(find.text('Day Out'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.ancestor(of: find.text('Day Out'), matching: find.byType(FilledButton))).onPressed, isNull);
    await tester.scrollUntilVisible(find.text('Selfie needed'), 200, scrollable: page);
    expect(find.text('Within 200 m of the Day In point'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('120 m from the place'), 200, scrollable: page);
    expect(find.text("TODAY'S PUNCHES"), findsOneWidget);
    expect(find.text('Day In'), findsWidgets);
  });
}
