import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/cloudinary.dart';
import 'package:bridge_one/inventory/store_issue_api.dart';
import 'package:bridge_one/inventory/store_issue_screen.dart';
import 'package:bridge_one/inventory/transfer_request_api.dart';
import 'package:bridge_one/sales/quotation_form_screen.dart' show SalesTapField;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'store_requisition_test.dart' as requisition;
import 'transfer_request_test.dart' show now, pick, refused;
import 'transfer_test.dart' show StockDb, button, field, tapOn;

/// On top of [StockDb]: [approved] are the approved requisitions (each asks 10 of i1 from w1,
/// 4 issued already, for production order PRO-1) and [issues] the issues.
class IssueDb extends StockDb {
  IssueDb({this.approved = const [], this.issues = const [], this.requestStatus = 'APPROVED', this.unused = 100, this.voucher, this.issueStatus = 'COMPLETED', super.stock, super.gate});
  final List<Map<String, dynamic>> approved, issues;
  final String requestStatus, issueStatus;
  final String? voucher;

  /// Materials issued to the production order and not used yet.
  final double unused;
  final materials = <Map<String, Object?>>[];

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    if (sql.contains("= 'STORE_REQUISITION'")) return sql.contains("= 'APPROVED'") ? approved : throw StateError('only approved ones');
    if (sql.contains("= 'STORE_ISSUE'") && !sql.contains('FOR UPDATE')) return issues;
    if (sql.contains('SELECT DISTINCT e.department')) {
      return [
        {'name': 'Production'},
      ];
    }
    if (sql.contains('"docDate" AS date, "requestId"')) {
      return [
        {'number': 'SI-1', 'status': issueStatus, 'date': DateTime.utc(2026, 12, 3), 'request': 'SR-1', 'remarks': 'Urgent'},
      ];
    }
    if (sql.contains('FROM journal_vouchers')) {
      return [
        if (voucher != null) {'number': voucher},
      ];
    }
    if (sql.contains('SELECT "itemId"::text AS item, qty')) {
      return [
        {'item': 'i1', 'qty': 3.0},
      ];
    }
    if (sql.contains('SELECT reference FROM')) {
      return [
        {'reference': 'PRO-1'},
      ];
    }
    if (sql.contains('SET "processedQty" = "processedQty" -')) {
      saved['back'] = params;
      return const [];
    }
    if (sql.contains("status = 'APPROVED'")) {
      saved['reopened'] = params;
      return const [];
    }
    if (sql.contains("status = 'CANCELLED'")) {
      saved['cancelled'] = params;
      return const [];
    }
    if (sql.contains('FROM production_entry_batches')) {
      return [
        {'code': 'BAT-1', 'qty': 40.0, 'expiry': null},
        {'code': 'BAT-2', 'qty': 5.0, 'expiry': DateTime(2027, 1, 5)},
      ];
    }
    if (sql.contains('INSERT INTO accounts_attachments')) {
      saved['file'] = params;
      return const [];
    }
    if (sql.contains('INSERT INTO inventory_document_lines')) saved['lines'] = params;
    if (sql.contains('FROM cost_centers')) return const [];
    if (sql.contains('e."userId" = @user')) {
      return [
        {'id': 'e1', 'name': 'Md. Jihad', 'office': 'o1'},
      ];
    }
    if (sql.contains('FROM accounts')) {
      return [
        {'id': 'a1', 'code': '5001', 'name': 'Repairs'},
      ];
    }
    if (sql.contains('"purchasePrice"')) {
      return [
        {'id': 'i1', 'cost': 12.5},
      ];
    }
    if (sql.contains('SELECT number, status')) {
      return [
        {'number': 'SR-1', 'status': requestStatus, 'reference': 'PRO-1', 'from_id': 'w1', 'to_id': null},
      ];
    }
    if (sql.contains('FROM production_order_materials')) {
      return [
        {'id': 'm1', 'item': 'i1', 'unused': unused},
        {'id': 'm2', 'item': 'i9'},
      ];
    }
    if (sql.contains('UPDATE production_order_materials')) {
      materials.add(params);
      return const [];
    }
    return super.query(sql, params);
  }
}

