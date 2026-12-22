import 'package:bridge_one/core/theme.dart';
import 'package:bridge_one/sales/order_api.dart';
import 'package:bridge_one/sales/order_form_screen.dart';
import 'package:bridge_one/sales/quotation_api.dart' show QuotationItem, QuotationMasters, QuotationTerm;
import 'package:bridge_one/sales/quotation_form_screen.dart' show SalesTapField;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';
import 'quotation_test.dart' show FakeCustomers, scopeWith, settle, tap;

const item = QuotationItem(id: 'i1', code: 'FG1', name: 'Chanachur 22gm (24x12)', uom: 'PCS', salesRate: 10, vatPercent: 0);
const shop = OrderCustomer(id: 'c1', code: 'C1', name: 'Fashion World', phone: '01711111111', creditDays: 0, territory: 'Ghatail', addresses: [(id: 'a1', label: 'Main', address: 'Ghatail Bazar', isDefault: true)]);

class FakeOrders extends SalesOrderApi {
  FakeOrders({this.status = 'PENDING_APPROVAL'}) : super(FakeDb(), userId: 'u1', now: DateTime(2026, 12, 21));
  final String status;
  final updates = <(String, String, OrderInput)>[];
  final created = <OrderInput>[];
  final previews = <(OrderInput, String?)>[];
  final files = <(String, List<OrderFile>, List<String>)>[];

  @override
  Future<void> saveAttachments(SalesScope scope, String orderId, {List<OrderFile> add = const [], List<String> remove = const []}) async => files.add((orderId, [...add], [...remove]));

  @override
  Future<OrderMasters> masters(SalesScope scope) async => const OrderMasters(
        base: QuotationMasters(items: [item], categories: [], subCategories: [], itemTypes: [], terms: <QuotationTerm>[]),
        priceTypes: [(id: 'p1', name: 'Dealer Price')],
        territories: [(id: 't1', name: 'Ghatail')],
        salesPersons: [],
        terms: '1. Pay in 7 days',
        termChoices: [(text: 'Pay in 7 days', isDefault: true), (text: 'Goods once sold are not returned', isDefault: false)],
      );
  @override
  Future<CustomerCredit> credit(SalesScope scope, String customerId) async => const CustomerCredit(creditLimit: 0, outstanding: 0, overdue: 0, openOrders: 100000, available: -100000);
  @override
  Future<List<OrderCustomer>> customers(SalesScope scope, {String search = '', String? territoryId}) async => const [shop];
  @override
  Future<OrderCustomer?> customer(SalesScope scope, String id) async =>
      const OrderCustomer(id: 'new', code: 'CUST-00009', name: 'New Shop', phone: '01800000000', creditDays: 0, addresses: []);
  @override
  Future<OrderForEdit?> forEdit(SalesScope scope, String id) async => OrderForEdit(
        id: id,
        number: 'SO-MG261200048',
        status: status,
        version: 'v1',
        customer: shop,
        items: const [item],
        attachments: const [(id: 'f1', name: 'po.pdf', mimeType: 'application/pdf', size: 2048)],
        input: OrderInput(
          officeId: 'o1',
          customerId: 'c1',
          priceListId: 'p1',
          shipToAddressId: 'a1',
          paymentMethod: 'CASH',
          orderDate: DateTime(2026, 12, 5),
          expectedDeliveryDate: DateTime(2026, 12, 5),
          remarks: 'Urgent',
          contactPerson: 'Abdullah (01712345678)',
          terms: '1. Pay in 7 days\n2. Old custom term',
          discountAmount: 50,
          lines: const [OrderLineInput(itemId: 'i1', qty: 288, unitPrice: 10)],
        ),
      );
  @override
  Future<PreparedOrder> preview(SalesScope scope, OrderInput input, {String? orderId}) async {
    previews.add((input, orderId));
    return PreparedOrder(
      lines: [for (final l in input.lines) PreparedOrderLine(itemId: l.itemId, code: 'FG1', name: item.name, uom: 'PCS', qty: l.qty, unitPrice: l.unitPrice, discountPercent: l.discountPercent)],
      totals: orderTotals(input.lines, priceIncludesVat: input.priceIncludesVat),
      offerDiscounts: const [],
      invoiceDiscount: 0,
      holdReason: 'APPROVAL_PIPELINE',
    );
  }

  @override
  Future<void> update(SalesScope scope, String id, String version, OrderInput input) async => updates.add((id, version, input));
  @override
  Future<({String id, String number})> create(SalesScope scope, OrderInput input) async {
    created.add(input);
    return (id: 'n1', number: 'SO-1');
  }
}

final pdf = Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 1, 2, 3]);

Future<void> open(WidgetTester t, FakeOrders api, {String? editId, FakeCustomers? customers}) async {
  t.view.physicalSize = const Size(400, 850);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(theme: buildTheme(), home: OrderFormScreen(api: api, scope: scopeWith(), editId: editId, customers: customers ?? FakeCustomers(), pickFile: (_) async => (name: 'challan.pdf', bytes: pdf))));
  await settle(t);
}

