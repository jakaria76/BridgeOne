import 'dart:convert';

import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/inventory/gate_api.dart';
import 'package:bridge_one/inventory/gate_screen.dart';
import 'package:bridge_one/inventory/transfer_request_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';
import 'transfer_request_test.dart' show now, pick, refused, transferDb;

typedef Saved = Map<String, Map<String, Object?>>;

Map<String, dynamic> entry(String number, String kind, {String status = 'COMPLETED', String? party, String? reference, Map<String, String> meta = const {}, double? qty}) => {
      'id': number,
      'number': number,
      'kind': kind,
      'date': DateTime.utc(2026, 12, 19),
      'at': DateTime(2026, 12, 19, 9, 5),
      'left_at': status == 'COMPLETED' ? DateTime(2026, 12, 19, 15, 30) : null,
      'status': status,
      'party': party,
      'reference': reference,
      'remarks': null,
      'by': 'Karim',
      'meta': jsonEncode(meta),
      'lines': qty == null
          ? null
          : jsonEncode([
              {'item': 'i1', 'code': 'I1', 'name': 'Bun', 'uom': 'PCS', 'qty': qty, 'remarks': null},
            ]),
    };

/// On top of [transferDb]: [rows] are the gate entries; PO-1 asks 10 of i1 and 5 of i3, of
/// which [passed] came through the gate before.
class GateDb extends FakeDb {
  GateDb({this.rows = const [], Saved? saved, this.passed = const {}, this.closes = true}) : saved = saved ?? {};
  final List<Map<String, dynamic>> rows;
  final Saved saved;
  final Map<String, double> passed;

  /// Marking an exit finds the visitor still inside.
  final bool closes;
  late final _base = transferDb(saved: saved);

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    if (sql.contains("= 'GATE_PASS' AND d.\"docDate\"")) {
      saved['list'] = params;
      return rows;
    }
    if (sql.contains("= 'GATE_PASS' AND d.subtype")) {
      saved['passed'] = params;
      return [for (final e in passed.entries) {'number': 'PO-1', 'item': e.key, 'qty': e.value}];
    }
    if (sql.contains('FROM purchase_orders d')) {
      saved['orders'] = params;
      Map<String, dynamic> line(String id, String name, double qty) => {'item': id, 'code': id.toUpperCase(), 'name': name, 'uom': 'PCS', 'qty': qty, 'received': 0};
      return [
        {'number': 'PO-1', 'date': DateTime.utc(2026, 12, 10), 'party': 'Sarkar Traders', 'vehicle': null, 'driver': null, 'phone': null, 'lines': jsonEncode([line('i1', 'Bun', 10), line('i3', 'Jar', 5)])},
      ];
    }
    if (sql.contains('FROM vehicles')) {
      return [
        {'number': 'DM-11', 'name': null, 'driver': 'e1', 'driver_name': null, 'contact': null, 'code': null},
      ];
    }
    if (sql.contains("SET status = 'COMPLETED'")) {
      saved['exit'] = params;
      return [if (closes) {'number': 'GP-9'}];
    }
    if (sql.contains("type::text = 'GATE_PASS' ")) {
      return [
        {'number': 'GP-9'},
      ];
    }
    return _base.query(sql, params);
  }
}

const factory = (id: 'o1', name: 'SIP_Factory-Nalka');
const bun = TransferRequestLine(itemId: 'i1', code: 'I1', name: 'Bun', uom: 'PCS', qty: 4);

Future<void> openPage(WidgetTester tester, Database db) async {
  tester.view.physicalSize = const Size(1080, 4800);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final auth = AuthService(db, ApiClient())..user = AppUser(id: 'u1', name: 'A', phone: '01', role: 'USER', initials: 'A');
  await tester.pumpWidget(MaterialApp(home: GateScreen(auth: auth, now: now)));
  await tester.pumpAndSettle();
}

Finder field(String label) => find.byWidgetPredicate((w) => w is TextField && (w.decoration?.label is Text) && ((w.decoration!.label! as Text).textSpan?.toPlainText() ?? '').replaceAll(' *', '') == label);