Map<String, dynamic> issue(String number, {String? requisition = 'SR-1', String? type, String? remarks, String? reference, DateTime? date}) => {
      'id': number,
      'number': number,
      'status': 'COMPLETED',
      'requisition_id': requisition,
      'warehouse_id': 'w1',
      'date': date ?? DateTime.utc(2026, 12, 3),
      'subtype': type,
      'party': type == null ? null : 'Salma Khatun',
      'reference': reference,
      'remarks': remarks,
      'by': 'Karim',
      'meta': jsonEncode({'issueType': 'Production', 'receiveBy': 'Md. Jihad', 'attachmentName': 'slip.pdf'}),
      'requisition': requisition,
      'warehouse': 'FG Store',
      'office': 'SIP_Factory-Nalka',
      'lines': jsonEncode([
        {'item': 'i1', 'code': 'I1', 'name': 'Bun', 'uom': 'PCS', 'tracking': 'BATCH', 'qty': 1234.5, 'asked': requisition == null ? null : 2000, 'remarks': 'Batch: BAT-1 (1000), BAT-2 (234.5)'},
      ]),
    };

/// 10 of i1 asked, 4 issued.
Map<String, dynamic> get asked => requisition.row('SR-1', 'APPROVED', qty: 10, issued: 4);

TransferRequestLine bun(double qty, {String? remarks}) => TransferRequestLine(itemId: 'i1', code: 'I1', name: 'Bun', uom: 'PCS', qty: qty, remarks: remarks);

final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, ...List.filled(20, 0)]);

Future<void> openPage(WidgetTester tester, IssueDb db, {Future<({String name, Uint8List bytes})?> Function(BuildContext)? picker}) async {
  tester.view.physicalSize = const Size(1080, 8400);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final auth = AuthService(db, ApiClient())..user = AppUser(id: 'u1', name: 'A', phone: '01', role: 'USER', initials: 'A');
  await tester.pumpWidget(MaterialApp(home: picker == null ? StoreIssueScreen(auth: auth, now: now) : StoreIssueScreen(auth: auth, now: now, picker: picker)));
  await tester.pumpAndSettle();
}

Finder hinted(String hint) => find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == hint);
Finder get qtyField => hinted('Issue Quantity');

