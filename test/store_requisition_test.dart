import 'dart:async';
import 'dart:convert';

import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/inventory/store_requisition_api.dart';
import 'package:bridge_one/inventory/store_requisition_screen.dart';
import 'package:bridge_one/inventory/transfer_request_api.dart';
import 'package:bridge_one/sales/quotation_form_screen.dart' show SalesTapField;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';
import 'transfer_request_test.dart' show now, pick, refused, transferDb;
import 'transfer_test.dart' show button, field, tapOn;

/// On top of [transferDb]: [rows] are the requisitions; u1 is the employee e1 of office o1.
class RequisitionDb extends FakeDb {
  RequisitionDb({this.rows = const [], this.status = 'PENDING', this.reviewed = false, this.gate});
  final List<Map<String, dynamic>> rows;
  final String status;
  final bool reviewed;

  /// Saving waits for it.
  final Completer<void>? gate;
  final saved = <String, Map<String, Object?>>{};
  var saves = 0;
  late final _base = transferDb(saved: saved);

  List<Map<String, dynamic>>? _answer(String sql, Map<String, Object?> params) {
    if (sql.contains("= 'STORE_REQUISITION'\n           ORDER")) return rows;
    if (sql.contains('SELECT DISTINCT e.department')) {
      return [
        {'name': 'Production'},
      ];
    }
    if (sql.contains('FROM cost_centers')) {
      return [
        {'id': 'p1', 'code': 'CC-1', 'name': 'New Line'},
      ];
    }
    if (sql.contains('e."userId" = @user')) {
      return [
        {'id': 'e1', 'name': 'Md. Jihad', 'office': 'o1'},
      ];
    }
    if (sql.contains('FOR UPDATE')) {
      return [
        {'status': status, 'reviewed': reviewed},
      ];
    }
    if (sql.contains('UPDATE inventory_documents')) saved['update'] = params;
    if (sql.contains('DELETE FROM inventory_document_lines')) saved['deleted'] = params;
    return null;
  }

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async => _answer(sql, params) ?? await _base.query(sql, params);

  @override
  Future<T> inTransaction<T>(Future<T> Function(Query q) fn) async {
    saves++;
    await gate?.future;
    return fn(query);
  }

  List<dynamic> get lines => jsonDecode(saved['lines']!['lines'] as String) as List;
}

Map<String, dynamic> row(String number, String status, {DateTime? date, double issued = 0, bool reviewed = false, String? type = 'Employee', double qty = 2000}) => {
      'id': number,
      'number': number,
      'date': date ?? DateTime.utc(2026, 12, 19),
      'expected': DateTime.utc(2026, 12, 20),
      'status': status,
      'subtype': type,
      'party': type == null ? null : 'Salma Khatun',
      'remarks': 'Production Order PRO-1',
      'review': null,
      'by': 'Karim',
      'meta': jsonEncode({'employeeId': 'e2', 'officeName': 'SIP_Factory-Nalka'}),
      'warehouse_id': 'w1',
      'warehouse': 'FG Store',
      'office_id': 'o1',
      'office': 'SIP_Factory-Nalka',
      'reviewed': reviewed,
      'lines': jsonEncode([
        {'item': 'i1', 'code': 'I1', 'name': 'Bun', 'uom': 'PCS', 'category': 'Bread', 'tracking': 'BATCH', 'qty': qty, 'issued': issued, 'remarks': null},
      ]),
    };

const bun = TransferRequestLine(itemId: 'i1', code: 'I1', name: 'Bun', uom: 'PCS', qty: 5.5);

StoreRequisitionInput input({String type = 'Employee', RequisitionParty? party = (id: 'e1', name: 'Md. Jihad'), String? warehouse = 'w1', List<TransferRequestLine> lines = const [bun]}) =>
    StoreRequisitionInput(date: DateTime(2026, 12, 19), expectedDate: DateTime(2026, 12, 20), forType: type, party: party, warehouseId: warehouse, remarks: ' Urgent ', lines: lines);

Future<void> openPage(WidgetTester tester, Database db) async {
  tester.view.physicalSize = const Size(1080, 6600);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final auth = AuthService(db, ApiClient())..user = AppUser(id: 'u1', name: 'A', phone: '01', role: 'USER', initials: 'A');
  await tester.pumpWidget(MaterialApp(home: StoreRequisitionScreen(auth: auth, now: now)));
  await tester.pumpAndSettle();
}

