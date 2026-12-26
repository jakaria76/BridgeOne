import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'auth/auth_service.dart';
import 'core/api_client.dart';
import 'core/app_settings.dart';
import 'core/cloudinary.dart';
import 'core/config.dart';
import 'core/database.dart';
import 'core/secure_screen.dart';
import 'core/theme.dart';
import 'profile/profile_photo.dart';
import 'rtm/create_order_screen.dart' show ItemImages;
import 'sales/sales_access.dart';
import 'screens/home_screen.dart';
import 'core/app_icons.dart';
import 'screens/login_screen.dart';
import 'screens/splash_screen.dart';
import 'security/app_lock.dart';
import 'security/lock_screen.dart';
import 'settings/reminders.dart';
import 'notifications/push_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The team's icons in assets/app_icons/, found by name.
  await AppIcons.load();
  // Draw edge to edge on every Android version; screens pad for the phone's own system bars
  // (gesture bar or 3-button bar), so nothing hides behind them.
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(appOverlayStyle);
  await AppSettings.instance.load();
  final env = AppConfig.env;
  SalesAccess.chosenUnit = AppSettings.instance.unitOf;
  ProfilePhotos.store = CloudinaryStore.fromJson(env);
  final erpPublic = env['ERP_PUBLIC_URL']!;
  ItemImages.base = erpPublic.isEmpty ? null : erpPublic;
  final settings = AppSettings.instance;
  void applySettings() {
    unawaited(SecureScreen.setAlways(settings.blockScreenshots));
    unawaited(Reminders.instance.sync(settings));
  }

  settings.addListener(applySettings);
  applySettings();
  // Push notifications (Firebase), when the build has the project's google-services.json.
  unawaited(PushService.init());
  AuthService.beforeSignOut = PushService.unregister;
  final auth = AuthService(Database(url: AppConfig.databaseUrl), ApiClient());
  AppLock.instance.attach(auth);
  unawaited(auth.restore());
  runApp(BridgeOneApp(auth: auth));
}

class BridgeOneApp extends StatefulWidget {
  const BridgeOneApp({super.key, required this.auth});
  final AuthService auth;

  @override
  State<BridgeOneApp> createState() => _BridgeOneAppState();
}

class _BridgeOneAppState extends State<BridgeOneApp> {
  /// The splash's logo animation has run.
  bool _splashDone = false;

  @override
  Widget build(BuildContext context) {
    final auth = widget.auth;
    final settings = AppSettings.instance;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, home) => MaterialApp(
        title: 'Bridge One',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(reduceMotion: settings.reduceMotion),
        builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
          value: appOverlayStyle,
          child: settings.wrap(
            context,
            LockGate(
              lock: AppLock.instance,
              auth: auth,
              ready: _splashDone,
              child: child!,
            ),
          ),
        ),
        home: home,
      ),
      child: ListenableBuilder(
        listenable: auth,
        builder: (context, _) {
          // The splash stays until its animation ends and the saved sign-in is checked.
          final Widget page = !_splashDone || auth.restoring
              ? SplashScreen(key: const ValueKey('splash'), onFinished: () => setState(() => _splashDone = true))
              : auth.signedIn
              // A new key when the login changes: the home starts afresh.
              ? HomeScreen(key: ValueKey('home-${auth.user!.id}'), auth: auth)
              : LoginScreen(key: const ValueKey('login'), auth: auth);
          return AnimatedSwitcher(duration: const Duration(milliseconds: 450), child: page);
        },
      ),
    );
  }
}
