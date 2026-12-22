import 'package:bridge_one/core/theme.dart';
import 'package:bridge_one/sales/delivery_api.dart';
import 'package:bridge_one/sales/delivery_form_screen.dart';
import 'package:bridge_one/sales/order_api.dart';
import 'package:bridge_one/sales/quotation_api.dart' show QuotationItem, QuotationMasters, QuotationTerm;
import 'package:bridge_one/sales/quotation_form_screen.dart' show SalesTapField;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';
import 'quotation_test.dart' show FakeCustomers, scopeWith, settle, tap;

const item = QuotationItem(id: 'i1', code: 'FG1', name: 'Chanachur 22gm (24x12)', uom: 'PCS', salesRate: 10, vatPercent: 0);
const shop = OrderCustomer(id: 'c1', code: 'C1', name: 'Fashion World', phone: '01711111111', creditDays: 0, territory: 'Ghatail', addresses: [(id: 'a1', label: 'Main', address: 'Ghatail Bazar', isDefault: true)]);
const truck = DeliveryVehicle(id: 'v1', number: 'Dhaka Metro Da-12-0407', size: '3 Ton', name: 'Tata', driverName: 'Rabbi', driverContact: '01722222222', securityCode: 'S-9');

class FakeDeliveries extends SalesDeliveryApi {
  FakeDeliveries() : super(FakeDb(), userId: 'u1', now: DateTime(2026, 12, 21));
  final created = <DeliveryInput>[];

  @override
  Future<DeliveryMasters> masters(SalesScope scope) async => const DeliveryMasters(
        base: QuotationMasters(items: [item], categories: [], subCategories: [], itemTypes: [], terms: <QuotationTerm>[]),
        priceLists: [(id: 'p1', name: 'Dealer Price', isDefault: true)],
        territories: [(id: 't1', name: 'Ghatail')],
        salesPersons: [],
        warehouses: [(id: 'w1', name: 'Main Store', officeId: 'o1')],
        terms: [],
        vehicles: [truck],
        drivers: [(id: 'e1', name: 'Karim Driver', mobile: '01733333333', code: 'EMP-1')],
      );
  @override
  Future<List<OrderCustomer>> customers(SalesScope scope, {String search = '', String? territoryId}) async => const [shop];
  @override
  Future<OrderCustomer?> customer(SalesScope scope, String id) async => const OrderCustomer(id: 'new', code: 'CUST-00009', name: 'New Shop', phone: '01800000000', creditDays: 0, addresses: []);
  @override
  Future<CustomerCredit> credit(SalesScope scope, String customerId) async => const CustomerCredit(creditLimit: 50000, outstanding: 1200, overdue: 0, openOrders: 0, available: 48800);
  @override
  Future<Map<String, ResolvedPrice>> rates(SalesScope scope, {required String officeId, required String customerId, String? priceListId, required List<String> itemIds}) async => const {};
  @override
  Future<double?> stock(SalesScope scope, String warehouseId, String itemId) async => 100;
  @override
  Future<PreparedDelivery> preview(SalesScope scope, DeliveryInput input) async => PreparedDelivery(
        customerId: input.customerId ?? 'c1',
        priceIncludesVat: input.priceIncludesVat,
        lines: [for (final l in input.lines) PreparedDeliveryLine(itemId: l.itemId, code: 'FG1', name: item.name, uom: 'PCS', qty: l.qty, unitPrice: l.unitPrice)],
        totals: orderTotals(input.lines, priceIncludesVat: input.priceIncludesVat),
      );
  @override
  Future<({String id, String number, String challanNo})> create(SalesScope scope, DeliveryInput input) async {
    created.add(input);
    return (id: 'd1', number: 'SD-1', challanNo: input.challanNo.isEmpty ? 'CH-1' : input.challanNo);
  }
}


Future<void> open(WidgetTester t, FakeDeliveries api, {FakeCustomers? customers}) async {
  t.view.physicalSize = const Size(400, 850);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(theme: buildTheme(), home: DeliveryFormScreen(api: api, scope: scopeWith(), customers: customers ?? FakeCustomers())));
  await settle(t);
}

