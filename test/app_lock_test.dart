import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/app_settings.dart';
import 'package:bridge_one/core/theme.dart';
import 'package:bridge_one/security/app_lock.dart';
import 'package:bridge_one/security/lock_screen.dart';
import 'package:bridge_one/settings/reminders.dart';
import 'package:bridge_one/settings/sign_in_activity.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:timezone/data/latest_10y.dart' as zones;
import 'package:timezone/timezone.dart' as tz;

import 'fake_db.dart';
import 'settings_test.dart' show phone;
import 'package:bridge_one/core/api_client.dart';

class FakeBiometrics implements LocalAuthentication {
  bool ready = true, match = false;
  int asked = 0;

  @override
  Future<bool> isDeviceSupported() async => ready;
  @override
  Future<List<BiometricType>> getAvailableBiometrics() async => ready ? [BiometricType.strong] : [];
  @override
  dynamic noSuchMethod(Invocation i) {
    if (i.memberName == #authenticate) {
      asked++;
      return Future.value(match);
    }
    return super.noSuchMethod(i);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime now;
  late FakeBiometrics finger;

  AppUser user(String id) => AppUser(id: id, name: 'Md. Usuf Ali', phone: '017', role: 'ADMIN', initials: 'MU');
  AuthService newAuth() => AuthService(FakeDb(), ApiClient(baseUrl: 'http://erp.test'));

  /// The app opened on a saved login.
  Future<(AppLock, AuthService)> start() async {
    final auth = newAuth()..user = user('me');
    final lock = AppLock(biometrics: finger, now: () => now)..attach(auth);
    expect(lock.covered, isTrue, reason: 'hidden until the lock is read');
    await pumpEventQueue();
    addTearDown(lock.dispose);
    return (lock, auth);
  }

  void leave(AppLock l, Duration d) {
    l.didChangeAppLifecycleState(AppLifecycleState.hidden);
    l.didChangeAppLifecycleState(AppLifecycleState.paused);
    now = now.add(d);
    l.didChangeAppLifecycleState(AppLifecycleState.resumed);
  }

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    now = DateTime(2026, 12, 19, 10);
    finger = FakeBiometrics();
    AppSettings.instance.apply(const {});
  });

  test('no lock until one is set; then every opening asks for the PIN', () async {
    final (first, _) = await start();
    expect((first.enabled, first.covered), (false, false));
    await first.setPin('2580');
    expect(first.covered, isFalse, reason: 'stays open while in use');
    final saved = (await const FlutterSecureStorage().readAll()).values.join();
    expect(saved, isNot(contains('2580')));

    final (again, _) = await start();
    expect(again.locked, isTrue);
    expect(await again.didPopRoute(), isTrue, reason: 'back does not reach the pages behind');
    expect(await again.tryPin('1111'), isNotNull);
    expect(again.locked, isTrue);
    expect(await again.tryPin('2580'), isNull);
    expect(again.covered, isFalse);
    expect(again.config!.fails, 0);
    expect(await again.didPopRoute(), isFalse);
  });

  test('locks after the chosen time away, not before, and when the clock is set back', () async {
    final (lock, _) = await start();
    await lock.setPin('2580');
    leave(lock, const Duration(seconds: 59));
    expect(lock.locked, isFalse);
    leave(lock, const Duration(minutes: 1));
    expect(lock.locked, isTrue);
    await lock.tryPin('2580');
    leave(lock, const Duration(minutes: -5));
    expect(lock.locked, isTrue);
    await lock.tryPin('2580');
    await lock.setAfter(0);
    lock.didChangeAppLifecycleState(AppLifecycleState.hidden);
    expect(lock.locked, isTrue, reason: 'at once');
  });

  test('wrong PINs wait, survive a restart, and end the login at the tenth', () async {
    final (lock, _) = await start();
    await lock.setPin('2580');
    final (a, _) = await start();
    for (var i = 0; i < 4; i++) {
      await a.tryPin('0001');
      expect(a.waiting, isNull);
    }
    expect(await a.tryPin('0001'), contains('30 seconds'));
    expect(await a.tryPin('2580'), contains('Too many'), reason: 'even the right PIN waits');
    // Closing the app does not clear it.
    final (b, auth) = await start();
    expect(b.waiting, isNotNull);
    for (var i = 5; i < 10; i++) {
      now = now.add(const Duration(hours: 1));
      expect(await b.tryPin('0001'), isNotNull);
    }
    expect(auth.signedIn, isFalse);
    expect(auth.notice, contains('Too many wrong PINs'));
    expect(await const FlutterSecureStorage().readAll(), isEmpty);
  });

  test('signing in with the password does not ask for the PIN; another login has its own', () async {
    final (lock, auth) = await start();
    await lock.setPin('2580');
    auth.user = null;
    auth.notifyListeners();
    expect(lock.covered, isFalse);
    auth
      ..freshSignIn = true
      ..user = user('me')
      ..notifyListeners();
    expect(lock.covered, isFalse);
    await pumpEventQueue();
    expect((lock.enabled, lock.locked), (true, false));
    auth
      ..user = user('other')
      ..notifyListeners();
    await pumpEventQueue();
    expect(lock.enabled, isFalse);
  });

  test('a PIN that is easy to guess is refused', () {
    for (final p in ['0000', '1234', '9876']) {
      expect(AppLock.weak(p), isNotNull, reason: p);
    }
    expect(AppLock.weak('2580'), isNull);
  });

  testWidgets('the lock covers the open page, which is as it was after the PIN', (tester) async {
    phone(tester);
    final auth = newAuth()..user = user('me');
    final lock = AppLock(biometrics: finger, now: () => now)..attach(auth);
    addTearDown(lock.dispose);
    await tester.pump();
    await lock.setPin('2580');
    await lock.setBiometric(true);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), builder: (_, child) => LockGate(lock: lock, auth: auth, ready: true, child: child!), home: const Scaffold(body: Center(child: TextField(key: Key('note'))))));
    await tester.enterText(find.byKey(const Key('note')), 'half typed');
    leave(lock, const Duration(minutes: 3));
    await tester.pumpAndSettle();
    expect(find.text('Enter your PIN to open Bridge One'), findsOneWidget);
    expect(finger.asked, 1, reason: 'the fingerprint is offered once');
    expect(find.byIcon(Icons.fingerprint_rounded), findsOneWidget);
    Future<void> type(String pin) async {
      for (final d in pin.split('')) {
        await tester.tap(find.text(d));
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
    }

    await type('1357');
    expect(find.textContaining('Wrong PIN'), findsOneWidget);
    await type('2580');
    expect(find.text('Enter your PIN to open Bridge One'), findsNothing);
    expect(find.text('half typed'), findsOneWidget);

    // The fingerprint opens it too; "Forgot PIN" ends the login.
    finger.match = true;
    leave(lock, const Duration(minutes: 3));
    await tester.pumpAndSettle();
    expect(lock.locked, isFalse);
    finger.match = false;
    leave(lock, const Duration(minutes: 3));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Forgot PIN?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove PIN and sign in again'));
    await tester.pumpAndSettle();
    expect(auth.signedIn, isFalse);
    expect(lock.covered, isFalse);
  });

  testWidgets('App lock page: set the PIN twice, and ask for it before turning off', (tester) async {
    phone(tester);
    final auth = newAuth()..user = user('me');
    AppLock.instance = AppLock(biometrics: finger, now: () => now)..attach(auth);
    addTearDown(AppLock.instance.dispose);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: const AppLockSettingsScreen()));
    await tester.pumpAndSettle();
    Future<void> type(String pin) async {
      for (final d in pin.split('')) {
        await tester.tap(find.text(d));
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byKey(const Key('lock-on')));
    await tester.pumpAndSettle();
    await type('1234');
    expect(find.textContaining('easy to guess'), findsOneWidget);
    await type('2580');
    await type('2581');
    expect(find.textContaining('not the same'), findsOneWidget);
    await type('2580');
    await type('2580');
    expect(AppLock.instance.enabled, isTrue);
    await tester.tap(find.text('5 min'));
    await tester.pumpAndSettle();
    expect(AppLock.instance.config!.after, 5);
    await tester.tap(find.byKey(const Key('lock-on')));
    await tester.pumpAndSettle();
    await type('9999');
    expect(AppLock.instance.enabled, isTrue);
    await type('2580');
    expect(AppLock.instance.enabled, isFalse);
  });

  test('reminders: the plan and the next times, in Bangladesh', () {
    final s = AppSettings()
      ..apply({'remind': {'in': true, 'out': true, 'inAt': 530, 'outAt': 1080, 'days': [6, 1]}});
    final plan = reminderPlan(s);
    expect([for (final r in plan) (r.id, r.weekday, r.minute)], [(101, 1, 530), (201, 1, 1080), (106, 6, 530), (206, 6, 1080)]);
    expect(reminderPlan(AppSettings()), isEmpty);
    zones.initializeTimeZones();
    final dhaka = tz.getLocation('Asia/Dhaka');
    // Saturday 19 Dec 2026, 10:00: today's check-in has passed, the check-out has not.
    final at = tz.TZDateTime(dhaka, 2026, 12, 19, 10);
    expect(nextTime(plan[2], at), tz.TZDateTime(dhaka, 2026, 12, 26, 8, 50));
    expect(nextTime(plan[3], at), tz.TZDateTime(dhaka, 2026, 12, 19, 18));
    expect(nextTime(plan[0], at), tz.TZDateTime(dhaka, 2026, 12, 21, 8, 50));
    final bad = AppSettings()..apply({'remind': {'inAt': 5000, 'days': [9]}});
    expect((bad.remindInAt, bad.remindDays.length), (530, 6));
  });

  test('sign-in activity names the device', () {
    String where(String? agent) => SignInEvent(action: 'LOGIN', status: 200, agent: agent, ip: null, at: now).where;
    expect(where('Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/159.0 Safari/537.36 Edg/159.0'), 'Edge on Windows');
    expect(where('Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 Chrome/150.0 Mobile Safari/537.36'), 'Chrome on Android');
    expect(where('Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) Version/18.0 Safari/604.1'), 'Safari on iPhone');
    expect(where('Bridge One Mobile 1.0.0 (REDMI Turbo 4 Pro (Xiaomi 24117RK2CC))'), 'Bridge One app on REDMI Turbo 4 Pro (Xiaomi 24117RK2CC)');
    expect(where('node'), 'Unknown device');
  });
}
