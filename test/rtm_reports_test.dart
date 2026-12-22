import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/rtm/outlet_api.dart' show OutletException;
import 'package:bridge_one/rtm/outlet_scan.dart';
import 'package:bridge_one/rtm/retail_order_api.dart';
import 'package:bridge_one/rtm/rtm_access.dart';
import 'package:bridge_one/rtm/rtm_order_report_api.dart';
import 'package:bridge_one/rtm/rtm_report_api.dart';
import 'package:bridge_one/rtm/rtm_reports_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart' show FlutterMap;
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

final now = DateTime.utc(2026, 12, 21, 6);

Map<String, Object?> node(String id, String name, String? parent, String code, String layer, int level) =>
    {'id': id, 'name': name, 'code': id.toUpperCase(), 'parentId': parent, 'officeId': null, 'layerCode': code, 'layerName': layer, 'level': level};

final nodes = [
  node('nat', 'Bangladesh', null, 'NAT', 'National', 1),
  node('bp1', 'BP One', 'nat', 'BP', 'Base Point', 4),
  node('r1', 'Route One', 'bp1', 'RTE', 'Route', 5),
  node('m1', 'Market One', 'r1', 'MKT', 'Market', 6),
  node('m2', 'Market Two', 'r1', 'MKT', 'Market', 6),
];

/// A manager login holding [pages] (View).
FakeDb reportDb({List<String> pages = const ['/rtm/sales-analytics', '/rtm/retail-order', '/rtm/distributor-stock'], List<Map<String, Object?>> Function(String sql, Map<String, Object?> p)? rows}) =>
    FakeDb((sql, p) {
      if (sql.contains("'office' AS kind")) {
        return [
          {'kind': 'office', 'id': 'of', 'name': 'Head Office', 'extra': null, 'extra2': null},
          {'kind': 'distributor', 'id': 'd1', 'name': 'D1 · Rangpur Traders', 'extra': 'g1', 'extra2': 'of'},
          {'kind': 'item', 'id': 'i1', 'name': 'I1 · Mango Juice', 'extra': null, 'extra2': null},
        ];
      }
      if (sql.contains('SELECT "isMaster" FROM users')) return [{'isMaster': false}];
      if (sql.contains('FROM user_permission_groups')) {
        return [for (final k in pages) {'fullAccess': false, 'activityKey': k, 'canView': true, 'canCreate': false, 'canEdit': false}];
      }
      if (sql.contains('FROM user_permission_overrides')) return const [];
      if (sql.contains('FROM employees e JOIN offices')) {
        return [{'id': 'e1', 'employeeCode': 'E1', 'name': 'Rahim Uddin', 'designation': 'Area Manager', 'isActive': true, 'officeId': 'of', 'businessUnitId': 'bu', 'unit': 'Mariners Group', 'off': const []}];
      }
      if (sql.contains('FROM sales_territory_nodes n JOIN sales_territory_layers')) return nodes;
      if (sql.contains('FROM sales_territory_layers WHERE')) {
        return [
          {'id': 'l1', 'name': 'National', 'code': 'NAT', 'level': 1, 'isTerritory': false},
          {'id': 'l4', 'name': 'Base Point', 'code': 'BP', 'level': 4, 'isTerritory': false},
          {'id': 'l5', 'name': 'Route', 'code': 'RTE', 'level': 5, 'isTerritory': false},
          {'id': 'l6', 'name': 'Market', 'code': 'MKT', 'level': 6, 'isTerritory': false},
        ];
      }
      if (sql.contains('FROM sales_territory_employees')) return const [];
      return rows?.call(sql, p) ?? const [];
    });

AuthService authOf(FakeDb db) => AuthService(db, ApiClient())..user = AppUser(id: 'u', name: 'Rahim Uddin', phone: '01', role: 'USER', initials: 'RU');
RtmReportDef defOf(String key) => rtmReports.firstWhere((d) => d.key == key);