void main() {
  testWidgets('a pending order opens with its values and saves as an edit', (t) async {
    final api = FakeOrders();
    await open(t, api, editId: 's1');
    expect(find.text('Edit Sales Order'), findsOneWidget);
    expect(find.textContaining('Fashion World'), findsWidgets);
    expect(find.text('Ghatail'), findsOneWidget);
    for (final s in ['Shipping', 'Terms', 'Options', 'Cr Lmt', 'CL', 'Item Total']) {
      expect(find.text(s), findsOneWidget, reason: s);
    }
    expect(find.text('-100,000.00'), findsOneWidget);
    expect(find.text('Order From Quotation'), findsNothing);
    expect(find.byTooltip('Add Customer'), findsOneWidget);

    await tap(t, find.text('Next'));
    expect(find.textContaining('Chanachur'), findsOneWidget);
    await tap(t, find.text('Review order'));
    expect(api.previews.last.$2, 's1');
    expect(find.text('Total Discount:'), findsOneWidget);
    expect(t.widget<TextField>(find.byKey(const ValueKey('review-Amount'))).controller!.text, '50');
    // A percent replaces the amount.
    await t.enterText(find.byKey(const ValueKey('review-%')), '10');
    await t.pump();
    expect(t.widget<TextField>(find.byKey(const ValueKey('review-Amount'))).controller!.text, '');
    await tap(t, find.text('Save order'));

    final (id, version, input) = api.updates.single;
    expect((id, version), ('s1', 'v1'));
    expect((input.customerId, input.shipToAddressId, input.remarks, input.priceListId), ('c1', 'a1', 'Urgent', 'p1'));
    expect(input.orderDate, DateTime(2026, 12, 5));
    expect(input.discountAmount, 288.0);
    expect(api.created, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('an order no longer pending cannot be edited', (t) async {
    await open(t, FakeOrders(status: 'APPROVED'), editId: 's1');
    expect(find.textContaining('no longer pending'), findsOneWidget);
  });

  testWidgets('a new order: the person icon adds the customer and selects it', (t) async {
    final c = FakeCustomers();
    await open(t, FakeOrders(), customers: c);
    expect(find.text('Create Sales Order'), findsOneWidget);
    expect(find.text('Shipping'), findsNothing);
    await tap(t, find.byTooltip('Add Customer'));
    await t.enterText(find.byKey(const ValueKey('add-Partner Name')), 'New Shop');
    await t.enterText(find.byKey(const ValueKey('add-Mobile Number')), '01800000000');
    await t.pump();
    await tap(t, find.byKey(const Key('add-customer-save')));
    expect(c.saved.single.officeId, 'o1');
    expect(t.widget<SalesTapField>(find.byType(SalesTapField).first).value, 'CUST-00009 - New Shop (01800000000)');
    expect(find.text('Shipping'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('no icon without Create on Customer Profile', (t) async {
    await open(t, FakeOrders(), customers: FakeCustomers(actions: {'view'}));
    expect(find.byTooltip('Add Customer'), findsNothing);
  });

  testWidgets('shipping, terms and options are kept on the edited order', (t) async {
    final api = FakeOrders();
    await open(t, api, editId: 's1');

    await tap(t, find.text('Shipping'));
    expect(find.text('Shipping Details'), findsOneWidget);
    expect(t.widget<TextField>(find.byKey(const ValueKey('ship-Shipping Contact Person'))).controller!.text, 'Abdullah');
    expect(t.widget<TextField>(find.byKey(const ValueKey('ship-Shipping Contact Mobile Number'))).controller!.text, '01712345678');
    expect(find.text('Ghatail Bazar'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('ship-Ref Project Outlet')), 'Tangail Fair');
    await tap(t, find.byTooltip('Change shipping address'));
    await tap(t, find.text('Type another address'));
    await t.enterText(find.byKey(const ValueKey('ship-Address')), 'College Mor, Ghatail');
    await tap(t, find.byTooltip('Close'));

    await tap(t, find.text('Terms'));
    expect(find.text('Select Terms'), findsOneWidget);
    expect(find.textContaining('Old custom term'), findsOneWidget);
    await tap(t, find.byKey(const ValueKey('term-0')));
    await tap(t, find.byKey(const ValueKey('term-1')));
    await tap(t, find.byTooltip('Close'));

    await tap(t, find.text('Options'));
    await t.enterText(find.byKey(const ValueKey('option-Customer PO/Ref.')), 'PO-77');
    await tap(t, find.byTooltip('Remove po.pdf'));
    await tap(t, find.byKey(const Key('order-attach')));
    expect(find.text('challan.pdf'), findsOneWidget);
    await tap(t, find.byTooltip('Close'));

    await tap(t, find.text('Next'));
    await tap(t, find.text('Review order'));
    await tap(t, find.text('Save order'));
    final input = api.updates.single.$3;
    expect((input.refProjectOutlet, input.contactPerson, input.shipToAddressId, input.shippingAddress), ('Tangail Fair', 'Abdullah (01712345678)', null, 'College Mor, Ghatail'));
    expect(input.terms, '1. Goods once sold are not returned\n2. Old custom term');
    expect(input.refCustomerPo, 'PO-77');
    final (id, add, remove) = api.files.single;
    expect((id, add.single.name, add.single.mimeType, remove.join()), ('s1', 'challan.pdf', 'application/pdf', 'f1'));
    expect(t.takeException(), isNull);
  });

  test('contact to keeps the person and the number together', () {
    expect(SalesOrderApi.contactOf(' Abdullah ', '01712345678'), 'Abdullah (01712345678)');
    expect(SalesOrderApi.contactOf('', '01712345678'), '01712345678');
    expect(SalesOrderApi.splitContact('Abdullah (01712345678)'), (person: 'Abdullah', phone: '01712345678'));
    expect(SalesOrderApi.splitContact('01712345678'), (person: '', phone: '01712345678'));
    expect(SalesOrderApi.splitContact('Mr. Karim (Manager)'), (person: 'Mr. Karim (Manager)', phone: ''));
    expect(() => OrderFile.of('a.exe', Uint8List.fromList([1, 2, 3])), throwsA(isA<SalesException>()));
    expect(() => OrderFile.of('big.pdf', Uint8List(OrderFile.maxBytes + 1)..setAll(0, [0x25, 0x50, 0x44, 0x46])), throwsA(isA<SalesException>()));
  });
}
