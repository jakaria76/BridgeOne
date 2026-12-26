import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// A 40-second looping cartoon for the top of the home page: an SR rides to a shop, greets the
/// shopkeeper, takes the order on the phone and rides on; the company van then brings the cartons
/// and the shopkeeper is happy. Drawn with a [CustomPainter] from one clock, no image files.
///
/// | Time   | Scene                                              |
/// |--------|----------------------------------------------------|
/// | 0–6 s  | The SR rides in on the bike and stops at the shop  |
/// | 6–10 s | Gets off, walks up and greets the shopkeeper       |
/// | 10–17 s| Takes the order on the phone: "Order placed"       |
/// | 17–21 s| Walks back and rides off                           |
/// | 21–26 s| The company van drives in slowly and stops         |
/// | 26–31 s| The delivery man carries the cartons to the shop   |
/// | 31–35 s| The shopkeeper is happy: "Delivered"; back to van  |
/// | 35–40 s| The van drives off; on to the next grocer          |
///
/// The story plays again and again, each time at another grocer: town and village by turns, with
/// its own name, weather, trees and colours ([storyLooks]).
const storySeconds = 40.0;

/// The weather and time of day of one telling.
enum StoryWeather { sunny, morning, rain, sunset, windy, fog, night, rainbow, dusk }

/// The trees and plants by the shop; [lamp] is a street lamp.
enum StoryTree { round, coconut, banana, mango, bamboo, krishnochura, datePalm, lamp }

/// How one telling of the story looks.
class StoryLook {
  const StoryLook({
    required this.shop,
    required this.village,
    required this.weather,
    required this.shirt,
    required this.trees,
    required this.order,
    this.courier = const Color(0xFFF97316),
    this.keeper = const Color(0xFFF8FAFC),
    this.sign = const Color(0xFF1D4ED8),
    this.awning = const Color(0xFF2563EB),
  });

  /// The grocer's name on the sign board.
  final String shop;

  /// A village shop on an earth road, or a town shop on a paved street.
  final bool village;
  final StoryWeather weather;

  /// The SR's T-shirt; the cap and helmet are a shade darker.
  final Color shirt;

  /// The delivery man's T-shirt.
  final Color courier;

  /// The shopkeeper's kurta.
  final Color keeper;
  final Color sign;
  final Color awning;

  /// Far left, left of the shop and right of the shop.
  final List<StoryTree> trees;

  /// What the order came to, shown under "Order placed".
  final String order;
}

/// The tellings, played in turn and then from the first again.
const storyLooks = [
  StoryLook(
    shop: 'RAHMAN STORE',
    village: false,
    weather: StoryWeather.sunny,
    shirt: Color(0xFF2563EB),
    trees: [StoryTree.round, StoryTree.round, StoryTree.round],
    order: '৳ 12,450 · 6 items',
  ),
  StoryLook(
    shop: 'BHAI BHAI STORE',
    village: true,
    weather: StoryWeather.morning,
    shirt: Color(0xFF16A34A),
    keeper: Color(0xFFFDE68A),
    sign: Color(0xFFB91C1C),
    trees: [StoryTree.coconut, StoryTree.banana, StoryTree.coconut],
    order: '৳ 8,720 · 5 items',
  ),
  StoryLook(
    shop: 'MADINA STORE',
    village: false,
    weather: StoryWeather.rain,
    shirt: Color(0xFFEA580C),
    courier: Color(0xFF0EA5E9),
    keeper: Color(0xFFE0F2FE),
    sign: Color(0xFF15803D),
    awning: Color(0xFF16A34A),
    trees: [StoryTree.round, StoryTree.round, StoryTree.round],
    order: '৳ 15,300 · 8 items',
  ),
  StoryLook(
    shop: 'MAA STORE',
    village: true,
    weather: StoryWeather.sunset,
    shirt: Color(0xFF7C3AED),
    keeper: Color(0xFFBBF7D0),
    sign: Color(0xFF1D4ED8),
    trees: [StoryTree.bamboo, StoryTree.mango, StoryTree.coconut],
    order: '৳ 6,950 · 4 items',
  ),
  StoryLook(
    shop: 'BISMILLAH STORE',
    village: false,
    weather: StoryWeather.windy,
    shirt: Color(0xFFDC2626),
    courier: Color(0xFF16A34A),
    keeper: Color(0xFFFEF3C7),
    sign: Color(0xFF7C2D12),
    awning: Color(0xFFEA580C),
    trees: [StoryTree.krishnochura, StoryTree.krishnochura, StoryTree.krishnochura],
    order: '৳ 18,200 · 9 items',
  ),
  StoryLook(
    shop: 'SHAPLA STORE',
    village: true,
    weather: StoryWeather.fog,
    shirt: Color(0xFF0D9488),
    keeper: Color(0xFFE2E8F0),
    sign: Color(0xFF0F766E),
    trees: [StoryTree.datePalm, StoryTree.banana, StoryTree.datePalm],
    order: '৳ 9,480 · 5 items',
  ),
  StoryLook(
    shop: 'AL-AMIN STORE',
    village: false,
    weather: StoryWeather.night,
    shirt: Color(0xFFEAB308),
    courier: Color(0xFF2563EB),
    keeper: Color(0xFFF8FAFC),
    sign: Color(0xFFBE123C),
    awning: Color(0xFFE11D48),
    trees: [StoryTree.lamp, StoryTree.round, StoryTree.lamp],
    order: '৳ 21,640 · 11 items',
  ),
  StoryLook(
    shop: 'HAJI STORE',
    village: true,
    weather: StoryWeather.rainbow,
    shirt: Color(0xFFDB2777),
    keeper: Color(0xFFDBEAFE),
    sign: Color(0xFF166534),
    trees: [StoryTree.coconut, StoryTree.bamboo, StoryTree.banana],
    order: '৳ 7,310 · 5 items',
  ),
  StoryLook(
    shop: 'SONALI STORE',
    village: false,
    weather: StoryWeather.dusk,
    shirt: Color(0xFF1E3A8A),
    keeper: Color(0xFFFFEDD5),
    sign: Color(0xFFB45309),
    awning: Color(0xFFF59E0B),
    trees: [StoryTree.round, StoryTree.lamp, StoryTree.krishnochura],
    order: '৳ 14,870 · 7 items',
  ),
  StoryLook(
    shop: 'JONONI STORE',
    village: true,
    weather: StoryWeather.night,
    shirt: Color(0xFF0EA5E9),
    keeper: Color(0xFFF1F5F9),
    sign: Color(0xFF9F1239),
    trees: [StoryTree.mango, StoryTree.coconut, StoryTree.bamboo],
    order: '৳ 5,620 · 4 items',
  ),
];

/// How long the cut into the next grocer takes, at the end of each telling ([StoryTransition]).
const storyBlendSeconds = 1.4;

/// All the tellings, one after another.
double get storyLoopSeconds => storySeconds * storyLooks.length;

/// The story, filling its box. It plays while [playing] and the app is in front, from telling
/// [look]; [at] holds one moment (seconds into telling [look]) instead, for previews and tests.
///
/// The street is drawn between [top] (left as sky, for a bar laid over it) and [floor] (left as
/// grass at the bottom, for a sheet laid over it); the people grow and shrink with that height, so
/// the whole story still shows when the box gets short.
class SalesStoryScene extends StatefulWidget {
  const SalesStoryScene({super.key, this.playing = true, this.at, this.look = 0, this.top = 0, this.floor = 0});
  final bool playing;
  final double? at;
  final int look;

  /// Holds the story still on one moment under widget tests, where a clock that never stops
  /// would keep the test from settling. Tests of the story itself turn it off.
  static bool stillInTests = Platform.environment.containsKey('FLUTTER_TEST');

  /// The moment shown when the story is held still: the order just placed.
  static const stillAt = 14.0;
  final double top;
  final double floor;

  @override
  State<SalesStoryScene> createState() => _SalesStorySceneState();
}

