import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/rtm/create_order_screen.dart';
import 'package:bridge_one/rtm/order_api.dart';
import 'package:bridge_one/rtm/order_summary.dart';
import 'package:bridge_one/rtm/outlet_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 13 Dec 2026, 10:00 in Dhaka.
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

Map<String, dynamic> offer(String id, String kind, String name, {bool open = false, bool listed = false, bool auto = false, bool only = false, String? by, double? percent, double? amount, double? minAmount, double? maxAmount}) => {
  'id': id,
  'kind': kind,
  'name': name,
  'nodeId': null,
  'isOpen': open,
  'isOnlyDiscount': only,
  'isAutoApplied': auto,
  'minAmount': minAmount,
  'maxAmount': maxAmount,
  'discountBy': by,
  'discountPercent': percent,
  'discountAmount': amount,
  'listed': listed,
};

/// SR e1 on Base Point bp1; outlet o1 at Niscintopur, supplied by distributor d1 (HO-Sales and Marketing).
class OrderDb extends Database {
  OrderDb({this.features = const {}, this.orderedToday = false, this.stock = const {'i1': 100, 'i2': 15}, this.held = const {}, this.checkedIn = false, this.lastNumber = 1, this.ledger = 0, this.delivered = false}) : super(url: 'postgresql://t:t@t/t');
  final double ledger;

