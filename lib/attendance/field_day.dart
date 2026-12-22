import 'dart:math' as math;

import '../core/database.dart';
import '../hr/workspace_access.dart';
import '../core/device_rules.dart';
import 'sales_area.dart';

/// The SR Attendance Config rules that apply to the signed-in employee (set in the ERP).
class CheckInRules {
  CheckInRules.fromJson(Map<String, dynamic> j)
      : inTime = j['inTime'] as String?,
        outTime = j['outTime'] as String?,
        checkInPlace = j['checkInPlace'] as String? ?? 'ANYWHERE',
        radiusM = (j['radiusM'] as num?)?.toInt(),
        outsideAction = j['outsideAction'] as String?,
        maxAccuracyM = (j['maxAccuracyM'] as num?)?.toInt(),
        selfieOnCheckIn = j['selfieOnCheckIn'] == true,
        selfieOnCheckOut = j['selfieOnCheckOut'] == true;

  final String? inTime;
  final String? outTime;

  /// ANYWHERE, FIXED_POINT or NEAR_OUTLET.
  final String checkInPlace;
  final int? radiusM;

  /// BLOCK or FLAG, outside the radius.
  final String? outsideAction;
  final int? maxAccuracyM;
  final bool selfieOnCheckIn;
  final bool selfieOnCheckOut;
}

/// A check-in or check-out made today.
class Punch {
  Punch.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        checkIn = j['kind'] == 'CHECK_IN',
        at = DateTime.parse(j['at'] as String).toLocal(),
        latitude = (j['latitude'] as num?)?.toDouble(),
        longitude = (j['longitude'] as num?)?.toDouble(),
        distanceM = (j['distanceM'] as num?)?.toInt(),
        outOfArea = j['outOfArea'] == true;

  final String id;
  final bool checkIn;
  final DateTime at;
  final double? latitude;
  final double? longitude;
  final int? distanceM;
  final bool outOfArea;
}

/// Today's attendance of the signed-in employee, from the ERP's My Field Day.
class FieldDay {
  FieldDay.fromJson(Map<String, dynamic> j)
      : linked = j['employee'] != null,
        employeeId = (j['employee'] as Map<String, dynamic>?)?['id'] as String?,
        checkedIn = j['checkIn'] != null,
        checkedOut = j['checkOut'] != null,
        punches = [for (final p in (j['punches'] as List? ?? const [])) Punch.fromJson(p as Map<String, dynamic>)],
        rules = j['rules'] == null ? null : CheckInRules.fromJson(j['rules'] as Map<String, dynamic>);

  /// False when this login is not linked to an employee in the ERP.
  final bool linked;

  /// The employee linked to this login (null when [linked] is false).
  final String? employeeId;
  final bool checkedIn;
  final bool checkedOut;
  final List<Punch> punches;
  final CheckInRules? rules;

  /// What the next punch is: check in, check out, or nothing (the day is done).
  bool get canCheckIn => linked && !checkedIn;
  bool get canCheckOut => linked && checkedIn && !checkedOut;
  bool get needsSelfie => canCheckIn ? (rules?.selfieOnCheckIn ?? false) : (rules?.selfieOnCheckOut ?? false);
}

/// A check-in or check-out that was refused, with the message to show.
class AttendanceException implements Exception {
  AttendanceException(this.message);
  final String message;
  @override
  String toString() => message;
}


/// Reads and records today's attendance straight in the ERP database, with the rules of the
/// ERP's My Field Day (`features/rtm/server/field-day.service.ts`): a check-in or check-out
/// is a row in `rtm_visits`, and the SR Attendance Config (`rtm_attendance_configs`) that
/// applies to the employee adds a GPS accuracy limit, a check-in place with a radius, and
/// selfies.
///
/// The employee is always the one linked to the signed-in login (`employees.userId`).
class FieldDayApi {
  FieldDayApi(this.db, {required this.userId, required this.userName, required this.deviceId, this.places});
  final Database db;
  final String userId;

  /// Written as `createdBy`, as the ERP writes the login's name.
  final String userName;

  /// This phone's ID: attendance is given only from the employee's approved phone
  /// (HR › Location & Device). Null when it could not be read.
  final String? deviceId;

  /// Bangladesh's districts and upazilas, to put Sales Setup on the map; without them there is no
  /// sales area.
  final Future<BdPlaces> Function()? places;

  static const selfieUnavailable = 'Your attendance rules ask for a selfie, which this app cannot save yet. Give Day In from the ERP, or ask your administrator.';

  /// Bangladesh keeps +06:00 all year, so a calendar day is a fixed window.
  static const _dhaka = Duration(hours: 6);

