import 'package:flutter/material.dart';

import 'animated_logo.dart';

/// Pull to refresh with the brand's animated logo in place of Material's spinner. It looks
/// like the page's first load: the big logo loader in the middle of the page. Pulling fades
/// it in, a release that will refresh shows it fully over a soft veil, and it stays while
/// [onRefresh] runs. Use it as [RefreshIndicator].
class LogoRefresh extends StatefulWidget {
  const LogoRefresh({super.key, required this.onRefresh, required this.child});
  final RefreshCallback onRefresh;
  final Widget child;

  @override
  State<LogoRefresh> createState() => _LogoRefreshState();
}

class _LogoRefreshState extends State<LogoRefresh> {
  RefreshIndicatorStatus? _status;

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final pulling = status == RefreshIndicatorStatus.drag;
    final ready = status == RefreshIndicatorStatus.armed || status == RefreshIndicatorStatus.snap || status == RefreshIndicatorStatus.refresh;
    final busy = status == RefreshIndicatorStatus.snap || status == RefreshIndicatorStatus.refresh;
    return Stack(
      children: [
        RefreshIndicator.noSpinner(
          // A refresh that ends at once still shows the logo a moment, so it reads as done.
          onRefresh: () => Future.wait([widget.onRefresh(), Future<void>.delayed(const Duration(milliseconds: 700))]),
          onStatusChange: (s) {
            if (mounted && s != _status) setState(() => _status = s);
          },
          child: widget.child,
        ),
        Positioned.fill(
          child: IgnorePointer(
            ignoring: !busy,
            child: AnimatedOpacity(
              opacity: ready ? 1 : (pulling ? 0.45 : 0),
              duration: const Duration(milliseconds: 200),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                // While it refreshes the page is veiled, as on its first load.
                color: busy ? Colors.white.withValues(alpha: 0.55) : Colors.transparent,
                alignment: Alignment.center,
                child: AnimatedScale(
                  scale: ready ? 1 : 0.85,
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutBack,
                  child: pulling || ready ? const LogoLoader(size: 96, wait: false) : const SizedBox.square(dimension: 96),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
