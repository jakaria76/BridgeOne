import 'package:bridge_one/core/place.dart';
import 'package:bridge_one/core/theme.dart';
import 'package:bridge_one/customers/customer_api.dart';
import 'package:bridge_one/customers/customer_form_screen.dart';
import 'package:bridge_one/customers/customer_screen.dart';
import 'package:bridge_one/sales/quotation_form_screen.dart' show SalesTapField;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

const options = CustomerFormOptions(
  offices: [(id: 'o1', name: 'Head Office'), (id: 'o2', name: 'Dhaka Depot')],
  groups: [
    (id: 'g1', name: 'Distributor', parentId: null, territoryId: null),
    (id: 'g2', name: 'Corporate', parentId: null, territoryId: null),
    (id: 's1', name: 'Mirpur', parentId: 'g1', territoryId: 't1'),
    (id: 's2', name: 'Uttara', parentId: 'g1', territoryId: 't2'),
  ],
  otherGroups: [],
  territories: [
    (id: 't1', name: 'Mirpur', levels: [(layerId: 'l1', name: 'Bangladesh'), (layerId: 'l2', name: 'Dhaka')], chain: ['n1', 'nd', 'nb']),
    (id: 't2', name: 'Uttara', levels: [(layerId: 'l1', name: 'Bangladesh'), (layerId: 'l2', name: 'Dhaka')], chain: ['n2', 'nd', 'nb']),
  ],
  basePoints: [
    (id: 'b1', name: 'Mirpur-10', code: 'M10', territoryId: 't1', chain: ['p1', 'n1', 'nd', 'nb']),
    (id: 'b2', name: 'Sector 7', code: 'U7', territoryId: 't2', chain: ['p2', 'n2', 'nd', 'nb']),
  ],
  layers: [(id: 'l1', name: 'National'), (id: 'l2', name: 'Division')],
  salesPersons: [
    (id: 'r1', name: 'Rahim', code: 'SP1', designation: 'SR', chain: ['n1', 'nd', 'nb']),
    (id: 'r2', name: 'Karim', code: 'SP2', designation: 'SR', chain: ['n2', 'nd', 'nb']),
  ],
  priceLists: [(id: 'p1', name: 'Trade Price')],
  taxBrackets: [],
  districts: [(id: 1, name: 'Dhaka')],
  thanas: [(id: 'th1', name: 'Pallabi', districtId: 1)],
  sections: [],
);

SalesScope scopeWith([Set<String>? actions]) => SalesScope(unit: const (id: 'b1', name: 'U'), offices: const [], officeAccess: null, area: null, actions: actions);

CustomerRow row(int n, {bool active = true}) => CustomerRow(id: 'c$n', code: 'CUST-0000$n', name: 'Shop $n', office: 'Head Office', subGroup: 'Mirpur', mobile: '0170000000$n', isActive: active, createdAt: DateTime(2026, 12, 5));

class FakeCustomers extends CustomerApi {
  FakeCustomers({this.actions}) : super(FakeDb(), userId: 'u1');
  final Set<String>? actions;
  List<CustomerRow> rows = [row(1), row(2, active: false)];
  final saved = <CustomerInput>[];
  final switched = <(String, bool)>[];
  String? refuse;

  @override
  Future<SalesScope> scope() async => scopeWith(actions);
  @override
  Future<List<CustomerRow>> list(SalesScope scope, {String search = '', bool? active, String? groupId}) async =>
      [for (final r in rows) if (r.name.contains(search) && (active == null || r.isActive == active)) r];
  @override
  Future<CustomerFormOptions> options(SalesScope scope) async => _options;
  @override
  Future<CustomerInput?> get(SalesScope scope, String id) async => CustomerInput(
        id: id,
        officeId: 'o1',
        name: 'Shop 1',
        code: 'CUST-00001',
        billingName: 'Shop One Ltd',
        mobile: '01700000001',
        groupId: 'g1',
        subGroupId: 's1',
        territoryId: 't1',
        shipping: const [ShippingAddress(id: 'a1', outlet: 'Main', address: 'Road 1')],
      );
  @override
  Future<void> setActive(SalesScope scope, String id, bool active) async {
    switched.add((id, active));
    rows = [for (final r in rows) r.id == id ? row(int.parse(id.substring(1)), active: active) : r];
  }

  @override
  Future<({String id, String code})> save(SalesScope scope, CustomerInput d) async {
    saved.add(d);
    if (refuse != null) throw SalesException(refuse!);
    return (id: 'new', code: 'CUST-00087');
  }
}

const _options = options;

Future<void> show(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(400, 3200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: home));
  await settle(tester);
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> press(WidgetTester tester, Finder f) async {
  await tester.tap(f);
  await settle(tester);
}

SalesTapField drop(WidgetTester tester, String label) => tester.widget(find.descendant(of: find.byKey(ValueKey('pick-$label')), matching: find.byType(SalesTapField)));

