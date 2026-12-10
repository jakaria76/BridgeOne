import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'auth/auth_service.dart';
import 'core/api_client.dart';
import 'core/theme.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Draw edge to edge on every Android version; screens pad for the phone's own system bars
  // (gesture bar or 3-button bar), so nothing hides behind them.
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(appOverlayStyle);
  final auth = AuthService(ApiClient())..restore();
  runApp(BridgeOneApp(auth: auth));
}

class BridgeOneApp extends StatelessWidget {
  const BridgeOneApp({super.key, required this.auth});
  final AuthService auth;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Bridge One',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(value: appOverlayStyle, child: child!),
      home: ListenableBuilder(
        listenable: auth,
        builder: (context, _) {
          if (auth.restoring) return const Scaffold(body: Center(child: CircularProgressIndicator()));
          return auth.signedIn ? HomeScreen(auth: auth) : LoginScreen(auth: auth);
        },
      ),
    );
  }
}
