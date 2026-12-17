import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../widgets/animated_logo.dart';

/// The first screen: the animated logo (white on its blue card) on a white page. Runs once (about 3.6 s),
/// then calls [onFinished].
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key, required this.onFinished});
  final VoidCallback onFinished;

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final size = math.min(screen.shortestSide * 0.62, 260.0);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark.copyWith(statusBarColor: Colors.transparent, systemNavigationBarColor: Colors.white),
      child: Scaffold(
        backgroundColor: Colors.white,
        body: Center(child: SplashLogo(size: size, onFinished: onFinished)),
      ),
    );
  }
}
