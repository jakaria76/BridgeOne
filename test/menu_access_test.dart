import 'package:bridge_one/access/access_api.dart';
import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/sales/sales_access.dart';
import 'package:bridge_one/screens/all_reports_screen.dart';
import 'package:bridge_one/screens/erp_menu.dart';
import 'package:bridge_one/screens/home_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

/// An SR: retail orders, sales orders and the sales reports.
const sr = {'/rtm/retail-order', '/sales/orders', '/sales/reports'};

AuthService signedIn(Set<String>? opens) =>
    AuthService(FakeDb(), ApiClient(baseUrl: 'http://erp.test'))..user = AppUser(id: 'u1', name: 'Momin', phone: '01700000000', role: 'USER', initials: 'M', opens: opens);

List<String> titles(Set<String>? opens, ErpModule module) => [for (final p in pagesFor(module, opens)) p.title];

void main() {
  test('every page asked about is a page the ERP gives', () {
    for (final key in menuAccess) {
      expect(accessPageModule, contains(key));
    }
  });

  test('the menu has only what the login may open', () {
    expect(menuFor(null).length, erpModules.length, reason: 'the master sees everything');
    expect(titles(sr, erpSales), ['Sales Order', 'Product Gallery', 'Sales Report', 'Sales Analytics']);
    expect(titles(sr, erpAccount), ['Expense & Advance', 'Customer Due', 'Sales Ageing']);
    expect(titles(sr, erpRtm), ['Retail Order']);
    expect([for (final (m, _) in menuFor(sr)) m.title], ['Sales', 'Account', 'HR', 'Route to Market', 'Approvals', 'Reports']);
    // Without any permission: what every employee has.
    expect([for (final (m, _) in menuFor(const {})) m.title], ['Account', 'HR', 'Approvals']);
    expect(titles(const {}, erpAccount), ['Expense & Advance']);
    expect(titles(const {}, erpHr), hasLength(erpHr.pages.length));
    expect(pinsFor(defaultPins, sr), ['Sales|Sales Order', 'HR|Attendance', 'Route to Market|Retail Order']);
  });

  test('groups add up, a full-access group gives all, a Deny wins', () async {
    Future<Map<String, Set<String>>> actions(List<Map<String, dynamic>> groups, List<Map<String, dynamic>> own) => SalesAccess(
          FakeDb((sql, _) => sql.contains('FROM user_permission_groups') ? groups : (sql.contains('FROM user_permission_overrides') ? own : const [])),
          userId: 'u1',
        ).actionsOn(['/sales/orders', '/purchase/orders']);
    final two = await actions([
      {'fullAccess': false, 'activityKey': '/sales/orders', 'canView': true},
      {'fullAccess': false, 'activityKey': '/sales/orders', 'canCreate': true},
    ], const []);
    expect(two, {'/sales/orders': {'view', 'create'}, '/purchase/orders': <String>{}});
    final full = await actions([
      {'fullAccess': true, 'activityKey': null},
    ], [
      {'activityKey': '/purchase/orders', 'action': 'view', 'effect': 'DENY'},
    ]);
    expect(full['/sales/orders'], containsAll(['view', 'manage']));
    expect(full['/purchase/orders'], isNot(contains('view')));
  });

  test('what may be opened is kept with the saved login', () {
    final user = signedIn(sr).user!;
    expect(AppUser.fromJson(user.toJson()).opens, sr);
    expect(AppUser.fromJson(signedIn(null).user!.toJson()).opens, isNull);
    expect(AppUser.fromJson(signedIn(const {}).user!.toJson()).opens, isEmpty);
  });

  Future<void> home(WidgetTester tester, Set<String>? opens) async {
    tester.view
      ..physicalSize = const Size(1080, 4800)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final auth = signedIn(opens);
    addTearDown(auth.dispose);
    await tester.pumpWidget(MaterialApp(home: HomeScreen(auth: auth)));
    await tester.pumpAndSettle();
  }

  testWidgets('home and the sidebar leave out what the login may not open', (tester) async {
    await home(tester, sr);
    expect(find.text('Sales Order'), findsOneWidget);
    expect(find.text('Sales Collection'), findsNothing);
    expect(find.text('Sales Report'), findsOneWidget);
    expect(find.text('Inventory Report'), findsNothing);
    tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
    await tester.pumpAndSettle();
    final drawer = find.byType(Drawer);
    expect(find.descendant(of: drawer, matching: find.text('Sales')), findsOneWidget);
    for (final gone in ['Purchase', 'Inventory', 'Configuration']) {
      expect(find.descendant(of: drawer, matching: find.text(gone)), findsNothing, reason: gone);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('the master still sees every module', (tester) async {
    await home(tester, null);
    expect(find.text('Sales Collection'), findsOneWidget);
    expect(find.text('Inventory Report'), findsOneWidget);
    tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
    await tester.pumpAndSettle();
    for (final m in erpModules) {
      expect(find.descendant(of: find.byType(Drawer), matching: find.text(m.title)), findsWidgets, reason: m.title);
    }
  });

  testWidgets('All Reports lists the reports the login may open', (tester) async {
    final auth = signedIn(sr);
    addTearDown(auth.dispose);
    await tester.pumpWidget(MaterialApp(home: AllReportsScreen(auth: auth)));
    await tester.pumpAndSettle();
    expect(find.text('Sales'), findsOneWidget);
    expect(find.text('Inventory'), findsNothing);
  });
}
