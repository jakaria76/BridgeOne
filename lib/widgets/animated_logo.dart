import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The Bridge One logo, built piece by piece as in the brand's logo-animation.html:
/// the stem grows, the bottom and top slide out from behind it, the play mark pops in,
/// then a ring, a glow and a shine. Parts are cut from one picture, in its 640 × 640 space.
const _logo = AssetImage('assets/brand/logo.png');

/// When each part moves, in seconds.
class _Timeline {
  const _Timeline({required this.length, required this.stem, required this.bottom, required this.top, required this.play, this.fadeOut});
  final double length;
  final (double, double) stem, bottom, top, play;

  /// The loader fades out before it starts again.
  final (double, double)? fadeOut;
}

/// The splash: the HTML's own timing.
const _splash = _Timeline(length: 3.6, stem: (0.55, 1.2), bottom: (1.0, 1.7), top: (1.4, 2.1), play: (1.95, 2.55));

/// The loader (logo-loader.html): a 3 s loop of the same moves.
const _loader = _Timeline(length: 3.0, stem: (0.0, 0.5), bottom: (0.25, 0.8), top: (0.5, 1.05), play: (0.9, 1.35), fadeOut: (2.55, 2.95));

/// When the loader's shine sweeps across, in seconds.
const _loaderShine = (1.35, 2.15);

// The HTML's easing curves (CSS cubic-bezier), overshoot included.
const _cardCurve = Cubic(0.2, 0.9, 0.25, 1.2);
const _stemCurve = Cubic(0.25, 1.35, 0.45, 1);
const _slideCurve = Cubic(0.2, 1.1, 0.35, 1);
const _playCurve = Cubic(0.3, 1.7, 0.5, 1);


/// The card behind the white logo (logo-animation-white.html): sky blue to violet.
const _cardGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [Color(0xFF1E9BF0), Color(0xFF2B5FE6), Color(0xFF3A20C8)],
);

/// The logo in plain white, as the HTML's brightness(0) invert(1).
Widget _white(Widget child) => ColorFiltered(colorFilter: const ColorFilter.mode(Colors.white, BlendMode.srcIn), child: child);

/// Progress of [t] (seconds) through [span], eased by [curve]. Before: 0. After: 1.
double _at(double t, (double, double) span, [Curve curve = Curves.linear]) {
  final (start, end) = span;
  if (t <= start) return 0;
  if (t >= end) return 1;
  return curve.transform((t - start) / (end - start));
}

/// The full splash animation: the logo on a white card. Calls [onFinished] once, at the end.
class SplashLogo extends StatefulWidget {
  const SplashLogo({super.key, required this.size, this.onFinished});
  final double size;
  final VoidCallback? onFinished;

  /// How long the splash animation runs.
  static final duration = Duration(milliseconds: (_splash.length * 1000).round());

  @override
  State<SplashLogo> createState() => _SplashLogoState();
}

