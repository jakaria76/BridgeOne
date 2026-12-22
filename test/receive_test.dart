import 'package:bridge_one/core/theme.dart';
import 'package:bridge_one/purchase/receive_api.dart';
import 'package:bridge_one/purchase/receive_form_screen.dart';
import 'package:bridge_one/purchase/receive_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

final now = DateTime(2026, 12, 21);
const scope = SalesScope(unit: (id: 'u', name: 'MG'), offices: [(id: 'o1', name: 'MG Factory')], officeAccess: null, area: null);

final order = PurchaseOrderRow(
  id: 'po1',
  number: 'PO-1',
  date: DateTime(2026, 12, 5),
  supplierId: 's1',
  supplier: 'Vai Vai Traders',
  officeId: 'o1',
  office: 'MG Factory',
  warehouseId: 'w1',
  warehouse: 'Material WH',
  paymentTerms: 'Net 30 Days',
  status: 'PARTIAL_RECEIVED',
  subtotal: 0,
  discount: 0,
  tax: 0,
  shipping: 0,
  total: 0,
  createdBy: 'X',
  history: const [],
  lines: const [
    PoLine(id: 'l1', itemId: 'i1', code: 'RM-1', name: 'Palm Oil', uom: 'KG', qty: 1200, rate: 170, received: 555, total: 204000),
    PoLine(id: 'l2', itemId: 'i2', code: 'RM-2', name: 'Sugar', uom: 'KG', qty: 100, rate: 100, vatPercent: 15, total: 11500),
    PoLine(id: 'l3', itemId: 'i3', code: 'RM-3', name: 'Done', uom: 'KG', qty: 5, rate: 1, received: 5, total: 5),
  ],
);

/// Answers the receive's reads and keeps what it writes.
class ReceiveDb extends FakeDb {
  ReceiveDb({this.pipeline = false, this.done = false});
  final bool pipeline, done;
  final writes = <(String, Map<String, Object?>)>[];

  Iterable<Map<String, Object?>> into(String table) => [for (final (sql, p) in writes) if (sql.contains('INSERT INTO $table')) p];
  Map<String, Object?> update(String table) => writes.firstWhere((w) => w.$1.contains('UPDATE $table')).$2;

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    if (RegExp(r'^\s*(INSERT|UPDATE|DELETE)').hasMatch(sql)) writes.add((sql, params));
    if (sql.contains('SELECT number, status::text AS status FROM goods_receipts')) return [if (done) {'number': 'GRN-9', 'status': 'RECEIVED'}];
    if (sql.contains('FROM purchase_orders o WHERE')) return [{'id': 'po1', 'number': 'PO-1', 'status': 'APPROVED', 'office': 'o1', 'warehouse': 'w1', 'supplier': 's1', 'date': '2026-12-05', 'terms': 'Net 30 Days'}];
    if (sql.contains('FROM warehouses w')) return [{'id': params['id'], 'office': params['id'] == 'far' ? 'o9' : 'o1', 'officeName': 'MG Factory', 'unit': params['id'] == 'far' ? 'other' : 'u'}];
    if (sql.contains('"lineTotal"::float8 AS total') && sql.contains('FROM purchase_order_lines')) {
      return [
        {'id': 'l1', 'item': 'i1', 'code': 'RM-1', 'name': 'Palm Oil', 'uom': 'KG', 'qty': 1200.0, 'received': 555.0, 'total': 204000.0},
        {'id': 'l2', 'item': 'i2', 'code': 'RM-2', 'name': 'Sugar', 'uom': 'KG', 'qty': 100.0, 'received': 0.0, 'total': 11500.0},
      ];
    }
    if (sql.contains('INSERT INTO document_sequences')) return [{'lastNumber': 7}];
    if (sql.contains('INSERT INTO goods_receipts')) return [{'id': 'g1'}];
    if (sql.contains('SELECT name FROM users')) return [{'name': 'Rahim'}];
    if (sql.contains('SELECT status::text AS s FROM purchase_orders')) return [{'s': 'APPROVED'}];
    if (sql.contains('quantity::float8 AS q, "receivedQuantity"')) return [{'q': 1200.0, 'r': 655.0}];
    if (sql.contains('"purchasePrice"::float8 AS price')) return [{'id': 'i1', 'price': 160.0}];
    if (sql.contains('SUM(qty)::float8 AS q FROM stock_entries')) return [{'id': 'i1', 'q': 100.0}];
    if (pipeline && sql.contains('FROM approval_pipelines')) throw StateError('see the test');
    return [];
  }
}

