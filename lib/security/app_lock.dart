import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:pointycastle/export.dart' show HMac, PBKDF2KeyDerivator, Pbkdf2Parameters, SHA256Digest;

import '../auth/auth_service.dart';

/// One login's lock on this phone. The PIN itself is not kept, only a salted hash.
class LockConfig {
  const LockConfig({required this.salt, required this.hash, this.biometric = false, this.after = 1, this.fails = 0, this.waitUntil});

  factory LockConfig.fromJson(Map<String, dynamic> j) => LockConfig(
        salt: j['salt'] as String,
        hash: j['hash'] as String,
        biometric: j['biometric'] == true,
        after: j['after'] as int? ?? 1,
        fails: j['fails'] as int? ?? 0,
        waitUntil: DateTime.tryParse(j['waitUntil'] as String? ?? ''),
      );

  final String salt, hash;

  /// Fingerprint or face also opens it.
  final bool biometric;

  /// Minutes away from the app before it locks; 0 = at once.
  final int after;

  /// Wrong PINs since the last right one, and until when the next try must wait.
  final int fails;
  final DateTime? waitUntil;

  Map<String, dynamic> toJson() => {'salt': salt, 'hash': hash, 'biometric': biometric, 'after': after, 'fails': fails, 'waitUntil': ?waitUntil?.toIso8601String()};

  LockConfig copy({bool? biometric, int? after}) => LockConfig(salt: salt, hash: hash, biometric: biometric ?? this.biometric, after: after ?? this.after, fails: fails, waitUntil: waitUntil);
  LockConfig tries(int fails, DateTime? waitUntil) => LockConfig(salt: salt, hash: hash, biometric: biometric, after: after, fails: fails, waitUntil: waitUntil);
}

/// App Lock: a PIN (or fingerprint / face) asked when the app opens on a saved login and when it
/// comes back after a while. Each login has its own; a forgotten PIN means signing in again.
///
/// Registered in main before the app runs, so its [didPopRoute] comes first: the back button
/// cannot walk through the pages behind the lock.
class AppLock extends ChangeNotifier with WidgetsBindingObserver {
  AppLock({this._storage = const FlutterSecureStorage(), LocalAuthentication? biometrics, DateTime Function()? now})
      : _biometrics = biometrics ?? LocalAuthentication(),
        _now = now ?? DateTime.now;

  static AppLock instance = AppLock();

  static const pinLength = 4;

  /// From this many wrong PINs each try has to wait, longer every time; at [maxFails] the login ends.
  static const freeFails = 5, maxFails = 10;

  final FlutterSecureStorage _storage;
  final LocalAuthentication _biometrics;
  final DateTime Function() _now;
  AuthService? _auth;
  String? _userId;
  LockConfig? config;
  bool _loading = false, _locked = false, _asking = false;
  DateTime? _leftAt;

  bool get enabled => config != null;

  /// The app's pages are hidden behind the lock.
  bool get covered => _loading || _locked;

  /// The PIN is being asked (the saved lock has been read).
  bool get locked => _locked;

  static String _key(String userId) => 'app.lock.$userId';

  void attach(AuthService auth) {
    _auth = auth;
    WidgetsBinding.instance.addObserver(this);
    auth.addListener(_userChanged);
    _userChanged();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _auth?.removeListener(_userChanged);
    super.dispose();
  }

  Future<void> _userChanged() async {
    final auth = _auth!;
    final id = auth.user?.id;
    if (id == _userId) return;
    _userId = id;
    config = null;
    _locked = false;
    _leftAt = null;
    // Just signed in with the password: no PIN on top. A saved login stays hidden until the lock is read.
    final fresh = auth.freshSignIn;
    _loading = id != null && !fresh;
    notifyListeners();
    if (id == null) return;
    try {
      final text = await _storage.read(key: _key(id));
      if (_userId != id) return;
      config = text == null ? null : LockConfig.fromJson(jsonDecode(text) as Map<String, dynamic>);
      _locked = config != null && !fresh;
    } catch (e) {
      debugPrint('Could not read the app lock: $e');
      // Whether there is a lock is unknown: ask for the password rather than open.
      if (_userId == id && !fresh) unawaited(auth.endSession('Please sign in again.'));
    } finally {
      if (_userId == id) {
        _loading = false;
        if (_locked) _hideKeyboard();
        notifyListeners();
      }
    }
  }

