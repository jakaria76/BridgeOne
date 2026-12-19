import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/sales/analytics_screen.dart';
import 'package:bridge_one/sales/customer_sales_api.dart';
import 'package:bridge_one/sales/report_api.dart';
import 'package:bridge_one/sales/report_export.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

List<Map<String, dynamic>> answer(String sql, Map<String, Object?> p) {
  if (sql.contains('"hideStockInSales"')) return [{'isMaster': true, 'allBusinessUnits': true, 'allOffices': true, 'allWarehouses': true, 'hideStockInSales': false}];
  if (sql.contains('"disabledModules"')) return [{'disabledModules': <String>[]}];
  if (sql.contains('FROM business_units')) return [{'id': 'u1', 'name': 'Mariners Group'}];
  if (sql.startsWith('SELECT id::text AS id, name FROM offices')) return [{'id': 'o1', 'name': 'Head Office'}];
  if (sql.contains('FROM customer_groups')) return [{'id': 'g1', 'name': 'Rangpur'}];
  if (sql.contains('kind::text AS kind FROM sales_areas')) return [{'id': 'z1', 'name': 'Bangladesh', 'kind': 'ZONE'}, {'id': 't1', 'name': 'Dinajpur', 'kind': 'TERRITORY'}];
  if (sql.startsWith('SELECT id::text AS id, code, name FROM items')) return [{'id': 'i1', 'code': 'FG1', 'name': 'Butter Cookies'}];
  if (sql.contains('FROM sales_order_lines l')) {
    return [
      {'itemId': 'i1', 'code': 'FG1', 'name': 'Butter Cookies', 'uom': 'JAR', 'altUom': null, 'orders': 2, 'qty': 30.0, 'alt': 0.0, 'value': 1234.5, 'delivered': 10.0, 'pending': 20.0},
      {'itemId': 'i2', 'code': 'FG2', 'name': 'Salt Biscuit', 'uom': 'PCS', 'altUom': 'CTN', 'orders': 1, 'qty': 50.0, 'alt': 5.0, 'value': 500.0, 'delivered': 0.0, 'pending': 50.0},
    ];
  }
  if (sql.contains('FROM items i JOIN business_units')) {
    return [
      {'code': 'FG1', 'name': 'Butter Cookies', 'uom': 'JAR', 'tracking': 'BATCH', 'unit': 'Mariners Group', 'category': 'Cookies', 'parent': 'Biscuit', 'sale': 120.0, 'vat': 15.0, 'isActive': true, 'updatedAt': DateTime.utc(2026, 12, 6, 5)},
    ];
  }
  if (sql.contains('FROM sales_territory_layers l WHERE')) return [{'id': 'l1', 'name': 'National'}, {'id': 'l2', 'name': 'Division'}, {'id': 'l3', 'name': 'Territory'}];
  if (sql.contains('"layerId"::text AS layer')) {
    return [
      {'id': 'n1', 'layer': 'l1', 'parent': null, 'name': 'Bangladesh', 'area': null},
      {'id': 'n2', 'layer': 'l2', 'parent': 'n1', 'name': 'Rangpur', 'area': null},
      {'id': 'n3', 'layer': 'l3', 'parent': 'n2', 'name': 'Dinajpur', 'area': 't1'},
    ];
  }
  if (sql.contains('FROM customers c LEFT JOIN customer_groups')) {
    return [
      {'id': 'c1', 'code': 'C-1', 'name': 'Saleha Electric', 'grp': 'Rangpur', 'area': 't1', 'territory': 'Dinajpur', 'person': 'Roni'},
      {'id': 'c2', 'code': 'C-2', 'name': 'Alam Store', 'grp': 'Rangpur', 'area': 't1', 'territory': 'Dinajpur', 'person': null},
      {'id': 'c3', 'code': 'C-3', 'name': 'Nothing Ltd', 'grp': null, 'area': null, 'territory': null, 'person': null},
    ];
  }
  if (sql.startsWith('SELECT c.code, c.name FROM customers c')) return [{'code': 'C-1', 'name': 'Saleha Electric'}];
  if (sql.contains('FROM sales_deliveries x JOIN customers c') && sql.contains('AS opening')) return [{'id': 'c1', 'opening': 100.0, 'qty': 15.0, 'amount': 1500.0}];
  if (sql.contains('FROM sales_returns x JOIN customers c') && sql.contains('AS opening')) return [{'id': 'c1', 'opening': null, 'qty': 2.0, 'amount': 200.0}];
  if (sql.contains('AS adjust')) {
    return [
      {'id': 'c1', 'before': false, 'adjust': false, 'amount': 300.0, 'vat': 45.0},
      {'id': 'c1', 'before': false, 'adjust': true, 'amount': 50.0, 'vat': null},
    ];
  }
  if (sql.contains('v."journalType" AS journal')) {
    return [
      {'id': 'c2', 'before': false, 'type': 'CUSTOMER_OPENING', 'journal': 'JOURNAL', 'debit': 0.0, 'credit': 400.0},
      {'id': 'c2', 'before': false, 'type': null, 'journal': 'RECEIPT', 'debit': 0.0, 'credit': 60.0},
      {'id': 'c2', 'before': false, 'type': 'SOMETHING', 'journal': 'JOURNAL', 'debit': 10.0, 'credit': 0.0},
    ];
  }
  if (sql.contains('AS overdue FROM d')) return [{'id': 'c1', 'overdue': 250.0}, {'id': 'c2', 'overdue': -5.0}];
  if (sql.contains("'SALES_DELIVERY'") && sql.contains('x."challanNo" AS challan')) {
    return [{'id': 'd1', 'number': 'SD-1', 'challan': 'CH-1', 'date': '2026-12-05', 'amount': 1500.0, 'office': 'Head Office', 'orderId': 'so1', 'so': 'SO-1', 'voucher': null, 'posted': null, 'contra': null}];
  }
  if (sql.contains('x."moneyReceiptNo" AS receipt')) {
    return [{'id': 'k1', 'number': 'CR-1', 'date': '2026-12-06', 'amount': 300.0, 'method': 'CASH', 'reference': null, 'receipt': 'MR-9', 'office': 'Head Office', 'voucher': 'v1', 'posted': 'JV-1', 'contra': 'Cash in hand'}];
  }
  if (sql.startsWith('SELECT (COALESCE((SELECT SUM(x."totalAmount")')) return [{'amount': 100.0}];
  return [];
}

