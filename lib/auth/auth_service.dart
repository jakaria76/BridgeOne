import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../approvals/approval_api.dart';
import '../approvals/approval_engine.dart' show ApprovalException;
import '../core/api_client.dart';
import '../core/config.dart';
import '../core/database.dart';
import '../core/device.dart';
import '../core/device_rules.dart';
import '../core/password.dart';
import '../sales/sales_access.dart';
import '../screens/erp_menu.dart' show approvalsPage, menuAccess;

/// A sign-in that did not succeed, with the message to show.
class AuthException implements Exception {
  AuthException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The signed-in ERP user (read from the database).
class AppUser {
  AppUser({required this.id, required this.name, required this.phone, required this.role, required this.initials, this.master = false, this.employeeCode, this.employeeName, this.designation, this.office, this.officeAddress, this.businessUnit, this.company, this.opens});

  factory AppUser.fromJson(Map<String, dynamic> json) {
    final employee = json['employee'] as Map<String, dynamic>?;
    return AppUser(
      id: json['id'] as String,
      name: (json['name'] as String?) ?? '',
      phone: (json['phone'] as String?) ?? '',
      role: (json['role'] as String?) ?? '',
      initials: (json['initials'] as String?) ?? '',
      master: json['master'] == true,
      employeeCode: employee?['code'] as String?,
      employeeName: employee?['name'] as String?,
      designation: employee?['designation'] as String?,
      office: employee?['office'] as String?,
      officeAddress: employee?['officeAddress'] as String?,
      businessUnit: employee?['businessUnit'] as String?,
      company: employee?['company'] as String?,
      opens: (json['opens'] as List?)?.cast<String>().toSet(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'phone': phone,
        'role': role,
        'initials': initials,
        if (master) 'master': true,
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
        if (opens != null) 'opens': [...opens!],
      };

  final String id;
  final String name;
  final String phone;
  final String role;
  final String initials;

  /// A master login of the ERP: it opens everything, and only it sees the CPanel.
  final bool master;
  final String? employeeCode;
  final String? employeeName;
  final String? designation;
  final String? office;
  final String? officeAddress;
  final String? businessUnit;
  final String? company;

  /// The ERP pages of the menu this login may open; null: all of them (the master), or a login
  /// saved before the app kept this. Only the menu goes by it: each page checks again itself.
  final Set<String>? opens;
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
  AuthService(this.db, this.api, {DeviceReader? readDevice}) : _readDevice = readDevice ?? readThisDevice {
    WidgetsBinding.instance.addObserver(this);
  }

  final Database db;

  /// The ERP API, still used by attendance; it has no login token now that sign-in goes
  /// to the database.
  final ApiClient api;

  final DeviceReader _readDevice;

  /// This phone (ID and name), read once; null until read or when it cannot be.
  ThisDevice? device;

  /// This phone, read once and kept.
  Future<ThisDevice?> thisDevice() async {
    try {
      return device ??= await _readDevice();
    } catch (e) {
      debugPrint('Could not read this phone: $e');
      return null;
    }
  }

  static const sessionHours = 12;
  static const _storage = FlutterSecureStorage();
  static const _expiresKey = 'db_session_expires';
  static const _userKey = 'db_user';
  static const _stampKey = 'db_password_stamp';

  /// The fingerprint of the password this phone signed in with; a different one in the
  /// database means the password was changed elsewhere, which signs this phone out.
  String? _passwordStamp;
  static const _legacyKeys = ['erp_token', 'erp_token_expires', 'erp_user'];

  AppUser? user;
  DateTime? expiresAt;
  bool restoring = true;
  String? notice;
  Timer? _timer;

  bool get signedIn => user != null;

  /// The user signed in with the password since the app started (not a saved login): App Lock
  /// does not ask for the PIN on top.
  bool freshSignIn = false;

  /// Signs out with [message] on the login screen.
  Future<void> endSession(String message) => _end(message);

  // ── Developer (CPanel) session ──

  /// How long a developer session lasts at most; closing the app ends it sooner.
  static const developerHours = 4;

  /// When a Bridge One developer signed in through the CPanel; null when no one did.
  DateTime? developerSince;

  /// The login the phone had before, given back when the developer session ends.
  ({AppUser user, DateTime? expiresAt, String? stamp})? _before;

  /// A developer is signed in: the app runs as their master login, until it closes.
  bool get developer => developerSince != null;

  /// Runs the app as the master login [id] (checked by the CPanel sign-in). Only in memory: the
  /// saved login of this phone is not touched, so closing the app ends it.
  Future<void> startDeveloper(String id) async {
    final AppUser? u;
    try {
      u = await _loadUser(id);
    } on DbException catch (e) {
      throw AuthException(e.message);
    }
    if (u == null) throw AuthException('This CPanel login can no longer sign in.');
    if (!developer) _before = user == null ? null : (user: user!, expiresAt: expiresAt, stamp: _passwordStamp);
    final now = DateTime.now();
    user = u;
    developerSince = now;
    expiresAt = now.add(const Duration(hours: developerHours));
    _passwordStamp = null;
    freshSignIn = true;
    notice = null;
    _scheduleEnd();
    notifyListeners();
  }

  /// Ends the developer session and gives the phone back to the login it had (with its App Lock).
  Future<void> endDeveloper([String? message]) async {
    if (!developer) return;
    developerSince = null;
    final b = _before;
    _before = null;
    _timer?.cancel();
    if (b == null) {
      user = null;
      expiresAt = null;
      _passwordStamp = null;
      notice = message;
    } else {
      user = b.user;
      expiresAt = b.expiresAt;
      _passwordStamp = b.stamp;
      freshSignIn = false;
      if (expiresAt != null && !expiresAt!.isAfter(DateTime.now())) {
        await _forget();
        notice = 'Your 12-hour login has ended. Please sign in again.';
      } else {
        if (expiresAt != null) _scheduleEnd();
        unawaited(_refreshUser());
      }
    }
    notifyListeners();
  }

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
        freshSignIn = false;
        expiresAt = ends.toLocal();
        user = AppUser.fromJson(jsonDecode(saved) as Map<String, dynamic>);
        _passwordStamp = await _storage.read(key: _stampKey);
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
      // An employee whose phone is registered signs in only on it (HR › Location & Device).
      final handset = await thisDevice();
      if (handset == null) throw AuthException("Could not read this phone's ID. Restart the app and try again.");
      final elsewhere = await DeviceRules.signInProblem(db.query, id!, handset.id);
      if (elsewhere != null) {
        await _audit('LOGIN_FAILED', 403, id, name);
        throw AuthException(elsewhere);
      }

      await db.query('UPDATE users SET "lastLoginAt" = now(), "updatedAt" = now() WHERE id = @id', {'id': id});
      await _audit('LOGIN', 200, id, name);

      freshSignIn = true;
      user = await _loadUser(id);
      if (user == null) throw AuthException('Invalid phone number or password.');
      _passwordStamp = passwordStamp(row['passwordHash'] as String);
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
      await _storage.write(key: _stampKey, value: _passwordStamp);
    } catch (e) {
      debugPrint('Could not save the login on this phone: $e');
    }
    notifyListeners();
  }

