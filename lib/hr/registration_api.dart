
import '../attendance/sales_area.dart';
import '../core/database.dart';
import 'workspace_access.dart';
import '../core/device.dart';
import '../core/device_rules.dart';
import 'approvals.dart';

class RegistrationException implements Exception {
  RegistrationException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Approval Setup features (Configuration › Security › Approval).
const deviceApprovalFeature = 'Attendance Register Device';
const locationApprovalFeature = 'Attendance Register Location';

/// Radii a registered place may have, in metres.
const placeRadii = [50, 100, 200, 500];

/// A phone registered for attendance.
class RegisteredDevice {
  const RegisteredDevice({required this.id, required this.deviceId, required this.name, required this.platform, required this.status, required this.createdAt, this.decidedBy, this.isThisPhone = false});
  final String id;
  final String deviceId;
  final String name;
  final String platform;

  /// Pending, Approved, Rejected or Revoked.
  final String status;
  final DateTime createdAt;
  final String? decidedBy;
  final bool isThisPhone;
}

/// A place registered for attendance.
class RegisteredPlace {
  const RegisteredPlace({required this.id, required this.name, required this.latitude, required this.longitude, required this.radiusM, required this.isHomeOffice, required this.status, required this.createdAt, this.decidedBy});
  final String id;
  final String name;
  final double latitude;
  final double longitude;
  final int radiusM;
  final bool isHomeOffice;

  /// Pending, Approved, Rejected or Removed.
  final String status;
  final DateTime createdAt;
  final String? decidedBy;
}

/// The employee's phones and places.
class Registrations {
  const Registrations({required this.ready, required this.linked, required this.devices, required this.places, required this.canApprove});

  /// False until the ERP database has the tables (migration 20261219100000_employee_devices_locations).
  final bool ready;
  final bool linked;
  final List<RegisteredDevice> devices;
  final List<RegisteredPlace> places;

  /// The login may decide others' registrations (approver or master).
  final bool canApprove;

  RegisteredDevice? get thisPhone => devices.where((d) => d.isThisPhone && (d.status == 'Pending' || d.status == 'Approved')).firstOrNull;
}

/// A registration waiting for (or open to) the approver.
class RegistrationRequest {
  const RegistrationRequest({
    required this.id,
    required this.isDevice,
    required this.employee,
    required this.employeeCode,
    required this.title,
    required this.detail,
    required this.status,
    required this.createdAt,
    this.latitude,
    this.longitude,
    this.radiusM,
  });
  final String id;
  final bool isDevice;
  final String employee;
  final String employeeCode;

  /// The phone's name, or the place's name.
  final String title;

  /// "Android · cb19a49d882bd312", or "Within 100 m · Home office".
  final String detail;
  final String status;
  final DateTime createdAt;
  final double? latitude;
  final double? longitude;
  final int? radiusM;
}

/// HR › Location & Device: the phone an employee gives attendance from and the places they
/// may give it from, each approved through Approval Setup ("Attendance Register Device",
/// "Attendance Register Location"). Kept in the ERP tables employee_devices and
/// employee_attendance_locations. Approvers decide here too, as the ERP has no page for it.
class RegistrationApi {
  RegistrationApi(this.db, {required this.userId, required this.userName, required this.device, this.places});
  final Database db;
  final String userId;
  final String userName;
  final ThisDevice device;

  /// Bangladesh's districts and upazilas, for putting the Sales Setup area on the map.
  final Future<BdPlaces> Function()? places;

  static const maxPlaces = 10;
  static const _notReady = 'Phone and place registration is not set up in the ERP database yet. Ask your administrator.';

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DbException catch (e) {
      throw RegistrationException(e.message);
    }
  }

  String get _by => userName.length > 150 ? userName.substring(0, 150) : userName;

  Future<Map<String, dynamic>?> _self(Query q) async => (await q('''
        SELECT e.id, e."employeeCode", e.name, e."isActive", e."terminationDate", o."businessUnitId"
          FROM employees e JOIN offices o ON o.id = e."officeId"
         WHERE e."userId" = @user ORDER BY e."isActive" DESC LIMIT 1''', {'user': userId})).firstOrNull;