class FakeReceive extends GoodsReceiptApi {
  FakeReceive({this.advance = 0, this.edited}) : super(FakeDb(), userId: 'u1', now: now);
  final double advance;
  final GoodsReceipt? edited;
  final saved = <ReceiveInput>[];
  final edits = <ReceiveInput>[];
  var ids = 0;
  String? refuse;

  @override
  Future<ReceiveFormInfo> receiveInfo(SalesScope scope, PurchaseOrderRow order) async => (
        warehouses: const [(id: 'w1', name: 'Material WH', office: 'MG Factory'), (id: 'w2', name: 'Stationary WH', office: 'MG Factory')],
        batchItems: {'i1'},
        advance: advance,
      );
  @override
  Future<String> newId() async => 'id${++ids}';
  @override
  Future<({String id, String number, String status})> receive(SalesScope scope, String orderId, ReceiveInput input) async {
    saved.add(input);
    if (refuse case final r?) {
      refuse = null;
      throw SalesException(r);
    }
    return (id: 'g1', number: 'GRN-1', status: 'RECEIVED');
  }

  @override
  Future<void> edit(SalesScope scope, String id, ReceiveInput input) async => edits.add(input);
}

GoodsReceipt receipt(List<ReceiptLine> lines, {String? remarks}) => GoodsReceipt(
      id: 'g1', number: 'GRN-1', date: now, orderId: 'po1', orderNumber: 'PO-1', orderDate: DateTime(2026, 12, 5), direct: false, supplierId: 's1', supplier: 'S', officeId: 'o1', office: 'O',
      remarks: remarks, history: const [], status: 'RECEIVED', returned: 0, total: 0, vat: 0, pending: 0, receivedBy: 'X', paymentTerms: 'Net 30 Days', lines: lines,
    );
ReceiptLine got(String item, double q, {double ordered = 100, double rate = 10, String? remarks}) =>
    ReceiptLine(itemId: item, code: item, name: item, uom: 'KG', ordered: ordered, received: q, accepted: q, rejected: 0, rate: rate, total: q * rate, remarks: remarks);

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> show(WidgetTester t, Widget home) async {
  t.view.physicalSize = const Size(400, 4200);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(theme: buildTheme(), home: home));
  await settle(t);
}

Future<void> press(WidgetTester t, Finder f) async {
  await t.tap(f);
  await settle(t);
}

