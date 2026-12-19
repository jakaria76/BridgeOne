import 'dart:async';
import 'dart:convert';

import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/inventory/transfer_request_api.dart';
import 'package:bridge_one/inventory/transfer_request_screen.dart';
import 'package:bridge_one/sales/quotation_form_screen.dart' show SalesTapField;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

final now = DateTime(2026, 12, 19, 10);

/// Two offices; w1 and w2 are in the factory, w3 in the head office. [taken] numbers are in
/// use already; what is saved goes into [saved].
FakeDb transferDb({bool master = true, List<String>? picked, List<Map<String, dynamic>> docs = const [], Map<String, Map<String, Object?>>? saved, int taken = 0}) {
  var last = 0;
  return FakeDb((sql, params) {
    if (sql.contains('AS any_all')) {
      return [
        {'master': master, 'any_all': false, 'every': false, 'places': 1, 'warehouses': picked},
      ];
    }
    if (sql.contains('SELECT name FROM users')) {
      return [
        {'name': 'Karim'},
      ];
    }
    if (sql.contains('FROM users')) {
      return [
        {'isMaster': true, 'allBusinessUnits': true, 'allOffices': true, 'allWarehouses': true, 'hideStockInSales': false},
      ];
    }
    if (sql.contains('"disabledModules"')) {
      return [
        {'disabledModules': const <String>[]},
      ];
    }
    if (sql.contains('FROM business_units')) {
      return [
        {'id': 'b1', 'name': 'Mariners Group'},
      ];
    }
    if (sql.contains('FROM offices WHERE')) {
      return [
        {'id': 'o3', 'name': 'HO-Sales'},
        {'id': 'o2', 'name': 'MBB PLC'},
        {'id': 'o1', 'name': 'SIP_Factory-Nalka'},
      ];
    }
    if (sql.contains('FROM employees e')) {
      return [
        {'id': 'e1', 'code': 'E1', 'name': 'Md. Jihad', 'mobile': '01745229865', 'login': null},
        {'id': 'e2', 'code': 'E2', 'name': 'Salma Khatun', 'mobile': '01798676707', 'login': 'Salma'},
      ];
    }
    if (sql.contains('FROM warehouses w')) {
      return [
        {'id': 'w3', 'name': 'HO Store', 'office_id': 'o2', 'office': 'MBB PLC'},
        {'id': 'w1', 'name': 'FG Store', 'office_id': 'o1', 'office': 'SIP_Factory-Nalka'},
        {'id': 'w2', 'name': 'RM Store', 'office_id': 'o1', 'office': 'SIP_Factory-Nalka'},
      ];
    }
    if (sql.contains('SELECT code, name, "allowedWarehouseIds"')) {
      return [
        for (final id in params['ids'] as List) {'code': id, 'name': 'Item $id', 'allowed': id == 'i2' ? ['w2'] : const <String>[]},
      ];
    }
    if (sql.contains('FROM items')) {
      Map<String, dynamic> item(String id, String name, String type, String? category, {List<String> allowed = const [], String? tracking}) =>
          {'id': id, 'code': id.toUpperCase(), 'name': name, 'uom': 'PCS', 'barcode': null, 'type': type, 'category': category, 'tracking': tracking, 'allowed': allowed};
      return [item('i1', 'Bun', 'Finished Goods', 'c2', tracking: 'BATCH'), item('i2', 'Flour', 'Raw Material', 'c3', allowed: ['w2']), item('i3', 'Jar', 'Packaging Material', null)];
    }
    if (sql.contains('FROM item_categories')) {
      return [
        {'id': 'c1', 'parent': null, 'name': 'Bakery'},
        {'id': 'c2', 'parent': 'c1', 'name': 'Bread'},
        {'id': 'c3', 'parent': null, 'name': 'Grain'},
      ];
    }
    if (sql.contains('FROM goods_receipt_lines')) {
      return [
        {'item': 'i3', 'supplier': 's1'},
      ];
    }
    if (sql.contains('FROM stock_entries')) {
      return [
        {'item': 'i1', 'qty': 1250.5},
      ];
    }
    if (sql.contains('gen_random_uuid()::text AS id')) {
      return [
        {'id': 'd1'},
      ];
    }
    if (sql.contains('INSERT INTO document_sequences')) {
      saved?['sequence'] = params;
      return [
        {'lastNumber': ++last},
      ];
    }
    if (sql.contains('SELECT 1 FROM inventory_documents')) {
      return [
        if (last <= taken) {'x': 1},
      ];
    }
    if (sql.contains('INSERT INTO inventory_documents')) saved?['doc'] = params;
    if (sql.contains('INSERT INTO inventory_document_lines')) saved?['lines'] = params;
    if (sql.contains("= 'TRANSFER_REQUEST' AND")) {
      saved?['list'] = params;
      return docs;
    }
    return const [];
  });
}

