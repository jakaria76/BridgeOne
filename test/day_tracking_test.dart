import 'package:bridge_one/attendance/day_tracking.dart';
import 'package:bridge_one/core/database.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

/// Saves [allow] inserts, then fails like a phone with no network.
class PingDb extends Database {
  PingDb({this.allow = 1 << 30}) : super(url: 'postgres://test');

  int allow;
  final saved = <Map<String, Object?>>[];

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    expect(sql, contains('INSERT INTO rtm_location_pings'));
    if (allow == 0) throw Exception('no network');
    allow--;
    saved.add(params);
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
}
