import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bridge_one/core/cloudinary.dart';
import 'package:bridge_one/core/theme.dart';
import 'package:bridge_one/items/item_api.dart';
import 'package:bridge_one/items/item_form_screen.dart';
import 'package:bridge_one/items/item_screen.dart';
import 'package:bridge_one/sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField;
import 'package:bridge_one/widgets/animated_logo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_db.dart';

final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

const allOptions = ItemFormOptions(
  divisions: [(id: 'd1', name: 'Bakery')],
  categories: [
    (id: 'c1', name: 'Food', parentId: null, level: 1),
    (id: 'c2', name: 'Spice', parentId: 'c1', level: 2),
    (id: 'c3', name: 'Whole', parentId: 'c2', level: 3),
    (id: 'c4', name: 'Packing', parentId: null, level: 1),
  ],
  uoms: ['KG', 'PCS'],
  taxSetups: [(vat: 0, sd: 0, ait: 0), (vat: 15, sd: 0, ait: 0)],
  suppliers: [
    (id: 's1', code: 'SUP-DHA00016', name: 'AB PRINTING', phone: '01604363387', active: true),
    (id: 's2', code: 'SUP-DHA00020', name: 'Abir Trade', phone: null, active: true),
    (id: 's3', code: 'SUP-DHA00099', name: 'Closed Shop', phone: null, active: false),
  ],
  tags: ['Fast'],
);

const stored = ItemInput(
  id: 'i1',
  code: 'RM-00657',
  printedCode: 'CF-1',
  name: 'Chocolate Flavour',
  printedName: 'Choco',
  itemType: 'Raw Material',
  uom: 'KG',
  categoryId: 'c1',
  subCategoryId: 'c2',
  netWeight: '150',
  netWeightUnit: 'gm',
  retailPrice: '12.5',
  sellingPrice: '10',
  vatPercent: '15',
  tracking: 'BATCH',
  canBeSold: false,
  supplierId: 's3',
  tag: 'Fast',
  maxDiscount: '7.5',
  reorderQty: '20',
  salesSetup: 'Retail',
  taxItemType: 'Exempted',
  imageUrl: 'ftp://elsewhere/x.jpg',
);

class FakeItems extends ItemApi {
  FakeItems({this.rows = const [], this.actions, this.waits}) : super(FakeDb(), userId: 'u1');
  List<ItemRow> rows;
  final Set<String>? actions;
  final Completer<void>? waits;
  final saved = <ItemInput>[];
  final added = <(String, String?)>[];
  var uploads = 0;
  String? refuse;

  @override
  Future<SalesScope> scope() async => SalesScope(unit: const (id: 'b1', name: 'Mariners Group'), offices: const [], officeAccess: null, area: null, actions: actions);
  @override
  Future<List<ItemRow>> list(SalesScope scope, {String search = '', String? itemType, bool? active}) async => [for (final r in rows) if (r.name.toLowerCase().contains(search.toLowerCase())) r];
  @override
  Future<ItemFormOptions> options(SalesScope scope) async => allOptions;
  @override
  Future<ItemInput?> get(SalesScope scope, String id) async => stored;
  @override
  Future<String?> suggestCode(SalesScope scope, String itemType) async => itemType == 'Raw Material' ? 'RM-00658' : null;
  @override
  Future<String> addDivision(SalesScope scope, String name) async {
    added.add((name, null));
    return 'd9';
  }

  @override
  Future<String> addCategory(SalesScope scope, String name, {String? parentId}) async {
    added.add((name, parentId));
    return 'c9';
  }

  @override
  Future<String> uploadPhoto(Uint8List bytes) async => 'https://photos.test/${++uploads}';
  @override
  Future<({String id, String code})> save(SalesScope scope, ItemInput d) async {
    saved.add(d);
    await waits?.future;
    if (refuse != null) throw SalesException(refuse!);
    return (id: d.id ?? 'new', code: d.code);
  }
}