  static String _hash(String pin, String salt) {
    final d = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))..init(Pbkdf2Parameters(base64.decode(salt), 2000, 32));
    return base64.encode(d.process(Uint8List.fromList(utf8.encode(pin))));
  }

  Future<void> _write(LockConfig c) async {
    await _storage.write(key: _key(_userId!), value: jsonEncode(c.toJson()));
    config = c;
  }

  /// A PIN anyone would guess first (0000, 1234, 4321), or null when it is fine.
  static String? weak(String pin) {
    final d = [for (final c in pin.codeUnits) c];
    bool step(int by) => [for (var i = 1; i < d.length; i++) d[i] - d[i - 1] == by].every((x) => x);
    return step(0) || step(1) || step(-1) ? 'That PIN is easy to guess. Choose another.' : null;
  }

  /// Turns the lock on with [pin], or changes the PIN. Throws when the phone cannot keep it.
  Future<void> setPin(String pin) async {
    final r = Random.secure();
    final salt = base64.encode([for (var i = 0; i < 16; i++) r.nextInt(256)]);
    await _write(LockConfig(salt: salt, hash: _hash(pin, salt), biometric: config?.biometric ?? false, after: config?.after ?? 1));
    notifyListeners();
  }

  Future<void> setBiometric(bool on) async {
    await _write(config!.copy(biometric: on));
    notifyListeners();
  }

  Future<void> setAfter(int minutes) async {
    await _write(config!.copy(after: minutes));
    notifyListeners();
  }

  Future<void> turnOff() async {
    await _storage.delete(key: _key(_userId!));
    config = null;
    _locked = false;
    notifyListeners();
  }

  /// Checks [pin]: null when right, else what to show. Opens the app when it is locked.
  Future<String?> tryPin(String pin) async {
    final c = config;
    if (c == null) return null;
    final wait = waiting;
    if (wait != null) return 'Too many wrong PINs. Try again in ${_span(wait)}.';
    if (_hash(pin, c.salt) == c.hash) {
      if (c.fails > 0) await _keep(c.tries(0, null));
      _open();
      return null;
    }
    final fails = c.fails + 1;
    if (fails >= maxFails) {
      await forget('Too many wrong PINs. Sign in with your password, then set a new PIN.');
      return 'Too many wrong PINs.';
    }
    final pause = fails < freeFails ? null : Duration(seconds: 30 * (1 << (fails - freeFails)));
    await _keep(c.tries(fails, pause == null ? null : _now().add(pause)));
    notifyListeners();
    if (pause != null) return 'Wrong PIN. Try again in ${_span(pause)}.';
    final left = freeFails - fails;
    return left <= 2 ? 'Wrong PIN. $left ${left == 1 ? 'try' : 'tries'} before a wait.' : 'Wrong PIN. Try again.';
  }

  /// How long the next try has to wait, or null.
  Duration? get waiting {
    final left = config?.waitUntil?.difference(_now());
    return left == null || left <= Duration.zero ? null : left;
  }

  static String _span(Duration d) => d.inSeconds < 60 ? '${max(1, d.inSeconds)} seconds' : '${(d.inSeconds / 60).ceil()} minutes';

  /// Counts in memory even when the phone cannot write it.
  Future<void> _keep(LockConfig c) async {
    config = c;
    try {
      await _write(c);
    } catch (e) {
      debugPrint('Could not keep the PIN count: $e');
    }
  }

  void _open() {
    _leftAt = null;
    if (!_locked) return;
    _locked = false;
    notifyListeners();
  }

  /// Forgot PIN: removes the lock and ends the login, so the password is asked.
  Future<void> forget([String message = 'PIN removed. Sign in with your password.']) async {
    try {
      await _storage.delete(key: _key(_userId!));
    } catch (e) {
      // The old PIN stays: it must not open the app, so the login still ends.
      debugPrint('Could not remove the PIN: $e');
    }
    await _auth!.endSession(message);
  }

  // ── Fingerprint / face ──

  /// Whether this phone has a fingerprint or face set up.
  Future<bool> biometricReady() async {
    try {
      return await _biometrics.isDeviceSupported() && (await _biometrics.getAvailableBiometrics()).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Asks for the fingerprint or face: null when it matched, '' when it was cancelled, else why not.
  Future<String?> askBiometric(String reason) async {
    if (_asking) return '';
    _asking = true;
    try {
      if (!await _biometrics.authenticate(localizedReason: reason, biometricOnly: true, persistAcrossBackgrounding: true)) return '';
      _open();
      return null;
    } on LocalAuthException catch (e) {
      return switch (e.code) {
        LocalAuthExceptionCode.userCanceled || LocalAuthExceptionCode.systemCanceled || LocalAuthExceptionCode.userRequestedFallback || LocalAuthExceptionCode.timeout || LocalAuthExceptionCode.authInProgress => '',
        LocalAuthExceptionCode.temporaryLockout || LocalAuthExceptionCode.biometricLockout => 'Too many tries. Use your PIN.',
        LocalAuthExceptionCode.noBiometricsEnrolled || LocalAuthExceptionCode.noCredentialsSet => "No fingerprint or face is set up on this phone. Add one in the phone's settings.",
        _ => 'Fingerprint or face is not available. Use your PIN.',
      };
    } catch (_) {
      return 'Fingerprint or face is not available. Use your PIN.';
    } finally {
      _asking = false;
    }
  }

  // ── Leaving and coming back ──

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final c = config;
    if (c == null || _locked || _asking) return;
    switch (state) {
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        _leftAt ??= _now();
        if (c.after == 0) _lock();
      case AppLifecycleState.resumed:
        final left = _leftAt;
        _leftAt = null;
        if (left == null) return;
        final away = _now().difference(left);
        // A clock set back must not keep it open.
        if (away.isNegative || away >= Duration(minutes: c.after)) _lock();
      default:
    }
  }

  void _lock() {
    _locked = true;
    _hideKeyboard();
    notifyListeners();
  }

  static void _hideKeyboard() => FocusManager.instance.primaryFocus?.unfocus();

  /// The back button does nothing while locked, so the open page is still there after the PIN.
  @override
  Future<bool> didPopRoute() async => covered;
}