void main() {
  test('an issue against a requisition saves as the ERP does', () async {
    final db = IssueDb(approved: [asked]);
    final api = StoreIssueApi(db, userId: 'u1', now: now);
    final scope = await api.scope();
    final r = (await api.approved(scope)).single;
    final number = await api.create(scope, StoreIssueInput.against(r, date: DateTime(2026, 12, 19), issueType: 'Production', receiveBy: (id: 'e1', name: 'Md. Jihad'), lines: [bun(6)]));
    expect(number, 'SI-1102261200001');
    expect(db.saved['sequence']!['type'], 'INVENTORY_STORE_ISSUE_1102');
    final doc = db.saved['doc']!;
    expect([doc['request'], doc['warehouse'], doc['subtype'], doc['party'], doc['reference'], doc['remarks']], ['SR-1', 'w1', 'Employee', 'Salma Khatun', 'PRO-1', 'Production Order PRO-1']);
    expect(jsonDecode(doc['meta'] as String), {'issueType': 'Production', 'receiveBy': 'Md. Jihad'});
    expect(db.moves, ['w1 i1 -6.0 STORE_ISSUE']);
    expect(db.saved['processed'], {'l1': '6.0'});
    // Counted on the production order's material.
    expect(db.materials, [
      {'id': 'm1', 'qty': '6.0'},
    ]);
  });

  test('a direct issue keeps the fields of its form', () async {
    final db = IssueDb();
    final api = StoreIssueApi(db, userId: 'u1', now: now);
    final scope = await api.scope();
    StoreIssueInput direct({({String id, String name})? party = (id: 'e2', name: 'Salma Khatun'), ({String id, String name})? head = (id: 'a1', name: '5001 - Repairs'), String? warehouse = 'w1', List<TransferRequestLine>? lines}) =>
        StoreIssueInput.direct(date: DateTime(2026, 12, 19), createDate: DateTime(2026, 12, 18), forType: 'Employee', party: party, warehouseId: warehouse, issueFor: head, remarks: ' Urgent ', lines: lines ?? [bun(2)]);
    await expectLater(api.create(scope, direct(party: null)), refused('Enter Employee.'));
    await expectLater(api.create(scope, direct(warehouse: null)), refused('Select the warehouse.'));
    await expectLater(api.create(scope, direct(head: null)), refused('Enter Issue For.'));
    await expectLater(api.create(scope, direct(lines: [])), refused('Add at least one item.'));
    final viewer = SalesScope(unit: scope.unit, offices: scope.offices, officeAccess: null, area: null, actions: const {'view'});
    await expectLater(api.create(viewer, direct()), refused('You do not have permission to issue stock. Ask your administrator for it.'));
    expect(db.saved, isEmpty);

    await api.create(scope, direct());
    expect([db.saved['doc']!['request'], db.saved['doc']!['reference'], db.saved['doc']!['remarks']], [null, null, 'Urgent']);
    expect(jsonDecode(db.saved['doc']!['meta'] as String), {'createDate': '2026-12-18', 'employeeId': 'e2', 'issueFor': '5001 - Repairs', 'issueForId': 'a1', 'officeName': 'SIP_Factory-Nalka', 'issueType': 'Others'});
    expect(db.saved['processed'], isNull);
    expect(db.materials, isEmpty);
  });

  test('what may not be issued is refused', () async {
    Future<void> check(IssueDb db, double qty, String message) async {
      final api = StoreIssueApi(db, userId: 'u1', now: now);
      final scope = await api.scope();
      final r = (await api.approved(scope)).single;
      await expectLater(api.create(scope, StoreIssueInput.against(r, date: DateTime(2026, 12, 19), issueType: 'Others', lines: [bun(qty)])), refused(message));
      expect(db.saved['moves'], isNull);
      expect(db.materials, isEmpty);
    }

    await check(IssueDb(approved: [asked]), 6.001, 'More than requested on SR-1 (open 6).');
    await check(IssueDb(approved: [asked], requestStatus: 'COMPLETED'), 1, 'Request SR-1 is not approved or is already completed.');
    await check(IssueDb(approved: [asked], stock: 5), 6, 'Not enough stock in the warehouse: Item i1 (need 6, in stock 5).');
  });

  test('batches are kept in the line remark', () {
    expect(batchRemark(const []), isNull);
    expect(batchRemark([(code: 'A', qty: 5)]), 'Batch: A');
    expect(batchRemark([(code: 'A', qty: 10), (code: 'B 2', qty: 2.5)]), 'Batch: A (10), B 2 (2.5)');
    expect(batchesOf('Batch: A (10), B 2 (2.5)', 12.5), [(code: 'A', qty: 10.0), (code: 'B 2', qty: 2.5)]);
    expect(batchesOf('Batch: A', 7), [(code: 'A', qty: 7.0)]);
    expect(batchesOf('Damaged', 7), isEmpty);
  });

  test('an attachment is uploaded once and stored as the ERP does', () async {
    expect(() => IssueFile.of('a.exe', Uint8List.fromList([1, 2, 3])), refused('Only PDF, PNG, JPEG or WebP files are allowed.'));
    expect(() => IssueFile.of('a.png', Uint8List(1024 * 1024 + 1)), refused('Attachments must be 1 MB or smaller.'));
    final file = IssueFile.of('my/slip?.png', png);
    final uploads = <int>[];
    final store = CloudinaryStore(cloudName: 'c', uploadPreset: 'p', client: MockClient((r) async {
      uploads.add(r.bodyBytes.length);
      return http.Response('{}', 200);
    }));
    final db = IssueDb(stock: 1);
    StoreIssueInput made() => StoreIssueInput.direct(date: DateTime(2026, 12, 19), createDate: DateTime(2026, 12, 19), forType: 'Employee', party: (id: 'e2', name: 'S'), warehouseId: 'w1', issueFor: (id: 'a1', name: 'x'), file: file, lines: [bun(2)]);
    final scope = await StoreIssueApi(db, userId: 'u1', now: now).scope();
    await expectLater(StoreIssueApi(db, userId: 'u1', now: now).create(scope, made()), refused('File upload is not set up in this app. Save without the file, or ask your administrator.'));
    final api = StoreIssueApi(db, userId: 'u1', now: now, store: store);
    await expectLater(api.create(scope, made()), refused('Not enough stock in the warehouse: Item i1 (need 2, in stock 1).'));
    final again = IssueDb();
    await StoreIssueApi(again, userId: 'u1', now: now, store: store).create(scope, made());
    expect(uploads, hasLength(1));
    final row = again.saved['file']!, id = row['id'];
    expect([row['key'], row['name'], row['mime'], row['size']], ['inventory/store-issue/$id', 'my_slip_.png', 'image/png', png.length]);
    final meta = jsonDecode(again.saved['doc']!['meta'] as String) as Map;
    expect([meta['attachment'], meta['attachmentName']], [id, 'my_slip_.png']);
  });

  test('deleting puts everything back, unless Accounts or production has used it', () async {
    Future<(IssueDb, Future<void> Function())> open(IssueDb db, {Set<String> actions = const {'view', 'delete'}}) async {
      final api = StoreIssueApi(db, userId: 'u1', now: now);
      final s = await api.scope();
      final scope = SalesScope(unit: s.unit, offices: s.offices, officeAccess: null, area: null, actions: actions);
      final row = (await api.issued(scope)).single;
      return (db, () => api.delete(scope, row));
    }

    final issues = [issue('SI-1')];
    final (db, delete) = await open(IssueDb(issues: issues));
    await delete();
    expect(db.moves, ['w1 i1 3.0 STORE_ISSUE']);
    expect(db.saved['moves']!['date'], '2026-12-03');
    expect(db.saved['back'], {'id': 'l1', 'back': '3.0'});
    expect(db.saved['reopened'], {'id': 'SR-1'});
    expect(db.materials, [
      {'id': 'm1', 'qty': '-3.0'},
    ]);
    expect(db.saved['cancelled']!['remarks'], 'CANCELLED · Urgent');

    for (final (bad, actions, message) in [
      (IssueDb(issues: issues), {'view'}, 'You do not have permission to delete store issues. Ask your administrator for it.'),
      (IssueDb(issues: issues, issueStatus: 'CANCELLED'), {'delete'}, 'SI-1 has already been deleted.'),
      (IssueDb(issues: issues, voucher: 'JV-9'), {'delete'}, 'SI-1 is already posted in Accounts (JV-9), so it cannot be deleted.'),
      (IssueDb(issues: issues, unused: 2), {'delete'}, 'Materials of this issue are already used in production order PRO-1, so it cannot be deleted.'),
    ]) {
      final (d, run) = await open(bad, actions: actions);
      await expectLater(run(), refused(message));
      expect([d.saved['moves'], d.saved['cancelled']], [null, null]);
    }
  });

  testWidgets('both lists, search, filter and details', (tester) async {
    await openPage(
      tester,
      IssueDb(approved: [asked, requisition.row('SR-2', 'APPROVED', type: null)], issues: [
        issue('SI-1', remarks: 'Production Entry: PRE-9', reference: 'PRE-9'),
        issue('SI-2', requisition: null, type: 'Employee', reference: 'PRE-7', date: DateTime.utc(2026, 12, 10)),
      ]),
    );
    expect(find.text('Approved'), findsNWidgets(2));
    expect(find.text('N/A: N/A'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'sr-2');
    await tester.pumpAndSettle();
    expect(find.text('SR-1'), findsNothing);
    await tester.enterText(find.byType(TextField), '');

    await tapOn(tester, find.text('Issued Item'));
    expect(find.text('2026-12-03 · SR-1'), findsOneWidget);
    expect(find.text('2026-12-10 · Direct'), findsOneWidget);
    // Named once, whether the remarks hold it or not.
    expect(find.text('Production Entry: PRE-9'), findsOneWidget);
    expect(find.text('Production Entry: PRE-7'), findsOneWidget);
    expect(find.text('Issue'), findsNothing);
    await tapOn(tester, find.byTooltip('Filter'));
    await pick(tester, 'User Type', 'Employee');
    await tapOn(tester, button('View'));
    expect(find.text('SI-1'), findsNothing);
    await tapOn(tester, find.byTooltip('Filter'));
    await tapOn(tester, find.text('Reset'));
    await tapOn(tester, find.text('View').first);
    for (final v in ['Items (1) · Total 1,234.50', 'Issue Details', 'Requisition No: SR-1', 'Request QTY', '2,000.00', '1,234.50', 'Production', 'Md. Jihad', 'slip.pdf', '03-12-2026']) {
      expect(find.text(v), findsOneWidget, reason: v);
    }
    await tapOn(tester, find.text('Batch/Lot Details'));
    expect([find.text('BAT-2').evaluate().length, find.text('234.50 PCS').evaluate().length], [1, 1]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('issuing a requisition; tapping Save twice saves once', (tester) async {
    final gate = Completer<void>();
    final db = IssueDb(approved: [asked], gate: gate);
    await openPage(tester, db);
    await tapOn(tester, find.text('Issue'));
    await tapOn(tester, button('Save'));
    expect(find.text('Enter Issue Quantity for at least one item.'), findsOneWidget);
    await tester.enterText(qtyField, '7');
    await tester.pumpAndSettle();
    expect(find.text('Only 6.00 remains to be issued'), findsOneWidget);
    await tapOn(tester, button('Save'));
    expect(find.text('Bun: cannot exceed remaining quantity (6.00).'), findsOneWidget);
    expect(db.saves, 0);
    await tapOn(tester, find.byType(Checkbox));
    expect(tester.widget<TextField>(qtyField).controller!.text, '6');
    // Two batches make up the quantity.
    await tapOn(tester, find.text('Select Batch'));
    expect(find.text('Received 5.00 · Exp. Jan 05, 2027'), findsOneWidget);
    await tester.enterText(hinted('0').at(0), '4');
    await tester.enterText(hinted('0').at(1), '1.5');
    await tester.pumpAndSettle();
    await tapOn(tester, button('Apply'));
    expect(tester.widget<TextField>(qtyField).controller!.text, '5.5');
    expect(find.text('Batch: BAT-1 (4), BAT-2 (1.5)'), findsOneWidget);
    await pick(tester, 'Receive By', 'Salma Khatun');
    final save = tester.getCenter(button('Save'));
    await tester.tapAt(save);
    await tester.tapAt(save);
    await tester.pump();
    await tester.tapAt(save);
    await tester.pump();
    expect(db.saves, 1);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('SI-1102261200001 saved.'), findsOneWidget);
    expect(jsonDecode(db.saved['doc']!['meta'] as String), {'issueType': 'Production', 'receiveBy': 'Salma Khatun'});
    expect(tester.takeException(), isNull);
  });

  testWidgets('a direct store issue', (tester) async {
    final db = IssueDb();
    await openPage(tester, db);
    await tapOn(tester, find.text('Direct Store Issue'));
    expect(tester.widget<SalesTapField>(field('Office')).value, 'SIP_Factory-Nalka');
    // Filled in with this login's employee.
    expect(tester.widget<SalesTapField>(field('Employee')).value, 'Md. Jihad');
    await pick(tester, 'Requisition For', 'Department');
    await pick(tester, 'Department', 'Production');
    await pick(tester, 'Warehouse', 'FG Store');
    await pick(tester, 'Issue For', '5001 - Repairs');
    await pick(tester, 'Select Item', 'Bun');
    await tester.enterText(hinted('0'), '4');
    await tapOn(tester, find.byTooltip('Select Batch'));
    await tapOn(tester, find.text('BAT-2'));
    await tapOn(tester, find.text('Add'));
    expect(find.text('12.50'), findsOneWidget);
    expect(find.text('50.00'), findsNWidgets(2));
    await tapOn(tester, button('Save'));
    expect(find.text('SI-1102261200001 saved.'), findsOneWidget);
    expect([db.saved['doc']!['subtype'], db.saved['doc']!['party']], ['Department', 'Production']);
    expect(db.moves, ['w1 i1 -4.0 STORE_ISSUE']);
    expect('${db.saved['lines']}', contains('Batch: BAT-2'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a direct store issue for a requisition, then a new one', (tester) async {
    final db = IssueDb(approved: [asked]);
    await openPage(tester, db, picker: (_) async => (name: 'slip.png', bytes: png));
    await tapOn(tester, find.text('Direct Store Issue'));
    await tapOn(tester, find.text('Attach File (Max 1MB)'));
    expect(find.text('slip.png'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Remove File'));
    await pick(tester, 'Requisition Code', 'SR-1');
    expect(tester.widget<SalesTapField>(field('Employee')).value, 'Salma Khatun');
    expect(tester.widget<SalesTapField>(field('Warehouse')).value, 'FG Store');
    expect(find.text('Items (1)'), findsOneWidget);
    expect(find.text('Select Item'), findsNothing);
    await pick(tester, 'Issue For', '5001 - Repairs');
    await tapOn(tester, find.text('Save & New'));
    expect(db.saved['doc']!['request'], 'SR-1');
    expect((jsonDecode(db.saved['doc']!['meta'] as String) as Map)['issueForId'], 'a1');
    expect(db.saved['processed'], {'l1': '6.0'});
    expect(find.text('SI-1102261200001 saved.'), findsOneWidget);
    expect(find.text('Items (0)'), findsOneWidget);
    expect(tester.widget<SalesTapField>(field('Requisition Code')).value, isNull);
    expect(tester.widget<SalesTapField>(field('Employee')).value, 'Md. Jihad');
    expect(tester.takeException(), isNull);
  });

  testWidgets('deleting asks first', (tester) async {
    final db = IssueDb(issues: [issue('SI-1')]);
    await openPage(tester, db);
    await tapOn(tester, find.text('Issued Item'));
    await tapOn(tester, find.text('View'));
    await tapOn(tester, find.byTooltip('Delete'));
    await tapOn(tester, find.text('Cancel'));
    expect(db.saved['cancelled'], isNull);
    await tapOn(tester, find.byTooltip('Delete'));
    await tapOn(tester, find.text('Delete'));
    expect(db.saved['cancelled'], isNotNull);
    expect(find.text('SI-1 deleted. Its stock is back in FG Store.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
