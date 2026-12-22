import 'dart:async';

import 'package:bridge_one/core/theme.dart';
import 'package:bridge_one/inventory/purchase_form_screen.dart';
import 'package:bridge_one/inventory/purchase_scan.dart';
import 'package:bridge_one/inventory/purchases_api.dart';
import 'package:bridge_one/inventory/purchases_screen.dart';
import 'package:bridge_one/widgets/animated_logo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

const cinnamon = PurchaseItem(id: 'i1', code: 'RM-00563', barcode: 'RM-00563', name: 'Cinnamon Raw', uom: 'KG', categoryId: 'c2', category: 'Raw › Spice', cost: 50);
const noodles = PurchaseItem(id: 'i2', code: 'FGND230733', barcode: '8941100501234', name: 'IRICH Noodles 150gm (1x24)', uom: 'PCS', categoryId: 'c3', category: 'Food', caseUom: 'Ctn', unitsPerCase: 24, cost: 10, sellable: true);
const oil250 = PurchaseItem(id: 'i3', code: 'PM-00146', name: '250 ML Mustard Oil (CTN)', uom: 'PCS', cost: 19.5);
const oil500 = PurchaseItem(id: 'i4', code: 'PM-00147', name: '500 ML Mustard Oil (CTN)', uom: 'PCS', cost: 22);
const salt = PurchaseItem(id: 'i5', code: 'CFF- 00005', name: 'Salt (CFF)', uom: 'KG', cost: 34);
const repair = PurchaseItem(id: 'i6', code: 'SV-00001', name: 'Machine Repair', uom: 'Job', type: 'Service Item', cost: 500);
const items = [cinnamon, noodles, oil250, oil500, salt, repair];

const allOptions = PurchaseOptions(
  suppliers: [(id: 's1', code: 'SUP-1', name: 'AB Printing', phone: null), (id: 's2', code: 'SUP-2', name: 'Ujjal Flower Mills', phone: null)],
  warehouses: [(id: 'w1', name: 'Material WH', officeId: 'o1', officeName: 'Factory'), (id: 'w2', name: 'FG WH', officeId: 'o1', officeName: 'Factory')],
  warehouseId: 'w1',
  items: items,
  categories: [(id: 'c1', name: 'Raw', parentId: null), (id: 'c2', name: 'Raw › Spice', parentId: 'c1'), (id: 'c3', name: 'Food', parentId: null)],
  mayReturn: true,
  mayPrice: true,
);

GoodsReceipt receipt(int n, {DateTime? date, String status = 'RECEIVED', String item = 'i2'}) => GoodsReceipt(
      id: 'g$n',
      number: 'GRN-$n',
      date: date ?? DateTime(2026, 12, 19),
      orderId: 'p$n',
      orderNumber: 'PO-$n',
      orderDate: DateTime(2026, 12, 19),
      direct: true,
      supplierId: 's1',
      supplier: 'Supplier $n',
      officeId: 'o1',
      office: 'Factory',
      warehouse: 'Material WH',
      history: const [],
      status: status,
      returned: 0,
      total: 240,
      vat: 0,
      pending: 240,
      receivedBy: 'Mohsin',
      lines: [ReceiptLine(itemId: item, code: 'FGND230733', name: 'IRICH Noodles', uom: 'PCS', ordered: 24, received: 24, accepted: 24, rejected: 0, rate: 10, total: 240, unitPrice: 10, discountPercent: 0, vatPercent: 0)],
    );

class FakePurchases extends PurchasesApi {
  FakePurchases({this.rows = const [], this.choices = allOptions, this.actions, this.waits}) : super(FakeDb(), userId: 'u1', now: DateTime(2026, 12, 19, 10));
  List<GoodsReceipt> rows;
  final PurchaseOptions choices;
  final Set<String>? actions;

  /// Saving waits for this.
  final Completer<void>? waits;
  final saved = <PurchaseInput>[];
  final prices = <String, RetailPrice>{'i1': (price: 0, sellable: false), 'i2': (price: 0, sellable: true)};
  String? refuse, cancelled;

