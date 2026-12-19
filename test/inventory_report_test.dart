import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/inventory/inventory_report_api.dart';
import 'package:bridge_one/inventory/inventory_report_screen.dart';
import 'package:bridge_one/sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';
import 'transfer_request_test.dart' show now, pick, refused, transferDb;
import 'transfer_test.dart' show button, field, tapOn;

/// i1 is in w1 (opening 100 in September, 20 more in December, 50 out) and w2 (5), and 7 are on
/// the road to w2; i2 never moved. [asked] keeps the parameters of the last store issue query.
class ReportDb extends FakeDb {
  final _base = transferDb();
  Map<String, Object?> asked = const {};
  String issueSql = '';
  var moves = true;

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    Map<String, dynamic> move(String wh, String day, double came, double went) => {'wh': wh, 'item': 'i1', 'day': day, 'in': came, 'out': went, 'out_at': went > 0 ? day : null};
    Map<String, dynamic> item(String id, String name, String tracking) =>
        {'id': id, 'code': id.toUpperCase(), 'name': name, 'uom': 'PCS', 'alt': id == 'i1' ? 'Ctn' : null, 'type': 'Finished Goods', 'category': 'c2', 'tracking': tracking, 'active': true, 'allowed': const <String>[], 'weight': 0.5, 'rate': 10.0};
    if (sql.contains('GROUP BY 1, 2, 3 ORDER BY 3')) {
      return [
        if (moves) move('w1', '2026-09-01', 100, 0),
        if (moves) move('w1', '2026-12-01', 20, 0),
        if (moves) move('w2', '2026-12-05', 5, 0),
        if (moves) move('w1', '2026-12-10', 0, 50),
      ].where((m) => params['wh'] == null || m['wh'] == params['wh']).toList();
    }
    if (sql.contains('"netWeight"')) return [item('i1', 'Bun', 'BATCH'), item('i2', 'Cake', 'NONE')];
    if (sql.contains('"parentId"::text AS parent')) {
      return [
        {'id': 'c1', 'parent': null, 'name': 'Bakery'},
        {'id': 'c2', 'parent': 'c1', 'name': 'Bread'},
      ];
    }
    if (sql.contains('DISTINCT ON (l."itemId")')) {
      return [
        {'item': 'i1', 'name': 'Sarkar'},
      ];
    }
    if (sql.contains("'IN_TRANSIT'")) {
      return [
        {'wh': 'w2', 'item': 'i1', 'transit': 7.0},
      ];
    }
    if (sql.startsWith('SELECT w.id::text AS id, w.name, w."officeId"::text AS office FROM')) {
      return [
        {'id': 'w1', 'name': 'FG Store', 'office': 'o1'},
        {'id': 'w2', 'name': 'RM Store', 'office': 'o2'},
      ];
    }
    if (sql.contains('production_entry_batches')) {
      return [
        {'wh': 'w1', 'item': 'i1', 'code': 'BAT-1', 'qty': 20.0, 'expiry': '2027-01-05'},
      ];
    }
    if (sql.contains("'SALES_DELIVERY'")) {
      return [
        {'item': 'i2'},
      ];
    }
    if (sql.contains("'STORE_ISSUE'")) {
      asked = params;
      issueSql = sql;
      return [
        {'date': '2026-12-10', 'warehouse': 'FG Store', 'itemId': 'i1', 'code': 'I1', 'name': 'Bun', 'uom': 'PCS', 'reference': 'SI-1', 'account': '5001 - Repairs', 'issues': 1, 'qty': 50.0, 'rate': 10.0},
      ];
    }
    if (sql.contains('FROM accounts')) {
      return [
        {'id': 'a1', 'name': '5001 - Repairs'},
      ];
    }
    if (sql.contains('FROM sales_persons')) {
      return [
        {'id': 'p1', 'name': 'Rahim'},
      ];
    }
    if (sql.contains('coalesce(sum(s.qty), 0)')) {
      return [
        {'qty': 100.0},
      ];
    }
    if (sql.contains('s.source::text AS source')) {
      return [
        {'qty': -50.0, 'source': 'STORE_ISSUE', 'day': '2026-12-10', 'remarks': 'SI-1', 'warehouse': 'FG Store'},
      ];
    }
    return _base.query(sql, params);
  }
}

Future<void> open(WidgetTester tester, ReportDb db, InventoryReport report) async {
  tester.view.physicalSize = const Size(1080, 6600);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final auth = AuthService(db, ApiClient())..user = AppUser(id: 'u1', name: 'A', phone: '01', role: 'USER', initials: 'A');
  await tester.pumpWidget(MaterialApp(home: InventoryReportListScreen(auth: auth, now: now)));
  await tester.pumpAndSettle();
  await tester.tap(find.text(report.label).last);
  await tester.pumpAndSettle();
}

