import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:geolocator/geolocator.dart';

import '../core/database.dart';
import 'field_day.dart';

/// What [DayTracking.sync] did.
enum TrackingState {
  /// Tracking runs (Day In given, no Day Out yet).
  on,

  /// Off: no Day In today, or Day Out given.
  off,

  /// Should run, but the app may not use the location.
  noPermission,

  /// Should run, but this phone cannot (not Android, or no database link).
  unsupported,
}

/// Tracks the phone between Day In and Day Out.
///
/// After Day In a foreground service (a "Tracking on" notification) saves the phone's
/// position every [interval] to `rtm_location_pings`, also when the app is closed. The
/// ERP shows those points as the day's route (RTM › Employee Tracking › View day).
/// It stops at Day Out (given here or in the ERP), when today's Day In is gone (reset in the
/// ERP's RTM Attendance) or at the end of the day; signing out does not stop it.
class DayTracking {
  static const interval = Duration(minutes: 5);

  static const _key = 'day_tracking';

  /// Fixes not saved yet (no network), kept on the phone so they outlive the service.
  static const _pendingKey = 'day_tracking.pending';

  /// A day offline at most (one fix every 5 minutes).
  static const _maxPending = 300;
  static const _storage = FlutterSecureStorage();
  static const _dhaka = Duration(hours: 6);
  static bool _configured = false;

  static Future<void> _configure() async {
    if (_configured) return;
    await FlutterBackgroundService().configure(
      androidConfiguration: AndroidConfiguration(onStart: _onStart, autoStart: false, autoStartOnBoot: false, isForegroundMode: true, initialNotificationTitle: 'Bridge One · Tracking on', initialNotificationContent: 'Your location is saved until Day Out.', foregroundServiceNotificationId: 7311, foregroundServiceTypes: [AndroidForegroundType.location]),
      iosConfiguration: IosConfiguration(autoStart: false, onForeground: _onStart),
    );
    _configured = true;
  }

  /// Keeps tracking in step with today's attendance: on after Day In, off after Day Out.
  static Future<TrackingState> sync(Database db, FieldDay day) async {
    try {
      final employeeId = day.employeeId;
      if (day.checkedIn && !day.checkedOut && employeeId != null) return await start(db, employeeId);
      await stop();
      // Fixes left from a service that was stopped while offline: the service is not there to send them.
      if (!kIsWeb && db.configured && defaultTargetPlatform == TargetPlatform.android && !await FlutterBackgroundService().isRunning()) {
        await _send(db, await _readPending());
      }
      return TrackingState.off;
    } catch (e) {
      debugPrint('Day tracking: $e');
      return TrackingState.unsupported;
    }
  }

  static Future<TrackingState> start(Database db, String employeeId) async {
    if (kIsWeb || !db.configured || defaultTargetPlatform != TargetPlatform.android) return TrackingState.unsupported;
    // The service runs with "while using the app" location, so it must start while the app is open.
    final permission = await Geolocator.checkPermission();
    if (permission != LocationPermission.whileInUse && permission != LocationPermission.always) return TrackingState.noPermission;
    await _storage.write(key: _key, value: jsonEncode({'url': db.url, 'employeeId': employeeId, 'day': _dhakaDay(DateTime.now())}));
    await _configure();
    final service = FlutterBackgroundService();
    if (!await service.isRunning()) await service.startService();
    return TrackingState.on;
  }

  static Future<void> stop() async {
    await _storage.delete(key: _key);
    if (defaultTargetPlatform != TargetPlatform.android) return;
    await _configure();
    final service = FlutterBackgroundService();
    if (await service.isRunning()) service.invoke('stop');
  }

  static Future<List<Map<String, Object?>>> _readPending() async {
    try {
      final raw = await _storage.read(key: _pendingKey);
      if (raw == null || raw.isEmpty) return [];
      return [
        for (final p in jsonDecode(raw) as List) {...(p as Map<String, dynamic>), 'at': DateTime.parse(p['at'] as String)},
      ];
    } catch (e) {
      debugPrint('Day tracking: unreadable saved fixes ($e)');
      return [];
    }
  }

  static Future<void> _writePending(List<Map<String, Object?>> pending) async {
    try {
      if (pending.isEmpty) {
        await _storage.delete(key: _pendingKey);
      } else {
        await _storage.write(
          key: _pendingKey,
          value: jsonEncode([
            for (final p in pending) {...p, 'at': (p['at'] as DateTime).toIso8601String()},
          ]),
        );
      }
    } catch (e) {
      debugPrint('Day tracking: fixes not kept ($e)');
    }
  }

  /// Whether tracking should stop for [employeeId] on [now]'s Dhaka day: Day Out given, or no Day
  /// In anymore (an admin reset the day in the ERP). Throws when the database cannot be reached.
  static Future<bool> dayOver(Query q, String employeeId, DateTime now) async {
    final bounds = _dayBounds(now);
    final rows = await q('''SELECT kind::text AS kind FROM rtm_visits WHERE "employeeId" = @id AND kind::text IN ('CHECK_IN', 'CHECK_OUT') AND "visitedAt" >= @start AND "visitedAt" < @end''', {'id': employeeId, 'start': bounds.start, 'end': bounds.end});
    final kinds = {for (final r in rows) r['kind']};
    return kinds.contains('CHECK_OUT') || !kinds.contains('CHECK_IN');
  }

