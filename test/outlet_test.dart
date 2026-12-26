import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/cloudinary.dart';
import 'package:bridge_one/core/place.dart' show Fix;
import 'package:bridge_one/rtm/outlet_api.dart';
import 'package:bridge_one/rtm/outlet_geofence.dart';
import 'package:bridge_one/rtm/outlet_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_db.dart';

/// A 1×1 PNG.
final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
final pdf = Uint8List.fromList(utf8.encode('%PDF-1.4 test'));

Map<String, dynamic> node(String id, String name, String layer, String? parent) => {
      'id': id,
      'name': name,
      'code': id.toUpperCase(),
      'parentId': parent,
      'officeId': null,
      'layerCode': layer,
      'layerName': {'TER': 'Territory', 'BP': 'Base Point', 'RTE': 'Route', 'MKT': 'Market'}[layer],
    };

/// SR e1 (50067) of business unit bu1, placed on Base Point bp1 (Bogura Sadar):
/// Territory t1 › Base Points bp1, bp2 › Routes r1 (Colony), r2 › Markets m1 (Niscintopur), m2.
class OutletDb extends FakeDb {
  OutletDb({this.designation = 'SR', this.assigned = const ['bp1'], this.distributors = 1, this.approval});
  final String designation;
  final List<String> assigned;
  final int distributors;
  final bool? approval;
  final outlets = <Map<String, dynamic>>[];
  final areas = <Map<String, Object?>>[];
  final files = <Map<String, Object?>>[];
  final notified = <String>[];
  final located = <Map<String, Object?>>[];

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    if (sql.contains('SELECT "isMaster" FROM users')) return [{'isMaster': true}];
    queries.add(sql);
    if (sql.contains('FROM employees e JOIN offices o')) {
      return [
        {'id': 'e1', 'employeeCode': '50067', 'name': 'Md. Abdul Momin', 'designation': designation, 'isActive': true, 'officeId': 'o1', 'businessUnitId': 'bu1'},
      ];
    }
    if (sql.contains('FROM sales_territory_nodes n JOIN sales_territory_layers')) {
      return [
        node('t1', 'Bogura Territory', 'TER', null),
        node('bp1', 'Bogura Sadar', 'BP', 't1'),
        node('bp2', 'Sherpur', 'BP', 't1'),
        node('r1', 'Colony', 'RTE', 'bp1'),
        node('r2', 'Dhunat Road', 'RTE', 'bp2'),
        node('m1', 'Niscintopur', 'MKT', 'r1'),
        node('m2', 'Sherpur Bazar', 'MKT', 'r2'),
      ];
    }
    if (sql.contains('FROM sales_territory_employees')) return [for (final a in assigned) {'nodeId': a}];
    if (sql.contains("key = 'feature.outletApprovalRequired'")) return approval == null ? const [] : [{'value': '$approval'}];
    if (sql.contains("key = 'outletCodePrefix'")) return const [];
    if (sql.contains('SELECT DISTINCT category')) return [{'category': 'Pharmacy', 'businessType': 'Distributor shop'}];
    if (sql.contains('FROM districts')) return [{'id': 10, 'name': 'Bogura', 'division': 'Rajshahi'}, {'id': 1, 'name': 'Dhaka', 'division': 'Dhaka'}];
    if (sql.contains('FROM thanas ORDER BY')) return [{'id': 'th1', 'districtId': 10, 'name': 'Bogura Sadar'}, {'id': 'th2', 'districtId': 1, 'name': 'Mirpur'}];
    if (sql.contains('SELECT "districtId" FROM thanas')) return [{'districtId': params['id'] == 'th1' ? 10 : 1}];
    if (sql.contains('WITH RECURSIVE up')) {
      return [
        for (var i = 1; i <= distributors; i++) {'id': 'd$i', 'code': 'D00$i', 'name': 'Bogura Traders $i', 'depth': 2},
      ];
    }
    if (sql.contains('FROM rtm_outlets o JOIN customers c')) return outlets;
    if (sql.contains('"partnerCode" = @partner')) return params['partner'] == 'P-TAKEN' ? [{'code': 'OUT-00007'}] : const [];
    if (sql.contains('SELECT count(*)::int AS n FROM rtm_outlets')) return [{'n': 4}];
    if (sql.contains('AS taken FROM rtm_outlets')) return params['code'] == 'OUT-00005' ? [{'taken': 1}] : const [];
    if (sql.contains('INSERT INTO rtm_outlets')) {
      outlets.add({
        ...params,
        'id': params['id'],
        'status': params['status'],
        'createdAt': DateTime.utc(2026, 12, 13, 4),
        'distributorId': params['distributor'],
        'distributor': 'D001 · Bogura Traders 1',
        'createdBy': params['by'],
        'mainNode': null,
        'files': 0,
        'nameBn': params['nameBn'],
        'ownerName': params['owner'],
        'approvedBy': params['approvedBy'],
      });
      return const [];
    }
    if (sql.contains('UPDATE rtm_outlets o SET latitude')) {
      located.add(params);
      return params['id'] == 'o-nolocation' ? [{'id': 'o-nolocation'}] : const [];
    }
    if (sql.contains('INSERT INTO rtm_outlet_areas')) areas.add(params);
    if (sql.contains('INSERT INTO rtm_outlet_attachments')) files.add(params);
    if (sql.contains('FROM approval_pipelines')) return [{'id': 'p1', 'stageId': 's1', 'approverType': 'USER', 'approverId': 'u9', 'userIds': ['u9']}];
    if (sql.contains('INSERT INTO notifications')) notified.add('$params');
    return const [];
  }
}