  static String _dhakaDay(DateTime at) => at.toUtc().add(_dhaka).toIso8601String().substring(0, 10);

  static ({DateTime start, DateTime end}) _dayBounds(DateTime at) {
    final d = at.toUtc().add(_dhaka);
    final start = DateTime.utc(d.year, d.month, d.day).subtract(_dhaka);
    return (start: start, end: start.add(const Duration(days: 1)));
  }

  Future<FieldDay> today() => _guard(() => _today(db.query));

  /// The phone and places registered for attendance, seen from this phone ([deviceId]). Null when
  /// the login has no employee.
  Future<Registration?> registration() => _guard(() async {
        final self = await _self(db.query);
        return self == null ? null : DeviceRules.registration(db.query, self['id'] as String, deviceId);
      });

  /// The employee's sales area from Sales Setup, with the circle that covers it. Null when the
  /// login has no employee, the employee is not assigned in Sales Setup, or [places] is not given.
  Future<SalesArea?> area() => _guard(() async {
        final self = await _self(db.query);
        final read = places;
        return self == null || read == null ? null : SalesAreaApi.forEmployee(db.query, self['id'] as String, places: read);
      });

  /// Widens the sales area for this employee to the choice nearest [radiusM] (the minimum, 2 km
  /// or 4 km more); null or the minimum goes back to the minimum. Gives the area as it is then.
  Future<SalesArea?> chooseAreaRadius(double? radiusM) => _guard(() async {
        final self = await _self(db.query);
        if (self == null) throw AttendanceException('Your login is not linked to an employee record yet.');
        final now = await area();
        final min = now?.minimum?.radiusM;
        if (now == null || min == null) throw AttendanceException('Your sales area is not on the map yet.');
        final pick = radiusM == null ? null : now.nearestOption(radiusM);
        final keep = pick == null || pick <= min ? null : pick;
        await SalesAreaApi.choose(db.query, self['id'] as String, keep);
        return area();
      });

