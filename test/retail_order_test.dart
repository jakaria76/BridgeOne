import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/attendance/field_day.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/cloudinary.dart';
import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/rtm/outlet_api.dart';
import 'package:bridge_one/profile/profile_photo.dart';
import 'package:bridge_one/rtm/retail_order_api.dart';
import 'package:bridge_one/rtm/retail_order_screen.dart';
import 'package:bridge_one/core/money.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// 13 Dec 2026, 10:00 in Dhaka.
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

Map<String, dynamic> outlet(String id, String name, {String? orderId, double total = 0, String? noOrderId, String? reason}) => {
      'id': id,
      'code': 'OUT-$id',
      'name': name,
      'phone': '01335149009',
      'ownerName': 'Owner',
      'address': 'Colony Road',
      'latitude': 24.85,
      'longitude': 89.37,
      'distributor': 'D001 · Bogura Traders',
      'mainNode': 'm1',
      'orderId': orderId,
      'orderNumber': orderId == null ? null : 'RO-1',
      'orderStatus': orderId == null ? null : 'PENDING',
      'total': orderId == null ? null : total,
      'orderItems': orderId == null ? null : 4,
      'noOrderId': noOrderId,
      'noOrderReason': reason,
      'noOrderNote': null,
      'prevTotal': 1200.0,
      'prevItems': 3,
      'prevDate': DateTime.utc(2026, 12, 10),
      'deliveredTotal': 1000.0,
      'deliveredItems': 2,
      'pendingOrders': 1,
    };

/// SR e1 on Base Point bp1 (Bogura Sadar) › Route r1 (Colony) › Market m1 (Niscintopur).
class RetailDb extends Database {
  RetailDb({this.reasons = const [], this.orderedToday = false, this.approved = true, this.minOutlets}) : super(url: 'postgresql://t:t@t/t');
  final List<Map<String, dynamic>> reasons;

  /// The SR Attendance Config's daily outlet minimum, or none.
  final int? minOutlets;
  final bool orderedToday;
  final bool approved;
  final queries = <String>[];
  final writes = <(String, Map<String, Object?>)>[];
  List<String>? sheetNodes;

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    if (sql.contains('SELECT "isMaster" FROM users')) return [{'isMaster': true}];
    queries.add(sql);
    if (sql.contains('FROM employees e JOIN offices o')) {
      return [{'id': 'e1', 'employeeCode': '50067', 'name': 'Md. Abdul Momin', 'designation': 'SR', 'isActive': true, 'officeId': 'o1', 'businessUnitId': 'bu1'}];
    }
    if (sql.contains('FROM sales_territory_nodes n JOIN sales_territory_layers')) {
      return [
        node('t1', 'Bogura Territory', 'TER', null),
        node('bp1', 'Bogura Sadar', 'BP', 't1'),
        node('bp2', 'Sherpur', 'BP', 't1'),
        node('r1', 'Colony', 'RTE', 'bp1'),
        node('m1', 'Niscintopur', 'MKT', 'r1'),
        node('m2', 'Sherpur Bazar', 'MKT', 'bp2'),
      ];
    }
    if (sql.contains('FROM sales_territory_employees')) return [{'nodeId': 'bp1'}];
    if (sql.contains('LEFT JOIN LATERAL')) {
      sheetNodes = (params['nodes'] as List).cast<String>();
      return [
        outlet('o1', 'Mariner group'),
        outlet('o2', 'Momin Store', orderId: 'ord1', total: 2500.5),
        outlet('o3', 'Rahim Traders', noOrderId: 'n1', reason: 'Shop closed'),
      ];
    }
    if (sql.contains('SELECT o.id, o.name, o.latitude')) {
      return [{'id': params['id'], 'name': 'Mariner group', 'latitude': 24.85, 'longitude': 89.37, 'status': approved ? 'APPROVED' : 'PENDING', 'isActive': true}];
    }
    if (sql.contains('FROM rtm_no_order_reasons')) return reasons;
    if (sql.contains('FROM rtm_attendance_configs')) return minOutlets == null ? const [] : [{'officeId': null, 'designation': null, 'minOutlets': minOutlets}];
    if (sql.contains('SELECT number FROM rtm_orders')) return orderedToday ? [{'number': 'RO-9'}] : const [];
    if (sql.contains('SELECT "outletId" FROM rtm_no_orders')) return params['id'] == 'n1' ? [{'outletId': 'o3'}] : const [];
    if (sql.contains('INSERT') || sql.contains('DELETE')) writes.add((sql, params));
    return const [];
  }

  @override
  Future<T> inTransaction<T>(Future<T> Function(Query q) fn) => fn(query);
}