final uploads = <String>[];
CloudinaryStore cloud() => CloudinaryStore(
      cloudName: 'demo',
      uploadPreset: 'app-preset',
      client: MockClient((req) async {
        uploads.add(utf8.decode(req.bodyBytes, allowMalformed: true).contains('rtm-outlets/') ? 'rtm' : 'other');
        return http.Response('{"public_id":"x"}', 200);
      }),
    );

OutletApi api(OutletDb db, {CloudinaryStore? store}) => OutletApi(db, userId: 'u1', userName: 'Md. Abdul Momin', store: store);

/// [OutletDb] with a Route set for today in SR Calendar Setup: Colony (r1) and its market.
class RouteDayDb extends OutletDb {
  RouteDayDb({super.designation, super.assigned});

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    if (sql.contains('FROM rtm_sr_calendar_days c JOIN sales_territory_nodes n')) return [{'id': 'r1', 'name': 'Colony'}, {'id': 'm1', 'name': null}];
    return super.query(sql, params);
  }
}

/// [RouteDayDb] with two outlets: o1 on today's Route, o2 on another.
class TwoRoutesDb extends RouteDayDb {
  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    Map<String, dynamic> row(String id, String name, String node) => {
      'id': id, 'code': 'OUT-$id', 'name': name, 'nameBn': null, 'status': 'APPROVED', 'createdAt': DateTime.utc(2026, 12, 1), 'phone': null, 'ownerName': null,
      'address': null, 'approvedBy': null, 'createdBy': 'someone', 'latitude': null, 'longitude': null, 'distributor': 'D001 · Bogura Traders', 'mainNode': node, 'files': 0,
    };
    if (sql.contains('FROM rtm_outlets o JOIN customers c')) return [row('o1', 'Momin Store', 'm1'), row('o2', 'Sherpur Shop', 'm2')];
    if (sql.contains('SELECT DISTINCT "outletId"::text AS id FROM rtm_outlet_areas')) {
      return [if ((params['nodes'] as List).contains('m1')) {'id': 'o1'}];
    }
    return super.query(sql, params);
  }
}

