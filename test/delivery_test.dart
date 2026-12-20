import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/rtm/delivery_api.dart';
import 'package:bridge_one/rtm/delivery_screen.dart';
import 'package:bridge_one/rtm/outlet_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Sunday 13 Dec 2026, 10:00 in Dhaka.
final now = DateTime.utc(2026, 12, 13, 4);

Map<String, dynamic> node(String id, String name, String layer, String? parent) => {
  'id': id,
  'name': name,
  'code': id.toUpperCase(),
  'parentId': parent,
  'officeId': null,
  'layerCode': layer,
  'layerName': {'TER': 'Territory', 'BP': 'Base Point', 'RTE': 'Route', 'MKT': 'Market'}[layer],
};

/// SR e1 on Base Point bp1 › Route r1 › Market m1, distributor d1. Orders: ord1 (Mariner group)
/// pending: 10 Soap at 50 and 4 Shampoo at 100, 90 off; ord2 (Momin Store) partly delivered:
/// 2 of 6 Soap; ord3 (Rahim Traders) delivered.
class DeliveryDb extends Database {
  DeliveryDb({this.stock = const {'i1': 100, 'i2': 100}, this.creditLimit, this.enforce = 'true', this.balance = 0}) : super(url: 'postgresql://t:t@t/t');
  final Map<String, double> stock;
  final double? creditLimit;
  final String enforce;
  final double balance;
  final writes = <(String, Map<String, Object?>)>[];
  Map<String, Object?>? sheetParams;
  Map<String, Object?>? distributorParams;
  int deliveries = 0;

