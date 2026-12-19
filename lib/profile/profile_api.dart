import '../core/database.dart';
import '../core/device_rules.dart';
import '../core/password.dart';

/// A profile change that was refused, with the message to show.
class ProfileException implements Exception {
  ProfileException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A signed-in ERP web browser (the ERP's user_sessions).
class WebSession {
  const WebSession({required this.id, required this.startedAt, required this.endsAt});
  final String id;
  final DateTime startedAt;
  final DateTime endsAt;
}

/// Everything the profile page shows, read from the ERP.
class Profile {
  const Profile({
    required this.name,
    required this.phone,
    required this.role,
    required this.isMaster,
    required this.memberSince,
    this.roleName,
    this.linked = false,
    this.lastLoginAt,
    this.employeeCode,
    this.designation,
    this.department,
    this.email,
    this.officialContact,
    this.joiningDate,
    this.dateOfBirth,
    this.bloodGroup,
    this.lineManager,
    this.supervisor,
    this.office,
    this.officeAddress,
    this.businessUnit,
    this.company,
    this.isSR = false,
    this.branches,
    this.webSessions = const [],
    this.phoneName,
    this.phoneStatus,
  });

  final String name;
  final String phone;
  final String role;
  final bool isMaster;
  final DateTime memberSince;

  /// The ERP role (Role & permissions) given by the administrator, if any.
  final String? roleName;

  /// Whether the login has an employee record (where the email is kept).
  final bool linked;
  final DateTime? lastLoginAt;
  final String? employeeCode;
  final String? designation;
  final String? department;
  final String? email;
  final String? officialContact;
  final DateTime? joiningDate;
  final DateTime? dateOfBirth;
  final String? bloodGroup;
  final String? lineManager;
  final String? supervisor;
  final String? office;
  final String? officeAddress;
  final String? businessUnit;
  final String? company;
  final bool isSR;

  /// Offices (branches) this login may work in; null means all of them.
  final int? branches;
  final List<WebSession> webSessions;

  /// The phone registered for attendance and its status, if any.
  final String? phoneName;
  final String? phoneStatus;

  /// "SR", else the designation, else the ERP role.
  String get title => isSR ? 'SR' : (designation?.isNotEmpty == true ? designation! : _roleName(role));

  static String _roleName(String r) => r.isEmpty ? 'User' : r[0] + r.substring(1).toLowerCase().replaceAll('_', ' ');
}

/// My profile: the ERP's own profile rules (Profile page and /api/auth/profile): a user
/// edits their name and phone and changes their password; nothing else is theirs to change.
class ProfileApi {
  ProfileApi(this.db, {required this.userId});
  final Database db;
  final String userId;

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DbException catch (e) {
      throw ProfileException(e.message);
    }
  }

  Future<Profile> load() => _guard(() async {
        final q = db.query;
        final r = (await q('''
          SELECT u.name, u.phone, u.role::text AS role, u."isMaster", u."allOffices", u."createdAt", u."lastLoginAt", r.name AS "roleName",
                 e.id AS "employeeId", e."employeeCode", e.designation, e.department, e.email, e."officialContact",
                 e."joiningDate", e."dateOfBirth", e."bloodGroup", e."lineManager", e.supervisor, e."isSR",
                 o.name AS office, o.address AS "officeAddress", b.name AS "businessUnit", c.name AS company,
                 (SELECT count(*)::int FROM user_office_access a WHERE a."userId" = u.id) AS branches
            FROM users u
            LEFT JOIN roles r ON r.id = u."roleId"
            LEFT JOIN employees e ON e."userId" = u.id
            LEFT JOIN offices o ON o.id = e."officeId"
            LEFT JOIN business_units b ON b.id = o."businessUnitId"
            LEFT JOIN companies c ON c.id = b."companyId"
           WHERE u.id = @id
           ORDER BY e."isActive" DESC NULLS LAST LIMIT 1''', {'id': userId})).firstOrNull;
        if (r == null) throw ProfileException('This account was not found.');
        final sessions = await q('''
          SELECT id, "createdAt", "expiresAt" FROM user_sessions
           WHERE "userId" = @id AND "expiresAt" > now() ORDER BY "createdAt" DESC LIMIT 20''', {'id': userId});
        Map<String, dynamic>? device;
        final employeeId = r['employeeId'];
        if (employeeId != null && await DeviceRules.ready(q)) {
          device = (await q('''
            SELECT "deviceName", status FROM employee_devices WHERE "employeeId" = @id AND status IN ('Pending', 'Approved')
             ORDER BY status = 'Approved' DESC LIMIT 1''', {'id': employeeId})).firstOrNull;
        }
        String? text(String k) => (r[k] as String?)?.trim().isEmpty == true ? null : (r[k] as String?)?.trim();
        return Profile(
          name: r['name'] as String,
          phone: r['phone'] as String,
          role: (r['role'] as String?) ?? '',
          roleName: text('roleName'),
          linked: employeeId != null,
          isMaster: r['isMaster'] == true,
          memberSince: r['createdAt'] as DateTime,
          lastLoginAt: r['lastLoginAt'] as DateTime?,
          employeeCode: text('employeeCode'),
          designation: text('designation'),
          department: text('department'),
          email: text('email'),
          officialContact: text('officialContact'),
          joiningDate: r['joiningDate'] as DateTime?,
          dateOfBirth: r['dateOfBirth'] as DateTime?,
          bloodGroup: text('bloodGroup'),
          lineManager: text('lineManager'),
          supervisor: text('supervisor'),
          office: text('office'),
          officeAddress: text('officeAddress'),
          businessUnit: text('businessUnit'),
          company: text('company'),
          isSR: r['isSR'] == true,
          branches: r['isMaster'] == true || r['allOffices'] == true ? null : r['branches'] as int? ?? 0,
          webSessions: [
            for (final s in sessions) WebSession(id: s['id'] as String, startedAt: s['createdAt'] as DateTime, endsAt: s['expiresAt'] as DateTime),
          ],
          phoneName: device?['deviceName'] as String?,
          phoneStatus: device?['status'] as String?,
        );
      });

  static final _email = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

  /// The display name and mobile (the login's; the mobile is also what the user signs in
  /// with), as the ERP allows, and the email on the employee record. An empty email clears it.
  Future<void> update({required String name, required String phone, String? email}) => _guard(() async {
        name = name.trim().replaceAll(RegExp(r'\s+'), ' ');
        phone = phone.replaceAll(RegExp(r'[\s-]'), '');
        final mail = email?.trim();
        if (name.isEmpty) throw ProfileException('Enter your name.');
        if (name.length > 150) throw ProfileException('The name can be at most 150 characters.');
        if (phone.isEmpty) throw ProfileException('Enter your mobile number.');
        if (phone.length > 30 || !RegExp(r'^\+?[0-9]{6,}$').hasMatch(phone)) throw ProfileException('Enter a valid mobile number.');
        if (mail != null && mail.isNotEmpty && (mail.length > 254 || !_email.hasMatch(mail))) throw ProfileException('Enter a valid email address.');
        await db.inTransaction((t) async {
          final taken = (await t('SELECT 1 AS hit FROM users WHERE phone = @phone AND id <> @id', {'phone': phone, 'id': userId})).isNotEmpty;
          if (taken) throw ProfileException('Mobile number already in use.');
          final done = await t('UPDATE users SET name = @name, phone = @phone, "updatedAt" = now() WHERE id = @id RETURNING id', {'name': name, 'phone': phone, 'id': userId});
          if (done.isEmpty) throw ProfileException('This account was not found.');
          if (mail != null) {
            await t('''UPDATE employees SET email = @email, "updatedById" = @id, "updatedAt" = now() WHERE "userId" = @id AND email IS DISTINCT FROM @email''',
                {'email': mail.isEmpty ? null : mail, 'id': userId});
          }
        });
      });

  /// The rules a new password must meet, with whether [next] meets each. The ERP itself asks
  /// for 8 characters; a number and a symbol are asked here too.
  static List<(String, bool)> passwordRules(String current, String next) => [
        ('At least 8 characters', next.length >= 8),
        ('One number', RegExp(r'[0-9]').hasMatch(next)),
        ('One symbol', RegExp(r'[^A-Za-z0-9\s]').hasMatch(next)),
        ('Different from your current password', next.isNotEmpty && next != current),
      ];

  /// Changes the password after checking the current one, with the ERP's hash, and signs the
  /// user out of the ERP website; other phones are signed out when they next open the app.
  /// Gives the new hash, so this phone can stay signed in.
  Future<String> changePassword({required String current, required String next}) => _guard(() async {
        if (current.isEmpty) throw ProfileException('Enter your current password.');
        final unmet = passwordRules(current, next).where((r) => !r.$2).map((r) => r.$1).firstOrNull;
        if (unmet != null) throw ProfileException('The new password needs: ${unmet[0].toLowerCase()}${unmet.substring(1)}.');
        final row = (await db.query('SELECT "passwordHash" FROM users WHERE id = @id', {'id': userId})).firstOrNull;
        if (row == null) throw ProfileException('This account was not found.');
        if (!await verifyPassword(row['passwordHash'] as String, current)) throw ProfileException('Current password is incorrect.');
        final hash = await hashPassword(next);
        await db.inTransaction((t) async {
          await t('UPDATE users SET "passwordHash" = @hash, "updatedAt" = now() WHERE id = @id', {'hash': hash, 'id': userId});
          await t('DELETE FROM user_sessions WHERE "userId" = @id', {'id': userId});
        });
        return hash;
      });

  /// Signs this user out of the ERP website on every browser.
  Future<int> signOutWeb() => _guard(() async => (await db.query('DELETE FROM user_sessions WHERE "userId" = @id RETURNING id', {'id': userId})).length);
}
