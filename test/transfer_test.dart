import 'dart:async';
import 'dart:convert';

import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/inventory/transfer_api.dart';
import 'package:bridge_one/inventory/transfer_request_api.dart';
import 'package:bridge_one/inventory/transfer_screen.dart';
import 'package:bridge_one/sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';
import 'transfer_request_test.dart' show addQty, now, pick, refused, transferDb;

typedef Saved = Map<String, Map<String, Object?>>;

/// On top of [transferDb]: [rows] are the transfers and [requests] the approved requests.
/// Request r1 asks 10 of i1 into w2, 4 sent already. Every item has [stock] in stock.
class StockDb extends FakeDb {
  StockDb({this.rows = const [], this.requests = const [], Saved? saved, this.status = 'IN_TRANSIT', this.stock = 100, this.gate}) : saved = saved ?? {};
  final List<Map<String, dynamic>> rows, requests;
  final Saved saved;
  final String status;
  final double stock;

  /// Saving waits for it.
  final Completer<void>? gate;
  var saves = 0;
  late final _base = transferDb(saved: saved);

  List<Map<String, dynamic>>? _answer(String sql, Map<String, Object?> params) {
    if (sql.contains("= 'TRANSFER' AND d.status")) return [for (final r in rows) if (r['status'] == 'COMPLETED' && r['short'] == true) r];
    if (sql.contains("= 'TRANSFER' AND d.")) {
      saved['list'] = params;
      return rows;
    }
    if (sql.contains("= 'TRANSFER_REQUEST' AND d.status")) return requests;
    if (sql.contains('FROM vehicles')) {
      return [
        {'number': 'DM-11', 'name': 'Truck', 'driver': 'e1', 'driver_name': null, 'contact': null, 'code': 'S-9'},
      ];
    }
    if (sql.contains('FROM goods_receipts g')) {
      return [
        {'id': 'g1', 'number': 'GRN-1', 'date': DateTime.utc(2026, 12, 1), 'supplier_id': 's1', 'note': 'Sarkar'},
      ];
    }
    if (sql.contains('FROM production_entries')) return const [];
    if (sql.contains('l."acceptedQty"')) {
      return [
        {'item': 'i1', 'qty': 3.0},
        {'item': 'i2', 'qty': 8.0},
      ];
    }
    if (sql.contains('i.name, coalesce(')) {
      return [
        for (final id in params['ids'] as List) {'item': id, 'name': 'Item $id', 'qty': stock},
      ];
    }
    if (sql.contains('INSERT INTO stock_entries')) {
      saved['moves'] = params;
      return const [];
    }
    if (sql.contains('UPDATE inventory_document_lines')) {
      (saved['processed'] ??= {})['${params['id']}'] = params['qty'] ?? params['take'];
      return const [];
    }
    if (sql.contains('SELECT number, status')) {
      return [
        params['id'] == 'r1'
            ? {'number': 'TRQ-1', 'status': 'APPROVED', 'reference': 'SO-7', 'from_id': null, 'to_id': 'w2'}
            : {'number': 'TR-1', 'status': status, 'from_id': 'w1', 'to_id': 'w2'},
      ];
    }
    if (sql.contains('FROM inventory_document_lines WHERE "documentId"')) {
      return [
        {'id': 'l1', 'item': 'i1', 'qty': 10.0, 'done': 4.0},
      ];
    }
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

  List<dynamic> get moves => [for (final m in jsonDecode(saved['moves']!['moves'] as String) as List) '${m['wh']} ${m['item']} ${m['qty']} ${m['source']}'];
}

/// A transfer (or a request, without [from]) of 10 from w1 to w2.
Map<String, dynamic> row(String id, String number, {String status = 'IN_TRANSIT', double done = 0, bool request = false}) => {
      'id': id,
      'number': number,
      'date': DateTime.utc(2026, 12, 18),
      'completed': status == 'COMPLETED' ? DateTime(2026, 12, 19, 9) : null,
      'status': status,
      'remarks': null,
      'by': 'Karim',
      'meta': jsonEncode(request ? {'requestTo': 'Md. Jihad'} : {'vehicleNo': 'DM-11', 'driver': 'Rafiq'}),
      'from_id': request ? null : 'w1',
      'from_name': request ? null : 'FG Store',
      'from_office_id': request ? null : 'o1',
      'from_office': request ? null : 'SIP_Factory-Nalka',
      'to_id': 'w2',
      'to_name': 'RM Store',
      'to_office_id': 'o1',
      'to_office': 'SIP_Factory-Nalka',
      'short': done < 10,
      'received_by': status == 'COMPLETED' ? 'Salma' : null,
      'request': request ? null : 'TRQ-9',
      'request_date': request ? null : DateTime.utc(2026, 12, 10),
      'request_by': null,
      'request_to': null,
      'lines': jsonEncode([
        {'id': 'l1', 'item': 'i1', 'code': 'I1', 'name': 'Bun', 'uom': 'PCS', 'qty': 10, 'processed': done, 'remarks': null, 'category': 'Bread', 'alt': 'Ctn', 'factor': 4, 'asked': request ? null : 10},
      ]),
    };

TransferInput input({String? from = 'w1', String? to = 'w2', String? request, bool direct = false, List<TransferRequestLine>? lines}) => TransferInput(
      date: DateTime(2026, 12, 19),
      fromId: from,
      toId: to,
      requestId: request,
      directIn: direct,
      driver: (id: 'e1', name: 'Md. Jihad'),
      vehicleNo: ' DM-11 ',
      remarks: ' Urgent ',
      lines: lines ?? [bun(5.5)],
    );

TransferRequestLine bun(double qty) => TransferRequestLine(itemId: 'i1', code: 'I1', name: 'Bun', uom: 'PCS', qty: qty);

Future<void> openPage(WidgetTester tester, Database db, {Size size = const Size(1080, 7200)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final auth = AuthService(db, ApiClient())..user = AppUser(id: 'u1', name: 'A', phone: '01', role: 'USER', initials: 'A');
  await tester.pumpWidget(MaterialApp(home: TransferScreen(auth: auth, now: now)));
  await tester.pumpAndSettle();
}

Finder button(String label) => find.byWidgetPredicate((w) => w is SalesPrimaryButton && w.label == label);
Finder field(String label) => find.byWidgetPredicate((w) => w is SalesTapField && w.label == label);

Future<void> tapOn(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Future<void> fillPlaces(WidgetTester tester) async {
  await pick(tester, 'From Office', 'SIP_Factory-Nalka');
  await pick(tester, 'From Warehouse', 'FG Store');
  await pick(tester, 'To Office', 'SIP_Factory-Nalka');
  await pick(tester, 'To Warehouse', 'RM Store');
}

void main() {
  test('sending out saves as the ERP does', () async {
    final db = StockDb();
    final api = TransferApi(db, userId: 'u1', now: now);
    final t = await api.create(await api.scope(), input());
    expect(t.number, 'TR-1102261200001');
    expect(db.saved['sequence']!['type'], 'INVENTORY_TRANSFER_1102');
    final doc = db.saved['doc']!;
    expect([doc['from'], doc['to'], doc['status'], doc['remarks'], doc['request']], ['w1', 'w2', 'IN_TRANSIT', 'Urgent', null]);
    expect(jsonDecode(doc['meta'] as String), {'vehicleNo': 'DM-11', 'driver': 'Md. Jihad', 'driverId': 'e1', 'officeName': 'SIP_Factory-Nalka'});
    expect(db.moves, ['w1 i1 -5.5 TRANSFER_OUT']);
    expect(db.saved['moves']!['number'], t.number);
  });

  test('direct in is received at once', () async {
    final db = StockDb();
    final api = TransferApi(db, userId: 'u1', now: now);
    await api.create(await api.scope(), input(direct: true));
    expect(db.saved['doc']!['status'], 'COMPLETED');
    expect((jsonDecode(db.saved['lines']!['lines'] as String) as List).single['done'], 5.5);
    expect(db.moves, ['w1 i1 -5.5 TRANSFER_OUT', 'w2 i1 5.5 TRANSFER_IN']);
  });

  test('a request is fulfilled up to what is open', () async {
    final db = StockDb();
    final api = TransferApi(db, userId: 'u1', now: now);
    final scope = await api.scope();
    await expectLater(api.create(scope, input(request: 'r1', lines: [bun(7)])), refused('More than requested on TRQ-1 (open 6).'));
    await expectLater(api.create(scope, input(request: 'r1', from: 'w2', to: 'w1')), refused('Request TRQ-1 is for different warehouses.'));
    expect(db.saved['moves'], isNull);
    await api.create(scope, input(request: 'r1', lines: [bun(6)]));
    expect([db.saved['doc']!['request'], db.saved['doc']!['reference']], ['r1', 'SO-7']);
    expect(db.saved['processed'], {'l1': '6.0'});
  });

  test('what may not be sent is refused', () async {
    final db = StockDb(stock: 5);
    final api = TransferApi(db, userId: 'u1', now: now);
    final scope = await api.scope();
    const flour = TransferRequestLine(itemId: 'i2', code: 'I2', name: 'Flour', uom: 'KG', qty: 1);
    await expectLater(api.create(scope, input(to: null)), refused('Select the warehouse the stock goes to.'));
    await expectLater(api.create(scope, input(to: 'w1')), refused('Select a different warehouse for the stock to go to.'));
    await expectLater(api.create(scope, input(lines: const [flour])), refused('Item i2 (Item i2) is not allowed in warehouse "FG Store".'));
    await expectLater(api.create(scope, input()), refused('Not enough stock in the warehouse: Item i1 (need 5.5, in stock 5).'));
    final viewer = SalesScope(unit: scope.unit, offices: scope.offices, officeAccess: null, area: null, actions: const {'view'});
    await expectLater(api.create(viewer, input(lines: [bun(1)])), refused('You do not have permission to create transfers. Ask your administrator for it.'));
    expect(db.saved['moves'], isNull);
  });

  test('receiving sends the shortfall back, and only once', () async {
    final db = StockDb(rows: [row('t1', 'TR-1')]);
    final api = TransferApi(db, userId: 'u1', now: now);
    final scope = await api.scope();
    final t = (await api.transfers(scope, from: DateTime(2026, 12), to: api.today)).single;
    expect([t.inTransitQty, t.receivedQty, t.returnQty], [10, 0, 0]);
    await expectLater(api.receive(scope, t, date: DateTime(2026, 12, 17), received: const {}), refused('The receive date cannot be before the transfer date.'));
    await api.receive(scope, t, date: api.today, received: {'l1': 7.5});
    expect(db.moves, ['w2 i1 7.5 TRANSFER_IN', 'w1 i1 2.5 TRANSFER_IN']);
    final done = TransferApi(StockDb(status: 'COMPLETED'), userId: 'u1', now: now);
    await expectLater(done.receive(scope, t, date: api.today, received: const {}), refused('TR-1 has already been received.'));
  });

  testWidgets('each tab shows its own transfers; filter and search', (tester) async {
    final db = StockDb(requests: [row('r1', 'TRQ-1', status: 'APPROVED', done: 4, request: true)], rows: [row('t1', 'TR-1'), row('t2', 'TR-2', status: 'COMPLETED', done: 8), row('t3', 'TR-3', status: 'COMPLETED', done: 10)]);
    await openPage(tester, db);
    expect([db.saved['list']!['from'], db.saved['list']!['to']], ['2026-11-18', '2026-12-19']);
    void shows(List<String> numbers) {
      for (final n in ['TRQ-1', 'TR-1', 'TR-2', 'TR-3', 'TR-2-R']) {
        expect(find.text(n), numbers.contains(n) ? findsOneWidget : findsNothing, reason: n);
      }
    }

    shows(['TRQ-1']);
    await tapOn(tester, find.text('Transfer Out').first);
    shows(['TR-1', 'TR-2', 'TR-3']);
    await tapOn(tester, find.text('Return List'));
    shows(['TR-2-R']);
    expect(find.text('Search unavailable here'), findsOneWidget);
    expect(find.byTooltip('Filter'), findsNothing);
    expect(find.text('RM Store → FG Store'), findsOneWidget);
    await tapOn(tester, find.text('View'));
    expect(find.text('Return Details'), findsOneWidget);
    expect(find.text('I1 · PCS · Return Qty 2.00'), findsOneWidget);
    expect(find.text('Created By: Salma'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Back'));
    await tapOn(tester, find.text('Received').first);
    shows(['TR-2', 'TR-3']);
    await tester.enterText(find.byType(TextField), 'tr-3');
    await tester.pumpAndSettle();
    shows(['TR-3']);
    await tester.enterText(find.byType(TextField), '');
    await tapOn(tester, find.byTooltip('Filter'));
    expect(find.text('Nov 18, 2026'), findsOneWidget);
    await pick(tester, 'From/Sending Warehouse', 'RM Store');
    await tapOn(tester, button('View'));
    expect(find.text('Nothing in this tab'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Filter'));
    await tapOn(tester, find.text('Reset'));
    shows(['TR-2', 'TR-3']);
    await tapOn(tester, find.text('View').first);
    expect(find.text('Received Transfer'), findsOneWidget);
    for (final v in ['Rafiq', 'TRQ-9', '10-12-2026', '18-12-2026', '19-12-2026', 'Salma', 'I1 · Bread', '2.50 Ctn', '10.00 PCS']) {
      expect(find.text(v), findsOneWidget, reason: v);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('receiving from the In Transit tab', (tester) async {
    final db = StockDb(rows: [row('t1', 'TR-1')]);
    await openPage(tester, db);
    await tapOn(tester, find.text('In Transit').first);
    await tapOn(tester, find.text('Receive'));
    final qty = find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == 'Received');
    await tester.enterText(qty, '');
    await tapOn(tester, button('Receive'));
    expect(find.text('Enter the received quantity of Bun (0 if none).'), findsOneWidget);
    await tester.enterText(qty, '11');
    await tapOn(tester, button('Receive'));
    expect(find.text('Only 10 PCS of Bun was sent.'), findsOneWidget);
    expect(db.saved['moves'], isNull);
    await tester.enterText(qty, '9');
    await tapOn(tester, button('Receive'));
    expect(db.moves, ['w2 i1 9.0 TRANSFER_IN', 'w1 i1 1.0 TRANSFER_IN']);
    expect(find.text('TR-1 received.'), findsOneWidget);
  });

  testWidgets('Direct Out: source, item, vehicle, Save & New', (tester) async {
    final db = StockDb();
    await openPage(tester, db);
    await tapOn(tester, button('Direct Out'));
    expect(find.text('Direct Transfer'), findsOneWidget);
    expect(tester.widget<SalesTapField>(field('From Warehouse')).onTap, isNull);
    expect(tester.widget<SalesPrimaryButton>(button('Add List')).onPressed, isNull);
    await tapOn(tester, button('Save'));
    expect(find.text('Select the warehouse the stock comes from.'), findsOneWidget);
    await fillPlaces(tester);
    // Flour (i2) is on the receipt but not allowed in FG Store.
    await pick(tester, 'GRN', 'GRN-1');
    await tapOn(tester, button('Add List'));
    expect(find.textContaining('1 item added; 1 left out'), findsOneWidget);
    await pick(tester, 'Item', 'Bun');
    await addQty(tester, '2.5');
    expect(find.text('Items (1)'), findsOneWidget);
    expect(find.text('5.5 PCS'), findsOneWidget);
    await pick(tester, 'Vehicle No', 'DM-11');
    expect(find.text('Md. Jihad'), findsOneWidget);
    expect(find.text('01745229865'), findsOneWidget);
    expect(find.text('S-9'), findsOneWidget);
    // The toasts lie over the buttons until they go.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tapOn(tester, button('Save & New'));
    expect(find.text('TR-1102261200001 saved.'), findsOneWidget);
    expect(find.text('Items (0)'), findsOneWidget);
    expect(db.moves, ['w1 i1 -5.5 TRANSFER_OUT']);
    expect(jsonDecode(db.saved['doc']!['meta'] as String), containsPair('grnNo', 'GRN-1'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Transfer Out against a request; tapping Save twice saves once', (tester) async {
    final gate = Completer<void>();
    final db = StockDb(requests: [row('r1', 'TRQ-1', status: 'APPROVED', done: 4, request: true)], gate: gate);
    await openPage(tester, db);
    await tapOn(tester, find.text('Transfer Out').last);
    expect(find.text('6 PCS'), findsOneWidget);
    expect(find.text('Add Item'), findsNothing);
    expect(tester.widget<SalesTapField>(field('To Warehouse')).onTap, isNull);
    await pick(tester, 'From Office', 'SIP_Factory-Nalka');
    await pick(tester, 'From Warehouse', 'FG Store');
    await pick(tester, 'Driver (Employee)', 'Salma Khatun');
    final save = tester.getCenter(button('Save'));
    await tester.tapAt(save);
    await tester.tapAt(save);
    await tester.pump();
    await tester.tapAt(save);
    await tester.pump();
    expect(db.saves, 1);
    gate.complete();
    await tester.pumpAndSettle();
    expect(db.saved['processed'], {'l1': '6.0'});
    expect(find.text('TR-1102261200001 saved.'), findsOneWidget);
  });
}