  Future<Map<String, dynamic>> _requireSelf(Query q) async {
    if (!await DeviceRules.ready(q)) throw RegistrationException(_notReady);
    final self = await _self(q);
    if (self == null) throw RegistrationException('No employee record is linked to your account. Ask HR to link it (Employee › ERP Access).');
    if (self['isActive'] != true) throw RegistrationException('Your employment record is inactive. Contact HR.');
    return self;
  }

  Future<bool> _isMaster(Query q) async => (await q('SELECT "isMaster" FROM users WHERE id = @id', {'id': userId})).firstOrNull?['isMaster'] == true;

  /// Whether this login decides [feature] for an employee of [businessUnitId] (not their own).
  Future<bool> _decides(Query q, String feature, Object? businessUnitId, String? applicantUserId, Map<String, List<String>> cache) async {
    if (applicantUserId == userId) return false;
    final key = '$feature|$businessUnitId';
    final ids = cache[key] ??= await firstApprovers(q, feature, businessUnitId: businessUnitId, applicantUserId: '');
    return ids.contains(userId);
  }

  // ── The employee's own ──

  /// The employee's sales area from Configuration › Sales Setup, with the circle that covers it.
  /// Null when the login has no employee, they are not assigned there, or [places] is not given.
  Future<SalesArea?> area() => _guard(() async {
        final self = await _self(db.query);
        final read = places;
        return self == null || read == null ? null : SalesAreaApi.forEmployee(db.query, self['id'] as String, places: read);
      });

  Future<Registrations> overview() => _guard(() async {
        final q = db.query;
        if (!await DeviceRules.ready(q)) return const Registrations(ready: false, linked: true, devices: [], places: [], canApprove: false);
        final self = await _self(q);
        final canApprove = await _canApprove(q);
        if (self == null) return Registrations(ready: true, linked: false, devices: const [], places: const [], canApprove: canApprove);
        final devices = await q('''
          SELECT id, "deviceId", "deviceName", platform, status, "createdAt", "decidedByName" FROM employee_devices
           WHERE "employeeId" = @id ORDER BY status IN ('Pending', 'Approved') DESC, "createdAt" DESC LIMIT 10''', {'id': self['id']});
        final places = await q('''
          SELECT id, name, latitude::float8 AS latitude, longitude::float8 AS longitude, "radiusM", "isHomeOffice", status, "createdAt", "decidedByName"
            FROM employee_attendance_locations
           WHERE "employeeId" = @id AND status <> 'Removed' ORDER BY status = 'Rejected', "createdAt" DESC LIMIT 30''', {'id': self['id']});
        return Registrations(
          ready: true,
          linked: true,
          canApprove: canApprove,
          devices: [
            for (final d in devices)
              RegisteredDevice(
                id: d['id'] as String,
                deviceId: d['deviceId'] as String,
                name: d['deviceName'] as String,
                platform: d['platform'] as String,
                status: d['status'] as String,
                createdAt: d['createdAt'] as DateTime,
                decidedBy: d['decidedByName'] as String?,
                isThisPhone: d['deviceId'] == device.id,
              ),
          ],
          places: [
            for (final p in places)
              RegisteredPlace(
                id: p['id'] as String,
                name: p['name'] as String,
                latitude: p['latitude'] as double,
                longitude: p['longitude'] as double,
                radiusM: p['radiusM'] as int,
                isHomeOffice: p['isHomeOffice'] == true,
                status: p['status'] as String,
                createdAt: p['createdAt'] as DateTime,
                decidedBy: p['decidedByName'] as String?,
              ),
          ],
        );
      });