  /// The order ord7 (RO-1104261200005, today, 3 Bonruti) is partly delivered.
  final bool delivered;
  final Map<String, String> features;
  final bool orderedToday;
  final Map<String, double> stock;
  final Map<String, double> held;
  final bool checkedIn;
  final int lastNumber;
  final writes = <(String, Map<String, Object?>)>[];

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    if (sql.contains('SELECT "isMaster" FROM users')) return [{'isMaster': true}];
    if (sql.contains('FROM employees e JOIN offices o')) {
      return [
        {'id': 'e1', 'employeeCode': '50067', 'name': 'Md. Abdul Momin', 'designation': 'SR', 'isActive': true, 'officeId': 'o1', 'businessUnitId': 'bu1'},
      ];
    }
    if (sql.contains('FROM sales_territory_nodes n JOIN sales_territory_layers')) {
      return [node('t1', 'Bogura Territory', 'TER', null), node('bp1', 'Bogura Sadar', 'BP', 't1'), node('r1', 'Colony', 'RTE', 'bp1'), node('m1', 'Niscintopur', 'MKT', 'r1')];
    }
    if (sql.contains('FROM sales_territory_employees')) {
      return [
        {'nodeId': 'bp1', 'placed': 1},
      ];
    }
    if (sql.contains('SELECT o.id, o.name, o.latitude')) {
      return [
        {'id': params['id'], 'name': 'Mariner group', 'latitude': 24.85, 'longitude': 89.37, 'status': 'APPROVED', 'isActive': true},
      ];
    }
    if (sql.contains('o."distributorId", o."channelId"')) {
      return [
        {'id': 'o1', 'code': 'OUT-00001', 'name': 'Mariner group', 'distributorId': 'd1', 'channelId': null, 'latitude': 24.85, 'longitude': 89.37, 'distributor': 'D001 · Bogura Traders', 'mainNode': 'm1', 'noOrder': false},
      ];
    }
    if (sql.contains('SELECT number FROM rtm_orders')) {
      return orderedToday
          ? [
              {'number': 'RO-1104261200007'},
            ]
          : const [];
    }
    if (sql.contains('FROM rtm_settings')) {
      final v = features[(params['key'] as String).replaceFirst('feature.', '')];
      return v == null
          ? const []
          : [
              {'value': v},
            ];
    }
    if (sql.contains('FROM standard_prices')) {
      return [
        {'id': 'i1', 'code': 'MZ-B01', 'name': 'Bonruti', 'uom': 'Pcs', 'itemType': 'Finished Goods', 'imageUrl': '/menu-images/bonruti.jpg', 'tp': 10.0, 'mrp': 14.5, 'category': 'Bread', 'level': 2, 'parentCategory': 'Bakery'},
        {'id': 'i2', 'code': 'MZ-N01', 'name': 'Peawal Mishti Badam', 'uom': 'Pcs', 'itemType': 'Finished Goods', 'imageUrl': null, 'tp': 7.92, 'mrp': 10.0, 'category': 'Nuts', 'level': 1, 'parentCategory': null},
        {'id': 'i3', 'code': 'PK-01', 'name': 'Carton', 'uom': 'Pcs', 'itemType': 'Packaging', 'imageUrl': null, 'tp': 0.0, 'mrp': 0.0, 'category': null, 'level': null, 'parentCategory': null},
      ];
    }
    if (sql.contains('FROM rtm_offers o')) {
      return [
        offer('p1', 'PRODUCT', 'Bonruti 10%'),
        offer('f1', 'OFFER', 'Badam 10+1'),
        offer('s1', 'SPECIAL', 'Winter 2%', open: true, auto: true, percent: 2, minAmount: 100),
        offer('s2', 'SPECIAL', 'Other shops', by: 'AMOUNT', amount: 50, minAmount: 500),
        offer('s3', 'SPECIAL', 'Loyal 20 Tk', listed: true, by: 'AMOUNT', amount: 20, minAmount: 50, maxAmount: 1000),
      ];
    }
    if (sql.contains('WITH RECURSIVE up')) {
      return [
        {'id': 'm1'},
        {'id': 'r1'},
        {'id': 'bp1'},
        {'id': 't1'},
      ];
    }
    if (sql.contains('FROM rtm_offer_items')) {
      return [
        {'offerId': 'p1', 'itemId': 'i1', 'discountBy': 'PERCENT', 'discountValue': 10.0, 'maxQty': 5.0, 'buyQty': null, 'freeItemId': null, 'freeQty': null},
        {'offerId': 'f1', 'itemId': 'i2', 'discountBy': null, 'discountValue': null, 'maxQty': null, 'buyQty': 10.0, 'freeItemId': null, 'freeQty': 1.0},
      ];
    }
    if (sql.contains('FROM rtm_deliveries')) {
      return [
        {'balance': ledger},
      ];
    }
    if (sql.contains('LEFT JOIN rtm_offers f ON f.id = o."offerId"')) {
      return params['id'] == 'ord7'
          ? [
              {'id': 'ord7', 'number': 'RO-1104261200005', 'status': 'PENDING', 'orderDate': DateTime.utc(2026, 12, 13), 'remarks': 'Old note', 'offerId': null, 'offerKind': null, 'delivered': delivered},
            ]
          : const [];
    }
    if (sql.contains('AND NOT "isFree" GROUP BY')) {
      return [
        {'itemId': 'i1', 'qty': 3.0},
      ];
    }
    if (sql.contains('FROM rtm_order_lines WHERE "orderId"::text = @id GROUP BY')) {
      return [
        {'itemId': 'i1', 'held': 3.0},
      ];
    }
    if (sql.contains('LEFT JOIN employees e ON e.id = o."srId"')) {
      final order = [
        for (final (s, p) in writes)
          if (s.contains('INSERT INTO rtm_orders') || s.contains('UPDATE rtm_orders')) p,
      ].last;
      return [
        {
          'id': params['id'],
          'number': order['number'] ?? 'RO-1104261200005',
          'orderDate': DateTime.utc(2026, 12, 13),
          'createdAt': DateTime.utc(2026, 12, 13, 11, 22),
          'status': 'PENDING',
          'subtotal': order['subtotal'],
          'discount': order['discount'],
          'total': order['total'],
          'remarks': order['remarks'],
          'sr': 'Md. Abdul Momin',
          'delivered': false,
          'collected': written('INSERT INTO rtm_collections').fold<double>(0, (t, c) => t + (c['amount'] as double)),
        },
      ];
    }
    if (sql.contains('FROM rtm_order_lines l JOIN items i')) {
      const names = {'i1': ('Bonruti', null), 'i2': ('Peawal Mishti Badam', null)};
      final lastDelete = writes.lastIndexWhere((w) => w.$1.contains('DELETE FROM rtm_order_lines'));
      return [
        for (final (s, p) in writes.skip(lastDelete + 1))
          if (s.contains('rtm_order_lines')) {'itemId': p['item'], 'name': names[p['item']]!.$1, 'uom': 'Pcs', 'imageUrl': null, 'qty': p['qty'], 'rate': p['rate'], 'amount': p['amount'], 'discount': p['discount'], 'isFree': p['free']},
      ];
    }
    if (sql.contains('FROM rtm_stock_entries')) {
      return [
        for (final MapEntry(:key, :value) in stock.entries) {'itemId': key, 'qty': value},
      ];
    }
    if (sql.contains('GREATEST(0')) {
      return [
        for (final MapEntry(:key, :value) in held.entries) {'itemId': key, 'held': value},
      ];
    }
    if (sql.contains('GROUP BY o.id ORDER BY')) {
      return [
        {'orderDate': DateTime.utc(2026, 12, 10), 'number': 'RO-1104261200003', 'status': 'DELIVERED', 'qty': 6.0, 'rate': 10.0},
      ];
    }
    if (sql.contains('FROM rtm_visits')) {
      return checkedIn
          ? [
              {'kind': 'CHECK_IN'},
            ]
          : const [];
    }
    if (sql.contains('LEFT JOIN offices f')) {
      return [
        {'code': null, 'name': 'HO-Sales and Marketing'},
      ];
    }
    if (sql.contains('INSERT INTO document_sequences')) {
      writes.add((sql, params));
      return [
        {'lastNumber': lastNumber},
      ];
    }
    if (sql.contains('INSERT INTO rtm_orders')) {
      writes.add((sql, params));
      return [
        {'id': 'ord1'},
      ];
    }
    if (sql.contains('INSERT') || sql.contains('DELETE') || sql.contains('UPDATE')) writes.add((sql, params));
    return const [];
  }

  @override
  Future<T> inTransaction<T>(Future<T> Function(Query q) fn) => fn(query);

  List<Map<String, Object?>> written(String table) => [
    for (final (sql, p) in writes)
      if (sql.contains(table)) p,
  ];
}