  @override
  Future<SalesScope> scope() async => SalesScope(unit: const (id: 'b1', name: 'USA POS Demo'), offices: const [(id: 'o1', name: 'Factory')], officeAccess: null, area: null, actions: actions);
  @override
  Future<Purchases> list(SalesScope scope) async => Purchases(rows, {...prices}, today);
  @override
  Future<PurchaseOptions> options(SalesScope scope) async => choices;
  @override
  Future<SavedPurchase> save(SalesScope scope, PurchaseInput input) async {
    saved.add(input);
    await waits?.future;
    if (refuse != null) throw SalesException(refuse!);
    return (receipt: input.lines.isEmpty ? null : 'GRN-9', receiptWaits: false, returned: input.returns.isEmpty ? null : 'PRET-9', returnWaits: true);
  }

  @override
  Future<void> setRetail(SalesScope scope, String itemId, double price) async => prices[itemId] = (price: price, sellable: true);
  @override
  Future<void> cancel(SalesScope scope, GoodsReceipt g) async => cancelled = g.number;
}

ScanPage page(List<String> lines, {List<String> barcodes = const [], double slope = 0}) => ScanPage([
      for (final (y, l) in lines.indexed)
        for (final (x, w) in l.split(' ').indexed) ScanWord(w, left: x * 100.0, right: x * 100.0 + 80, top: y * 30.0 + x * slope, bottom: y * 30.0 + 20 + x * slope),
    ], barcodes: barcodes);

Future<void> show(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: home));
  await settle(tester);
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> press(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f.first);
  await tester.pump();
  await tester.tap(f.first);
  await settle(tester);
}

Finder fieldUnder(String label) => find.descendant(of: find.ancestor(of: find.text(label), matching: find.byType(Column)).first, matching: find.byType(TextField));

