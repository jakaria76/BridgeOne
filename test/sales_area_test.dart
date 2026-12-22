import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/attendance/attendance_view.dart';
import 'package:bridge_one/attendance/field_day.dart';
import 'package:bridge_one/attendance/sales_area.dart';
import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_db.dart';

final places = BdPlaces.fromJson(jsonDecode(File(BdPlaces.asset).readAsStringSync()) as Map<String, dynamic>);

/// A small Sales Setup: Bangladesh › Bogura division › Bogura Territory › two Base Points, a
/// route named after a bazar, and a Dhaka Metro territory whose "Mirpur" is Dhaka's, not Kushtia's.
final nodes = [
  const AreaNode(id: 'nat', parentId: null, name: 'Bangladesh', level: 1, layer: 'National'),
  const AreaNode(id: 'div', parentId: 'nat', name: 'Bogura', level: 2, layer: 'Division'),
  const AreaNode(id: 'ter', parentId: 'div', name: 'Bogura Territory', level: 3, layer: 'Territory'),
  const AreaNode(id: 'bp1', parentId: 'ter', name: 'Bogura Sadar', level: 4, layer: 'Base Point'),
  const AreaNode(id: 'bp2', parentId: 'ter', name: 'Sonatala', level: 4, layer: 'Base Point'),
  const AreaNode(id: 'rte', parentId: 'bp2', name: 'Kachari Bazar', level: 5, layer: 'Route'),
  const AreaNode(id: 'metro', parentId: 'nat', name: 'Dhaka Metro', level: 2, layer: 'Division'),
  const AreaNode(id: 'mir', parentId: 'metro', name: 'Mirpur Territory', level: 3, layer: 'Territory'),
  const AreaNode(id: 'mir2', parentId: 'mir', name: 'Mirpur-2', level: 4, layer: 'Base Point'),
];

