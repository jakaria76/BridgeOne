import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/rtm/collection_api.dart';
import 'package:bridge_one/rtm/collection_screen.dart';
import 'package:bridge_one/rtm/outlet_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Sunday 13 Dec 2026, 10:00 in Dhaka.
final now = DateTime.utc(2026, 12, 13, 4);

Map<String, dynamic> node(String id, String name, String layer, String? parent) => {
  'id': id,
  'name': name,
  'code': id.toUpperCase(),
  'parentId': parent,
  'officeId': null,
  'layerCode': layer,
  'layerName': {'TER': 'Territory', 'BP': 'Base Point', 'RTE': 'Route', 'MKT': 'Market'}[layer],
};

Map<String, dynamic> outlet(String id, String name, {double delivered = 0, double collected = 0, double due = 0, int count = 0, double today = 0}) => {
  'id': id,
  'code': 'OUT-$id',
  'name': name,
  'phone': '01335149009',
  'distributor': 'D001 · Bogura Traders',
  'areaIds': 'm9,m1',
  'delivered': delivered,
  'collected': collected,
  'collectionCount': count,
  'todayCollected': today,
  'due': due,
  'collectionSr': count > 0 ? 'Rafiq Hasan' : null,
  'deliverySr': id == 'o2' ? 'Md. Abdul Momin' : null,
};

/// SR e1 on Base Point bp1 › Route r1 › Market m1. Outlets: o1 owes 1000 of today's 1000
/// invoice; o2 paid 300 of 500 (owes 200); o3 paid everything; o4 has nothing at all.
class CollectionDb extends Database {
  CollectionDb({this.owes = 1000, this.features = const {}}) : super(url: 'postgresql://t:t@t/t');
  final double owes;
  final Map<String, String> features;
  final writes = <(String, Map<String, Object?>)>[];
  Map<String, Object?>? sheetParams;
  Map<String, Object?>? outletParams;

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    if (sql.contains('SELECT "isMaster" FROM users')) return [{'isMaster': true}];
    if (sql.contains('FROM employees e JOIN offices o')) {
      return [
        {'id': 'e1', 'employeeCode': '50067', 'name': 'Md. Abdul Momin', 'designation': 'SR', 'isActive': true, 'officeId': 'o1', 'businessUnitId': 'bu1'},
      ];
    }
    if (sql.contains('FROM sales_territory_nodes n JOIN sales_territory_layers')) {
      return [node('t1', 'Bogura Territory', 'TER', null), node('bp1', 'Bogura Sadar', 'BP', 't1'), node('bp2', 'Sherpur', 'BP', 't1'), node('r1', 'Colony', 'RTE', 'bp1'), node('m1', 'Niscintopur', 'MKT', 'r1')];
    }
    // The sales force: the SR on Base Point bp1 covers its routes and markets; the TSM on the
    // Territory does not.
    if (sql.contains('JOIN employees e ON e.id = t."employeeId"')) {
      return [
        {'nodeId': 'bp1', 'id': 'e1', 'name': 'Md. Abdul Momin'},
        {'nodeId': 't1', 'id': 'e2', 'name': 'TSM Karim'},
      ];
    }
    if (sql.contains('FROM sales_territory_employees')) {
      return [
        {'nodeId': 'bp1'},
      ];
    }
    if (sql.contains('SELECT o.id, o.code, o.name FROM rtm_outlets o')) {
      outletParams = params;
      return [
        {'id': 'o1', 'code': 'OUT-o1', 'name': 'Mariner group'},
        {'id': 'o2', 'code': 'OUT-o2', 'name': 'Momin Store'},
      ];
    }
    if (sql.contains('"collectionCount"')) {
      sheetParams = params;
      return [outlet('o1', 'Mariner group', delivered: 1000, due: owes), outlet('o2', 'Momin Store', delivered: 500, collected: 300, due: 200, count: 2, today: 300), outlet('o3', 'Rahim Traders', delivered: 400, collected: 400, count: 1), outlet('o4', 'Quiet Shop')];
    }
    if (sql.contains('upper(o.code) = upper(@code)')) {
      return params['code'] == 'OUT-o1'
          ? [
              {'id': 'o1', 'code': 'OUT-o1', 'name': 'Mariner group', 'mainNode': 'm1'},
            ]
          : const [];
    }
    if (sql.contains('SELECT o.id, o.name, o."distributorId" FROM rtm_outlets o')) {
      return [
        {'id': params['id'], 'name': 'Mariner group', 'distributorId': 'd1'},
      ];
    }
    if (sql.contains('FROM rtm_settings')) {
      final v = features[(params['key'] as String).replaceFirst('feature.', '')];
      return v == null
          ? const []
          : [
              {'value': v},
            ];
    }
    if (sql.contains('FROM rtm_deliveries')) {
      return [
        {'balance': owes},
      ];
    }
    if (sql.contains('LEFT JOIN offices f')) {
      return [
        {'code': null, 'name': 'HO-Sales and Marketing'},
      ];
    }
    if (sql.contains('INSERT INTO document_sequences')) {
      return [
        {'lastNumber': 4},
      ];
    }
    if (sql.contains('LEFT JOIN employees e ON e.id = x."srId"')) {
      return [
        {'id': 'c2', 'number': 'RC-1104261200002', 'collectionDate': DateTime.utc(2026, 12, 13), 'amount': 300.0, 'method': 'MFS', 'reference': 'TX9', 'remarks': null, 'status': 'COMPLETED', 'srId': 'e1', 'sr': 'Md. Abdul Momin'},
        {'id': 'c1', 'number': 'RC-1104261200001', 'collectionDate': DateTime.utc(2026, 12, 10), 'amount': 100.0, 'method': 'CASH', 'reference': null, 'remarks': null, 'status': 'COMPLETED', 'srId': 'e1', 'sr': 'Md. Abdul Momin'},
      ];
    }
    if (sql.contains('SELECT id, number, "outletId", "srId"')) {
      final old = params['id'] == 'c1';
      return [
        {'id': params['id'], 'number': old ? 'RC-1104261200001' : 'RC-1104261200002', 'outletId': 'o2', 'srId': 'e1', 'collectionDate': old ? DateTime.utc(2026, 12, 10) : DateTime.utc(2026, 12, 13), 'status': 'COMPLETED'},
      ];
    }
    if (sql.contains('INSERT') || sql.contains('UPDATE') || sql.contains('DELETE')) writes.add((sql, params));
    return const [];
  }

  @override
  Future<T> inTransaction<T>(Future<T> Function(Query q) fn) => fn(query);

  List<Map<String, Object?>> written(String table) => [
    for (final (sql, p) in writes)
      if (sql.contains(table)) p,
  ];
}