  /// Registers this phone for the employee, waiting for approval. One phone per employee,
  /// and a phone belongs to one employee.
  Future<void> registerThisPhone() => _guard(() async {
        final refusal = await workspaceRefusal(db, userId, attendancePages, 'attendance');
        if (refusal != null) throw RegistrationException(refusal);
        final q = db.query;
        final self = await _requireSelf(q);
        final employeeId = self['id'] as String;
        await db.inTransaction((t) async {
          // The employee's lock (as check in) and the phone's, so two registrations cannot cross.
          await t('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@id::text))', {'id': employeeId});
          await t('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@key))', {'key': 'device:${device.id}'});
          final own = (await t('''SELECT "deviceId", "deviceName", status FROM employee_devices WHERE "employeeId" = @id AND status IN ('Pending', 'Approved') LIMIT 1''', {'id': employeeId})).firstOrNull;
          if (own != null) {
            if (own['deviceId'] == device.id) {
              throw RegistrationException(own['status'] == 'Approved' ? 'This phone is already registered to you.' : 'This phone is already waiting for approval.');
            }
            throw RegistrationException('${own['deviceName']} is ${own['status'] == 'Approved' ? 'registered' : 'waiting for approval'} for you. One phone per person: ask your approver to ${own['status'] == 'Approved' ? 'revoke' : 'reject'} it first.');
          }
          final taken = (await t('''
            SELECT e.name, e."employeeCode" FROM employee_devices d JOIN employees e ON e.id = d."employeeId"
             WHERE d."deviceId" = @device AND d.status IN ('Pending', 'Approved') AND d."employeeId" <> @id LIMIT 1''', {'device': device.id, 'id': employeeId})).firstOrNull;
          if (taken != null) throw RegistrationException('This phone is registered to ${taken['name']} (${taken['employeeCode']}). A phone can belong to one person only.');
          await t('''
            INSERT INTO employee_devices (id, "employeeId", "deviceId", "deviceName", platform, "createdById", "updatedAt")
            VALUES (gen_random_uuid(), @id, @device, @name, @platform, @user, now())''', {'id': employeeId, 'device': device.id, 'name': device.name, 'platform': device.platform, 'user': userId});
        });
        await notifyUsers(q, await firstApprovers(q, deviceApprovalFeature, businessUnitId: self['businessUnitId'], applicantUserId: userId, withSuper: false),
            kind: 'attendance', title: 'Phone registration to approve', body: '${self['name']} (${self['employeeCode']}): ${device.name}. Approve it in the Bridge One app (HR › Location & Device).', link: '/employee/notifications');
      });

  /// Withdraws the employee's own pending phone.
  Future<void> withdrawDevice(String id) => _guard(() async {
        final q = db.query;
        final self = await _requireSelf(q);
        final gone = await q('''DELETE FROM employee_devices WHERE id = @id AND "employeeId" = @employee AND status = 'Pending' RETURNING id''', {'id': id, 'employee': self['id']});
        if (gone.isEmpty) throw RegistrationException('Only a phone waiting for approval can be withdrawn. Ask your approver to revoke an approved one.');
      });

  /// Registers a place to give attendance from, waiting for approval.
  Future<void> addPlace({required String name, required double latitude, required double longitude, required int radiusM, required bool homeOffice}) => _guard(() async {
        final refusal = await workspaceRefusal(db, userId, attendancePages, 'attendance');
        if (refusal != null) throw RegistrationException(refusal);
        name = name.trim();
        if (name.isEmpty) throw RegistrationException('Enter the location name.');
        if (name.length > 150) name = name.substring(0, 150);
        if (!placeRadii.contains(radiusM)) throw RegistrationException('Choose a radius.');
        if (latitude.abs() > 90 || longitude.abs() > 180) throw RegistrationException('Pick the location on the map.');
        final q = db.query;
        final self = await _requireSelf(q);
        await db.inTransaction((t) async {
          await t('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@id::text))', {'id': self['id']});
          final open = (await t('''SELECT count(*)::int AS n FROM employee_attendance_locations WHERE "employeeId" = @id AND status IN ('Pending', 'Approved')''', {'id': self['id']})).first['n'] as int;
          if (open >= maxPlaces) throw RegistrationException('You can have at most $maxPlaces places. Remove one first.');
          if (homeOffice) {
            final home = (await t('''SELECT name FROM employee_attendance_locations WHERE "employeeId" = @id AND "isHomeOffice" AND status IN ('Pending', 'Approved') LIMIT 1''', {'id': self['id']})).firstOrNull;
            if (home != null) throw RegistrationException('${home['name']} is already your home office address. Remove it first.');
          }
          await t('''
            INSERT INTO employee_attendance_locations (id, "employeeId", name, latitude, longitude, "radiusM", "isHomeOffice", "createdById", "updatedAt")
            VALUES (gen_random_uuid(), @id, @name, @lat, @lng, @radius, @home, @user, now())''', {
            'id': self['id'],
            'name': name,
            'lat': double.parse(latitude.toStringAsFixed(7)),
            'lng': double.parse(longitude.toStringAsFixed(7)),
            'radius': radiusM,
            'home': homeOffice,
            'user': userId,
          });
        });
        await notifyUsers(q, await firstApprovers(q, locationApprovalFeature, businessUnitId: self['businessUnitId'], applicantUserId: userId, withSuper: false),
            kind: 'attendance', title: 'Attendance location to approve', body: '${self['name']} (${self['employeeCode']}): $name, within $radiusM m. Approve it in the Bridge One app (HR › Location & Device).', link: '/employee/notifications');
      });