void main() {
  test('place names match across spellings', () {
    expect(placeKey('Jamalpur Sodar'), placeKey('Jamalpur Sadar'));
    expect(placeKey('Bogura Territory'), 'bogra');
    expect(placeKey('Boxigonj'), 'boxiganj');
    expect(places.district('Chattogram')?.name, 'Chittagong');
    expect(places.district('Barishal')?.name, 'Barisal');
    expect(places.upazila('Ullapara').single.district, 'Sirajganj'); // "Ullah Para" in the map data
    expect(nameParts('Rajbari+Faridpur Territory'), ['Rajbari', 'Faridpur Territory']);
    expect(nameParts('Battola Bazar, Muktagachha'), ['Battola Bazar', 'Muktagachha']);
  });

  test('every node gets the circle covering everything below it', () {
    final map = AreaMap(places, nodes);
    final sadar = map.own['bp1']!, sonatala = map.own['bp2']!;
    expect(places.nearestName(sadar.lat, sadar.lng), 'Bogra Sadar');
    expect(places.nearestName(sonatala.lat, sonatala.lng), contains('Sonatola'));
    // The territory covers both Base Points whole.
    final ter = map.areaOf('ter')!;
    for (final c in [sadar, sonatala]) {
      expect(ter.distanceTo(c.lat, c.lng) + c.radiusM, lessThanOrEqualTo(ter.radiusM + 1));
    }
    // A bazar route is not on the map: it takes its Base Point's circle.
    expect(map.own.containsKey('rte'), isFalse);
    expect(map.areaOf('rte'), same(map.areaOf('bp2')));
    // Mirpur under Dhaka Metro is Dhaka's Mirpur, a few km across.
    final mirpur = map.areaOf('mir')!;
    expect(places.nearestName(mirpur.lat, mirpur.lng), contains('Dhaka'));
    expect(mirpur.radiusM, lessThan(10000));
    // The country covers both divisions.
    final nat = map.areaOf('nat')!;
    expect(nat.contains(mirpur.lat, mirpur.lng) && nat.contains(ter.lat, ter.lng), isTrue);
    expect(map.countBelow('ter'), (located: 2, total: 4));
  });

  test('enclose reaches the far edge of every circle', () {
    const a = AreaCircle(24.0, 90.0, 1000), b = AreaCircle(24.1, 90.1, 2000);
    final c = enclose([a, b])!;
    for (final x in [a, b]) {
      expect(c.distanceTo(x.lat, x.lng) + x.radiusM, lessThanOrEqualTo(c.radiusM));
    }
    expect(enclose(const []), isNull);
    expect(SalesArea.size(47200), '47 km');
    expect(SalesArea.size(2100), '2.1 km');
    expect(SalesArea.size(850), '850 m');
  });

  /// The employee's chosen radius, as app_sales_area_radius keeps it (null: no table yet).
  int? saved;
  var tableMade = false;

  FakeDb salesDb({required bool assigned}) => FakeDb((sql, params) {
        if (sql.contains('app_sales_area_radius')) {
          if (sql.contains('to_regclass')) return [{'ok': tableMade}];
          if (sql.startsWith('CREATE TABLE')) tableMade = true;
          if (sql.startsWith('INSERT')) saved = params['radius'] as int;
          if (sql.startsWith('DELETE')) saved = null;
          if (sql.startsWith('SELECT')) return [if (saved != null) {'radiusM': saved}];
          return const [];
        }
        if (sql.contains('FROM employees e JOIN offices')) {
          return [
            {'id': 'e1', 'officeId': 'o1', 'designation': 'TSM', 'isActive': true, 'terminationDate': null, 'businessUnitId': 'b1'},
          ];
        }
        if (sql.contains('FROM sales_territory_employees te JOIN sales_territory_nodes n')) {
          return assigned
              ? [
                  {'id': 'ter', 'businessUnitId': 'b1'},
                ]
              : const [];
        }
        if (sql.contains('FROM sales_territory_nodes n JOIN sales_territory_layers l')) {
          return [
            for (final n in nodes) {'id': n.id, 'parentId': n.parentId, 'name': n.name, 'level': n.level, 'layer': n.layer},
          ];
        }
        return const [];
      });

  test('the employee area is their assigned nodes with all below', () async {
    final area = await SalesAreaApi.forEmployee(salesDb(assigned: true).query, 'e1', places: () async => places);
    expect(area!.assigned, ['Territory: Bogura Territory']);
    expect(area.circle!.radiusM, greaterThan(10000));
    expect(area.centre, contains('Bogra'));
    expect(area.outlets, 0);
    expect(await SalesAreaApi.forEmployee(salesDb(assigned: false).query, 'e1', places: () async => places), isNull);
  });

  test('three radii: the minimum, 2 km more, 4 km more', () {
    const min = AreaCircle(24.8, 89.4, 51000);
    SalesArea with_(double? chosen) => SalesArea(assigned: const [], minimum: min, centre: 'Bogra Sadar', outlets: 0, chosenM: chosen);
    expect(with_(null).circle!.radiusM, 51000);
    expect(with_(null).widened, isFalse);
    expect(with_(30000).circle!.radiusM, 51000); // below the minimum: the minimum
    expect(with_(53500).circle!.radiusM, 53000); // the nearest choice
    expect(with_(53000).widened, isTrue);
    expect(with_(null).options, [51000, 53000, 55000]);
    expect(with_(53000).circle!.radiusM, 53000);
    expect(with_(55000).circle!.radiusM, 55000);
    expect(with_(500000).circle!.radiusM, 55000); // never past the last choice
    expect(with_(60000).circle!.lat, min.lat); // same centre
  });

  test('a chosen radius is saved for the employee and read back; null goes back to the minimum', () async {
    saved = null;
    tableMade = false;
    final db = salesDb(assigned: true);
    final api = FieldDayApi(db, userId: 'u1', userName: 'TSM One', deviceId: null, places: () async => places);
    final first = (await api.area())!;
    expect(first.widened, isFalse);
    final min = first.minimum!.radiusM;
    final wider = (await api.chooseAreaRadius(min + 2000))!;
    expect(tableMade, isTrue);
    expect(saved, (min + 2000).round());
    expect(wider.circle!.radiusM, min + 2000);
    // Too small is not kept; too big is the last choice.
    expect((await api.chooseAreaRadius(min - 1000))!.widened, isFalse);
    expect(saved, isNull);
    await api.chooseAreaRadius(min * 10);
    expect(saved, (min + 4000).round());
    expect((await api.chooseAreaRadius(null))!.circle!.radiusM, min);
  });

  testWidgets('attendance shows the sales area and its radius', (tester) async {
    saved = null;
    tableMade = false;
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final auth = AuthService(salesDb(assigned: true), ApiClient(baseUrl: 'http://erp.test', client: MockClient((_) async => http.Response('{}', 404))))
      ..user = AppUser(id: 'u1', name: 'TSM One', phone: '01700000000', role: 'USER', initials: 'TO', designation: 'TSM')
      ..expiresAt = DateTime.now().add(const Duration(hours: 12));
    await tester.pumpWidget(MaterialApp(home: CheckInScreen(auth: auth)));
    // The map data is read from the app's assets outside the fake clock.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
    await tester.pump(const Duration(seconds: 1));
    final card = find.byKey(const Key('sales-area'));
    expect(card, findsOneWidget);
    expect(find.descendant(of: card, matching: find.textContaining('Bogura Territory  Territory', findRichText: true)), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('area-radius'))).data, matches(RegExp(r'^\d+ km around .*Bogra')));
    // Widen it: three choices, the minimum chosen; pick +4 km and save.
    await tester.ensureVisible(find.byKey(const Key('change-radius')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('change-radius')));
    await tester.pumpAndSettle();
    for (final i in [0, 1, 2]) {
      expect(find.byKey(Key('radius-$i')), findsOneWidget);
    }
    expect(find.text('+2 km beyond the minimum'), findsOneWidget);
    expect(find.text('+4 km beyond the minimum'), findsOneWidget);
    await tester.tap(find.byKey(const Key('radius-2')));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();
    expect(saved, isNotNull);
    expect(tester.widget<Text>(find.byKey(const Key('area-radius'))).data, contains('widened from'));
    expect(find.text('Change radius'), findsOneWidget);
  });
}
