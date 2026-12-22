import 'package:bridge_one/core/theme.dart';
import 'package:bridge_one/purchase/receive_api.dart';
import 'package:bridge_one/purchase/receive_form_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';
import 'quotation_test.dart' show settle, tap;

const scope = SalesScope(unit: (id: 'u', name: 'MG'), offices: [(id: 'o1', name: 'MG Factory')], officeAccess: null, area: null, actions: {'view', 'create'});

class FakeOrders extends PurchaseOrderApi {
  FakeOrders() : super(FakeDb(), userId: 'u1', now: DateTime(2026, 12, 21));
  @override
  Future<PoOptions> options(SalesScope scope) async => const PoOptions(
        offices: [(id: 'o1', name: 'MG Factory', address: null)],
        warehouses: [(id: 'w1', name: 'Main WH', officeId: 'o1')],
        suppliers: [(id: 's1', code: 'S1', name: 'Vai Vai Traders', phone: null, address: null)],
        items: [
          PoItem(id: 'i1', code: 'RM-1', name: 'Palm Oil', uom: 'KG', cost: 170, vatPercent: 0, itemType: 'Raw Material'),
          PoItem(id: 'i2', code: 'SV-1', name: 'Machine Repair', uom: 'JOB', cost: 500, vatPercent: 0, itemType: 'Service'),
        ],
        categories: [],
        projects: [],
        requisitions: [],
        terms: [],
      );
  @override
  Future<bool> mayAddSupplier() async => false;
}

class FakeReceipts extends GoodsReceiptApi {
  FakeReceipts() : super(FakeDb(), userId: 'u1', now: DateTime(2026, 12, 21));
  final saved = <PoInput>[];
  late final _orders = FakeOrders();
  @override
  PurchaseOrderApi get orders => _orders;
  @override
  Future<({String id, String number, String status, String order})> directReceive(SalesScope scope, PoInput order, ReceiveInput input) async {
    saved.add(order);
    return (id: 'g1', number: 'GRN-1', status: 'RECEIVED', order: 'PO-1');
  }
}

Future<void> pick(WidgetTester t, String shown, String option) async {
  await tap(t, find.text(shown).first);
  await tap(t, find.text(option).last);
}

void main() {
  test('the line remarks carry the type unless it is an inventory item', () {
    expect(lineTypes, ['Inventory Item', 'Asset Item', 'Service Item']);
    expect(lineNote(type: 'Inventory Item', brand: 'X', desc: 'Grade A'), 'Brand: X | Grade A');
    expect(lineNote(type: 'Asset Item', desc: 'For line 2'), 'Type: Asset Item | For line 2');
    expect(lineNote(type: 'Service Item'), 'Type: Service Item');
  });

  testWidgets('each item gets its type and a typed description', (t) async {
    t.view.physicalSize = const Size(400, 3200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = FakeReceipts();
    await t.pumpWidget(MaterialApp(theme: buildTheme(), home: DirectReceiveScreen(api: api, scope: scope)));
    await settle(t);
    expect(find.text('Item Type'), findsNothing);

    await pick(t, 'Select Supplier', 'Vai Vai Traders');

    // An asset with a description.
    await pick(t, 'Inventory Item', 'Asset Item');
    await pick(t, 'Select / Search Item', 'RM-1 - Palm Oil');
    expect(t.widget<TextField>(find.byKey(const Key('line-desc'))).controller!.text, '');
    await t.enterText(find.byKey(const Key('line-desc')), 'Spare drum for line 2');
    await tap(t, find.text('Add Item').last);
    expect(find.text('Asset Item'), findsWidgets);
    expect(find.text('Spare drum for line 2'), findsOneWidget);

    // A service item picks Service Item by itself; the type goes back to Inventory Item after adding.
    await pick(t, 'Select / Search Item', 'SV-1 - Machine Repair');
    await tap(t, find.text('Add Item').last);
    expect(find.text('Service Item'), findsWidgets);

    await tap(t, find.text('Receive').last);
    final lines = api.saved.single.lines;
    expect(lines.map((l) => l.remarks).toList(), ['Type: Asset Item | Spare drum for line 2', 'Type: Service Item']);
    expect(t.takeException(), isNull);
  });
}