void main() {
  group('a line', () {
    test('turns cases into units and prices them as the ERP books them', () {
      const l = PurchaseLine(item: noodles, cases: 2, unitsPerCase: 24, caseCost: 250, caseDiscount: 10, retail: 15);
      expect(l.qty, 48);
      expect(l.unitCost, 10);
      expect(l.total, 480);
      expect(l.note, '2 Ctn × 24 PCS @ 250 less 10');
      expect(l.newRetail, isTrue);
      expect(PurchaseLine.margin(15, 10), 33.33);
    });

    test('says what will really be booked when the rate has to be rounded', () {
      const l = PurchaseLine(item: cinnamon, cases: 1, unitsPerCase: 12, caseCost: 100);
      expect(l.rate, 8.33);
      expect(l.total, 99.96);
    });

    test('VAT is inside the cost, and the receipt rounds the rate once more', () {
      const i = PurchaseItem(id: 'v', code: 'V', name: 'V', uom: 'PCS', vatPercent: 15);
      const l = PurchaseLine(item: i, cases: 10, caseCost: 5);
      expect(l.rate, 4.35);
      expect(l.total, 50);
    });

    test('is refused without a quantity, or with more discount than cost', () {
      expect(const PurchaseLine(item: cinnamon, cases: 0, caseCost: 1).problem, contains('quantity'));
      expect(const PurchaseLine(item: cinnamon, cases: 1, unitsPerCase: 0, caseCost: 1).problem, contains('a case holds'));
      expect(const PurchaseLine(item: cinnamon, cases: 1, caseCost: 1, caseDiscount: 2).problem, contains('discount'));
      expect(const PurchaseLine(item: cinnamon, cases: 1, caseCost: 1).problem, isNull);
    });
  });

  test('un-retailed: received today, sold, and without a retail price', () {
    final p = Purchases([receipt(1), receipt(2, date: DateTime(2026, 12, 18)), receipt(3, status: 'CANCELLED'), receipt(4, item: 'i1')], const {'i1': (price: 0, sellable: false), 'i2': (price: 0, sellable: true)}, DateTime(2026, 12, 19));
    expect([for (final g in p.unretailed) g.number], ['GRN-1']);
  });

  test('a purchase needs items, a payee, a warehouse and a date that has come', () {
    final api = FakePurchases();
    const line = PurchaseLine(item: cinnamon, cases: 1, caseCost: 1);
    String? why({String? s = 's1', String? w = 'w1', int day = 19, List<PurchaseLine> lines = const [line]}) => api.validate(PurchaseInput(supplierId: s, warehouseId: w, date: DateTime(2026, 12, day), lines: lines));
    expect(why(), isNull);
    expect(why(lines: const []), contains('at least one item'));
    expect(why(s: null), contains('payee'));
    expect(why(w: null), contains('warehouse'));
    expect(why(day: 20), contains('future'));
  });

  group('reading a document', () {
    final matcher = PurchaseMatcher(items);
    List<ScannedLine> read(List<String> lines, {List<String> barcodes = const []}) => matcher.read([page(lines, barcodes: barcodes)]);

    test('finds items by code, with the quantity and price that make the amount', () {
      final l = read(['1 RM-00563 Cinnamon Raw 25 KG 60.50 1,512.50']).single;
      expect((l.line!.item.id, l.line!.qty, l.line!.caseCost, l.sure), ('i1', 25, 60.5, true));
    });

    test('finds a code split in two', () => expect(read(['CFF- 00005 Salt 10 34 340']).single.line!.item.id, 'i5'));

    test('finds items by name, also with a misread letter, and the right size', () {
      expect(read(['2 Cinnamom Raw 10 50 500']).single.line!.item.id, 'i1');
      final l = read(['3 500 ML Mustard Oil (CTN) 100 22.00 2,200.00']).single;
      expect((l.line!.item.id, l.line!.qty, l.line!.caseCost), ('i4', 100, 22));
    });

    test('the number by its unit is the quantity, also after the price', () {
      final l = read(['Cinnamon Raw 60 25 KG 1500']).single;
      expect((l.line!.qty, l.line!.caseCost), (25, 60));
    });

    test('is not certain without an amount that fits, and takes the item cost', () {
      final l = read(['RM-00563 Cinnamon Raw 7 KG']).single;
      expect((l.line!.qty, l.line!.caseCost, l.sure), (7, 50, false));
    });

    test('keeps other item lines as unmatched, and leaves out headings and totals', () {
      final l = read(['Invoice No 4455 Date 19 12 2026', 'Item Qty Rate Amount', 'Black Salt Premium 5 20 100', 'Grand Total 5 20 100', 'Thank you']);
      expect([for (final x in l) (x.text, x.line == null)], [('Black Salt Premium 5 20 100', true)]);
      expect((l.single.qty, l.single.cost), (5, 20));
    });

    test('reads a tilted page line by line', () {
      final p = page(['Cinnamon Raw 10 50 500', 'Salt (CFF) 2 34 68'], slope: 6);
      expect(p.lines, ['Cinnamon Raw 10 50 500', 'Salt (CFF) 2 34 68']);
    });

    test('takes items from barcodes, once, and keeps unknown ones', () {
      final l = read(['RM-00563 Cinnamon Raw 2 50 100'], barcodes: ['RM-00563', '8941100501234', '999888777']);
      expect([for (final x in l) (x.line?.item.id, x.sure)], [('i1', true), ('i2', false), (null, false)]);
    });
  });

  group('the list', () {
    testWidgets('shows the empty state, then the purchases page by page', (tester) async {
      final api = FakePurchases(rows: [for (var i = 1; i <= 12; i++) receipt(i, date: DateTime(2026, 12, 1))]);
      await show(tester, PurchasesScreen(api: api));
      expect(find.text('USA POS Demo'), findsOneWidget);
      expect(find.text('Nothing waiting to retail'), findsOneWidget);
      expect(find.text("Today's receives appear here."), findsOneWidget);
      await press(tester, find.text('Purchases').last);
      expect(find.text('Supplier 1'), findsOneWidget);
      await press(tester, find.byTooltip('Next Page'));
      expect(find.text('Supplier 12'), findsOneWidget);
      expect(find.text('Supplier 1'), findsNothing);
      expect(tester.widget<IconButton>(find.ancestor(of: find.byIcon(Icons.chevron_right_rounded), matching: find.byType(IconButton))).onPressed, isNull);
    });

    testWidgets('setting the retail price takes a purchase off Un-retailed', (tester) async {
      final api = FakePurchases(rows: [receipt(1)]);
      await show(tester, PurchasesScreen(api: api));
      await press(tester, find.text('Supplier 1'));
      expect(find.text('Not set'), findsOneWidget);
      await press(tester, find.text('Set Retail Price'));
      await tester.enterText(find.byType(TextField), '12.5');
      await tester.pump();
      expect(find.textContaining('Margin 20%'), findsOneWidget);
      await press(tester, find.text('Set'));
      expect(api.prices['i2']!.price, 12.5);
      await tester.pageBack();
      await settle(tester);
      expect(find.text('Nothing waiting to retail'), findsOneWidget);
    });

    testWidgets('a purchase is cancelled only after asking, and only with permission', (tester) async {
      final api = FakePurchases(rows: [receipt(1)]);
      await show(tester, PurchasesScreen(api: api));
      await press(tester, find.text('Supplier 1'));
      await press(tester, find.text('Cancel Purchase'));
      expect(api.cancelled, isNull);
      await press(tester, find.widgetWithText(FilledButton, 'Cancel Purchase'));
      expect(api.cancelled, 'GRN-1');

      await show(tester, PurchasesScreen(key: UniqueKey(), api: FakePurchases(rows: [receipt(1)], actions: {'view'})));
      await tester.tap(find.text('Add new purchases'), warnIfMissed: false);
      await settle(tester);
      expect(find.text('Item-wise'), findsNothing);
      await press(tester, find.text('Supplier 1'));
      expect(find.text('Cancel Purchase'), findsNothing);
    });
  });

  group('the form', () {
    Future<FakePurchases> form(WidgetTester tester, {FakePurchases? api, String? code, List<ScanPage>? pages}) async {
      final a = api ?? FakePurchases();
      final scope = await a.scope();
      await show(
        tester,
        PurchaseFormScreen(
          api: a,
          scope: scope,
          scanner: (_) async => code,
          reader: (_, {required pdf, required onReading}) async {
            onReading();
            return pages;
          },
        ),
      );
      return a;
    }

    Future<void> payee(WidgetTester tester) async {
      await press(tester, find.text('Select').first);
      await press(tester, find.text('AB Printing'));
      expect(find.text('SUP-1 - AB Printing'), findsOneWidget);
    }

    testWidgets('scans an item, works out cost and margin, and saves it', (tester) async {
      final api = await form(tester, code: '8941100501234');
      await payee(tester);
      await press(tester, find.text('Scan'));
      expect(find.text('FGND230733 - IRICH Noodles 150gm (1x24)'), findsOneWidget);
      expect(find.text('Food'), findsOneWidget);
      await press(tester, find.byTooltip('More'));
      await tester.enterText(fieldUnder('Units Retail:'), '16');
      await tester.pump();
      expect(find.text('480'), findsOneWidget); // 2 cases × 240
      expect(find.text('37.50%').evaluate().isNotEmpty || find.text('37.5%').evaluate().isNotEmpty, isTrue);
      await press(tester, find.text('Add Item'));
      expect(find.text('48'), findsOneWidget);
      expect(find.text('৳ 480.00'), findsOneWidget);

      await press(tester, find.text('Review'));
      expect(find.text('Material WH · Factory'), findsOneWidget);
      expect(find.textContaining('Retail price'), findsOneWidget);
      await press(tester, find.text('Save Purchase'));
      final input = api.saved.single;
      expect((input.supplierId, input.warehouseId, input.date, input.total), ('s1', 'w1', DateTime(2026, 12, 19), 480));
      expect((input.lines.single.qty, input.lines.single.retail), (48, 16));
    });

    testWidgets('Type offers all three types, and Desc is typed and saved on the line', (tester) async {
      final api = await form(tester, code: 'RM-00563');
      await payee(tester);
      await press(tester, find.text('Inventory Item'));
      for (final t in ['Asset Item', 'Service Item']) {
        expect(find.text(t), findsOneWidget);
      }
      await press(tester, find.text('Asset Item'));
      await press(tester, find.text('Scan'));
      expect(find.text('Asset Item'), findsOneWidget); // the chosen type stays
      // Desc is written, it does not open Select Item.
      await press(tester, find.byKey(const ValueKey('purchase-desc')));
      expect(find.text('Select Item'), findsNothing);
      await tester.enterText(find.byKey(const ValueKey('purchase-desc')), 'Grinder for the spice line');
      FocusManager.instance.primaryFocus?.unfocus();
      await settle(tester);
      await press(tester, find.text('Add Item'));
      expect(tester.widget<TextField>(find.byKey(const ValueKey('purchase-desc'))).controller!.text, isEmpty);

      await press(tester, find.text('Review'));
      expect(find.textContaining('Asset Item · Grinder for the spice line'), findsOneWidget);
      await press(tester, find.text('Save Purchase'));
      final line = api.saved.single.lines.single;
      expect((line.type, line.desc, line.remarks), ('Asset Item', 'Grinder for the spice line', 'Type: Asset Item | Grinder for the spice line'));
    });

    test('Asset and service items are read as Asset Item and Service Item', () {
      expect([for (final t in ['Asset', 'Fixed Asset', 'Service', 'Raw Material', null]) PurchaseItem.typeOf(t)], ['Asset Item', 'Asset Item', 'Service Item', 'Inventory Item', 'Inventory Item']);
    });

    testWidgets('an unknown code and a missing payee are refused', (tester) async {
      final api = await form(tester, code: 'nothing');
      await press(tester, find.text('Scan'));
      expect(find.text('No item has the code "nothing".'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, 'rm 00563');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await settle(tester);
      expect(find.text('This item is not sold, so it has no retail price.'), findsOneWidget);
      await press(tester, find.text('Review'));
      expect(find.text('Select the payee.'), findsOneWidget);
      expect(api.saved, isEmpty);
    });

    testWidgets('reads many items, lets the unmatched be chosen, and keeps what Review corrected', (tester) async {
      final api = await form(tester, pages: [
        page(['RM-00563 Cinnamon Raw 2 50 100', 'CFF- 00005 Salt 3 KG', 'Mystery Powder 4 25 100']),
      ]);
      await payee(tester);
      await press(tester, find.text('Scan Multiple Items'));
      expect(find.text('No items added.'), findsNWidgets(2));
      await press(tester, find.text('Photo').first);
      expect(find.text('Total: 3'), findsOneWidget);
      expect(find.text('Matched: 2'), findsOneWidget);
      expect(find.text('Unmatched: 1'), findsOneWidget);

      await press(tester, find.text('Review'));
      expect(find.textContaining('1 unmatched line is left out'), findsOneWidget);
      expect(find.textContaining('The quantity or cost of 1 scanned item'), findsOneWidget);
      await press(tester, find.byTooltip('Edit').last);
      await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)).first, '9');
      await tester.pump();
      await press(tester, find.text('Set'));
      expect(find.textContaining('could not be read for certain'), findsNothing);
      await tester.pageBack();
      await settle(tester);
      expect(find.textContaining('9 KG'), findsOneWidget);

      await press(tester, find.text('Tap to select the item'));
      await press(tester, find.text('250 ML Mustard Oil (CTN)'));
      expect(find.text('Matched: 3'), findsOneWidget);
      await press(tester, find.text('Review'));
      await press(tester, find.text('Save Purchase'));
      expect([for (final l in api.saved.single.lines) (l.item.id, l.qty, l.caseCost)], [('i1', 2, 50), ('i5', 9, 34), ('i3', 4, 25)]);
    });

    testWidgets('return items are saved as returns, and need permission', (tester) async {
      final api = await form(tester, pages: [
        page(['RM-00563 Cinnamon Raw 2 50 100']),
      ]);
      await payee(tester);
      await press(tester, find.text('Scan Multiple Items'));
      await press(tester, find.text('PDF').last);
      await press(tester, find.text('Review'));
      expect(find.text('Return Items (1)'), findsOneWidget);
      await press(tester, find.text('Save Purchase'));
      expect(api.saved.single.lines, isEmpty);
      expect(api.saved.single.returnTotal, 100);

      const none = PurchaseOptions(suppliers: [], warehouses: [], warehouseId: null, items: items, categories: [], mayReturn: false, mayPrice: false);
      await tester.pumpWidget(const SizedBox());
      await form(tester, api: FakePurchases(choices: none));
      await press(tester, find.text('Scan Multiple Items'));
      expect(find.text('You do not have permission to create purchase returns.'), findsOneWidget);
    });

    testWidgets('saves once, stays on a refusal, and asks before leaving', (tester) async {
      final waits = Completer<void>();
      final api = await form(tester, api: FakePurchases(waits: waits)..refuse = 'The supplier is inactive.', code: 'RM-00563');
      await payee(tester);
      await press(tester, find.text('Scan'));
      await press(tester, find.text('Review'));
      await tester.tap(find.text('Save Purchase'));
      await tester.pump();
      expect(find.descendant(of: find.byType(PurchaseReviewScreen), matching: find.byType(LogoLoader)), findsOneWidget);
      expect(api.saved.length, 1);
      waits.complete();
      await settle(tester);
      expect(find.text('The supplier is inactive.'), findsOneWidget);
      await tester.pageBack();
      await settle(tester);
      await tester.pageBack();
      await settle(tester);
      expect(find.text('Leave this purchase?'), findsOneWidget);
    });
  });
}
