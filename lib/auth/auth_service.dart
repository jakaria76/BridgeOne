import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/api_client.dart';

/// The signed-in ERP user (from /api/auth/me).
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
/// password again. The token, its end time and the user are kept in the phone's secure
/// storage (Android Keystore / iOS Keychain).
class AuthService extends ChangeNotifier with WidgetsBindingObserver {
  AuthService(this.api) {
    api.onUnauthorized = () => _end('Your login has ended. Please sign in again.');
    WidgetsBinding.instance.addObserver(this);
  }

  final ApiClient api;
  static const _storage = FlutterSecureStorage();
  static const _tokenKey = 'erp_token';
  static const _expiresKey = 'erp_token_expires';
  static const _userKey = 'erp_user';

  AppUser? user;
  DateTime? expiresAt;
  bool restoring = true;
  String? notice;
  Timer? _timer;

  bool get signedIn => user != null;

  /// On app start: a saved login that has not run out opens the app straight away.
  Future<void> restore() async {
    try {
      final token = await _storage.read(key: _tokenKey);
      final ends = DateTime.tryParse(await _storage.read(key: _expiresKey) ?? '');
      final saved = await _storage.read(key: _userKey);
      if (token == null || ends == null || saved == null) {
        await _forget();
      } else if (!ends.isAfter(DateTime.now())) {
        await _forget();
        notice = 'Your 12-hour login has ended. Please sign in again.';
      } else {
        api.token = token;
        expiresAt = ends;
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

  Future<void> signIn(String phone, String password) async {
    final result = await api.post('/api/auth/mobile/login', body: {'phone': phone.trim(), 'password': password}) as Map<String, dynamic>;
    final token = result['token'] as String;
    api.token = token;
    expiresAt = DateTime.parse(result['expiresAt'] as String).toLocal();
    user = AppUser.fromJson(await api.get('/api/auth/me') as Map<String, dynamic>);
    notice = null;
    _scheduleEnd();
    // Remembered for next time; if the phone's secure storage fails, this session still works.
    try {
      await _storage.write(key: _tokenKey, value: token);
      await _storage.write(key: _expiresKey, value: expiresAt!.toUtc().toIso8601String());
      await _storage.write(key: _userKey, value: jsonEncode(user!.toJson()));
    } catch (e) {
      debugPrint('Could not save the login on this phone: $e');
    }
    notifyListeners();
  }

  Future<void> signOut() async {
    try {
      await api.post('/api/auth/mobile/logout');
    } on ApiException {
      // Offline: the session still ends on this phone; the ERP lets it run out.
    }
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

  /// The user's name, role and so on may have changed in the ERP; offline keeps the saved copy.
  Future<void> _refreshUser() async {
    try {
      user = AppUser.fromJson(await api.get('/api/auth/me') as Map<String, dynamic>);
      await _storage.write(key: _userKey, value: jsonEncode(user!.toJson()));
      notifyListeners();
    } on ApiException {
      // Offline, or ended (handled by onUnauthorized).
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
    api.token = null;
    user = null;
    expiresAt = null;
    try {
      await _storage.delete(key: _tokenKey);
      await _storage.delete(key: _expiresKey);
      await _storage.delete(key: _userKey);
    } catch (e) {
      debugPrint('Could not clear the saved login: $e');
    }
  }
}
