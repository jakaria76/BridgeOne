import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/rtm/rtm_dashboard_api.dart';
import 'package:bridge_one/rtm/rtm_dashboard_screen.dart';
import 'package:bridge_one/rtm/rtm_outlet_status_screen.dart';
import 'package:bridge_one/sales/sales_access.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

final now = DateTime.utc(2026, 12, 21, 6);

/// A login with View on the dashboard; [sr] makes it an SR placed on Base Point bp1, [tsm] a
/// TSM placed on the Region above both Base Points.
FakeDb dashDb({bool view = true, bool sr = true, bool tsm = false, int visits = 0, List<String> off = const [], Map<String, Object?>? seen}) => FakeDb((sql, p) {
      if (sql.contains('SELECT "isMaster" FROM users')) return [{'isMaster': false}];
      if (sql.contains('FROM user_permission_groups')) {
        return view ? [{'fullAccess': false, 'activityKey': RtmDashboardApi.page, 'canView': true, 'canCreate': false, 'canEdit': false}] : const [];
      }
      if (sql.contains('FROM user_permission_overrides')) return const [];
      if (sql.contains('FROM employees e JOIN offices')) {
        return [{'id': 'e1', 'name': 'Rahim Uddin', 'designation': tsm ? 'TSM' : sr ? 'SR' : 'Area Manager', 'isActive': true, 'officeId': 'of', 'businessUnitId': 'bu', 'unit': 'Mariners Group', 'off': off, 'route': 'r1|Route One'}];
      }
      if (sql.contains('FROM sales_territory_nodes n JOIN sales_territory_layers')) {
        return [
          {'id': 'bp1', 'name': 'BP One', 'code': 'B1', 'parentId': 'top', 'officeId': null, 'layerCode': 'BP', 'layerName': 'Base Point'},
          {'id': 'bp2', 'name': 'BP Two', 'code': 'B2', 'parentId': 'top', 'officeId': null, 'layerCode': 'BP', 'layerName': 'Base Point'},
          {'id': 'r1', 'name': 'Route One', 'code': 'R1', 'parentId': 'bp1', 'officeId': null, 'layerCode': 'RT', 'layerName': 'Route'},
          {'id': 'top', 'name': 'Region', 'code': 'T', 'parentId': null, 'officeId': null, 'layerCode': 'RG', 'layerName': 'Region'},
        ];
      }
      if (sql.contains('SELECT "nodeId" FROM sales_territory_employees')) return tsm ? [{'nodeId': 'top'}] : sr ? [{'nodeId': 'bp1'}] : const [];
      if (sql.contains('-- outlets')) {
        seen?.addAll(p);
        return [{'id': 'o1', 'name': 'Karim Store', 'code': 'OUT-1', 'phone': '01711000000', 'place': 'Market One', 'onRoute': true}, {'id': 'o2', 'name': 'Bhai Bhai', 'onRoute': false}, {'id': 'o3', 'name': 'Alif Shop', 'code': 'OUT-3', 'onRoute': true}];
      }
      if (sql.contains('-- figures')) {
        seen?.addAll(p);
        return [{'orders': 4, 'orderValue': 1200.5, 'orderingOutlets': 2, 'sales': 900, 'collection': 300, 'returns': 50, 'visits': visits, 'outstanding': 640, 'target': 31000, 'achieved': 10000, 'off': 4, 'offGone': 3, 'offToday': false, 'qty': 42, 'liftingOrder': 1500, 'liftingMtd': 1000, 'imsTarget': 2000, 'imsOrder': 1200, 'imsMtd': 800}];
      }
      if (sql.contains('-- calls')) {
        return [{'visited': visits, 'productive': 4, 'orders': 5, 'lines': 15, 'ordering': 2, 'scheduled': 40}];
      }
      if (sql.contains('-- today')) {
        return [
          {'outlet': 'o1', 'kind': 'order', 'value': 500, 'name': 'RO-9', 'cat': null, 'qty': 0, 'day': null},
          {'outlet': 'o1', 'kind': 'noOrder', 'value': 0, 'name': null, 'cat': null, 'qty': 0, 'day': null},
          {'outlet': 'o3', 'kind': 'noOrder', 'value': 0, 'name': 'Shop closed', 'cat': null, 'qty': 0, 'day': null},
          {'outlet': 'o2', 'kind': 'visit', 'value': 0, 'name': null, 'cat': null, 'qty': 0, 'day': null},
          {'outlet': 'o1', 'kind': 'line', 'value': 200, 'name': 'Mango Juice', 'cat': 'Juice', 'qty': 2, 'day': null},
          {'outlet': 'o1', 'kind': 'line', 'value': 300, 'name': 'Cream Biscuit', 'cat': 'Biscuit', 'qty': 3, 'day': null},
          {'outlet': 'o2', 'kind': 'line', 'value': 999, 'name': 'Far Away', 'cat': 'Elsewhere', 'qty': 9, 'day': null},
          {'outlet': null, 'kind': 'catTarget', 'value': 27000, 'name': null, 'cat': 'Biscuit', 'qty': 0, 'day': null},
          {'outlet': null, 'kind': 'catTarget', 'value': 2700, 'name': null, 'cat': 'Juice', 'qty': 0, 'day': null},
          {'outlet': null, 'kind': 'week', 'value': 2, 'name': 'Plan Route', 'cat': 'WORKING', 'qty': 0, 'day': DateTime.utc(2026, 12, 21)},
          {'outlet': null, 'kind': 'week', 'value': 1, 'name': 'Route One', 'cat': 'WORKING', 'qty': 0, 'day': DateTime.utc(2026, 12, 21)},
          {'outlet': null, 'kind': 'week', 'value': 1, 'name': null, 'cat': 'HOLIDAY', 'qty': 0, 'day': DateTime.utc(2026, 12, 25)},
        ];
      }
      if (sql.contains('-- lists')) {
        return [
          {'kind': 'distributor', 'name': 'Rangpur Traders', 'value': 900, 'qty': 0, 'day': null},
          {'kind': 'item', 'name': 'Mango Juice', 'value': 400, 'qty': 20, 'day': null},
          {'kind': 'sales', 'name': null, 'value': 900, 'qty': 0, 'day': DateTime.utc(2026, 12, 3)},
          {'kind': 'collection', 'name': null, 'value': 300, 'qty': 0, 'day': DateTime.utc(2026, 12, 3)},
          {'kind': 'collection', 'name': null, 'value': 100, 'qty': 0, 'day': DateTime.utc(2026, 12, 1)},
        ];
      }
      return const [];
    });

