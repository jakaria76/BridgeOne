import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/api_client.dart';
import '../core/config.dart';
import '../core/database.dart';
import '../core/password.dart';

/// A sign-in that did not succeed, with the message to show.
class AuthException implements Exception {
  AuthException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The signed-in ERP user (read from the database).
class AppUser {
  AppUser({required this.id, required this.name, required this.phone, required this.role, required this.initials, this.employeeCode, this.employeeName, this.designation, this.office, this.officeAddress, this.businessUnit, this.company});

  factory AppUser.fromJson(Map<String, dynamic> json) {
    final employee = json['employee'] as Map<String, dynamic>?;
    return AppUser(
      id: json['id'] as String,
      name: (json['name'] as String?) ?? '',
      phone: (json['phone'] as String?) ?? '',
      role: (json['role'] as String?) ?? '',
      initials: (json['initials'] as String?) ?? '',
      employeeCode: employee?['code'] as String?,
      employeeName: employee?['name'] as String?,
      designation: employee?['designation'] as String?,
      office: employee?['office'] as String?,
      officeAddress: employee?['officeAddress'] as String?,
      businessUnit: employee?['businessUnit'] as String?,
      company: employee?['company'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'phone': phone,
        'role': role,
        'initials': initials,
        if (employeeCode != null)
          'employee': {
            'code': employeeCode,
            'name': employeeName,
            'designation': designation,
            'office': office,
            'officeAddress': officeAddress,
            'businessUnit': businessUnit,
            'company': company,
          },
      };

  final String id;
  final String name;
  final String phone;
  final String role;
  final String initials;
  final String? employeeCode;
  final String? employeeName;
  final String? designation;
  final String? office;
  final String? officeAddress;
  final String? businessUnit;
  final String? company;
}

/// Login state, as on Facebook: sign in once and the app opens signed in, even offline,
/// until the login's 12 hours are up; then it signs out and asks for the phone and
/// password again.
///
/// The app checks the phone and password straight against the ERP database, with the
/// ERP's own rules (argon2 password, inactive / suspended / no ERP access refused) and
/// writes the same audit-log entries. The login's end time and the user are kept in the
/// phone's secure storage (Android Keystore / iOS Keychain).
class AuthService extends ChangeNotifier with WidgetsBindingObserver {
  AuthService(this.db, this.api) {
    WidgetsBinding.instance.addObserver(this);
  }

  final Database db;

  /// The ERP API, still used by attendance; it has no login token now that sign-in goes
  /// to the database.
  final ApiClient api;

  static const sessionHours = 12;
  static const _storage = FlutterSecureStorage();
  static const _expiresKey = 'db_session_expires';
  static const _userKey = 'db_user';
  static const _legacyKeys = ['erp_token', 'erp_token_expires', 'erp_user'];

  AppUser? user;
  DateTime? expiresAt;
  bool restoring = true;
  String? notice;
  Timer? _timer;

  bool get signedIn => user != null;

  /// On app start: a saved login that has not run out opens the app straight away.
  Future<void> restore() async {
    try {
      final ends = DateTime.tryParse(await _storage.read(key: _expiresKey) ?? '');
      final saved = await _storage.read(key: _userKey);
      if (ends == null || saved == null) {
        await _forget();
      } else if (!ends.isAfter(DateTime.now())) {
        await _forget();
        notice = 'Your 12-hour login has ended. Please sign in again.';
      } else {
        expiresAt = ends.toLocal();
        user = AppUser.fromJson(jsonDecode(saved) as Map<String, dynamic>);
        _scheduleEnd();
        unawaited(_refreshUser());
      }
    } catch (e) {
      // Secure storage unavailable: start at the login.
      debugPrint('Could not read the saved login: $e');
    } finally {
      restoring = false;
      notifyListeners();
    }
  }

  /// Checks [phone] and [password] in the database; throws [AuthException] with the message to show.
  Future<void> signIn(String phone, String password) async {
    phone = phone.trim();
    try {
      final row = await db.one(
        'SELECT id, name, "passwordHash", "isActive", "isMaster", "erpAccess", status::text AS status FROM users WHERE phone = @phone',
        {'phone': phone},
      );
      final id = row?['id'] as String?;
      final name = row?['name'] as String?;

      // Same answer for an unknown phone and a wrong password, as the ERP.
      if (row == null || row['isActive'] != true || !await verifyPassword(row['passwordHash'] as String, password)) {
        await _audit('LOGIN_FAILED', 401, id, name);
        throw AuthException('Invalid phone number or password.');
      }
      // Checked after the password, so it does not reveal which accounts exist. The master account is never locked out.
      final blocked = row['isMaster'] == true ? null : _blockOf(row);
      if (blocked != null) {
        await _audit('LOGIN_FAILED', 403, id, name);
        throw AuthException('$blocked Contact your administrator.');
      }

      await db.query('UPDATE users SET "lastLoginAt" = now(), "updatedAt" = now() WHERE id = @id', {'id': id});
      await _audit('LOGIN', 200, id, name);

      user = await _loadUser(id!);
      if (user == null) throw AuthException('Invalid phone number or password.');
    } on DbException catch (e) {
      throw AuthException(e.message);
    }
    expiresAt = DateTime.now().add(const Duration(hours: sessionHours));
    notice = null;
    _scheduleEnd();
    // Remembered for next time; if the phone's secure storage fails, this session still works.
    try {
      await _storage.write(key: _expiresKey, value: expiresAt!.toUtc().toIso8601String());
      await _storage.write(key: _userKey, value: jsonEncode(user!.toJson()));
    } catch (e) {
      debugPrint('Could not save the login on this phone: $e');
    }
    notifyListeners();
  }

  Future<void> signOut() async {
    await _forget();
    notifyListeners();
  }

  /// Back from the background: the timer does not run while the app sleeps, so check the time.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && signedIn && expiresAt != null && !expiresAt!.isAfter(DateTime.now())) {
      _end('Your 12-hour login has ended. Please sign in again.');
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// The ERP's rule for accounts that may not sign in (`accountBlock`), or null.
  static String? _blockOf(Map<String, dynamic> u) {
    if (u['isActive'] != true || u['status'] == 'INACTIVE') return 'This account is inactive.';
    if (u['status'] == 'SUSPENDED') return 'This account is suspended.';
    if (u['erpAccess'] != true) return 'ERP access is not enabled for this account.';
    return null;
  }

  /// The user with their employee record, or null when the account is gone or may no longer sign in.
  Future<AppUser?> _loadUser(String id) async {
    final r = await db.one('''
      SELECT u.id, u.name, u.phone, u.role::text AS role, u."isActive", u."isMaster", u."erpAccess", u.status::text AS status,
             e."employeeCode", e.name AS "employeeName", e.designation,
             o.name AS office, o.address AS "officeAddress", b.name AS "businessUnit", c.name AS company
        FROM users u
        LEFT JOIN employees e ON e."userId" = u.id
        LEFT JOIN offices o ON o.id = e."officeId"
        LEFT JOIN business_units b ON b.id = o."businessUnitId"
        LEFT JOIN companies c ON c.id = b."companyId"
       WHERE u.id = @id
       LIMIT 1''', {'id': id});
    if (r == null || (r['isMaster'] != true && _blockOf(r) != null)) return null;
    final name = r['name'] as String;
    final letters = name.split(' ').where((w) => w.isNotEmpty).map((w) => w[0]).join();
    return AppUser.fromJson({
      'id': r['id'],
      'name': name,
      'phone': r['phone'],
      'role': r['role'],
      'initials': (letters.length > 2 ? letters.substring(0, 2) : letters).toUpperCase(),
      if (r['employeeCode'] != null)
        'employee': {
          'code': r['employeeCode'],
          'name': r['employeeName'],
          'designation': r['designation'],
          'office': r['office'],
          'officeAddress': r['officeAddress'],
          'businessUnit': r['businessUnit'],
          'company': r['company'],
        },
    });
  }

  /// A row in the ERP's audit log (Configuration → System Logs), as the ERP's own login writes.
  /// Never fails the sign-in.
  Future<void> _audit(String action, int status, String? userId, String? userName) async {
    try {
      await db.query('''
        INSERT INTO audit_logs (id, feature, "actionType", "userId", "userName", method, path, status, "userAgent")
        VALUES (gen_random_uuid(), 'Authentication', @action, @userId, @userName, 'POST', '/mobile-app/login', @status, @agent)''', {
        'action': action,
        'userId': userId,
        'userName': userName ?? 'Unknown user',
        'status': status,
        'agent': 'Bridge One Mobile ${AppConfig.version}',
      });
    } catch (e) {
      debugPrint('Could not write the audit log: $e');
    }
  }

  /// The user's name, office and so on may have changed in the ERP; offline keeps the saved copy.
  /// An account that was deactivated, suspended or deleted is signed out.
  Future<void> _refreshUser() async {
    final id = user?.id;
    if (id == null) return;
    try {
      final fresh = await _loadUser(id);
      if (fresh == null) {
        await _end('This account can no longer sign in. Contact your administrator.');
        return;
      }
      user = fresh;
      await _storage.write(key: _userKey, value: jsonEncode(fresh.toJson()));
      notifyListeners();
    } on DbException {
      // Offline: keep the saved copy.
    } catch (e) {
      debugPrint('Could not refresh the user: $e');
    }
  }

  void _scheduleEnd() {
    _timer?.cancel();
    final left = expiresAt!.difference(DateTime.now());
    _timer = Timer(left.isNegative ? Duration.zero : left, () => _end('Your 12-hour login has ended. Please sign in again.'));
  }

  Future<void> _end(String message) async {
    if (!signedIn) return;
    await _forget();
    notice = message;
    notifyListeners();
  }

  Future<void> _forget() async {
    _timer?.cancel();
    user = null;
    expiresAt = null;
    try {
      await _storage.delete(key: _expiresKey);
      await _storage.delete(key: _userKey);
      for (final key in _legacyKeys) {
        await _storage.delete(key: key);
      }
    } catch (e) {
      debugPrint('Could not clear the saved login: $e');
    }
  }
}

