import 'dart:convert';

import 'package:bridge_one/core/theme.dart';
import 'package:bridge_one/customers/customer_api.dart';
import 'package:bridge_one/sales/quotation_api.dart';
import 'package:bridge_one/sales/quotation_form_screen.dart';
import 'package:bridge_one/sales/sales_access.dart' show SalesArea;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'customer_test.dart' as customers show options;
import 'fake_db.dart';

const office = (id: 'o1', name: 'Head Office');
SalesScope scopeWith({Set<String>? actions, SalesArea? area}) => SalesScope(unit: const (id: 'b1', name: 'U'), offices: const [office], officeAccess: null, area: area, actions: actions);

class FakeCustomers extends CustomerApi {
  FakeCustomers({this.actions, this.area}) : super(FakeDb(), userId: 'u1');
  final Set<String>? actions;
  final SalesArea? area;
  final saved = <CustomerInput>[];
  String? refuse;

  @override
  Future<SalesScope> scope() async => scopeWith(actions: actions, area: area);
  @override
  Future<CustomerFormOptions> options(SalesScope scope) async => customers.options;
  @override
  Future<({String id, String code})> save(SalesScope scope, CustomerInput d) async {
    if (refuse != null) throw SalesException(refuse!);
    saved.add(d);
    return (id: 'new', code: 'CUST-00009');
  }
}

class FakeQuotations extends QuotationApi {
  FakeQuotations() : super(FakeDb(), userId: 'u1');
  var inArea = true;

  @override
  Future<QuotationMasters> masters(SalesScope scope) async =>
      const QuotationMasters(items: [], categories: [], subCategories: [], itemTypes: [], terms: [QuotationTerm(text: 'Delivery within 7 days')]);
  @override
  Future<List<QuotationCustomer>> customers(SalesScope scope, {String search = ''}) async => const [
        QuotationCustomer(id: 'c1', code: 'C1', name: 'Alpha Store', phone: '01711111111', contactNo: '01711111112', address: 'Road 1', contactPerson: 'Mr A'),
        QuotationCustomer(id: 'c2', code: 'C2', name: 'Beta Store'),
      ];
  @override
  Future<QuotationCustomer?> customer(SalesScope scope, String id) async => inArea ? const QuotationCustomer(id: 'new', code: 'CUST-00009', name: 'New Shop', phone: '01800000000', contactNo: '01800000000', address: 'Mirpur 10') : null;
  @override
  Future<List<QuotationShipping>> shippingAddresses(SalesScope scope, String customerId) async => customerId == 'c1' ? const [(label: 'Main', address: '12-Block, Kutubpur', contact: '')] : const [];
}

Future<void> openForm(WidgetTester t, FakeQuotations api, FakeCustomers c) async {
  t.view.physicalSize = const Size(400, 850);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(theme: buildTheme(), home: QuotationFormScreen(api: api, scope: scopeWith(), customers: c)));
  await settle(t);
}

/// The logo loader never stops moving, so pumpAndSettle cannot be used while it shows.
Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.tap(f);
  await settle(t);
}

Future<void> pickCustomer(WidgetTester t, String label) async {
  await tap(t, find.byType(SalesTapField).first);
  await tap(t, find.textContaining(label).last);
}

Finder add(String label) => find.byKey(ValueKey('add-$label'));
String textOf(WidgetTester t, String key) => t.widget<TextField>(find.byKey(ValueKey(key))).controller!.text;
VoidCallback? addButton(WidgetTester t) => t.widget<SalesPrimaryButton>(find.byKey(const Key('add-customer-save'))).onPressed;

