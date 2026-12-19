import 'dart:convert';

import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/inventory/adjustment_api.dart';
import 'package:bridge_one/inventory/adjustment_screen.dart';
import 'package:bridge_one/inventory/transfer_request_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';
import 'transfer_request_test.dart' show now, pick, refused, transferDb;

typedef Saved = Map<String, Map<String, Object?>>;

Map<String, dynamic> row(String number, String type, {String status = 'PENDING', String? review}) => {
      'id': number,
      'number': number,
      'type': type,
      'date': DateTime.utc(2026, 12, 19),
      'made': DateTime(2026, 12, 19, 9),
      'status': status,
      'remarks': null,
      'review': review,
      'by': 'Karim',
      'action_by': null,
      'gl': null,
      'warehouse': 'FG Store',
      'office': 'SIP_Factory-Nalka',
      'lines': jsonEncode([
        {'item': 'i1', 'code': 'I1', 'name': 'Bun', 'uom': 'PCS', 'qty': -2, 'remarks': 'Lost | System 10 | Physical 8'},
      ]),
    };

/// On top of [transferDb]: 1,250.5 of i1 (Bun) in stock, or [stockNow] when saving.
class AdjustDb extends FakeDb {
  AdjustDb(this.saved, {this.rows = const [], this.stockNow = 1250.5});
  final Saved saved;
  final List<Map<String, dynamic>> rows;
  final double stockNow;
  late final _base = transferDb(saved: saved);

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    if (sql.contains("= 'STOCK_UPDATE' AND d.\"docDate\"")) return rows;
    if (sql.contains('split_part')) {
      return [
        {'reason': 'Rat damage'},
      ];
    }
    if (sql.contains('FROM accounts')) {
      return [
        {'id': 'a1', 'code': '5101', 'name': 'Wastage'},
      ];
    }
    if (sql.contains('FROM stock_entries') && params.containsKey('ids')) {
      return [
        {'item': 'i1', 'qty': stockNow},
      ];
    }
    return _base.query(sql, params);
  }
}

const bun = TransferItem(id: 'i1', code: 'I1', name: 'Bun', uom: 'PCS', category: 'Bread');

Future<void> openPage(WidgetTester tester, AdjustDb db, {String? scanned}) async {
  tester.view.physicalSize = const Size(1080, 5400);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final auth = AuthService(db, ApiClient())..user = AppUser(id: 'u1', name: 'A', phone: '01', role: 'USER', initials: 'A');
  await tester.pumpWidget(MaterialApp(home: AdjustmentScreen(auth: auth, now: now, scanner: (_) async => scanned)));
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, Finder f) async {
  await tester.tap(f);
  await tester.pumpAndSettle();
}

final qtyField = find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == '0');

