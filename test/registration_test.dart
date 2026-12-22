import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/device.dart';
import 'package:bridge_one/core/device_rules.dart';
import 'package:bridge_one/hr/registration_api.dart';
import 'package:bridge_one/hr/registration_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

const phone = ThisDevice(id: 'phone-1', name: 'Rubel phone (Xiaomi 14)', platform: 'android');
const other = ThisDevice(id: 'phone-2', name: 'Karim phone', platform: 'android');

/// employee_devices and employee_attendance_locations kept in memory. Employees e1 (login u1)
/// and e2 (login u2); the approver of both pipelines is the login "boss".
class RegDb extends FakeDb {
  RegDb({this.ready = true});

  final bool ready;
  final masters = <String>{};
  final devices = <Map<String, dynamic>>[];
  final places = <Map<String, dynamic>>[];
  final notes = <Map<String, Object?>>[];
  var _n = 0;

  static const _employees = {
    'e1': {'id': 'e1', 'employeeCode': '50001', 'name': 'Md. Rubel', 'isActive': true, 'terminationDate': null, 'businessUnitId': 'b1', 'userId': 'u1'},
    'e2': {'id': 'e2', 'employeeCode': '50002', 'name': 'Karim', 'isActive': true, 'terminationDate': null, 'businessUnitId': 'b1', 'userId': 'u2'},
  };

