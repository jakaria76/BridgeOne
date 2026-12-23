import 'package:bridge_one/access/access_api.dart';
import 'package:bridge_one/accounts/expense_api.dart';
import 'package:bridge_one/approvals/approval_api.dart';
import 'package:bridge_one/attendance/field_day.dart';
import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/hr/leave_api.dart';
import 'package:bridge_one/hr/workspace_access.dart';
import 'package:bridge_one/notifications/notification_api.dart';
import 'package:bridge_one/purchase/po_api.dart';
import 'package:bridge_one/sales/return_api.dart';
import 'package:bridge_one/sales/sales_access.dart';
import 'package:bridge_one/screens/all_reports_screen.dart';
import 'package:bridge_one/screens/erp_menu.dart';
import 'package:bridge_one/screens/home_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

/// An SR: retail orders, sales orders and the sales reports.
const sr = {'/rtm/retail-order', '/sales/orders', '/sales/reports', '/employee/attendance'};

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
    expect(titles(sr, erpAccount), ['Customer Due', 'Sales Ageing']);
    expect(titles(sr, erpRtm), ['Retail Order']);
    expect([for (final (m, _) in menuFor(sr)) m.title], ['Sales', 'Account', 'HR', 'Route to Market', 'Reports']);
    // Without any permission: what every employee has.
    expect(menuFor(const {}), isEmpty, reason: 'no permission, no module');
    for (final m in erpModules) {
      for (final p in m.pages) {
        expect(p.access, isNotEmpty, reason: '${m.title} › ${p.title} must ask for a permission');
      }
    }
    expect(titles(const {'/accounts/expenses'}, erpAccount), ['Expense & Advance']);
    expect([for (final (m, _) in menuFor(const {approvalsPage})) m.title], ['Approvals']);
    expect(titles(const {'/employee/leave'}, erpHr), ['Leave Application', 'Movement Application']);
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

  test('My Workspace is everyone\'s unless denied', () async {
    Future<Map<String, Set<String>>> actions(List<Map<String, dynamic>> own) =>
        SalesAccess(FakeDb((sql, _) => sql.contains('FROM user_permission_overrides') ? own : const []), userId: 'u1').actionsOn(['/employee/payslips', '/sales/orders']);
    final plain = await actions(const []);
    expect(plain['/employee/payslips'], {'view', 'create', 'edit', 'delete'});
    expect(plain['/sales/orders'], isEmpty);
    final denied = await actions([{'activityKey': '/employee/payslips', 'action': 'view', 'effect': 'DENY'}]);
    expect(denied['/employee/payslips'], isNot(contains('view')));
  });

  test('Day In, leave and the rest of HR are refused when denied, but never to the master', () async {
    FakeDb db({bool master = false}) => FakeDb((sql, _) {
          if (sql.contains('FROM user_permission_overrides')) return [for (final p in [...attendancePages, ...leavePages]) {'activityKey': p, 'action': 'view', 'effect': 'DENY'}];
          if (sql.contains('"isMaster"')) return [{'isMaster': master}];
          return const [];
        });
    Matcher refused = throwsA(predicate((e) => '$e'.contains('do not have access')));
    final day = DateTime(2026);
    await expectLater(FieldDayApi(db(), userId: 'u1', userName: '', deviceId: null).punch(checkIn: true, latitude: 0, longitude: 0, accuracy: 1), refused);
    await expectLater(LeaveApi(db(), userId: 'u1').apply(leaveType: 'Casual', from: day, to: day, location: '', reason: 'x'), refused);
    expect(await workspaceRefusal(db(master: true), 'u1', attendancePages, 'attendance'), isNull);
    expect(await workspaceRefusal(FakeDb(), 'u1', attendancePages, 'attendance'), isNull, reason: 'everyone has it by default');
  });

  test('what changes another page\'s record asks for that page', () async {
    // Every action on the purchase order and sales return pages, but none on the owning page.
    FakeDb db(String page, {List<String> given = const []}) => FakeDb((sql, _) {
          if (sql.contains('"isMaster"')) return [{'isMaster': false}];
          if (sql.contains('FROM user_permission_groups')) return [{'fullAccess': false, 'activityKey': page, for (final g in given) g: true}];
          return const [];
        });
    const scope = SalesScope(unit: (id: 'b1', name: 'Unit'), offices: [], officeAccess: null, area: null, actions: {'view', 'create', 'edit', 'delete'});
    Matcher refused(String what) => throwsA(isA<SalesException>().having((e) => e.message, 'message', contains(what)));
    const all = ['canView', 'canCreate', 'canEdit', 'canDelete'];
    final orders = PurchaseOrderApi(db('/purchase/orders', given: all), userId: 'u1');
    await expectLater(orders.addSupplier(scope, officeId: 'o1', name: 'X'), refused('Supplier Profile'));
    await expectLater(orders.setMethod(scope, 'r1', 'DIRECT'), refused('Purchase Requisition'));
    expect(await PurchaseOrderApi(db('/configuration/entity-master-data/supplier-profile', given: ['canCreate']), userId: 'u1').mayAddSupplier(), isTrue);
    await expectLater(SalesReturnApi(db('/sales/returns', given: all), userId: 'u1').addReason(scope, 'X'), refused('Sales Setup'));
    await expectLater(SalesReturnApi(db('/configuration/sales-config/sales-setup', given: ['canCreate']), userId: 'u1').addReason(scope, 'X'), completes);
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
    for (final gone in ['Purchase', 'Inventory', 'Configuration', 'Approvals']) {
      expect(find.descendant(of: drawer, matching: find.text(gone)), findsNothing, reason: gone);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('a module opened in the sidebar is still open the next time', (tester) async {
    await home(tester, sr);
    final scaffold = tester.state<ScaffoldState>(find.byType(Scaffold).first);
    final drawer = find.byType(Drawer);
    Finder retail() => find.descendant(of: drawer, matching: find.text('Retail Order'));
    scaffold.openDrawer();
    await tester.pumpAndSettle();
    expect(retail(), findsNothing);
    await tester.tap(find.descendant(of: drawer, matching: find.text('Route to Market')));
    await tester.pumpAndSettle();
    expect(retail(), findsOneWidget);
    scaffold.closeDrawer();
    await tester.pumpAndSettle();
    expect(drawer, findsNothing);
    scaffold.openDrawer();
    await tester.pumpAndSettle();
    expect(retail(), findsOneWidget, reason: 'it stays open');
    // Closing it closes it for next time too.
    await tester.tap(find.descendant(of: drawer, matching: find.text('Route to Market')));
    await tester.pumpAndSettle();
    scaffold.closeDrawer();
    await tester.pumpAndSettle();
    scaffold.openDrawer();
    await tester.pumpAndSettle();
    expect(retail(), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tabs and tiles of a module without a permission are gone', (tester) async {
    await home(tester, const {});
    for (final gone in ['Sales', 'Expense', 'Create', 'RTM', 'CRM', 'HR', 'Contact', 'Sales Report']) {
      expect(find.text(gone), findsNothing, reason: gone);
    }
    await tester.tap(find.text('Menu'));
    await tester.pumpAndSettle();
    expect(find.text('Quick Access'), findsOneWidget, reason: 'the Menu tab, second in the shorter bar');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Menu: Log out at the end clears the bar and the + above a 3-button navigation bar', (tester) async {
    tester.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3
      ..padding = const FakeViewPadding(bottom: 144)
      ..viewPadding = const FakeViewPadding(bottom: 144);
    addTearDown(tester.view.reset);
    final auth = signedIn(null);
    addTearDown(auth.dispose);
    await tester.pumpWidget(MaterialApp(home: HomeScreen(auth: auth)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Menu').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Log out'), 300, scrollable: find.byType(Scrollable).first);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -3000));
    await tester.pumpAndSettle();
    final plus = tester.getRect(find.byIcon(Icons.add_rounded).last);
    expect(tester.getRect(find.text('Log out')).bottom, lessThan(plus.top), reason: 'nothing of it under the bar');
    expect(tester.takeException(), isNull);
  });

  testWidgets("Home's Manage opens the Menu tab, not in Edit", (tester) async {
    await home(tester, sr);
    await tester.tap(find.text('Manage'));
    await tester.pumpAndSettle();
    expect(find.text('Quick Access'), findsOneWidget);
    expect(find.text('Edit'), findsOneWidget, reason: 'not editing until Edit is tapped');
    expect(find.text('Done'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Menu: Edit pins a page with + and unpins it with −', (tester) async {
    await home(tester, sr);
    await tester.tap(find.text('Menu').last);
    await tester.pumpAndSettle();
    expect(find.text('Sales Report'), findsOneWidget, reason: 'only in its group');
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(find.text('Done'), findsOneWidget);
    expect(find.textContaining('of 8 free'), findsOneWidget);
    await tester.tap(find.text('Sales Report'));
    await tester.pumpAndSettle();
    expect(find.text('Sales Report'), findsNWidgets(2), reason: 'pinned: in Quick Access too, and nothing opened');
    await tester.tap(find.text('Sales Report').first);
    await tester.pumpAndSettle();
    expect(find.text('Sales Report'), findsOneWidget, reason: 'unpinned');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Edit'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the HR tab comes with an HR page; + offers Day In, Retail Order and Outlet Setup as allowed', (tester) async {
    await home(tester, const {'/accounts/expenses'});
    expect(find.text('Expense'), findsOneWidget, reason: 'the tile; Expense is no longer a tab');
    expect(find.text('Sales'), findsNothing);
    await home(tester, sr);
    expect(find.text('HR'), findsWidgets, reason: 'Attendance is an HR page');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(find.text('Day In'), findsOneWidget);
    expect(find.text('Retail Order'), findsWidgets);
    expect(find.text('Outlet Setup'), findsNothing, reason: 'an SR may not set up outlets');
    expect(tester.takeException(), isNull);
  });

  test('Expense asks for View to list and Create to save', () async {
    ExpenseApi api(List<String> given) => ExpenseApi(
          FakeDb((sql, _) {
            if (sql.contains('"isMaster"')) return [{'isMaster': false}];
            if (sql.contains('FROM user_permission_groups')) return [{'fullAccess': false, 'activityKey': '/accounts/expenses', for (final g in given) g: true}];
            return const [];
          }),
          userId: 'u1',
        );
    const me = (id: 'e1', name: 'Momin', code: null, department: null, officeId: 'o1', office: 'Dhaka', unit: 'b1');
    Matcher refused(String what) => throwsA(isA<ExpenseException>().having((e) => e.message, 'message', contains(what)));
    final day = DateTime(2026);
    await expectLater(api([]).list(me, kind: 'EXPENSE'), refused('do not have access'));
    expect(await api(['canView']).list(me, kind: 'EXPENSE'), isEmpty);
    await expectLater(api(['canView']).createAdvance(me, amount: 5, date: day), refused('Create permission'));
    await expectLater(api(['canView']).createExpense(me, category: 'Employee', date: day, lines: const []), refused('Create permission'));
    await expectLater(api(['canCreate']).createExpense(me, category: 'Employee', date: day, lines: const []), refused('at least one'));
  });

  test('whoever Approval Setup names approves, others do not', () async {
    Future<bool> approves({bool named = false, bool waiting = false}) => ApprovalApi(
          FakeDb((sql, _) {
            if (sql.contains('FROM users WHERE')) return [{'isMaster': false}];
            if (sql.contains('FROM approval_pipelines p')) return [{'feature': 'Expense', 'mine': named}];
            if (sql.contains('FROM document_approvals')) return [if (waiting) {'n': 1}];
            return const [];
          }),
          userId: 'u1',
          userName: '',
        ).approves();
    expect(await approves(), isFalse);
    expect(await approves(named: true), isTrue);
    expect(await approves(waiting: true), isTrue);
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

  testWidgets('the bell shows the unread notifications in red, and clears when they are read', (tester) async {
    tester.view
      ..physicalSize = const Size(1080, 4800)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    var unread = 3;
    final db = FakeDb((sql, _) => sql.contains('count(*)::int AS n FROM user_notifications') ? [{'n': unread}] : const []);
    final auth = AuthService(db, ApiClient(baseUrl: 'http://erp.test'))..user = AppUser(id: 'u1', name: 'Momin', phone: '01700000000', role: 'USER', initials: 'M', opens: sr);
    addTearDown(auth.dispose);
    await tester.pumpWidget(MaterialApp(home: HomeScreen(auth: auth)));
    await tester.pumpAndSettle();
    final badge = find.byKey(const Key('unread-badge'));
    expect(find.descendant(of: badge, matching: find.text('3')), findsOneWidget);
    expect(find.byTooltip('Notifications, 3 unread'), findsOneWidget);

    // Read on the Notifications page (or a push came): counted again.
    unread = 120;
    NotificationApi.changed.value++;
    await tester.pumpAndSettle();
    expect(find.descendant(of: badge, matching: find.text('99+')), findsOneWidget);
    unread = 0;
    NotificationApi.changed.value++;
    await tester.pumpAndSettle();
    expect(badge, findsNothing);
    expect(find.byTooltip('Notifications'), findsOneWidget);
  });
}