CollectionApi api(CollectionDb db) => CollectionApi(db, userId: 'u1', userName: 'Md. Abdul Momin', now: now);

void main() {
  test('periods: today, this week (from Saturday), this month, this year', () {
    final day = DateTime.utc(2026, 12, 13);
    expect(periodRange(CollectionPeriod.all, day), (from: null, to: null));
    expect(periodRange(CollectionPeriod.today, day), (from: day, to: day));
    expect(periodRange(CollectionPeriod.week, day).from, DateTime.utc(2026, 12, 12));
    expect(periodRange(CollectionPeriod.week, DateTime.utc(2026, 12, 12)).from, DateTime.utc(2026, 12, 12));
    expect(periodRange(CollectionPeriod.week, DateTime.utc(2026, 12, 18)).from, DateTime.utc(2026, 12, 12));
    expect(periodRange(CollectionPeriod.month, day).from, DateTime.utc(2026, 12));
    expect(periodRange(CollectionPeriod.year, day).from, DateTime.utc(2026));
  });

  test('the sheet: invoice, collected, rest and due per outlet, with the filters', () async {
    final db = CollectionDb();
    final rows = await api(db).sheet('bp1', period: CollectionPeriod.month);
    expect(db.sheetParams!['from'], DateTime.utc(2026, 12));
    expect(db.sheetParams!['nodes'], unorderedEquals(['bp1', 'r1', 'm1']));
    expect(rows.map((r) => r.name), ['Mariner group', 'Momin Store', 'Rahim Traders'], reason: 'Quiet Shop had nothing');
    expect(rows.map((r) => (r.rest, r.status)), [(1000.0, PayStatus.unpaid), (200.0, PayStatus.partly), (0.0, PayStatus.paid)]);
    expect(rows.first.area, 'Bogura Sadar › Colony › Niscintopur', reason: 'its first area inside the picked one');
    expect(rows.map((r) => r.sr), ['Md. Abdul Momin', 'Md. Abdul Momin', 'Rafiq Hasan'], reason: 'the covering SR, who delivered, who collected');
    expect(db.sheetParams!['outlet'], isNull);

    await api(db).sheet('bp1', outletId: 'o2');
    expect(db.sheetParams!['outlet'], 'o2');
    expect((await api(db).outlets('r1')).map((o) => o.name), ['Mariner group', 'Momin Store']);
    expect(db.outletParams!['nodes'], unorderedEquals(['r1', 'm1']));

    expect((await api(db).sheet('bp1', type: CollectionType.due)).map((r) => r.name), ['Mariner group', 'Momin Store']);
    expect((await api(db).sheet('bp1', status: PayStatus.paid)).map((r) => r.name), ['Rahim Traders']);
    await expectLater(api(db).sheet('bp2'), throwsA(isA<OutletException>()));
  });

  test('collect: a money receipt of today, at most what the outlet owes', () async {
    final db = CollectionDb();
    final saved = await api(db).collect('o1', amount: 400, method: 'MFS', reference: ' TX55 ', remarks: 'bKash');
    expect(saved, (number: 'RC-1104261200004', due: 600.0));
    expect(db.written('rtm_collections').single, allOf(containsPair('amount', 400.0), containsPair('method', 'MFS'), containsPair('reference', 'TX55'), containsPair('remarks', 'bKash'), containsPair('sr', 'e1'), containsPair('day', DateTime.utc(2026, 12, 13)), containsPair('distributor', 'd1')));

    Future<void> fails(CollectionDb db, Future<void> Function(CollectionApi a) fn, String text) => expectLater(fn(api(db)), throwsA(isA<OutletException>().having((e) => e.message, 'm', contains(text))));
    await fails(CollectionDb(), (a) => a.collect('o1', amount: 1500), 'owes 1000.00; collect at most that');
    await fails(CollectionDb(owes: 0), (a) => a.collect('o1', amount: 10), 'owes nothing');
    await fails(CollectionDb(), (a) => a.collect('o1', amount: 10, method: 'CHEQUE'), 'need a reference');
    await fails(CollectionDb(), (a) => a.collect('o1', amount: 0), 'Enter the amount');
    await fails(CollectionDb(features: {'orderCreateAboveSrLevel': 'false'}), (a) => a.collect('o1', amount: 10), 'can create collections in this branch');
  });

  test("collections of the period; only the SR's own of today can be cancelled", () async {
    final db = CollectionDb();
    final rows = await api(db).collections('o2');
    expect(rows.map((c) => (c.number, c.canCancel)), [('RC-1104261200002', true), ('RC-1104261200001', false)]);
    expect(await api(db).cancel('c2'), 'RC-1104261200002');
    expect(db.written('UPDATE rtm_collections').single, containsPair('id', 'c2'));
    await expectLater(api(db).cancel('c1'), throwsA(isA<OutletException>().having((e) => e.message, 'm', contains('Only your own collection of today'))));
  });

  test('a scanned outlet code finds the outlet with its Base Point, Route and Market', () async {
    final found = await api(CollectionDb()).findOutlet(' OUT-o1 ');
    expect(found.outletId, 'o1');
    expect(found.path, ['bp1', 'r1', 'm1']);
    await expectLater(api(CollectionDb()).findOutlet('OUT-zz'), throwsA(isA<OutletException>().having((e) => e.message, 'm', 'No outlet OUT-zz in your area.')));
  });

  testWidgets('Retail Collection: View, totals, Collect and scanning an outlet', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final db = CollectionDb();
    final auth = AuthService(db, ApiClient())..user = AppUser(id: 'u1', name: 'Md. Abdul Momin', phone: '01700000000', role: 'SR', initials: 'AM');
    await tester.pumpWidget(
      MaterialApp(
        home: RetailCollectionScreen(auth: auth, now: now, scanner: (_) async => 'OUT-o1'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Bogura Sadar'), findsOneWidget);
    expect(find.text('Regular'), findsOneWidget);
    expect(find.text('No collection data available'), findsOneWidget);
    expect(find.text('Select filters and tap View to load data.'), findsOneWidget);
    expect(db.sheetParams, isNull, reason: 'nothing loads before View');

    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(find.text('৳300.00'), findsOneWidget, reason: "today's collection");
    expect(find.text('৳1,900.00'), findsOneWidget, reason: 'total invoice');
    expect(find.text('৳700.00'), findsOneWidget, reason: 'total collection');
    expect(find.text('৳1,200.00'), findsOneWidget, reason: 'total remaining');

    await tester.ensureVisible(find.byKey(const ValueKey('collection-search')));
    await tester.enterText(find.byKey(const ValueKey('collection-search')), 'rahim');
    await tester.pumpAndSettle();
    expect(find.text('Rahim Traders'), findsOneWidget);
    expect(find.text('Mariner group'), findsNothing);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('Mariner group'), findsOneWidget);

    await tester.ensureVisible(find.text('Outlet'));
    await tester.tap(find.text('Outlet'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OUT-o2 · Momin Store'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('View'));
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(db.sheetParams!['outlet'], 'o2');
    await tester.scrollUntilVisible(find.text('OUT-o2 · Momin Store'), -300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('OUT-o2 · Momin Store'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('This Month'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('This Month'));
    await tester.pumpAndSettle();
    expect(db.sheetParams!['from'], DateTime.utc(2026, 12));

    await tester.ensureVisible(find.text('Collect').first);
    await tester.tap(find.text('Collect').first);
    await tester.pumpAndSettle();
    expect(find.text('Collect · Mariner group'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('collect-amount')), '250');
    await tester.tap(find.widgetWithText(FilledButton, 'Collect').last);
    await tester.pumpAndSettle();
    expect(db.written('rtm_collections').single, containsPair('amount', 250.0));
    expect(find.text('RC-1104261200004 saved.'), findsOneWidget);

    await tester.scrollUntilVisible(find.byTooltip('Scan outlet code'), -300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byTooltip('Scan outlet code'));
    await tester.pumpAndSettle();
    expect(find.text('Collect · Mariner group'), findsOneWidget, reason: 'the scanned outlet opens Collect');
  });
}