void main() {
  final from = DateTime(2026, 11, 18), to = DateTime(2026, 12, 19);
  Future<StockReport> run(InventoryReport report, StockReportQuery q) async {
    final api = InventoryReportApi(ReportDb(), userId: 'u1', now: now);
    return api.run(await api.scope(), report, q);
  }

  test('an item adds up over its warehouses; one that never moved is listed too', () async {
    final r = await run(InventoryReport.inventory, StockReportQuery(from: from, to: to, netWeight: true));
    final [bun, cake] = r.rows;
    expect([for (final k in ['opening', 'in', 'out', 'closing', 'transit', 'value', 'kg']) bun[k]], [100, 25, 50, 75, 7, 750, 37.5]);
    expect([bun['category'], bun['sub'], bun['minor'], bun['supplier'], bun['units']], ['Bakery', 'Bread', null, 'Sarkar', 'PCS - Ctn']);
    expect([cake['closing'], cake['warehouse']], [0, '—']);
    expect(r.total('value'), 750);
    expect(r.where('cake').rows, [cake]);
    expect((await run(InventoryReport.inventory, StockReportQuery(from: from, to: to, warehouseId: 'w2'))).rows.single['closing'], 5);
    // An item without stock belongs to no office, so every office lists it, as the ERP does.
    expect([for (final x in (await run(InventoryReport.inventory, StockReportQuery(from: from, to: to, officeId: 'o1'))).rows) x['closing']], [70, 0]);
    expect((await run(InventoryReport.inventory, StockReportQuery(from: from, to: to, supplier: 'Sarkar', category: 'Bakery', subCategory: 'Bread'))).rows.single['code'], 'I1');
    expect((await run(InventoryReport.inventory, StockReportQuery(from: from, to: to, category: 'Bread'))).rows, isEmpty);
    await expectLater(run(InventoryReport.inventory, StockReportQuery(from: to, to: from)), refused('From Date must be on or before To Date.'));
  });

  test('closing stock is aged first in, first out', () async {
    final bun = (await run(InventoryReport.aging, StockReportQuery(from: from, to: to))).rows.first;
    // w1 has 70 left: 20 of December and 50 of September (109 days ago); w2 its 5.
    expect([for (var i = 0; i < 5; i++) bun['age$i']], [25, 0, 0, 50, 0]);
    expect([bun['lastIn'], bun['lastOut'], bun['sinceIn'], bun['sinceOut']], ['2026-12-05', '2026-12-10', 14, 9]);
    final sold = await run(InventoryReport.aging, StockReportQuery(from: from, to: to, customerId: 'c9'));
    expect([for (final r in sold.rows) r['name']], ['Cake']);
  });

  test('batches are shown beside the stock of their warehouse', () async {
    final r = await run(InventoryReport.batch, StockReportQuery(from: from, to: to, expiry: true));
    expect([for (final x in r.rows) '${x['warehouse']} ${x['closing']} ${x['batches']}'], ['FG Store 70.0 BAT-1 (received 20, expires 2027-01-05)', 'RM Store 5.0 null']);
    expect(r.where('bat-1').rows, hasLength(1));
  });

  testWidgets('Inventory Report: filters, totals and the stock card', (tester) async {
    final db = ReportDb();
    await open(tester, db, InventoryReport.inventory);
    expect(find.text('No movement to show yet'), findsOneWidget);
    expect([tester.widget<SalesTapField>(field('From Date')).value, tester.widget<SalesTapField>(field('To Date')).value], ['11-18-2026', '12-19-2026']);
    // A sub category needs its category first.
    expect(tester.widget<SalesTapField>(field('Sub Category')).onTap, isNull);
    await tapOn(tester, find.text('Net Weight'));
    await tapOn(tester, button('View'));
    expect(find.text('Bun'), findsOneWidget);
    expect(find.text('Cake'), findsOneWidget);
    expect(find.text('Net Weight (Kg)'), findsNWidgets(3));
    await tester.enterText(find.byType(TextField), 'i1');
    await tester.pumpAndSettle();
    expect(find.text('Cake'), findsNothing);
    expect(find.text('Total · 1 row · Nov 18, 2026 – Dec 19, 2026'), findsOneWidget);
    expect(find.byTooltip('Share as CSV'), findsOneWidget);
    await tapOn(tester, find.text('Bun'));
    expect(find.text('Item Transaction Details'), findsOneWidget);
    expect(find.text('Opening Balance'), findsOneWidget);
    expect(find.text('Dec 10, 2026 · FG Store · SI-1'), findsOneWidget);
    expect(find.text('50.00'), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Item Issue Report asks for the chosen account, per item or in detail', (tester) async {
    final db = ReportDb();
    await open(tester, db, InventoryReport.issue);
    await pick(tester, 'Chart Of Accounts', '5001 - Repairs');
    await tapOn(tester, button('View'));
    expect(db.asked, {'unit': 'b1', 'from': '2026-11-18', 'to': '2026-12-19', 'account': 'a1'});
    expect(db.issueSql, contains("IS DISTINCT FROM 'CANCELLED'"));
    expect(find.text('No. of Issues'), findsOneWidget);
    await tapOn(tester, find.text('Details'));
    await tapOn(tester, button('View'));
    expect(find.text('SI-1'), findsOneWidget);
    expect(find.text('500.00'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the other reports open and run', (tester) async {
    await open(tester, ReportDb(), InventoryReport.batch);
    await tapOn(tester, button('View'));
    expect(find.text('BAT-1 (received 20)'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Back'));

    await tapOn(tester, find.text(InventoryReport.aging.label));
    await pick(tester, 'Sales Force', 'Rahim');
    await tapOn(tester, button('View'));
    expect(find.text('Cake'), findsOneWidget);
    expect(find.text('Bun'), findsNothing);
    await tapOn(tester, find.byTooltip('Back'));

    await tapOn(tester, find.text(InventoryReport.serial.label));
    expect(tester.widget<SalesPrimaryButton>(button('View')).onPressed, isNull);
    await pick(tester, 'Item', 'Bun');
    await tapOn(tester, button('View'));
    expect(find.textContaining('not tracked by serial number'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