  Map<String, Object?> _of(Map<String, dynamic> row) => _employees[row['employeeId']]!;
  bool _open(Map<String, dynamic> r) => r['status'] == 'Pending' || r['status'] == 'Approved';

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> p = const {}]) async {
    queries.add(sql);
    if (sql.contains('to_regclass')) return [{'ok': ready}];
    if (sql.contains('pg_advisory_xact_lock')) return const [];
    if (sql.contains('SELECT "isMaster" FROM users')) return [{'isMaster': masters.contains(p['id'])}];
    if (sql.contains('approval_pipelines')) {
      return [
        {'role': 'approver', 'order': 'PARALLEL', 'sort': 0, 'userId': 'boss'},
        {'role': 'super', 'order': null, 'sort': 0, 'userId': null},
      ];
    }
    if (sql.contains('SELECT DISTINCT "businessUnitId" FROM offices')) return [{'businessUnitId': 'b1'}];
    if (sql.contains('INSERT INTO user_notifications')) {
      notes.add(p);
      return const [];
    }
    if (sql.contains('WHERE e."userId" = @user ORDER BY e."isActive"')) {
      return [for (final e in _employees.values) if (e['userId'] == p['user']) {...e}];
    }

    // ── Devices ──
    if (sql.contains('JOIN users u')) {
      final user = p['user'];
      if (masters.contains(user)) return const [];
      final rows = devices.where((d) => _of(d)['userId'] == user && _open(d) && d['deviceId'] != p['device']).toList()
        ..sort((a, b) => a['status'] == 'Approved' ? -1 : (b['status'] == 'Approved' ? 1 : 0));
      return rows.take(1).toList();
    }
    if (sql.contains('SELECT "deviceId", "deviceName", status FROM employee_devices')) {
      final rows = devices.where((d) => d['employeeId'] == p['id'] && _open(d)).toList();
      return sql.contains('LIMIT 1') ? rows.take(1).toList() : rows;
    }
    if (sql.contains("d.status IN ('Pending', 'Approved') AND d.\"employeeId\" <> @id")) {
      return [for (final d in devices) if (d['deviceId'] == p['device'] && _open(d) && d['employeeId'] != p['id']) {..._of(d)}].take(1).toList();
    }
    if (sql.contains('INSERT INTO employee_devices')) {
      devices.add({
        'id': 'd${_n++}',
        'employeeId': p['id'],
        'deviceId': p['device'],
        'deviceName': p['name'],
        'platform': p['platform'],
        'status': 'Pending',
        'createdAt': DateTime.utc(2026, 12, 13, 4),
        'decidedByName': null,
      });
      return const [];
    }
    if (sql.contains('DELETE FROM employee_devices')) {
      final hit = devices.where((d) => d['id'] == p['id'] && d['employeeId'] == p['employee'] && d['status'] == 'Pending').toList();
      devices.removeWhere(hit.contains);
      return [for (final d in hit) {'id': d['id']}];
    }
    if (sql.contains('"createdAt", "decidedByName" FROM employee_devices')) {
      return [for (final d in devices) if (d['employeeId'] == p['id']) {...d}];
    }
    if (sql.contains('FROM employee_devices d JOIN employees e ON e.id = d."employeeId" JOIN offices o') && sql.contains('d.status = @status')) {
      return [for (final d in devices) if (d['status'] == p['status']) {...d, ..._of(d), 'id': d['id']}];
    }
    if (sql.contains("WHERE d.id = @id AND d.status = 'Approved'")) {
      return [for (final d in devices) if (d['id'] == p['id'] && d['status'] == 'Approved') {..._of(d)}];
    }
    if (sql.contains("d.status = 'Approved' AND d.\"employeeId\" <> @id")) {
      return [for (final d in devices) if (d['deviceId'] == p['device'] && d['status'] == 'Approved' && d['employeeId'] != p['id']) {..._of(d)}].take(1).toList();
    }
    if (sql.contains("UPDATE employee_devices SET status = 'Revoked'")) {
      for (final d in devices) {
        if (d['id'] == p['id'] && d['status'] == 'Approved') d['status'] = 'Revoked';
      }
      return const [];
    }

    // ── Places ──
    if (sql.contains("status <> 'Removed'")) return [for (final l in places) if (l['employeeId'] == p['id'] && l['status'] != 'Removed') {...l}];
    if (sql.contains('FROM employee_attendance_locations') && sql.contains("status = 'Approved'") && !sql.contains(' l ')) {
      return [for (final l in places) if (l['employeeId'] == p['id'] && l['status'] == 'Approved') {...l}];
    }
    if (sql.contains('count(*)::int')) return [{'n': places.where((l) => l['employeeId'] == p['id'] && _open(l)).length}];
    if (sql.contains('"isHomeOffice" AND status IN')) return [for (final l in places) if (l['employeeId'] == p['id'] && l['isHomeOffice'] == true && _open(l)) {...l}].take(1).toList();
    if (sql.contains('INSERT INTO employee_attendance_locations')) {
      places.add({
        'id': 'l${_n++}',
        'employeeId': p['id'],
        'name': p['name'],
        'latitude': p['lat'],
        'longitude': p['lng'],
        'radiusM': p['radius'],
        'isHomeOffice': p['home'],
        'status': 'Pending',
        'createdAt': DateTime.utc(2026, 12, 13, 4),
        'decidedByName': null,
      });
      return const [];
    }
    if (sql.contains('SELECT status FROM employee_attendance_locations WHERE id')) {
      return [for (final l in places) if (l['id'] == p['id'] && l['employeeId'] == p['employee']) {'status': l['status']}];
    }
    if (sql.contains('DELETE FROM employee_attendance_locations')) {
      places.removeWhere((l) => l['id'] == p['id'] && l['status'] == 'Pending');
      return const [];
    }
    if (sql.contains("UPDATE employee_attendance_locations SET status = 'Removed'")) {
      for (final l in places) {
        if (l['id'] == p['id']) l['status'] = 'Removed';
      }
      return const [];
    }
    if (sql.contains('FROM employee_attendance_locations l JOIN')) {
      return [for (final l in places) if (l['status'] == 'Pending') {...l, ..._of(l), 'id': l['id'], 'place': l['name']}];
    }

    // ── Decisions (either table) ──
    if (sql.contains('x."employeeId"')) {
      final rows = sql.contains('FROM employee_devices x') ? devices : places;
      return [for (final r in rows) if (r['id'] == p['id']) {...r, ..._of(r), 'id': r['id']}];
    }
    if (sql.contains('SET status = @status')) {
      final rows = sql.contains('UPDATE employee_devices') ? devices : places;
      final out = <Map<String, dynamic>>[];
      for (final r in rows) {
        if (r['id'] == p['id'] && r['status'] == 'Pending') {
          r['status'] = p['status'];
          r['decidedByName'] = p['by'];
          out.add({'id': r['id']});
        }
      }
      return out;
    }
    return const [];
  }
}

RegistrationApi api(RegDb db, {String user = 'u1', String name = 'Md. Rubel', ThisDevice device = phone}) => RegistrationApi(db, userId: user, userName: name, device: device);

Matcher fails(String start) => throwsA(isA<RegistrationException>().having((e) => e.message, 'message', startsWith(start)));