Map<String, dynamic> doc(String number, String status, {double sent = 0, String? review, String by = 'Karim', double? received}) => {
      'id': number,
      'number': number,
      'date': DateTime.utc(2026, 12, 18),
      'expected': DateTime.utc(2026, 12, 19),
      'status': status,
      'reference': null,
      'remarks': null,
      'review': review,
      'by': by,
      'request_to': 'Rahim',
      'item_type': 'Inventory Item',
      'warehouse': 'FG Store',
      'office': 'SIP_Factory-Nalka',
      'source': null,
      'lines': jsonEncode([
        {'item': 'i1', 'code': 'I1', 'name': 'Bun', 'uom': 'PCS', 'qty': 10, 'sent': sent, 'remarks': null},
      ]),
      'received': received,
    };

TransferRequestInput input({String? warehouse = 'w1', List<TransferRequestLine>? lines}) => TransferRequestInput(
      date: DateTime(2026, 12, 19),
      expectedDate: DateTime(2026, 12, 20),
      warehouseId: warehouse,
      itemType: 'Inventory Item',
      requestTo: (id: 'e1', name: 'Rahim'),
      salesOrder: (id: 'so1', number: 'SO-1'),
      remarks: ' Urgent ',
      lines: lines ?? const [TransferRequestLine(itemId: 'i1', code: 'I1', name: 'Bun', uom: 'PCS', qty: 5.5, remarks: 'Batch: B1')],
    );

Matcher refused(String message) => throwsA(isA<SalesException>().having((e) => e.message, 'message', message));

Future<void> openPage(WidgetTester tester, Database db) async {
  tester.view.physicalSize = const Size(1080, 6600);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final auth = AuthService(db, ApiClient())..user = AppUser(id: 'u1', name: 'A', phone: '01', role: 'USER', initials: 'A');
  await tester.pumpWidget(MaterialApp(home: TransferRequestScreen(auth: auth, now: now)));
  await tester.pumpAndSettle();
}

Future<void> pick(WidgetTester tester, String field, String choice) async {
  await tester.tap(find.byWidgetPredicate((w) => w is SalesTapField && w.label == field).first);
  await tester.pumpAndSettle();
  await tester.tap(find.text(choice).last);
  await tester.pumpAndSettle();
}

Future<void> addQty(WidgetTester tester, String qty) async {
  await tester.enterText(find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == 'Quantity'), qty);
  await tester.tap(find.text('Add'));
  await tester.pumpAndSettle();
}