  /// Removes one of the employee's places: a pending one is withdrawn, an approved one is kept as Removed.
  Future<void> removePlace(String id) => _guard(() async {
        final q = db.query;
        final self = await _requireSelf(q);
        final row = (await q('SELECT status FROM employee_attendance_locations WHERE id = @id AND "employeeId" = @employee', {'id': id, 'employee': self['id']})).firstOrNull;
        if (row == null) throw RegistrationException('This place was not found.');
        if (row['status'] == 'Pending') {
          await q('''DELETE FROM employee_attendance_locations WHERE id = @id AND status = 'Pending' ''', {'id': id});
        } else if (row['status'] == 'Approved') {
          await q('''UPDATE employee_attendance_locations SET status = 'Removed', "decidedByName" = @by, "decidedAt" = now(), "updatedAt" = now() WHERE id = @id''', {'id': id, 'by': _by});
        } else {
          await q('''UPDATE employee_attendance_locations SET status = 'Removed', "updatedAt" = now() WHERE id = @id''', {'id': id});
        }
      });

  // ── Approver ──

  Future<bool> _canApprove(Query q) async {
    if (await _isMaster(q)) return true;
    final cache = <String, List<String>>{};
    final units = await q('SELECT DISTINCT "businessUnitId" FROM offices');
    for (final feature in [deviceApprovalFeature, locationApprovalFeature]) {
      for (final u in units) {
        if (await _decides(q, feature, u['businessUnitId'], null, cache)) return true;
      }
    }
    return false;
  }

  /// Registrations this login may decide: pending ones, and (for revoking) approved phones.
  Future<List<RegistrationRequest>> requests({bool approvedPhones = false}) => _guard(() async {
        final q = db.query;
        if (!await DeviceRules.ready(q)) throw RegistrationException(_notReady);
        final master = await _isMaster(q);
        final cache = <String, List<String>>{};
        final devices = await q('''
          SELECT d.id, d."deviceId", d."deviceName", d.platform, d.status, d."createdAt", e.name, e."employeeCode", e."userId", o."businessUnitId"
            FROM employee_devices d JOIN employees e ON e.id = d."employeeId" JOIN offices o ON o.id = e."officeId"
           WHERE d.status = @status ORDER BY d."createdAt" ${approvedPhones ? 'DESC' : 'ASC'} LIMIT 300''', {'status': approvedPhones ? 'Approved' : 'Pending'});
        final places = approvedPhones
            ? const <Map<String, dynamic>>[]
            : await q('''
                SELECT l.id, l.name AS place, l.latitude::float8 AS latitude, l.longitude::float8 AS longitude, l."radiusM", l."isHomeOffice", l.status, l."createdAt",
                       e.name, e."employeeCode", e."userId", o."businessUnitId"
                  FROM employee_attendance_locations l JOIN employees e ON e.id = l."employeeId" JOIN offices o ON o.id = e."officeId"
                 WHERE l.status = 'Pending' ORDER BY l."createdAt" LIMIT 300''');
        final out = <RegistrationRequest>[];
        for (final d in devices) {
          if (d['userId'] == userId || !(master || await _decides(q, deviceApprovalFeature, d['businessUnitId'], d['userId'] as String?, cache))) continue;
          out.add(RegistrationRequest(
            id: d['id'] as String,
            isDevice: true,
            employee: d['name'] as String,
            employeeCode: d['employeeCode'] as String,
            title: d['deviceName'] as String,
            detail: '${d['platform'] == 'ios' ? 'iPhone' : 'Android'} · ${d['deviceId']}',
            status: d['status'] as String,
            createdAt: d['createdAt'] as DateTime,
          ));
        }
        for (final p in places) {
          if (p['userId'] == userId || !(master || await _decides(q, locationApprovalFeature, p['businessUnitId'], p['userId'] as String?, cache))) continue;
          out.add(RegistrationRequest(
            id: p['id'] as String,
            isDevice: false,
            employee: p['name'] as String,
            employeeCode: p['employeeCode'] as String,
            title: p['place'] as String,
            detail: 'Within ${p['radiusM']} m${p['isHomeOffice'] == true ? ' · Home office' : ''}',
            status: p['status'] as String,
            createdAt: p['createdAt'] as DateTime,
            latitude: p['latitude'] as double,
            longitude: p['longitude'] as double,
            radiusM: p['radiusM'] as int,
          ));
        }
        return out;
      });

