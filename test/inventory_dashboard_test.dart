import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/inventory/inventory_dashboard_api.dart';
import 'package:bridge_one/inventory/inventory_dashboard_screen.dart';
import 'package:bridge_one/sales/sales_access.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

final now = DateTime(2026, 12, 4, 10);

FakeDb stockDb({List<String> off = const [], List<Map<String, Object?>>? asked}) => FakeDb((sql, params) {
      if (sql.contains('FROM users')) {
        return [
          {'isMaster': true, 'allBusinessUnits': true, 'allOffices': true, 'allWarehouses': true, 'hideStockInSales': false},
        ];
      }
      if (sql.contains('"disabledModules"')) {
        return [
          {'disabledModules': off},
        ];
      }
      if (sql.contains('FROM business_units')) {
        return [
          {'id': 'b1', 'name': 'Mariners Group'},
        ];
      }
      if (sql.contains('FROM stock_entries')) {
        asked?.add(params);
        Map<String, dynamic> m(String? day, String category, String type, String source, double i, double o) => {'day': day, 'category': category, 'type': type, 'source': source, 'in': i, 'out': o};
        return [
          m(null, 'Foil', 'Raw Material', 'OPENING', 1000, 0),
          m('2026-12-01', 'Foil', 'Raw Material', 'PRODUCTION_CONSUMPTION', 0, 300),
          m('2026-12-02', 'Foil', 'Raw Material', 'PURCHASE_RECEIPT', 500, 0),
          m('2026-12-04', 'Foil', 'Raw Material', 'PRODUCTION_CONSUMPTION', 0, 100),
          m('2026-12-03', 'Jar', 'Packaging Material', 'PURCHASE_RECEIPT', 250.5, 0),
          m('2026-12-03', 'Cookies', 'Finished Goods', 'SALES_DELIVERY', 0, 50),
        ];
      }
      return const [];
    });

void main() {
  test('balance, valuation, transactions and coverage as the ERP works them out', () async {
    final asked = <Map<String, Object?>>[];
    final api = InventoryDashboardApi(stockDb(asked: asked), userId: 'u1', now: now);
    final d = await api.load(await api.scope(), from: DateTime(2026, 12), to: api.today);
    expect(asked.single, {'unit': 'b1', 'from': '2026-12-01', 'to': '2026-12-04'});
    expect([d.opening, d.inflow, d.outflow, d.closing], [1000, 750.5, 450, 1300.5]);
    // Finished Goods is below zero, so it is not in the valuation.
    expect(d.valuation, [(name: 'Raw Material', value: 1100.0), (name: 'Packaging Material', value: 250.5)]);
    expect(d.totalValuation, 1350.5);
    expect(d.transactions, [(name: 'Purchase', amount: 750.5), (name: 'Issue for Production', amount: -400.0), (name: 'Sales Delivery', amount: -50.0)]);
    expect(d.categories, ['Cookies', 'Foil', 'Jar']);
    // Foil: 400 out in 4 days = 100 a day; 700, 1200, 1200 and 1100 left.
    expect([for (final c in d.coverage('Foil')) c.days], [7, 12, 12, 11]);
    expect(d.coverage('Jar'), isEmpty);
  });

  test('refused when Inventory is off in the business unit, or the dates are the wrong way round', () async {
    await expectLater(InventoryDashboardApi(stockDb(off: ['inventory']), userId: 'u1').scope(), throwsA(isA<SalesException>().having((e) => e.message, 'message', 'Inventory is not used in Mariners Group.')));
    // Sales being off does not matter here.
    final api = InventoryDashboardApi(stockDb(off: ['sales']), userId: 'u1', now: now);
    final scope = await api.scope();
    await expectLater(api.load(scope, from: DateTime(2026, 12, 5), to: DateTime(2026, 12, 4)), throwsA(isA<SalesException>()));
  });

  testWidgets('the dashboard, its category picker and its filter', (tester) async {
    tester.view.physicalSize = const Size(1080, 4200);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final auth = AuthService(stockDb(), ApiClient())..user = AppUser(id: 'u1', name: 'A', phone: '01', role: 'USER', initials: 'A');
    await tester.pumpWidget(MaterialApp(home: InventoryDashboardScreen(auth: auth, now: now)));
    await tester.pumpAndSettle();
    expect(find.text('Inventory Balance'), findsOneWidget);
    expect(find.text('1,300.50'), findsOneWidget);
    expect(find.text('Top 05 · 01-12-2026 to 04-12-2026'), findsOneWidget);
    expect(find.text('-400.00'), findsOneWidget);
    expect(find.text('Select an item category to see coverage'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Jar'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'fo');
    await tester.pumpAndSettle();
    expect(find.text('Jar'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'foi');
    await tester.pumpAndSettle();
    expect(find.text('Jar'), findsNothing);
    await tester.tap(find.text('Foil'));
    await tester.pumpAndSettle();
    expect(find.text('11 days on 04-12-2026'), findsOneWidget);

    await tester.tap(find.byTooltip('Filter'));
    await tester.pumpAndSettle();
    expect(find.text('Dec 01, 2026'), findsOneWidget);
    expect(find.text('Dec 04, 2026'), findsOneWidget);
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(find.text('Inventory Balance'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