void main() {
  test('nothing is checked before the ERP has the tables', () async {
    final db = RegDb(ready: false);
    expect(await DeviceRules.signInProblem(db.query, 'u1', 'any'), isNull);
    expect(await DeviceRules.punchProblem(db.query, 'e1', 'any'), isNull);
    expect(await DeviceRules.placesAround(db.query, 'e1', 23.78, 90.40), isEmpty);
    final o = await api(db).overview();
    expect(o.ready, isFalse);
    await expectLater(api(db).registerThisPhone(), fails('Phone and place registration is not set up'));
  });

  test('a phone is registered, approved, and then the only one that signs in and punches', () async {
    final db = RegDb();
    expect(await DeviceRules.punchProblem(db.query, 'e1', phone.id), startsWith('Register this phone first'));

    await api(db).registerThisPhone();
    expect(db.devices.single['status'], 'Pending');
    expect(db.notes.single['user'], 'boss');
    expect(db.notes.single['title'], 'Phone registration to approve');
    await expectLater(api(db).registerThisPhone(), fails('This phone is already waiting for approval'));
    await expectLater(api(db, device: other).registerThisPhone(), fails('Rubel phone (Xiaomi 14) is waiting for approval for you'));
    // Another employee cannot take the same phone.
    await expectLater(api(db, user: 'u2', name: 'Karim').registerThisPhone(), fails('This phone is registered to Md. Rubel (50001)'));

    // Waiting: sign in only on it, and no punching yet.
    expect(await DeviceRules.signInProblem(db.query, 'u1', phone.id), isNull);
    expect(await DeviceRules.signInProblem(db.query, 'u1', other.id), startsWith('This account is waiting for approval of another phone'));
    expect(await DeviceRules.punchProblem(db.query, 'e1', phone.id), startsWith('This phone is waiting for approval'));

    // The employee cannot approve their own; the approver sees and approves it.
    expect(await api(db).requests(), isEmpty);
    final boss = api(db, user: 'boss', name: 'Md. Usuf Ali', device: other);
    expect((await boss.overview()).canApprove, isTrue);
    final waiting = await boss.requests();
    expect(waiting.single.employee, 'Md. Rubel');
    await boss.decide(waiting.single, approve: true);
    expect(db.devices.single['status'], 'Approved');
    expect(db.notes.last['title'], 'Phone registration approved');
    await expectLater(boss.decide(waiting.single, approve: true), fails('This registration was decided in the meantime'));

    expect(await DeviceRules.punchProblem(db.query, 'e1', phone.id), isNull);
    expect(await DeviceRules.punchProblem(db.query, 'e1', other.id), startsWith('Attendance can only be given from your registered phone (Rubel phone'));
    expect(await DeviceRules.signInProblem(db.query, 'u1', other.id), startsWith('This account is registered to another phone'));
    db.masters.add('u1');
    expect(await DeviceRules.signInProblem(db.query, 'u1', other.id), isNull);
    db.masters.clear();

    // An approved phone cannot be withdrawn; once revoked, a new phone can be registered.
    await expectLater(api(db).withdrawDevice(db.devices.single['id'] as String), fails('Only a phone waiting for approval'));
    final approved = await boss.requests(approvedPhones: true);
    await boss.revoke(approved.single);
    expect(db.devices.single['status'], 'Revoked');
    expect(db.notes.last['title'], 'Phone registration revoked');
    expect(await DeviceRules.signInProblem(db.query, 'u1', other.id), isNull);
    await api(db, device: other).registerThisPhone();
    expect((await api(db, device: other).overview()).thisPhone?.status, 'Pending');
  });

  test('only approvers decide, and a pending phone can be withdrawn', () async {
    final db = RegDb();
    await api(db).registerThisPhone();
    final waiting = await api(db, user: 'boss', name: 'Boss').requests();
    final karim = api(db, user: 'u2', name: 'Karim', device: other);
    expect(await karim.requests(), isEmpty);
    expect((await karim.overview()).canApprove, isFalse);
    await expectLater(karim.decide(waiting.single, approve: true), fails('You are not an approver'));
    await expectLater(api(db).decide(waiting.single, approve: true), fails('You cannot decide your own registration'));

    await api(db).withdrawDevice(db.devices.single['id'] as String);
    expect(db.devices, isEmpty);
  });

  test('places: limits, approval and the distance to them', () async {
    final db = RegDb();
    await expectLater(api(db).addPlace(name: ' ', latitude: 23.78, longitude: 90.40, radiusM: 100, homeOffice: false), fails('Enter the location name'));
    await expectLater(api(db).addPlace(name: 'Shop', latitude: 23.78, longitude: 90.40, radiusM: 75, homeOffice: false), fails('Choose a radius'));

    await api(db).addPlace(name: ' Banani office ', latitude: 23.781171234, longitude: 90.401321234, radiusM: 100, homeOffice: true);
    expect(db.places.single['name'], 'Banani office');
    expect(db.places.single['latitude'], 23.7811712);
    expect(db.notes.single['title'], 'Attendance location to approve');
    await expectLater(api(db).addPlace(name: 'Home 2', latitude: 23.7, longitude: 90.4, radiusM: 50, homeOffice: true), fails('Banani office is already your home office address'));

    // Only approved places count.
    expect(await DeviceRules.placesAround(db.query, 'e1', 23.78117, 90.40132), isEmpty);
    final boss = api(db, user: 'boss', name: 'Boss');
    final waiting = await boss.requests();
    expect(waiting.single.isDevice, isFalse);
    expect(waiting.single.detail, 'Within 100 m · Home office');
    await boss.decide(waiting.single, approve: true);
    expect(db.notes.last['title'], 'Attendance location approved');

    await api(db).addPlace(name: 'Gulshan shop', latitude: 23.7925, longitude: 90.4078, radiusM: 200, homeOffice: false);
    await boss.decide((await boss.requests()).single, approve: true);
    final around = await DeviceRules.placesAround(db.query, 'e1', 23.78150, 90.40132);
    expect(around.map((p) => p.name), ['Banani office', 'Gulshan shop']);
    expect(around.first.distanceM, inInclusiveRange(30, 45));
    expect(around.first.distanceM <= around.first.radiusM, isTrue);
    expect(around.last.distanceM, greaterThan(1000));

    // Removing an approved place keeps it as Removed; it no longer counts.
    await api(db).removePlace(db.places.first['id'] as String);
    expect(db.places.first['status'], 'Removed');
    expect((await DeviceRules.placesAround(db.query, 'e1', 23.78150, 90.40132)).map((p) => p.name), ['Gulshan shop']);
    expect((await api(db).overview()).places.map((p) => p.name), ['Gulshan shop']);

    for (var i = 0; i < RegistrationApi.maxPlaces - 1; i++) {
      await api(db).addPlace(name: 'Place $i', latitude: 23.7, longitude: 90.4, radiusM: 50, homeOffice: false);
    }
    await expectLater(api(db).addPlace(name: 'One more', latitude: 23.7, longitude: 90.4, radiusM: 50, homeOffice: false), fails('You can have at most 10 places'));
  });

  test('distance in metres', () {
    expect(DeviceRules.meters(23.78, 90.40, 23.78, 90.40), 0);
    expect(DeviceRules.meters(23.0, 90.0, 24.0, 90.0), closeTo(111195, 50));
  });

  testWidgets('the page registers this phone after the confirmation', (tester) async {
    final db = RegDb();
    final auth = AuthService(db, ApiClient(), readDevice: () async => phone)
      ..user = AppUser(id: 'u1', name: 'Md. Rubel', phone: '01700000000', role: 'USER', initials: 'MR');
    await tester.pumpWidget(MaterialApp(home: RegistrationScreen(auth: auth)));
    await tester.pumpAndSettle();

    // The steps, this phone not registered yet with one button to do it, places optional.
    expect(find.text('Register\nthis phone'), findsOneWidget);
    expect(find.text('YOUR PHONE'), findsOneWidget);
    expect(find.text('Not registered'), findsOneWidget);
    expect(find.text('YOUR PLACES · OPTIONAL'), findsOneWidget);
    expect(find.byKey(const Key('add-place')), findsOneWidget);
    expect(find.text('Approvals'), findsNothing);

    await tester.tap(find.byKey(const Key('register-this-phone')));
    await tester.pumpAndSettle();
    expect(find.text('phone-1'), findsOneWidget);
    expect(find.text('Rubel phone (Xiaomi 14)'), findsWidgets); // on the card and in the dialog
    await tester.tap(find.text('Register'));
    await tester.pumpAndSettle();

    expect(db.devices.single['deviceId'], 'phone-1');
    expect(find.text('Waiting for approval'), findsOneWidget);
    expect(find.byKey(const Key('register-this-phone')), findsNothing);
    expect(find.text('Withdraw registration'), findsOneWidget);
  });

  testWidgets('an approver opens the approvals and approves', (tester) async {
    final db = RegDb();
    await api(db).registerThisPhone();
    final auth = AuthService(db, ApiClient(), readDevice: () async => other)
      ..user = AppUser(id: 'boss', name: 'Md. Usuf Ali', phone: '01700000001', role: 'USER', initials: 'UA');
    await tester.pumpWidget(MaterialApp(home: RegistrationScreen(auth: auth)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Approvals'));
    await tester.pumpAndSettle();
    expect(find.text('Md. Rubel (50001)'), findsOneWidget);
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(db.devices.single['status'], 'Approved');
    expect(find.text('Nothing to approve'), findsOneWidget);
  });
}