  final orders = {
    'ord1': {'id': 'ord1', 'number': 'RO-1104261200001', 'outletId': 'o1', 'outletName': 'Mariner group', 'status': 'PENDING', 'subtotal': 900.0, 'discount': 90.0, 'total': 810.0},
    'ord2': {'id': 'ord2', 'number': 'RO-1104261200002', 'outletId': 'o2', 'outletName': 'Momin Store', 'status': 'APPROVED', 'subtotal': 300.0, 'discount': 0.0, 'total': 300.0},
    'ord3': {'id': 'ord3', 'number': 'RO-1104261200003', 'outletId': 'o3', 'outletName': 'Rahim Traders', 'status': 'COMPLETED', 'subtotal': 200.0, 'discount': 0.0, 'total': 200.0},
  };
  final lines = {
    'l1': {'id': 'l1', 'orderId': 'ord1', 'itemId': 'i1', 'name': 'Soap', 'uom': 'PCS', 'qty': 10.0, 'delivered': 0.0, 'rate': 50.0, 'isFree': false},
    'l2': {'id': 'l2', 'orderId': 'ord1', 'itemId': 'i2', 'name': 'Shampoo', 'uom': 'PCS', 'qty': 4.0, 'delivered': 0.0, 'rate': 100.0, 'isFree': false},
    'l3': {'id': 'l3', 'orderId': 'ord2', 'itemId': 'i1', 'name': 'Soap', 'uom': 'PCS', 'qty': 6.0, 'delivered': 2.0, 'rate': 50.0, 'isFree': false},
    'l4': {'id': 'l4', 'orderId': 'ord3', 'itemId': 'i2', 'name': 'Shampoo', 'uom': 'PCS', 'qty': 2.0, 'delivered': 2.0, 'rate': 100.0, 'isFree': false},
  };

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    if (sql.contains('SELECT "isMaster" FROM users')) return [{'isMaster': true}];
    if (sql.contains('FROM employees e JOIN offices o')) {
      return [
        {'id': 'e1', 'employeeCode': '50067', 'name': 'Md. Abdul Momin', 'designation': 'SR', 'isActive': true, 'officeId': 'o1', 'businessUnitId': 'bu1'},
      ];
    }
    if (sql.contains('FROM sales_territory_nodes n JOIN sales_territory_layers')) {
      return [node('t1', 'Bogura Territory', 'TER', null), node('bp1', 'Bogura Sadar', 'BP', 't1'), node('bp2', 'Sherpur', 'BP', 't1'), node('r1', 'Colony', 'RTE', 'bp1'), node('m1', 'Niscintopur', 'MKT', 'r1')];
    }
    if (sql.contains('FROM sales_territory_employees')) {
      return [
        {'nodeId': 'bp1'},
      ];
    }
    if (sql.contains('SELECT DISTINCT c.id, c.code, c.name')) {
      distributorParams = params;
      return [
        {'id': 'd1', 'code': 'D001', 'name': 'Bogura Traders'},
      ];
    }
    if (sql.contains('FROM rtm_orders r JOIN rtm_outlets o')) {
      sheetParams = params;
      final code = params['status'];
      return [
        for (final o in orders.values)
          if (code == null || o['status'] == code)
            {...o, 'orderDate': DateTime.utc(2026, 12, 13), 'outletCode': 'OUT-${o['outletId']}', 'phone': '01335149009', 'distributor': 'D001 · Bogura Traders', 'sr': 'Md. Abdul Momin', 'remarks': null, 'deliveries': o['status'] == 'PENDING' ? null : 'RD-1104261200001'},
      ];
    }
    if (sql.contains('WHERE l."orderId"::text = ANY')) {
      final ids = params['ids'] as List;
      return [
        for (final l in lines.values)
          if (ids.contains(l['orderId'])) l,
      ];
    }
    if (sql.contains('SELECT r.id FROM rtm_orders r')) {
      return [
        for (final id in params['ids'] as List)
          if (orders.containsKey(id)) {'id': id},
      ];
    }
    if (sql.contains('pg_advisory_xact_lock')) {
      return [
        {'locked': 1},
      ];
    }
    if (sql.contains('FROM rtm_orders WHERE id::text = @id AND "businessUnitId"')) {
      final o = orders[params['id']];
      return o == null
          ? const []
          : [
              {...o, 'businessUnitId': 'bu1', 'orderDate': DateTime.utc(2026, 12, 13), 'distributorId': 'd1', 'srId': 'e1'},
            ];
    }
    if (sql.contains('WHERE l."orderId" = @id ORDER BY')) {
      return [
        for (final l in lines.values)
          if (l['orderId'] == params['id']) l,
      ];
    }
    if (sql.contains('FROM rtm_settings')) {
      if (params['key'] == 'enforceCreditLimit') {
        return [
          {'value': enforce},
        ];
      }
      return const [];
    }
    if (sql.contains('SELECT name, "creditLimit"')) {
      return [
        {'name': orders.values.firstWhere((o) => o['outletId'] == params['id'])['outletName'], 'creditLimit': creditLimit},
      ];
    }
    if (sql.contains('FROM rtm_deliveries WHERE "outletId" = @o')) {
      return [
        {'balance': balance},
      ];
    }
    if (sql.contains('LEFT JOIN offices f')) {
      return [
        {'code': null, 'name': 'HO-Sales and Marketing'},
      ];
    }
    if (sql.contains('INSERT INTO document_sequences')) {
      return [
        {'lastNumber': 4 + deliveries},
      ];
    }
    if (sql.contains('FROM rtm_stock_entries WHERE "distributorId" = @d AND')) {
      return [
        for (final item in params['items'] as List)
          if (stock.containsKey(item)) {'itemId': item, 'qty': stock[item]},
      ];
    }
    if (sql.contains('INSERT INTO rtm_deliveries')) {
      writes.add((sql, params));
      deliveries++;
      return [
        {'id': 'dv$deliveries'},
      ];
    }
    if (sql.contains('UPDATE rtm_order_lines')) {
      writes.add((sql, params));
      final l = lines[params['id']]!;
      l['delivered'] = (l['delivered'] as double) + (params['qty'] as double);
      return const [];
    }
    if (sql.contains('SELECT qty::float8 AS qty, coalesce("deliveredQty"')) {
      return [
        for (final l in lines.values)
          if (l['orderId'] == params['id']) l,
      ];
    }
    if (sql.contains('UPDATE rtm_orders')) {
      writes.add((sql, params));
      orders[params['id']]!['status'] = params['status'] as String;
      return const [];
    }
    if (sql.contains('SELECT number FROM rtm_orders')) {
      return [
        {'number': orders[params['id']]?['number']},
      ];
    }
    if (sql.contains('INSERT') || sql.contains('UPDATE') || sql.contains('DELETE')) writes.add((sql, params));
    return const [];
  }

  @override
  Future<T> inTransaction<T>(Future<T> Function(Query q) fn) => fn(query);

  List<Map<String, Object?>> written(String table) => [
    for (final (sql, p) in writes)
      if (sql.contains(table)) p,
  ];
}