  /// Saves [pending] oldest first, until the network fails; what is left stays on the phone.
  /// A fix is saved only while its day still has a Day In: after a reset in the ERP the fixes
  /// still waiting on the phone are dropped, not written back.
  static Future<void> _send(Database db, List<Map<String, Object?>> pending) async {
    if (pending.length > _maxPending) pending.removeRange(0, pending.length - _maxPending);
    final before = pending.length;
    while (pending.isNotEmpty) {
      try {
        final day = _dayBounds(pending.first['at'] as DateTime);
        await db.query('''
          INSERT INTO rtm_location_pings (id, "businessUnitId", "employeeId", "recordedAt", latitude, longitude, "accuracyM", "speedMps")
          SELECT gen_random_uuid(), o."businessUnitId", e.id, @at, @lat, @lng, @accuracy, @speed
            FROM employees e JOIN offices o ON o.id = e."officeId"
           WHERE e.id = @employee
             AND EXISTS (SELECT 1 FROM rtm_visits v WHERE v."employeeId" = e.id AND v.kind::text = 'CHECK_IN' AND v."visitedAt" >= @dayStart AND v."visitedAt" < @dayEnd)''', {...pending.first, 'dayStart': day.start, 'dayEnd': day.end});
        pending.removeAt(0);
      } on Exception {
        // No network: kept for the next time.
        break;
      }
    }
    if (before > 0) await _writePending(pending);
  }

  /// Keeps [fixes] on the phone, as the service does while offline.
  @visibleForTesting
  static Future<void> keepFixes(List<Map<String, Object?>> fixes) => _writePending([...fixes]);

  /// Sends the fixes kept on the phone; returns how many are still waiting.
  @visibleForTesting
  static Future<int> sendKept(Database db) async {
    final pending = await _readPending();
    await _send(db, pending);
    return pending.length;
  }

  static String _dhakaDay(DateTime at) => at.toUtc().add(_dhaka).toIso8601String().substring(0, 10);

  static ({DateTime start, DateTime end}) _dayBounds(DateTime at) {
    final d = at.toUtc().add(_dhaka);
    final start = DateTime.utc(d.year, d.month, d.day).subtract(_dhaka);
    return (start: start, end: start.add(const Duration(days: 1)));
  }
}

/// The service's own isolate: no UI, its own database connection.
@pragma('vm:entry-point')
Future<void> _onStart(ServiceInstance service) async {
  DartPluginRegistrant.ensureInitialized();
  Timer? timer;
  Database? db;
  var stopped = false;
  // Fixes not saved yet (no network): on the phone too, so a stopped service loses none.
  final pending = await DayTracking._readPending();
  var sending = false;

  // One send at a time, or a fix could be saved twice.
  Future<void> send() async {
    final open = db;
    if (sending || open == null) return;
    sending = true;
    try {
      await DayTracking._send(open, pending);
    } finally {
      sending = false;
    }
  }

  Future<void> finish() async {
    if (stopped) return;
    stopped = true;
    timer?.cancel();
    // Fixes taken before Day Out still belong to the day: one last try (the rest stay on the phone).
    await send();
    await DayTracking._storage.delete(key: DayTracking._key);
    await db?.close();
    await service.stopSelf();
  }

  service.on('stop').listen((_) => finish());

  final raw = await DayTracking._storage.read(key: DayTracking._key);
  if (raw == null) return finish();
  final config = jsonDecode(raw) as Map<String, dynamic>;
  final database = db = Database(url: config['url'] as String);
  final employeeId = config['employeeId'] as String;
  final day = config['day'] as String;

  var busy = false;

  Future<void> tick() async {
    if (busy || stopped) return;
    busy = true;
    try {
      final now = DateTime.now();
      if (DayTracking._dhakaDay(now) != day) return await finish();
      // Day Out given (here or in the ERP), or the Day In reset in the ERP: stop. Offline: keep tracking.
      try {
        if (await DayTracking.dayOver(database.query, employeeId, now)) return await finish();
      } on Exception {
        // No network (or no answer): decide again next time.
      }

      try {
        final p = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 60)),
        );
        if (!p.isMocked) {
          pending.add({'employee': employeeId, 'at': p.timestamp.toUtc(), 'lat': p.latitude, 'lng': p.longitude, 'accuracy': p.accuracy.isFinite ? p.accuracy.round() : null, 'speed': p.speed.isFinite && p.speed >= 0 ? double.parse(p.speed.toStringAsFixed(2)) : null});
          // On the phone before sending: if the service is stopped now, the fix is not lost.
          await DayTracking._writePending(pending);
        }
      } catch (e) {
        debugPrint('Day tracking: no fix ($e)');
      }

      await send();

      if (service is AndroidServiceInstance) {
        final t = now.toUtc().add(DayTracking._dhaka);
        final hh = t.hour % 12 == 0 ? 12 : t.hour % 12;
        final clock = '$hh:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
        service.setForegroundNotificationInfo(title: 'Bridge One · Tracking on', content: pending.isEmpty ? 'Location saved at $clock. Stops at Day Out.' : 'Offline: ${pending.length} location(s) waiting to be saved.');
      }
    } catch (e) {
      // Anything else: this tick is lost, the next one tries again.
      debugPrint('Day tracking: $e');
    } finally {
      busy = false;
    }
  }

  await tick();
  if (!stopped) timer = Timer.periodic(DayTracking.interval, (_) => tick());
}