RetailOrderApi api(RetailDb db) => RetailOrderApi(db, userId: 'u1', userName: 'Md. Abdul Momin', now: now);

/// 0.0003° of latitude ≈ 33 m.
const near = (lat: 24.8503, lng: 89.37, accuracy: 8.0);
const far = (lat: 24.852, lng: 89.37, accuracy: 8.0);

void main() {
  test('taka', () {
    expect(taka(0), '৳ 0.00');
    expect(taka(1250), '৳ 1,250.00');
    expect(taka(1234567.891), '৳ 1,234,567.89');
  });

  test('the SR picks from their own Base Point, Route and Market', () async {
    final areas = await api(RetailDb()).areas();
    expect(areas.basePoints.map((b) => b.name), ['Bogura Sadar']);
    expect(areas.under('bp1').map((r) => r.name), ['Colony']);
    expect(areas.under('r1').map((m) => m.name), ['Niscintopur']);
  });

  test("the sheet lists the area's outlets with today's order, No Order and history", () async {
    final db = RetailDb();
    final rows = await api(db).sheet('bp1');
    expect(db.sheetNodes, unorderedEquals(['bp1', 'r1', 'm1']));
    expect(rows.map((o) => o.status), [SheetStatus.pending, SheetStatus.ordered, SheetStatus.noOrder]);
    expect(rows[0].prevTotal, 1200);
    expect(rows[0].deliveredItems, 2);
    expect(rows[0].area, 'Bogura Sadar › Colony › Niscintopur');
    expect(rows[1].total, 2500.5);
    expect(rows[2].noOrderReason, 'Shop closed');

    await api(db).sheet('r1');
    expect(db.sheetNodes, unorderedEquals(['r1', 'm1']));
    await expectLater(api(db).sheet('m2'), throwsA(isA<OutletException>()));
  });

  test('the order is taken only within 50 m of the outlet', () async {
    expect((await api(RetailDb()).atOutlet('o1', near)).meters, 33);
    await expectLater(api(RetailDb()).atOutlet('o1', far), throwsA(isA<OutletException>().having((e) => e.message, 'message', contains('Go within 50 m'))));
    await expectLater(api(RetailDb(approved: false)).atOutlet('o1', near), throwsA(isA<OutletException>().having((e) => e.message, 'message', contains('not approved'))));
  });

  // No Order needs a photo of the outlet; the store takes it.
  final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10, 0x4A, 0x46, 0x49, 0x46, 0, 1]);
  final uploads = <String>[];
  final files = CloudinaryStore(cloudName: 'demo', uploadPreset: 'p', client: MockClient((r) async {
    uploads.add(r.url.path);
    return http.Response('{}', 200);
  }));
  RetailOrderApi withStore(RetailDb db) => RetailOrderApi(db, userId: 'u1', userName: 'Md. Abdul Momin', now: now, store: files);

  test('No Order without reasons set up: a common reason or a written one; logged as a visit at the outlet', () async {
    final db = RetailDb();
    await expectLater(withStore(db).markNoOrder('o1', at: near, photo: jpeg), throwsA(isA<OutletException>().having((e) => e.message, 'message', contains('Pick a reason or write'))));
    await withStore(db).markNoOrder('o1', at: near, reason: ' Shop closed ', photo: jpeg);
    final none = db.writes.singleWhere((w) => w.$1.contains('INSERT INTO rtm_no_orders'));
    expect(none.$2['reason'], 'Shop closed');
    expect(none.$2['day'], DateTime.utc(2026, 12, 13));
    expect(none.$2['sr'], 'e1');
    expect(none.$2['key'], startsWith('rtm-no-orders/o1/'));
    final visit = db.writes.singleWhere((w) => w.$1.contains('INSERT INTO rtm_visits'));
    expect(visit.$2['remarks'], 'No Order: Shop closed');
    expect(visit.$2['distance'], 33);
    expect(visit.$2['outlet'], 'o1');
  });

  test('No Order always needs a photo of the outlet', () async {
    final db = RetailDb();
    await expectLater(withStore(db).markNoOrder('o1', at: near, reason: 'Shop closed'), throwsA(isA<OutletException>().having((e) => e.message, 'message', contains('Take a photo of the outlet'))));
    expect(db.writes, isEmpty);
    final counted = FieldDayApi.outletsChanged.value;
    uploads.clear();
    await withStore(db).markNoOrder('o1', at: near, reason: 'Shop closed', photo: jpeg);
    expect(uploads, hasLength(1));
    expect(FieldDayApi.outletsChanged.value, counted + 1, reason: 'Attendance counts the outlets again');
  });

  test("No Order with Order Configuration's reasons, or a written one", () async {
    final reasons = [
      {'id': 'r1', 'label': 'Owner absent', 'remarks': null, 'isImageRequired': false, 'isReasonRequired': true},
      {'id': 'r2', 'label': 'Shop closed', 'remarks': null, 'isImageRequired': true, 'isReasonRequired': false},
    ];
    Future<void> fails(Future<void> Function(RetailOrderApi a) fn, String message, {RetailDb? db}) =>
        expectLater(fn(withStore(db ?? RetailDb(reasons: reasons))), throwsA(isA<OutletException>().having((e) => e.message, 'message', contains(message))));
    await fails((a) => a.markNoOrder('o1', at: near, photo: jpeg), 'Pick a reason or write');
    await fails((a) => a.markNoOrder('o1', at: near, reasonId: 'gone', photo: jpeg), 'Pick the No Order reason again');
    await fails((a) => a.markNoOrder('o1', at: near, reasonId: 'r1', photo: jpeg), 'needs a written reason');
    await fails((a) => a.markNoOrder('o1', at: near, reasonId: 'r2'), 'Take a photo');
    await fails((a) => a.markNoOrder('o1', at: far, reasonId: 'r1', reason: 'x', photo: jpeg), 'Go within 50 m');
    await fails((a) => a.markNoOrder('o1', at: near, reasonId: 'r1', reason: 'x', photo: jpeg), 'already has order RO-9', db: RetailDb(reasons: reasons, orderedToday: true));
    final db = RetailDb(reasons: reasons);
    await withStore(db).markNoOrder('o1', at: near, reasonId: 'r1', reason: 'Gone to Dhaka', photo: jpeg);
    final none = db.writes.singleWhere((w) => w.$1.contains('INSERT INTO rtm_no_orders'));
    expect(none.$2['reason'], 'Owner absent');
    expect(none.$2['note'], 'Gone to Dhaka');
    expect(none.$2['reasonId'], 'r1');

    // Not on the list: written.
    final own = RetailDb(reasons: reasons);
    await withStore(own).markNoOrder('o1', at: near, reason: 'Road blocked', photo: jpeg);
    final written = own.writes.singleWhere((w) => w.$1.contains('INSERT INTO rtm_no_orders'));
    expect(written.$2['reason'], 'Road blocked');
    expect(written.$2['reasonId'], isNull);
  });

  test("undoing today's No Order", () async {
    final db = RetailDb();
    await api(db).clearNoOrder('n1');
    expect(db.writes.single.$1, contains('DELETE FROM rtm_no_orders'));
    await expectLater(api(db).clearNoOrder('old'), throwsA(isA<OutletException>()));
  });

  testWidgets('Retail Order: the sheet, filter, search, copy and No Order at the outlet', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    final db = RetailDb();
    final auth = AuthService(db, ApiClient())..user = AppUser(id: 'u1', name: 'Md. Abdul Momin', phone: '01700000000', role: 'SR', initials: 'AM');
    ProfilePhotos.store = files;
    addTearDown(() => ProfilePhotos.store = null);
    await tester.pumpWidget(MaterialApp(home: RetailOrderScreen(auth: auth, now: now, locator: () async => near, photo: () async => jpeg)));
    await tester.pumpAndSettle();

    expect(find.text('Retail Order'), findsOneWidget);
    expect(find.text('৳ 2,500.50'), findsWidgets);
    expect(find.text('Bogura Sadar'), findsWidgets);
    expect(find.text('Mariner group'), findsOneWidget);
    expect(find.text('Prev Order'), findsWidgets);
    expect(find.text('৳ 1,200.00'), findsWidgets);

    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Pending'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Pending'));
    await tester.pumpAndSettle();
    expect(find.text('Momin Store'), findsNothing);
    expect(find.text('Mariner group'), findsOneWidget);
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'All'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'rahim');
    await tester.pumpAndSettle();
    expect(find.text('Rahim Traders'), findsOneWidget);
    expect(find.text('Mariner group'), findsNothing);
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Copy summary'));
    await tester.pumpAndSettle();
    expect(copied, contains("Today's order value: ৳ 2,500.50"));
    expect(copied, contains('Rahim Traders (OUT-o3) — No Order: Shop closed'));

    await tester.tap(find.text('Take Order'));
    await tester.pumpAndSettle();
    expect(find.text('You are 33 m from the outlet.'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'No Order'));
    await tester.pumpAndSettle();
    // Save waits for the photo and a reason.
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save No Order')).onPressed, isNull);
    expect(find.text('Take the outlet photo to save.'), findsOneWidget);
    await tester.tap(find.text('Take a photo of the outlet'));
    await tester.pumpAndSettle();
    expect(find.text('Photo added'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Reason *'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Owner not present'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Note (optional)'), 'Gone to Dhaka');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save No Order'));
    await tester.runAsync(() async {
      await tester.tap(find.text('Save No Order'));
      for (var i = 0; i < 40 && !db.writes.any((w) => w.$1.contains('INSERT INTO rtm_no_orders')); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    });
    await tester.pumpAndSettle();
    expect(db.writes.any((w) => w.$1.contains('INSERT INTO rtm_no_orders') && w.$2['reason'] == 'Owner not present: Gone to Dhaka'), isTrue);
    expect(find.text('Mariner group: No Order saved.'), findsOneWidget);
  });

  testWidgets('Take Order far from the outlet is refused', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final auth = AuthService(RetailDb(), ApiClient())..user = AppUser(id: 'u1', name: 'Md. Abdul Momin', phone: '01700000000', role: 'SR', initials: 'AM');
    await tester.pumpWidget(MaterialApp(home: RetailOrderScreen(auth: auth, now: now, locator: () async => far)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take Order'));
    await tester.pumpAndSettle();
    expect(find.textContaining('You are 222 m from Mariner group. Go within 50 m'), findsOneWidget);
    expect(find.text('Create Order'), findsNothing);
  });

  testWidgets('an ordered outlet: Order Summary, PDF, share and Edit Order', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final auth = AuthService(OrderedDb(), ApiClient())..user = AppUser(id: 'u1', name: 'Md. Abdul Momin', phone: '01700000000', role: 'SR', initials: 'AM');
    String? shared, file;
    await tester.pumpWidget(MaterialApp(
      home: RetailOrderScreen(auth: auth, now: now, locator: () async => near, share: (t) async => shared = t, shareFile: (bytes, name, mime) async => file = '$name $mime ${String.fromCharCodes(bytes.take(4))}'),
    ));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Order Summary'));
    expect(find.text('Order Summary'), findsOneWidget);
    expect(find.text('Edit Order'), findsOneWidget);
    expect(find.text('13 Dec 2026'), findsOneWidget);
    expect(find.text('4 Items'), findsOneWidget);
    expect(find.descendant(of: find.byType(Badge), matching: find.text('1')), findsOneWidget, reason: 'one outlet ordered');

    await tester.ensureVisible(find.byTooltip('Order PDF'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Order PDF'));
      for (var i = 0; i < 50 && file == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    await tester.pumpAndSettle();
    await tester.pump();
    expect(file, 'RO-1.pdf application/pdf %PDF');

    // Share (top): the day's orders as one PDF.
    file = null;
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Share summary'));
      for (var i = 0; i < 60 && file == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    await tester.pumpAndSettle();
    expect(file, startsWith('Retail Orders '));
    expect(file, endsWith('.pdf application/pdf %PDF'));
    await tester.tap(find.byTooltip('Share order'));
    await tester.pumpAndSettle();
    expect(shared, startsWith('Retail Order RO-1\n'));

    await tester.tap(find.text('Order Summary'));
    await tester.pumpAndSettle();
    expect(find.text('Retail Order Summary'), findsOneWidget);
    expect(find.text('Invoice Code : RO-1'), findsOneWidget);
    expect(find.text('successful'), findsNothing);
  });

  testWidgets('Pending Orders: the SR, a date range, and the PDF of the pending orders', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final db = OrderedDb();
    final auth = AuthService(db, ApiClient())..user = AppUser(id: 'u1', name: 'Md. Abdul Momin', phone: '01700000000', role: 'SR', initials: 'AM');
    String? file;
    await tester.pumpWidget(MaterialApp(
      home: RetailOrderScreen(auth: auth, now: now, locator: () async => near, shareFile: (bytes, name, mime) async => file = '$name $mime ${String.fromCharCodes(bytes.take(4))}'),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Pending orders'));
    await tester.pumpAndSettle();

    expect(find.text('Pending Orders'), findsOneWidget);
    expect(find.text('Md. Abdul Momin'), findsOneWidget);
    expect(find.text('50067 · SR'), findsOneWidget);
    expect(find.text('1 pending order'), findsOneWidget);
    expect(find.text('RO-1'), findsOneWidget);
    expect(db.pendingAsked.last, {'sr': 'e1', 'from': DateTime.utc(2026, 12, 13), 'to': DateTime.utc(2026, 12, 13)});

    await tester.runAsync(() async {
      await tester.tap(find.text('Download PDF'));
      for (var i = 0; i < 60 && file == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    await tester.pumpAndSettle();
    expect(file, 'Pending Orders 13-Dec-2026.pdf application/pdf %PDF');
  });
}

/// RetailDb with today's order ord1 of Momin Store (o2) readable.
class OrderedDb extends RetailDb {
  final pendingAsked = <Map<String, Object?>>[];
  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    if (sql.contains('LEFT JOIN LATERAL')) return super.query(sql, params);
    if (sql.contains('SELECT "outletId" FROM rtm_orders WHERE id')) return [{'outletId': 'o2'}];
    if (sql.contains('SELECT id, "outletId" FROM rtm_orders')) {
      pendingAsked.add(params);
      return [{'id': 'ord1', 'outletId': 'o2'}];
    }
    if (sql.contains('o."distributorId", o."channelId"')) {
      return [{'id': 'o2', 'code': 'OUT-o2', 'name': 'Momin Store', 'distributorId': 'd1', 'channelId': null, 'latitude': 24.85, 'longitude': 89.37, 'distributor': 'D001 · Bogura Traders', 'mainNode': 'm1', 'noOrder': false}];
    }
    if (sql.contains('LEFT JOIN employees e ON e.id = o."srId"')) {
      return [{'id': 'ord1', 'number': 'RO-1', 'orderDate': DateTime.utc(2026, 12, 13), 'createdAt': DateTime.utc(2026, 12, 13, 5), 'status': 'PENDING', 'subtotal': 2500.5, 'discount': 0.0, 'total': 2500.5, 'remarks': null, 'sr': 'Md. Abdul Momin', 'delivered': false, 'collected': 0.0}];
    }
    if (sql.contains('FROM rtm_order_lines l JOIN items i')) {
      return [{'itemId': 'i1', 'name': 'Bonruti', 'uom': 'Pcs', 'imageUrl': null, 'qty': 250.05, 'rate': 10.0, 'amount': 2500.5, 'discount': 0.0, 'isFree': false}];
    }
    if (sql.contains('FROM rtm_deliveries')) return [{'balance': 0.0}];
    return super.query(sql, params);
  }
}
