import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/app_icons.dart';
import 'package:bridge_one/sales/sales_access.dart';
import 'package:bridge_one/sales/sales_dashboard_api.dart';
import 'package:bridge_one/sales/sales_dashboard_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

/// A dashboard with fixed figures for Mariners Group.
class FakeDashboardApi extends SalesDashboardApi {
  FakeDashboardApi({this.empty = false}) : super(FakeDb(), userId: 'u1');
  final bool empty;

  @override
  Future<SalesScope> scope() async => const SalesScope(unit: (id: 'b1', name: 'Mariners Group'), offices: [(id: 'o1', name: 'Head Office')], officeAccess: null, area: null);

  @override
  Future<SalesDashboard> load(SalesScope scope, {required DateTime from, required DateTime to, String? officeId}) async => SalesDashboard(
        from: DateTime(2026, 12, 1),
        to: DateTime(2026, 12, 23),
        sales: empty ? 0 : 1250000,
        monthSales: empty ? 0 : 980000.5,
        collection: empty ? 0 : 625000,
        target: empty ? 0 : 2000000,
        achieved: empty ? 0 : 1250000,
        salesPersons: empty ? const [] : const [TargetRow(name: 'Md. Karim', designation: 'SR', target: 1000000, achieved: 750000)],
        overdue: empty ? const [] : const [OverdueRow(name: 'Rahim Store', overdue: 50000, due: 12000)],
        dueToday: const [],
        topItems: empty ? const [] : const [RankedEntry(name: 'Soap 100g', amount: 300000, qty: 1200), RankedEntry(name: 'Shampoo 200ml', amount: 150000, qty: 400)],
        topCustomers: empty ? const [] : const [RankedEntry(name: 'Rahim Store', detail: 'Bogura', amount: 200000, qty: 0)],
        topSalesPersons: const [],
      );
}

void main() {
  setUpAll(() async => AppIcons.load());

  Future<void> show(WidgetTester tester, FakeDashboardApi api) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final auth = AuthService(FakeDb(), ApiClient())..user = AppUser(id: 'u1', name: 'A', phone: '1', role: 'STAFF', initials: 'A');
    await tester.pumpWidget(MaterialApp(home: SalesDashboardScreen(auth: auth, api: api)));
    await tester.pumpAndSettle();
  }

  testWidgets('the dashboard shows the totals, the target and the top lists', (tester) async {
    await show(tester, FakeDashboardApi());
    expect(find.text('Sales Dashboard'), findsOneWidget);
    expect(find.text('৳ 12,50,000.00'), findsOneWidget);
    expect(find.text('Mariners Group · All offices'), findsOneWidget);
    expect(find.text('9,80,000.50'), findsOneWidget);
    expect(find.text('50% of sales'), findsOneWidget);
    expect(find.text('63%'), findsOneWidget);
    expect(find.text('7,50,000.00 to go'), findsOneWidget);
    expect(find.text('1 customer'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Soap 100g'), 300);
    expect(find.text('1200 Qty'), findsOneWidget);
  });

  testWidgets('with nothing in the range the cards say so', (tester) async {
    await show(tester, FakeDashboardApi(empty: true));
    expect(find.text('No target set'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Top 10 Salesforce'), 300);
    expect(find.text('No Data Found'), findsWidgets);
  });
}