OutletInput valid() => OutletInput(name: 'Momin Store', phone: '01711000000', ownerName: 'Abdul Momin', contactPerson: 'Rahim', areaNodeIds: ['m1'], latitude: 24.85, longitude: 89.37, locationAccuracy: 8);

void main() {
  test("Outlet List keeps to today's Route in SR Calendar Setup", () async {
    final today = await api(TwoRoutesDb()).listToday();
    expect(today.route, 'Colony');
    expect(today.rows.map((o) => o.name), ['Momin Store']);
  });

  test('today''s Route in SR Calendar Setup: the form keeps to it and outlets elsewhere are refused', () async {
    // A manager (all Base Points) with a Route today sees only that Route and its Base Point.
    final form = await api(RouteDayDb(designation: 'TSM', assigned: const [])).form();
    expect(form.dayRoute?.name, 'Colony');
    expect(form.basePoints.map((b) => b.name), ['Bogura Sadar']);
    expect(form.under('bp1').map((r) => r.name), ['Colony']);
    expect(form.under('r1').map((m) => m.name), ['Niscintopur']);
    expect(form.baseOf('r1'), 'bp1');
    expect(form.baseOf('m1'), 'bp1');

    final db = RouteDayDb(designation: 'TSM', assigned: const []);
    await expectLater(api(db).create(valid()..areaNodeIds = ['m2']), throwsA(isA<OutletException>().having((e) => e.message, 'message', contains('only on your route today: Colony'))));
    await expectLater(api(db).create(valid()..areaNodeIds = ['bp1']), throwsA(isA<OutletException>()));
    await api(db).create(valid());
    expect(db.outlets, hasLength(1));
    expect((await api(OutletDb()).form()).dayRoute, isNull, reason: 'no Route today: not limited');
  });

  test('the phone''s place picks the division, district and thana that match exactly', () async {
    final form = await api(OutletDb()).form();
    final m = form.matchPlace(division: 'Rajshahi Division', district: 'Bogura District', localities: [null, 'Bogura']);
    expect(m, (division: 'Rajshahi', districtId: 10, thanaId: 'th1'));
    final dhaka = form.matchPlace(division: 'Dhaka Division', district: 'Dhaka', localities: ['Mirpur', 'Dhaka']);
    expect(dhaka, (division: 'Dhaka', districtId: 1, thanaId: 'th2'));
    expect(form.matchPlace(division: 'Sylhet Division', district: 'Sylhet'), (division: null, districtId: null, thanaId: null));
  });
  test('an SR sees only their Base Point, with its Routes and Markets', () async {
    final form = await api(OutletDb()).form();
    expect(form.basePoints.map((b) => b.name), ['Bogura Sadar']);
    expect(form.under('bp1').map((r) => r.name), ['Colony']);
    expect(form.under('r1').map((m) => m.name), ['Niscintopur']);
    expect(form.under('bp2'), isEmpty);
    expect(form.categories, contains('Pharmacy'));
    expect(form.categories, contains('Grocery'));
    expect(form.businessTypes, contains('Distributor shop'));
    expect(form.divisions, ['Dhaka', 'Rajshahi']);
    expect(form.thanasOf(10).single.name, 'Bogura Sadar');
    expect(form.approvalRequired, isTrue);
  });

  test('an SR placed on the Territory gets every Base Point under it; an SR placed nowhere sees none', () async {
    expect((await api(OutletDb(assigned: ['t1'])).form()).basePoints.map((b) => b.id), ['bp1', 'bp2']);
    expect((await api(OutletDb(assigned: [])).form()).basePoints, isEmpty);
  });

  test('a TSM, RSM or DSM sees only the Base Points under their place in Sales Setup, not the whole business unit', () async {
    Future<List<String>> bases(String designation, List<String> assigned) async =>
        [for (final b in (await api(TwoTerritoryDb(designation: designation, assigned: assigned)).form()).basePoints) b.id];
    expect(await bases('TSM', ['t1']), ['bp1', 'bp2'], reason: 'not bp3 of the other Territory');
    expect(await bases('RSM', ['t2']), ['bp3']);
    expect(await bases('DSM', ['d1']), ['bp1', 'bp2', 'bp3']);
    expect(await bases('TSM', ['r1']), ['bp1'], reason: 'placed under a Base Point: that Base Point');
    // Not placed in Sales Setup (office staff, management): not limited.
    expect(await bases('Manager', []), ['bp1', 'bp2', 'bp3']);
  });

  test('the form is checked as the ERP checks it', () {
    String? problem(void Function(OutletInput i) change) => OutletApi.problemOf(valid()..let(change));
    expect(OutletApi.problemOf(valid()), isNull);
    expect(problem((i) => i.phone = ''), 'Enter the contact number.');
    expect(problem((i) => i.phone = 'abc'), 'Enter a valid contact number.');
    expect(problem((i) => i.name = ' '), 'Enter the outlet name.');
    expect(problem((i) => i.ownerName = ''), 'Enter the owner name.');
    expect(problem((i) => i.contactPerson = ''), 'Enter the contact person.');
    expect(problem((i) => i.nid = '12345'), 'An NID has 10, 13 or 17 digits.');
    expect(problem((i) => i.email = 'x@'), 'Enter a valid email address.');
    expect(problem((i) => i.creditLimit = '-5'), contains('credit limit'));
    expect(problem((i) => i.areaNodeIds = []), contains('Base Point'));
    expect(problem((i) => i.areaNodeIds = ['m1', 'm1']), 'The same area is added twice.');
  });

  test('files are checked by their content', () {
    expect(OutletFile.of(kind: 'IMAGE', name: 'a.png', bytes: png).mimeType, 'image/png');
    expect(OutletFile.of(kind: 'DOCUMENT', name: 'x/y.pdf', bytes: pdf).name, 'x_y.pdf');
    expect(() => OutletFile.of(kind: 'IMAGE', name: 'a.pdf', bytes: pdf), throwsA(isA<OutletException>()));
    expect(() => OutletFile.of(kind: 'DOCUMENT', name: 'a.txt', bytes: Uint8List.fromList([1, 2, 3])), throwsA(isA<OutletException>()));
    expect(() => OutletFile.of(kind: 'DOCUMENT', name: 'big.pdf', bytes: Uint8List(maxAttachmentBytes + 1)..setAll(0, pdf)), throwsA(isA<OutletException>()));
  });

  test('creating: the next free code, the Base Point distributor, pending approval, areas and files', () async {
    uploads.clear();
    final db = OutletDb();
    final code = await api(db, store: cloud()).create(valid()..partnerCode = 'P-1', files: [OutletFile.of(kind: 'IMAGE', name: 'p.png', bytes: png), OutletFile.of(kind: 'DOCUMENT', name: 'NID - n.pdf', bytes: pdf)]);
    expect(code, 'OUT-00006');
    final o = db.outlets.single;
    expect(o['distributorId'], 'd1');
    expect(o['status'], 'PENDING');
    expect(o['by'], 'Md. Abdul Momin');
    expect(db.areas.single['node'], 'm1');
    expect(db.files.map((f) => f['kind']), ['IMAGE', 'DOCUMENT']);
    expect(db.files.every((f) => (f['key'] as String).startsWith('rtm-outlets/${o['id']}/')), isTrue);
    expect(uploads, ['rtm', 'rtm']);
    expect(db.queries.any((q) => q.contains('pg_advisory_xact_lock')), isTrue);
  });

  test('with Outlet Approval Required off the outlet is approved at once', () async {
    final db = OutletDb(approval: false);
    await api(db).create(valid());
    expect(db.outlets.single['status'], 'APPROVED');
    expect(db.outlets.single['approvedBy'], 'Auto (no approval required)');
  });

  test('the rules for creating', () async {
    Future<void> fails(OutletInput input, String message, {OutletDb? db, List<OutletFile> files = const []}) =>
        expectLater(api(db ?? OutletDb()).create(input, files: files), throwsA(isA<OutletException>().having((e) => e.message, 'message', contains(message))));
    await fails(valid()..areaNodeIds = ['m2'], 'your own Base Points');
    await fails(valid()..areaNodeIds = ['zz'], "sales base");
    await fails(valid()..partnerCode = 'P-TAKEN', 'already used by outlet OUT-00007');
    await fails(valid(), 'Select the distributor', db: OutletDb(distributors: 2));
    await fails(valid()..distributorId = 'd9', "distributor of the outlet's Base Point", db: OutletDb(distributors: 2));
    await fails(valid(), 'No distributor', db: OutletDb(distributors: 0));
    await fails(valid()
      ..districtId = 10
      ..thanaId = 'th2', 'another district');
    await fails(valid(), 'not set up', files: [OutletFile.of(kind: 'IMAGE', name: 'p.png', bytes: png)]);
    // With two distributors, the picked one is used.
    final db = OutletDb(distributors: 2);
    await api(db).create(valid()..distributorId = 'd2');
    expect(db.outlets.single['distributorId'], 'd2');
  });

  testWidgets('Outlet List: empty, then Create Outlet Setup saves an outlet', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final db = OutletDb();
    final auth = AuthService(db, ApiClient())..user = AppUser(id: 'u1', name: 'Md. Abdul Momin', phone: '01700000000', role: 'SR', initials: 'AM');
    await tester.pumpWidget(MaterialApp(
      home: OutletListScreen(auth: auth, locator: () async => (lat: 23.7811459, lng: 90.4014073, accuracy: 8.0), photo: () async => png, document: () async => (name: 'license.pdf', bytes: pdf)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Outlet List'), findsOneWidget);
    expect(find.text('No outlets yet'), findsOneWidget);

    await tester.tap(find.text('Outlet'));
    await tester.pumpAndSettle();
    expect(find.text('Create Outlet Setup'), findsOneWidget);
    expect(find.text('23.7811459'), findsOneWidget);
    await scrollTo(tester, find.widgetWithText(TextField, 'Contact Number *'));
    await tester.enterText(find.widgetWithText(TextField, 'Contact Number *'), '01711000000');
    await scrollTo(tester, find.widgetWithText(TextField, 'Outlet Name *'));
    await tester.enterText(find.widgetWithText(TextField, 'Outlet Name *'), 'Momin Store');
    await scrollTo(tester, find.widgetWithText(TextField, 'Owner Name *'));
    await tester.enterText(find.widgetWithText(TextField, 'Owner Name *'), 'Abdul Momin');
    await scrollTo(tester, find.widgetWithText(TextField, 'Contact Person *'));
    await tester.enterText(find.widgetWithText(TextField, 'Contact Person *'), 'Rahim');
    await scrollTo(tester, find.text('Distributor: D001 · Bogura Traders 1'));
    expect(find.text('Bogura Sadar'), findsOneWidget);

    // Saving without a Route / Market uses the Base Point; pick them instead.
    await scrollTo(tester, find.text('Route *'));
    await tester.tap(find.text('Route *'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Colony'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Market'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Niscintopur'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(db.outlets.single['name'], 'Momin Store');
    expect(db.areas.single['node'], 'm1');
    expect(db.outlets.single['lat'], 23.7811459);
    expect(find.text('Outlet OUT-00006 saved. It is waiting for approval.'), findsOneWidget);
    expect(find.text('Momin Store'), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget);
  });

  testWidgets('a missing required field is shown', (tester) async {
    final db = OutletDb();
    await tester.pumpWidget(MaterialApp(
      home: CreateOutletScreen(api: api(db), locator: () async => (lat: 1.0, lng: 2.0, accuracy: 5.0), photo: () async => null, document: () async => null, place: (_, _) async => null),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Enter the contact number.'), findsOneWidget);
    expect(db.outlets, isEmpty);
  });

  test('the outlet must be pinned at the outlet with a good GPS fix', () {
    expect(OutletApi.problemOf(valid()..latitude = null), 'Stand at the outlet and take its location.');
    expect(OutletApi.problemOf(valid()..locationAccuracy = null), 'Refresh the location at the outlet.');
    expect(OutletApi.problemOf(valid()..locationAccuracy = 40), contains('±40 m'));
    expect(OutletApi.problemOf(valid()..locationAccuracy = 25), isNull);
  });

  test('orders only within 50 m of the outlet', () {
    // 0.0003° of latitude is about 33 m; 0.0006° about 67 m.
    expect(metersBetween(24.85, 89.37, 24.8503, 89.37).round(), 33);
    final near = OutletGeofence.distance('Momin Store', 24.85, 89.37, (lat: 24.8503, lng: 89.37, accuracy: 10));
    expect(near.meters, 33);
    expect(near.inside, isTrue);
    expect(() => OutletGeofence.distance('Momin Store', 24.85, 89.37, (lat: 24.8506, lng: 89.37, accuracy: 10)),
        throwsA(isA<OutletException>().having((e) => e.message, 'message', 'You are 67 m from Momin Store. Go within 50 m of the outlet to take its order.')));
    expect(() => OutletGeofence.distance('Momin Store', null, null, (lat: 24.85, lng: 89.37, accuracy: 10)), throwsA(isA<OutletException>().having((e) => e.message, 'message', contains('no saved location'))));
    expect(() => OutletGeofence.distance('Momin Store', 24.85, 89.37, (lat: 24.85, lng: 89.37, accuracy: 80)), throwsA(isA<OutletException>().having((e) => e.message, 'message', contains('not accurate enough'))));
  });

  test('the geofence reads the outlet from the database', () async {
    final db = FakeDb((sql, params) => sql.contains('FROM rtm_outlets WHERE id') ? [{'name': 'Momin Store', 'latitude': 24.85, 'longitude': 89.37}] : const []);
    expect((await OutletGeofence(db).check('o1', (lat: 24.8502, lng: 89.37, accuracy: 5))).meters, 22);
    await expectLater(OutletGeofence(FakeDb()).check('o1', (lat: 24.85, lng: 89.37, accuracy: 5)), throwsA(isA<OutletException>()));
  });

  test('an outlet without a location gets one, taken at the outlet; a saved one is never moved', () async {
    final db = OutletDb();
    await api(db).setLocation('o-nolocation', (lat: 24.1234567891, lng: 89.1, accuracy: 6));
    expect(db.located.single['lat'], 24.1234568);
    await expectLater(api(db).setLocation('o-located', (lat: 24.1, lng: 89.1, accuracy: 6)), throwsA(isA<OutletException>().having((e) => e.message, 'message', contains('already has a location'))));
    await expectLater(api(db).setLocation('o-nolocation', (lat: 24.1, lng: 89.1, accuracy: 60)), throwsA(isA<OutletException>().having((e) => e.message, 'message', contains('±60 m'))));
  });

  testWidgets('a weak GPS fix is refused when saving', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final db = OutletDb();
    await tester.pumpWidget(MaterialApp(
      home: CreateOutletScreen(api: api(db), locator: () async => (lat: 24.85, lng: 89.37, accuracy: 60.0), photo: () async => null, document: () async => null, place: (_, _) async => null),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('is not accurate enough'), findsOneWidget);
    await scrollTo(tester, find.widgetWithText(TextField, 'Contact Number *'));
    await tester.enterText(find.widgetWithText(TextField, 'Contact Number *'), '01711000000');
    await scrollTo(tester, find.widgetWithText(TextField, 'Outlet Name *'));
    await tester.enterText(find.widgetWithText(TextField, 'Outlet Name *'), 'Momin Store');
    await scrollTo(tester, find.widgetWithText(TextField, 'Owner Name *'));
    await tester.enterText(find.widgetWithText(TextField, 'Owner Name *'), 'Abdul Momin');
    await scrollTo(tester, find.widgetWithText(TextField, 'Contact Person *'));
    await tester.enterText(find.widgetWithText(TextField, 'Contact Person *'), 'Rahim');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Your GPS is ±60 m'), findsOneWidget);
    expect(db.outlets, isEmpty);
  });

  testWidgets('the live GPS keeps the most accurate pin and stops once it is sharp', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final gps = StreamController<Fix>();
    await tester.pumpWidget(MaterialApp(
      home: CreateOutletScreen(
        api: api(OutletDb()),
        locator: () async => throw StateError('the live GPS is used'),
        watch: () => gps.stream,
        photo: () async => null,
        document: () async => null,
        place: (_, _) async => null,
      ),
    ));
    await tester.pump();
    expect(find.text('Finding your location…'), findsOneWidget);

    gps.add((lat: 23.7811056, lng: 90.4014391, accuracy: 34));
    await tester.pump();
    expect(find.text('Improving GPS · ±34 m'), findsOneWidget, reason: 'still listening, not an error');
    expect(find.textContaining('is not accurate enough'), findsNothing);

    gps.add((lat: 23.7810791, lng: 90.4013435, accuracy: 17));
    await tester.pump();
    expect(find.text('Location ready · ±17 m'), findsOneWidget);

    gps.add((lat: 23.7811056, lng: 90.4014391, accuracy: 40)); // a worse reading at the same spot
    await tester.pump();
    expect(find.text('Location ready · ±17 m'), findsOneWidget);
    expect(find.text('23.7810791'), findsOneWidget);

    gps.add((lat: 23.7810800, lng: 90.4013440, accuracy: 8));
    await tester.pump();
    await tester.pump(); // the stop rebuilds once more
    expect(find.text('Location ready · ±8 m'), findsOneWidget);
    expect(gps.hasListener, isFalse, reason: 'stops once within 10 m');
    unawaited(gps.close()); // no listener left, so close() would never complete
    await tester.pumpWidget(const SizedBox());
  });
}

extension<T> on T {
  T let(void Function(T) f) {
    f(this);
    return this;
  }
}

/// Scrolls the form until [finder] is built and on screen (a drag would move the map instead).
Future<void> scrollTo(WidgetTester tester, Finder finder) async {
  final position = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
  while (finder.evaluate().isEmpty && position.pixels < position.maxScrollExtent) {
    position.jumpTo((position.pixels + 250).clamp(0, position.maxScrollExtent));
    await tester.pump();
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

/// Division d1 › Territories t1 (Base Points bp1, bp2) and t2 (Base Point bp3).
class TwoTerritoryDb extends OutletDb {
  TwoTerritoryDb({super.designation, super.assigned});

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    if (sql.contains('FROM sales_territory_nodes n JOIN sales_territory_layers')) {
      queries.add(sql);
      Map<String, dynamic> div(String id, String name) => {...node(id, name, 'TER', null), 'layerCode': 'DIV', 'layerName': 'Division'};
      return [
        div('d1', 'Rajshahi Division'),
        node('t1', 'Bogura Territory', 'TER', 'd1'),
        node('t2', 'Joypurhat Territory', 'TER', 'd1'),
        node('bp1', 'Bogura Sadar', 'BP', 't1'),
        node('bp2', 'Sherpur', 'BP', 't1'),
        node('bp3', 'Joypurhat Sadar', 'BP', 't2'),
        node('r1', 'Colony', 'RTE', 'bp1'),
      ];
    }
    return super.query(sql, params);
  }
}
