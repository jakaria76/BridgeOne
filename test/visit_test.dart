import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/device.dart';
import 'package:bridge_one/hr/visit_api.dart';
import 'package:bridge_one/hr/visit_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

/// This phone.
const phone = ThisDevice(id: 'phone-1', name: 'Test phone', platform: 'android');

/// 13 Dec 2026, 10:00 in Dhaka.
final now = DateTime.utc(2026, 12, 13, 4);

/// rtm_visits for one employee, kept in memory: checked in at 9:05 today unless told otherwise.
class VisitDb extends FakeDb {
  VisitDb({bool checkedIn = true, bool checkedOut = false}) {
    if (checkedIn) punches.add({'kind': 'CHECK_IN', 'visitedAt': DateTime.utc(2026, 12, 13, 3, 5)});
    if (checkedOut) punches.add({'kind': 'CHECK_OUT', 'visitedAt': DateTime.utc(2026, 12, 13, 3, 50)});
  }

  final punches = <Map<String, dynamic>>[];
  final visits = <Map<String, dynamic>>[];

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    queries.add(sql);
    if (sql.contains('WHERE e."userId" = @user')) {
      return [
        {'id': 'e1', 'name': 'Md. Rubel', 'isActive': true, 'terminationDate': null, 'businessUnitId': 'b1'},
      ];
    }
    if (sql.contains('SELECT kind::text AS kind FROM rtm_visits')) {
      final start = params['start'] as DateTime, end = params['end'] as DateTime;
      return [
        for (final p in [...punches, ...visits.map((v) => {'kind': 'VISIT', 'visitedAt': v['visitedAt']})])
          if (!(p['visitedAt'] as DateTime).isBefore(start) && (p['visitedAt'] as DateTime).isBefore(end)) {'kind': p['kind']},
      ];
    }
    if (sql.contains("v.kind = 'VISIT'")) {
      return [
        for (final v in visits.reversed)
          if (!(v['visitedAt'] as DateTime).isBefore(params['from'] as DateTime) && (v['visitedAt'] as DateTime).isBefore(params['to'] as DateTime)) v,
      ];
    }
    if (sql.contains('INSERT INTO rtm_visits')) {
      visits.add({
        'id': 'v${visits.length}',
        'visitedAt': now,
        'remarks': params['remarks'],
        'latitude': params['lat'],
        'longitude': params['lng'],
        'accuracyM': params['accuracy'],
        'outlet': null,
        'by': params['by'],
      });
    }
    return const [];
  }
}