void main() {
  late Saved saved;
  setUp(() => saved = {});
  AdjustmentApi api(AdjustDb db) => AdjustmentApi(db, userId: 'u1', now: now);
  AdjustmentInput input({bool dispose = false, String? warehouse = 'w1', AdjustmentGl? gl, double system = 1250.5, double physical = 1200, List<AdjustmentLine>? lines}) =>
      AdjustmentInput(dispose: dispose, date: DateTime(2026, 12, 19), warehouseId: warehouse, gl: gl, remarks: ' Count ', lines: lines ?? [AdjustmentLine(item: bun, system: system, physical: physical, reason: 'Lost')]);

  test('what is checked before saving', () {
    expect(AdjustmentApi.validate(input()), isNull);
    expect(AdjustmentApi.validate(input(warehouse: null)), 'Select the warehouse.');
    expect(AdjustmentApi.validate(input(lines: const [])), 'Add at least one item.');
    expect(AdjustmentApi.validate(input(physical: 1250.5)), 'Bun: the quantity does not change.');
    expect(AdjustmentApi.validate(input(physical: -1)), 'Bun: only 1250.5 in stock.');
    expect(AdjustmentApi.validate(input(dispose: true)), 'Select the dispose GL.');
    expect(AdjustmentApi.validate(input(dispose: true, gl: (id: 'a1', name: 'W'), physical: 1300)), 'Bun: only 1250.5 in stock.');
  });

  test('the difference is saved for approval; the stock is not touched', () async {
    final db = AdjustDb(saved), a = api(db), scope = await a.scope();
    final number = await a.create(scope, input());
    expect(number, startsWith('IA-'));
    expect([saved['doc']!['type'], saved['doc']!['wh'], saved['doc']!['remarks'], saved['doc']!['meta']], ['Stock Adjustment', 'w1', 'Count', null]);
    expect(jsonDecode(saved['lines']!['lines'] as String), [
      {'no': 1, 'item': 'i1', 'qty': -50.5, 'remarks': 'Lost | System 1250.5 | Physical 1200'},
    ]);
    expect(db._base.queries.where((q) => q.contains('INSERT INTO stock_entries')), isEmpty);
    await expectLater(a.create(scope, input(warehouse: 'zz')), refused('Warehouse not found.'));
  });

  test('a disposal is the ERP\'s "Damage", with its account', () async {
    final a = api(AdjustDb(saved));
    await a.create(await a.scope(), input(dispose: true, gl: (id: 'a1', name: '5101 - Wastage')));
    expect(saved['doc']!['type'], 'Damage');
    expect(jsonDecode(saved['doc']!['meta'] as String), {'disposeGlId': 'a1', 'disposeGl': '5101 - Wastage'});
  });

  test('a count against stock that moved meanwhile is refused', () async {
    final a = api(AdjustDb(saved, stockNow: 1240));
    await expectLater(a.create(await a.scope(), input()), refused('The stock of Bun is now 1240, not 1250.5. Remove it and add it again.'));
    expect(saved.containsKey('doc'), isFalse);
  });

  testWidgets('list, filter and details', (tester) async {
    await openPage(tester, AdjustDb(saved, rows: [row('IA-1', 'Stock Adjustment'), row('IA-2', 'Damage', status: 'COMPLETED'), row('IA-3', 'Stock Audit', review: 'Stage 1 approved')]));
    expect([find.text('Pending'), find.text('Approved'), find.text('In Review')], everyElement(findsOneWidget));
    await tap(tester, find.byTooltip('Filter'));
    await pick(tester, 'Type', 'Dispose');
    await tap(tester, find.text('View').last);
    expect(find.text('IA-2'), findsOneWidget);
    expect(find.text('IA-1'), findsNothing);
    await tap(tester, find.text('View'));
    expect(find.text('-2.00 PCS'), findsOneWidget);
    expect(find.text('Lost · System 10 · Physical 8'), findsOneWidget);
  });

  testWidgets('a stock adjustment from the form', (tester) async {
    await openPage(tester, AdjustDb(saved));
    expect(find.text('No adjustments'), findsOneWidget);
    await tap(tester, find.text('Create'));
    await tap(tester, find.text('Stock Adjustment').last);
    await pick(tester, 'Office', 'SIP_Factory-Nalka');
    await pick(tester, 'Warehouse', 'FG Store');
    await pick(tester, 'Item', 'Bun');
    expect(find.text('1,250.50 PCS'), findsOneWidget);
    await tester.enterText(qtyField, '1250.5');
    await tap(tester, find.text('Add'));
    expect(find.text('The physical stock is the same as the system stock.'), findsOneWidget);
    await tester.enterText(qtyField, '1260');
    await tap(tester, find.byTooltip('New Reason'));
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'Found');
    await tap(tester, find.descendant(of: find.byType(AlertDialog), matching: find.text('Add')));
    await tap(tester, find.text('Add'));
    expect(find.text('+9.50 PCS'), findsOneWidget);
    await tap(tester, find.text('Save'));
    expect((jsonDecode(saved['lines']!['lines'] as String) as List).single, containsPair('remarks', 'Found | System 1250.5 | Physical 1260'));
    expect(find.textContaining('saved.'), findsOneWidget);
  });

  testWidgets('a disposal by scan cannot exceed the stock', (tester) async {
    await openPage(tester, AdjustDb(saved), scanned: 'I1');
    await tap(tester, find.text('Create'));
    await tap(tester, find.text('Dispose'));
    expect(find.text('Reason'), findsNothing);
    await pick(tester, 'Office', 'SIP_Factory-Nalka');
    await pick(tester, 'Warehouse', 'FG Store');
    await pick(tester, 'Dispose GL', '5101 - Wastage');
    await tap(tester, find.byTooltip('Scan Item'));
    expect(find.text('I1 - Bun'), findsOneWidget);
    await tester.enterText(qtyField, '2000');
    await tap(tester, find.text('Add'));
    expect(find.text('Only 1,250.50 PCS in stock.'), findsOneWidget);
    await tester.enterText(qtyField, '50');
    await tap(tester, find.text('Add'));
    await tap(tester, find.text('Save'));
    expect((jsonDecode(saved['lines']!['lines'] as String) as List).single, containsPair('qty', -50));
    expect(saved['doc']!['type'], 'Damage');
  });
}