class _SalesStorySceneState extends State<SalesStoryScene> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: (storyLoopSeconds * 1000).round()),
    value: (widget.look % storyLooks.length) / storyLooks.length,
  );
  var _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // The clock starts in didChangeDependencies, once the settings for motion can be read.
  }

  @override
  void didUpdateWidget(covariant SalesStoryScene oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  /// Whether the story stands on one moment: held by [SalesStoryScene.at], under tests, or when
  /// the phone or the app's settings ask for less motion.
  bool get _still => widget.at != null || SalesStoryScene.stillInTests || MediaQuery.maybeDisableAnimationsOf(context) == true;

  /// Runs the clock only when the story is seen.
  void _sync() {
    final run = !_still && widget.playing && _foreground;
    if (run && !_clock.isAnimating) {
      _clock.repeat();
    } else if (!run && _clock.isAnimating) {
      _clock.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final at = widget.at ?? (_still ? SalesStoryScene.stillAt : null);
    return RepaintBoundary(
      child: CustomPaint(
        painter: StoryPainter(
          at == null ? _clock : AlwaysStoppedAnimation(((widget.look % storyLooks.length) * storySeconds + at) / storyLoopSeconds),
          top: widget.top,
          floor: widget.floor,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

/// How one telling hands over to the next: each telling has its own, so no two cuts in a row
/// look alike.
enum StoryTransition {
  /// The camera eases in toward the shop as it melts away; the next grocer comes into focus.
  zoom,

  /// The next street slides in from the right and pushes this one out.
  push,

  /// A circle opens from the shop onto the next grocer.
  iris,

  /// A soft-edged curtain sweeps across from the left.
  wipe,

  /// A flash of daylight: to white and out again.
  flash,

  /// Horizontal blinds open onto the next street.
  blinds,

  /// A slanted edge sweeps across, top left to bottom right.
  diagonal,

  /// The next street rises from below while this one sinks into shade.
  rise,

  /// The camera pans on to the right as one street dissolves into the next.
  pan,

  /// Down to dark and up again, like the end of a day.
  dip,
}

/// The cut at the end of telling [look].
StoryTransition storyTransitionOf(int look) => StoryTransition.values[look % StoryTransition.values.length];

/// Paints the story at [progress] (0–1 of all the tellings).
class StoryPainter extends CustomPainter {
  StoryPainter(this.progress, {this.top = 0, this.floor = 0}) : super(repaint: progress);
  final Animation<double> progress;
  final double top;
  final double floor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final seconds = progress.value * storyLoopSeconds;
    final look = (seconds ~/ storySeconds).clamp(0, storyLooks.length - 1);
    final t = seconds - look * storySeconds;
    final full = Offset.zero & size;
    // One telling, zoomed by [scale] about the shop, moved by [shift], softened by [blur] and
    // cut to [clip].
    void scene(int i, double at, {double scale = 1, double blur = 0, double opacity = 1, Offset shift = Offset.zero, Path? clip}) {
      canvas.save();
      // Only the telling's own frame: what lies off it (the bike before it rides in) stays hidden.
      canvas.clipRect(full.shift(shift));
      if (clip != null) canvas.clipPath(clip);
      final layer = opacity < 1 || blur > 0.05;
      if (layer) {
        final paint = Paint()..color = Colors.black.withValues(alpha: opacity.clamp(0.0, 1.0));
        if (blur > 0.05) paint.imageFilter = ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur, tileMode: TileMode.clamp);
        canvas.saveLayer(full, paint);
      }
      if (shift != Offset.zero) canvas.translate(shift.dx, shift.dy);
      if (scale != 1) {
        final focus = Offset(size.width * 0.62, size.height * 0.62);
        canvas.translate(focus.dx, focus.dy);
        canvas.scale(scale);
        canvas.translate(-focus.dx, -focus.dy);
      }
      _Scene(canvas, size, at, storyLooks[i % storyLooks.length], top: top, floor: floor).paint();
      if (layer) canvas.restore();
      canvas.restore();
    }

    // A colour laid over everything, [alpha] strong.
    void wash(Color colour, double alpha) {
      if (alpha > 0.001) canvas.drawRect(full, Paint()..color = colour.withValues(alpha: alpha.clamp(0.0, 1.0)));
    }

    // A soft shadow [width] wide along the vertical edge at [x], falling to the [left] or right.
    void seam(double x, double width, {bool left = true, double alpha = 0.28}) {
      final r = left ? Rect.fromLTWH(x - width, 0, width, size.height) : Rect.fromLTWH(x, 0, width, size.height);
      canvas.drawRect(
        r,
        Paint()
          ..shader = LinearGradient(
            begin: left ? Alignment.centerRight : Alignment.centerLeft,
            end: left ? Alignment.centerLeft : Alignment.centerRight,
            colors: [Colors.black.withValues(alpha: alpha), Colors.black.withValues(alpha: 0)],
          ).createShader(r),
      );
    }

    final blend = t - (storySeconds - storyBlendSeconds);
    if (blend <= 0) {
      scene(look, t);
      canvas.restore();
      return;
    }
    final p = (blend / storyBlendSeconds).clamp(0.0, 1.0);
    final e = Curves.easeInOutCubic.transform(p);
    final next = look + 1;
    final w = size.width, h = size.height;
    switch (storyTransitionOf(look)) {
      case StoryTransition.zoom:
        final settle = Curves.easeOutCubic.transform(p);
        scene(next, 0, scale: 1.08 - 0.08 * settle, blur: 5 * (1 - settle));
        final out = Curves.easeInOutCubic.transform(((p - 0.05) / 0.7).clamp(0.0, 1.0));
        if (out < 1) scene(look, t, scale: 1 + 0.10 * Curves.easeInCubic.transform(p), blur: 5 * out, opacity: 1 - out);
      case StoryTransition.push:
        scene(look, t, shift: Offset(-w * e, 0));
        scene(next, 0, shift: Offset(w * (1 - e), 0));
        seam(w * (1 - e), 14);
      case StoryTransition.iris:
        scene(look, t, scale: 1 + 0.05 * e);
        final centre = Offset(w * 0.62, h * 0.58);
        final reach = math.sqrt(w * w + h * h);
        final r = reach * Curves.easeInCubic.transform(p);
        scene(next, 0, scale: 1.06 - 0.06 * e, clip: Path()..addOval(Rect.fromCircle(center: centre, radius: r)));
        canvas.drawCircle(centre, r, Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = Colors.white.withValues(alpha: 0.7 * (1 - p)));
      case StoryTransition.wipe:
        scene(look, t);
        final edge = (w + 24) * e;
        scene(next, 0, clip: Path()..addRect(Rect.fromLTWH(0, 0, edge, h)));
        final band = Rect.fromLTWH(edge - 18, 0, 18, h);
        canvas.drawRect(band, Paint()
          ..shader = LinearGradient(colors: [Colors.white.withValues(alpha: 0), Colors.white.withValues(alpha: 0.55 * math.sin(math.pi * p))]).createShader(band));
      case StoryTransition.flash:
        if (p < 0.5) {
          final k = Curves.easeInCubic.transform(p / 0.5);
          scene(look, t, scale: 1 + 0.04 * k);
          wash(const Color(0xFFFFFBEB), 0.96 * k);
        } else {
          final k = Curves.easeOutCubic.transform((p - 0.5) / 0.5);
          scene(next, 0, scale: 1.04 - 0.04 * k);
          wash(const Color(0xFFFFFBEB), 0.96 * (1 - k));
        }
      case StoryTransition.blinds:
        scene(look, t);
        const slats = 7;
        final band = h / slats;
        final open = Path();
        for (var i = 0; i < slats; i++) {
          final k = Curves.easeInOutCubic.transform(((p * 1.45) - i * 0.07).clamp(0.0, 1.0));
          if (k > 0) open.addRect(Rect.fromLTWH(0, i * band + band * (1 - k) / 2, w, band * k + 0.5));
        }
        scene(next, 0, clip: open);
      case StoryTransition.diagonal:
        scene(look, t);
        final slant = h * 0.55;
        final k = -2 + (w + slant + 4) * e;
        scene(next, 0, clip: Path()
          ..moveTo(-1, -1)
          ..lineTo(k + slant, -1)
          ..lineTo(k, h + 1)
          ..lineTo(-1, h + 1)
          ..close());
      case StoryTransition.rise:
        scene(look, t, shift: Offset(0, -h * 0.18 * e));
        wash(Colors.black, 0.4 * e);
        final y = h * (1 - e);
        scene(next, 0, shift: Offset(0, y));
        final shade = Rect.fromLTWH(0, y - 12, w, 12);
        canvas.drawRect(shade, Paint()
          ..shader = LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Colors.black.withValues(alpha: 0.3), Colors.black.withValues(alpha: 0)]).createShader(shade));
      case StoryTransition.pan:
        scene(next, 0, scale: 1.05 - 0.05 * e, shift: Offset(w * 0.04 * (1 - e), 0));
        scene(look, t, scale: 1 + 0.03 * e, shift: Offset(-w * 0.06 * e, 0), opacity: 1 - e);
      case StoryTransition.dip:
        if (p < 0.5) {
          scene(look, t);
          wash(const Color(0xFF0B1020), Curves.easeInCubic.transform(p / 0.5));
        } else {
          scene(next, 0);
          wash(const Color(0xFF0B1020), 1 - Curves.easeOutCubic.transform((p - 0.5) / 0.5));
        }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(StoryPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.top != top || oldDelegate.floor != floor;
}

/// How tall the street is, in scene units: from the top of the bubbles to the far kerb.
const _stageUnits = 66.0;

// ── Colours ─────────────────────────────────────────────────────────────────

const _brand = Color(0xFF2563EB);
const _brandDark = Color(0xFF1D4ED8);
const _navy = Color(0xFF1E293B);
const _skin = Color(0xFFE5B08A);
const _skinDark = Color(0xFFC98F68);
const _hair = Color(0xFF2B2118);
const _carton = Color(0xFFC8935A);
const _cartonDark = Color(0xFFA9763F);
const _green = Color(0xFF16A34A);

/// How one person is posed: each arm as (upper, lower) angles from straight down, positive
/// toward the way they face.
typedef _Arm = (double, double);

class _Scene {
  _Scene(this.c, Size size, this.t, this.look, {double top = 0, double floor = 0})
      : w = size.width,
        h = size.height,
        yRoadEnd = size.height - floor,
        u = math.max(1.0, size.height - floor - top) / _stageUnits;

  final Canvas c;
  final double w, h, u, t;
  final StoryLook look;

  bool get rain => look.weather == StoryWeather.rain;
  bool get night => look.weather == StoryWeather.night;
  bool get windy => look.weather == StoryWeather.windy;

  /// Whether the lights are on: windows, street lamps, the shop's lamp.
  bool get lit => night || look.weather == StoryWeather.dusk;

  /// How hard the trees move: the weather's wind, coming and going in gusts.
  double get gust => (windy ? 3.5 : 1.25) * _breeze;

  /// The lit windows of the town, kept from [_city] for [_lights].
  final _windows = <Rect>[];

  /// The lamps' heads, kept from [_lamp] for [_lights].
  final _lamps = <Offset>[];
  Color get shirt => look.shirt;
  Color get shirtDark => Color.lerp(look.shirt, Colors.black, 0.22)!;

  // ── Layout, from the bottom up ──
  final double yRoadEnd; // far kerb; grass below it
  double get yRoad => yRoadEnd - 14 * u;
  double get ySide => yRoad - 6 * u; // building line, top of the pavement
  double get yFeet => ySide + 4 * u; // people on the pavement
  double get yBike => yRoad + 7.5 * u; // bike wheels on the road
  double get yVan => yRoad + 12.6 * u;
  double get shopX => (w * 0.64).clamp(32 * u, math.max(32 * u, w - 26 * u)).toDouble();
  double get parkX => shopX - 30 * u;
  double get standX => shopX - 13 * u;
  double get stackX => shopX - 25 * u;
  double get vanStop => shopX + 34 * u;

  // ── Time ──
  double seg(double a, double b) => ((t - a) / (b - a)).clamp(0.0, 1.0);
  static double easeOut(double x) => 1 - math.pow(1 - x, 3).toDouble();
  static double easeIn(double x) => x * x * x;
  static double easeInOut(double x) => x < 0.5 ? 4 * x * x * x : 1 - math.pow(-2 * x + 2, 3) / 2;
  static double lerp(double a, double b, double x) => a + (b - a) * x;

  Paint fill(Color color) => Paint()..color = color;
  Paint stroke(Color color, double width) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  void paint() {
    _sky();
    _sun();
    if (look.weather == StoryWeather.rainbow) _rainbow();
    _clouds();
    _birds();
    look.village ? _countryside() : _city();
    _street();
    look.village ? _hamlet() : _neighbours();
    _plant(look.trees[1], shopX - 42 * u, 1.0);
    _plant(look.trees[2], shopX + 34 * u, 0.9);
    _plant(look.trees[0], w * 0.05, 1.1);
    _mood();
    _lights();
    _shop();
    _passers();
    _shoppers();
    _cartons(_stack);
    _salesRep();
    _traffic();
    _bikeNow();
    _vanNow();
    _deliveryMan();
    _front();
    _fallingLeaves();
    _bubbles();
  }

  // ── Mood and light ──

  /// A wash over the sky and the background for the time of day and the weather; the shop and
  /// the people come after it, so they stay clear.
  void _mood() {
    final wash = switch (look.weather) {
      StoryWeather.rain => const Color(0x261E293B),
      StoryWeather.night => const Color(0x990A1230),
      StoryWeather.dusk => const Color(0x4D2B1D52),
      StoryWeather.sunset => const Color(0x2EEA580C),
      StoryWeather.fog => const Color(0x66E6EBF0),
      StoryWeather.windy => const Color(0x0F0F172A),
      _ => null,
    };
    if (wash != null) c.drawRect(Rect.fromLTWH(0, 0, w, h), fill(wash));
    if (look.weather == StoryWeather.fog) _fogBand(ySide - 14 * u, 12 * u, 0.7, 0.55);
  }

  /// Moon and stars, lit windows, street lamps and the warm light of the shop at night.
  void _lights() {
    if (night) _nightSky();
    if (!lit) return;
    final glow = night ? 1.0 : 0.65;
    for (final r in _windows) {
      if ((r.left * 7 + r.top * 3).round() % 3 == 0) continue; // some rooms are dark
      c.drawRect(r, fill(Color.lerp(const Color(0xFFFFD27A), const Color(0xFFFFF1C1), ((r.left + r.top) % 5) / 5)!.withValues(alpha: 0.9 * glow)));
    }
    for (final head in _lamps) {
      _glow(head, 9 * u, const Color(0xFFFFE3A1), 0.75 * glow);
      final cone = Path()
        ..moveTo(head.dx - 1 * u, head.dy)
        ..lineTo(head.dx + 1 * u, head.dy)
        ..lineTo(head.dx + 7 * u, ySide + 3 * u)
        ..lineTo(head.dx - 7 * u, ySide + 3 * u)
        ..close();
      c.drawPath(cone, Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [const Color(0x66FFE3A1), const Color(0x00FFE3A1)]).createShader(cone.getBounds()));
      c.drawCircle(head, 1.1 * u, fill(const Color(0xFFFFF6D8)));
    }
    // The shop's light spilling out onto the ground.
    _glow(Offset(shopX, ySide - 10 * u), 34 * u, const Color(0xFFFFC870), 0.45 * glow);
  }

  void _glow(Offset centre, double r, Color colour, double alpha) {
    c.drawCircle(
      centre,
      r,
      Paint()..shader = RadialGradient(colors: [colour.withValues(alpha: alpha), colour.withValues(alpha: 0)]).createShader(Rect.fromCircle(center: centre, radius: r)),
    );
  }

  void _nightSky() {
    final top = math.max(4 * u, 0.0);
    final bottom = ySide - (look.village ? 22 : 40) * u;
    for (var i = 0; i < 34; i++) {
      final x = ((i * 67) % 101) / 101 * w;
      final y = top + ((i * 29) % 37) / 37 * math.max(4 * u, bottom - top);
      final twinkle = 0.45 + 0.55 * (0.5 + 0.5 * math.sin(t * 2.2 + i * 1.7));
      c.drawCircle(Offset(x, y), (i % 4 == 0 ? 0.55 : 0.35) * u, fill(Colors.white.withValues(alpha: twinkle)));
    }
    final moon = Offset(w * 0.84, math.max(8 * u, ySide - 50 * u));
    _glow(moon, 14 * u, const Color(0xFFFFF4C2), 0.35);
    final crescent = Path.combine(
      PathOperation.difference,
      Path()..addOval(Rect.fromCircle(center: moon, radius: 4.6 * u)),
      Path()..addOval(Rect.fromCircle(center: moon.translate(2.2 * u, -1.2 * u), radius: 4.0 * u)),
    );
    c.drawPath(crescent, fill(const Color(0xFFFFF1B8)));
  }

  /// What goes in front of everything but the bubbles: rain, ground mist, blowing leaves,
  /// fireflies.
  void _front() {
    switch (look.weather) {
      case StoryWeather.rain:
        _rain();
      case StoryWeather.fog:
        _fogBand(yRoad - 2 * u, 9 * u, 1.3, 0.35);
      case StoryWeather.windy:
        _leaves();
      case StoryWeather.night when look.village:
        _fireflies();
      default:
        break;
    }
  }

  /// A soft band of mist [height] tall at [y], drifting at [speed].
  void _fogBand(double y, double height, double speed, double alpha) {
    for (var k = 0; k < 2; k++) {
      final shift = (t * speed * u + k * w * 0.5) % (w + 40 * u) - 20 * u;
      for (var i = -1; i < (w / (40 * u)).ceil() + 1; i++) {
        final x = shift + i * 40 * u - (k * 13 * u);
        final r = Rect.fromCenter(center: Offset(x, y + k * 2 * u), width: 46 * u, height: height);
        c.drawOval(r, Paint()..shader = RadialGradient(colors: [Colors.white.withValues(alpha: alpha), Colors.white.withValues(alpha: 0)]).createShader(r));
      }
    }
  }

  /// Leaves and red petals blown across the street.
  void _leaves() {
    const colours = [Color(0xFF4CAF50), Color(0xFFE5483B), Color(0xFF7CB342), Color(0xFFF26B3A)];
    final span = w + 20 * u;
    for (var i = 0; i < 16; i++) {
      final speed = 22 + (i * 7) % 14;
      final x = span - ((i * 41 % 97) / 97 * span + t * speed * u) % span - 10 * u;
      final y = ySide - 30 * u + ((i * 23) % 31) * 1.1 * u + math.sin(t * 3 + i) * 3 * u;
      c.save();
      c.translate(x, y);
      c.rotate(t * (2 + i % 3) + i);
      c.drawOval(Rect.fromCenter(center: Offset.zero, width: 1.8 * u, height: 0.8 * u), fill(colours[i % colours.length]));
      c.restore();
    }
  }

  /// Fireflies over the fields, blinking.
  void _fireflies() {
    for (var i = 0; i < 14; i++) {
      final x = ((i * 59) % 97) / 97 * w + math.sin(t * 0.7 + i) * 4 * u;
      final y = ySide - 6 * u - ((i * 17) % 13) * 1.4 * u + math.cos(t * 0.9 + i * 2) * 2 * u;
      final on = math.max(0.0, math.sin(t * 2.5 + i * 1.3));
      if (on <= 0.05) continue;
      _glow(Offset(x, y), 2.4 * u, const Color(0xFFD9F99D), 0.7 * on);
      c.drawCircle(Offset(x, y), 0.35 * u, fill(const Color(0xFFF7FEE7).withValues(alpha: on)));
    }
  }

  /// A rainbow behind the clouds, after the rain.
  void _rainbow() {
    const bands = [Color(0xFFEF4444), Color(0xFFF97316), Color(0xFFFACC15), Color(0xFF22C55E), Color(0xFF3B82F6), Color(0xFF6366F1), Color(0xFFA855F7)];
    final centre = Offset(w * 0.32, ySide + 6 * u);
    for (var i = 0; i < bands.length; i++) {
      final r = (52 - i * 1.6) * u;
      c.drawArc(Rect.fromCircle(center: centre, radius: r), math.pi, math.pi, false, stroke(bands[i].withValues(alpha: 0.42), 1.7 * u));
    }
  }

  // ── Backdrop ──

  void _sky() {
    final rect = Rect.fromLTWH(0, 0, w, ySide);
    c.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: switch (look.weather) {
            StoryWeather.sunny => const [Color(0xFF5FA8F5), Color(0xFF9CCBFB), Color(0xFFFDE6C4)],
            StoryWeather.morning => const [Color(0xFF7DBBEF), Color(0xFFCBE5F6), Color(0xFFFFE9C2)],
            StoryWeather.rain => const [Color(0xFF4F5D70), Color(0xFF7A8798), Color(0xFFA7B1BD)],
            StoryWeather.sunset => const [Color(0xFF5B6BB5), Color(0xFFEE8A8A), Color(0xFFFFB86B)],
            StoryWeather.windy => const [Color(0xFF6AA6E0), Color(0xFFA9CBEA), Color(0xFFE8EEF2)],
            StoryWeather.fog => const [Color(0xFFB8C4D0), Color(0xFFD5DCE3), Color(0xFFE6EAEE)],
            StoryWeather.night => const [Color(0xFF0B1433), Color(0xFF1A2A5C), Color(0xFF2D3F73)],
            StoryWeather.rainbow => const [Color(0xFF4FA3F0), Color(0xFF9AD0F8), Color(0xFFE9F5FF)],
            StoryWeather.dusk => const [Color(0xFF1E2A5A), Color(0xFF6D4C8E), Color(0xFFE59A8C)],
          },
          stops: const [0, 0.55, 1],
        ).createShader(rect),
    );
  }

  void _sun() {
    if (rain || night || look.weather == StoryWeather.dusk) return;
    if (look.weather == StoryWeather.sunset) {
      // A big low sun going down behind the trees.
      final centre = Offset(w * 0.78, ySide - 9 * u);
      _glow(centre, 34 * u, const Color(0xFFFFB25B), 0.7);
      c.drawCircle(centre, 10 * u, fill(const Color(0xFFFF8A3D)));
      return;
    }
    if (look.weather == StoryWeather.fog) {
      // A pale disc through the mist.
      c.drawCircle(Offset(w * 0.7, ySide - 30 * u), 7 * u, fill(Colors.white.withValues(alpha: 0.75)));
      return;
    }
    // The morning sun is low, still coming up over the trees.
    final centre = look.weather == StoryWeather.morning ? Offset(w * 0.22, ySide - 13 * u) : Offset(w * 0.12, ySide - 16 * u);
    final glow = 1 + 0.06 * math.sin(t * math.pi / 3);
    c.drawCircle(
      centre,
      22 * u * glow,
      Paint()..shader = RadialGradient(colors: [const Color(0xFFFFE7A3).withValues(alpha: 0.75), const Color(0x00FFE7A3)]).createShader(Rect.fromCircle(center: centre, radius: 22 * u * glow)),
    );
    c.drawCircle(centre, 8 * u, fill(const Color(0xFFFFD166)));
  }

  void _clouds() {
    final clouds = rain
        ? const [(54.0, 1.5, 0.9, 0.05), (46.0, 1.3, 0.7, 0.40), (58.0, 1.2, 0.8, 0.70), (40.0, 1.1, 1.0, 0.22), (50.0, 1.4, 0.6, 0.88)]
        : const [(50.0, 1.0, 1.6, 0.10), (38.0, 0.75, 1.1, 0.55), (56.0, 0.6, 0.8, 0.80), (32.0, 0.9, 1.3, 0.30)];
    final span = w + 70 * u;
    final pace = windy ? 5.0 : 1.0;
    for (final (y, size, speed, offset) in clouds) {
      final x = (offset * span + t * speed * pace * u) % span - 35 * u;
      _cloud(Offset(x, math.max(6 * u, ySide - y * u)), size * u);
    }
  }

  void _cloud(Offset at, double s) {
    final p = fill(switch (look.weather) {
      StoryWeather.rain => const Color(0xFF8B96A6),
      StoryWeather.night => const Color(0xFF34406B),
      StoryWeather.dusk => const Color(0xFFB28DB5),
      StoryWeather.sunset => const Color(0xFFFFD2B3),
      StoryWeather.fog => const Color(0xFFEEF1F4),
      _ => Colors.white.withValues(alpha: 0.92),
    });
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(at.dx - 14 * s, at.dy - 3 * s, 28 * s, 7 * s), Radius.circular(4 * s)), p);
    c.drawCircle(at.translate(-6 * s, -3 * s), 6 * s, p);
    c.drawCircle(at.translate(2 * s, -6 * s), 8 * s, p);
    c.drawCircle(at.translate(9 * s, -2 * s), 5 * s, p);
  }

  void _city() {
    const farH = [24, 32, 20, 36, 27, 22, 33, 25, 30, 21, 35, 26];
    const farW = [12, 9, 14, 10, 13, 11, 9, 15, 10, 12, 11, 13];
    var x = -4 * u;
    var i = 0;
    while (x < w) {
      final bw = farW[i % farW.length] * u, bh = farH[i % farH.length] * u;
      c.drawRect(Rect.fromLTWH(x, ySide - bh, bw, bh), fill(const Color(0xFFBCD2EE)));
      x += bw + 2 * u;
      i++;
    }
    const nearH = [15, 22, 18, 25, 14, 20, 24, 17];
    const nearW = [14, 11, 16, 12, 13, 15, 11, 14];
    x = 3 * u;
    i = 0;
    final window = fill(Colors.white.withValues(alpha: 0.45));
    while (x < w) {
      final bw = nearW[i % nearW.length] * u, bh = nearH[i % nearH.length] * u;
      c.drawRect(Rect.fromLTWH(x, ySide - bh, bw, bh), fill(const Color(0xFF9DB9E3)));
      for (var wy = ySide - bh + 2.5 * u; wy < ySide - 3 * u; wy += 4 * u) {
        for (var wx = x + 2 * u; wx < x + bw - 2.5 * u; wx += 4 * u) {
          final pane = Rect.fromLTWH(wx, wy, 1.8 * u, 2 * u);
          c.drawRect(pane, window);
          _windows.add(pane);
        }
      }
      x += bw + 6 * u;
      i++;
    }
  }

  void _street() {
    if (look.village) {
      _earthRoad();
      return;
    }
    // Pavement, with its tiles and the kerb.
    c.drawRect(Rect.fromLTWH(0, ySide, w, yRoad - ySide), fill(const Color(0xFFDCD6CC)));
    final tile = stroke(const Color(0xFFCFC8BC), 0.3 * u);
    for (var x = 0.0; x < w; x += 8 * u) {
      c.drawLine(Offset(x, ySide), Offset(x - 2 * u, yRoad), tile);
    }
    c.drawRect(Rect.fromLTWH(0, yRoad - 1.2 * u, w, 1.2 * u), fill(const Color(0xFFB8B0A3)));
    // The road, with the lane marks.
    c.drawRect(Rect.fromLTWH(0, yRoad, w, yRoadEnd - yRoad), fill(rain ? const Color(0xFF3A424E) : const Color(0xFF4B5563)));
    if (rain) {
      // Shine on the wet road.
      final shine = fill(Colors.white.withValues(alpha: 0.12));
      for (var x = 4 * u; x < w; x += 19 * u) {
        c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, yRoad + 2.5 * u, 10 * u, 0.7 * u), Radius.circular(0.4 * u)), shine);
        c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x + 7 * u, yRoad + 10.5 * u, 7 * u, 0.6 * u), Radius.circular(0.3 * u)), shine);
      }
    }
    c.drawRect(Rect.fromLTWH(0, yRoad, w, 0.8 * u), fill(const Color(0xFF3F4752)));
    final lane = fill(Colors.white.withValues(alpha: 0.8));
    final laneY = (yRoad + yRoadEnd) / 2 - 0.4 * u;
    for (var x = 0.0; x < w; x += 14 * u) {
      c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, laneY, 8 * u, 0.8 * u), Radius.circular(0.4 * u)), lane);
    }
    c.drawRect(Rect.fromLTWH(0, yRoadEnd, w, h - yRoadEnd), fill(const Color(0xFF86C66F)));
  }

  /// A pharmacy on the left and a mobile shop on the right of the grocer.
  void _neighbours() {
    // Pharmacy.
    var left = shopX - 50 * u;
    c.drawRect(Rect.fromLTWH(left, ySide - 30 * u, 24 * u, 30 * u), fill(const Color(0xFFF1F5F9)));
    c.drawRect(Rect.fromLTWH(left, ySide - 30 * u, 24 * u, 6 * u), fill(const Color(0xFF0F9D58)));
    final cross = fill(Colors.white);
    c.drawRect(Rect.fromLTWH(left + 2.2 * u, ySide - 28.6 * u, 1.2 * u, 3.4 * u), cross);
    c.drawRect(Rect.fromLTWH(left + 1.1 * u, ySide - 27.5 * u, 3.4 * u, 1.2 * u), cross);
    _text('PHARMACY', Offset(left + 14 * u, ySide - 27 * u), 2.4 * u, Colors.white, bold: true);
    c.drawRect(Rect.fromLTWH(left + 3 * u, ySide - 20 * u, 18 * u, 20 * u), fill(const Color(0xFFBFD7EA)));
    for (var y = ySide - 16 * u; y < ySide; y += 4 * u) {
      c.drawLine(Offset(left + 3 * u, y), Offset(left + 21 * u, y), stroke(const Color(0xFF9DB8CF), 0.3 * u));
    }
    // Mobile shop.
    left = shopX + 27 * u;
    c.drawRect(Rect.fromLTWH(left, ySide - 26 * u, 24 * u, 26 * u), fill(const Color(0xFFFFF7D6)));
    c.drawRect(Rect.fromLTWH(left, ySide - 26 * u, 24 * u, 6 * u), fill(const Color(0xFF7C3AED)));
    _text('MOBILE', Offset(left + 12 * u, ySide - 23 * u), 2.6 * u, Colors.white, bold: true);
    c.drawRect(Rect.fromLTWH(left + 3 * u, ySide - 17 * u, 18 * u, 17 * u), fill(const Color(0xFFD9D2F5)));
    for (var i = 0; i < 4; i++) {
      c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(left + 4.5 * u + i * 4.2 * u, ySide - 13 * u, 2.6 * u, 4.4 * u), Radius.circular(0.5 * u)), fill(_navy));
    }
  }

  void _tree(double x, double s) {
    final base = Offset(x, ySide + 2 * u);
    final lean = math.sin(t * (windy ? 2.2 : 1.5) + x) * (windy ? 1.2 : 0.5) * u * s * _breeze;
    final flutter = math.sin(t * 4.3 + x * 0.7) * 0.25 * u * s * _breeze;
    c.drawRect(Rect.fromLTWH(base.dx - 0.9 * u * s, base.dy - 10 * u * s, 1.8 * u * s, 10 * u * s), fill(const Color(0xFF8B5E3C)));
    c.drawCircle(base.translate(lean, -15 * u * s), 7 * u * s, fill(const Color(0xFF3FA34D)));
    c.drawCircle(base.translate(-4 * u * s + lean * 0.7 - flutter, -12 * u * s), 5 * u * s, fill(const Color(0xFF37913F)));
    c.drawCircle(base.translate(4 * u * s + lean * 0.7 + flutter, -12.5 * u * s), 5 * u * s, fill(const Color(0xFF4CB35A)));
  }

  // ── The village ──

  /// Paddy fields to a line of trees, with a far hut; morning mist low over the fields.
  void _countryside() {
    final horizon = ySide - 15 * u;
    final field = Rect.fromLTWH(0, horizon, w, ySide - horizon);
    c.drawRect(
      field,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFA9D16A), Color(0xFF7DB548)],
        ).createShader(field),
    );
    // Rows of rice plants.
    final row = stroke(const Color(0xFF6FA640), 0.35 * u);
    for (var y = horizon + 2 * u; y < ySide; y += 2.4 * u) {
      for (var x = (y * 0.7) % (3 * u); x < w; x += 3 * u) {
        c.drawLine(Offset(x, y), Offset(x + 0.6 * u, y - 1.2 * u), row);
        c.drawLine(Offset(x, y), Offset(x - 0.5 * u, y - 1.0 * u), row);
      }
    }
    // A far hut.
    final hx = w * 0.3;
    c.drawRect(Rect.fromLTWH(hx, horizon - 4.5 * u, 9 * u, 4.5 * u), fill(const Color(0xFFD9B98C)));
    c.drawPath(Path()
      ..moveTo(hx - 1.5 * u, horizon - 4.2 * u)
      ..lineTo(hx + 4.5 * u, horizon - 8 * u)
      ..lineTo(hx + 10.5 * u, horizon - 4.2 * u)
      ..close(), fill(const Color(0xFF8C96A1)));
    c.drawRect(Rect.fromLTWH(hx + 3.6 * u, horizon - 3 * u, 1.8 * u, 3 * u), fill(const Color(0xFF7A5434)));
    // The tree line along the horizon, with a few palms standing up out of it.
    var x = -3 * u;
    var i = 0;
    const sizes = [3.4, 4.6, 3.0, 5.2, 3.8, 4.2, 2.8, 4.9];
    while (x < w + 4 * u) {
      if (x > hx - 6 * u && x < hx + 14 * u) {
        x += 3 * u;
        continue;
      }
      final r = sizes[i % sizes.length] * u;
      c.drawCircle(Offset(x, horizon - r * 0.55), r, fill(i.isEven ? const Color(0xFF4F9442) : const Color(0xFF5CA34B)));
      if (i % 5 == 2) {
        final top = Offset(x + 1 * u, horizon - 14 * u);
        c.drawLine(Offset(x, horizon - 2 * u), top, stroke(const Color(0xFF5B4A33), 0.6 * u));
        for (var k = 0; k < 5; k++) {
          final a = math.pi * (1.1 + k * 0.2);
          c.drawLine(top, top + Offset(math.cos(a), math.sin(a) * 0.6 + 0.35) * 4.5 * u, stroke(const Color(0xFF3F7F36), 0.6 * u));
        }
      }
      x += r * 1.3;
      i++;
    }
    if (look.weather == StoryWeather.morning) {
      final mist = Rect.fromLTWH(0, horizon - 6 * u, w, 10 * u);
      c.drawRect(
        mist,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.white.withValues(alpha: 0), Colors.white.withValues(alpha: 0.55), Colors.white.withValues(alpha: 0)],
          ).createShader(mist),
      );
    }
  }

  /// A packed earth bank in front of the shop and a dirt road with wheel tracks.
  void _earthRoad() {
    c.drawRect(Rect.fromLTWH(0, ySide, w, yRoad - ySide), fill(const Color(0xFFCDAE7E)));
    final grass = stroke(const Color(0xFF6AA84F), 0.4 * u);
    for (var x = 1.0 * u; x < w; x += 5.5 * u) {
      final y = ySide + 0.6 * u;
      c.drawLine(Offset(x, y), Offset(x - 0.6 * u, y - 1.6 * u), grass);
      c.drawLine(Offset(x, y), Offset(x + 0.2 * u, y - 2.0 * u), grass);
      c.drawLine(Offset(x, y), Offset(x + 0.9 * u, y - 1.4 * u), grass);
    }
    c.drawRect(Rect.fromLTWH(0, yRoad, w, yRoadEnd - yRoad), fill(const Color(0xFFC4925C)));
    c.drawRect(Rect.fromLTWH(0, yRoad, w, 0.8 * u), fill(const Color(0xFFAE7D49)));
    final track = stroke(const Color(0xFFAB7944), 0.7 * u);
    for (final y in [yRoad + 4.5 * u, yRoad + 10.5 * u]) {
      c.drawLine(Offset(0, y), Offset(w, y), track);
    }
    final pebble = fill(const Color(0xFFA27346));
    for (var i = 0; i < 24; i++) {
      final px = ((i * 37) % 101) / 101 * w;
      final py = yRoad + 1.5 * u + ((i * 13) % 11) * 1.1 * u;
      c.drawOval(Rect.fromCenter(center: Offset(px, py), width: 1.0 * u, height: 0.6 * u), pebble);
    }
    if (look.weather == StoryWeather.rainbow) {
      for (var i = 0; i < 5; i++) {
        final centre = Offset(((i * 61) % 97) / 97 * w, yRoad + (3 + (i * 5) % 9) * u);
        final r = Rect.fromCenter(center: centre, width: (7 + i % 3 * 2) * u, height: 1.8 * u);
        c.drawOval(r, fill(const Color(0xFF9CC3E6)));
        c.drawOval(Rect.fromCenter(center: centre.translate(-1 * u, -0.2 * u), width: r.width * 0.5, height: 0.5 * u), fill(Colors.white.withValues(alpha: 0.6)));
      }
    }
    c.drawRect(Rect.fromLTWH(0, yRoadEnd, w, h - yRoadEnd), fill(const Color(0xFF7DBE5E)));
  }

  /// A mud house with a tin roof on the left of the shop, a haystack on the right.
  void _hamlet() {
    // House.
    final left = shopX - 52 * u;
    final wallTop = ySide - 17 * u;
    c.drawRect(Rect.fromLTWH(left, wallTop, 24 * u, 17 * u), fill(const Color(0xFFD8B78A)));
    c.drawRect(Rect.fromLTWH(left, ySide - 2 * u, 24 * u, 2 * u), fill(const Color(0xFFB99467)));
    c.drawRect(Rect.fromLTWH(left + 3 * u, ySide - 11 * u, 5.5 * u, 11 * u), fill(const Color(0xFF7A5434)));
    c.drawRect(Rect.fromLTWH(left + 13 * u, ySide - 12 * u, 7 * u, 5 * u), fill(const Color(0xFF5B4330)));
    for (var x = left + 14.2 * u; x < left + 20 * u; x += 1.4 * u) {
      c.drawLine(Offset(x, ySide - 12 * u), Offset(x, ySide - 7 * u), stroke(const Color(0xFFC9A46A), 0.35 * u));
    }
    _tin(Path()
      ..moveTo(left - 3 * u, wallTop + 1 * u)
      ..lineTo(left + 12 * u, wallTop - 8 * u)
      ..lineTo(left + 27 * u, wallTop + 1 * u)
      ..close(), left - 3 * u, left + 27 * u, wallTop - 8 * u, wallTop + 1 * u);
    // Haystack on a pole.
    final hx = shopX + 39 * u;
    c.drawLine(Offset(hx, ySide - 22 * u), Offset(hx, ySide), stroke(const Color(0xFF7A5434), 0.7 * u));
    final stack = Path()
      ..moveTo(hx - 8 * u, ySide)
      ..quadraticBezierTo(hx - 9 * u, ySide - 14 * u, hx, ySide - 19 * u)
      ..quadraticBezierTo(hx + 9 * u, ySide - 14 * u, hx + 8 * u, ySide)
      ..close();
    c.drawPath(stack, fill(const Color(0xFFDDB54E)));
    final straw = stroke(const Color(0xFFC49A35), 0.3 * u);
    for (var k = -3; k <= 3; k++) {
      c.drawLine(Offset(hx + k * 1.6 * u, ySide - 15 * u + k.abs() * 1.5 * u), Offset(hx + k * 2.2 * u, ySide - 1 * u), straw);
    }
  }

  /// A sheet of corrugated tin filling [shape], ridged across [x0]–[x1].
  void _tin(Path shape, double x0, double x1, double y0, double y1) {
    c.drawPath(shape, fill(const Color(0xFF9BA4AE)));
    c.save();
    c.clipPath(shape);
    final ridge = stroke(const Color(0xFF7F8994), 0.3 * u);
    for (var x = x0; x < x1; x += 1.6 * u) {
      c.drawLine(Offset(x, y0), Offset(x, y1), ridge);
    }
    c.drawRect(Rect.fromLTWH(x0, y1 - 0.8 * u, x1 - x0, 0.8 * u), fill(const Color(0xFF6E7781)));
    c.restore();
  }

  // ── Plants ──

  void _plant(StoryTree kind, double x, double s) {
    switch (kind) {
      case StoryTree.round:
        _tree(x, s);
      case StoryTree.coconut:
        _coconut(x, s);
      case StoryTree.banana:
        _banana(x, s);
      case StoryTree.mango:
        _mango(x, s);
      case StoryTree.bamboo:
        _bamboo(x, s);
      case StoryTree.krishnochura:
        _krishnochura(x, s);
      case StoryTree.datePalm:
        _datePalm(x, s);
      case StoryTree.lamp:
        _lamp(x, s);
    }
  }

  /// A big mango tree: a thick trunk, a dark dense crown, a few mangoes.
  void _mango(double x, double s) {
    final base = Offset(x, ySide + 2 * u);
    final lean = math.sin(t * 1.1 + x) * 0.4 * u * s * gust;
    c.drawPath(
      Path()
        ..moveTo(base.dx - 1.6 * u * s, base.dy)
        ..lineTo(base.dx - 1.0 * u * s, base.dy - 13 * u * s)
        ..lineTo(base.dx + 1.0 * u * s, base.dy - 13 * u * s)
        ..lineTo(base.dx + 1.6 * u * s, base.dy)
        ..close(),
      fill(const Color(0xFF6D4C33)),
    );
    final crown = base.translate(lean, -20 * u * s);
    for (final (o, r, colour) in [
      (const Offset(-6, 3), 6.5, Color(0xFF2E7D32)),
      (const Offset(6, 3), 6.5, Color(0xFF2E7D32)),
      (const Offset(0, -2), 8.5, Color(0xFF388E3C)),
      (const Offset(-4, -5), 5.5, Color(0xFF43A047)),
      (const Offset(5, -4), 5.0, Color(0xFF43A047)),
    ]) {
      c.drawCircle(crown + o * u * s, r * u * s, fill(colour));
    }
    for (final o in [const Offset(-5, 5), const Offset(3, 6), const Offset(7, 2)]) {
      c.drawOval(Rect.fromCenter(center: crown + o * u * s, width: 1.3 * u * s, height: 1.8 * u * s), fill(const Color(0xFFC0CA33)));
    }
  }

  /// A clump of bamboo, swaying.
  void _bamboo(double x, double s) {
    final base = Offset(x, ySide + 2 * u);
    for (var k = 0; k < 5; k++) {
      final foot = base.translate((k - 2) * 1.6 * u * s, 0);
      final height = (30 + (k * 7) % 9) * u * s;
      final bend = (math.sin(t * 1.3 + k + x) * 1.2 * gust + (k - 2) * 1.5) * u * s;
      final tip = foot.translate(bend, -height);
      final stalk = Path()
        ..moveTo(foot.dx, foot.dy)
        ..quadraticBezierTo(foot.dx, foot.dy - height * 0.6, tip.dx, tip.dy);
      c.drawPath(stalk, stroke(k.isEven ? const Color(0xFF9CB84A) : const Color(0xFF86A33B), 0.9 * u * s));
      for (var j = 1; j < 6; j++) {
        final y = foot.dy - height * j / 6;
        final xAt = foot.dx + bend * math.pow(j / 6, 2);
        c.drawLine(Offset(xAt - 0.6 * u * s, y), Offset(xAt + 0.6 * u * s, y), stroke(const Color(0xFF6B8430), 0.3 * u * s));
        if (j >= 3) {
          for (final side in [-1.0, 1.0]) {
            c.save();
            c.translate(xAt, y);
            c.rotate(side * (0.9 + 0.1 * math.sin(t * 2 + j)) + bend / (20 * u * s));
            c.drawOval(Rect.fromLTWH(0, -0.5 * u * s, side * 4 * u * s, 1.0 * u * s), fill(const Color(0xFF6FA83C)));
            c.restore();
          }
        }
      }
    }
  }

  /// A krishnochura in flower: a spreading crown of flame red.
  void _krishnochura(double x, double s) {
    final base = Offset(x, ySide + 2 * u);
    final lean = math.sin(t * 1.2 + x) * 0.5 * u * s * gust;
    final fork = base.translate(0, -10 * u * s);
    c.drawLine(base, fork, stroke(const Color(0xFF6D4C33), 1.8 * u * s));
    c.drawLine(fork, fork.translate(-5 * u * s + lean, -5 * u * s), stroke(const Color(0xFF6D4C33), 1.0 * u * s));
    c.drawLine(fork, fork.translate(5 * u * s + lean, -5 * u * s), stroke(const Color(0xFF6D4C33), 1.0 * u * s));
    final crown = fork.translate(lean, -7 * u * s);
    for (final (o, r, colour) in [
      (const Offset(-8, 1), 4.6, Color(0xFF4E8F3E)),
      (const Offset(8, 1), 4.6, Color(0xFF4E8F3E)),
      (const Offset(-5, -1), 5.0, Color(0xFFE5483B)),
      (const Offset(5, -1), 5.0, Color(0xFFE5483B)),
      (const Offset(0, -3), 5.6, Color(0xFFF26B3A)),
      (const Offset(-9, 2), 3.0, Color(0xFFF26B3A)),
      (const Offset(9, 2), 3.0, Color(0xFFE5483B)),
    ]) {
      c.drawOval(Rect.fromCenter(center: crown + o * u * s, width: r * 2.4 * u * s, height: r * 1.5 * u * s), fill(colour));
    }
  }

  /// A date palm with its trunk notched for the sap, and a pot hung up to catch it.
  void _datePalm(double x, double s) {
    final base = Offset(x, ySide + 2 * u);
    final top = base.translate(0, -26 * u * s);
    c.drawLine(base, top, stroke(const Color(0xFF7A5A3A), 2.0 * u * s));
    for (var y = base.dy - 2 * u * s; y > top.dy + 2 * u * s; y -= 1.6 * u * s) {
      c.drawLine(Offset(base.dx - 1 * u * s, y), Offset(base.dx + 1 * u * s, y - 0.6 * u * s), stroke(const Color(0xFF5E4329), 0.35 * u * s));
    }
    final sway = math.sin(t * 1.1 + x) * 0.05 * gust;
    for (var k = 0; k < 9; k++) {
      final a = math.pi * (0.95 + k / 8 * 1.1) + sway;
      final tip = top + Offset(math.cos(a), math.sin(a) * 0.7) * 9 * u * s;
      c.drawLine(top, tip, stroke(const Color(0xFF55803A), 0.8 * u * s));
      for (var j = 1; j < 4; j++) {
        final p = Offset.lerp(top, tip, j / 4)!;
        c.drawLine(p, p + Offset(math.cos(a + 0.6), math.sin(a + 0.6)) * 1.6 * u * s, stroke(const Color(0xFF6B9A47), 0.3 * u * s));
      }
    }
    // The clay pot under the crown.
    final pot = top.translate(1.6 * u * s, 3 * u * s);
    c.drawOval(Rect.fromCenter(center: pot, width: 2.8 * u * s, height: 2.6 * u * s), fill(const Color(0xFFB45F3C)));
    c.drawRect(Rect.fromCenter(center: pot.translate(0, -1.3 * u * s), width: 1.4 * u * s, height: 0.6 * u * s), fill(const Color(0xFF8E4A2E)));
  }

  /// A street lamp; its light shows in the evening and at night.
  void _lamp(double x, double s) {
    final base = Offset(x, ySide + 2 * u);
    final top = base.translate(0, -30 * u * s);
    c.drawLine(base, top, stroke(const Color(0xFF475569), 0.9 * u * s));
    c.drawRect(Rect.fromCenter(center: base.translate(0, -1 * u * s), width: 2.4 * u * s, height: 2 * u * s), fill(const Color(0xFF334155)));
    final arm = top.translate(4 * u * s, 0);
    c.drawLine(top, arm, stroke(const Color(0xFF475569), 0.7 * u * s));
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: arm.translate(0, 0.6 * u * s), width: 4 * u * s, height: 1.4 * u * s), Radius.circular(0.7 * u * s)), fill(const Color(0xFF334155)));
    _lamps.add(arm.translate(0, 1.6 * u * s));
  }

  /// A coconut palm, its fronds stirring in the breeze.
  void _coconut(double x, double s) {
    final base = Offset(x, ySide + 2 * u);
    final top = base.translate(3 * u * s, -31 * u * s);
    final trunk = Path()
      ..moveTo(base.dx, base.dy)
      ..quadraticBezierTo(base.dx - 2.5 * u * s, base.dy - 16 * u * s, top.dx, top.dy);
    c.drawPath(trunk, stroke(const Color(0xFF8B6A43), 2.0 * u * s));
    for (var k = 1; k < 9; k++) {
      final y = base.dy - k * 3.4 * u * s;
      final dx = -2.5 * u * s * math.sin(math.pi * k / 9) * 0.8 + 3 * u * s * k / 9;
      c.drawLine(Offset(base.dx + dx - 0.9 * u * s, y), Offset(base.dx + dx + 0.9 * u * s, y - 0.3 * u * s), stroke(const Color(0xFF6E5233), 0.3 * u * s));
    }
    final sway = math.sin(t * 1.4 + x) * 0.06 * gust;
    for (var k = 0; k < 7; k++) {
      final a = math.pi * (1.0 + k / 6) + sway;
      final tip = top + Offset(math.cos(a) * 12 * u * s, math.sin(a) * 5 * u * s + 5 * u * s);
      final mid = top + Offset(math.cos(a) * 7 * u * s, math.sin(a) * 6 * u * s - 1 * u * s);
      final frond = Path()
        ..moveTo(top.dx, top.dy)
        ..quadraticBezierTo(mid.dx, mid.dy, tip.dx, tip.dy);
      c.drawPath(frond, stroke(const Color(0xFF2F8A3A), 1.5 * u * s));
      c.drawPath(frond, stroke(const Color(0xFF4CAF50), 0.5 * u * s));
    }
    for (final o in [const Offset(-1, 1.2), const Offset(1, 1.4), const Offset(0, 2.2)]) {
      c.drawCircle(top + o * u * s, 1.1 * u * s, fill(const Color(0xFF6B4F2A)));
    }
  }

  /// A banana plant with broad leaves and a bunch.
  void _banana(double x, double s) {
    final base = Offset(x, ySide + 2 * u);
    final top = base.translate(0, -13 * u * s);
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(base.dx - 1.4 * u * s, top.dy, base.dx + 1.4 * u * s, base.dy), Radius.circular(0.8 * u * s)), fill(const Color(0xFF8FA34B)));
    c.drawLine(Offset(base.dx - 0.4 * u * s, top.dy + 2 * u * s), Offset(base.dx - 0.4 * u * s, base.dy), stroke(const Color(0xFF7B8E3E), 0.3 * u * s));
    final sway = math.sin(t * 1.2 + x) * 0.05 * gust;
    for (final (angle, colour) in [(-2.55, const Color(0xFF3E9B45)), (-0.6, const Color(0xFF3E9B45)), (-2.05, const Color(0xFF4CAF50)), (-1.1, const Color(0xFF4CAF50)), (-1.6, const Color(0xFF5BBE5F))]) {
      c.save();
      c.translate(top.dx, top.dy);
      c.rotate(angle + sway);
      final leaf = Rect.fromLTWH(0, -2 * u * s, 13 * u * s, 4 * u * s);
      c.drawOval(leaf, fill(colour));
      c.drawLine(Offset(0.5 * u * s, 0), Offset(12.5 * u * s, 0), stroke(const Color(0xFFB7DD8C), 0.3 * u * s));
      c.restore();
    }
    // The bunch, hanging under the leaves.
    final bunch = top.translate(2.2 * u * s, 2.5 * u * s);
    c.drawLine(top.translate(0.8 * u * s, 0), bunch, stroke(const Color(0xFF7B8E3E), 0.4 * u * s));
    for (var k = 0; k < 4; k++) {
      c.drawOval(Rect.fromCenter(center: bunch.translate((k.isEven ? -0.6 : 0.6) * u * s, k * 1.0 * u * s), width: 2.2 * u * s, height: 1.2 * u * s), fill(const Color(0xFFB5C94A)));
    }
  }

  // ── Weather ──

  /// Rain falling over everything, splashing on the road.
  void _rain() {
    final drop = stroke(Colors.white.withValues(alpha: 0.5), 0.3 * u);
    final span = h + 10 * u;
    final count = (w / u * 0.7).round().clamp(40, 160);
    for (var i = 0; i < count; i++) {
      final x0 = ((i * 73) % 97) / 97 * (w + 12 * u);
      final speed = 55.0 + (i * 29) % 30;
      final y = ((i * 41) % 89) / 89 * span + t * speed * u;
      final yy = y % span - 5 * u;
      final x = x0 - (yy / span) * 8 * u;
      c.drawLine(Offset(x, yy), Offset(x - 1.0 * u, yy + 4 * u), drop);
    }
    for (var i = 0; i < 12; i++) {
      final phase = (t * 1.3 + i * 0.37) % 1;
      final x = ((i * 53) % 97) / 97 * w;
      final y = yRoad + 2 * u + ((i * 31) % 11) * 1.0 * u;
      c.drawOval(
        Rect.fromCenter(center: Offset(x, y), width: 1 * u + 3 * u * phase, height: 0.3 * u + 0.8 * u * phase),
        stroke(Colors.white.withValues(alpha: (1 - phase) * 0.6), 0.25 * u),
      );
    }
  }

  // ── The grocer ──

  double get _shopTop => ySide - 38 * u;
  double get _counterTop => ySide - 11 * u;

  void _shop() {
    final left = shopX - 23 * u, top = _shopTop;
    final village = look.village;
    // Wall and roof: painted plaster in town, wooden planks under tin in the village.
    c.drawRect(Rect.fromLTWH(left, top + 6 * u, 46 * u, 32 * u), fill(village ? const Color(0xFFD2A574) : const Color(0xFFFFF1DC)));
    if (village) {
      for (var x = left + 4 * u; x < left + 46 * u; x += 4.2 * u) {
        c.drawLine(Offset(x, top + 7 * u), Offset(x, top + 38 * u), stroke(const Color(0xFFB4875A), 0.3 * u));
      }
    }
    c.drawRect(Rect.fromLTWH(left + 43 * u, top + 6 * u, 3 * u, 32 * u), fill(village ? const Color(0xFFBE915F) : const Color(0xFFF2DDBF)));
    if (village) {
      _tin(Path()
        ..moveTo(left - 4 * u, top + 8 * u)
        ..lineTo(left + 50 * u, top + 8 * u)
        ..lineTo(left + 47 * u, top + 2 * u)
        ..lineTo(left - 1 * u, top + 2 * u)
        ..close(), left - 4 * u, left + 50 * u, top + 2 * u, top + 8 * u);
    } else {
      c.drawRect(Rect.fromLTWH(left - 2 * u, top + 4 * u, 50 * u, 3 * u), fill(const Color(0xFF8D6E63)));
    }
    // Inside: the back wall and the shelves of goods.
    final inside = Rect.fromLTWH(left + 3 * u, top + 15 * u, 40 * u, 23 * u);
    c.drawRect(inside, fill(const Color(0xFFFFE2B8)));
    const goods = [Color(0xFFE11D48), Color(0xFF2563EB), Color(0xFFF59E0B), Color(0xFF16A34A), Color(0xFF7C3AED), Color(0xFF0EA5E9), Color(0xFFF97316)];
    var k = 0;
    for (var row = 0; row < 2; row++) {
      final shelfY = inside.top + 7 * u + row * 6 * u;
      c.drawRect(Rect.fromLTWH(inside.left, shelfY, inside.width, 0.8 * u), fill(const Color(0xFF9C6B4E)));
      for (var x = inside.left + 1 * u; x < inside.right - 3 * u; x += 3.4 * u) {
        final tall = (k % 3 == 0) ? 4.2 * u : 3.2 * u;
        c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, shelfY - tall, 2.6 * u, tall), Radius.circular(0.4 * u)), fill(goods[k % goods.length]));
        k++;
      }
    }
    _shopkeeper();
    // The counter in front, with jars on it.
    final counter = Rect.fromLTWH(left + 2 * u, _counterTop, 42 * u, 11 * u);
    c.drawRect(counter, fill(const Color(0xFFA0674B)));
    c.drawRect(Rect.fromLTWH(counter.left - 1 * u, counter.top, counter.width + 2 * u, 1.6 * u), fill(const Color(0xFFC48A69)));
    for (var x = counter.left + 6 * u; x < counter.right - 2 * u; x += 9 * u) {
      c.drawLine(Offset(x, counter.top + 3 * u), Offset(x, counter.bottom - 1.5 * u), stroke(const Color(0xFF8A573E), 0.4 * u));
    }
    for (var i = 0; i < 3; i++) {
      final jar = Rect.fromLTWH(counter.right - 12 * u + i * 3.4 * u, counter.top - 3.6 * u, 2.8 * u, 3.6 * u);
      c.drawRRect(RRect.fromRectAndRadius(jar, Radius.circular(0.8 * u)), fill(const Color(0xFFDDEFF7)));
      c.drawRect(Rect.fromLTWH(jar.left, jar.top, jar.width, 0.9 * u), fill(goods[(i + 2) % goods.length]));
    }
    final awningTop = top + 8 * u, awningBottom = top + 14 * u;
    if (village) {
      // A tin overhang on two bamboo poles.
      for (final x in [left - 2 * u, left + 47 * u]) {
        c.drawLine(Offset(x, awningBottom), Offset(x, ySide + 1 * u), stroke(const Color(0xFFC9A46A), 1.0 * u));
      }
      _tin(Path()
        ..moveTo(left - 1 * u, awningTop)
        ..lineTo(left + 47 * u, awningTop)
        ..lineTo(left + 49 * u, awningBottom)
        ..lineTo(left - 3 * u, awningBottom)
        ..close(), left - 3 * u, left + 49 * u, awningTop, awningBottom);
    } else {
      // Awning: coloured and white stripes with a scalloped edge.
      const stripes = 9;
      final sw = 48 * u / stripes;
      for (var i = 0; i < stripes; i++) {
        final colour = i.isEven ? look.awning : Colors.white;
        c.drawRect(Rect.fromLTWH(left - 1 * u + i * sw, awningTop, sw, awningBottom - awningTop), fill(colour));
        c.drawCircle(Offset(left - 1 * u + i * sw + sw / 2, awningBottom), sw / 2, fill(colour));
      }
    }
    // Sign board, as wide as the name needs.
    final name = _painter(look.shop, 3.4 * u, Colors.white, bold: true);
    final signW = math.max(36 * u, name.width + 6 * u);
    final sign = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(shopX, top + 0.75 * u), width: signW, height: 7.5 * u), Radius.circular(village ? 0.5 * u : 1.2 * u));
    c.drawRRect(sign.shift(Offset(0, 0.6 * u)), fill(const Color(0x33000000)));
    c.drawRRect(sign, fill(look.sign));
    if (village) c.drawRRect(sign.deflate(0.6 * u), stroke(const Color(0xFFFDE68A), 0.3 * u));
    name.paint(c, Offset(shopX - name.width / 2, top + 0.75 * u - name.height / 2));
  }

  void _shopkeeper() {
    final happy = seg(31.3, 31.7) * (1 - seg(33.6, 34.0));
    final greet = t >= 9.4 && t < 10.6;
    final nod = t >= 10 && t < 17 ? math.sin(t * 5) * 0.4 * u : 0.0;
    _Arm front = (0.9, 1.6), back = (0.7, 1.4);
    if (greet) front = (1.3, 2.9);
    if (happy > 0) {
      front = (lerp(0.9, 2.7, happy), lerp(1.6, 3.0, happy));
      back = (lerp(0.7, 2.6, happy), lerp(1.4, 2.9, happy));
    }
    _person(
      Offset(shopX + 7 * u, ySide + 3 * u + nod),
      26 * u,
      shirt: look.keeper,
      pants: const Color(0xFF64748B),
      right: false,
      front: front,
      back: back,
      tupi: true,
      beard: true,
      smile: happy > 0 || greet || (t >= 13 && t < 17),
    );
  }

  /// Cartons delivered so far, stacked on the pavement by the counter.
  int get _stack => t < 28.0 ? 0 : (t < 31.2 ? 2 : 3);

  void _cartons(int n) {
    for (var i = 0; i < n; i++) {
      final col = i < 2 ? i : 0;
      final row = i < 2 ? 0 : 1;
      _box(Offset(stackX + col * 7.4 * u + (row == 1 ? 3.7 * u : 0), yFeet - row * 5.6 * u), 7 * u, 5.4 * u);
    }
  }

  /// A carton, its bottom centre at [bottom].
  void _box(Offset bottom, double bw, double bh) {
    final r = Rect.fromLTWH(bottom.dx - bw / 2, bottom.dy - bh, bw, bh);
    c.drawRect(r, fill(_carton));
    c.drawRect(Rect.fromLTWH(r.left, r.top, bw, bh * 0.22), fill(_cartonDark));
    c.drawRect(Rect.fromLTWH(r.center.dx - bw * 0.08, r.top, bw * 0.16, bh), fill(const Color(0xFFE4C08E)));
    c.drawRect(r, stroke(_cartonDark, 0.25 * u));
  }

  // ── The SR ──

  /// Where the bike is, and whether the SR is on it.
  (double x, bool ridden) get _bike {
    if (t < 6) return (lerp(-24 * u, parkX, easeOut(seg(0, 6))), true);
    if (t < 19) return (parkX, false);
    if (t < 21.5) return (lerp(parkX, w + 30 * u, easeIn(seg(19, 21.5))), true);
    return (w + 60 * u, false);
  }

  void _bikeNow() {
    final (x, ridden) = _bike;
    if (x > w + 40 * u) return;
    _motorbike(x, ridden);
  }

  void _salesRep() {
    if (t < 6 || t >= 19) return;
    final beside = Offset(parkX + 4 * u, yBike - 1 * u);
    final stand = Offset(standX, yFeet);
    Offset at;
    var right = true;
    var walking = false;
    double walked = 0;
    if (t < 6.6) {
      at = beside;
    } else if (t < 8.2) {
      final x = easeInOut(seg(6.6, 8.2));
      at = Offset.lerp(beside, stand, x)!;
      walking = true;
      walked = (stand - beside).distance * x;
    } else if (t < 17) {
      at = stand;
    } else if (t < 18.6) {
      final x = easeInOut(seg(17, 18.6));
      at = Offset.lerp(stand, beside, x)!;
      right = false;
      walking = true;
      walked = (stand - beside).distance * x;
    } else {
      at = beside;
    }
    _Arm? front, back;
    var phone = false;
    if (t >= 8.3 && t < 9.7) front = (1.25, 2.95); // salam, hand to the forehead
    if (t >= 10 && t < 16.8) {
      front = (0.45, 1.9);
      phone = true;
    }
    _person(
      at,
      26 * u,
      shirt: shirt,
      pants: _navy,
      right: right,
      walking: walking,
      phase: walked / (2.9 * u),
      front: front,
      back: back,
      cap: shirtDark,
      bag: true,
      phone: phone,
      smile: t >= 8.3 && t < 17,
    );
  }

  void _motorbike(double x, bool ridden) {
    final r = 5 * u;
    final rear = Offset(x - 9 * u, yBike - r), front = Offset(x + 9 * u, yBike - r);
    final spin = x / r;
    c.drawOval(Rect.fromCenter(center: Offset(x, yBike), width: 30 * u, height: 2.4 * u), fill(const Color(0x33000000)));
    if (ridden) _rider(x, back: true);
    for (final hub in [rear, front]) {
      _wheel(hub, r, spin);
    }
    // Frame and body.
    c.drawLine(rear, Offset(x - 2 * u, yBike - 9.5 * u), stroke(const Color(0xFF475569), 1.2 * u));
    c.drawLine(Offset(x + 6 * u, yBike - 15.5 * u), front, stroke(const Color(0xFF94A3B8), 1.1 * u));
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x - 4 * u, yBike - 10.5 * u, 8 * u, 5 * u), Radius.circular(1.2 * u)), fill(const Color(0xFF64748B)));
    c.drawLine(Offset(x - 2 * u, yBike - 6 * u), Offset(x - 12 * u, yBike - 7.5 * u), stroke(const Color(0xFFCBD5E1), 1.0 * u));
    final tank = Path()
      ..moveTo(x - 1.5 * u, yBike - 10.5 * u)
      ..quadraticBezierTo(x + 1 * u, yBike - 16 * u, x + 6.5 * u, yBike - 14 * u)
      ..lineTo(x + 6 * u, yBike - 10.5 * u)
      ..close();
    c.drawPath(tank, fill(_brand));
    c.drawPath(
      Path()
        ..moveTo(x - 11 * u, yBike - 11 * u)
        ..lineTo(x - 1 * u, yBike - 11.5 * u)
        ..lineTo(x - 1 * u, yBike - 9.6 * u)
        ..lineTo(x - 10 * u, yBike - 9.4 * u)
        ..close(),
      fill(_navy),
    );
    c.drawArc(Rect.fromCircle(center: rear, radius: r + 1.2 * u), math.pi * 1.05, math.pi * 0.75, false, stroke(_brandDark, 1.0 * u));
    c.drawLine(Offset(x + 6 * u, yBike - 15.5 * u), Offset(x + 3.5 * u, yBike - 17 * u), stroke(const Color(0xFF334155), 0.9 * u));
    c.drawCircle(Offset(x + 8 * u, yBike - 13.2 * u), 1.4 * u, fill(const Color(0xFFFDE68A)));
    c.drawCircle(Offset(x - 11.5 * u, yBike - 10.6 * u), 0.8 * u, fill(const Color(0xFFEF4444)));
    if (ridden) _rider(x, back: false);
  }

  void _wheel(Offset hub, double r, double spin) {
    c.drawCircle(hub, r, fill(const Color(0xFF111827)));
    c.drawCircle(hub, r * 0.66, fill(const Color(0xFF9CA3AF)));
    c.drawCircle(hub, r * 0.56, fill(const Color(0xFF374151)));
    final spoke = stroke(const Color(0xFFD1D5DB), 0.35 * u);
    for (var i = 0; i < 5; i++) {
      final a = spin + i * math.pi * 2 / 5;
      c.drawLine(hub, hub + Offset(math.cos(a), math.sin(a)) * r * 0.56, spoke);
    }
    c.drawCircle(hub, r * 0.16, fill(const Color(0xFFE5E7EB)));
  }

  /// The SR on the bike: the far leg and arm first ([back]), then the body, near leg and arm.
  void _rider(double x, {required bool back}) {
    final hip = Offset(x - 5 * u, yBike - 13 * u);
    final shoulder = Offset(x - 2.2 * u, yBike - 21.5 * u);
    final bar = Offset(x + 3.8 * u, yBike - 16.8 * u);
    if (back) {
      c.drawLine(hip, Offset(x + 1.2 * u, yBike - 12.8 * u), stroke(const Color(0xFF0F172A), 2.6 * u));
      c.drawLine(Offset(x + 1.2 * u, yBike - 12.8 * u), Offset(x + 1.0 * u, yBike - 7.5 * u), stroke(const Color(0xFF0F172A), 2.3 * u));
      c.drawLine(shoulder, Offset(x + 0.8 * u, yBike - 19 * u), stroke(shirtDark, 2.0 * u));
      c.drawLine(Offset(x + 0.8 * u, yBike - 19 * u), bar, stroke(shirtDark, 1.8 * u));
      return;
    }
    // Bag on the back.
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x - 9.6 * u, yBike - 22 * u, 4 * u, 7 * u), Radius.circular(1.2 * u)), fill(_navy));
    // Body leaning forward.
    c.drawLine(hip.translate(0.5 * u, -1 * u), shoulder, stroke(shirt, 6.2 * u));
    // Near leg.
    c.drawLine(hip, Offset(x + 2 * u, yBike - 12.4 * u), stroke(_navy, 2.8 * u));
    c.drawLine(Offset(x + 2 * u, yBike - 12.4 * u), Offset(x + 1.8 * u, yBike - 7 * u), stroke(_navy, 2.5 * u));
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x + 0.6 * u, yBike - 7.2 * u, 3.6 * u, 1.6 * u), Radius.circular(0.7 * u)), fill(const Color(0xFF111827)));
    // Head with the helmet.
    final head = Offset(x - 0.6 * u, yBike - 25.2 * u);
    c.drawRect(Rect.fromLTWH(head.dx - 0.9 * u, head.dy + 1.6 * u, 1.8 * u, 1.6 * u), fill(_skinDark));
    c.drawCircle(head, 2.9 * u, fill(_skin));
    c.drawArc(Rect.fromCircle(center: head.translate(0, -0.3 * u), radius: 3.3 * u), math.pi, math.pi, true, fill(shirtDark));
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(head.dx - 0.4 * u, head.dy - 0.9 * u, 4.2 * u, 1.2 * u), Radius.circular(0.6 * u)), fill(const Color(0xFF0F172A)));
    c.drawCircle(head.translate(1.6 * u, 0.6 * u), 0.35 * u, fill(_hair));
    // Near arm to the handlebar.
    c.drawLine(shoulder, Offset(x + 1 * u, yBike - 19.2 * u), stroke(shirt, 2.1 * u));
    c.drawLine(Offset(x + 1 * u, yBike - 19.2 * u), bar, stroke(_skin, 1.7 * u));
    c.drawCircle(bar, 0.9 * u, fill(_skin));
  }

  // ── The van and the delivery man ──

  double? get _van {
    if (t < 21) return null;
    // In slowly, like the bike, easing to a stop by the shop.
    if (t < 26) return lerp(-28 * u, vanStop, easeOut(seg(21, 26)));
    if (t < 35.4) return vanStop;
    // Off again once the delivery man is back in.
    if (t < 38.6) return lerp(vanStop, w + 60 * u, easeIn(seg(35.4, 38.6)));
    return null;
  }

  void _vanNow() {
    final x = _van;
    if (x != null) _deliveryVan(x);
  }

  void _deliveryVan(double x) {
    final r = 4.4 * u;
    final base = yVan - r;
    c.drawOval(Rect.fromCenter(center: Offset(x, yVan), width: 46 * u, height: 2.8 * u), fill(const Color(0x33000000)));
    // Cargo box with the company name.
    final box = RRect.fromRectAndRadius(Rect.fromLTWH(x - 21 * u, base - 22 * u, 29 * u, 20 * u), Radius.circular(1.6 * u));
    c.drawRRect(box, fill(const Color(0xFFF8FAFC)));
    c.drawRect(Rect.fromLTWH(x - 21 * u, base - 9 * u, 29 * u, 4 * u), fill(_brand));
    c.drawRect(Rect.fromLTWH(x - 21 * u, base - 5 * u, 29 * u, 1.2 * u), fill(_brandDark));
    _text('BRIDGE ONE', Offset(x - 6.5 * u, base - 18.2 * u), 3.4 * u, _brandDark, bold: true);
    _text('Fast delivery', Offset(x - 6.5 * u, base - 13.6 * u), 2.2 * u, const Color(0xFF64748B));
    c.drawLine(Offset(x - 19 * u, base - 20 * u), Offset(x - 19 * u, base - 3 * u), stroke(const Color(0xFFCBD5E1), 0.4 * u));
    c.drawRRect(box, stroke(const Color(0xFFCBD5E1), 0.4 * u));
    // Cab.
    final cab = Path()
      ..moveTo(x + 8 * u, base - 2 * u)
      ..lineTo(x + 8 * u, base - 18 * u)
      ..lineTo(x + 15 * u, base - 18 * u)
      ..quadraticBezierTo(x + 18 * u, base - 18 * u, x + 20 * u, base - 11 * u)
      ..lineTo(x + 22 * u, base - 9.5 * u)
      ..lineTo(x + 22 * u, base - 2 * u)
      ..close();
    c.drawPath(cab, fill(_brandDark));
    final glass = Path()
      ..moveTo(x + 10 * u, base - 11 * u)
      ..lineTo(x + 10 * u, base - 16.4 * u)
      ..lineTo(x + 15 * u, base - 16.4 * u)
      ..quadraticBezierTo(x + 17 * u, base - 16 * u, x + 18.6 * u, base - 11 * u)
      ..close();
    c.drawPath(glass, fill(const Color(0xFFBFE3FF)));
    c.drawLine(Offset(x + 14.6 * u, base - 10 * u), Offset(x + 14.6 * u, base - 3 * u), stroke(const Color(0xFF1E3A8A), 0.4 * u));
    c.drawCircle(Offset(x + 21.2 * u, base - 7.6 * u), 1.0 * u, fill(const Color(0xFFFDE68A)));
    if (lit && (t < 26.2 || t > 35.2)) {
      final beam = Path()
        ..moveTo(x + 21.6 * u, base - 8.4 * u)
        ..lineTo(x + 44 * u, base - 11 * u)
        ..lineTo(x + 44 * u, base + 1 * u)
        ..lineTo(x + 21.6 * u, base - 6.8 * u)
        ..close();
      c.drawPath(beam, Paint()..shader = LinearGradient(colors: [const Color(0x80FFF3C4), const Color(0x00FFF3C4)]).createShader(beam.getBounds()));
    }
    c.drawRect(Rect.fromLTWH(x + 7 * u, base - 2.6 * u, 16 * u, 1.4 * u), fill(const Color(0xFF94A3B8)));
    // Driver's head in the window.
    c.drawCircle(Offset(x + 12.2 * u, base - 13 * u), 1.6 * u, fill(_skin));
    c.drawArc(Rect.fromCircle(center: Offset(x + 12.2 * u, base - 13.4 * u), radius: 1.8 * u), math.pi, math.pi, true, fill(_brand));
    final spin = x / r;
    _wheel(Offset(x - 13 * u, base), r, spin);
    _wheel(Offset(x + 14 * u, base), r, spin);
  }

  /// The delivery man's walk: where he is, which way he faces, how far he has walked and what he
  /// carries. Null while he is in the van.
  (Offset, bool, double, int)? get _courier {
    final x = _van;
    if (x == null || t < 26.2 || t >= 35.0) return null;
    // Out of the back of the van, along the pavement to the stack by the shop, and back.
    final door = Offset(x - 24 * u, yVan - 1 * u);
    final drop = Offset(stackX + 15 * u, yFeet);
    final leg = (drop - door).distance;
    (Offset, bool, double, int) walk(Offset from, Offset to, double a, double b, bool right, int carry) {
      final k = easeInOut(seg(a, b));
      return (Offset.lerp(from, to, k)!, right, leg * k, carry);
    }

    if (t < 26.4) return (door, false, 0, 2);
    if (t < 28.0) return walk(door, drop, 26.4, 28.0, false, 2);
    if (t < 29.4) return walk(drop, door, 28.0, 29.4, true, 0);
    if (t < 29.6) return (door, false, 0, 1);
    if (t < 31.2) return walk(door, drop, 29.6, 31.2, false, 1);
    if (t < 33.6) return (drop, true, 0, 0);
    // Back to the van, and in.
    return walk(drop, door, 33.6, 35.0, true, 0);
  }

  void _deliveryMan() {
    final at = _courier;
    if (at == null) return;
    final (feet, right, walked, carry) = at;
    final walking = walked > 0;
    final thumbs = t >= 31.3 && t < 33.4;
    _person(
      feet,
      26 * u,
      shirt: look.courier,
      pants: const Color(0xFF334155),
      right: right,
      walking: walking,
      phase: walked / (2.9 * u),
      cap: _brandDark,
      carry: carry,
      front: carry > 0 ? (1.45, 1.75) : (thumbs ? (1.2, 2.7) : null),
      back: carry > 0 ? (1.35, 1.7) : null,
      smile: true,
    );
  }

  // ── Street life: passers-by, traffic, customers, birds ──

  /// This telling's place in [storyLooks]: it seeds who passes by and when.
  int get _index => math.max(0, storyLooks.indexOf(look));

  /// A steady pseudo-random number in 0–1 for [a] and [b]: the same every frame.
  static double _rnd(int a, int b) {
    final v = math.sin(a * 12.9898 + b * 78.233) * 43758.5453;
    return v - v.floorToDouble();
  }

  /// Wind that comes and goes in gusts, on top of the weather's own strength.
  double get _breeze => 0.75 + 0.3 * math.sin(t * 0.37 + _index) + 0.18 * math.sin(t * 1.13 + 1.0);

  static const _shirts = [
    Color(0xFFF97316), Color(0xFF0EA5E9), Color(0xFFF8FAFC), Color(0xFF84CC16), Color(0xFFA855F7),
    Color(0xFFFACC15), Color(0xFF14B8A6), Color(0xFFF43F5E), Color(0xFF94A3B8), Color(0xFF65A30D),
  ];
  static const _saris = [Color(0xFFDB2777), Color(0xFFDC2626), Color(0xFF7C3AED), Color(0xFF059669), Color(0xFFEA580C), Color(0xFF0284C7)];
  static const _lungis = [Color(0xFF1E40AF), Color(0xFF166534), Color(0xFF7F1D1D), Color(0xFF334155), Color(0xFF4338CA)];

  /// People walking along the pavement (or the village bank), both ways, behind the story's
  /// own people. Fewer at night; in the rain they carry umbrellas.
  void _passers() {
    final i = _index;
    final count = night ? 3 : (look.weather == StoryWeather.fog ? 4 : 6);
    final span = w + 24 * u;
    for (var k = 0; k < count; k++) {
      final r = _rnd(i, k);
      final speed = (9 + 4 * _rnd(i, k + 40)) * u; // a stroll
      final crossing = span / speed;
      final rightward = _rnd(i, k + 80) > 0.5;
      // Spread over the telling; some are already on their way when it starts.
      final start = -crossing * 0.6 + k * (storySeconds + crossing * 0.6) / count + 3 * r;
      final walked = (t - start) * speed;
      if (walked < 0 || walked > span) continue;
      final x = rightward ? -12 * u + walked : w + 12 * u - walked;
      final ph = (k % 5 == 3 ? 17 : 22 + 3 * _rnd(i, k + 120)) * u; // now and then a child
      final style = (i * 3 + k) % 4;
      final woman = style == 1 || style == 3 && look.village;
      _person(
        Offset(x, ySide + 2.2 * u),
        ph,
        shirt: woman ? _saris[(i + k) % _saris.length] : _shirts[(i * 7 + k * 3) % _shirts.length],
        pants: look.village ? _lungis[(i + k) % _lungis.length] : const Color(0xFF334155),
        right: rightward,
        walking: true,
        phase: walked / (2.9 * u * ph / (26 * u)),
        long: woman ? _saris[(i + k + 2) % _saris.length] : (look.village && !woman ? _lungis[(i + k) % _lungis.length] : null),
        scarf: woman ? _saris[(i + k + 3) % _saris.length] : null,
        sack: !woman && look.village && style == 2 && ph > 20 * u ? const Color(0xFFD6C08E) : null,
        bag: !woman && !look.village && style == 2,
        umbrella: rain ? _saris[(i + k) % _saris.length] : null,
        tupi: !woman && look.village && style == 0,
      );
    }
  }

  /// When a customer stands at the counter: (arrive, leave). They come along the pavement from
  /// the right and go back that way.
  static const _visits = [(-1.0, 3.6), (19.6, 25.2), (38.4, 46.0)];

  /// Customers who walk up to the right end of the counter, buy, and go off with a bag, out of
  /// the way of the SR and the delivery man.
  void _shoppers() {
    final i = _index;
    final spot = Offset(shopX + 15 * u, ySide + 3 * u);
    final edge = Offset(w + 12 * u, spot.dy);
    final walk = (edge - spot).distance / (11 * u);
    for (final (k, (arrive, leave)) in _visits.indexed) {
      if (t < arrive - walk || t > leave + walk) continue;
      final woman = (i + k).isOdd;
      final from = edge, away = edge;
      Offset at;
      var walking = false;
      var right = false;
      double walked = 0;
      var bought = false;
      if (t < arrive) {
        final x = seg(arrive - walk, arrive);
        at = Offset.lerp(from, spot, x)!;
        walking = true;
        walked = (spot - from).distance * x;
      } else if (t < leave) {
        at = spot;
        right = false; // facing the shopkeeper
        bought = t > (arrive + leave) / 2;
      } else {
        final x = seg(leave, leave + walk);
        at = Offset.lerp(spot, away, x)!;
        walking = true;
        walked = (away - spot).distance * x;
        right = true;
        bought = true;
      }
      // At the counter: pointing at the shelf, then paying, then the bag.
      final standing = !walking;
      final reach = standing && !bought && ((t - arrive) % 2.4) < 1.4;
      _person(
        at,
        24 * u,
        shirt: woman ? _saris[(i + k + 1) % _saris.length] : _shirts[(i + k * 5 + 2) % _shirts.length],
        pants: look.village ? _lungis[(i + k + 1) % _lungis.length] : const Color(0xFF475569),
        right: right,
        walking: walking,
        phase: walked / (2.9 * u),
        long: woman ? _saris[(i + k + 3) % _saris.length] : (look.village ? _lungis[(i + k + 1) % _lungis.length] : null),
        scarf: woman ? _saris[(i + k) % _saris.length] : null,
        front: reach ? (1.5, 1.7) : null,
        shopBag: bought ? (woman ? const Color(0xFFF8FAFC) : const Color(0xFFFDE68A)) : null,
        smile: bought,
      );
    }
  }

  /// Traffic now and then in the far lane, coming the other way: rickshaws, CNGs, cars and
  /// buses in town; rickshaws, bicycles and van-rickshaws in the village. Timed to pass the shop
  /// between the story's own moments.
  void _traffic() {
    final i = _index;
    const starts = [0.4, 17.8, 34.2];
    final kinds = look.village ? const ['rickshaw', 'cycle', 'van', 'rickshaw'] : const ['rickshaw', 'cng', 'car', 'bus', 'car', 'cng'];
    final y = yRoad + 6.4 * u;
    for (final (k, start) in starts.indexed) {
      if (night && k == 1) continue;
      final kind = kinds[(i * 2 + k) % kinds.length];
      final seconds = switch (kind) { 'bus' => 6.0, 'car' => 3.8, 'cng' => 4.6, 'cycle' => 6.4, _ => 7.0 };
      final x = lerp(w + 40 * u, -40 * u, seg(start, start + seconds));
      if (t < start || t > start + seconds) continue;
      final colour = _shirts[(i * 3 + k * 7) % _shirts.length];
      c.save();
      // Drawn facing right, then turned round: the far lane comes the other way.
      c.translate(x, y);
      c.scale(-0.72, 0.72);
      _vehicle(kind, colour, x / (4 * u), rider: _shirts[(i * 5 + k * 3 + 1) % _shirts.length]);
      c.restore();
    }
  }

  /// A vehicle facing right, standing on the origin.
  void _vehicle(String kind, Color colour, double spin, {required Color rider}) {
    final dark = Color.lerp(colour, Colors.black, 0.3)!;
    c.drawOval(Rect.fromCenter(center: Offset.zero, width: 34 * u, height: 2.4 * u), fill(const Color(0x30000000)));
    switch (kind) {
      case 'rickshaw' || 'van':
        // A rear axle, a pedalling puller up front; a hood and passenger, or a flat bed of sacks.
        _wheel(Offset(-6 * u, -4.4 * u), 4.4 * u, spin);
        _wheel(Offset(11 * u, -3.2 * u), 3.2 * u, spin);
        c.drawLine(Offset(-6 * u, -4.4 * u), Offset(11 * u, -3.2 * u), stroke(const Color(0xFF475569), 0.8 * u));
        if (kind == 'van') {
          c.drawRect(Rect.fromLTWH(-13 * u, -10 * u, 15 * u, 1.6 * u), fill(const Color(0xFF8B5E3C)));
          for (var s = 0; s < 3; s++) {
            c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(-12.5 * u + s * 4.6 * u, -15 * u, 4.4 * u, 5 * u), Radius.circular(1.4 * u)), fill(const Color(0xFFD6C08E)));
          }
        } else {
          c.drawLine(Offset(-6 * u, -4.4 * u), Offset(-6 * u, -9 * u), stroke(const Color(0xFF475569), 0.8 * u));
          c.drawLine(Offset(-1 * u, -10 * u), Offset(8 * u, -10.5 * u), stroke(const Color(0xFF475569), 0.8 * u));
          c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(-12 * u, -14 * u, 12 * u, 5 * u), Radius.circular(1 * u)), fill(dark));
          c.drawRect(Rect.fromLTWH(-11 * u, -12 * u, 10 * u, 2 * u), fill(const Color(0xFF7C2D12)));
          // The passenger under the hood.
          c.drawLine(Offset(-6 * u, -12 * u), Offset(-5 * u, -19 * u), stroke(rider, 3.4 * u));
          c.drawCircle(Offset(-5 * u, -21.4 * u), 1.8 * u, fill(_skin));
          final hood = Path()
            ..moveTo(-12 * u, -12 * u)
            ..quadraticBezierTo(-12 * u, -26 * u, -2 * u, -25 * u)
            ..lineTo(-1 * u, -23.6 * u)
            ..quadraticBezierTo(-10 * u, -23 * u, -10 * u, -12 * u)
            ..close();
          c.drawPath(hood, fill(colour));
          c.drawPath(hood, stroke(dark, 0.4 * u));
        }
        _cyclist(Offset(8 * u, -11 * u), spin, const Color(0xFFF8FAFC));
      case 'cycle':
        _wheel(Offset(-6 * u, -3.6 * u), 3.6 * u, spin);
        _wheel(Offset(6 * u, -3.6 * u), 3.6 * u, spin);
        c.drawPath(
          Path()
            ..moveTo(-6 * u, -3.6 * u)
            ..lineTo(-1 * u, -9 * u)
            ..lineTo(5 * u, -9 * u)
            ..lineTo(6 * u, -3.6 * u)
            ..moveTo(-1 * u, -9 * u)
            ..lineTo(0, -3.6 * u),
          stroke(colour, 0.7 * u),
        );
        _cyclist(Offset(-0.5 * u, -9.5 * u), spin, colour);
      case 'cng':
        final body = Path()
          ..moveTo(-12 * u, -3 * u)
          ..lineTo(-12 * u, -15 * u)
          ..quadraticBezierTo(-12 * u, -19 * u, -6 * u, -19 * u)
          ..lineTo(6 * u, -19 * u)
          ..quadraticBezierTo(12 * u, -19 * u, 13 * u, -9 * u)
          ..lineTo(13 * u, -3 * u)
          ..close();
        c.drawPath(body, fill(const Color(0xFF15803D)));
        c.drawRect(Rect.fromLTWH(-12 * u, -19.6 * u, 22 * u, 2 * u), fill(const Color(0xFF14532D)));
        c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(-9 * u, -16 * u, 7 * u, 6 * u), Radius.circular(1 * u)), fill(const Color(0xFF1F2937)));
        c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(1 * u, -16 * u, 8 * u, 6 * u), Radius.circular(1 * u)), fill(const Color(0xFFBFE3FF)));
        c.drawCircle(Offset(5 * u, -12.6 * u), 1.3 * u, fill(_skin));
        c.drawCircle(Offset(12.4 * u, -7 * u), 0.8 * u, fill(const Color(0xFFFDE68A)));
        _headlight(Offset(12.4 * u, -7 * u));
        _wheel(Offset(-8 * u, -3 * u), 3 * u, spin);
        _wheel(Offset(9 * u, -3 * u), 3 * u, spin);
      case 'car':
        final body = Path()
          ..moveTo(-16 * u, -3.4 * u)
          ..lineTo(-16 * u, -8 * u)
          ..quadraticBezierTo(-15 * u, -10 * u, -10 * u, -10 * u)
          ..lineTo(-7 * u, -15 * u)
          ..lineTo(5 * u, -15 * u)
          ..lineTo(10 * u, -10 * u)
          ..quadraticBezierTo(16 * u, -9.6 * u, 16 * u, -6 * u)
          ..lineTo(16 * u, -3.4 * u)
          ..close();
        c.drawPath(body, fill(colour));
        c.drawPath(Path()
          ..moveTo(-6 * u, -10.4 * u)
          ..lineTo(-4.4 * u, -14 * u)
          ..lineTo(4.4 * u, -14 * u)
          ..lineTo(8 * u, -10.4 * u)
          ..close(), fill(const Color(0xFFBFE3FF)));
        c.drawLine(Offset(0, -14 * u), Offset(0, -10.4 * u), stroke(dark, 0.5 * u));
        c.drawCircle(Offset(15.2 * u, -7 * u), 0.8 * u, fill(const Color(0xFFFDE68A)));
        _headlight(Offset(15.2 * u, -7 * u));
        c.drawCircle(Offset(-15.4 * u, -6.6 * u), 0.7 * u, fill(const Color(0xFFEF4444)));
        _wheel(Offset(-9.5 * u, -3.2 * u), 3.2 * u, spin);
        _wheel(Offset(9.5 * u, -3.2 * u), 3.2 * u, spin);
      case 'bus':
        final paint = _index.isEven ? const Color(0xFFDC2626) : const Color(0xFF15803D);
        c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(-30 * u, -24 * u, 58 * u, 21 * u), Radius.circular(2.4 * u)), fill(paint));
        c.drawRect(Rect.fromLTWH(-30 * u, -9 * u, 58 * u, 2 * u), fill(const Color(0xFFFACC15)));
        for (var k = 0; k < 7; k++) {
          c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(-27 * u + k * 7 * u, -21 * u, 5.6 * u, 6 * u), Radius.circular(0.8 * u)), fill(const Color(0xFFBFE3FF)));
          if (k.isOdd) c.drawCircle(Offset(-24.2 * u + k * 7 * u, -16.6 * u), 1.1 * u, fill(_skin));
        }
        c.drawRect(Rect.fromLTWH(22.6 * u, -21 * u, 4.6 * u, 12 * u), fill(const Color(0xFFBFE3FF)));
        c.drawCircle(Offset(27.2 * u, -6 * u), 0.9 * u, fill(const Color(0xFFFDE68A)));
        _headlight(Offset(27.2 * u, -6 * u));
        _wheel(Offset(-19 * u, -3.8 * u), 3.8 * u, spin);
        _wheel(Offset(17 * u, -3.8 * u), 3.8 * u, spin);
    }
  }

  /// A lamp's glow and beam ahead of [at] once the lights are on.
  void _headlight(Offset at) {
    if (!lit) return;
    _glow(at, 4 * u, const Color(0xFFFFF3C4), 0.8);
    final beam = Path()
      ..moveTo(at.dx, at.dy - 0.8 * u)
      ..lineTo(at.dx + 18 * u, at.dy - 3 * u)
      ..lineTo(at.dx + 18 * u, at.dy + 6 * u)
      ..lineTo(at.dx, at.dy + 0.8 * u)
      ..close();
    c.drawPath(beam, Paint()..shader = LinearGradient(colors: [const Color(0x66FFF3C4), const Color(0x00FFF3C4)]).createShader(beam.getBounds()));
  }

  /// Someone pedalling, sitting on [seat], facing right.
  void _cyclist(Offset seat, double spin, Color shirtColour) {
    final crank = Offset(seat.dx + 1.5 * u, seat.dy + 6.4 * u);
    for (final (k, colour) in [(math.pi, const Color(0xFF1E293B)), (0.0, const Color(0xFF334155))]) {
      final foot = crank + Offset(math.cos(spin + k), math.sin(spin + k)) * 2.2 * u;
      final knee = Offset((seat.dx + foot.dx) / 2 + 2.6 * u, (seat.dy + foot.dy) / 2 - 1.2 * u);
      c.drawLine(seat, knee, stroke(colour, 1.8 * u));
      c.drawLine(knee, foot, stroke(colour, 1.5 * u));
    }
    final shoulder = seat.translate(1.6 * u, -8 * u);
    c.drawLine(seat.translate(0, -0.5 * u), shoulder, stroke(shirtColour, 3.8 * u));
    c.drawLine(shoulder, shoulder.translate(4.4 * u, 3.6 * u), stroke(_skin, 1.2 * u));
    final head = shoulder.translate(0.6 * u, -3 * u);
    c.drawCircle(head, 1.9 * u, fill(_skin));
    c.drawArc(Rect.fromCircle(center: head.translate(-0.2 * u, -0.2 * u), radius: 2 * u), math.pi, math.pi, true, fill(_hair));
  }

  /// Flocks crossing the sky, wings beating; none at night.
  void _birds() {
    if (night) return;
    final i = _index;
    final flocks = rain ? 1 : 2;
    for (var f = 0; f < flocks; f++) {
      final seconds = 9 + 4 * _rnd(i, f + 200);
      final start = 2 + f * 17 + 8 * _rnd(i, f + 210);
      if (t < start || t > start + seconds) continue;
      final rightward = _rnd(i, f + 220) > 0.4;
      final k = seg(start, start + seconds);
      final baseX = rightward ? lerp(-20 * u, w + 20 * u, k) : lerp(w + 20 * u, -20 * u, k);
      final baseY = math.max(10 * u, ySide - (42 + 14 * _rnd(i, f + 230)) * u) + math.sin(t * 0.9 + f) * 2 * u;
      final n = 3 + (_rnd(i, f + 240) * 3).floor();
      final colour = look.weather == StoryWeather.sunset || look.weather == StoryWeather.dusk ? const Color(0xFF3B2A4A) : const Color(0xFF334155);
      for (var b = 0; b < n; b++) {
        // A loose V: the leader in front, the rest behind and to the sides.
        final back = ((b + 1) ~/ 2) * 4.2 * u;
        final side = (b.isOdd ? -1 : 1) * ((b + 1) ~/ 2) * 2.6 * u;
        final at = Offset(baseX - (rightward ? back : -back), baseY + side + math.sin(t * 2 + b) * 0.6 * u);
        final flap = math.sin(t * 11 + b * 1.7);
        final span = 1.8 * u;
        c.drawPath(
          Path()
            ..moveTo(at.dx - span, at.dy - flap * 1.1 * u)
            ..quadraticBezierTo(at.dx - span * 0.4, at.dy - 0.4 * u - flap * 0.5 * u, at.dx, at.dy)
            ..quadraticBezierTo(at.dx + span * 0.4, at.dy - 0.4 * u - flap * 0.5 * u, at.dx + span, at.dy - flap * 1.1 * u),
          stroke(colour, 0.45 * u),
        );
      }
    }
  }

  /// A few leaves letting go of the trees and drifting down, on calm dry days.
  void _fallingLeaves() {
    if (rain || night || windy || look.weather == StoryWeather.fog) return;
    final i = _index;
    for (var k = 0; k < 4; k++) {
      final period = 7 + 3 * _rnd(i, k + 300);
      final phase = ((t + period * _rnd(i, k + 310)) % period) / period;
      final fromX = [shopX - 42 * u, shopX + 34 * u, w * 0.05][k % 3] + (_rnd(i, k + 320) - 0.5) * 8 * u;
      final fromY = ySide - 16 * u;
      final x = fromX + phase * 10 * u * _breeze + math.sin(phase * math.pi * 4 + k) * 2.5 * u;
      final y = fromY + phase * 20 * u;
      final alpha = (1 - phase) * 0.9;
      c.save();
      c.translate(x, y);
      c.rotate(phase * math.pi * 3 + k);
      c.drawOval(Rect.fromCenter(center: Offset.zero, width: 1.6 * u, height: 0.8 * u), fill((k.isEven ? const Color(0xFF65A30D) : const Color(0xFFCA8A04)).withValues(alpha: alpha)));
      c.restore();
    }
  }

  // ── People ──

  /// A person standing on [feet], [ph] tall, facing right when [right].
  void _person(
    Offset feet,
    double ph, {
    required Color shirt,
    required Color pants,
    bool right = true,
    bool walking = false,
    double phase = 0,
    _Arm? front,
    _Arm? back,
    Color? cap,
    bool tupi = false,
    bool bag = false,
    bool phone = false,
    bool beard = false,
    bool smile = false,
    int carry = 0,
    Color? long,
    Color? scarf,
    Color? sack,
    Color? umbrella,
    Color? shopBag,
  }) {
    final dir = right ? 1.0 : -1.0;
    final swing = walking ? math.sin(phase) * 0.45 : 0.0;
    // Each leg is a thigh and a shin, half a stride apart. The knee bends as the leg swings
    // through and the foot lifts; the standing leg stays straight and the body rides on it.
    (double, double) legAt(double phase) {
      if (!walking) return (0.0, 0.0);
      final thigh = 0.42 * math.sin(phase);
      final bend = 0.06 + 0.9 * math.pow(math.max(0.0, math.cos(phase)), 1.6);
      return (thigh, thigh - bend);
    }
    final legs = [legAt(phase + math.pi), legAt(phase)]; // far, near
    double reach((double, double) leg) => 0.22 * ph * math.cos(leg.$1) + 0.21 * ph * math.cos(leg.$2);
    // Above zero never; below zero as the body dips between steps.
    final bob = math.max(reach(legs[0]), reach(legs[1])) - 0.43 * ph;
    final hipY = feet.dy - 0.45 * ph - bob;
    final shoulderY = feet.dy - 0.78 * ph - bob;
    final hip = Offset(feet.dx, hipY);
    final shoulder = Offset(feet.dx, shoulderY + 0.05 * ph);
    Offset along(Offset from, double angle, double len) => from + Offset(dir * math.sin(angle), math.cos(angle)) * len;
    final shade = Color.lerp(shirt, Colors.black, 0.22)!;
    final pantsShade = Color.lerp(pants, Colors.black, 0.25)!;
    // A load on the head is held up with one hand; so is an umbrella.
    if (sack != null) front ??= (2.75, 3.1);
    if (umbrella != null) front ??= (2.2, 2.95);
    front ??= walking ? (-swing * 0.9, -swing * 0.5 + 0.2) : (0.12, 0.05);
    back ??= walking ? (swing * 0.9, swing * 0.5 + 0.2) : (-0.1, 0.0);

    // Shadow.
    c.drawOval(Rect.fromCenter(center: feet, width: 0.42 * ph, height: 0.06 * ph), fill(const Color(0x2A000000)));
    // Far arm.
    final backElbow = along(shoulder.translate(-dir * 0.05 * ph, 0), back.$1, 0.17 * ph);
    final backHand = along(backElbow, back.$2, 0.16 * ph);
    c.drawLine(shoulder.translate(-dir * 0.05 * ph, 0), backElbow, stroke(shade, 0.085 * ph));
    c.drawLine(backElbow, backHand, stroke(_skinDark, 0.075 * ph));
    // Legs.
    final ankles = <Offset>[];
    for (final (leg, colour) in [(legs[0], pantsShade), (legs[1], pants)]) {
      final knee = along(hip, leg.$1, 0.22 * ph);
      final ankle = along(knee, leg.$2, 0.21 * ph);
      ankles.add(ankle);
      c.drawLine(hip, knee, stroke(colour, 0.12 * ph));
      c.drawLine(knee, ankle, stroke(colour, 0.11 * ph));
      // The shoe tips toe-down as the heel lifts.
      c.save();
      c.translate(ankle.dx, ankle.dy);
      c.rotate(-dir * leg.$2 * 0.45);
      c.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(dir * 0.04 * ph, 0.01 * ph), width: 0.16 * ph, height: 0.06 * ph), Radius.circular(0.03 * ph)), fill(const Color(0xFF1F2937)));
      c.restore();
    }
    // A lungi or a sari over the legs, swinging with the stride.
    if (long != null) {
      final lo = math.min(ankles[0].dx, ankles[1].dx) - 0.05 * ph, hi = math.max(ankles[0].dx, ankles[1].dx) + 0.05 * ph;
      final hem = feet.dy - 0.05 * ph;
      final skirt = Path()
        ..moveTo(feet.dx - 0.15 * ph, hipY - 0.02 * ph)
        ..lineTo(feet.dx + 0.15 * ph, hipY - 0.02 * ph)
        ..lineTo(math.max(hi, feet.dx + 0.12 * ph), hem)
        ..lineTo(math.min(lo, feet.dx - 0.12 * ph), hem)
        ..close();
      c.drawPath(skirt, fill(long));
      c.drawLine(Offset(math.min(lo, feet.dx - 0.12 * ph), hem), Offset(math.max(hi, feet.dx + 0.12 * ph), hem), stroke(Color.lerp(long, Colors.black, 0.3)!, 0.03 * ph));
    }
    // Bag on the back.
    if (bag) {
      c.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(feet.dx - dir * 0.18 * ph, shoulderY + 0.16 * ph), width: 0.15 * ph, height: 0.26 * ph), Radius.circular(0.04 * ph)), fill(_navy));
    }
    // Body.
    final body = RRect.fromRectAndRadius(Rect.fromLTRB(feet.dx - 0.15 * ph, shoulderY, feet.dx + 0.15 * ph, hipY + 0.04 * ph), Radius.circular(0.08 * ph));
    c.drawRRect(body, fill(shirt));
    // An orna over the shoulder, its end falling behind.
    if (scarf != null) {
      c.drawLine(Offset(feet.dx + dir * 0.12 * ph, shoulderY + 0.02 * ph), Offset(feet.dx - dir * 0.13 * ph, hipY - 0.02 * ph), stroke(scarf, 0.07 * ph));
      c.drawLine(Offset(feet.dx - dir * 0.11 * ph, shoulderY + 0.01 * ph), Offset(feet.dx - dir * (0.2 + 0.03 * swing) * ph, shoulderY + 0.26 * ph), stroke(scarf, 0.06 * ph));
    }
    if (bag) c.drawLine(Offset(feet.dx - dir * 0.08 * ph, shoulderY + 0.01 * ph), Offset(feet.dx - dir * 0.02 * ph, hipY - 0.04 * ph), stroke(_navy, 0.03 * ph));
    // Head.
    final head = Offset(feet.dx + dir * 0.01 * ph, feet.dy - 0.89 * ph - bob);
    final hr = 0.11 * ph;
    c.drawRect(Rect.fromCenter(center: head.translate(0, hr * 1.05), width: 0.07 * ph, height: 0.06 * ph), fill(_skinDark));
    c.drawCircle(head, hr, fill(_skin));
    c.drawArc(Rect.fromCircle(center: head.translate(-dir * 0.1 * hr, -0.05 * hr), radius: hr * 1.02), math.pi * 1.0, math.pi, true, fill(_hair));
    if (cap != null) {
      c.drawArc(Rect.fromCircle(center: head.translate(0, -0.12 * hr), radius: hr * 1.04), math.pi, math.pi, true, fill(cap));
      c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(right ? head.dx : head.dx - 1.25 * hr, head.dy - 0.22 * hr, 1.25 * hr, 0.26 * hr), Radius.circular(0.13 * hr)), fill(cap));
    }
    if (tupi) {
      c.drawArc(Rect.fromCircle(center: head.translate(0, -0.25 * hr), radius: hr * 0.98), math.pi, math.pi, true, fill(Colors.white));
      c.drawLine(head.translate(-hr * 0.95, -0.25 * hr), head.translate(hr * 0.95, -0.25 * hr), stroke(const Color(0xFFE2E8F0), 0.1 * hr));
    }
    if (beard) {
      c.drawArc(Rect.fromCircle(center: head.translate(dir * 0.1 * hr, 0.25 * hr), radius: hr * 0.82), 0.1 * math.pi, 0.8 * math.pi, false, stroke(const Color(0xFF475569), 0.32 * hr));
    }
    if (scarf != null) c.drawCircle(head.translate(-dir * 0.95 * hr, 0.05 * hr), 0.42 * hr, fill(_hair)); // a bun
    if (sack != null) {
      final load = RRect.fromRectAndRadius(Rect.fromCenter(center: head.translate(0, -1.35 * hr), width: 2.8 * hr, height: 1.5 * hr), Radius.circular(0.6 * hr));
      c.drawRRect(load, fill(sack));
      c.drawRRect(load, stroke(Color.lerp(sack, Colors.black, 0.3)!, 0.12 * hr));
    }
    c.drawCircle(head.translate(dir * 0.45 * hr, -0.05 * hr), 0.12 * hr, fill(_hair));
    if (smile) c.drawArc(Rect.fromCircle(center: head.translate(dir * 0.42 * hr, 0.3 * hr), radius: 0.28 * hr), 0.15 * math.pi, 0.7 * math.pi, false, stroke(const Color(0xFF7C2D12), 0.1 * hr));
    // Near arm, and what the hands hold.
    final frontShoulder = shoulder.translate(dir * 0.04 * ph, 0);
    final elbow = along(frontShoulder, front.$1, 0.17 * ph);
    final hand = along(elbow, front.$2, 0.16 * ph);
    if (carry > 0) {
      for (var i = 0; i < carry; i++) {
        _box(Offset(hand.dx + dir * 0.06 * ph, hand.dy + 0.03 * ph - i * 0.21 * ph), 0.27 * ph, 0.21 * ph);
      }
    }
    c.drawLine(frontShoulder, elbow, stroke(shirt, 0.09 * ph));
    c.drawLine(elbow, hand, stroke(_skin, 0.08 * ph));
    c.drawCircle(hand, 0.045 * ph, fill(_skin));
    if (shopBag != null && carry == 0) {
      final bagRect = Rect.fromLTWH(hand.dx - 0.07 * ph, hand.dy + 0.03 * ph, 0.14 * ph, 0.16 * ph);
      c.drawArc(Rect.fromCenter(center: Offset(hand.dx, hand.dy + 0.03 * ph), width: 0.08 * ph, height: 0.08 * ph), math.pi, math.pi, false, stroke(Color.lerp(shopBag, Colors.black, 0.35)!, 0.015 * ph));
      c.drawRRect(RRect.fromRectAndRadius(bagRect, Radius.circular(0.02 * ph)), fill(shopBag));
      c.drawRRect(RRect.fromRectAndRadius(bagRect, Radius.circular(0.02 * ph)), stroke(Color.lerp(shopBag, Colors.black, 0.25)!, 0.01 * ph));
    }
    if (umbrella != null) {
      final top = Offset(hand.dx, head.dy - 2.5 * hr);
      c.drawLine(hand, top, stroke(const Color(0xFF1F2937), 0.025 * ph));
      final canopy = Rect.fromCircle(center: top.translate(0, 1.3 * hr), radius: 2.8 * hr);
      c.drawArc(canopy, math.pi, math.pi, true, fill(umbrella));
      for (var k = 1; k < 4; k++) {
        final a2 = math.pi + k * math.pi / 4;
        c.drawLine(canopy.center, canopy.center + Offset(math.cos(a2), math.sin(a2)) * 2.8 * hr, stroke(Color.lerp(umbrella, Colors.black, 0.25)!, 0.08 * hr));
      }
    }
    if (phone) {
      final screen = RRect.fromRectAndRadius(Rect.fromCenter(center: hand.translate(dir * 0.02 * ph, -0.06 * ph), width: 0.08 * ph, height: 0.13 * ph), Radius.circular(0.015 * ph));
      c.drawRRect(screen, fill(const Color(0xFF0F172A)));
      final glow = 0.6 + 0.4 * math.sin(t * 6).abs();
      c.drawRRect(screen.deflate(0.01 * ph), fill(Color.lerp(const Color(0xFF60A5FA), const Color(0xFFBFDBFE), glow)!));
    }
  }

  // ── Speech and status bubbles ──

  /// 0 → 1 as a bubble pops in at [a], back to 0 as it goes at [b].
  double pop(double a, double b) {
    if (t < a || t > b) return 0;
    final inside = Curves.easeOutBack.transform(seg(a, a + 0.45));
    final out = 1 - seg(b - 0.3, b);
    return (inside * out).clamp(0.0, 1.2);
  }

  void _bubbles() {
    final srHead = Offset(standX + 1 * u, yFeet - 27 * u);
    final keeperHead = Offset(shopX + 6 * u, _counterTop - 16 * u);
    _bubble(srHead, 'Assalamu alaikum!', pop(8.3, 9.6));
    _bubble(keeperHead, 'Walaikum assalam!', pop(9.5, 10.7));
    final typing = pop(10.4, 12.9);
    if (typing > 0) _bubble(srHead, 'Taking the order${'.' * (1 + (t * 3).floor() % 3)}', typing, icon: _BubbleIcon.phone);
    _bubble(srHead.translate(4 * u, -2 * u), 'Order placed', pop(13.0, 16.7), sub: look.order, icon: _BubbleIcon.check, big: true);
    _bubble(keeperHead.translate(-14 * u, -6 * u), 'Delivered', pop(31.3, 33.6), sub: '3 cartons received', icon: _BubbleIcon.check, big: true, colour: _green);
  }

  void _bubble(Offset tip, String text, double scale, {String? sub, _BubbleIcon? icon, bool big = false, Color colour = _brandDark}) {
    if (scale <= 0) return;
    // A bubble's own unit: never so small that its words cannot be read.
    final u = math.max(this.u, 2.8);
    final size = (big ? 3.4 : 2.9) * u;
    final title = _painter(text, size, colour, bold: true);
    final subtitle = sub == null ? null : _painter(sub, size * 0.78, const Color(0xFF475569));
    final iconSize = icon == null ? 0.0 : size * 1.5;
    final textW = math.max(title.width, subtitle?.width ?? 0);
    final bw = textW + iconSize + (icon == null ? 0 : 1.5 * u) + 4 * u;
    final bh = title.height + (subtitle?.height ?? 0) + 2.6 * u;
    c.save();
    c.translate(tip.dx, tip.dy);
    c.scale(scale);
    final left = (-bw / 2).clamp(-tip.dx + 2 * u, w - tip.dx - bw - 2 * u).toDouble();
    final rect = Rect.fromLTWH(left, -bh - 2.2 * u, bw, bh);
    final shape = RRect.fromRectAndRadius(rect, Radius.circular(2 * u));
    c.drawRRect(shape.shift(Offset(0, 0.6 * u)), fill(const Color(0x22000000)));
    final tail = Path()
      ..moveTo(-1.6 * u, rect.bottom - 0.2 * u)
      ..lineTo(0, 0)
      ..lineTo(1.6 * u, rect.bottom - 0.2 * u)
      ..close();
    c.drawPath(tail, fill(Colors.white));
    c.drawRRect(shape, fill(Colors.white));
    var x = rect.left + 2 * u;
    if (icon != null) {
      final centre = Offset(x + iconSize / 2, rect.center.dy);
      c.drawCircle(centre, iconSize / 2, fill(icon == _BubbleIcon.check ? colour : const Color(0xFFDBEAFE)));
      if (icon == _BubbleIcon.check) {
        final tick = Path()
          ..moveTo(centre.dx - iconSize * 0.22, centre.dy)
          ..lineTo(centre.dx - iconSize * 0.05, centre.dy + iconSize * 0.17)
          ..lineTo(centre.dx + iconSize * 0.24, centre.dy - iconSize * 0.16);
        c.drawPath(tick, stroke(Colors.white, iconSize * 0.12));
      } else {
        c.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: centre, width: iconSize * 0.36, height: iconSize * 0.58), Radius.circular(iconSize * 0.06)), fill(_brandDark));
      }
      x += iconSize + 1.5 * u;
    }
    title.paint(c, Offset(x, rect.top + 1.3 * u));
    subtitle?.paint(c, Offset(x, rect.top + 1.3 * u + title.height));
    c.restore();
  }

  // ── Text ──

  TextPainter _painter(String text, double size, Color colour, {bool bold = false}) => TextPainter(
        text: TextSpan(text: text, style: TextStyle(fontSize: size, fontWeight: bold ? FontWeight.w800 : FontWeight.w500, color: colour, height: 1.2)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();

  /// [text] centred on [centre].
  void _text(String text, Offset centre, double size, Color colour, {bool bold = false}) {
    final p = _painter(text, size, colour, bold: bold);
    p.paint(c, centre - Offset(p.width / 2, p.height / 2));
  }
}

enum _BubbleIcon { check, phone }