Finder editOf(int i) => find.ancestor(of: find.text('Edit').at(i), matching: find.byWidgetPredicate((w) => w is TextButton));
Finder get qtyField => find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == '0');

void main() {
  test('saves as the ERP does', () async {
    final db = RequisitionDb();
    final api = StoreRequisitionApi(db, userId: 'u1', now: now);
    final number = await api.create(await api.scope(), input());
    expect(number, 'SR-1102261200001');
    expect(db.saved['sequence'], {'unit': 'b1', 'type': 'INVENTORY_STORE_REQUISITION_1102', 'period': 202612});
    final doc = db.saved['doc']!;
    expect([doc['warehouse'], doc['subtype'], doc['party'], doc['remarks'], doc['by']], ['w1', 'Employee', 'Md. Jihad', 'Urgent', 'Karim']);
    expect(jsonDecode(doc['meta'] as String), {'employeeId': 'e1', 'officeName': 'SIP_Factory-Nalka'});
    expect(db.lines, [
      {'no': 1, 'item': 'i1', 'qty': 5.5},
    ]);
  });

  test('refused requisitions save nothing', () async {
    final db = RequisitionDb();
    final api = StoreRequisitionApi(db, userId: 'u1', now: now);
    final scope = await api.scope();
    const flour = TransferRequestLine(itemId: 'i2', code: 'I2', name: 'Flour', uom: 'KG', qty: 1);
    await expectLater(api.create(scope, input(party: null)), refused('Enter Employee.'));
    await expectLater(api.create(scope, input(type: 'Project', party: null)), refused('Enter Project.'));
    await expectLater(api.create(scope, input(warehouse: null)), refused('Select the warehouse.'));
    await expectLater(api.create(scope, input(lines: const [])), refused('Add at least one item.'));
    await expectLater(api.create(scope, input(lines: const [flour])), refused('Item i2 (Item i2) is not allowed in warehouse "FG Store".'));
    final viewer = SalesScope(unit: scope.unit, offices: scope.offices, officeAccess: null, area: null, actions: const {'view'});
    await expectLater(api.create(viewer, input()), refused('You do not have permission to create store requisitions. Ask your administrator for it.'));
    expect(db.saved, isEmpty);
  });

  test('only an unreviewed pending requisition can be changed, within its office', () async {
    Future<(RequisitionDb, Future<void> Function(StoreRequisitionInput))> open(RequisitionDb db) async {
      final api = StoreRequisitionApi(db, userId: 'u1', now: now);
      final scope = await api.scope();
      final old = (await api.list(scope)).single;
      return (db, (StoreRequisitionInput i) => api.update(scope, old, i));
    }

    final rows = [row('SR-1', 'PENDING')];
    final (db, update) = await open(RequisitionDb(rows: rows));
    await expectLater(update(input(warehouse: 'w3')), refused('Choose a warehouse of SIP_Factory-Nalka.'));
    expect(db.saved, isEmpty);
    await update(input(type: 'Department', party: (id: 'Production', name: 'Production')));
    expect([db.saved['update']!['subtype'], db.saved['update']!['party'], db.saved['deleted']!['id']], ['Department', 'Production', 'SR-1']);
    expect(db.lines.single['qty'], 5.5);
    for (final changed in [RequisitionDb(rows: rows, status: 'APPROVED'), RequisitionDb(rows: rows, reviewed: true)]) {
      final (d, u) = await open(changed);
      await expectLater(u(input()), refused('SR-1 has been reviewed and can no longer be changed.'));
      expect(d.saved, isEmpty);
    }
  });

  test('summary adds up per item within the period and office', () async {
    final db = RequisitionDb(rows: [
      row('A', 'APPROVED', qty: 10, issued: 4),
      row('B', 'PENDING', qty: 5),
      row('C', 'REJECTED', qty: 100),
      row('D', 'APPROVED', qty: 100, date: DateTime.utc(2026, 12, 18)),
    ]);
    final api = StoreRequisitionApi(db, userId: 'u1', now: now);
    final rows = await api.list(await api.scope());
    final s = StoreRequisitionApi.summary(rows, from: api.today, to: api.today).single;
    expect([s.requested, s.issued, s.pending], [15, 4, 11]);
    expect(StoreRequisitionApi.summary(rows, from: api.today, to: api.today, officeId: 'o2'), isEmpty);
  });

  testWidgets('list, details and summary', (tester) async {
    await openPage(tester, RequisitionDb(rows: [row('SR-1', 'PENDING'), row('SR-2', 'APPROVED', type: null), row('SR-3', 'PENDING', reviewed: true), row('SR-4', 'CANCELLED')]));
    expect(find.text('Closed'), findsOneWidget);
    expect(find.text('N/A: N/A'), findsOneWidget);
    // Only the first may still be edited.
    expect([for (var i = 0; i < 4; i++) tester.widget<TextButton>(editOf(i)).onPressed != null], [true, false, false, false]);
    await tapOn(tester, find.text('View').first);
    // 2,000 asked, 1,250.50 in stock.
    for (final v in ['Items (1) · Total 2,000.00', 'I1 · PCS · Batch', '1,250.50', '749.50', '19-12-2026', '20-12-2026', 'Salma Khatun']) {
      expect(find.text(v), findsOneWidget, reason: v);
    }
    await tapOn(tester, find.byTooltip('Back'));
    await tester.enterText(find.byType(TextField), 'sr-4');
    await tester.pumpAndSettle();
    expect(find.text('SR-1'), findsNothing);

    await tapOn(tester, find.text('Store Requisition Summary'));
    expect(find.text('Requisition'), findsNothing);
    expect(find.text('8,000.00'), findsNWidgets(2));
    await tapOn(tester, find.byTooltip('Filter'));
    await pick(tester, 'Office', 'MBB PLC');
    await tapOn(tester, button('View'));
    expect(find.text('No summary yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('creating; tapping Save twice saves once', (tester) async {
    final gate = Completer<void>();
    final db = RequisitionDb(gate: gate);
    await openPage(tester, db);
    await tapOn(tester, find.text('Requisition'));
    // This login's employee and office are filled in.
    expect(tester.widget<SalesTapField>(field('Employee')).value, 'Md. Jihad');
    expect(tester.widget<SalesTapField>(field('Office')).value, 'SIP_Factory-Nalka');
    await tapOn(tester, button('Save'));
    expect(find.text('Select the warehouse.'), findsOneWidget);
    await pick(tester, 'Requisition For', 'Project');
    await pick(tester, 'Project', 'CC-1 - New Line');
    await pick(tester, 'Warehouse', 'FG Store');
    await tapOn(tester, find.byTooltip('Item Filter'));
    await pick(tester, 'Category', 'Bakery');
    await tapOn(tester, button('Apply'));
    await tapOn(tester, field('Select Item'));
    expect(find.text('Jar'), findsNothing);
    await tapOn(tester, find.text('Bun'));
    expect(find.text('1,250.50'), findsOneWidget);
    await tester.enterText(qtyField, '12.5');
    await tapOn(tester, find.text('Add'));
    expect(find.text('Items (1)'), findsOneWidget);
    expect(find.text('12.50'), findsOneWidget);
    final save = tester.getCenter(button('Save'));
    await tester.tapAt(save);
    await tester.tapAt(save);
    await tester.pump();
    await tester.tapAt(save);
    await tester.pump();
    expect(db.saves, 1);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('SR-1102261200001 saved.'), findsOneWidget);
    expect(db.saved['doc']!['party'], 'CC-1 - New Line');
    expect(tester.takeException(), isNull);
  });

  testWidgets('editing keeps the date and office', (tester) async {
    final db = RequisitionDb(rows: [row('SR-1', 'PENDING')]);
    await openPage(tester, db);
    await tapOn(tester, find.text('Edit'));
    expect(find.text('Edit Requisition'), findsOneWidget);
    expect([for (final f in ['Create Date', 'Office', 'Warehouse']) tester.widget<SalesTapField>(field(f)).onTap != null], [false, false, true]);
    expect(tester.widget<SalesTapField>(field('Employee')).value, 'Salma Khatun');
    expect(find.text('2000 PCS'), findsOneWidget);
    await pick(tester, 'Select Item', 'Jar');
    await tester.enterText(qtyField, '1');
    await tapOn(tester, find.text('Add'));
    await tapOn(tester, button('Save'));
    expect(find.text('SR-1 saved.'), findsOneWidget);
    expect([for (final l in db.lines) l['item']], ['i1', 'i3']);
    expect(jsonDecode(db.saved['update']!['meta'] as String), containsPair('employeeId', 'e2'));
  });
}