void main() {
  testWidgets('the person icon adds a customer and puts it on the quotation', (t) async {
    final c = FakeCustomers();
    await openForm(t, FakeQuotations(), c);
    expect(find.text('Shipping Details'), findsNothing);
    await tap(t, find.byTooltip('Add Customer'));
    expect(addButton(t), isNull);

    await t.enterText(add('Partner Name'), 'New Shop');
    await t.enterText(add('Mobile Number'), '01800000000');
    await t.pump();
    expect(textOf(t, 'add-Partner Billing Name'), 'New Shop');
    expect(addButton(t), isNotNull);

    // A shipping name alone is not an address.
    await t.enterText(add('Shipping Name'), 'Main');
    await t.pump();
    expect(addButton(t), isNull);
    await t.enterText(add('Shipping Address'), 'Mirpur 10');
    await tap(t, add('Select Territory'));
    await tap(t, find.text('Uttara').last);
    // The territory brings its partner group.
    expect(find.text('Distributor'), findsOneWidget);
    await tap(t, add('Select Sales Rep'));
    expect(find.text('Rahim'), findsNothing);
    await tap(t, find.text('Karim').last);
    await tap(t, find.byKey(const Key('add-customer-save')));

    final d = c.saved.single;
    expect((d.officeId, d.name, d.billingName, d.mobile), ('o1', 'New Shop', 'New Shop', '01800000000'));
    expect((d.groupId, d.subGroupId, d.territoryId, d.salesPersonId), ('g1', 's2', 't2', 'r2'));
    expect((d.shipping.single.outlet, d.shipping.single.address), ('Main', 'Mirpur 10'));
    expect(find.textContaining('CUST-00009 - New Shop'), findsOneWidget);
    expect(find.text('Shipping Details'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('a refused customer keeps the dialog and says why', (t) async {
    final c = FakeCustomers()..refuse = 'Office was not found.';
    await openForm(t, FakeQuotations(), c);
    await tap(t, find.byTooltip('Add Customer'));
    await t.enterText(add('Partner Name'), 'New Shop');
    await t.enterText(add('Mobile Number'), '01800000000');
    await t.pump();
    await tap(t, find.byKey(const Key('add-customer-save')));
    expect(find.text('Office was not found.'), findsOneWidget);
    expect(textOf(t, 'add-Partner Name'), 'New Shop');
    expect(addButton(t), isNotNull);
  });

  testWidgets('no icon without Create on Customer Profile', (t) async {
    await openForm(t, FakeQuotations(), FakeCustomers(actions: {'view'}));
    expect(find.byTooltip('Add Customer'), findsNothing);
    expect(find.text('Select Customer', findRichText: true), findsWidgets);
  });

  testWidgets('a login of one area only gets its own places', (t) async {
    final c = FakeCustomers(area: const SalesArea(wholeUnits: [], points: ['b2'], areas: ['t1'], openUnits: ['b1']));
    await openForm(t, FakeQuotations()..inArea = false, c);
    await tap(t, find.byTooltip('Add Customer'));
    await t.enterText(add('Partner Name'), 'New Shop');
    await t.enterText(add('Mobile Number'), '01800000000');
    await tap(t, add('Select Territory'));
    expect(find.text('Mirpur'), findsOneWidget);
    expect(find.text('Uttara'), findsOneWidget); // the path of the base Sector 7
    await tap(t, find.text('Sector 7'));
    await tap(t, find.byKey(const Key('add-customer-save')));
    expect((c.saved.single.territoryId, c.saved.single.basePointId), ('t2', 'b2'));
    expect(find.textContaining('outside your sales area'), findsOneWidget);
    expect(find.text('Shipping Details'), findsNothing);
  });

  testWidgets('shipping details follow the customer picked, and never say undefined', (t) async {
    await openForm(t, FakeQuotations(), FakeCustomers());
    await pickCustomer(t, 'Alpha Store');
    await tap(t, find.text('Shipping Details'));
    expect(textOf(t, 'ship-Billing Address'), 'Road 1');
    expect(textOf(t, 'ship-Billing Contact Person'), 'Mr A');
    expect(textOf(t, 'ship-Billing Contact No'), '01711111112');
    expect(find.text('12-Block, Kutubpur'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('ship-Billing Contact No')), 'abc');
    await tap(t, find.byTooltip('Close'));
    await tap(t, find.text('Next'));
    expect(find.text('Enter a valid billing contact no.'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    await settle(t);

    await pickCustomer(t, 'Beta Store');
    await tap(t, find.text('Shipping Details'));
    for (final f in ['Billing Address', 'Billing Contact Person', 'Billing Contact No', 'Contact To (Mobile no.)']) {
      expect(textOf(t, 'ship-$f'), '');
    }
    expect(find.text('No shipping address on the Customer Profile.'), findsOneWidget);
    expect(find.textContaining('undefined'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('other options keep the subject, type and terms', (t) async {
    await openForm(t, FakeQuotations(), FakeCustomers());
    await pickCustomer(t, 'Alpha Store');
    await tap(t, find.text('Other Options'));
    await t.enterText(find.byKey(const ValueKey('option-Subject')), 'Rice');
    await tap(t, find.text('Special Price'));
    await tap(t, find.text('Contract').last);
    await tap(t, find.text('Add Term'));
    await t.enterText(find.widgetWithText(TextField, 'Write a term or condition').last, 'Cash only');
    await tap(t, find.byTooltip('Remove term 1'));
    await tap(t, find.byTooltip('Close'));
    await tap(t, find.text('Other Options'));
    expect(textOf(t, 'option-Subject'), 'Rice');
    expect(find.text('Contract'), findsOneWidget);
    expect(find.text('Cash only'), findsOneWidget);
    expect(find.text('Delivery within 7 days'), findsNothing);
    expect(t.takeException(), isNull);
  });

  test('remarks are stored as the ERP rich text and read back', () {
    expect(QuotationApi.richText('  '), isNull);
    final doc = QuotationApi.richText('Dear Sir,\n\nThank you')!;
    final content = (jsonDecode(doc) as Map)['content'] as List;
    expect(content, hasLength(3));
    expect((content[1] as Map).containsKey('content'), isFalse);
    expect(QuotationApi.plainText(doc), 'Dear Sir,\nThank you');
    expect(
      QuotationApi.plainText('{"type":"doc","content":[{"type":"bulletList","content":[{"type":"listItem","content":[{"type":"paragraph","content":[{"type":"text","text":"One"}]}]}]},{"type":"paragraph","content":[{"type":"text","text":"a"},{"type":"hardBreak"},{"type":"text","text":"b"}]}]}'),
      '• One\na\nb',
    );
  });

  test('type and terms are checked', () {
    QuotationInput q({String type = 'Contract', List<QuotationTerm> terms = const []}) => QuotationInput(
        officeId: 'o1', customerId: 'c1', quotationDate: DateTime(2026, 12, 21), validTill: DateTime(2027, 1, 20), quotationType: type, terms: terms, lines: const [QuotationLineInput(itemId: 'i', qty: 1, rate: 1)]);
    expect(QuotationApi.validate(q()), isNull);
    expect(QuotationApi.validate(q(type: 'Gift')), 'Select a quotation type from the list.');
    expect(QuotationApi.validate(q(terms: List.filled(51, const QuotationTerm(text: 'x')))), 'At most 50 terms.');
  });
}
