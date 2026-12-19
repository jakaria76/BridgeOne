import 'dart:convert';

import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/inventory/transfer_report_api.dart';
import 'package:bridge_one/inventory/transfer_report_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';
import 'transfer_request_test.dart' show now, pick, transferDb;

Map<String, dynamic> line(String id, String name, double qty, double processed, {double? asked, double? sent}) =>
    {'item': id, 'code': id.toUpperCase(), 'name': name, 'uom': 'PCS', 'category': null, 'qty': qty, 'processed': processed, 'remarks': null, 'cost': 2, 'sale': 3, 'asked': asked, 'sent': sent};

Map<String, dynamic> doc(String number, String status, List<Map<String, dynamic>> lines) => {
      'number': number,
      'date': DateTime.utc(2026, 12, 18),
      'status': status,
      'request': 'TRQ-1',
      'from_office': 'SIP_Factory-Nalka',
      'from_wh': 'FG Store',
      'to_office': 'MBB PLC',
      'to_wh': 'HO Store',
      'lines': jsonEncode(lines),
    };

final docs = [
  doc('TR-2', 'COMPLETED', [line('i1', 'Bun', 10, 8, asked: 15, sent: 10), line('i3', 'Jar', 4, 4)]),
  doc('TR-1', 'COMPLETED', [line('i1', 'Bun', 5, 5)]),
];

class ReportDb extends FakeDb {
  final reports = <(String, Map<String, Object?>)>[];
  final _base = transferDb();

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    if (sql.contains("d.type::text = 'TRANSFER' AND")) {
      reports.add((sql, params));
      return docs;
    }
    return _base.query(sql, params);
  }
}

void main() {
  TransferReportQuery q({String view = transferReceived, String basedOn = 'Transfer', String? item, String? supplier, String? category, bool details = false, String? fromOffice}) =>
      TransferReportQuery(view: view, basedOn: basedOn, from: DateTime(2026, 12, 1), to: DateTime(2026, 12, 19), itemId: item, supplierId: supplier, category: category, details: details, fromOfficeId: fromOffice);

  test('added up per transfer, per item and per line, as the ERP does', () async {
    final api = TransferReportApi(ReportDb(), userId: 'u1', now: now), scope = await api.scope(), o = await api.options(scope);
    Future<TransferReport> run(TransferReportQuery q) => api.run(scope, q, o);

    final transfers = await run(q());
    expect([for (final r in transfers.rows) r.transferNo], ['TR-2', 'TR-1']);
    expect([for (final k in ['qty', 'returned', 'received', 'remaining', 'receivedCost', 'receivedSale']) transfers.rows.first.figures[k]], [14, 2, 12, 5, 24, 36]);
    expect(transfers.totals['received'], 17);

    final items = await run(q(basedOn: 'Item'));
    expect([for (final r in items.rows) (r.itemName, r.figures['qty'], r.lines.length)], [('Bun', 15, 2), ('Jar', 4, 1)]);
    expect((items.rows.first.category, items.rows.first.subCategory), ('Bakery', 'Bread'));

    expect((await run(q(basedOn: 'Item', item: 'i3'))).rows.single.itemName, 'Jar');
    expect((await run(q(basedOn: 'Supplier', supplier: 's1'))).rows.single.itemName, 'Jar');
    expect((await run(q(basedOn: 'Category', category: 'Bakery'))).rows.single.itemName, 'Bun');
    final details = await run(q(details: true));
    expect(details.rows, hasLength(3));
    expect(details.table.first, containsAll(['Transfer Receive Date', 'Item Name', 'Request Qty.', 'Remarks']));
    expect({for (final row in details.table) row.length}, hasLength(1));
  });

  test('what is asked of the database', () async {
    final db = ReportDb(), api = TransferReportApi(db, userId: 'u1', now: now), scope = await api.scope(), o = await api.options(scope);
    await api.run(scope, q(), o);
    // By transfer: whatever its date.
    expect(db.reports.last.$2, {'unit': 'b1'});
    expect(db.reports.last.$1, contains("= 'COMPLETED'"));
    await api.run(scope, q(view: transferInTransit, basedOn: 'Item', fromOffice: 'o1'), o);
    expect(db.reports.last.$2, {'unit': 'b1', 'from': '2026-12-01', 'to': '2026-12-19', 'fo': 'o1'});
    expect(db.reports.last.$1, contains("= 'IN_TRANSIT'"));
  });

  testWidgets('filters, rows and their details', (tester) async {
    tester.view.physicalSize = const Size(1080, 6000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final db = ReportDb();
    final auth = AuthService(db, ApiClient())..user = AppUser(id: 'u1', name: 'A', phone: '01', role: 'USER', initials: 'A');
    await tester.pumpWidget(MaterialApp(home: TransferReportScreen(auth: auth, now: now)));
    await tester.pumpAndSettle();
    expect(find.text('No Data Found'), findsOneWidget);
    expect(find.text('Transfer Out'), findsOneWidget);
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(find.text('Select Based On.'), findsOneWidget);
    expect(db.reports, isEmpty);

    await pick(tester, 'Based On', 'Transfer');
    expect(find.text('Transfer Code'), findsOneWidget);
    expect(find.text('From Office'), findsNothing);
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(find.text('TR-2'), findsOneWidget);
    await tester.tap(find.text('Details (2)'));
    await tester.pumpAndSettle();
    expect(find.text('Jar'), findsOneWidget);

    await pick(tester, 'View By', transferReceived);
    await pick(tester, 'Based On', 'Item');
    await pick(tester, 'From Office', 'SIP_Factory-Nalka');
    await pick(tester, 'From Warehouse', 'RM Store');
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(db.reports.last.$2, containsPair('fw', 'w2'));
    expect(db.reports.last.$2, containsPair('from', '2026-11-18'));
    expect(find.text('Bun'), findsOneWidget);
    expect(find.text('Details (2)'), findsOneWidget);
  });
}
