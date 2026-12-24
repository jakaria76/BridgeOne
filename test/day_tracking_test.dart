import 'package:bridge_one/attendance/day_tracking.dart';
import 'package:bridge_one/core/database.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

/// Saves [allow] inserts, then fails like a phone with no network.
class PingDb extends Database {
  PingDb({this.allow = 1 << 30}) : super(url: 'postgres://test');

  int allow;
  final saved = <Map<String, Object?>>[];
  final days = <(Object?, Object?)>[];

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    expect(sql, contains('INSERT INTO rtm_location_pings'));
    if (allow == 0) throw Exception('no network');
    allow--;
    expect(sql, contains('EXISTS (SELECT 1 FROM rtm_visits v'), reason: 'a fix is saved only while its day has a Day In');
    saved.add({for (final e in params.entries) if (!e.key.startsWith('day')) e.key: e.value});
    days.add((params['dayStart'], params['dayEnd']));
    return [];
  }
}

Map<String, Object?> fix(int minute) => {'employee': 'e1', 'at': DateTime.utc(2026, 12, 22, 4, minute), 'lat': 23.8, 'lng': 90.4, 'accuracy': 8, 'speed': null};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('offline fixes stay on the phone until the network is back, each saved once', () async {
    await DayTracking.keepFixes([fix(0), fix(5), fix(10)]);

    // The network drops after the first one: two are still kept.
    final offline = PingDb(allow: 1);
    expect(await DayTracking.sendKept(offline), 2);
    expect(offline.saved.map((p) => p['at']), [DateTime.utc(2026, 12, 22, 4, 0)]);

    // Back online (as after the service was stopped and started again): the rest, in order.
    final online = PingDb();
    expect(await DayTracking.sendKept(online), 0);
    expect(online.saved.map((p) => p['at']), [DateTime.utc(2026, 12, 22, 4, 5), DateTime.utc(2026, 12, 22, 4, 10)]);
    expect(online.saved.first, {'employee': 'e1', 'at': DateTime.utc(2026, 12, 22, 4, 5), 'lat': 23.8, 'lng': 90.4, 'accuracy': 8, 'speed': null});

    // Nothing left to send.
    final again = PingDb();
    expect(await DayTracking.sendKept(again), 0);
    expect(again.saved, isEmpty);
  });

  test('at most a day of fixes is kept: the oldest go first', () async {
    await DayTracking.keepFixes([for (var i = 0; i < 305; i++) fix(0).map((k, v) => MapEntry(k, k == 'at' ? DateTime.utc(2026, 12, 22).add(Duration(minutes: 5 * i)) : v))]);
    final db = PingDb(allow: 0);
    expect(await DayTracking.sendKept(db), 300);
    final online = PingDb();
    expect(await DayTracking.sendKept(online), 0);
    expect(online.saved.first['at'], DateTime.utc(2026, 12, 22).add(const Duration(minutes: 25)));
  });

  test('a fix is checked against its own Dhaka day', () async {
    await DayTracking.keepFixes([fix(0)]);
    final db = PingDb();
    await DayTracking.sendKept(db);
    // 4:00 UTC on 22 Dec is 10:00 in Dhaka: the day runs from 21 Dec 18:00 UTC.
    expect(db.days.single, (DateTime.utc(2026, 12, 21, 18), DateTime.utc(2026, 12, 22, 18)));
  });

  group('tracking stops', () {
    Future<bool> over(List<String> kinds) {
      final db = FakeDb((sql, params) {
        expect(sql, contains('FROM rtm_visits'));
        expect(params['id'], 'e1');
        expect(params['start'], DateTime.utc(2026, 12, 23, 18));
        return [for (final k in kinds) {'kind': k}];
      });
      return DayTracking.dayOver(db.query, 'e1', DateTime.utc(2026, 12, 24, 5));
    }

    test('not while the Day In stands and no Day Out', () async => expect(await over(['CHECK_IN']), isFalse));
    test('at Day Out', () async => expect(await over(['CHECK_IN', 'CHECK_OUT']), isTrue));
    test('when the Day In was reset in the ERP', () async => expect(await over([]), isTrue));
  });
}