Future<void> choose(WidgetTester tester, String label, String value) async {
  await press(tester, find.byKey(ValueKey('pick-$label')));
  await press(tester, find.text(value).last);
}

void main() {
  CustomerInput input({String? id, String name = 'Shop', String mobile = '017', String code = '', String email = '', String days = '', String limit = '', String? group, String? sub, List<ShippingAddress> shipping = const []}) =>
      CustomerInput(id: id, officeId: 'o1', name: name, billingName: name, mobile: mobile, code: code, email: email, creditDays: days, creditLimit: limit, groupId: group, subGroupId: sub, shipping: shipping);

  test('the ERP\'s rules', () {
    String? v(CustomerInput d) => CustomerApi.validate(d);
    expect(v(input()), isNull);
    expect(v(CustomerInput(name: 'A', billingName: 'A', mobile: '1')), 'Select an office.');
    expect(v(input(name: ' ')), 'Partner name is required.');
    expect(v(input(mobile: '')), contains('Mobile Number or a Billing Contact'));
    expect(v(input(email: 'x@y')), contains('valid email'));
    expect(v(input(days: '3651')), contains('3650'));
    expect(v(input(limit: '10.555')), contains('Credit limit'));
    expect(v(input(sub: 's1')), contains('partner group first'));
    expect(v(input(shipping: const [ShippingAddress(address: ' ')])), 'Shipping row 1: address is required.');
  });

  group('save', () {
    List<Map<String, dynamic>> answer(String sql, Map<String, Object?> p) {
      if (sql.contains('FROM offices')) return [{'unit': 'b1'}];
      if (sql.contains('INSERT INTO document_sequences')) return [{'lastNumber': 87}];
      if (sql.contains('INSERT INTO customers')) return [{'id': 'new'}];
      if (sql.contains('SELECT code FROM customers')) return [{'code': 'OLD-1'}];
      if (sql.contains('UPDATE customer_addresses SET label')) return [{'id': 'a1'}];
      return [];
    }

    test('a blank code takes the next CUST number', () async {
      final db = FakeDb(answer);
      final r = await CustomerApi(db, userId: 'u1').save(scopeWith(), input(shipping: const [ShippingAddress(address: 'Road 1')]));
      expect(r, (id: 'new', code: 'CUST-00087'));
      expect(db.queries.where((q) => q.contains('INSERT INTO customer_addresses')), hasLength(1));
    });

    test('editing keeps the code and updates the kept address in place', () async {
      final db = FakeDb(answer);
      final r = await CustomerApi(db, userId: 'u1').save(scopeWith(), input(id: 'c1', shipping: const [ShippingAddress(id: 'a1', address: 'Road 1')]));
      expect(r.code, 'OLD-1');
      expect(db.queries.any((q) => q.contains('INSERT INTO')), isFalse);
      expect(db.queries.any((q) => q.contains('UPDATE customer_addresses SET label')), isTrue);
    });

    test('a used code is refused', () async {
      final db = FakeDb((sql, p) => sql.contains('AND code = @code') ? [{'hit': 1}] : answer(sql, p));
      await expectLater(CustomerApi(db, userId: 'u1').save(scopeWith(), input(code: 'X')), throwsA(isA<SalesException>().having((e) => e.message, 'message', contains('already used'))));
      expect(db.queries.any((q) => q.contains('INSERT INTO customers')), isFalse);
    });

    test('nothing is written without the permission', () async {
      final db = FakeDb(answer);
      final api = CustomerApi(db, userId: 'u1');
      await expectLater(api.save(scopeWith({'view'}), input()), throwsA(isA<SalesException>()));
      await expectLater(api.save(scopeWith({'view', 'create'}), input(id: 'c1')), throwsA(isA<SalesException>()));
      await expectLater(api.setActive(scopeWith({'view'}), 'c1', false), throwsA(isA<SalesException>()));
      expect(db.queries, isEmpty);
    });
  });

  testWidgets('the list searches, calls and switches a customer off after asking', (tester) async {
    final api = FakeCustomers();
    final called = <String>[];
    await show(tester, CustomerListScreen(api: api, dial: (p) async => called.add(p)));
    expect(find.text('2 customers · 1 active'), findsOneWidget);
    await press(tester, find.byKey(const Key('call-CUST-00001')));
    expect(called, ['01700000001']);
    await press(tester, find.byKey(const Key('active-CUST-00001')));
    expect(api.switched, isEmpty);
    await press(tester, find.widgetWithText(FilledButton, 'Make inactive'));
    expect(api.switched, [('c1', false)]);
    expect(find.text('2 customers · 0 active'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('customer-search')), 'Shop 2');
    await settle(tester);
    expect(find.text('Shop 1'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('view only: no add button, no switch, no Save', (tester) async {
    await show(tester, CustomerListScreen(api: FakeCustomers(actions: {'view'})));
    expect(find.text('Customer'), findsNothing);
    expect(tester.widget<Switch>(find.byKey(const Key('active-CUST-00001'))).onChanged, isNull);
    await press(tester, find.byKey(const Key('customer-CUST-00001')));
    expect(find.text('Customer Details'), findsOneWidget);
    expect(find.byKey(const Key('customer-save')), findsNothing);
  });

  testWidgets('creating a customer with sales setup, GPS and an address', (tester) async {
    final api = FakeCustomers();
    await show(tester, CustomerFormScreen(api: api, scope: scopeWith(), gps: () async => '23.781060,90.401349'));
    expect(drop(tester, 'Partner Group').onTap, isNull, reason: 'the office comes first');
    await press(tester, find.byKey(const Key('customer-save')));
    expect(find.text('Select an office.'), findsOneWidget);
    await choose(tester, 'Office', 'Head Office');
    await tester.enterText(find.byKey(const ValueKey('field-Partner Name')), 'New Shop');
    expect(find.text('New Shop'), findsNWidgets(2), reason: 'the billing name follows');
    await tester.enterText(find.byKey(const ValueKey('field-Mobile Number')), '01711');

    expect(drop(tester, 'Sub Group').onTap, isNull);
    await choose(tester, 'Partner Group', 'Distributor');
    await choose(tester, 'Sub Group', 'Mirpur');
    expect(find.text('Bangladesh › Dhaka › Mirpur'), findsOneWidget);
    await press(tester, find.byKey(const ValueKey('pick-Default Sales Representative')));
    expect(find.text('Karim (SP2)'), findsNothing, reason: 'only the reps of the territory');
    await press(tester, find.text('Rahim (SP1)'));

    await press(tester, find.byKey(const Key('shipping-add')));
    await press(tester, find.byKey(const Key('ship-done')));
    expect(find.text('Enter the address.'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('ship-Address')), 'Road 7');
    await press(tester, find.byKey(const Key('ship-locate')));
    await press(tester, find.byKey(const Key('ship-done')));
    expect(find.text('23.781060,90.401349'), findsOneWidget);

    await press(tester, find.byKey(const Key('customer-save')));
    final d = api.saved.single;
    expect((d.officeId, d.name, d.billingName, d.code), ('o1', 'New Shop', 'New Shop', ''));
    expect((d.groupId, d.subGroupId, d.territoryId, d.salesPersonId), ('g1', 's1', 't1', 'r1'));
    expect((d.shipping.single.address, d.shipping.single.gps), ('Road 7', '23.781060,90.401349'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a base sets its territory and groups; another group clears them', (tester) async {
    final api = FakeCustomers();
    await show(tester, CustomerFormScreen(api: api, scope: scopeWith()));
    await choose(tester, 'Office', 'Head Office');
    await choose(tester, 'Base', 'Sector 7');
    expect((drop(tester, 'Partner Group').value, drop(tester, 'Sub Group').value), ('Distributor', 'Uttara'));
    await choose(tester, 'Partner Group', 'Corporate');
    expect((drop(tester, 'Sub Group').value, drop(tester, 'Base').value), (null, null));
    expect(find.byKey(const Key('customer-territory')), findsNothing);
  });

  testWidgets('editing fills the form, keeps its address and shows a refusal', (tester) async {
    final api = FakeCustomers()..refuse = 'Partner code is already used.';
    await show(tester, CustomerFormScreen(api: api, scope: scopeWith(), id: 'c1'));
    expect(find.text('Edit Customer'), findsOneWidget);
    expect(find.text('Shop One Ltd'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('field-Partner Name')), 'Shop 1B');
    expect(find.text('Shop One Ltd'), findsOneWidget, reason: 'a set billing name stays');
    for (final s in ['Tax & Documents', 'Personal', 'Bank Information', 'Other Flags']) {
      await press(tester, find.byKey(ValueKey('section-$s')));
    }
    await press(tester, find.byKey(const Key('flag-isDistributor')));
    await press(tester, find.byKey(const Key('customer-save')));
    expect(find.text('Partner code is already used.'), findsOneWidget);
    expect((api.saved.single.id, api.saved.single.shipping.single.id, api.saved.single.flags['isDistributor']), ('c1', 'a1', true));
    await press(tester, find.byTooltip('Back').first);
    expect(find.text('Leave without saving?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no GPS: the reason is shown', (tester) async {
    await show(tester, CustomerFormScreen(api: FakeCustomers(), scope: scopeWith(), gps: () async => throw LocationException('Turn on location.')));
    await press(tester, find.byKey(const Key('shipping-add')));
    await press(tester, find.byKey(const Key('ship-locate')));
    expect(find.text('Turn on location.'), findsOneWidget);
    expect(find.text('No GPS yet'), findsOneWidget);
  });
}