void main() {
  testWidgets('the person icon adds a customer; tiles show its credit', (t) async {
    final c = FakeCustomers();
    await open(t, FakeDeliveries(), customers: c);
    expect(find.text('Create Sales Delivery'), findsOneWidget);
    expect(find.text('Vehicle'), findsNothing);
    await tap(t, find.byTooltip('Add Customer'));
    await t.enterText(find.byKey(const ValueKey('add-Partner Name')), 'New Shop');
    await t.enterText(find.byKey(const ValueKey('add-Mobile Number')), '01800000000');
    await t.pump();
    await tap(t, find.byKey(const Key('add-customer-save')));
    expect(c.saved.single.officeId, 'o1');
    expect(t.widget<SalesTapField>(find.byType(SalesTapField).first).value, 'CUST-00009 - New Shop (01800000000)');
    for (final s in ['Shipping', 'Vehicle', 'Terms', 'Options', 'Cr Lmt', 'CL', 'Item Total']) {
      expect(find.text(s), findsOneWidget, reason: s);
    }
    expect(find.text('50,000.00'), findsOneWidget);
    expect(find.text('48,800.00'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('no icon without Create on Customer Profile', (t) async {
    await open(t, FakeDeliveries(), customers: FakeCustomers(actions: {'view'}));
    expect(find.byTooltip('Add Customer'), findsNothing);
  });

  testWidgets('vehicle, driver, buyer, challan and time go on the saved delivery', (t) async {
    final api = FakeDeliveries();
    await open(t, api);
    await tap(t, find.byType(SalesTapField).first);
    await tap(t, find.textContaining('Fashion World').last);

    await tap(t, find.text('Vehicle'));
    await tap(t, find.ancestor(of: find.text('Select/Search Vehicle Number'), matching: find.byType(SalesTapField)));
    await tap(t, find.text('Dhaka Metro Da-12-0407'));
    // The vehicle's usual driver, contact and security code come with it.
    expect(find.text('3 Ton'), findsOneWidget);
    expect(t.widget<TextField>(find.byKey(const ValueKey('vehicle-Driver Name (External)'))).controller!.text, 'Rabbi');
    expect(t.widget<TextField>(find.byKey(const ValueKey('vehicle-Security Code'))).controller!.text, 'S-9');
    await tap(t, find.text('Select driver (employee)'));
    await tap(t, find.text('Karim Driver'));
    await t.enterText(find.byKey(const ValueKey('vehicle-Transporter')), 'Sundarban');
    await tap(t, find.byTooltip('Close'));
    expect(find.text('Dhaka Metro Da-12-0407 · Karim Driver'), findsOneWidget);

    await tap(t, find.text('Shipping'));
    await t.enterText(find.byKey(const ValueKey('ship-Name')), 'Rahim');
    await t.enterText(find.byKey(const ValueKey('ship-Mobile')), '01744444444');
    await tap(t, find.byTooltip('Close'));

    await tap(t, find.text('Options'));
    await t.enterText(find.byKey(const ValueKey('opt-Challan')), 'CH-777');
    await tap(t, find.byTooltip('Close'));

    await tap(t, find.text('Next'));
    await tap(t, find.byTooltip('Add item'));
    await tap(t, find.descendant(of: find.byType(Dialog), matching: find.byType(SalesTapField)).first);
    await tap(t, find.textContaining('Chanachur').last);
    await t.enterText(find.ancestor(of: find.textContaining('Quantity').last, matching: find.byType(TextField)), '3');
    await tap(t, find.text('Add Item').last);
    await tap(t, find.text('Review delivery'));
    await t.dragUntilVisible(find.textContaining('Vehicle: Dhaka'), find.byType(ListView).first, const Offset(0, -300));
    expect(find.textContaining('Vehicle: Dhaka Metro Da-12-0407 · Karim Driver'), findsOneWidget);
    expect(find.textContaining('Challan: CH-777'), findsOneWidget);
    await tap(t, find.text('Save delivery'));

    final input = api.created.single;
    final tr = input.transport;
    expect((tr.vehicleId, tr.vehicleNo, tr.driverEmployeeId, tr.driverName, tr.driverPhone, tr.securityCode, tr.transporterName), ('v1', 'Dhaka Metro Da-12-0407', 'e1', 'Rabbi', '01722222222', 'S-9', 'Sundarban'));
    expect((tr.vehicleSize, tr.vehicleName), ('', ''));
    expect((input.buyerName, input.buyerMobile, input.challanNo, input.customerId), ('Rahim', '01744444444', 'CH-777', 'c1'));
    expect(input.lines.single.qty, 3);
    expect(t.takeException(), isNull);
  });

  test('the ERP checks on the new fields', () {
    DeliveryInput with_({String? time, String mobile = '', String driverPhone = '', String challan = ''}) => DeliveryInput(
          officeId: 'o1',
          warehouseId: 'w1',
          customerId: 'c1',
          deliveryDate: DateTime(2026, 12, 21),
          lines: const [OrderLineInput(itemId: 'i1', qty: 2, unitPrice: 10)],
          deliveryTime: time,
          buyerMobile: mobile,
          challanNo: challan,
          transport: DeliveryTransport(driverPhone: driverPhone),
        );
    expect(SalesDeliveryApi.validate(with_(time: '09:30', mobile: '+880 1711-111111')), isNull);
    expect(SalesDeliveryApi.validate(with_(time: '25:00')), 'Use a time like 09:30.');
    expect(SalesDeliveryApi.validate(with_(mobile: 'abc')), 'Enter a valid mobile no.');
    expect(SalesDeliveryApi.validate(with_(driverPhone: '12')), 'Enter a valid driver mobile.');
    expect(SalesDeliveryApi.validate(with_(challan: 'C' * 31)), 'Challan no must be at most 30 characters.');
    expect(with_(time: '08:05').withPaid(5).deliveryTime, '08:05');
  });

  test('preview: a used challan, a vehicle of another unit and a driver who is not an employee are refused', () async {
    Future<String?> run({bool challanUsed = false, bool vehicle = true, bool driver = true}) async {
      final db = FakeDb((sql, p) {
        if (sql.contains('FROM warehouses')) return [{'office': 'o1'}];
        if (sql.contains('FROM items')) return [{'id': 'i1', 'code': 'FG1', 'name': 'Soap', 'uom': 'PCS', 'altUom': null, 'factor': null, 'isActive': true}];
        if (sql.contains('FROM customers')) return [{'isActive': true, 'address': 'Ghatail'}];
        if (sql.contains('"challanNo" = @challan')) return challanUsed ? [{'?column?': 1}] : [];
        if (sql.contains('FROM vehicles')) return vehicle ? [{'number': 'Dhaka Metro Da-12-0407'}] : [];
        if (sql.contains('FROM employees')) return driver ? [{'?column?': 1}] : [];
        return [];
      });
      final api = SalesDeliveryApi(db, userId: 'u1', query: db.query, now: DateTime(2026, 12, 21));
      try {
        final p = await api.preview(
          scopeWith(),
          DeliveryInput(
            officeId: 'o1',
            warehouseId: 'w1',
            customerId: 'c1',
            deliveryDate: DateTime(2026, 12, 21),
            challanNo: 'CH-777',
            lines: const [OrderLineInput(itemId: 'i1', qty: 2, unitPrice: 10)],
            transport: const DeliveryTransport(vehicleId: 'v1', vehicleNo: 'typed', driverEmployeeId: 'e1'),
          ),
        );
        return 'ok ${p.vehicleNo}';
      } on SalesException catch (e) {
        return e.message;
      }
    }

    expect(await run(), 'ok Dhaka Metro Da-12-0407');
    expect(await run(challanUsed: true), 'Challan no CH-777 is already used.');
    expect(await run(vehicle: false), "Vehicle does not belong to the office's business unit.");
    expect(await run(driver: false), 'Driver must be an active employee of this business unit.');
  });
}