void main() {
  test('statuses and quantities as the ERP lists them', () async {
    final api = TransferRequestApi(transferDb(docs: [
      doc('A', 'PENDING'),
      doc('B', 'PENDING', review: 'Stage 1 approved'),
      doc('C', 'APPROVED'),
      doc('D', 'APPROVED', sent: 4, received: 3),
      doc('E', 'REJECTED'),
      doc('F', 'COMPLETED', sent: 10),
      doc('G', 'CANCELLED'),
    ]), userId: 'u1', now: now);
    final rows = await api.list(await api.scope(), from: DateTime(2026, 12, 13), to: api.today);
    expect([for (final r in rows) r.status], ['Pending', 'Review', 'Approved', 'In Progress', 'Rejected', 'Closed', 'Closed']);
    expect([rows[3].qty, rows[3].outQty, rows[3].inQty, rows[3].remaining], [10, 4, 3, 6]);
    expect(rows.first.matches('rahim'), isTrue);
    expect(rows.first.matches('nothing'), isFalse);
  });

  test('saves as the ERP does, skipping a number already taken', () async {
    final saved = <String, Map<String, Object?>>{};
    final api = TransferRequestApi(transferDb(saved: saved, taken: 1), userId: 'u1', now: now);
    final r = await api.create(await api.scope(), input());
    expect(r.number, 'TRQ-1102261200002');
    expect(saved['sequence'], {'unit': 'b1', 'type': 'INVENTORY_TRANSFER_REQUEST_1102', 'period': 202612});
    expect(saved['doc'], containsPair('warehouse', 'w1'));
    expect(saved['doc'], containsPair('reference', 'SO-1'));
    expect(saved['doc'], containsPair('remarks', 'Urgent'));
    expect(saved['doc'], containsPair('by', 'Karim'));
    expect(jsonDecode(saved['doc']!['meta'] as String), {'requestTo': 'Rahim', 'requestToId': 'e1', 'itemType': 'Inventory Item', 'salesOrderId': 'so1'});
    expect(jsonDecode(saved['lines']!['lines'] as String), [
      {'no': 1, 'item': 'i1', 'qty': 5.5, 'remarks': 'Batch: B1'},
    ]);
  });

  test('refused requests save nothing', () async {
    final saved = <String, Map<String, Object?>>{};
    final api = TransferRequestApi(transferDb(saved: saved), userId: 'u1', now: now);
    final scope = await api.scope();
    const flour = TransferRequestLine(itemId: 'i2', code: 'I2', name: 'Flour', uom: 'KG', qty: 1);
    await expectLater(api.create(scope, input(warehouse: null)), refused('Select the requesting warehouse.'));
    await expectLater(api.create(scope, input(lines: const [])), refused('Add at least one item.'));
    await expectLater(api.create(scope, input(lines: [flour.withQty(0)])), refused('Quantities must be greater than 0.'));
    await expectLater(api.create(scope, input(lines: const [flour])), refused('Item i2 (Item i2) is not allowed in warehouse "FG Store".'));
    await expectLater(api.create(scope, input(warehouse: 'other')), refused('Warehouse not found.'));
    final viewer = SalesScope(unit: scope.unit, offices: scope.offices, officeAccess: null, area: null, actions: const {'view'});
    await expectLater(api.create(viewer, input()), refused('You do not have permission to create transfer requests. Ask your administrator for it.'));
    expect(saved, isEmpty);
  });

  test('a login limited to some warehouses is offered only those, but every office it may see', () async {
    final api = TransferRequestApi(transferDb(master: false, picked: ['w2']), userId: 'u1', now: now);
    final o = await api.options(await api.scope());
    expect([for (final w in o.warehouses) w.id], ['w2']);
    expect([for (final x in o.offices) x.name], ['HO-Sales', 'MBB PLC', 'SIP_Factory-Nalka']);
    expect([o.items[0].category, o.items[0].subCategory, o.items[2].category], ['Bakery', 'Bread', 'Uncategorised']);
    expect(TransferRequestApi.batchCode('FG-BR 26', now, 1), 'BAT-FGBR26-261219-01');
  });

  testWidgets('list, filter, and creating a request', (tester) async {
    final saved = <String, Map<String, Object?>>{};
    await openPage(tester, transferDb(saved: saved, docs: [doc('TRQ-1', 'PENDING'), doc('TRQ-2', 'APPROVED', by: 'Salma')]));
    expect(saved['list'], {'unit': 'b1', 'from': '2026-12-13', 'to': '2026-12-19'});
    expect(find.text('TRQ-1'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'salma');
    await tester.pumpAndSettle();
    expect(find.text('TRQ-1'), findsNothing);
    expect(find.text('TRQ-2'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '');

    await tester.tap(find.byTooltip('Filter'));
    await tester.pumpAndSettle();
    expect(find.text('Dec 13, 2026'), findsOneWidget);
    // Every employee is offered; Karim raised a request but is no employee.
    await tester.tap(find.byWidgetPredicate((w) => w is SalesTapField && w.label == 'Requesting Person'));
    await tester.pumpAndSettle();
    expect(find.text('Md. Jihad (01745229865)'), findsOneWidget);
    expect(find.text('Karim'), findsOneWidget);
    await tester.enterText(find.descendant(of: find.byType(Dialog), matching: find.byType(TextField)), '0179');
    await tester.pumpAndSettle();
    expect(find.text('Md. Jihad (01745229865)'), findsNothing);
    await tester.tap(find.text('Salma Khatun (01798676707)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    // Found by the name of the linked login.
    expect(find.text('TRQ-2'), findsOneWidget);
    expect(find.text('TRQ-1'), findsNothing);
    await tester.tap(find.byTooltip('Filter'));
    await tester.pumpAndSettle();
    await pick(tester, 'Requesting Person', 'All Persons');
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rejected').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(find.text('No transfer requests'), findsOneWidget);

    await tester.tap(find.text('Request'));
    await tester.pumpAndSettle();
    expect(find.text('Items (0)'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.text('Select the requesting warehouse.'), findsOneWidget);
    await pick(tester, 'To/Requesting Office', 'HO-Sales');
    expect(find.text('No warehouse in this office'), findsOneWidget);
    await pick(tester, 'To/Requesting Office', 'SIP_Factory-Nalka');
    await pick(tester, 'To/Requesting Warehouse', 'FG Store');
    await pick(tester, 'Select Item', 'Bun');
    expect(find.text('1,250.50'), findsOneWidget);
    expect(find.text('BAT-I1-261219-01'), findsOneWidget);
    await addQty(tester, '2.5');
    // The same item again adds to its line.
    await pick(tester, 'Select Item', 'Bun');
    await addQty(tester, '3');
    expect(find.text('Items (1)'), findsOneWidget);
    expect(find.text('5.5 PCS'), findsOneWidget);

    await tester.tap(find.text('Save & New'));
    await tester.pumpAndSettle();
    expect(find.text('TRQ-1102261200001 saved.'), findsOneWidget);
    expect(find.text('Items (0)'), findsOneWidget);
    expect((jsonDecode(saved['lines']!['lines'] as String) as List).single['qty'], 5.5);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping Save twice saves once', (tester) async {
    final db = _SlowDb(transferDb());
    await openPage(tester, db);
    await tester.tap(find.text('Request'));
    await tester.pumpAndSettle();
    await pick(tester, 'To/Requesting Office', 'MBB PLC');
    await pick(tester, 'To/Requesting Warehouse', 'HO Store');
    await pick(tester, 'Select Item', 'Jar');
    await addQty(tester, '1');
    final save = tester.getCenter(find.text('Save'));
    await tester.tapAt(save);
    await tester.tapAt(save);
    await tester.pump();
    await tester.tapAt(save);
    await tester.pump();
    expect(db.saves, 1);
    db.gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('TRQ-1101261200001 saved.'), findsOneWidget);
    expect(find.text('Create Transfer Request'), findsNothing);
  });
}

/// Saving waits until [gate] opens.
class _SlowDb extends FakeDb {
  _SlowDb(this._from);
  final FakeDb _from;
  final gate = Completer<void>();
  var saves = 0;

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) => _from.query(sql, params);

  @override
  Future<T> inTransaction<T>(Future<T> Function(Query q) fn) async {
    saves++;
    await gate.future;
    return fn(query);
  }
}