void main() {
  late Saved saved;
  setUp(() => saved = {});
  GateApi api(GateDb db) => GateApi(db, userId: 'u1', now: now);

  test('what is checked before saving', () {
    GateInput input({String kind = gateIn, bool office = true, String? type = 'Purchase Order', String reference = 'PO-1', String party = '', bool visit = false, List<TransferRequestLine> lines = const [bun]}) =>
        GateInput(kind: kind, office: office ? factory : null, referenceType: type, reference: reference, party: party, toVisit: visit ? (id: 'e1', name: 'Md. Jihad') : null, lines: lines);
    expect(GateApi.validate(input()), isNull);
    expect(GateApi.validate(input(kind: 'Other')), 'Choose gate in, gate out or visitor.');
    expect(GateApi.validate(input(office: false)), 'Select the office.');
    expect(GateApi.validate(input(type: null)), 'Select the reference type.');
    expect(GateApi.validate(input(kind: gateOut)), 'Select the reference type.');
    expect(GateApi.validate(input(reference: ' ')), 'Select the reference no.');
    expect(GateApi.validate(input(type: gateOthers, reference: '', lines: const [])), isNull);
    expect(GateApi.validate(input(lines: [bun.withQty(0)])), 'Every item needs a quantity greater than 0.');
    expect(GateApi.validate(input(kind: gateVisitor)), 'Enter the visitor name.');
    expect(GateApi.validate(input(kind: gateVisitor, party: 'Rafiq')), 'Select who the visitor came to see.');
    expect(GateApi.validate(input(kind: gateVisitor, party: 'Rafiq', visit: true)), isNull);
  });

  test('what of a document is still to pass the gate', () {
    Map<String, dynamic> line(String id, double qty, [double received = 0]) => {'item': id, 'code': id, 'name': id, 'uom': 'PCS', 'qty': qty, 'received': received};
    Map<String, double>? left(List<Map<String, dynamic>> lines, [Map<String, double> passed = const {}]) {
      final r = GateApi.remaining(lines, passed);
      return r == null ? null : {for (final l in r) l.itemId: l.qty};
    }

    expect(left([line('a', 10), line('b', 5)]), {'a': 10, 'b': 5});
    expect(left([line('a', 10), line('b', 5)], {'a': 4, 'b': 5}), {'a': 6});
    expect(left([line('a', 10)], {'a': 12}), isNull);
    // Received before without a gate entry.
    expect(left([line('a', 10, 7)]), {'a': 3});
    expect(left([line('a', 10, 7)], {'a': 8}), {'a': 2});
    // All received, its entry not written yet.
    expect(left([line('a', 10, 10)]), {'a': 10});
    expect(left([line('a', 10, 10)], {'a': 10}), isNull);
    // Nothing from the item list on it.
    expect(left([]), isEmpty);
  });

  test('goods are saved complete, with the office in the number', () async {
    final a = api(GateDb(saved: saved)), scope = await a.scope();
    final number = await a.create(
      scope,
      const GateInput(kind: gateIn, office: factory, referenceType: 'Purchase Order', reference: 'PO-1', party: 'Sarkar Traders', vehicleNo: ' DM-11 ', driverName: 'Jihad', driverPhone: '', remarks: ' Ok ', lines: [bun]),
    );
    expect(number, startsWith('GP-'));
    expect(number, endsWith('261200001'));
    expect(saved['sequence']!['type'], startsWith('INVENTORY_GATE_PASS_'));
    final doc = saved['doc']!;
    expect([doc['kind'], doc['status'], doc['party'], doc['reference'], doc['remarks'], doc['date'], doc['by']], ['Gate In', 'COMPLETED', 'Sarkar Traders', 'PO-1', 'Ok', '2026-12-19', 'Karim']);
    expect(jsonDecode(doc['meta'] as String), {'office': 'SIP_Factory-Nalka', 'officeId': 'o1', 'refType': 'Purchase Order', 'vehicleNo': 'DM-11', 'driverName': 'Jihad'});
    expect(jsonDecode(saved['lines']!['lines'] as String), [
      {'no': 1, 'item': 'i1', 'qty': 4},
    ]);
  });

  test('a visitor is saved as still inside, without items', () async {
    final a = api(GateDb(saved: saved)), scope = await a.scope();
    await a.create(scope, const GateInput(kind: gateVisitor, office: factory, party: 'Rafiq', contactNo: '017', fromAddress: 'Dhaka', toVisit: (id: 'e1', name: 'Md. Jihad'), idCardNo: 'C-5', lines: [bun]));
    expect([saved['doc']!['status'], saved['doc']!['party'], saved['doc']!['reference']], ['PENDING', 'Rafiq', null]);
    expect(jsonDecode(saved['doc']!['meta'] as String), {'office': 'SIP_Factory-Nalka', 'officeId': 'o1', 'contactNo': '017', 'fromAddress': 'Dhaka', 'personToMeet': 'Md. Jihad', 'personToMeetId': 'e1', 'idCardNo': 'C-5'});
    expect(saved.containsKey('lines'), isFalse);
  });

  test('an unknown office, and an exit that was already marked, are refused', () async {
    final a = api(GateDb(saved: saved, closes: false, rows: [entry('GP-9', gateVisitor, status: 'PENDING', party: 'Rafiq')])), scope = await a.scope();
    await expectLater(a.create(scope, const GateInput(kind: gateOut, office: (id: 'zz', name: 'X'), referenceType: gateOthers)), refused('Office not found.'));
    final e = (await a.list(scope, from: a.today, to: a.today)).single;
    expect([e.status, e.inside], ['Inside', true]);
    await expectLater(a.markExit(scope, e), refused('GP-9 is already closed.'));
  });

  testWidgets('each tab lists its own entries; search and filter narrow them', (tester) async {
    await openPage(
      tester,
      GateDb(saved: saved, rows: [
        entry('GP-1', gateIn, reference: 'PO-1', party: 'Sarkar Traders', meta: {'refType': 'Purchase Order', 'vehicleNo': 'DM-11'}, qty: 4),
        entry('GP-2', gateIn, meta: {'refType': 'Others', 'vehicleNo': 'KU-7'}),
        entry('GP-3', gateOut, reference: 'SD-1', meta: {'refType': 'Sales Delivery'}),
        entry('GP-4', gateVisitor, party: 'Rafiq', meta: {'personToMeet': 'Md. Jihad'}),
      ]),
    );
    expect(saved['list'], containsPair('from', '2026-11-18'));
    expect(saved['list'], containsPair('to', '2026-12-19'));
    expect([find.text('GP-1'), find.text('GP-2')], everyElement(findsOneWidget));
    expect(find.text('GP-3'), findsNothing);
    expect(find.text('1 item · Qty 4.00'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'ku-7');
    await tester.pumpAndSettle();
    expect(find.text('GP-1'), findsNothing);
    expect(find.text('GP-2'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '');

    await tester.tap(find.byTooltip('Filter'));
    await tester.pumpAndSettle();
    await pick(tester, 'Reference Type', 'Purchase Order');
    await tester.tap(find.text('View').last);
    await tester.pumpAndSettle();
    expect(find.text('GP-1'), findsOneWidget);
    expect(find.text('GP-2'), findsNothing);

    // Gate Out has no purchase orders: the type is dropped there.
    await tester.tap(find.text('Gate Out'));
    await tester.pumpAndSettle();
    expect(find.text('GP-3'), findsOneWidget);

    await tester.tap(find.text('Visitor'));
    await tester.pumpAndSettle();
    expect(find.text('Exited'), findsOneWidget);
    expect(find.text('Mark Exit'), findsNothing);
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(find.text('3:30 PM'), findsOneWidget);
    await tester.tap(find.byTooltip('Back').first);
    await tester.pumpAndSettle();

    // A reference type chosen on the visitor tab shows the goods that came in.
    await tester.tap(find.byTooltip('Filter'));
    await tester.pumpAndSettle();
    await pick(tester, 'Reference Type', 'Others');
    await tester.tap(find.text('View').last);
    await tester.pumpAndSettle();
    expect(find.text('GP-2'), findsOneWidget);
    expect(find.text('GP-1'), findsNothing);
  });

  testWidgets('a visitor is marked as left after a yes', (tester) async {
    await openPage(tester, GateDb(saved: saved, rows: [entry('GP-9', gateVisitor, status: 'PENDING', party: 'Rafiq')]));
    await tester.tap(find.text('Visitor'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark Exit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(saved.containsKey('exit'), isFalse);
    // From its details: back on the list once done.
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark Exit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yes, Left'));
    await tester.pumpAndSettle();
    expect(saved['exit'], {'id': 'GP-9', 'unit': 'b1'});
    expect(find.text('Rafiq has left.'), findsOneWidget);
    expect(find.text('View Gate Entry'), findsNothing);
  });

  testWidgets('a purchase order brings in what has not come yet', (tester) async {
    await openPage(tester, GateDb(saved: saved, passed: {'i1': 4}));
    expect(find.text('No entries'), findsOneWidget);
    await tester.tap(find.text('Gate Entry'));
    await tester.pumpAndSettle();
    expect(find.text('Pick a reference to bring in its items.'), findsOneWidget);

    await pick(tester, 'Office', 'SIP_Factory-Nalka');
    await pick(tester, 'Reference Type', 'Purchase Order');
    await pick(tester, 'Reference No', 'PO-1');
    expect(saved['orders'], {'unit': 'b1', 'office': 'o1'});
    expect(saved['passed'], {'unit': 'b1', 'kind': 'Gate In', 'type': 'Purchase Order', 'numbers': ['PO-1']});
    expect(find.text('Items (2)'), findsOneWidget);
    expect(find.text('11.00'), findsOneWidget);

    // The vehicle's own driver comes with it.
    await pick(tester, 'Vehicle No', 'DM-11');
    expect(tester.widget<TextField>(field('Driver Name')).controller!.text, 'Md. Jihad');
    await tester.tap(find.byTooltip('Remove').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(jsonDecode(saved['lines']!['lines'] as String), [
      {'no': 1, 'item': 'i1', 'qty': 6},
    ]);
    expect(find.textContaining('saved.'), findsOneWidget);
  });

  testWidgets('another office or type takes the reference and its items away', (tester) async {
    await openPage(tester, GateDb(saved: saved));
    await tester.tap(find.text('Gate Entry'));
    await tester.pumpAndSettle();
    await pick(tester, 'Office', 'SIP_Factory-Nalka');
    await pick(tester, 'Reference Type', 'Purchase Order');
    await pick(tester, 'Reference No', 'PO-1');
    expect(find.text('Items (2)'), findsOneWidget);
    // A look at the visitor form keeps them.
    await tester.tap(find.text('Visitor'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gate In'));
    await tester.pumpAndSettle();
    expect(find.text('Items (2)'), findsOneWidget);
    await pick(tester, 'Office', 'HO-Sales');
    expect(find.text('Items (0)'), findsOneWidget);
    expect(find.text('PO-1'), findsNothing);
    await tester.tap(find.text('Gate Out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Select the reference type.'), findsOneWidget);
  });

  testWidgets('"Others" takes items by hand and a new vehicle', (tester) async {
    await openPage(tester, GateDb(saved: saved));
    await tester.tap(find.text('Gate Out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gate Entry'));
    await tester.pumpAndSettle();
    await pick(tester, 'Office', 'MBB PLC');
    await pick(tester, 'Reference Type', 'Others');
    await tester.enterText(field('Reference No'), 'Slip 7');
    await tester.tap(find.text('Add New Vehicle'));
    await tester.pumpAndSettle();
    await tester.enterText(field('Vehicle No'), 'DM-99');
    await tester.tap(find.text('Add Item'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jar'));
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '2.5');
    await tester.tap(find.text('Set'));
    await tester.pumpAndSettle();
    expect(find.text('2.50'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect([saved['doc']!['kind'], saved['doc']!['reference']], ['Gate Out', 'Slip 7']);
    expect(jsonDecode(saved['doc']!['meta'] as String), containsPair('vehicleNo', 'DM-99'));
  });

  testWidgets('the visitor form', (tester) async {
    await openPage(tester, GateDb(saved: saved));
    await tester.tap(find.text('Gate Entry'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Visitor'));
    await tester.pumpAndSettle();
    expect(find.text('Total Qty'), findsNothing);
    await pick(tester, 'Office', 'MBB PLC');
    await tester.enterText(field('Visitor Name'), 'Rafiq');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Select who the visitor came to see.'), findsOneWidget);
    await pick(tester, 'To Visit', 'Salma Khatun');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved['doc'], containsPair('status', 'PENDING'));
    expect(jsonDecode(saved['doc']!['meta'] as String), containsPair('personToMeetId', 'e2'));
    // Back on the visitor tab.
    expect(find.textContaining('saved.'), findsOneWidget);
  });
}