  /// Checks in or out at the given position, after the SR Attendance Config's rules.
  Future<FieldDay> punch({required bool checkIn, required double latitude, required double longitude, required double accuracy, List<int>? selfie}) => _guard(() async {
        final refusal = await workspaceRefusal(db, userId, attendancePages, 'attendance');
        if (refusal != null) throw AttendanceException(refusal);
        await db.transaction((tx) async {
          final q = txQuery(tx);

          final self = await _self(q);
          if (self == null) throw AttendanceException('Your login is not linked to an employee record yet. Ask HR to link it in Employee › ERP Access.');
          final termination = self['terminationDate'] as DateTime?;
          final employed = self['isActive'] == true && (termination == null || termination.toIso8601String().substring(0, 10).compareTo(_dhakaDay(DateTime.now())) >= 0);
          if (!employed) throw AttendanceException('Your employment record is inactive, so new requests cannot be submitted. Contact HR.');
          final employeeId = self['id'] as String;

          // One punch at a time for this employee, so a double tap cannot check in twice.
          await q('SELECT pg_advisory_xact_lock(hashtext(@id::text))', {'id': employeeId});
          final day = _dayBounds(DateTime.now());
          final kinds = [
            for (final r in await q('SELECT kind::text AS kind FROM rtm_visits WHERE "employeeId" = @id AND "visitedAt" >= @start AND "visitedAt" < @end', {'id': employeeId, 'start': day.start, 'end': day.end}))
              r['kind'] as String,
          ];
          final checkedIn = kinds.contains('CHECK_IN');
          if (kinds.contains('CHECK_OUT')) throw AttendanceException('You have already given Day Out today.');
          if (checkIn && checkedIn) throw AttendanceException('You have already given Day In today.');
          if (!checkIn && !checkedIn) throw AttendanceException('Give Day In first.');

          // Only from the employee's approved phone.
          final phone = await DeviceRules.punchProblem(q, employeeId, deviceId);
          if (phone != null) throw AttendanceException(phone);

          final config = await configFor(q, self);
          final accuracyM = accuracy.round();
          int? distanceM;
          var outOfArea = false;
          // Places the employee registered (and had approved): inside one counts as in the area,
          // whatever the config's own place is.
          final places = await DeviceRules.placesAround(q, employeeId, latitude, longitude);
          final atPlace = places.where((p) => p.distanceM <= p.radiusM).firstOrNull;
          if (atPlace != null) distanceM = atPlace.distanceM;
          if (config != null) {
            // GPS accuracy: a rough position cannot prove where the SR is.
            final maxAccuracy = config['maxAccuracyM'] as int?;
            if (maxAccuracy != null && accuracyM > maxAccuracy) {
              throw AttendanceException('Your location is only accurate to about $accuracyM m; at most $maxAccuracy m is allowed. Move to open sky, wait a moment and try again.');
            }
            // Check-in place: blocked or marked outside the radius (check-out keeps its distance only).
            final place = config['checkInPlace'] as String;
            final radius = config['radiusM'] as int?;
            if (atPlace == null && place != 'ANYWHERE' && radius != null) {
              distanceM = await _distanceFromPlace(q, config, employeeId, latitude, longitude);
              final where = place == 'FIXED_POINT' ? 'the Day In point' : 'the nearest outlet of your area';
              final block = config['outsideAction'] == 'BLOCK';
              if (checkIn) {
                // No outlet located yet: the circle covering the sales area instead.
                final read = this.places;
                final area = distanceM == null && place == 'NEAR_OUTLET' && read != null ? (await SalesAreaApi.forEmployee(q, employeeId, places: read))?.circle : null;
                if (area != null) {
                  final beyond = area.distanceTo(latitude, longitude) - area.radiusM;
                  if (beyond > 0) {
                    if (block) throw AttendanceException('You are ${SalesArea.size(beyond)} outside your sales area; give Day In inside it.');
                    outOfArea = true;
                  }
                } else if (distanceM == null) {
                  if (block) throw AttendanceException('No outlet of your area has a location yet, so your Day In place cannot be checked. Ask your supervisor.');
                  outOfArea = true;
                } else if (distanceM > radius) {
                  if (block) throw AttendanceException('You are ${_thousands(distanceM)} m from $where; give Day In within $radius m.');
                  outOfArea = true;
                }
              }
            }
            // No place in the config, but registered places: outside all of them is outside the area.
            if (atPlace == null && places.isNotEmpty && (place == 'ANYWHERE' || radius == null)) {
              final nearest = places.first;
              distanceM = nearest.distanceM;
              if (checkIn) {
                if (config['outsideAction'] == 'BLOCK') {
                  throw AttendanceException('You are ${_thousands(nearest.distanceM)} m from ${nearest.name}, your nearest registered place; give Day In within ${nearest.radiusM} m.');
                }
                outOfArea = true;
              }
            }
            // The ERP keeps selfies in its file storage, which the app cannot reach.
            final needsSelfie = checkIn ? config['selfieOnCheckIn'] == true : config['selfieOnCheckOut'] == true;
            if (needsSelfie) throw AttendanceException(selfieUnavailable);
          } else if (atPlace == null && places.isNotEmpty) {
            // No config: outside every registered place is marked, not refused.
            distanceM = places.first.distanceM;
            outOfArea = checkIn;
          }

          await q('''
            INSERT INTO rtm_visits (id, "businessUnitId", "employeeId", "outletId", kind, "visitedAt", latitude, longitude, remarks, "accuracyM", "distanceM", "outOfArea", "photoKey", "createdBy")
            VALUES (gen_random_uuid(), @unit, @employee, NULL, @kind::"RtmVisitKind", now(), @lat, @lng, NULL, @accuracy, @distance, @out, NULL, @by)''', {
            'unit': self['businessUnitId'],
            'employee': employeeId,
            'kind': checkIn ? 'CHECK_IN' : 'CHECK_OUT',
            'lat': latitude,
            'lng': longitude,
            'accuracy': accuracyM,
            'distance': distanceM,
            'out': outOfArea,
            'by': userName.length > 150 ? userName.substring(0, 150) : userName,
          });
        });
        return _today(db.query);
      });

  Future<FieldDay> _today(Query q) async {
    final self = await _self(q);
    if (self == null) return FieldDay.fromJson(const {'employee': null});
    final day = _dayBounds(DateTime.now());
    final events = await q('''
      SELECT id, kind::text AS kind, "visitedAt", latitude::float8 AS latitude, longitude::float8 AS longitude, "distanceM", "outOfArea"
        FROM rtm_visits
       WHERE "employeeId" = @id AND "visitedAt" >= @start AND "visitedAt" < @end
       ORDER BY "visitedAt"''', {'id': self['id'], 'start': day.start, 'end': day.end});
    String? at(String kind) => (events.where((e) => e['kind'] == kind).firstOrNull?['visitedAt'] as DateTime?)?.toUtc().toIso8601String();
    return FieldDay.fromJson({
      'employee': {'id': self['id']},
      'checkIn': at('CHECK_IN'),
      'checkOut': at('CHECK_OUT'),
      'punches': [
        for (final e in events)
          if (e['kind'] != 'VISIT')
            {
              'id': e['id'],
              'kind': e['kind'],
              'at': (e['visitedAt'] as DateTime).toUtc().toIso8601String(),
              'latitude': e['latitude'],
              'longitude': e['longitude'],
              'distanceM': e['distanceM'],
              'outOfArea': e['outOfArea'],
            },
      ],
      'rules': await configFor(q, self),
    });
  }