DeliveryApi api(DeliveryDb db) => DeliveryApi(db, userId: 'u1', userName: 'Md. Abdul Momin', now: now);

Future<void> fails(Future<void> Function() fn, String text) => expectLater(fn(), throwsA(isA<OutletException>().having((e) => e.message, 'm', contains(text))));

void main() {
  final day = DateTime.utc(2026, 12, 13);

  test('the sheet: orders of the area and distributor in the dates, by status', () async {
    final db = DeliveryDb();
    expect((await api(db).distributors('r1')).map((d) => d.label), ['D001 · Bogura Traders']);
    expect(db.distributorParams!['nodes'], unorderedEquals(['r1', 'm1']));

    final rows = await api(db).sheet('bp1', distributorId: 'd1', from: day, to: day);
    expect(db.sheetParams, allOf(containsPair('distributor', 'd1'), containsPair('from', day), containsPair('to', day), containsPair('status', null)));
    expect(db.sheetParams!['nodes'], unorderedEquals(['bp1', 'r1', 'm1']));
    expect(rows.map((o) => (o.number, o.orderedQty, o.deliveredQty, o.deliverable)), [('RO-1104261200001', 14.0, 0.0, true), ('RO-1104261200002', 6.0, 2.0, true), ('RO-1104261200003', 2.0, 2.0, false)]);
    expect(rows[1].openAmount, 200.0);
    expect(rows[1].deliveries, ['RD-1104261200001']);

    expect((await api(db).sheet('bp1', distributorId: 'd1', from: day, to: day, status: DeliveryStatus.partial)).map((o) => o.number), ['RO-1104261200002']);
    expect(db.sheetParams!['status'], 'APPROVED');
    await fails(() => api(db).sheet('bp1', distributorId: 'd1', from: day, to: DateTime.utc(2026, 12, 1)), 'From date is after To date');
    await fails(() => api(db).sheet('bp2', distributorId: 'd1', from: day, to: day), 'Unknown base point');
  });

  test('deliver part of an order: a delivery of today, stock out, the order partly delivered', () async {
    final db = DeliveryDb();
    expect(await api(db).deliver('ord1', {'l1': 4, 'l2': 0}, remarks: ' van 2 '), 'RD-1104261200004');
    expect(db.written('INSERT INTO rtm_deliveries').single, allOf(containsPair('subtotal', 200.0), containsPair('discount', 20.0), containsPair('total', 180.0), containsPair('day', day), containsPair('order', 'ord1'), containsPair('sr', 'e1'), containsPair('remarks', 'van 2')));
    expect(db.written('rtm_delivery_lines').single, allOf(containsPair('item', 'i1'), containsPair('qty', 4.0), containsPair('amount', 200.0)));
    expect(db.written('rtm_stock_entries').single, allOf(containsPair('item', 'i1'), containsPair('qty', -4.0), containsPair('source', 'dv1'), containsPair('remarks', 'RD-1104261200004')));
    expect(db.lines['l1']!['delivered'], 4.0);
    expect(db.orders['ord1']!['status'], 'APPROVED');

    // The rest: everything open, so it is delivered.
    await api(db).deliver('ord1', {'l1': 6, 'l2': 4});
    expect(db.orders['ord1']!['status'], 'COMPLETED');
  });

  test('a quantity over what is open is cut to it; a delivered order cannot be delivered', () async {
    final db = DeliveryDb();
    await api(db).deliver('ord2', {'l3': 10});
    expect(db.written('rtm_delivery_lines').single, containsPair('qty', 4.0));
    expect(db.orders['ord2']!['status'], 'COMPLETED');
    await fails(() => api(db).deliver('ord3', {'l4': 1}), 'RO-1104261200003 is already delivered');
    await fails(() => api(DeliveryDb()).deliver('ord1', {'l1': 0}), 'Enter a quantity to deliver');
    await fails(() => api(DeliveryDb()).deliver('zz', {'l1': 1}), 'Order not found in your area');
  });

  test('stock and credit limit stop a delivery', () async {
    await fails(() => api(DeliveryDb(stock: {'i1': 100, 'i2': 1})).deliver('ord1', {'l1': 10, 'l2': 4}), 'Not enough distributor stock: Shampoo (need 4, in stock 1)');
    await fails(() => api(DeliveryDb(creditLimit: 500, balance: 400)).deliver('ord1', {'l1': 10, 'l2': 4}), 'Mariner group would owe 1210.00, over its credit limit of 500.00');
    expect(await api(DeliveryDb(creditLimit: 500, balance: 400, enforce: 'false')).deliver('ord1', {'l1': 10, 'l2': 4}), startsWith('RD-'));
  });

  test('Clear Order delivers everything open on each order; one short of stock does not stop the rest', () async {
    final db = DeliveryDb(stock: {'i1': 100, 'i2': 1});
    final r = await api(db).clear(['ord1', 'ord2', 'ord2']);
    expect(r.delivered.map((d) => d.orderId), ['ord2']);
    expect(r.failed.single.number, 'RO-1104261200001');
    expect(r.failed.single.message, contains('Not enough distributor stock'));
    expect(db.orders['ord2']!['status'], 'COMPLETED');
    await fails(() => api(db).clear([]), 'Tick the orders');
  });

  testWidgets('Retail Delivery: loads, status tabs, Deliver and Clear Order', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final db = DeliveryDb();
    final auth = AuthService(db, ApiClient())..user = AppUser(id: 'u1', name: 'Md. Abdul Momin', phone: '01700000000', role: 'SR', initials: 'AM');
    await tester.pumpWidget(
      MaterialApp(
        home: RetailDeliveryScreen(auth: auth, now: now),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Order Wise'), findsOneWidget);
    expect(find.text('Bogura Sadar'), findsOneWidget);
    expect(find.text('13 Dec 2026'), findsNWidgets(2));
    expect(find.text('D001 · Bogura Traders'), findsOneWidget, reason: 'the only distributor is picked');
    expect(find.text('Mariner group'), findsOneWidget);
    expect(find.text('3 orders · 2 to deliver · ৳ 1,310.00'), findsOneWidget);

    await tester.tap(find.text('Partial'));
    await tester.pumpAndSettle();
    expect(db.sheetParams!['status'], 'APPROVED');
    expect(find.text('Mariner group'), findsNothing);
    await tester.tap(find.text('All').last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Deliver').first);
    await tester.tap(find.text('Deliver').first);
    await tester.pumpAndSettle();
    expect(find.text('Deliver RO-1104261200001'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('deliver-l2')), '9');
    await tester.tap(find.widgetWithText(FilledButton, 'Deliver').last);
    await tester.pumpAndSettle();
    expect(find.text('Shampoo: only 4 is open.'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('deliver-l2')), '0');
    await tester.tap(find.widgetWithText(FilledButton, 'Deliver').last);
    await tester.pumpAndSettle();
    expect(find.text('RD-1104261200004 saved. Stock left the distributor.'), findsOneWidget);
    expect(db.orders['ord1']!['status'], 'APPROVED');

    await tester.scrollUntilVisible(find.text('Tick all (2)'), -200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Tick all (2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear Order (2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deliver 2'));
    await tester.pumpAndSettle();
    expect(find.text('2 orders delivered. Stock left the distributor.'), findsOneWidget);
    expect(db.orders.values.map((o) => o['status']), everyElement('COMPLETED'));
    expect(find.text('Clear Order (2)'), findsNothing);
  });
}