SalesScope scopeWith([Set<String>? actions]) => SalesScope(unit: const (id: 'b1', name: 'U'), offices: const [], officeAccess: null, area: null, actions: actions);

ItemRow row(int n, {bool active = true}) => ItemRow(id: 'i$n', code: 'RM-0065$n', name: 'Item $n', itemType: 'Raw Material', uom: 'KG', isActive: active, createdAt: DateTime(2026, 12, 5), salesRate: 0, stock: 0);

void main() {
  Future<void> show(WidgetTester tester, Widget page, {Size size = const Size(390, 1500)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: page));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  Future<void> form(WidgetTester tester, FakeItems api, {String? id, Uint8List? photo, Set<String>? actions}) =>
      show(tester, ItemFormScreen(api: api, scope: scopeWith(actions), id: id, picker: (_) async => photo));
  Finder field(String label) => find.ancestor(of: find.textContaining(label), matching: find.byType(TextField)).first;
  Finder drop(String label) => find.byWidgetPredicate((w) => w is SalesTapField && w.label == label);
  Future<void> choose(WidgetTester tester, String label, String option) async {
    await tester.tap(drop(label));
    await settle(tester);
    await tester.tap(find.text(option).last);
    await settle(tester);
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.byType(SalesPrimaryButton));
    await settle(tester);
  }

  group('list', () {
    testWidgets('shows code, date, name with type and price, and no made-up creator', (tester) async {
      await show(tester, ItemListScreen(api: FakeItems(rows: [row(7), row(6, active: false)])));
      await settle(tester);
      expect(find.text('Item List'), findsOneWidget);
      expect(find.text('RM-00657'), findsOneWidget);
      expect(find.text('Dec 05, 2026'), findsNWidgets(2));
      expect(find.text('Item 7 · Raw Material'), findsOneWidget);
      expect(find.text('৳ 0.00'), findsNWidgets(2));
      expect(find.text('Inactive'), findsOneWidget);
      expect(find.textContaining('null'), findsNothing);
      expect(find.text('Item'), findsOneWidget);
    });

    testWidgets('searches, and has no + Item without the right to create', (tester) async {
      await show(tester, ItemListScreen(api: FakeItems(rows: [row(7), row(6)], actions: {'view'})));
      await settle(tester);
      expect(find.text('Item'), findsNothing);
      await tester.enterText(find.byType(TextField), 'item 6');
      await settle(tester);
      expect(find.text('RM-00657'), findsNothing);
      expect(find.text('RM-00656'), findsOneWidget);
    });

    testWidgets('waits with the logo', (tester) async {
      tester.view.physicalSize = const Size(390, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: ItemListScreen(api: FakeItems())));
      expect(find.byType(LogoLoader), findsOneWidget);
      await settle(tester);
      expect(find.text('No items'), findsOneWidget);
    });
  });

  group('form', () {
    testWidgets('saves a new item: code suggested by type, printed names filled in', (tester) async {
      final api = FakeItems();
      await form(tester, api);
      await tester.enterText(field('Master Item Name'), 'Vanilla');
      await choose(tester, 'Item Type', 'Raw Material');
      expect(find.text('RM-00658'), findsOneWidget);
      await choose(tester, 'Category', 'Food');
      await choose(tester, 'Sub Category', 'Spice');
      await choose(tester, 'UOM', 'KG');
      await choose(tester, 'Sales Tax Setup', 'VAT-[15%] SD-[0%] AIT-[0%]');
      await tester.enterText(field('Cost Price'), '12.');
      await save(tester);
      final d = api.saved.single;
      expect((d.name, d.printedName, d.code, d.printedCode), ('Vanilla', 'Vanilla', 'RM-00658', 'RM-00658'));
      expect((d.itemType, d.categoryId, d.subCategoryId, d.uom, d.vatPercent, d.purchasePrice), ('Raw Material', 'c1', 'c2', 'KG', '15', '12'));
      expect(d.photo, isNull);
      expect(api.uploads, 0);
    });

    testWidgets('a typed code is not replaced by the suggestion', (tester) async {
      final api = FakeItems();
      await form(tester, api);
      await tester.enterText(field('Item Code'), 'MY-1');
      await choose(tester, 'Item Type', 'Raw Material');
      expect(find.text('MY-1'), findsOneWidget);
      expect(find.text('RM-00658'), findsNothing);
    });

    testWidgets('says what is missing and does not save', (tester) async {
      final api = FakeItems();
      await form(tester, api);
      await save(tester);
      expect(find.text('Master item code is required.'), findsOneWidget);
      expect(api.saved, isEmpty);
    });

    testWidgets('changing the category clears what is under it', (tester) async {
      final api = FakeItems();
      await form(tester, api);
      expect(tester.widget<SalesTapField>(drop('Sub Category')).onTap, isNull);
      await choose(tester, 'Category', 'Food');
      await choose(tester, 'Sub Category', 'Spice');
      await choose(tester, 'Minor Category', 'Whole');
      await choose(tester, 'Category', 'Packing');
      expect(tester.widget<SalesTapField>(drop('Sub Category')).value, isNull);
      expect(tester.widget<SalesTapField>(drop('Minor Category')).onTap, isNull);
    });

    testWidgets('adds a department and a sub category on the spot', (tester) async {
      final api = FakeItems();
      await form(tester, api);
      await choose(tester, 'Department', '+ New department');
      await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), ' Dairy ');
      await tester.tap(find.text('Add'));
      await settle(tester);
      await choose(tester, 'Category', 'Food');
      await choose(tester, 'Sub Category', '+ New sub category');
      await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'Oil');
      await tester.tap(find.text('Add'));
      await settle(tester);
      expect(api.added, [('Dairy', null), ('Oil', 'c1')]);
      expect(find.text('Dairy'), findsOneWidget);
      expect(find.text('Oil'), findsOneWidget);
    });

    testWidgets('a new unit that exists is used as it is written', (tester) async {
      await form(tester, FakeItems());
      await choose(tester, 'UOM', '+ New unit');
      await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'pcs');
      await tester.tap(find.text('Add'));
      await settle(tester);
      expect(tester.widget<SalesTapField>(drop('UOM')).value, 'PCS');
    });

    testWidgets('supplier popup: all active ones, filtered from 3 letters, and can be taken away', (tester) async {
      final api = FakeItems();
      await form(tester, api);
      await tester.tap(drop('Select Supplier'));
      await settle(tester);
      expect(find.text('SUP-DHA00016 - AB PRINTING (01604363387)'), findsOneWidget);
      expect(find.text('SUP-DHA00020 - Abir Trade'), findsOneWidget);
      expect(find.textContaining('Closed Shop'), findsNothing);
      final search = find.descendant(of: find.byType(Dialog), matching: find.byType(TextField));
      await tester.enterText(search, 'ab');
      await settle(tester);
      expect(find.textContaining('SUP-DHA'), findsNWidgets(2));
      await tester.enterText(search, 'abi');
      await settle(tester);
      expect(find.textContaining('AB PRINTING'), findsNothing);
      await tester.tap(find.text('SUP-DHA00020 - Abir Trade'));
      await settle(tester);
      expect(tester.widget<SalesTapField>(drop('Select Supplier')).value, 'SUP-DHA00020 - Abir Trade');
      await tester.tap(drop('Select Supplier'));
      await settle(tester);
      await tester.tap(find.text('None'));
      await settle(tester);
      expect(tester.widget<SalesTapField>(drop('Select Supplier')).value, isNull);
    });

    testWidgets('saves supplier, tag, max discount, re-order qty, sales setup and tax item type', (tester) async {
      final api = FakeItems();
      await form(tester, api);
      await tester.enterText(field('Master Item Name'), 'Vanilla');
      await choose(tester, 'Item Type', 'Raw Material');
      await choose(tester, 'UOM', 'KG');
      await choose(tester, 'Select Supplier', 'SUP-DHA00016 - AB PRINTING (01604363387)');
      await choose(tester, 'Tag', 'Fast');
      await choose(tester, 'Sales Setup', '+ New sales setup');
      await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'Wholesale');
      await tester.tap(find.text('Add'));
      await settle(tester);
      await choose(tester, 'Tax Item Type', 'Zero Rated');
      await tester.enterText(field('Max Discount'), '7.5');
      await tester.enterText(field('Max Discount'), '101');
      await tester.enterText(field('Re-order'), '20');
      await save(tester);
      final d = api.saved.single;
      expect((d.supplierId, d.tag, d.maxDiscount, d.reorderQty, d.salesSetup, d.taxItemType), ('s1', 'Fast', '7.5', '20', 'Wholesale', 'Zero Rated'));
    });

    testWidgets('editing keeps what is not changed: net weight, printed name, flags, photo', (tester) async {
      final api = FakeItems();
      await form(tester, api, id: 'i1');
      expect(find.text('Edit Item'), findsOneWidget);
      expect(find.text('Photo attached.'), findsOneWidget);
      await tester.enterText(field('Master Item Name'), 'Chocolate Flavour 2');
      await save(tester);
      final d = api.saved.single;
      expect((d.id, d.name, d.printedName, d.printedCode), ('i1', 'Chocolate Flavour 2', 'Choco', 'CF-1'));
      expect((d.netWeight, d.netWeightUnit, d.retailPrice, d.vatPercent, d.tracking, d.canBeSold), ('150', 'gm', '12.5', '15', 'BATCH', false));
      expect((d.supplierId, d.tag, d.maxDiscount, d.reorderQty, d.salesSetup, d.taxItemType), ('s3', 'Fast', '7.5', '20', 'Retail', 'Exempted'));
      expect(d.photo, isNull);
    });

    testWidgets('uploads a photo once, even when the first save is refused', (tester) async {
      final api = FakeItems()..refuse = 'Item code "RM-00657" is already used in this business unit.';
      await form(tester, api, id: 'i1', photo: png);
      await tester.tap(find.text('Upload Photo'));
      await settle(tester);
      expect(find.byType(Image), findsWidgets);
      await save(tester);
      expect(find.textContaining('already used'), findsOneWidget);
      api.refuse = null;
      await save(tester);
      expect(api.uploads, 1);
      expect(api.saved.last.photo?.url, 'https://photos.test/1');
    });

    testWidgets('a picked photo can be taken away again', (tester) async {
      final api = FakeItems();
      await form(tester, api, id: 'i1', photo: png);
      await tester.tap(find.text('Upload Photo'));
      await settle(tester);
      await tester.tap(find.byTooltip('Remove photo'));
      await settle(tester);
      await save(tester);
      expect(api.uploads, 0);
      expect(api.saved.single.photo, isNull);
    });

    testWidgets('a second tap while saving does not save twice', (tester) async {
      final api = FakeItems(waits: Completer());
      await form(tester, api, id: 'i1');
      await tester.tap(find.byType(SalesPrimaryButton));
      await tester.pump();
      await tester.tap(find.byType(SalesPrimaryButton), warnIfMissed: false);
      await tester.pump();
      expect(api.saved, hasLength(1));
      api.waits!.complete();
      await settle(tester);
    });

    testWidgets('only shows the item without the right to edit', (tester) async {
      await form(tester, FakeItems(), id: 'i1', actions: {'view'});
      expect(find.text('Item Details'), findsOneWidget);
      expect(find.byType(SalesPrimaryButton), findsNothing);
    });

    testWidgets('fits a small phone, with More Details open', (tester) async {
      await show(tester, ItemFormScreen(api: FakeItems(), scope: scopeWith(), id: 'i1'), size: const Size(320, 2200));
      await tester.tap(find.text('More Details'));
      await settle(tester);
      expect(find.text('Batch Tracking'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('api', () {
    const good = ItemInput(code: 'A', printedCode: 'A', name: 'N', printedName: 'N', itemType: 'Raw Material', uom: 'KG');

    test('a new item is inserted under an id settled before the transaction', () async {
      final inserts = <Map<String, Object?>>[];
      final db = FakeDb((sql, p) {
        if (sql.startsWith('SELECT gen_random_uuid()')) return [{'id': 'n1'}];
        if (sql.startsWith('INSERT INTO items')) inserts.add(p);
        return const [];
      });
      expect((await ItemApi(db, userId: 'u').save(scopeWith(), good)).id, 'n1');
      expect(inserts.single['id'], 'n1');
      expect(db.queries.where((q) => q.contains('"imageUrl"')), isEmpty);
    });

    test('run again after a dropped connection, the saved item is found and not added twice', () async {
      final db = FakeDb((sql, p) {
        if (sql.startsWith('SELECT gen_random_uuid()')) return [{'id': 'n1'}];
        if (sql.startsWith('SELECT code FROM items WHERE id')) return [{'code': 'A'}];
        return const [];
      });
      expect(await ItemApi(db, userId: 'u').save(scopeWith(), good), (id: 'n1', code: 'A'));
      expect(db.queries.where((q) => q.startsWith('INSERT') || q.startsWith('UPDATE')), isEmpty);
    });

    test('only a changed photo is written', () async {
      Map<String, Object?>? update;
      final db = FakeDb((sql, p) {
        if (sql.startsWith('SELECT gen_random_uuid()')) return [{'id': 'n1'}];
        if (sql.startsWith('UPDATE items')) update = p;
        return const [];
      });
      await ItemApi(db, userId: 'u').save(scopeWith(), const ItemInput(code: 'A', printedCode: 'A', name: 'N', printedName: 'N', itemType: 'Raw Material', uom: 'KG', photo: (url: 'https://x/1')));
      expect(update!['image'], 'https://x/1');
    });

    test('needs the right to create', () async {
      await expectLater(ItemApi(FakeDb(), userId: 'u').save(scopeWith({'view'}), good), throwsA(isA<SalesException>()));
      await expectLater(ItemApi(FakeDb(), userId: 'u').addDivision(scopeWith({'view'}), 'X'), throwsA(isA<SalesException>()));
      await expectLater(ItemApi(FakeDb(), userId: 'u').addCategory(scopeWith({'view', 'edit'}), 'X'), throwsA(isA<SalesException>()));
    });

    test('a minor category takes no children, and a name is used once', () async {
      final minor = ItemApi(FakeDb((sql, _) => sql.startsWith('SELECT level') ? [{'level': 3}] : const []), userId: 'u');
      await expectLater(minor.addCategory(scopeWith(), 'X', parentId: 'c3'), throwsA(predicate((e) => '$e'.contains('cannot have children') || e is SalesException)));
      final taken = ItemApi(FakeDb((sql, _) => sql.startsWith('SELECT 1') ? [{'x': 1}] : const []), userId: 'u');
      await expectLater(taken.addCategory(scopeWith(), 'Food'), throwsA(isA<SalesException>()));
    });

    test('a photo goes to the ERP store and gives its public address; other files are refused', () async {
      http.Request? sent;
      final store = CloudinaryStore(cloudName: 'demo', uploadPreset: 'p', client: MockClient((r) async {
        sent = r;
        return http.Response('{}', 200);
      }));
      final api = ItemApi(FakeDb((_, _) => [{'id': 'abc'}]), userId: 'u', store: store);
      expect(await api.uploadPhoto(png), 'https://res.cloudinary.com/demo/raw/upload/bridgeone/items/abc');
      expect(sent!.url.host, 'api.cloudinary.com');
      sent = null;
      await expectLater(api.uploadPhoto(Uint8List.fromList(utf8.encode('%PDF-1.4'))), throwsA(isA<SalesException>()));
      expect(sent, isNull);
      await expectLater(ItemApi(FakeDb(), userId: 'u').uploadPhoto(png), throwsA(isA<SalesException>()));
    });

    test('ean13 check digit', () => expect(ean13('400638133393'), '4006381333931'));
  });
}