OrderApi api(OrderDb db) => OrderApi(db, userId: 'u1', userName: 'Md. Abdul Momin', now: now);

/// 0.0003° of latitude ≈ 33 m.
const near = (lat: 24.8503, lng: 89.37, accuracy: 8.0);
const far = (lat: 24.852, lng: 89.37, accuracy: 8.0);

void main() {
  group('offer math (the ERP rules)', () {
    test('product discount: % of TP or Tk per unit, up to Max Qty', () {
      const pct = OfferLine(itemId: 'i', discountBy: 'PERCENT', discountValue: 10, freeItemId: 'i', maxQty: 5);
      expect(productDiscount(pct, 12, 10), 5);
      expect(productDiscount(pct, 3, 10), 3);
      const amt = OfferLine(itemId: 'i', discountBy: 'AMOUNT', discountValue: 20, freeItemId: 'i');
      expect(productDiscount(amt, 2, 10), 20, reason: 'never more than the line');
    });

    test('free goods: every Buy Qty gives Free Qty, up to Max Qty', () {
      const line = OfferLine(itemId: 'i', discountBy: 'PERCENT', discountValue: 0, freeItemId: 'i', buyQty: 10, freeQty: 1, maxQty: 2);
      expect(freeUnits(line, 9), 0);
      expect(freeUnits(line, 20), 2);
      expect(freeUnits(line, 50), 2);
    });

    test('special discount only inside From–To', () {
      const s = ActiveOffer(id: 's', kind: 'SPECIAL', name: 'S', minAmount: 100, maxAmount: 500, discountValue: 2);
      expect(specialDiscount(s, 99), 0);
      expect(specialDiscount(s, 273.4), 5.47);
      expect(specialDiscount(s, 501), 0);
    });

    test('office serial codes', () {
      expect(officeSerialCode('HO-Sales and Marketing'), '1104');
      expect(officeSerialCode('BSCIC Factory'), '1103');
      expect(officeSerialCode('MBB'), '1101');
      expect(officeSerialCode('Nalka'), '1102');
      expect(officeSerialCode('2201'), '2201');
      expect(officeSerialCode(null), '1100');
    });

    test('item pictures need the ERP site for paths', () {
      ItemImages.base = null;
      expect(ItemImages.url('/menu-images/a.jpg'), isNull);
      expect(ItemImages.url('https://cdn.x/a.jpg'), 'https://cdn.x/a.jpg');
      ItemImages.base = 'https://erp.example.com/';
      expect(ItemImages.url('/menu-images/a.jpg'), 'https://erp.example.com/menu-images/a.jpg');
      ItemImages.base = null;
    });
  });

  test("the form: today's priced items, offers, stock and Min", () async {
    final form = await api(OrderDb()).form('o1');
    expect(form.outlet.area, 'Bogura Sadar, Colony, Niscintopur');
    expect(form.items.map((i) => i.name), ['Bonruti', 'Peawal Mishti Badam'], reason: 'no TP, not sold');
    final bonruti = form.items.first;
    expect((bonruti.category, bonruti.subCategory, bonruti.stock, bonruti.available), ('Bakery', 'Bread', 100.0, null));
    expect(bonruti.offer, 'Bonruti 10%: 10% (up to 5)');
    final badam = form.items.last;
    expect((badam.category, badam.minQty, badam.offer), ('Nuts', 10.0, 'Badam 10+1: buy 10 get 1 free'));
    expect(form.specials.map((s) => s.id), ['s1', 's3'], reason: 's2 is for listed outlets only');
    expect(form.offers.firstWhere((o) => o.id == 's3').discountBy, 'AMOUNT');
  });

  test('pricing: item discount, free goods and the best automatic special', () async {
    final form = await api(OrderDb()).form('o1');
    final order = form.price({'i1': 12, 'i2': 20});
    expect(order.subtotal, 278.4);
    expect(order.itemDiscount, 5);
    expect((order.special?.id, order.specialDiscount, order.specialAuto), ('s1', 5.47, true));
    expect(order.discount, 10.47);
    expect(order.total, 267.93);
    expect(order.free.single.qty, 2);
    expect(order.free.single.name, 'Peawal Mishti Badam');

    final picked = form.price({'i1': 12, 'i2': 20}, specialOfferId: 's3');
    expect((picked.specialDiscount, picked.total), (20.0, 253.4));
    expect(() => form.price({'i1': 2}, specialOfferId: 's3'), throwsA(isA<OutletException>().having((e) => e.message, 'm', contains('is for orders of 50 to 1000'))));
    expect(() => form.price({}), throwsA(isA<OutletException>()));
  });

  test('an outlet that already ordered today cannot order again', () async {
    await expectLater(api(OrderDb(orderedToday: true)).form('o1'), throwsA(isA<OutletException>().having((e) => e.message, 'm', contains('already has order'))));
  });

  test('with Stock Check on only what the distributor can supply is offered', () async {
    final form = await api(OrderDb(features: {'stockCheckInSecondarySales': 'true'}, held: {'i2': 15})).form('o1');
    expect(form.stockChecked, isTrue);
    expect(form.items.map((i) => (i.name, i.available)), [('Bonruti', 100.0)]);
  });

  test('saving: RO number, order, lines with free goods, the visit, and No Order cleared', () async {
    final db = OrderDb(lastNumber: 7);
    final saved = await api(db).save('o1', {'i1': 12, 'i2': 20}, at: near, remarks: '  Deliver tomorrow ');
    expect(saved.number, 'RO-1104261200007');
    expect(saved.total, 267.93);
    expect(db.written('document_sequences').single, containsPair('type', 'RTM_ORDER_1104'));
    expect(db.written('document_sequences').single, containsPair('period', 202612));
    final order = db.written('INSERT INTO rtm_orders').single;
    expect(order, allOf(containsPair('subtotal', 278.4), containsPair('discount', 10.47), containsPair('offer', 's1'), containsPair('sr', 'e1'), containsPair('distributor', 'd1'), containsPair('remarks', 'Deliver tomorrow')));
    final lines = db.written('rtm_order_lines');
    expect(lines.map((l) => (l['item'], l['qty'], l['rate'], l['discount'], l['free'])), [('i1', 12.0, 10.0, 5.0, false), ('i2', 20.0, 7.92, 0.0, false), ('i2', 2.0, 0.0, 0.0, true)]);
    expect(db.written('DELETE FROM rtm_no_orders'), hasLength(1));
    expect(db.written('rtm_visits').single, containsPair('distance', 33));
  });

  test('saving is refused away from the outlet, beyond the stock, or outside the field day', () async {
    final away = OrderDb();
    await expectLater(api(away).save('o1', {'i1': 1}, at: far), throwsA(isA<OutletException>().having((e) => e.message, 'm', contains('Go within 50 m'))));
    expect(away.writes, isEmpty);

    await expectLater(
      api(OrderDb(features: {'stockCheckInSecondarySales': 'true'}, held: {'i2': 10})).save('o1', {'i2': 10}, at: near),
      throwsA(isA<OutletException>().having((e) => e.message, 'm', 'Peawal Mishti Badam: the distributor can supply only 5 (stock less open orders of the last 6 days).')),
    );
    await expectLater(api(OrderDb(features: {'activeFieldDayRequiredForOrder': 'true'})).form('o1'), throwsA(isA<OutletException>().having((e) => e.message, 'm', contains('Give Day In on My Field Day'))));
    expect((await api(OrderDb(features: {'activeFieldDayRequiredForOrder': 'true'}, checkedIn: true)).form('o1')).outlet.id, 'o1');
    await expectLater(api(OrderDb(features: {'activeFieldDayRequiredForOrder': 'true'})).save('o1', {'i1': 1}, at: near), throwsA(isA<OutletException>().having((e) => e.message, 'm', contains('Give Day In on My Field Day'))));
    expect((await api(OrderDb(features: {'activeFieldDayRequiredForOrder': 'true'}, checkedIn: true)).save('o1', {'i1': 1}, at: near)).number, 'RO-1104261200001');
  });

  testWidgets('Create Order: add items, Net Pay, review and place the order at the outlet', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final db = OrderDb();
    final auth = AuthService(db, ApiClient())..user = AppUser(id: 'u1', name: 'Md. Abdul Momin', phone: '01700000000', role: 'SR', initials: 'AM');
    OrderOutcome? outcome;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => outcome = await Navigator.of(context).push<OrderOutcome>(
              MaterialPageRoute(
                builder: (_) => CreateOrderScreen(auth: auth, outletId: 'o1', at: near, now: now, locator: () async => near),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Mariner group'), findsWidgets);
    expect(find.text('At outlet'), findsOneWidget);
    expect(find.text('MRP 14.50 • TP 10.00'), findsOneWidget);
    expect(find.text('Net Pay ৳ 0.00'), findsOneWidget);

    // Bonruti +1: 10 Tk, 10% off = 1 Tk; under 100 Tk so no special.
    await tester.tap(find.byTooltip('More').first);
    await tester.pump();
    expect(find.text('Total: 10.00'), findsOneWidget);
    expect(find.text('Net Pay ৳ 9.00'), findsOneWidget);

    // Badam 20: 158.40 and 2 free; subtotal 168.40 − 1 − 2% of 167.40 (3.35) = 164.05.
    await tester.enterText(find.byKey(const ValueKey('qty-i2')), '20');
    await tester.pump();
    expect(find.text('Net Pay ৳ 164.05'), findsOneWidget);
    expect(find.textContaining('2 items, and 21 quantities'), findsOneWidget);

    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Order Review'), findsOneWidget);
    expect(find.text('2 items and 21 quantities'), findsOneWidget);
    expect(find.text('ORDER TRANSACTION'), findsOneWidget);
    expect(find.text('Invoice discount: Winter 2% (auto)'), findsOneWidget);
    expect(find.text('৳ 164.05'), findsOneWidget, reason: 'Net Payable');

    // The outlet owes nothing: Collection cannot be edited.
    await tester.tap(find.text('Edit'));
    await tester.pump();
    expect(find.textContaining('owes nothing'), findsOneWidget);

    // A short tap only says to keep holding; nothing is saved.
    await tester.tap(find.text('Tap & hold'));
    await tester.pumpAndSettle();
    expect(find.text('Keep holding the button until it fills.'), findsOneWidget);
    expect(db.written('INSERT INTO rtm_orders'), isEmpty);

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    final hold = await tester.startGesture(tester.getCenter(find.byType(HoldToConfirm)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1300));
    await hold.up();
    await tester.pumpAndSettle();
    expect(find.text('Retail Order Summary'), findsOneWidget);
    expect(find.text('successful'), findsOneWidget);
    expect(find.text('Invoice Code : RO-1104261200001'), findsOneWidget);
    expect(find.text('Dec 13, 2026 | 5:22 PM'), findsOneWidget);
    expect(find.text('Ordered'), findsOneWidget);
    expect(find.text('Net Payable Amount'), findsOneWidget);

    await tester.tap(find.text('Back to home'));
    await tester.pumpAndSettle();
    expect(outcome?.message, 'Order RO-1104261200001 placed: ৳ 164.05.');
    expect(db.written('rtm_order_lines'), hasLength(3));
  });

  test('a collection is taken with the order, at most what the outlet owes', () async {
    final db = OrderDb(ledger: 500, lastNumber: 3);
    final saved = await api(db).save('o1', {'i1': 12, 'i2': 20}, at: near, collection: const CollectionInput(amount: 200));
    final c = db.written('INSERT INTO rtm_collections').single;
    expect(c, allOf(containsPair('number', 'RC-1104261200003'), containsPair('amount', 200.0), containsPair('method', 'CASH'), containsPair('sr', 'e1'), containsPair('outlet', 'o1')));
    expect(db.written('document_sequences').last, containsPair('type', 'RTM_COLLECTION_1104'));
    expect((saved.collected, saved.ledger, saved.itemDiscount, saved.invoiceDiscount), (200.0, 500.0, 5.0, 5.47));

    await expectLater(api(OrderDb(ledger: 500)).save('o1', {'i1': 1}, at: near, collection: const CollectionInput(amount: 600)), throwsA(isA<OutletException>().having((e) => e.message, 'm', contains('owes 500 Tk; collect at most that'))));
    await expectLater(api(OrderDb()).save('o1', {'i1': 1}, at: near, collection: const CollectionInput(amount: 10)), throwsA(isA<OutletException>().having((e) => e.message, 'm', contains('owes nothing'))));
    final bkash = OrderDb(ledger: 500);
    await expectLater(
      api(bkash).save(
        'o1',
        {'i1': 1},
        at: near,
        collection: const CollectionInput(amount: 10, method: 'MFS'),
      ),
      throwsA(isA<OutletException>().having((e) => e.message, 'm', contains('need a reference'))),
    );
    expect(bkash.writes, isEmpty);
  });

  test("Edit Order: today's pending order is changed in place, keeping its number", () async {
    final form = await api(OrderDb()).form('o1', orderId: 'ord7');
    expect((form.editing?.number, form.editing?.remarks), ('RO-1104261200005', 'Old note'));
    expect(form.editing?.quantities, {'i1': 3.0});

    final db = OrderDb();
    final saved = await api(db).save('o1', {'i1': 5}, at: near, orderId: 'ord7', remarks: 'Two more');
    expect(saved.number, 'RO-1104261200005');
    expect(db.written('document_sequences'), isEmpty, reason: 'no new number');
    expect(db.written('INSERT INTO rtm_orders'), isEmpty);
    expect(db.written('UPDATE rtm_orders').single, allOf(containsPair('id', 'ord7'), containsPair('subtotal', 50.0), containsPair('discount', 5.0), containsPair('total', 45.0), containsPair('remarks', 'Two more')));
    expect(db.written('DELETE FROM rtm_order_lines').single, containsPair('id', 'ord7'));
    expect(db.written('rtm_visits').single, containsPair('remarks', 'Retail order changed'));
    expect(saved.bought.single.qty, 5);

    await expectLater(api(OrderDb(delivered: true)).form('o1', orderId: 'ord7'), throwsA(isA<OutletException>().having((e) => e.message, 'm', contains('partly delivered'))));
    await expectLater(api(OrderDb()).save('o1', {'i1': 5}, at: far, orderId: 'ord7'), throwsA(isA<OutletException>().having((e) => e.message, 'm', contains('Go within 50 m'))));
  });

  test('the order PDF and share text', () async {
    final db = OrderDb();
    final saved = await api(db).save('o1', {'i1': 12, 'i2': 20}, at: near);
    final pdf = await orderPdf(saved);
    expect(String.fromCharCodes(pdf.take(4)), '%PDF');
    final text = orderText(saved);
    expect(text, contains('Retail Order RO-1104261200001'));
    expect(text, contains('1. Bonruti: 12 Pcs × 10.00 = 120.00'));
    expect(text, contains('Free: Peawal Mishti Badam 2 Pcs'));
    expect(text, contains('Net Payable: ৳ 267.93'));
    expect(orderStamp(DateTime.utc(2026, 12, 13, 11, 22)), 'Dec 13, 2026 | 5:22 PM');
    expect(orderStamp(DateTime.utc(2026, 12, 13, 18, 5)), 'Dec 14, 2026 | 12:05 AM');
  });
}