  /// The employee linked to the login, with their office's business unit.
  Future<Map<String, dynamic>?> _self(Query q) async {
    final rows = await q('''
      SELECT e.id, e."officeId", e.designation, e."isActive", e."terminationDate", o."businessUnitId"
        FROM employees e JOIN offices o ON o.id = e."officeId"
       WHERE e."userId" = @user''', {'user': userId});
    return rows.firstOrNull;
  }

  /// The SR Attendance Config that applies: the most specific active row of the employee's
  /// business unit (office + designation › designation › office › unit default).
  /// [self] needs `businessUnitId`, `officeId` and `designation`.
  static Future<Map<String, dynamic>?> configFor(Query q, Map<String, dynamic> self) async {
    final rows = await q('''
      SELECT "officeId", designation, "inTime", "outTime", "lateGraceMin", "earlyLeaveGraceMin", "halfDayAfter", "absentAfter",
             "minWorkHours"::float8 AS "minWorkHours", "checkInPlace"::text AS "checkInPlace",
             latitude::float8 AS latitude, longitude::float8 AS longitude, "radiusM",
             "outsideAction"::text AS "outsideAction", "maxAccuracyM", "selfieOnCheckIn", "selfieOnCheckOut",
             "firstVisitWithinMin", "autoCheckOut"::text AS "autoCheckOut"
        FROM rtm_attendance_configs
       WHERE "businessUnitId" = @unit AND "isActive"''', {'unit': self['businessUnitId']});
    final designation = (self['designation'] as String?)?.trim().toLowerCase();
    int rank(Map<String, dynamic> r) => r['officeId'] != null && r['designation'] != null ? 0 : r['designation'] != null ? 1 : r['officeId'] != null ? 2 : 3;
    final fits = rows
        .where((r) => (r['officeId'] == null || r['officeId'] == self['officeId']) && (r['designation'] == null || (r['designation'] as String).trim().toLowerCase() == designation))
        .toList()
      ..sort((a, b) => rank(a) - rank(b));
    return fits.firstOrNull;
  }

  /// Distance (m) from the check-in place: the config's fixed point, or the nearest located
  /// approved outlet of the employee's sales area. Null when that cannot be worked out.
  static Future<int?> _distanceFromPlace(Query q, Map<String, dynamic> config, String employeeId, double lat, double lng) async {
    if (config['checkInPlace'] == 'FIXED_POINT') {
      final pLat = config['latitude'] as double?, pLng = config['longitude'] as double?;
      return pLat == null || pLng == null ? null : _meters(lat, lng, pLat, pLng).round();
    }
    if (config['checkInPlace'] != 'NEAR_OUTLET') return null;
    // Sales Setup nodes the employee is assigned to, with every active node below them.
    final outlets = await q('''
      WITH RECURSIVE covered AS (
        SELECT n.id FROM sales_territory_employees te JOIN sales_territory_nodes n ON n.id = te."nodeId" AND n."isActive"
         WHERE te."employeeId" = @employee
        UNION
        SELECT c.id FROM sales_territory_nodes c JOIN covered p ON c."parentId" = p.id WHERE c."isActive"
      )
      SELECT DISTINCT o.id, o.latitude::float8 AS latitude, o.longitude::float8 AS longitude
        FROM rtm_outlets o JOIN rtm_outlet_areas a ON a."outletId" = o.id
       WHERE a."nodeId" IN (SELECT id FROM covered)
         AND o."isActive" AND o."approvalStatus"::text = 'APPROVED'
         AND o.latitude IS NOT NULL AND o.longitude IS NOT NULL
       LIMIT 3000''', {'employee': employeeId});
    if (outlets.isEmpty) return null;
    return outlets.map((o) => _meters(lat, lng, o['latitude'] as double, o['longitude'] as double)).reduce(math.min).round();
  }

  /// Great-circle distance in meters, as the ERP computes it.
  static double _meters(double lat1, double lng1, double lat2, double lng2) {
    double rad(double d) => d * math.pi / 180;
    final h = math.pow(math.sin(rad(lat2 - lat1) / 2), 2) + math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(rad(lng2 - lng1) / 2), 2);
    return 6371000 * 2 * math.asin(math.min(1, math.sqrt(h)));
  }

  static String _thousands(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

  /// Database problems become messages to show.
  static Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DbException catch (e) {
      throw AttendanceException(e.message);
    }
  }
}