class _SplashLogoState extends State<SplashLogo> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: SplashLogo.duration);

  @override
  void initState() {
    super.initState();
    _c.forward().whenComplete(() => widget.onFinished?.call());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    precacheImage(_logo, context);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return AnimatedBuilder(
      animation: _c,
      builder: (_, _) {
        final t = _c.value * _splash.length;
        final card = _at(t, (0, 0.8), _cardCurve);
        final ring = _at(t, (2.2, 3.2), Curves.easeOut);
        final ringOpacity = ring < 0.1 ? ring / 0.1 * 0.8 : 0.8 * (1 - (ring - 0.1) / 0.9);
        final glow = _at(t, (2.3, 3.5), Curves.easeOut);
        final shine = _at(t, (2.5, 3.6), Curves.easeInOut);
        return Opacity(
          opacity: card.clamp(0.0, 1.0),
          child: Transform.rotate(
            angle: -10 * math.pi / 180 * (1 - card),
            child: Transform.scale(
              scale: 0.55 + 0.45 * card,
              child: Container(
                width: s,
                height: s,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  gradient: _cardGradient,
                  borderRadius: BorderRadius.circular(s * 0.225),
                  boxShadow: [
                    BoxShadow(color: const Color(0xFF235AFF).withValues(alpha: 0.30), blurRadius: s * 0.14, offset: Offset(0, s * 0.055)),
                    BoxShadow(color: const Color(0xFF3A20C8).withValues(alpha: 0.18), blurRadius: s * 0.04, offset: Offset(0, s * 0.014)),
                  ],
                ),
                child: Stack(
                  children: [
                    // Glow behind the logo.
                    Positioned.fill(
                      child: Opacity(
                        opacity: glow,
                        child: const DecoratedBox(
                          decoration: BoxDecoration(gradient: RadialGradient(radius: 0.6, colors: [Color(0x2EFFFFFF), Color(0x00FFFFFF)])),
                        ),
                      ),
                    ),
                    // Ring spreading from the play mark.
                    if (ring > 0 && ring < 1)
                      Positioned(
                        left: s * 0.468 - s * (0.08 + 1.02 * ring) / 2,
                        top: s * 0.53 - s * (0.08 + 1.02 * ring) / 2,
                        child: Container(
                          width: s * (0.08 + 1.02 * ring),
                          height: s * (0.08 + 1.02 * ring),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white.withValues(alpha: ringOpacity.clamp(0.0, 1.0)), width: 3),
                          ),
                        ),
                      ),
                    Positioned.fill(child: _white(_LogoParts(t: t, timeline: _splash))),
                    // Shine across the logo only.
                    if (shine > 0 && shine < 1) Positioned.fill(child: _Shine(progress: shine)),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The app's loading mark, for every loading in the app (logo-loader.html): the blue logo
/// builds itself, shines, shrinks away, and starts again.
/// Without [size] it fills the box it is given (a button's spinner slot), up to 96 on a page.
/// The logo picture has a wide transparent margin, so it is drawn 1.25x to fill its box.
/// [color] paints it in one colour, for use on coloured buttons.
class LogoLoader extends StatefulWidget {
  const LogoLoader({super.key, this.size, this.color, this.wait = true});
  final double? size;
  final Color? color;

  /// Whether a big loader waits [_LogoLoaderState._patience] before it shows; pull to
  /// refresh shows it at once, since the user asked for it.
  final bool wait;

  @override
  State<LogoLoader> createState() => _LogoLoaderState();
}

class _LogoLoaderState extends State<LogoLoader> with SingleTickerProviderStateMixin {
  /// A page or section loader waits this long before it shows, so a quick load shows nothing.
  static const _patience = Duration(milliseconds: 300);

  /// Loaders this big or bigger wait; a button's small one shows at once.
  static const _waitFrom = 40.0;

  late final _c = AnimationController(vsync: this, duration: Duration(milliseconds: (_loader.length * 1000).round()))..repeat();
  bool _waited = false;
  late final _wait = Timer(_patience, () {
    if (mounted) setState(() => _waited = true);
  });

  @override
  void initState() {
    super.initState();
    _wait;
  }

  @override
  void dispose() {
    _wait.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (_, box) {
        final s = widget.size ?? [96.0, box.maxWidth, box.maxHeight].where((v) => v.isFinite).reduce(math.min);
        final tint = widget.color;
        Widget mark = AnimatedBuilder(
          animation: _c,
          builder: (_, _) {
            final t = _c.value * _loader.length;
            // logo-loader.html: build, shine, then shrink to 92 % and fade, and again.
            final out = _at(t, _loader.fadeOut!, Curves.easeIn);
            final shine = _at(t, _loaderShine, Curves.easeInOut);
            return Opacity(
              opacity: 1 - out,
              child: Transform.scale(
                scale: 1 - 0.08 * out,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _LogoParts(t: t, timeline: _loader),
                    if (tint == null && shine > 0 && shine < 1) _Shine(progress: shine, color: const Color(0xBFFFFFFF), white: false),
                  ],
                ),
              ),
            );
          },
        );
        // On a coloured button: the logo in the button's text colour.
        if (tint != null) mark = ColorFiltered(colorFilter: ColorFilter.mode(tint, BlendMode.srcIn), child: mark);
        return Semantics(
          label: 'Loading',
          child: AnimatedOpacity(
            opacity: _waited || !widget.wait || s < _waitFrom ? 1 : 0,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            child: SizedBox.square(dimension: s, child: Transform.scale(scale: 1.25, child: mark)),
          ),
        );
      },
    );
  }
}

/// The four parts at time [t], drawn in the picture's 640 × 640 space and scaled to fit.
class _LogoParts extends StatelessWidget {
  const _LogoParts({required this.t, required this.timeline});
  final double t;
  final _Timeline timeline;

  static const _image = Image(image: _logo, width: 640, height: 640, filterQuality: FilterQuality.medium);

  @override
  Widget build(BuildContext context) {
    final stem = _at(t, timeline.stem, _stemCurve);
    final bottom = 1 - _at(t, timeline.bottom, _slideCurve);
    final top = 1 - _at(t, timeline.top, _slideCurve);
    final play = _at(t, timeline.play, _playCurve);

    return FittedBox(
      child: SizedBox(
        width: 640,
        height: 640,
        child: Stack(
          children: [
            // Top: slides in from the left, seen only right of the stem's line.
            ClipRect(
              clipper: const _Window(226),
              child: Transform.translate(
                offset: Offset(-270 * top, -134 * top),
                child: const ClipPath(clipper: _Poly(_topShape), child: _image),
              ),
            ),
            // Play mark: pops open.
            if (play > 0)
              Opacity(
                opacity: play.clamp(0.0, 1.0),
                child: Transform(
                  transform: Matrix4.identity()
                    ..translateByDouble(300, 340, 0, 1)
                    ..scaleByDouble(play, 0.4 + 0.6 * play, 1, 1)
                    ..translateByDouble(-300, -340, 0, 1),
                  child: const ClipPath(clipper: _Poly(_playShape), child: _image),
                ),
              ),
            // Bottom: slides in from the lower left, from behind the stem.
            ClipRect(
              clipper: const _Window(271.5),
              child: Transform.translate(
                offset: Offset(-230 * bottom, 127 * bottom),
                child: const ClipPath(clipper: _Poly(_bottomShape), child: _image),
              ),
            ),
            // Stem: grows up from its foot.
            Transform(
              transform: Matrix4.identity()
                ..translateByDouble(228, 516, 0, 1)
                ..scaleByDouble(1, math.max(stem, 0.0001), 1, 1)
                ..translateByDouble(-228, -516, 0, 1),
              child: const ClipPath(clipper: _Poly(_stemShape), child: _image),
            ),
          ],
        ),
      ),
    );
  }
}

/// A bright band sweeping across, drawn only where the logo is.
class _Shine extends StatelessWidget {
  const _Shine({required this.progress, this.color = const Color(0x8C8CC8FF), this.white = true});
  final double progress;

  /// The band's colour at its brightest.
  final Color color;

  /// Over the white logo (the splash), or over the logo's own colours (the loader).
  final bool white;

  @override
  Widget build(BuildContext context) {
    final x = -0.2 + 1.4 * progress;
    const logo = FittedBox(child: Image(image: _logo, width: 640, height: 640));
    return IgnorePointer(
      child: ShaderMask(
        blendMode: BlendMode.srcATop,
        shaderCallback: (rect) => LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          transform: const GradientRotation(20 * math.pi / 180),
          colors: [color.withValues(alpha: 0), color, color.withValues(alpha: 0)],
          stops: [x - 0.1, x, x + 0.1].map((v) => v.clamp(0.0, 1.0)).toList(),
        ).createShader(rect),
        child: white ? _white(logo) : logo,
      ),
    );
  }
}

// The parts' outlines, from the HTML's clip paths.
const _topShape = [Offset(150, 60), Offset(520, 60), Offset(520, 316), Offset(412, 318), Offset(300, 262), Offset(276, 238), Offset(150, 238)];
const _stemShape = [Offset(170, 240), Offset(271.5, 240), Offset(271.5, 550), Offset(170, 550)];
const _bottomShape = [Offset(271.5, 560), Offset(271.5, 420.2), Offset(420, 338), Offset(432, 330), Offset(520, 330), Offset(520, 560)];
const _playShape = [Offset(271.5, 266), Offset(300, 266), Offset(432, 330), Offset(420, 338), Offset(271.5, 420.2)];

class _Poly extends CustomClipper<Path> {
  const _Poly(this.points);
  final List<Offset> points;

  @override
  Path getClip(Size size) => Path()..addPolygon(points, true);

  @override
  bool shouldReclip(_Poly old) => old.points != points;
}

/// Everything right of [left]: a part sliding in shows only once it passes the stem.
class _Window extends CustomClipper<Rect> {
  const _Window(this.left);
  final double left;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(left, -200, size.width + 200, size.height + 200);

  @override
  bool shouldReclip(_Window old) => old.left != left;
}
