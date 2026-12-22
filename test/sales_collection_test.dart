import 'package:bridge_one/core/theme.dart';
import 'package:bridge_one/sales/collection_api.dart';
import 'package:bridge_one/sales/due_collection_form_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';
import 'quotation_test.dart' show scopeWith, settle, tap;

DueInvoice invoice(String id, String number, double due, {DateTime? date, String? billId}) => DueInvoice(
      deliveryId: id,
      number: number,
      date: date ?? DateTime(2026, 12, 1),
      dueDate: date ?? DateTime(2026, 12, 1),
      overdueDays: 0,
      officeId: 'o1',
      office: 'Office',
      customerId: 'c1',
      customerCode: 'C1',
      customer: 'Fashion World',
      totalAmount: due,
      returnedAmount: 0,
      collectedAmount: 0,
      due: due,
      billId: billId,
    );

class FakeCollections extends SalesCollectionApi {
  FakeCollections() : super(FakeDb(), userId: 'u1', now: DateTime(2026, 12, 21));
  final saved = <DueCollectionInput>[];

  @override
  Future<CollectionMasters> collectionMasters(SalesScope scope) async => const CollectionMasters(
        salesPersons: [(id: 'sp1', name: 'Rahim SR')],
        accounts: [(id: 'g1', code: '5001', name: 'Bank Charges')],
        wallets: [CollectionWallet(id: 'w1', name: 'bKash', isMfs: true, isReferenceRequired: true, commissionPercent: 1.5, glAccountId: 'g1')],
      );
  @override
  Future<List<DueInvoice>> dueInvoices(SalesScope scope, {required String customerId, String? officeId, bool notSubmitted = false}) async => [
        invoice('d2', 'SD-2', 300, date: DateTime(2026, 12, 5)),
        invoice('d1', 'SD-1', 500, date: DateTime(2026, 12, 1), billId: 'b1'),
      ];
  @override
  Future<List<({String id, String number})>> createDueCollection(SalesScope scope, DueCollectionInput input) async {
    saved.add(input);
    return [(id: 'r1', number: 'CR-1')];
  }
}

Future<void> open(WidgetTester t, FakeCollections api, {BillRow? bill}) async {
  t.view.physicalSize = const Size(400, 1900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: buildTheme(),
    home: DueCollectionFormScreen(api: api, scope: scopeWith(), customer: (id: 'c1', label: 'C1 - Fashion World'), bill: bill),
  ));
  await settle(t);
}

Future<void> scrollTo(WidgetTester t, Finder f) => t.dragUntilVisible(f, find.byType(ListView).first, const Offset(0, -250));

