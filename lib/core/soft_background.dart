import 'package:flutter/material.dart';

/// A soft wash behind a page: lavender at the top, peach at the bottom left, blue at the bottom right.
class SoftBackground extends StatelessWidget {
  const SoftBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFE6DCF7), Color(0xFFF1EEF6), Color(0xFFE9EDF8), Color(0xFFBFCBF2)], stops: [0, 0.35, 0.6, 1]),
        ),
        child: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: RadialGradient(center: Alignment(-1.1, 1.1), radius: 1.0, colors: [Color(0x66F2C9A8), Color(0x00F2C9A8)]),
          ),
          child: child,
        ),
      );
}