void main() {
  test('remarks keep name, address and reason, and give them back', () {
    final text = VisitApi.remarksOf(' Uttara  Distributor ', 'House 12 · Road 5', 'Stock check');
    expect(text, 'Uttara Distributor · House 12 - Road 5 · Stock check');
    expect(VisitApi.partsOf(text), ('Uttara Distributor', 'House 12 - Road 5', 'Stock check'));
    expect(VisitApi.partsOf('Just a note'), ('Just a note', null, null));
    expect(VisitApi.remarksOf('a' * 200, 'b' * 200, 'c').length, 300);
  });

  test('a visit is logged between check in and check out only', () async {
    Future<String?> blocked(VisitDb db) async => (await VisitApi(db, userId: 'u1', userName: 'Rubel', device: () async => phone, now: now).overview()).blocked;
    expect(await blocked(VisitDb()), isNull);
    expect(await blocked(VisitDb(checkedIn: false)), startsWith('Give Day In first'));
    expect(await blocked(VisitDb(checkedOut: true)), startsWith('You have given Day Out'));

    final db = VisitDb(checkedIn: false);
    await expectLater(
      VisitApi(db, userId: 'u1', userName: 'Rubel', device: () async => phone, now: now).create(name: 'Market', address: 'Haripur', reason: 'Survey', latitude: 26.0, longitude: 88.4),
      throwsA(isA<VisitException>()),
    );
    expect(db.visits, isEmpty);
  });

  test('create saves a VISIT at the position, under the check-in lock', () async {
    final db = VisitDb();
    final api = VisitApi(db, userId: 'u1', userName: 'Rubel', device: () async => phone, now: now);
    await api.create(name: 'Haripur Bazar', address: 'Haripur, Thakurgaon', reason: 'New outlet survey', latitude: 26.0123456789, longitude: 88.4, accuracy: 11.6);
    final v = db.visits.single;
    expect(v['remarks'], 'Haripur Bazar · Haripur, Thakurgaon · New outlet survey');
    expect(v['latitude'], 26.0123457);
    expect(v['accuracyM'], 12);
    expect(v['by'], 'Rubel');
    expect(db.queries.any((q) => q.contains('pg_advisory_xact_lock(hashtext(@id::text))')), isTrue);

    final o = await api.overview();
    expect(o.visits.single.name, 'Haripur Bazar');
    expect(o.visits.single.address, 'Haripur, Thakurgaon');
    expect(o.visits.single.reason, 'New outlet survey');
    // Last year has none.
    expect((await api.overview(year: 2025)).visits, isEmpty);
  });

  testWidgets('Visit Tracker: empty year, Create Visit fills the address, then the visit', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final db = VisitDb();
    final auth = AuthService(db, ApiClient(), readDevice: () async => phone)
      ..user = AppUser(id: 'u1', name: 'Md. Rubel', phone: '01700000000', role: 'USER', initials: 'MR')
      ..expiresAt = DateTime.now().add(const Duration(hours: 12));
    await tester.pumpWidget(MaterialApp(home: VisitTrackerScreen(auth: auth, now: now, locator: () async => (lat: 26.01, lng: 88.4, accuracy: 9.0))));
    await tester.pumpAndSettle();
    expect(find.text('Visit Tracker'), findsOneWidget);
    expect(find.text('No visits this year'), findsOneWidget);

    await tester.tap(find.text('Visit'));
    await tester.pumpAndSettle();
    expect(find.text('Create Visit'), findsOneWidget);
    expect(find.textContaining('Your location is found (±9 m)'), findsOneWidget);
    for (final hint in ['Enter Visit Name', 'Reason for visit']) {
      expect(find.text(hint), findsOneWidget);
    }

    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(find.text('Enter the visit name'), findsOneWidget);
    expect(db.visits, isEmpty);

    await tester.enterText(find.byKey(const ValueKey('visit-name')), 'Haripur Bazar');
    await tester.enterText(find.byKey(const ValueKey('visit-address')), 'Haripur, Thakurgaon');
    await tester.enterText(find.byKey(const ValueKey('visit-reason')), 'New outlet survey');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();

    expect(db.visits.single['latitude'], 26.01);
    expect(find.text('Visit logged.'), findsOneWidget);
    expect(find.text('TODAY'), findsOneWidget);
    expect(find.text('Haripur Bazar'), findsOneWidget);
    expect(find.text('10:00 AM'), findsOneWidget);
    expect(find.text('2026 · 1 visit'), findsOneWidget);
  });

  testWidgets('before check in, + Visit says why and opens nothing', (tester) async {
    final db = VisitDb(checkedIn: false);
    final auth = AuthService(db, ApiClient(), readDevice: () async => phone)
      ..user = AppUser(id: 'u1', name: 'Md. Rubel', phone: '01700000000', role: 'USER', initials: 'MR')
      ..expiresAt = DateTime.now().add(const Duration(hours: 12));
    await tester.pumpWidget(MaterialApp(home: VisitTrackerScreen(auth: auth, now: now, locator: () async => (lat: 26.01, lng: 88.4, accuracy: 9.0))));
    await tester.pumpAndSettle();
    expect(find.textContaining('Give Day In first'), findsOneWidget);
    await tester.tap(find.text('Visit'));
    await tester.pumpAndSettle();
    expect(find.text('Create Visit'), findsNothing);
  });
}