void main() {
  testWidgets('a smaller amount is spread over the oldest invoice first; cash needs its type', (t) async {
    final api = FakeCollections();
    await open(t, api);
    await scrollTo(t, find.text('Select all'));
    await tap(t, find.text('Select all'));
    expect(t.widget<TextField>(find.byKey(const ValueKey('collect-amount'))).controller!.text, '800');
    await t.enterText(find.byKey(const ValueKey('collect-amount')), '600');
    await tap(t, find.text('Add'));
    // SD-1 (1 Dec) gets its full 500, SD-2 the other 100.
    await scrollTo(t, find.byKey(const ValueKey('row-SD-2')));
    expect(t.widget<TextField>(find.byKey(const ValueKey('row-SD-1'))).controller!.text, '500');
    expect(t.widget<TextField>(find.byKey(const ValueKey('row-SD-2'))).controller!.text, '100');

    await tap(t, find.text('Save'));
    expect(find.text('Select the cash type.'), findsOneWidget);
    expect(api.saved, isEmpty);
    await t.pump(const Duration(seconds: 5));

    await t.dragUntilVisible(find.byKey(const ValueKey('collect-cash-type')), find.byType(ListView).first, const Offset(0, 250));
    await tap(t, find.byKey(const ValueKey('collect-cash-type')));
    await tap(t, find.text('Cash in Hand').last);
    await tap(t, find.text('Save'));
    expect(find.text('Do you want to collect ৳ 600.00 on selected 2 invoices?'), findsOneWidget);
    await tap(t, find.text('Yes'));

    final input = api.saved.single;
    expect((input.method, input.cashType, input.officeId, input.total), ('CASH', 'Cash in Hand', 'o1', 600.0));
    expect(input.rows.single.allocations.map((a) => '${a.deliveryId}:${a.amount}').join(','), 'd1:500.0,d2:100.0');
    expect(t.takeException(), isNull);
  });

  testWidgets('a bill starts with its invoices; a wallet sets mobile banking and needs the ref no', (t) async {
    final api = FakeCollections();
    await open(t, api, bill: BillRow(id: 'b1', number: 'BL-1', date: DateTime(2026, 12, 2), billType: 'NORMAL', office: 'Office', invoices: 1, billAmount: 500, due: 500, collected: 0));
    expect(find.text('Collect BL-1'), findsOneWidget);
    await scrollTo(t, find.byKey(const ValueKey('row-SD-1')));
    expect(t.widget<TextField>(find.byKey(const ValueKey('row-SD-1'))).controller!.text, '500');
    await t.dragUntilVisible(find.text('No wallet'), find.byType(ListView).first, const Offset(0, 250));
    await tap(t, find.text('No wallet'));
    await tap(t, find.text('bKash').last);
    expect(find.text('Mobile Banking'), findsOneWidget);
    await tap(t, find.text('Save'));
    expect(find.text('Enter the transaction / reference no for bKash.'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    await t.pump(const Duration(seconds: 1));
    await t.enterText(find.byKey(const ValueKey('collect-Transaction / Ref No')), 'TX99');
    await tap(t, find.text('Save'));
    await tap(t, find.text('Yes'));
    final input = api.saved.single;
    expect((input.method, input.walletId, input.bankName, input.reference, input.adjustAccountId), ('MOBILE_BANKING', 'w1', 'bKash', 'TX99', 'g1'));
    expect(t.takeException(), isNull);
  });

  test('the ERP checks on a due collection', () {
    DueCollectionInput input({String method = 'BANK', String? cashType, List<BankDeduction> deductions = const [], List<DueAllocation>? allocations}) => DueCollectionInput(
          officeId: 'o1',
          collectionDate: DateTime(2026, 12, 21),
          method: method,
          cashType: cashType,
          deductions: deductions,
          rows: [(customerId: 'c1', allocations: allocations ?? const [(deliveryId: 'd1', amount: 100)])],
        );
    expect(SalesCollectionApi.validateDue(input()), isNull);
    expect(SalesCollectionApi.validateDue(input(method: 'CASH')), 'Select the cash type.');
    expect(SalesCollectionApi.validateDue(input(deductions: const [(expense: 'Charge', accountId: 'g1', amount: 100)])), 'Bank deductions must be less than the collected amount.');
    expect(SalesCollectionApi.validateDue(input(allocations: const [(deliveryId: 'd1', amount: 50), (deliveryId: 'd1', amount: 50)])), 'An invoice appears twice.');
    expect(SalesCollectionApi.validateDue(input(allocations: const [(deliveryId: 'd1', amount: 0)])), 'Collect amount must be more than 0.');
  });

  test('saving: one receipt per customer, an amount over the due is refused', () async {
    final writes = <String>[];
    Future<List<Map<String, dynamic>>> answer(String sql, Map<String, Object?> p) async {
      if (sql.contains('FROM offices WHERE id = @id::uuid AND')) return [{'?column?': 1}];
      if (sql.contains('AS "inArea" FROM customers')) return [for (final id in p['ids'] as List) {'id': id, 'inArea': true}];
      if (sql.contains('FROM sales_deliveries d JOIN customers')) {
        final c = p['customer'];
        return [
          {'id': c == 'c1' ? 'd1' : 'd9', 'number': c == 'c1' ? 'SD-1' : 'SD-9', 'challanNo': null, 'date': '2026-12-01', 'dueDate': '2026-12-01', 'total': 500.0, 'customerId': c, 'officeId': 'o1', 'office': 'O', 'salesPerson': null, 'code': 'C', 'customer': 'X', 'phone': null, 'returned': 0, 'collected': 0, 'billId': null, 'billNumber': null},
        ];
      }
      if (sql.contains('FROM accounts')) return [{'n': 0}];
      if (sql.contains('SELECT code, name FROM offices')) return [{'code': 'MG', 'name': 'MG'}];
      if (sql.contains('INSERT INTO document_sequences')) return [{'lastNumber': writes.where((w) => w.contains('sales_collections')).length + 1}];
      if (sql.trimLeft().startsWith('INSERT')) {
        writes.add(sql.trimLeft().split('(').first);
        return [{'id': 'r${writes.length}'}];
      }
      return [];
    }

    final db = FakeDb((sql, p) => throw UnimplementedError());
    final api = SalesCollectionApi(db, userId: 'u1', query: (sql, [p = const {}]) => answer(sql, p), now: DateTime(2026, 12, 21));
    final ok = DueCollectionInput(
      officeId: 'o1',
      collectionDate: DateTime(2026, 12, 21),
      method: 'BANK',
      deductions: const [(expense: 'Charge', accountId: 'g1', amount: 10)],
      rows: const [
        (customerId: 'c1', allocations: [(deliveryId: 'd1', amount: 200)]),
        (customerId: 'c2', allocations: [(deliveryId: 'd9', amount: 300)]),
      ],
    );
    final scope = scopeWith(actions: {'view', 'create'});
    try {
      await api.createDueCollection(scope, ok);
      fail('the GL check should run');
    } on SalesException catch (e) {
      // The fake has no accounts: the GL head is refused before anything is written.
      expect(e.message, 'Select an active GL account (not a group).');
      expect(writes, isEmpty);
    }
    final noDeduction = DueCollectionInput(officeId: 'o1', collectionDate: DateTime(2026, 12, 21), method: 'BANK', rows: ok.rows);
    final saved = await api.createDueCollection(scope, noDeduction);
    expect(saved.map((s) => s.number).join(','), 'CR-1100261200001,CR-1100261200002');
    expect(writes.where((w) => w.contains('sales_collections ')).length, 2);
    expect(writes.where((w) => w.contains('sales_collection_allocations')).length, 2);

    final over = DueCollectionInput(officeId: 'o1', collectionDate: DateTime(2026, 12, 21), method: 'BANK', rows: const [(customerId: 'c1', allocations: [(deliveryId: 'd1', amount: 501)])]);
    expect(() => api.createDueCollection(scope, over), throwsA(isA<SalesException>().having((e) => e.message, 'message', 'SD-1: only 500.00 is due.')));
    expect(() => api.createDueCollection(scopeWith(actions: {'view'}), noDeduction), throwsA(isA<SalesException>()));
  });
}
