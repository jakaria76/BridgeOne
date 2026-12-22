import 'dart:math' as math;

import 'database.dart';

/// Where this phone stands for attendance.
enum PhoneState {
  /// The ERP has no registration yet: phones are not checked.
  notRequired,

  /// Approved for this employee: Day In can be given from it.
  approved,

  /// Registered from this phone, waiting for the approver.
  pending,

  /// Another phone is approved (or waiting) for this employee.
  otherPhone,

  /// No phone registered.
  none,
}

/// The employee's phone and place registration, for the Attendance page.
class Registration {
  const Registration({required this.phone, this.otherPhoneName, this.otherPhoneApproved = false, this.placesApproved = 0, this.placesPending = 0});
  final PhoneState phone;

  /// The other phone's name when [phone] is [PhoneState.otherPhone].
  final String? otherPhoneName;
  final bool otherPhoneApproved;
  final int placesApproved, placesPending;

  /// Day In may be given from this phone.
  bool get phoneOk => phone == PhoneState.approved || phone == PhoneState.notRequired;
  bool get required => phone != PhoneState.notRequired;
}

/// Rules shared by sign-in, check in/out and visits.
class DeviceRules {
  /// Whether the ERP database has the registration tables yet. Until it does, phones and
  /// places are not checked anywhere, so nothing stops working before the migration.
  static Future<bool> ready(Query q) async =>
      (await q("SELECT to_regclass('public.employee_devices') IS NOT NULL AND to_regclass('public.employee_attendance_locations') IS NOT NULL AS ok")).firstOrNull?['ok'] == true;

  /// Why [userId] may not sign in on the phone [deviceId], or null. An employee whose phone
  /// is registered (approved or waiting) signs in only on it; the master account never is stopped.
  static Future<String?> signInProblem(Query q, String userId, String deviceId) async {
    if (!await ready(q)) return null;
    final row = (await q('''
      SELECT d."deviceName", d.status FROM employee_devices d JOIN employees e ON e.id = d."employeeId"
        JOIN users u ON u.id = e."userId"
       WHERE e."userId" = @user AND NOT u."isMaster" AND d.status IN ('Pending', 'Approved') AND d."deviceId" <> @device
       ORDER BY d.status = 'Approved' DESC LIMIT 1''', {'user': userId, 'device': deviceId})).firstOrNull;
    if (row == null) return null;
    return row['status'] == 'Approved'
        ? 'This account is registered to another phone (${row['deviceName']}). Sign in from that phone, or ask your approver to revoke it.'
        : 'This account is waiting for approval of another phone (${row['deviceName']}). Sign in from that phone, or ask your approver to reject it.';
  }

  /// Why the employee may not punch from [deviceId], or null: attendance and visits are
  /// given only from the employee's approved phone.
  static Future<String?> punchProblem(Query q, String employeeId, String? deviceId) async {
    if (!await ready(q)) return null;
    final rows = await q('''SELECT "deviceId", "deviceName", status FROM employee_devices WHERE "employeeId" = @id AND status IN ('Pending', 'Approved')''', {'id': employeeId});
    final approved = rows.where((r) => r['status'] == 'Approved').firstOrNull;
    if (approved != null) {
      return approved['deviceId'] == deviceId ? null : 'Attendance can only be given from your registered phone (${approved['deviceName']}).';
    }
    if (rows.any((r) => r['deviceId'] == deviceId)) return 'This phone is waiting for approval. You can give attendance once it is approved.';
    return 'Register this phone first: HR › Location & Device › Device Registration.';
  }

  /// The phone and places [employeeId] has registered, seen from the phone [deviceId] (the same
  /// rules as [punchProblem]).
  static Future<Registration> registration(Query q, String employeeId, String? deviceId) async {
    if (!await ready(q)) return const Registration(phone: PhoneState.notRequired);
    final phones = await q('''SELECT "deviceId", "deviceName", status FROM employee_devices WHERE "employeeId" = @id AND status IN ('Pending', 'Approved')''', {'id': employeeId});
    final places = (await q('''
      SELECT count(*) FILTER (WHERE status = 'Approved')::int AS approved, count(*) FILTER (WHERE status = 'Pending')::int AS pending
        FROM employee_attendance_locations WHERE "employeeId" = @id''', {'id': employeeId})).firstOrNull;
    final approved = phones.where((r) => r['status'] == 'Approved').firstOrNull;
    final mine = phones.where((r) => r['deviceId'] == deviceId).firstOrNull;
    final other = phones.where((r) => r['deviceId'] != deviceId).firstOrNull;
    final PhoneState phone;
    if (approved != null) {
      phone = approved['deviceId'] == deviceId ? PhoneState.approved : PhoneState.otherPhone;
    } else if (mine != null) {
      phone = PhoneState.pending;
    } else {
      phone = other != null ? PhoneState.otherPhone : PhoneState.none;
    }
    final elsewhere = phone == PhoneState.otherPhone ? (approved ?? other) : null;
    return Registration(
      phone: phone,
      otherPhoneName: elsewhere == null ? null : elsewhere['deviceName'] as String?,
      otherPhoneApproved: elsewhere != null && elsewhere['status'] == 'Approved',
      placesApproved: places?['approved'] as int? ?? 0,
      placesPending: places?['pending'] as int? ?? 0,
    );
  }

  /// The employee's approved places, nearest first from (lat, lng), with their distance in metres.
  static Future<List<({String name, int distanceM, int radiusM})>> placesAround(Query q, String employeeId, double lat, double lng) async {
    if (!await ready(q)) return const [];
    final rows = await q('''
      SELECT name, latitude::float8 AS latitude, longitude::float8 AS longitude, "radiusM" FROM employee_attendance_locations
       WHERE "employeeId" = @id AND status = 'Approved' ''', {'id': employeeId});
    return [
      for (final r in rows) (name: r['name'] as String, distanceM: meters(lat, lng, r['latitude'] as double, r['longitude'] as double).round(), radiusM: r['radiusM'] as int),
    ]..sort((a, b) => a.distanceM - b.distanceM);
  }

  /// Great-circle distance in metres.
  static double meters(double lat1, double lng1, double lat2, double lng2) {
    double rad(double d) => d * math.pi / 180;
    final h = math.pow(math.sin(rad(lat2 - lat1) / 2), 2) + math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(rad(lng2 - lng1) / 2), 2);
    return 6371000 * 2 * math.asin(math.min(1, math.sqrt(h)));
  }
}