void main() {
  test('every Report Type of the ERP is listed once, the Stock Report opens on Distributor Stock', () {
    expect(rtmReports, hasLength(25));
    expect({for (final r in rtmReports) r.key}, hasLength(25));
    expect(rtmStockReport.page, '/rtm/distributor-stock');
    expect(rtmReports.where((r) => r.page != RtmReportApi.analyticsPage), isEmpty);
  });

  test('without View on RTM Sales Analytics a report refuses before reading RTM', () async {
    final db = reportDb(pages: const ['/rtm/retail-order']);
    final api = RtmReportApi(db, userId: 'u', now: now);
    await expectLater(api.run(defOf('DATE_WISE'), RtmReportQuery(from: DateTime(2026, 12), to: DateTime(2026, 12, 21))),
        throwsA(isA<SalesException>().having((e) => e.message, 'message', contains('access to RTM Sales Analytics'))));
    expect(db.queries.where((s) => s.contains('rtm_')), isEmpty);
    // The Stock Report goes by Distributor Stock instead.
    await expectLater(api.run(rtmStockReport, RtmReportQuery(from: DateTime(2026, 12), to: DateTime(2026, 12, 21))),
        throwsA(isA<SalesException>().having((e) => e.message, 'message', contains('access to Distributor Stock'))));
  });

  test('required filters, the date range and the area are checked', () async {
    final api = RtmReportApi(reportDb(), userId: 'u', now: now);
    await expectLater(api.run(defOf('GEO_SALES'), RtmReportQuery(date: DateTime(2026, 12, 21))), throwsA(isA<SalesException>().having((e) => e.message, 'message', 'Pick the market.')));
    await expectLater(api.run(defOf('DATE_WISE'), RtmReportQuery(from: DateTime(2026, 12, 5), to: DateTime(2026, 12, 1))), throwsA(isA<SalesException>().having((e) => e.message, 'message', contains('on or after'))));
    await expectLater(api.run(defOf('DATE_WISE'), RtmReportQuery(from: DateTime(2025, 1, 1), to: DateTime(2026, 12, 1))), throwsA(isA<SalesException>().having((e) => e.message, 'message', contains('one year'))));
    await expectLater(api.run(defOf('DATE_WISE'), RtmReportQuery(from: DateTime(2026, 12), to: DateTime(2026, 12, 2), nodeId: 'nowhere')), throwsA(isA<SalesException>().having((e) => e.message, 'message', contains('Unknown area'))));
    await expectLater(api.run(defOf('ROUTE_COLLECTION'), RtmReportQuery(from: DateTime(2026, 12), to: DateTime(2026, 12, 2))), throwsA(isA<SalesException>().having((e) => e.message, 'message', contains('User Wise Route'))));
  });

  test('options: offices, distributors, items and Sales Setup by layer', () async {
    final o = await RtmReportApi(reportDb(), userId: 'u', now: now).options(defOf('DISTRIBUTOR'));
    expect(o.unit, 'Mariners Group');
    expect(o.distributors.single.groupId, 'g1');
    expect([for (final l in o.layers) '${l.name}:${l.nodes.length}'], ['National:1', 'Base Point:1', 'Route:1', 'Market:2']);
    expect(o.limited, isFalse);
  });

  test('Date Wise: a row per day, net = sales − returns, with TWD, DWD and RADT', () async {
    final db = reportDb(rows: (sql, p) {
      if (sql.contains('FROM rtm_calendar_days')) return [{'day': DateTime.utc(2026, 12, 25)}];
      if (sql.contains('FROM rtm_targets')) return [{'t': 3100.0}];
      if (sql.contains('GROUP BY x.day')) return [{'day': DateTime.utc(2026, 12, 3), 'orders': 2, 'orderValue': 500.0, 'sales': 400.0, 'returns': 50.0, 'collection': 100.0}];
      return const [];
    });
    final r = await RtmReportApi(db, userId: 'u', now: now).run(defOf('DATE_WISE'), RtmReportQuery(from: DateTime(2026, 12), to: DateTime(2026, 12, 31)));
    expect(r.rows, hasLength(31));
    expect(r.rows[2], containsPair('net', 350.0));
    expect(r.rows[2], containsPair('day', '03/12/2026'));
    // 31 days less the off day; 21 gone.
    expect(r.note, contains('TWD 30 · DWD 21'));
    expect(r.note, contains('RADT ${((3100 - 350) / 9 * 100).round() / 100}'));
  });

  test('Ranking: highest first, ties share a rank, contribution adds to 100', () async {
    final db = reportDb(rows: (sql, p) {
      if (sql.contains('WITH v AS')) {
        return [
          {'k': 'd1', 'v': 500.0, 'qty': null, 'name': 'D1 · Rangpur Traders'},
          {'k': 'd2', 'v': 300.0, 'qty': null, 'name': 'D2 · Dinajpur Store'},
          {'k': 'd3', 'v': 500.0, 'qty': null, 'name': 'D3 · Bogura Mart'},
          {'k': 'd4', 'v': 200.0, 'qty': null, 'name': 'D4 · Nilphamari Hub'},
        ];
      }
      return const [];
    });
    final r = await RtmReportApi(db, userId: 'u', now: now).run(defOf('RANKING'), RtmReportQuery(from: DateTime(2026, 12), to: DateTime(2026, 12, 21)));
    expect([for (final row in r.rows) row['rank']], [1, 1, 3, 4]);
    // Ties go by name.
    expect([for (final row in r.rows) row['name']], ['D1 · Rangpur Traders', 'D3 · Bogura Mart', 'D2 · Dinajpur Store', 'D4 · Nilphamari Hub']);
    expect(r.rows.fold(0.0, (s, row) => s + (row['share'] as double)), closeTo(100, 0.05));
    await expectLater(RtmReportApi(db, userId: 'u', now: now).run(defOf('RANKING'), RtmReportQuery(from: DateTime(2026, 12), to: DateTime(2026, 12, 21), rankWhat: 'PRODUCT', rankBy: 'COLLECTION')),
        throwsA(isA<SalesException>()));
  });

  test('order stages: rejected, full, partial and pending', () {
    RtmOrderRow row(String status, double qty, double delivered) =>
        RtmOrderRow(id: 'x', number: 'RO-1', date: DateTime(2026, 12, 1), status: status, outlet: 'O', distributor: 'D', orderedQty: qty, deliveredQty: delivered);
    expect(row('CANCELLED', 5, 0).stage, OrderStage.reject);
    expect(row('REJECTED', 5, 0).stage, OrderStage.reject);
    expect(row('COMPLETED', 5, 0).stage, OrderStage.full);
    expect(row('APPROVED', 5, 5).stage, OrderStage.full);
    expect(row('APPROVED', 5, 2).stage, OrderStage.partial);
    expect(row('PENDING', 5, 0).stage, OrderStage.pending);
  });

  test('Order Report: needs View on Retail Order and passes the area under the pick', () async {
    await expectLater(RtmOrderReportApi(reportDb(pages: const ['/rtm/sales-analytics']), userId: 'u', now: now).orders(from: DateTime(2026, 12), to: DateTime(2026, 12, 21)),
        throwsA(isA<OutletException>().having((e) => e.message, 'message', contains('Retail Order'))));
    final seen = <String, Object?>{};
    final db = reportDb(rows: (sql, p) {
      if (sql.contains('FROM rtm_orders d JOIN rtm_outlets o')) {
        seen.addAll(p);
        return const [];
      }
      return const [];
    });
    await RtmOrderReportApi(db, userId: 'u', now: now).orders(nodeId: 'r1', from: DateTime(2026, 12), to: DateTime(2026, 12, 21));
    expect(seen['all'], isFalse);
    expect(seen['nodes'], unorderedEquals(['r1', 'm1', 'm2']));
    expect(seen['from'], '2026-12-01');
  });

  test('Outlet Report needs View on RTM Sales Analytics and reads the picked day', () async {
    final denied = RetailOrderApi(reportDb(pages: const ['/rtm/retail-order']), userId: 'u', userName: 'R', now: now);
    await expectLater(denied.sheet('bp1', date: DateTime(2026, 12, 20), page: RtmPage.analytics), throwsA(isA<OutletException>()));
    final seen = <String, Object?>{};
    final db = reportDb(rows: (sql, p) {
      if (sql.contains('FROM rtm_outlets o JOIN customers c')) seen.addAll(p);
      return const [];
    });
    await RetailOrderApi(db, userId: 'u', userName: 'R', now: now).sheet('bp1', date: DateTime(2026, 12, 20), page: RtmPage.analytics);
    expect(seen['day'], DateTime.utc(2026, 12, 20));
  });

  testWidgets('Sales Analytics lists the reports and opens one with its filters', (tester) async {
    final db = reportDb(rows: (sql, p) {
      if (sql.contains('GROUP BY x.day')) return [{'day': DateTime.utc(2026, 12, 3), 'orders': 2, 'orderValue': 500.0, 'sales': 400.0, 'returns': 50.0, 'collection': 100.0}];
      if (sql.contains('FROM rtm_targets')) return [{'t': 0.0}];
      return const [];
    });
    await tester.pumpWidget(MaterialApp(home: RtmSalesAnalyticsScreen(auth: authOf(db))));
    expect(find.text('Channel Wise Order Vs Delivery Report'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'date wise');
    await tester.pump();
    expect(find.byKey(const Key('report-DATE_WISE')), findsOneWidget);
    expect(find.byKey(const Key('report-RANKING')), findsNothing);
    await tester.tap(find.byKey(const Key('report-DATE_WISE')));
    await tester.pumpAndSettle();
    expect(find.text('Date Wise Sales Report'), findsOneWidget);
    expect(find.byKey(const Key('filter-From Date')), findsOneWidget);
    expect(find.byKey(const Key('filter-Base Point')), findsOneWidget);
    expect(find.textContaining('Total · ${DateTime.now().day} rows'), findsOneWidget, reason: 'the 1st of this month to today');
  });

  testWidgets('Order Report: status chips count and filter the orders', (tester) async {
    final db = reportDb(rows: (sql, p) {
      if (sql.contains('FROM rtm_orders d JOIN rtm_outlets o')) {
        Map<String, Object?> o(String n, String status, double qty, double delivered) => {
              'id': n, 'number': n, 'orderDate': DateTime.utc(2026, 12, 20), 'status': status, 'total': 1000.0, 'outlet': 'O1 · Karim Store', 'distributor': 'Rangpur Traders',
              'sr': 'Rahim', 'srCode': 'E1', 'node': 'm1', 'items': 2, 'qty': qty, 'delivered': delivered, 'deliveredValue': delivered * 100,
            };
        return [o('RO-1', 'PENDING', 5, 0), o('RO-2', 'APPROVED', 5, 2), o('RO-3', 'COMPLETED', 5, 5), o('RO-4', 'REJECTED', 5, 0), o('RO-5', 'APPROVED', 4, 0)];
      }
      return const [];
    });
    await tester.pumpWidget(MaterialApp(home: RtmOrderReportScreen(auth: authOf(db), now: now)));
    await tester.pumpAndSettle();
    expect(find.text('All (5)'), findsOneWidget);
    expect(find.text('Pending (2)'), findsOneWidget);
    expect(find.text('Partial Delivery (1)'), findsOneWidget);
    expect(find.text('Full Delivery (1)'), findsOneWidget);
    expect(find.text('Reject (1)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('stage-partial')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('order-RO-2')), findsOneWidget);
    expect(find.byKey(const Key('order-RO-1')), findsNothing);
    expect(find.text('BP One › Route One › Market One'), findsOneWidget);
  });

  testWidgets('Outlet Report: the legend counts every status and the list shows the first visit', (tester) async {
    final db = reportDb(rows: (sql, p) {
      if (sql.contains('FROM rtm_outlets o JOIN customers c')) {
        Map<String, Object?> o(String code, {String? order, String? status, String? noOrder, double? lat}) => {
              'id': code, 'code': code, 'name': 'Shop $code', 'phone': null, 'ownerName': null, 'address': null, 'latitude': lat, 'longitude': lat == null ? null : 89.2,
              'distributor': 'D1 · Rangpur Traders', 'mainNode': 'm1', 'orderId': order, 'orderNumber': order, 'orderStatus': status, 'total': order == null ? null : 750.0, 'orderItems': 3,
              'noOrderId': noOrder, 'noOrderReason': noOrder == null ? null : 'Shop closed', 'noOrderNote': null, 'pendingOrders': 0,
              'firstVisit': order == null ? null : DateTime.utc(2026, 12, 21, 4, 5),
            };
        return [o('O1', order: 'RO-1', status: 'PENDING', lat: 25.7), o('O2', order: 'RO-2', status: 'COMPLETED', lat: 25.71), o('O3', noOrder: 'n1', lat: 25.72), o('O4'), o('O5')];
      }
      return const [];
    });
    await tester.pumpWidget(MaterialApp(home: RtmOutletReportScreen(auth: authOf(db), now: now, showTiles: false)));
    await tester.pumpAndSettle();
    expect(find.text('Ordered (1)'), findsOneWidget);
    expect(find.text('Completed (1)'), findsOneWidget);
    expect(find.text('No Order (1)'), findsOneWidget);
    expect(find.text('Pending (2)'), findsOneWidget);
    expect(find.byIcon(Icons.location_on_rounded), findsWidgets);
    await tester.tap(find.byKey(const Key('mark-noOrder')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('outlet-O3')), 200, scrollable: find.descendant(of: find.byKey(const Key('outlet-report')), matching: find.byType(Scrollable)).first);
    expect(find.byKey(const Key('outlet-O3')), findsOneWidget);
    expect(find.byKey(const Key('outlet-O1')), findsNothing);
    expect(find.text('No Order: Shop closed'), findsOneWidget);
    await tester.fling(find.byKey(const Key('outlet-report')), const Offset(0, 2000), 3000);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mark-noOrder')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('outlet-O1')), 200, scrollable: find.descendant(of: find.byKey(const Key('outlet-report')), matching: find.byType(Scrollable)).first);
    expect(find.text('First visit 10:05 AM'), findsWidgets);
  });

  testWidgets('Outlet Report: the map shows even with no outlet in the area', (tester) async {
    await tester.pumpWidget(MaterialApp(home: RtmOutletReportScreen(auth: authOf(reportDb()), now: now, showTiles: false)));
    await tester.pumpAndSettle();
    expect(find.byType(FlutterMap), findsOneWidget);
    expect(find.text('No outlet in this area'), findsOneWidget);
    for (final m in ['Ordered (0)', 'Completed (0)', 'Pending (0)', 'No Order (0)']) {
      expect(find.text(m), findsOneWidget);
    }
  });

  testWidgets('Scan QR: the scanned code finds the outlet and offers only the pages the login has', (tester) async {
    final db = reportDb(rows: (sql, p) {
      if (sql.contains('FROM rtm_outlets o WHERE o."businessUnitId"')) {
        return p['code'] == 'OUT-00001' ? [{'id': 'o1', 'code': 'OUT-00001', 'name': 'Karim Store', 'mainNode': 'm1'}] : const [];
      }
      return const [];
    });
    final auth = authOf(db);
    var code = 'OUT-00001';
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => OutletScan.start(context, auth, (order: true, delivery: false, collection: true, details: false), scanner: (_) async => code),
            child: const Text('scan'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('scan'));
    await tester.pumpAndSettle();
    expect(find.text('Karim Store'), findsOneWidget);
    expect(find.byKey(const Key('scan-order')), findsOneWidget);
    expect(find.byKey(const Key('scan-collection')), findsOneWidget);
    expect(find.byKey(const Key('scan-delivery')), findsNothing);
    expect(find.byKey(const Key('scan-details')), findsNothing);
    Navigator.of(tester.element(find.text('Karim Store'))).pop();
    await tester.pumpAndSettle();
    code = 'NOPE';
    await tester.tap(find.text('scan'));
    await tester.pumpAndSettle();
    expect(find.text('No outlet NOPE in your area.'), findsOneWidget);
  });
}
