import 'dart:convert';

import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/cloudinary.dart';
import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/profile/profile_photo.dart';
import 'package:bridge_one/rtm/outlet_api.dart';
import 'package:bridge_one/rtm/outlet_details_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A 1×1 PNG.
final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

Map<String, dynamic> node(String id, String name, String layer, String? parent) => {
      'id': id,
      'name': name,
      'code': id.toUpperCase(),
      'parentId': parent,
      'officeId': null,
      'layerCode': layer,
      'layerName': {'TER': 'Territory', 'BP': 'Base Point', 'RTE': 'Route', 'MKT': 'Market'}[layer],
    };

/// Outlet o1 "Mariner group" in Bogura Sadar › Colony › Niscintopur, with its picture and a PDF.
class DetailsDb extends Database {
  DetailsDb({this.found = true}) : super(url: 'postgresql://t:t@t/t');
  final bool found;
  Map<String, Object?>? params;

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    if (sql.contains('SELECT "isMaster" FROM users')) return [{'isMaster': true}];
    if (sql.contains('FROM employees e JOIN offices o')) {
      return [{'id': 'e1', 'employeeCode': '50067', 'name': 'Md. Abdul Momin', 'designation': 'SR', 'isActive': true, 'officeId': 'o1', 'businessUnitId': 'bu1'}];
    }
    if (sql.contains('FROM sales_territory_nodes n JOIN sales_territory_layers')) {
      return [node('t1', 'Bogura Territory', 'TER', null), node('bp1', 'Bogura Sadar (Joyguru Ashram Road)', 'BP', 't1'), node('r1', 'Colony', 'RTE', 'bp1'), node('m1', 'Niscintopur', 'MKT', 'r1')];
    }
    if (sql.contains('FROM sales_territory_employees')) return [{'nodeId': 'bp1'}];
    if (sql.contains('LEFT JOIN offices off')) {
      this.params = params;
      if (!found) return const [];
      return [
        {
          'id': 'o1',
          'code': '12345',
          'name': 'Mariner group',
          'nameBn': 'মেরিনার গ্রুপ',
          'partnerCode': null,
          'category': null,
          'businessType': null,
          'tradeLicense': '123456789',
          'ownerName': 'Arif',
          'contactPerson': '01317535650',
          'phone': '01335149009',
          'ownerPhone': null,
          'email': null,
          'nid': null,
          'dateOfBirth': null,
          'maritalStatus': null,
          'address': 'Mohakhali',
          'latitude': 23.7811387,
          'longitude': 90.4014144,
          'creditLimit': 5000.0,
          'status': 'APPROVED',
          'approvedBy': 'HR Admin',
          'isActive': true,
          'createdBy': 'Md. Abdul Momin',
          'createdAt': DateTime.utc(2026, 12, 12, 4),
          'district': 'Dhaka',
          'division': 'Dhaka',
          'thana': 'Gulshan',
          'channel': null,
          'distributor': 'D001 · Bogura Traders',
          'office': 'Bogura Depot',
        },
      ];
    }
    if (sql.contains('SELECT "nodeId" FROM rtm_outlet_areas')) return [{'nodeId': 'm1'}];
    if (sql.contains('FROM rtm_outlet_attachments')) {
      return [
        {'id': 'f1', 'kind': 'IMAGE', 'storageKey': 'rtm-outlets/o1/pic', 'originalName': 'Outlet picture.jpg', 'mimeType': 'image/png', 'size': 70},
        {'id': 'f2', 'kind': 'DOCUMENT', 'storageKey': 'rtm-outlets/o1/doc', 'originalName': 'Trade License - license.pdf', 'mimeType': 'application/pdf', 'size': 204800},
      ];
    }
    return const [];
  }
}

CloudinaryStore cloud() => CloudinaryStore(cloudName: 'demo', uploadPreset: 'p', client: MockClient((req) async => http.Response.bytes(png, 200)));

void main() {
  test('the details: areas as Base Point › Route › Market, picture and documents', () async {
    final db = DetailsDb();
    final o = await OutletApi(db, userId: 'u1', userName: 'Md. Abdul Momin').details('o1');
    expect(o.name, 'Mariner group');
    expect(o.areas.single.basePoint, 'Bogura Sadar (Joyguru Ashram Road)');
    expect(o.areas.single.route, 'Colony');
    expect(o.areas.single.market, 'Niscintopur');
    expect(o.picture!.key, 'rtm-outlets/o1/pic');
    expect(o.documents.single.name, 'Trade License - license.pdf');
    expect(db.params!['nodes'], unorderedEquals(['bp1', 'r1', 'm1']));
    await expectLater(OutletApi(DetailsDb(found: false), userId: 'u1', userName: 'x').details('o9'), throwsA(isA<OutletException>()));
  });

  testWidgets('Outlet Details shows every section', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    ProfilePhotos.store = cloud();
    addTearDown(() => ProfilePhotos.store = null);
    final opened = <Uri>[];
    final auth = AuthService(DetailsDb(), ApiClient())..user = AppUser(id: 'u1', name: 'Md. Abdul Momin', phone: '01700000000', role: 'SR', initials: 'AM');
    await tester.pumpWidget(MaterialApp(
      home: OutletDetailsScreen(auth: auth, outletId: 'o1', locator: () async => (lat: 23.7812387, lng: 90.4014144, accuracy: 6.0), opener: (u) async => opened.add(u)),
    ));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    expect(find.text('Outlet Details'), findsOneWidget);
    expect(find.text('Mariner group'), findsOneWidget);
    expect(find.text('12345'), findsOneWidget);
    expect(find.bySemanticsLabel('Outlet picture'), findsOneWidget);
    expect(find.text('Basic Information'), findsOneWidget);
    expect(find.text('123456789'), findsOneWidget);
    expect(find.text('N/A'), findsWidgets);
    expect(find.text('23.7811387'), findsOneWidget);

    await tester.tap(find.text('01335149009'));
    expect(opened.single, Uri(scheme: 'tel', path: '01335149009'));
    await tester.tap(find.text('Check from here'));
    await tester.pumpAndSettle();
    expect(find.text('11 m (±6 m) · order allowed'), findsOneWidget);

    Future<void> scrollTo(Finder f) async {
      final position = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      while (f.evaluate().isEmpty && position.pixels < position.maxScrollExtent) {
        position.jumpTo((position.pixels + 250).clamp(0, position.maxScrollExtent));
        await tester.pump();
      }
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
    }

    await scrollTo(find.text('Mohakhali, Gulshan, Dhaka, Dhaka'));
    await scrollTo(find.text('৳ 5,000.00'));
    expect(find.text('Bogura Sadar (Joyguru Ashram Road)'), findsOneWidget);
    expect(find.text('Niscintopur'), findsOneWidget);
    expect(find.text('Bogura Depot'), findsOneWidget);
    await scrollTo(find.text('Trade License - license.pdf'));
    await tester.tap(find.text('Trade License - license.pdf'));
    expect(opened.last.toString(), contains('res.cloudinary.com/demo/raw/upload/bridgeone/rtm-outlets/o1/doc'));
    await scrollTo(find.text('Approved by'));
    expect(find.text('HR Admin'), findsOneWidget);
  });
}