final auth = AuthService(FakeDb(answer), ApiClient())..user = AppUser(id: 'me', name: 'Usuf', phone: '01', role: 'CEO', initials: 'U');

Future<void> open(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 6000);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: SalesAnalyticsScreen(auth: auth, now: DateTime(2026, 12, 19))));
  await tester.pumpAndSettle();
}

Future<void> choose(WidgetTester tester, String report) async {
  await tester.tap(find.byKey(const Key('analytics-report')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(report));
  await tester.pumpAndSettle();
}

void main() {
  test('Customer Sales (Details) splits collections, places journals and totals every level', () async {
    final api = CustomerSalesApi(auth.db, userId: 'me');
    final scope = await SalesReportApi(auth.db, userId: 'me').scope();
    final tree = await api.tree(scope);
    final groups = await api.report(scope, tree, CustomerSalesQuery(from: DateTime(2026, 12), to: DateTime(2026, 12, 19)));
    expect(groups.single.path, ['Bangladesh', 'Rangpur', 'Dinajpur']);
    // By name; a customer with no balance and no activity is left out.
    final [alam, saleha] = groups.single.rows;
    expect((alam.name, saleha.name), ('Alam Store', 'Saleha Electric'));
    final s = saleha.figures;
    expect([s['opening'], s['sales'], s['returns'], s['netQty'], s['netSales']], [100, 1500, 200, 13, 1300]);
    // VAT 45 of the 300 collected stands apart; 50 was adjusted with a GL.
    expect([s['collection'], s['vatAit'], s['adjustment'], s['closing'], s['overdue']], [255, 45, 50, 1050, 250]);
    // Journals: the opening balance stays opening, a receipt is a collection, the rest adjusts.
    final a = alam.figures;
    expect([a['opening'], a['collection'], a['adjustment'], a['closing'], a['overdue']], [-400, 60, -10, -450, 0]);

    final totals = customerSalesLines(groups).whereType<CustomerSalesTotal>().toList();
    expect([for (final t in totals) t.label], ['Total of Dinajpur', 'Total of Rangpur', 'Total of Bangladesh', 'Grand Total']);
    expect(totals.last.figures['closing'], 600);
  });

  test('A ledger runs from the opening balance to the closing one', () async {
    final scope = await SalesReportApi(auth.db, userId: 'me').scope();
    final l = await CustomerSalesApi(auth.db, userId: 'me').ledger(scope, customerId: 'c1', from: DateTime(2026, 12), to: DateTime(2026, 12, 19));
    expect([for (final e in l.entries) (e.number, e.contra, e.balance)], [('SD-1', 'Sales revenue', 1600), ('JV-1', 'Cash in hand', 1300)]);
    expect(l.entries.first.document, LedgerDocument.order);
    expect(l.entries.first.narration, 'Sales Invoice: SD-1, Sales Order: SO-1, Challan: CH-1');
    expect((l.opening, l.balance, l.closing), (100, 1200, 1300));
  });

  test('The table is sent as CSV and PDF', () async {
    const t = ExportTable(title: 'Report – ৳', file: 'r', headers: ['SL', 'Name', 'Amount'], rows: [[1, 'A, "B"', 1234.5], [2, null, null], ['Heading']]);
    expect(t.csv, 'SL,Name,Amount\r\n1,"A, ""B""",1234.5\r\n2,,\r\nHeading');
    expect(String.fromCharCodes((await exportPdf(t)).take(4)), '%PDF');
  });

  testWidgets('All 12 report types; View shows a report with search, sort and Item Details', (tester) async {
    await open(tester);
    await tester.tap(find.text('View'));
    await tester.pump();
    expect(find.text('Select a report type.'), findsOneWidget);
    expect(find.text('Dec 01, 2026'), findsOneWidget);
    await tester.tap(find.byKey(const Key('analytics-report')));
    await tester.pumpAndSettle();
    expect(analyticsReports.length, 12);
    for (final r in analyticsReports) {
      expect(find.text(r.label), findsOneWidget, reason: r.label);
    }
    await tester.tap(find.text('Item Wise Pending Delivery'));
    await tester.pumpAndSettle();
    expect(find.text('Select Item'), findsOneWidget);
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(find.text('Butter Cookies'), findsOneWidget);
    expect(find.text('1,734.50'), findsOneWidget);
    expect(find.text('70.00'), findsOneWidget);

    await tester.tap(find.byTooltip('Sort'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pending Delivery Quantity').last);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Salt Biscuit')).dy, lessThan(tester.getTopLeft(find.text('Butter Cookies')).dy));

    await tester.enterText(find.byKey(const Key('analytics-search')), 'cookies');
    await tester.pumpAndSettle();
    expect(find.text('Salt Biscuit'), findsNothing);
    await tester.tap(find.byTooltip('Item details'));
    await tester.pumpAndSettle();
    expect(find.text('Item Details'), findsOneWidget);
    expect(find.text('Sub Category'), findsOneWidget);
    expect(find.text('15%'), findsOneWidget);
  });

  testWidgets('A report with nothing says so', (tester) async {
    await open(tester);
    await choose(tester, 'Credit Note');
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(find.text('No Data Found'), findsOneWidget);
    expect(find.byTooltip('Excel or PDF'), findsNothing);
  });

  testWidgets('Customer Sales (Details): its own filters, the table and a customer\'s ledger', (tester) async {
    await open(tester);
    expect(find.text('Base Point'), findsOneWidget);
    await choose(tester, 'Customer Sales (Details)');
    expect(find.text('Base Point'), findsNothing);
    for (final label in ['National', 'Territory', 'Customer Group', 'Customer Name', 'Customer Group Wise', 'Amount Only', 'Net Weight', 'Sales Force']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await tester.tap(find.text('Amount Only'));
    await tester.pump();
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(find.text('Bangladesh › Rangpur › Dinajpur'), findsOneWidget);
    expect(find.text('Total of Rangpur'), findsOneWidget);
    expect(find.text('Sales Qty'), findsNothing);
    expect(find.byTooltip('Excel or PDF'), findsOneWidget);
    await tester.tap(find.text('Saleha Electric'));
    await tester.pumpAndSettle();
    expect(find.text('General Ledger Report'), findsOneWidget);
    expect(find.text('JV-1'), findsOneWidget);
    expect(find.text('Not posted to accounts yet'), findsOneWidget);
  });
}