RtmDashboardApi api(FakeDb db) => RtmDashboardApi(db, userId: 'u', now: now);
final from = DateTime(2026, 12), to = DateTime(2026, 12, 21);

void main() {
  test('without View it refuses before reading anything of RTM', () async {
    final db = dashDb(view: false);
    await expectLater(api(db).load(from: from, to: to), throwsA(isA<SalesException>().having((e) => e.message, 'message', contains('access to the RTM Dashboard'))));
    expect(db.queries.where((s) => s.contains('rtm_') || s.contains('FROM employees')), isEmpty);
  });

  test('a unit with RTM turned off refuses', () async {
    await expectLater(api(dashDb(off: ['rtm'])).load(from: from, to: to), throwsA(isA<SalesException>().having((e) => e.message, 'message', contains('not used in Mariners Group'))));
  });

  test("an SR: their area, today's route, their own target", () async {
    final seen = <String, Object?>{};
    final db = dashDb(seen: seen);
    final d = await api(db).load(from: from, to: to);
    expect(d.limited, isTrue);
    expect(d.unit, 'Mariners Group');
    expect(d.route, 'Route One');
    expect(seen['limited'], isTrue);
    expect({...seen['nodes'] as List}, {'bp1', 'r1'});
    expect(seen['route'], ['r1']);
    expect(seen['personal'], isTrue);
    expect(seen['me'], 'e1');
    expect(seen['month'], '2026-12');

    // Today on the route's outlets (o1, o3): o1 ordered (its No Order does not count), o3 No Order.
    expect(d.today.outlets, 2);
    expect(d.today.ordered, 1);
    expect(d.today.noOrder, 1);
    expect(d.today.visited, 2);
    expect(d.today.pending, 0);
    expect(d.today.orderValue, 500);
    expect([for (final c in d.today.categories) c.name], ['Biscuit', 'Juice']);
    // Item targets per working day (27): Biscuit 1,000 a day, Juice 100.
    final biscuit = d.today.categories.first, juice = d.today.categories.last;
    expect(biscuit.dayTarget, 1000);
    expect(biscuit.below, isTrue);
    expect(biscuit.percent, 30);
    expect(biscuit.items.single.name, 'Cream Biscuit');
    expect(juice.below, isFalse);
    expect([for (final o in d.today.lists['visited']!) o.name], ['Alif Shop', 'Karim Store']);
    final karim = d.today.lists['ordered']!.single;
    expect((karim.code, karim.phone, karim.place, karim.value, karim.note), ('OUT-1', '01711000000', 'Market One', 500.0, 'RO-9'));
    expect(d.today.lists['noOrder']!.single.note, 'Shop closed');
    expect(d.today.lists['pending'], isEmpty);

    // The month: Lifting, IMS, calls and lines.
    expect(d.month.liftingTarget, 0);
    expect(d.month.liftingMtd, 1000);
    expect(d.month.imsTarget, 2000);
    expect(d.month.imsMtd, 800);
    expect(d.month.productivity, 10);
    expect(d.month.lpc, 3);
    expect(d.month.strikeRate, isNull);
    expect(d.month.nonBill, 0);
    expect(d.numericDistribution, 66.67);
    expect(d.target.timePass, 66.67);
    expect(d.target.targetAds, 1148.15);
    expect(d.target.currentAds, 555.56);
    expect(d.target.todayTarget, 1148.15);
    expect(d.target.qty, 42);

    // This week, Saturday to Friday: the SR Calendar wins over the Tour Plan.
    expect([for (final w in d.week) w.day.day], [19, 20, 21, 22, 23, 24, 25]);
    expect(d.week[2].route, 'Route One');
    expect(d.week[6].type, 'HOLIDAY');
    expect(d.territory, 'BP One');

    // No visit: no strike rate (never 100% of nothing).
    expect(d.strikeRate, isNull);
    expect(d.activeOutlets, 3);
    expect(d.coverage, 67);

    // 31 days, 4 off; 21 days gone, 3 of them off.
    expect(d.target.personal, isTrue);
    expect(d.target.workingDays, 27);
    expect(d.target.daysGone, 18);
    expect(d.target.percent, 32.26);
    expect(d.target.perDayLeft, 2333.33);

    expect(d.distributors.single.name, 'Rangpur Traders');
    expect(d.items.single.qty, 20);
    expect(d.channels, isEmpty);
    expect([for (final r in d.daily) r.day.day], [1, 3]);
    expect(d.daily.last.sales, 900);
    expect(d.daily.last.collection, 300);
    expect(db.queries.where((s) => RegExp(r'^\s*(INSERT|UPDATE|DELETE)').hasMatch(s)), isEmpty);
  });

  test('a manager sees every area and the team target', () async {
    final seen = <String, Object?>{};
    final d = await api(dashDb(sr: false, visits: 8, seen: seen)).load(from: from, to: to);
    expect(d.limited, isFalse);
    expect(seen['limited'], isFalse);
    expect(seen['personal'], isFalse);
    expect(d.target.personal, isFalse);
    expect(d.strikeRate, 50);
    expect(d.month.strikeRate, 50);
    expect(d.month.nonBill, 4);
    expect(d.territory, 'All Territories');
  });

  test('a TSM sees only the area under their place, with the team''s figures and targets, not their own', () async {
    final seen = <String, Object?>{};
    final db = dashDb(sr: false, tsm: true, seen: seen);
    final d = await api(db).load(from: from, to: to);
    expect(d.limited, isTrue);
    expect({...seen['nodes'] as List}, {'bp1', 'bp2', 'r1'});
    expect(seen['personal'], isFalse);
    expect(d.target.personal, isFalse);
    expect(d.territory, 'BP One, BP Two');
    final figures = db.queries.firstWhere((q) => q.contains('-- figures'));
    expect(figures, contains('(NOT @limited OR @personal OR "employeeId" IN (SELECT te."employeeId" FROM sales_territory_employees te'), reason: 'the targets of the people placed in the area');
  });

  test('target math never goes negative', () {
    const met = RtmTarget(month: '2026-12', target: 1000, achieved: 1500, workingDays: 27, daysGone: 10, personal: true);
    expect(met.perDayLeft, 0);
    expect(met.percent, 150);
    const lastDay = RtmTarget(month: '2026-12', target: 1000, achieved: 100, workingDays: 27, daysGone: 27, personal: true);
    expect(lastDay.perDayLeft, 0);
    const none = RtmTarget(month: '2026-12', target: 0, achieved: 100, workingDays: 27, daysGone: 3, personal: false);
    expect(none.percent, isNull);
    expect(none.perDayLeft, 0);
    const offDay = RtmTarget(month: '2026-12', target: 2700, achieved: 0, workingDays: 27, daysGone: 3, personal: true, offToday: true);
    expect(offDay.todayTarget, 0);
    expect(ratio(1, 0), 0);
    expect(const RtmToday(outlets: 2, ordered: 2, noOrder: 1, visited: 2, orderValue: 0, categories: []).pending, 0);
  });

  testWidgets('the screen: welcome, every Quick Access tile, target, visits, the tabs and the route', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    final db = dashDb();
    final auth = AuthService(db, ApiClient())..user = AppUser(id: 'u', name: 'Rahim Uddin', phone: '01', role: 'USER', initials: 'RU');
    var opened = false;
    await tester.pumpWidget(MaterialApp(
      home: RtmDashboardScreen(auth: auth, api: api(db), shortcuts: [
        (title: 'Retail Order', icon: Icons.receipt_long, color: Colors.teal, onTap: () => opened = true),
        (title: 'Sales Analytics', icon: Icons.insights, color: Colors.purple, onTap: null),
      ]),
    ));
    await tester.pumpAndSettle();
    expect(find.text('RTM Dashboard'), findsOneWidget);
    expect(find.text('Rahim Uddin'), findsOneWidget);
    expect(find.text('Mariners Group · your area'), findsOneWidget);

    // Every tile shows; a locked one says why and opens nothing.
    await tester.tap(find.text('Retail Order'));
    expect(opened, isTrue);
    expect(find.byIcon(Icons.lock_rounded), findsOneWidget);
    await tester.tap(find.text('Sales Analytics'));
    await tester.pump();
    expect(find.text('You do not have permission for Sales Analytics. Ask your administrator for it.'), findsOneWidget);
    tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger)).removeCurrentSnackBar();
    await tester.pumpAndSettle();

    expect(find.text('RADS'), findsOneWidget);
    expect(find.text('৳ 2,333.33'), findsOneWidget);
    expect(find.text('Total Outlet: 2'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('visit-visited')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('visit-visited')));
    await tester.pumpAndSettle();
    // Each count opens its own page.
    expect(find.text('Visited Outlets'), findsOneWidget);
    expect(find.text('Alif Shop'), findsOneWidget);
    expect(find.text('Karim Store'), findsOneWidget);
    // Karim Store ordered today: its order shows.
    expect(find.textContaining('RO-9'), findsOneWidget);
    Navigator.of(tester.element(find.text('Visited Outlets'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('visit-pending')));
    await tester.pumpAndSettle();
    expect(find.text('Pending Outlets'), findsOneWidget);
    expect(find.text('No pending outlet today.'), findsOneWidget);
    Navigator.of(tester.element(find.text('Pending Outlets'))).pop();
    await tester.pumpAndSettle();

    // Category Ratio first: today's order against today's share of the target.
    await tester.ensureVisible(find.text('Today Order & Target'));
    await tester.pumpAndSettle();
    expect(find.text('Working Day: 18 of 27'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('cat-filter-1')));
    await tester.pumpAndSettle();
    expect(find.text('Below (1)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cat-filter-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cat-Juice')), findsNothing);
    await tester.tap(find.byKey(const Key('cat-Biscuit')));
    await tester.pumpAndSettle();
    expect(find.text('Cream Biscuit'), findsOneWidget);
    await tester.tapAt(const Offset(20, 40));
    await tester.pumpAndSettle();

    Future<void> tab(String name) async {
      await tester.ensureVisible(find.byKey(Key('tab-$name')));
    await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('tab-$name')));
      await tester.pumpAndSettle();
    }

    await tab('Lifting');
    expect(find.text('MTD'), findsOneWidget);
    expect(find.text('৳ 1,000.00'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('row-Time Pass')), matching: find.text('66.67%')), findsOneWidget);
    await tab('Call');
    expect(find.descendant(of: find.byKey(const Key('row-Schedule Call')), matching: find.text('40')), findsOneWidget);
    expect(find.text('10.00%'), findsOneWidget);
    await tab('LPC');
    expect(find.descendant(of: find.byKey(const Key('row-Line Per Call')), matching: find.text('3.00')), findsOneWidget);
    await tab('RADS');
    expect(find.descendant(of: find.byKey(const Key('ads-Target ADS')), matching: find.text('1148.15')), findsOneWidget);

    // No visit this month: no strike rate.
    await tester.ensureVisible(find.byKey(const Key('kpi-Strike Rate')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('kpi-Strike Rate')), matching: find.text('—')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('route-MO')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('route-MO')), matching: find.text('Route One')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('route-FR')), matching: find.text('Holiday')), findsOneWidget);
  });

  testWidgets('a small phone with large text: nothing overflows on any tab', (tester) async {
    tester.view.physicalSize = const Size(1080, 2280);
    tester.view.devicePixelRatio = 3;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final db = dashDb();
    final auth = AuthService(db, ApiClient())..user = AppUser(id: 'u', name: 'Rahim Uddin', phone: '01', role: 'USER', initials: 'RU');
    await tester.pumpWidget(MaterialApp(home: RtmDashboardScreen(auth: auth, api: api(db), shortcuts: [for (final t in ['Attendance', 'Expense/TA-DA', 'Sales Analytics']) (title: t, icon: Icons.apps, color: Colors.teal, onTap: () {})])));
    await tester.pumpAndSettle();
    for (final name in ['Category Ratio', 'Lifting', 'IMS', 'Call', 'LPC', 'RADS']) {
      await tester.fling(find.byKey(const Key('rtm-dashboard')), const Offset(0, 4000), 4000);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byKey(Key('tab-$name')), 300, scrollable: find.descendant(of: find.byKey(const Key('rtm-dashboard')), matching: find.byType(Scrollable)).first);
      await tester.ensureVisible(find.byKey(Key('tab-$name')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('tab-$name')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byKey(const Key('route-FR')), 300, scrollable: find.descendant(of: find.byKey(const Key('rtm-dashboard')), matching: find.byType(Scrollable)).first);
      await tester.ensureVisible(find.byKey(const Key('route-FR')));
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('an Outlet Visit page: search, and Call rings the outlet', (tester) async {
    final rang = <Uri>[];
    final auth = AuthService(dashDb(), ApiClient())..user = AppUser(id: 'u', name: 'Rahim Uddin', phone: '01', role: 'USER', initials: 'RU');
    await tester.pumpWidget(MaterialApp(
      home: RtmOutletStatusScreen(
        auth: auth,
        title: 'Pending',
        color: Colors.orange,
        icon: Icons.hourglass_top_rounded,
        opener: (u) async => rang.add(u),
        outlets: const [
          (id: 'o1', name: 'Ayat Store', code: '127', phone: '01711000000', place: 'Mogbazar', value: 0.0, note: null),
          (id: 'o2', name: 'Jony Store', code: '129', phone: null, place: 'Trimoni', value: 0.0, note: null),
        ],
      ),
    ));
    expect(find.text('Pending Outlets'), findsOneWidget);
    expect(find.text('Mogbazar'), findsOneWidget);
    await tester.tap(find.byKey(const Key('call-o1')));
    expect(rang.single.toString(), 'tel:01711000000');
    // No phone: Call is off.
    expect(tester.widget<IconButton>(find.byKey(const Key('call-o2'))).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('status-search')), 'trimoni');
    await tester.pump();
    expect(find.text('Jony Store'), findsOneWidget);
    expect(find.text('Ayat Store'), findsNothing);
  });

  testWidgets('Figures: Today and Pick dates reload only the figures, the page stays', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    final seen = <String, Object?>{};
    final db = dashDb(seen: seen);
    final auth = AuthService(db, ApiClient())..user = AppUser(id: 'u', name: 'Rahim Uddin', phone: '01', role: 'USER', initials: 'RU');
    await tester.pumpWidget(MaterialApp(home: RtmDashboardScreen(auth: auth, api: api(db))));
    await tester.pumpAndSettle();
    final list = find.descendant(of: find.byKey(const Key('rtm-dashboard')), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.byKey(const Key('period-today')), 300, scrollable: list);
    await tester.pumpAndSettle();
    expect(find.text('FIGURES · 1 DEC – 21 DEC', skipOffstage: false), findsOneWidget);
    final before = tester.getTopLeft(find.byKey(const Key('period-today'))).dy;

    await tester.tap(find.byKey(const Key('period-today')));
    await tester.pump();
    // The page is not swapped for a loader: the list and the chips stay where they were.
    expect(find.byKey(const Key('rtm-dashboard')), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('figures-loading'), skipOffstage: false), findsNothing);
    expect(seen['from'], '2026-12-21');
    expect(seen['to'], '2026-12-21');
    expect(find.text('FIGURES · 21 DEC', skipOffstage: false), findsOneWidget);
    expect(tester.getTopLeft(find.byKey(const Key('period-today'))).dy, closeTo(before, 1));

    // Pick dates: a quick range, then From changed by hand.
    await tester.tap(find.byKey(const Key('period-custom')));
    await tester.pumpAndSettle();
    expect(find.text('Pick dates'), findsWidgets);
    await tester.tap(find.byKey(const Key('range-Last 7 days')));
    await tester.pumpAndSettle();
    expect(find.text('7 days'), findsOneWidget);
    await tester.tap(find.byKey(const Key('range-apply')));
    await tester.pumpAndSettle();
    expect(seen['from'], '2026-12-15');
    expect(find.text('FIGURES · 15 DEC – 21 DEC', skipOffstage: false), findsOneWidget);
    expect(find.text('15 Dec – 21 Dec'), findsOneWidget);

    // This month from the sheet lights This month.
    await tester.tap(find.byKey(const Key('period-custom')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('range-This month')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('range-apply')));
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(find.byKey(const Key('period-month'))).selected, isTrue);
    expect(find.text('FIGURES · 1 DEC – 21 DEC', skipOffstage: false), findsOneWidget);
  });
}