  Future<void> signOut() async {
    if (developer) return endDeveloper();
    await _forget();
    notifyListeners();
  }

  /// Back from the background: the timer does not run while the app sleeps, so check the time.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !signedIn) return;
    if (expiresAt != null && !expiresAt!.isAfter(DateTime.now())) {
      _end(_endMessage);
    } else {
      // The password, the account or the registered phone may have changed meanwhile.
      unawaited(_refreshUser());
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
      'master': r['isMaster'] == true,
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
      if (r['isMaster'] != true) 'opens': [...await _opens(id)],
    });
  }

  /// The menu's pages this login may view; Team Access opens with Manage too, and Approvals for
  /// whoever approves something.
  Future<Set<String>> _opens(String id) async => {
        for (final MapEntry(key: page, value: actions) in (await SalesAccess(db, userId: id).actionsOn(menuAccess)).entries)
          if (actions.contains('view') || (page == '/configuration/security/permission-group' && actions.contains('manage'))) page,
        if (await _approves(id)) approvalsPage,
      };

  /// When this cannot be read the last answer stays: it must not stop the checks of a refresh.
  Future<bool> _approves(String id) async {
    try {
      return await ApprovalApi(db, userId: id, userName: '').approves();
    } on ApprovalException catch (e) {
      debugPrint('Could not read what this login approves: $e');
      return user?.id == id && (user?.opens?.contains(approvalsPage) ?? false);
    }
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
        // The phone's name tells the owner which sign-in was whose (Settings › Sign-in activity).
        'agent': 'Bridge One Mobile ${AppConfig.version}${device == null ? '' : ' (${device!.name})'}',
      });
    } catch (e) {
      debugPrint('Could not write the audit log: $e');
    }
  }

  /// Reads the user again (after their profile was edited).
  Future<void> refreshUser() => _refreshUser();

  /// The password was changed on this phone to [hash]: this phone stays signed in.
  Future<void> passwordChanged(String hash) => _keepStamp(passwordStamp(hash));

  Future<void> _keepStamp(String stamp) async {
    _passwordStamp = stamp;
    try {
      await _storage.write(key: _stampKey, value: stamp);
    } catch (e) {
      debugPrint('Could not save the password stamp: $e');
    }
  }

  /// The user's name, office and so on may have changed in the ERP; offline keeps the saved copy.
  /// An account that was deactivated, suspended or deleted is signed out.
  Future<void> _refreshUser() async {
    final id = user?.id;
    if (id == null) return;
    if (developer) return _refreshDeveloper(id);
    try {
      final fresh = await _loadUser(id);
      if (fresh == null) {
        await _end('This account can no longer sign in. Contact your administrator.');
        return;
      }
      // Another phone registered (or this one revoked and another approved) ends this session.
      final handset = await thisDevice();
      final elsewhere = handset == null ? null : await DeviceRules.signInProblem(db.query, id, handset.id);
      if (elsewhere != null) {
        await _end(elsewhere);
        return;
      }
      // A password changed on another phone or the ERP website ends this session.
      final hash = (await db.one('SELECT "passwordHash" FROM users WHERE id = @id', {'id': id}))?['passwordHash'] as String?;
      if (hash != null) {
        final stamp = passwordStamp(hash);
        if (_passwordStamp != null && _passwordStamp != stamp) {
          await _end('Your password was changed. Sign in with the new password.');
          return;
        }
        if (_passwordStamp == null) await _keepStamp(stamp);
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

  /// A developer's login that is no longer a master, or can no longer sign in, ends the session.
  Future<void> _refreshDeveloper(String id) async {
    try {
      final r = await db.one('SELECT "isMaster" AND "isActive" AS ok FROM users WHERE id = @id', {'id': id});
      final fresh = r?['ok'] == true ? await _loadUser(id) : null;
      if (!developer || user?.id != id) return;
      if (fresh == null) {
        await endDeveloper('Your CPanel login can no longer sign in.');
        return;
      }
      user = fresh;
      notifyListeners();
    } on DbException {
      // Offline: keep it.
    } catch (e) {
      debugPrint('Could not refresh the developer: $e');
    }
  }

  String get _endMessage => developer ? 'The developer session has ended.' : 'Your 12-hour login has ended. Please sign in again.';

  void _scheduleEnd() {
    _timer?.cancel();
    final left = expiresAt!.difference(DateTime.now());
    _timer = Timer(left.isNegative ? Duration.zero : left, () => _end(_endMessage));
  }

  Future<void> _end(String message) async {
    if (!signedIn) return;
    if (developer) return endDeveloper(message);
    await _forget();
    notice = message;
    notifyListeners();
  }

  Future<void> _forget() async {
    _timer?.cancel();
    user = null;
    _passwordStamp = null;
    expiresAt = null;
    try {
      await _storage.delete(key: _expiresKey);
      await _storage.delete(key: _userKey);
      await _storage.delete(key: _stampKey);
      for (final key in _legacyKeys) {
        await _storage.delete(key: key);
      }
    } catch (e) {
      debugPrint('Could not clear the saved login: $e');
    }
  }
}