void main() {
  group('booking', () {
    ReceiveInput input({String? id, String? warehouse, double loss = 0, double free = 0, List<BatchQty> batches = const [], double vds = 0, String? pay}) =>
        ReceiveInput(id: id, warehouseId: warehouse, vds: vds, paymentType: pay, date: now, lines: [ReceiveLine(orderLineId: 'l1', received: 100 + loss, rejected: loss, free: free, batches: batches)]);

    test('goods go into the warehouse picked, with their batch', () async {
      final db = ReceiveDb();
      final r = await GoodsReceiptApi(db, userId: 'x', now: now).receive(scope, 'po1', input(warehouse: 'w2', loss: 5, batches: [(code: 'A', qty: 60), (code: 'B', qty: 40)]));
      expect(r.status, 'RECEIVED');
      expect(db.into('goods_receipts').single['wh'], 'w2');
      final line = db.into('goods_receipt_lines').single;
      expect((line['received'], line['accepted'], line['rejected'], line['total'], line['remarks']), (105.0, 100.0, 5.0, 17000.0, 'Batch: A (60), B (40)'));
      expect((db.into('stock_entries').single['wh'], db.into('stock_entries').single['qty']), ('w2', 100.0));
    });

    test('free goods raise the stock, not the bill or the order, and lower the cost', () async {
      final db = ReceiveDb();
      await GoodsReceiptApi(db, userId: 'x', now: now).receive(scope, 'po1', input(free: 10, batches: [(code: 'A', qty: 100)]));
      final [paid, free] = db.into('goods_receipt_lines').toList();
      expect((paid['total'], free['total'], free['accepted'], free['ordered'], free['remarks']), (17000.0, 0.0, 10.0, 0.0, 'Batch: A | Free Item'));
      expect(db.into('stock_entries').single['qty'], 110.0);
      expect(db.into('goods_receipts').single['total'], 17000.0);
      expect(db.writes.where((w) => w.$1.contains('UPDATE purchase_order_lines')).single.$2['q'], 100.0);
      expect(db.update('items')['p'], closeTo((100 * 160 + 17000) / 210, 0.01));
    });

    test('payment type and VDS stay on the receipt; the amount does not change', () async {
      final db = ReceiveDb();
      await GoodsReceiptApi(db, userId: 'x', now: now).receive(scope, 'po1', input(vds: 500, pay: 'Cash'));
      final g = db.into('goods_receipts').single;
      expect((g['remarks'], g['total']), ('Payment Type: Cash | VDS: 500', 17000.0));
      final read = receipt(const [], remarks: 'Note | ${g['remarks']}');
      expect((read.paymentType, read.vds, read.note), ('Cash', 500.0, 'Note'));
    });

    test('refused: a foreign warehouse, batches that do not add up, too much VDS', () async {
      for (final (bad, text) in [
        (input(warehouse: 'far'), 'cannot receive goods into that warehouse'),
        (input(batches: [(code: 'A', qty: 60)]), 'the batches hold 60, but 100 is accepted'),
        (input(vds: 99999), 'VDS amount is more'),
      ]) {
        final db = ReceiveDb();
        await expectLater(GoodsReceiptApi(db, userId: 'x', now: now).receive(scope, 'po1', bad), throwsA(isA<SalesException>().having((e) => e.message, 'message', contains(text))));
        expect(db.into('goods_receipts'), isEmpty);
      }
    });

    test('a receipt saved already is found, not booked twice', () async {
      final db = ReceiveDb(done: true);
      final r = await GoodsReceiptApi(db, userId: 'x', now: now).receive(scope, 'po1', input(id: 'g9'));
      expect(r.number, 'GRN-9');
      expect(db.writes, isEmpty);
    });
  });

  test('free lines are told apart from paid ones', () {
    final g = receipt([got('i1', 10, remarks: 'Batch: A (6), B (4) | Brand: X'), got('i1', 2, ordered: 0, rate: 0, remarks: 'Batch: A | Free Item')]);
    expect([for (final l in g.lines) l.free], [false, true]);
    expect(g.lines.first.batches, [(code: 'A', qty: 6.0), (code: 'B', qty: 4.0)]);
    expect(g.lines.first.note, 'Brand: X');
  });

  testWidgets('Receive Order: warehouse, loss, batches, free item and charges', (tester) async {
    final api = FakeReceive(advance: 5000);
    await show(tester, ReceiveFormScreen(api: api, scope: scope, order: order));
    expect(find.text('Receive Order'), findsOneWidget);
    expect(find.text('Items (2)'), findsOneWidget, reason: 'the finished line is not asked again');
    expect(find.text('Item Total: 109,650.00 · VAT: 0.00 · Net: 109,650.00'), findsOneWidget);
    expect(find.text('Item Total: 10,000.00 · VAT: 1,500.00 · Net: 11,500.00'), findsOneWidget);
    expect(find.text('Batch (1 · 645.00)'), findsOneWidget);
    expect(find.byKey(const Key('batch-RM-2')), findsNothing, reason: 'Sugar is not kept by batch');
    expect(find.text('- 5,000.00'), findsOneWidget, reason: 'the advance');

    await press(tester, find.byKey(const Key('receive-warehouse')));
    await press(tester, find.text('Stationary WH'));
    await press(tester, find.byKey(const Key('receive-payment')));
    await press(tester, find.text('Cash').last);

    await tester.enterText(find.byKey(const Key('loss-RM-1')), '45');
    await settle(tester);
    expect(find.text('Batch (1 · 600.00)'), findsOneWidget, reason: 'one batch holds what is accepted');
    await press(tester, find.byKey(const Key('batch-RM-1')));
    await tester.enterText(find.byKey(const Key('batch-qty-0')), '400');
    await settle(tester);
    await press(tester, find.byKey(const Key('batch-add')));
    await press(tester, find.byKey(const Key('batch-done')));
    expect(find.text('Batch (2 · 600.00)'), findsOneWidget);

    await press(tester, find.byKey(const Key('free-RM-2')));
    await tester.enterText(find.byKey(const Key('free-qty-RM-2')), '3');
    await tester.enterText(find.descendant(of: find.byKey(const Key('money-labour')), matching: find.byType(TextField)), '200');
    await tester.enterText(find.descendant(of: find.byKey(const Key('money-vds')), matching: find.byType(TextField)), '100');
    await settle(tester);

    api.refuse = 'The database did not answer in time.';
    await press(tester, find.text('Receive'));
    expect(find.text('The database did not answer in time.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5)); // the message covers the button
    await settle(tester);
    await press(tester, find.text('Receive'));
    expect(api.saved, hasLength(2));
    expect({for (final s in api.saved) s.id}, {'id1'}, reason: 'the same receipt is tried again');
    final d = api.saved.last;
    expect((d.warehouseId, d.paymentType, d.labour, d.vds), ('w2', 'Cash', 200.0, 100.0));
    expect((d.lines[0].received, d.lines[0].rejected), (645.0, 45.0));
    expect(d.lines[0].batches, [(code: 'BAT-RM1-261221-01', qty: 400.0), (code: 'BAT-RM1-261221-02', qty: 200.0)]);
    expect((d.lines[1].free, d.lines[1].batches), (3.0, const <BatchQty>[]));
    expect(tester.takeException(), isNull);
  });

  testWidgets('more than is due is refused; leaving asks first', (tester) async {
    final api = FakeReceive();
    await show(tester, ReceiveFormScreen(api: api, scope: scope, order: order));
    await tester.enterText(find.byKey(const Key('qty-RM-1')), '700');
    await settle(tester);
    expect(find.text('Only 645.00 is due.'), findsOneWidget);
    await press(tester, find.text('Receive'));
    expect(api.saved, isEmpty);
    await press(tester, find.byTooltip('Back').first);
    expect(find.text('Leave without receiving?'), findsOneWidget);
  });

  testWidgets('Edit Receive keeps the batches, the free goods and other remarks', (tester) async {
    final api = _EditApi();
    await show(tester, EditReceiptScreen(api: api, scope: scope, receipt: receipt(const [], remarks: 'VDS: 50')));
    expect(find.text('Batch (2 · 100.00)'), findsOneWidget);
    await press(tester, find.text('Update'));
    final d = api.edits.single;
    expect(d.lines.single.batches, [(code: 'A', qty: 60.0), (code: 'B', qty: 40.0)]);
    expect((d.lines.single.free, d.lines.single.remarks, d.vds, d.paymentType), (4.0, 'Brand: X', 50.0, 'Credit'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Receive Details shows a receipt with free goods', (tester) async {
    await show(tester, ReceiveDetailsScreen(receipt: receipt([got('i1', 10), got('i1', 2, ordered: 0, rate: 0, remarks: 'Free Item')], remarks: 'VDS: 50')));
    expect(find.text('Free Item'), findsOneWidget);
    expect(find.text('50.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _EditApi extends FakeReceive {
  @override
  Future<({PurchaseOrderRow order, List<EditReceiptLine> lines})> editData(SalesScope scope, GoodsReceipt g) async => (
        order: order,
        lines: [EditReceiptLine(line: order.lines.first, received: 100, rejected: 0, due: 745, free: 4, batches: const [(code: 'A', qty: 60), (code: 'B', qty: 40)], note: 'Brand: X')],
      );
}
