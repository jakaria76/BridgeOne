import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'access/developer_api.dart';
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

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The team's icons in assets/app_icons/, found by name.
  await AppIcons.load();
  // Draw edge to edge on every Android version; screens pad for the phone's own system bars
  // (gesture bar or 3-button bar), so nothing hides behind them.
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(appOverlayStyle);
  final (env, _) = await (_env(), AppSettings.instance.load()).wait;
  SalesAccess.chosenUnit = AppSettings.instance.unitOf;
  ProfilePhotos.store = CloudinaryStore.fromJson(env);
  ItemImages.base = env['ERP_PUBLIC_URL'] as String?;
  DeveloperApi.smtp = SmtpConfig.fromJson(env);
  final settings = AppSettings.instance;
  void applySettings() {
    unawaited(SecureScreen.setAlways(settings.blockScreenshots));
    unawaited(Reminders.instance.sync(settings));
  }

  settings.addListener(applySettings);
  applySettings();
  final auth = AuthService(Database(url: _databaseUrl(env)), ApiClient());
  AppLock.instance.attach(auth);
  unawaited(auth.restore());
  runApp(BridgeOneApp(auth: auth));
}

/// env/db.env.json, bundled as an asset (so Android Studio, VS Code and `flutter run` all
/// work without extra arguments): the database link and the ERP's Cloudinary upload preset.
Future<Map<String, dynamic>> _env() async {
  try {
    return jsonDecode(await rootBundle.loadString('env/db.env.json')) as Map<String, dynamic>;
  } catch (e) {
    debugPrint('Could not read env/db.env.json: $e');
    return const {};
  }
}

/// The database link: a --dart-define DATABASE_URL if the build has one, otherwise the
/// env file's. Empty when neither is there.
String _databaseUrl(Map<String, dynamic> env) {
  if (AppConfig.databaseUrl.isNotEmpty) return AppConfig.databaseUrl;
  return (env['DATABASE_URL'] as String?)?.trim() ?? '';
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
              // A corner ribbon on every page while a developer runs the app as master.
              child: ListenableBuilder(
                listenable: auth,
                builder: (context, page) => auth.developer && auth.signedIn ? Banner(message: 'DEVELOPER', location: BannerLocation.topEnd, color: const Color(0xFF312E81), child: page) : page!,
                child: child!,
              ),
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
              // A new key when the login changes (a developer coming or going): the home starts afresh.
              ? HomeScreen(key: ValueKey('home-${auth.user!.id}'), auth: auth)
              : LoginScreen(key: const ValueKey('login'), auth: auth);
          return AnimatedSwitcher(duration: const Duration(milliseconds: 450), child: page);
        },
      ),
    );
  }
}