  /// Approves or rejects a pending registration; the employee is told.
  Future<void> decide(RegistrationRequest r, {required bool approve}) => _guard(() async {
        final q = db.query;
        final table = r.isDevice ? 'employee_devices' : 'employee_attendance_locations';
        final row = (await q('''
          SELECT x.status, x."employeeId", e."userId", o."businessUnitId" ${r.isDevice ? ', x."deviceId"' : ''}
            FROM $table x JOIN employees e ON e.id = x."employeeId" JOIN offices o ON o.id = e."officeId" WHERE x.id = @id''', {'id': r.id})).firstOrNull;
        if (row == null) throw RegistrationException('This registration was not found.');
        if (row['userId'] == userId) throw RegistrationException('You cannot decide your own registration.');
        if (!(await _isMaster(q) || await _decides(q, r.isDevice ? deviceApprovalFeature : locationApprovalFeature, row['businessUnitId'], row['userId'] as String?, {}))) {
          throw RegistrationException('You are not an approver of ${r.isDevice ? deviceApprovalFeature : locationApprovalFeature}.');
        }
        await db.inTransaction((t) async {
          if (approve && r.isDevice) {
            await t('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@key))', {'key': 'device:${row['deviceId']}'});
            final taken = (await t('''
              SELECT e.name FROM employee_devices d JOIN employees e ON e.id = d."employeeId"
               WHERE d."deviceId" = @device AND d.status = 'Approved' AND d."employeeId" <> @id LIMIT 1''', {'device': row['deviceId'], 'id': row['employeeId']})).firstOrNull;
            if (taken != null) throw RegistrationException('This phone is already approved for ${taken['name']}. Reject this one, or revoke theirs first.');
          }
          final done = await t('''
            UPDATE $table SET status = @status, "decidedByName" = @by, "decidedAt" = now(), "updatedAt" = now()
             WHERE id = @id AND status = 'Pending' RETURNING id''', {'id': r.id, 'status': approve ? 'Approved' : 'Rejected', 'by': _by});
          if (done.isEmpty) throw RegistrationException('This registration was decided in the meantime.');
        });
        final what = r.isDevice ? 'Phone registration' : 'Attendance location';
        await notifyUsers(q, [if (row['userId'] != null) row['userId'] as String],
            kind: 'attendance', title: '$what ${approve ? 'approved' : 'rejected'}', body: '${r.title}. Decided by $userName.', link: '/employee/notifications');
      });

  /// Takes back an approved phone (lost or changed): the employee may then register another.
  Future<void> revoke(RegistrationRequest r) => _guard(() async {
        final q = db.query;
        final row = (await q('''
          SELECT e."userId", o."businessUnitId" FROM employee_devices d JOIN employees e ON e.id = d."employeeId" JOIN offices o ON o.id = e."officeId"
           WHERE d.id = @id AND d.status = 'Approved' ''', {'id': r.id})).firstOrNull;
        if (row == null) throw RegistrationException('This phone is no longer approved.');
        if (row['userId'] == userId) throw RegistrationException('You cannot revoke your own phone.');
        if (!(await _isMaster(q) || await _decides(q, deviceApprovalFeature, row['businessUnitId'], row['userId'] as String?, {}))) {
          throw RegistrationException('You are not an approver of $deviceApprovalFeature.');
        }
        await q('''UPDATE employee_devices SET status = 'Revoked', "decidedByName" = @by, "decidedAt" = now(), "updatedAt" = now() WHERE id = @id AND status = 'Approved' ''', {'id': r.id, 'by': _by});
        await notifyUsers(q, [if (row['userId'] != null) row['userId'] as String],
            kind: 'attendance', title: 'Phone registration revoked', body: '${r.title} can no longer be used for attendance. Register your new phone in the Bridge One app. Revoked by $userName.', link: '/employee/notifications');
      });
}
