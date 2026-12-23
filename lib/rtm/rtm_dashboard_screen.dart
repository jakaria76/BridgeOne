import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/app_icons.dart';
import '../core/money.dart';
import '../core/theme.dart';
import '../profile/profile_photo.dart' show ProfileAvatar;
import '../sales/sales_access.dart' show SalesException;
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'rtm_style.dart';
import 'rtm_dashboard_api.dart';
import 'rtm_outlet_status_screen.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String _date(DateTime d) => '${_months[d.month - 1]} ${d.day.toString().padLeft(2, '0')}, ${d.year}';
String _short(DateTime d) => '${d.day} ${_months[d.month - 1]}';
String _qty(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
String _pct(double v) => '${v.toStringAsFixed(2)}%';
const _pink = Color(0xFFDB2777);
const _blue = Color(0xFF2B4EE0);
const _slate = Color(0xFF56627A);
const _rust = Color(0xFFB45309);

/// A Quick Access tile; [onTap] is null when the login may not open it (shown locked).
typedef RtmShortcut = ({String title, IconData icon, Color color, VoidCallback? onTap});

enum _Period { today, month, custom }

/// Route to Market › RTM Dashboard: who is signed in and today's route, Quick Access, the
/// month's target and achievement (RADS, outlet visits, Category Ratio, Lifting, IMS, Call, LPC),
/// strike rate, this week's route, then the period's figures and the top lists.
class RtmDashboardScreen extends StatefulWidget {
  const RtmDashboardScreen({super.key, required this.auth, this.shortcuts = const [], this.api});
  final AuthService auth;
  final List<RtmShortcut> shortcuts;

  /// Tests give their own.
  final RtmDashboardApi? api;

  static Future<void> open(BuildContext context, AuthService auth, {List<RtmShortcut> shortcuts = const []}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => RtmDashboardScreen(auth: auth, shortcuts: shortcuts)));

  @override
  State<RtmDashboardScreen> createState() => _RtmDashboardScreenState();
}

class _RtmDashboardScreenState extends State<RtmDashboardScreen> {
  late final _api = widget.api ?? RtmDashboardApi(widget.auth.db, userId: widget.auth.user!.id);
  /// The dashboard (this month); the Figures section has its own period in [_figures].
  RtmDashboard? _data, _figures;
  String? _error, _figuresError;
  var _figuresBusy = false;
  var _seq = 0;
  var _period = _Period.month;
  late DateTimeRange _range = _monthRange;

  DateTimeRange get _monthRange {
    final t = _api.today;
    return DateTimeRange(start: DateTime(t.year, t.month), end: t);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  bool get _isMonth => _range.start == _monthRange.start && _range.end == _monthRange.end;

  /// The whole dashboard (pull to refresh): this month, and the Figures period when it differs.
  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final data = await _api.load(from: _monthRange.start, to: _monthRange.end);
      if (!mounted) return;
      setState(() {
        _data = data;
        if (_isMonth) {
          _figures = data;
          _figuresError = null;
        }
      });
      if (!_isMonth) await _loadFigures();
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  /// Only the Figures section, for [_range]; what is shown stays until the new figures come.
  Future<void> _loadFigures() async {
    final n = ++_seq;
    setState(() {
      _figuresBusy = true;
      _figuresError = null;
    });
    try {
      final f = _isMonth && _data != null ? _data! : await _api.load(from: _range.start, to: _range.end);
      if (mounted && n == _seq) {
        setState(() {
          _figures = f;
          _figuresBusy = false;
        });
      }
    } on SalesException catch (e) {
      if (mounted && n == _seq) {
        setState(() {
          _figuresError = e.message;
          _figuresBusy = false;
        });
      }
    }
  }

  Future<void> _pick(_Period p) async {
    final t = _api.today;
    DateTimeRange? range = switch (p) {
      _Period.today => DateTimeRange(start: t, end: t),
      _Period.month => _monthRange,
      _Period.custom => null,
    };
    var period = p;
    if (p == _Period.custom) {
      range = await showModalBottomSheet<DateTimeRange>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        backgroundColor: Colors.white,
        builder: (_) => _RangeSheet(today: t, initial: _range),
      );
      if (range == null || !mounted) return;
      // A preset that is Today or This month lights that chip.
      if (range.start == t && range.end == t) period = _Period.today;
      if (range.start == _monthRange.start && range.end == _monthRange.end) period = _Period.month;
    }
    setState(() {
      _period = period;
      _range = range!;
    });
    await _loadFigures();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final user = widget.auth.user!;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: RtmCanvas(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              Container(
                decoration: rtmHeaderDecoration,
                padding: rtmHeaderPadding,
                child: Row(children: [
                  IconButton(tooltip: 'Back', onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink)),
                  const SizedBox(width: 12),
                  const Expanded(child: Text('RTM Dashboard', style: rtmTitleStyle)),
                ]),
              ),
              Expanded(
                child: data == null && _error == null
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _load,
                        child: ListView(
                          key: const Key('rtm-dashboard'),
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(16, 14, 16, 32 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            _Welcome(user: user, name: data?.employee ?? user.employeeName ?? user.name, today: _api.today, data: data),
                            if (_error != null) ...[const SizedBox(height: 12), _Problem(text: _error!, onRetry: _load)],
                            if (widget.shortcuts.isNotEmpty) ...[const SizedBox(height: 18), const _Label('QUICK ACCESS'), _Shortcuts(items: widget.shortcuts)],
                            if (data != null) ...[
                              const SizedBox(height: 18),
                              const _Label('TARGET & ACHIEVEMENT'),
                              _RadsCard(t: data.target),
                              const SizedBox(height: 14),
                              _VisitCard(auth: widget.auth, today: data.today, route: data.route),
                              const SizedBox(height: 14),
                              _Performance(data: data, today: _api.today),
                              const SizedBox(height: 14),
                              _Strike(data: data),
                              const SizedBox(height: 14),
                              _RouteCard(week: data.week, today: _api.today),
                              const SizedBox(height: 20),
                              Row(children: [
                                Expanded(child: _Label('FIGURES · ${_short(_range.start)}${_range.start == _range.end ? '' : ' – ${_short(_range.end)}'}'.toUpperCase())),
                                if (_figuresBusy) const Padding(padding: EdgeInsets.only(bottom: 8), child: LogoLoader(key: Key('figures-loading'), size: 22, wait: false)),
                              ]),
                              _Periods(selected: _period, onPick: _pick, custom: _period == _Period.custom ? _range : null),
                              const SizedBox(height: 12),
                              if (_figuresError != null) ...[_Problem(text: _figuresError!, onRetry: _loadFigures), const SizedBox(height: 12)],
                              AnimatedOpacity(
                                opacity: _figuresBusy ? 0.45 : 1,
                                duration: const Duration(milliseconds: 200),
                                child: Builder(builder: (_) {
                                  final f = _figures ?? data;
                                  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                                    _Kpis(data: f),
                                    const SizedBox(height: 12),
                                    _BarCard(title: 'Top distributors', icon: Icons.local_shipping_rounded, color: AppColors.accent, rows: f.distributors, empty: 'No deliveries in this period.'),
                                    const SizedBox(height: 12),
                                    _BarCard(title: 'Sales by channel', icon: Icons.hub_rounded, color: AppColors.teal, rows: f.channels, empty: 'No deliveries in this period.'),
                                    const SizedBox(height: 12),
                                    _BarCard(title: 'Top items', icon: Icons.inventory_2_rounded, color: AppColors.orange, rows: f.items, empty: 'No items sold in this period.', withQty: true),
                                    const SizedBox(height: 12),
                                    _DailyCard(rows: f.daily),
                                  ]);
                                }),
                              ),
                            ],
                          ],
                        ),
                      ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 2, bottom: 8),
        child: Text(text, style: const TextStyle(fontSize: 13, letterSpacing: 1, fontWeight: FontWeight.w600, color: AppColors.inkMuted)),
      );
}

class _Problem extends StatelessWidget {
  const _Problem({required this.text, required this.onRetry});
  final String text;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        decoration: BoxDecoration(color: AppColors.danger.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.danger.withValues(alpha: 0.18))),
        child: Row(children: [
          const Icon(Icons.error_outline, color: AppColors.danger, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(color: AppColors.danger, height: 1.35))),
          TextButton(onPressed: onRetry, style: TextButton.styleFrom(minimumSize: const Size(44, 44)), child: const Text('Retry')),
        ]),
      );
}

/// The blue card, as on My profile: the photo (or picture), a greeting, the name, and chips
/// for today, today's route and the area shown.
class _Welcome extends StatelessWidget {
  const _Welcome({required this.user, required this.name, required this.today, required this.data});
  final AppUser user;
  final String name;
  final DateTime today;
  final RtmDashboard? data;

  static String _greeting(DateTime t) => t.hour < 12 ? 'Good morning' : (t.hour < 17 ? 'Good afternoon' : 'Good evening');

  @override
  Widget build(BuildContext context) {
    final soft = Colors.white.withValues(alpha: 0.85);
    final route = data?.route;
    Widget chip(IconData icon, String text, {Key? key}) => Container(
          key: key,
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20), border: Border.all(color: Colors.white.withValues(alpha: 0.5))),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 13.5, color: Colors.white),
            const SizedBox(width: 4),
            Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: Colors.white, fontWeight: FontWeight.w500))),
          ]),
        );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 14, 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF60A5FA), Color(0xFF2563EB), Color(0xFF1E40AF)]),
        boxShadow: [BoxShadow(color: const Color(0xFF2563EB).withValues(alpha: 0.30), blurRadius: 22, offset: const Offset(0, 10))],
      ),
      child: Row(children: [
        Container(
          padding: const EdgeInsets.all(2.5),
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white.withValues(alpha: 0.9), width: 2)),
          child: ProfileAvatar(
            userId: user.id,
            initials: user.initials,
            gender: user.gender,
            size: 62,
            background: const LinearGradient(colors: [AppColors.accentSoft, AppColors.accentSoft]),
            foreground: AppColors.accentStrong,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${_greeting(DateTime.now())},', style: TextStyle(fontSize: 13.5, color: soft)),
            const SizedBox(height: 2),
            Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800, height: 1.2)),
            if (user.designation case final d? when d.isNotEmpty) Text(d, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: soft)),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              chip(Icons.today_rounded, 'Today ${_date(today)}'),
              chip(route == null ? Icons.alt_route_rounded : Icons.route_rounded, data == null ? 'Loading route…' : (route ?? 'No route assigned')),
              if (data != null) chip(Icons.place_outlined, data!.limited ? '${data!.unit} · your area' : '${data!.unit} · all areas'),
            ]),
          ]),
        ),
      ]),
    );
  }
}

class _Periods extends StatelessWidget {
  const _Periods({required this.selected, required this.onPick, this.custom});
  final _Period selected;
  final ValueChanged<_Period> onPick;

  /// The picked dates, shown on the Pick dates chip.
  final DateTimeRange? custom;

  @override
  Widget build(BuildContext context) => Row(children: [
        for (final (p, label, icon) in const [(_Period.today, 'Today', Icons.today_rounded), (_Period.month, 'This month', Icons.calendar_month_rounded), (_Period.custom, 'Pick dates', Icons.date_range_rounded)])
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(right: p == _Period.custom ? 0 : 8),
              child: ChoiceChip(
                key: Key('period-${p.name}'),
                selected: selected == p,
                onSelected: (_) => onPick(p),
                showCheckmark: false,
                avatar: Icon(icon, size: 17, color: selected == p ? Colors.white : AppColors.accent),
                label: SizedBox(
                  width: double.infinity,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(p == _Period.custom && custom != null ? (custom!.start == custom!.end ? _short(custom!.start) : '${_short(custom!.start)} – ${_short(custom!.end)}') : label, textAlign: TextAlign.center),
                  ),
                ),
                labelStyle: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: selected == p ? Colors.white : AppColors.inkSoft),
                selectedColor: AppColors.accent,
                backgroundColor: Colors.white,
                side: BorderSide(color: selected == p ? AppColors.accent : AppColors.line),
                padding: const EdgeInsets.symmetric(vertical: 8),
              ),
            ),
          ),
      ]);
}

BoxDecoration get _cardDecoration => BoxDecoration(
      borderRadius: BorderRadius.circular(20),
      color: Colors.white,
      border: Border.all(color: rtmLine),
      boxShadow: const [BoxShadow(color: Color(0x0F0F172A), blurRadius: 12, offset: Offset(0, 4))],
    );

class _Card extends StatelessWidget {
  const _Card({required this.child, this.padding = const EdgeInsets.all(16)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(padding: padding, decoration: _cardDecoration, child: child);
}

/// Every Quick Access tile; one the login may not open is greyed with a lock.
class _Shortcuts extends StatelessWidget {
  const _Shortcuts({required this.items});
  final List<RtmShortcut> items;

  void _refuse(BuildContext context, String title) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text('You do not have permission for $title. Ask your administrator for it.')));

  @override
  Widget build(BuildContext context) => _Card(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
        child: LayoutBuilder(
          builder: (_, c) => Wrap(
            runSpacing: 14,
            children: [
              for (final s in items)
                SizedBox(
                  key: Key('quick-${s.title}'),
                  width: c.maxWidth / 4,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: s.onTap ?? () => _refuse(context, s.title),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(children: [
                        Stack(clipBehavior: Clip.none, children: [
                          // The team's logo for the tile; a locked one in grey.
                          if (appIconAsset(s.title) != null)
                            s.onTap == null
                                ? Opacity(opacity: 0.5, child: ColorFiltered(colorFilter: _grey, child: AppIcon(s.title, fallback: s.icon, color: s.color, size: 50)))
                                : AppIcon(s.title, fallback: s.icon, color: s.color, size: 50)
                          else
                            Container(
                              width: 50,
                              height: 50,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(15),
                                gradient: s.onTap == null
                                    ? const LinearGradient(colors: [Color(0xFFCBD2DE), Color(0xFFAEB7C6)])
                                    : LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color.lerp(s.color, Colors.white, 0.22)!, s.color]),
                                boxShadow: [if (s.onTap != null) BoxShadow(color: s.color.withValues(alpha: 0.3), blurRadius: 8, offset: const Offset(0, 3))],
                              ),
                              child: Icon(s.icon, color: Colors.white, size: 25),
                            ),
                          if (s.onTap == null)
                            Positioned(
                              right: -5,
                              bottom: -5,
                              child: Container(
                                padding: const EdgeInsets.all(3),
                                decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, border: Border.all(color: AppColors.line)),
                                child: const Icon(Icons.lock_rounded, size: 12, color: AppColors.inkMuted),
                              ),
                            ),
                        ]),
                        const SizedBox(height: 7),
                        Text(s.title, maxLines: 2, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: s.onTap == null ? AppColors.inkMuted : AppColors.ink, height: 1.2)),
                      ]),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
}

/// An arc from [start] over [sweep] (radians) with [value] (0–1) of it filled.
class _ArcPainter extends CustomPainter {
  const _ArcPainter({required this.value, required this.colors, this.start = math.pi * 0.75, this.sweep = math.pi * 1.5, this.width = 12, this.knob = false});
  final double value, start, sweep, width;
  final List<Color> colors;
  final bool knob;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: math.min(size.width, size.height * (sweep <= math.pi ? 2 : 1)) / 2 - width / 2);
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFFDDE2EC);
    canvas.drawArc(rect, start, sweep, false, track);
    final v = value.clamp(0.0, 1.0);
    if (v > 0) {
      final fill = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..shader = SweepGradient(startAngle: start, endAngle: start + sweep, colors: colors.length > 1 ? colors : [colors.first, colors.first], transform: const GradientRotation(0)).createShader(rect);
      canvas.drawArc(rect, start, sweep * v, false, fill);
    }
    if (knob) {
      final a = start + sweep * v;
      final end = rect.center + Offset(math.cos(a), math.sin(a)) * rect.width / 2;
      canvas.drawLine(rect.center, end, Paint()
        ..color = AppColors.ink
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round);
      canvas.drawCircle(end, 8, Paint()..color = AppColors.ink);
    }
  }

  @override
  bool shouldRepaint(_ArcPainter old) => old.value != value;
}

class _Ring extends StatelessWidget {
  const _Ring({required this.value, required this.child, this.size = 140});
  final double value, size;
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(painter: _ArcPainter(value: value, colors: const [_blue, Color(0xFF7C3AED)], width: size / 11), child: Center(child: child)),
      );
}

/// RADS (what is still to sell per working day), the month's quantity, target against sales,
/// and a 0–100 gauge.
class _RadsCard extends StatelessWidget {
  const _RadsCard({required this.t});
  final RtmTarget t;

  @override
  Widget build(BuildContext context) {
    final percent = t.percent ?? 0;
    final top = math.max(t.target, t.achieved);
    Widget bar(String label, double value, List<Color> colors) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Text(label, style: const TextStyle(fontSize: 14.5, color: AppColors.inkSoft)),
            const SizedBox(width: 8),
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(_plain(value), style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
              ),
            ),
          ]),
          const SizedBox(height: 6),
          Container(
            height: 9,
            decoration: BoxDecoration(color: const Color(0xFFDDE2EC), borderRadius: BorderRadius.circular(6)),
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: top > 0 ? (value / top).clamp(0.0, 1.0) : 0,
              child: Container(decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), gradient: LinearGradient(colors: colors))),
            ),
          ),
        ]);
    return Container(
      key: const Key('rads-card'),
      decoration: _cardDecoration,
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        Container(
          color: const Color(0xFFE8EDFB),
          child: IntrinsicHeight(
            child: Row(children: [
              Expanded(child: _Headline(label: 'RADS', value: taka(t.perDayLeft), hint: t.target <= 0 ? 'Target not set' : (t.perDayLeft == 0 ? 'Target met' : 'Needed per day'))),
              const VerticalDivider(width: 1, color: Colors.white),
              Expanded(child: _Headline(label: 'Quantity', value: _qty(t.qty), hint: t.personal ? 'Your sales this month' : 'Team sales this month')),
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
          child: Row(children: [
            Expanded(
              child: Column(children: [
                bar('Target', t.target, const [_blue, _blue]),
                const SizedBox(height: 14),
                bar('Sales', t.achieved, const [_blue, Color(0xFF7C3AED), _pink]),
              ]),
            ),
            const SizedBox(width: 14),
            SizedBox(
              width: 112,
              child: Column(children: [
                SizedBox(width: 112, height: 60, child: CustomPaint(painter: _ArcPainter(value: percent / 100, colors: const [_blue, Color(0xFF7C3AED)], start: math.pi, sweep: math.pi, width: 13, knob: true))),
                const SizedBox(height: 4),
                Row(children: [
                  const Text('0', style: TextStyle(fontSize: 12, color: AppColors.inkMuted)),
                  Expanded(child: FittedBox(fit: BoxFit.scaleDown, child: Text('${_qty(percent)}%', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)))),
                  const Text('100', style: TextStyle(fontSize: 12, color: AppColors.inkMuted)),
                ]),
              ]),
            ),
          ]),
        ),
      ]),
    );
  }
}

String _plain(double v) => taka(v).replaceFirst('৳', '').trim();

class _Headline extends StatelessWidget {
  const _Headline({required this.label, required this.value, required this.hint});
  final String label, value, hint;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
        child: Column(children: [
          Text(label, style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
          const SizedBox(height: 4),
          FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: AppColors.ink))),
          Text(hint, style: const TextStyle(fontSize: 12, color: AppColors.inkMuted)),
        ]),
      );
}

/// Today's outlets around a ring: visited, ordered, No Order and pending; each opens its own page.
class _VisitCard extends StatelessWidget {
  const _VisitCard({required this.auth, required this.today, required this.route});
  final AuthService auth;
  final RtmToday today;
  final String? route;

  static const _icons = {'visited': Icons.how_to_reg_rounded, 'pending': Icons.hourglass_top_rounded, 'ordered': Icons.shopping_bag_rounded, 'noOrder': Icons.block_rounded};

  void _show(BuildContext context, String title, String key, Color color) =>
      RtmOutletStatusScreen.open(context, auth, title: title, color: color, icon: _icons[key]!, outlets: today.lists[key] ?? const []);

  @override
  Widget build(BuildContext context) {
    Widget chip(String key, String label, int value, Color color) => Material(
          key: Key('visit-$key'),
          color: color,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => _show(context, label, key, color),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 4, 10),
              child: Row(children: [
                Expanded(
                  child: Column(children: [
                    FittedBox(fit: BoxFit.scaleDown, child: Text('$value', style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w700))),
                    Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 13.5)),
                  ]),
                ),
                const Icon(Icons.chevron_right_rounded, color: Colors.white, size: 20),
              ]),
            ),
          ),
        );
    final ratio = today.outlets > 0 ? today.visited / today.outlets : 0.0;
    return _Card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFFEC4899), _pink]), borderRadius: BorderRadius.circular(12)),
            child: const Icon(Icons.storefront_rounded, color: Colors.white),
          ),
          const SizedBox(width: 12),
          const Expanded(child: Text('Outlet Visit', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.ink))),
          const SizedBox(width: 8),
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(color: _blue.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20)),
              child: Text('Total Outlet: ${today.outlets}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: _blue, fontWeight: FontWeight.w500)),
            ),
          ),
        ]),
        const SizedBox(height: 6),
        Text(route == null ? "TOTAL TARGET · ALL OUTLETS OF YOUR AREA" : 'TOTAL TARGET · ${route!.toUpperCase()}',
            textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, letterSpacing: 0.8, color: AppColors.inkSoft)),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: Column(children: [chip('visited', 'Visited', today.visited, _blue), const SizedBox(height: 10), chip('pending', 'Pending', today.pending, _rust)])),
          const SizedBox(width: 8),
          _Ring(
            value: ratio,
            size: 116,
            child: FittedBox(fit: BoxFit.scaleDown, child: Padding(padding: const EdgeInsets.all(16), child: Text('${today.outlets}', style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700, color: AppColors.ink)))),
          ),
          const SizedBox(width: 8),
          Expanded(child: Column(children: [chip('ordered', 'Order', today.ordered, _blue), const SizedBox(height: 10), chip('noOrder', 'No Order', today.noOrder, _slate)])),
        ]),
      ]),
    );
  }
}

/// The tabs under the outlet visits: Category Ratio, Lifting, IMS, Call, LPC and RADS.
class _Performance extends StatefulWidget {
  const _Performance({required this.data, required this.today});
  final RtmDashboard data;
  final DateTime today;

  @override
  State<_Performance> createState() => _PerformanceState();
}

class _PerformanceState extends State<_Performance> {
  static const _tabs = ['Category Ratio', 'Lifting', 'IMS', 'Call', 'LPC', 'RADS'];
  var _tab = 0;

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    final t = d.target, m = d.month;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.all(5),
        decoration: _cardDecoration.copyWith(borderRadius: BorderRadius.circular(18)),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (var i = 0; i < _tabs.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Material(
                  key: Key('tab-${_tabs[i]}'),
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => setState(() => _tab = i),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        gradient: i == _tab ? const LinearGradient(colors: [_blue, Color(0xFF6D3BEA)]) : null,
                      ),
                      child: Text(_tabs[i], style: TextStyle(fontSize: 15, fontWeight: i == _tab ? FontWeight.w600 : FontWeight.w500, color: i == _tab ? Colors.white : AppColors.inkSoft)),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
      const SizedBox(height: 14),
      switch (_tab) {
        0 => _CategoryRatio(data: d, today: widget.today),
        1 => _MoneyTab(
            title: 'Lifting',
            note: 'Approved Sales Orders and submitted deliveries to your distributors. The ERP keeps no lifting target yet.',
            target: m.liftingTarget,
            order: m.liftingOrder,
            mtd: m.liftingMtd,
            timePass: t.timePass,
          ),
        2 => _MoneyTab(title: 'IMS', note: 'Retail orders, and deliveries to outlets less posted returns, against the distributor targets.', target: m.imsTarget, order: m.imsOrder, mtd: m.imsMtd, timePass: t.timePass),
        3 => _Rows(
            title: 'Call',
            ring: m.productivity,
            rows: [
              (Icons.phone_forwarded_rounded, 'Schedule Call', '${m.scheduled}'),
              (Icons.phone_in_talk_rounded, 'Productive Call', '${m.productive}'),
              (Icons.trending_up_rounded, 'Productivity', _pct(m.productivity)),
            ],
            note: 'Scheduled: outlets on your SR Calendar routes, working days so far.',
          ),
        4 => _Rows(
            title: 'LPC',
            rows: [
              (Icons.format_list_bulleted_rounded, 'Total Line', m.lines.toStringAsFixed(2)),
              (Icons.phone_callback_rounded, 'Effective Call', m.orders.toStringAsFixed(2)),
              (Icons.auto_graph_rounded, 'Line Per Call', m.lpc.toStringAsFixed(2)),
            ],
            note: 'Paid order lines per order this month.',
          ),
        _ => _AdsCard(t: t),
      },
    ]);
  }
}

class _CategoryRatio extends StatefulWidget {
  const _CategoryRatio({required this.data, required this.today});
  final RtmDashboard data;
  final DateTime today;

  @override
  State<_CategoryRatio> createState() => _CategoryRatioState();
}

class _CategoryRatioState extends State<_CategoryRatio> {
  var _filter = 0;

  void _skus(RtmCategory c) => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (sheet) => ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 10), child: Text(c.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.ink))),
            if (c.items.isEmpty)
              const Padding(padding: EdgeInsets.fromLTRB(20, 16, 20, 40), child: Text('No SKU ordered today.', textAlign: TextAlign.center, style: TextStyle(fontSize: 14.5, color: AppColors.inkMuted)))
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.paddingOf(context).bottom),
                  itemCount: c.items.length,
                  separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.line),
                  itemBuilder: (_, i) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Row(children: [
                      Expanded(child: Text(c.items[i].name, style: const TextStyle(fontSize: 15, color: AppColors.ink))),
                      Text('${_qty(c.items[i].qty)} · ', style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted)),
                      Text(taka(c.items[i].value), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink)),
                    ]),
                  ),
                ),
              ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    final t = d.target;
    final today = d.today;
    final cats = today.categories;
    final below = [for (final c in cats) if (c.below) c];
    final onTrack = [for (final c in cats) if (!c.below) c];
    final shown = switch (_filter) { 1 => below, 2 => onTrack, _ => cats };
    final todayTarget = t.todayTarget;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Card(
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFFEC4899), _pink]), borderRadius: BorderRadius.circular(14)),
            child: Icon(d.limited ? Icons.person_pin_circle_rounded : Icons.groups_rounded, color: Colors.white, size: 28),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(d.limited ? 'YOUR AREA' : 'BRANCH VIEW', style: const TextStyle(fontSize: 13, letterSpacing: 1, color: _blue, fontWeight: FontWeight.w500)),
              Text(d.limited ? d.territory : 'All Territories', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: AppColors.ink)),
              const SizedBox(height: 6),
              Text(d.limited ? 'Your performance on your Base Points.' : 'Aggregated team performance from summed order values.', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft, height: 1.35)),
              const SizedBox(height: 6),
              Text.rich(TextSpan(children: [
                const TextSpan(text: 'Hierarchy: ', style: TextStyle(color: AppColors.inkSoft)),
                TextSpan(text: '${d.unit} › ${d.limited ? d.territory : 'All Territories'}', style: const TextStyle(color: AppColors.ink, fontWeight: FontWeight.w500)),
              ]), style: const TextStyle(fontSize: 14)),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 14),
      _Card(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Expanded(child: Text('Today Order & Target', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.ink))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(color: _blue.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.event_rounded, size: 16, color: _blue),
                const SizedBox(width: 5),
                Text('Today (${_short(widget.today)})', style: const TextStyle(fontSize: 13.5, color: _blue, fontWeight: FontWeight.w500)),
              ]),
            ),
          ]),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: _Tinted(
                color: const Color(0xFFEDE7FB),
                icon: Icons.receipt_long_rounded,
                iconColor: AppColors.violet,
                label: 'TODAY ORDER AMOUNT',
                value: taka(today.orderValue),
                hint: 'Achieved: ${todayTarget > 0 ? _pct(ratio(today.orderValue, todayTarget)) : '—'}',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _Tinted(
                color: const Color(0xFFE1E8FB),
                icon: Icons.flag_rounded,
                iconColor: _blue,
                label: 'TODAY TARGET AMOUNT',
                value: taka(todayTarget),
                hint: t.target <= 0 ? 'Target not set' : (t.offToday ? 'Off day' : 'Month target ÷ working days'),
              ),
            ),
          ]),
          const SizedBox(height: 16),
          Wrap(alignment: WrapAlignment.spaceBetween, spacing: 12, runSpacing: 4, children: [
            Text.rich(TextSpan(children: [
              const TextSpan(text: 'Working Day: ', style: TextStyle(color: AppColors.inkSoft)),
              TextSpan(text: '${t.daysGone} of ${t.workingDays}', style: const TextStyle(color: AppColors.ink, fontWeight: FontWeight.w600)),
            ]), style: const TextStyle(fontSize: 14)),
            Text.rich(TextSpan(children: [
              const TextSpan(text: 'Scope Target: ', style: TextStyle(color: AppColors.inkSoft)),
              TextSpan(text: taka(t.target), style: const TextStyle(color: AppColors.ink, fontWeight: FontWeight.w600)),
            ]), style: const TextStyle(fontSize: 14)),
          ]),
        ]),
      ),
      const SizedBox(height: 14),
      _Card(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Category Wise Achievement', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.ink)),
          const Text('Tap a category to see its SKUs', style: TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(color: const Color(0xFFF1F4FA), borderRadius: BorderRadius.circular(16)),
            child: Row(children: [
              for (final (i, label) in [(0, 'All (${cats.length})'), (1, 'Below (${below.length})'), (2, 'On Track (${onTrack.length})')])
                Expanded(
                  child: InkWell(
                    key: Key('cat-filter-$i'),
                    borderRadius: BorderRadius.circular(13),
                    onTap: () => setState(() => _filter = i),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(13), gradient: i == _filter ? const LinearGradient(colors: [_blue, Color(0xFF6D3BEA)]) : null),
                      child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: i == _filter ? Colors.white : AppColors.inkSoft)),
                    ),
                  ),
                ),
            ]),
          ),
          if (shown.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 22),
              child: Text(cats.isEmpty ? 'No orders yet today.' : 'No category here.', textAlign: TextAlign.center, style: const TextStyle(fontSize: 14.5, color: AppColors.inkSoft)),
            )
          else ...[
            const SizedBox(height: 6),
            for (final c in shown)
              InkWell(
                key: Key('cat-${c.name}'),
                borderRadius: BorderRadius.circular(10),
                onTap: () => _skus(c),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      Expanded(child: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: AppColors.ink))),
                      const SizedBox(width: 8),
                      Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: Text(taka(c.value), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink)))),
                      const Icon(Icons.chevron_right_rounded, color: AppColors.inkMuted),
                    ]),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: LinearProgressIndicator(
                        value: c.dayTarget > 0 ? (c.value / c.dayTarget).clamp(0.0, 1.0) : (c.value > 0 ? 1 : 0),
                        minHeight: 7,
                        backgroundColor: const Color(0xFFDDE2EC),
                        color: c.below ? AppColors.orange : AppColors.success,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      c.dayTarget > 0 ? '${_pct(c.percent!)} of today\'s ${taka(c.dayTarget)}' : 'No target set',
                      textAlign: TextAlign.right,
                      style: TextStyle(fontSize: 12.5, color: c.below ? AppColors.orange : AppColors.inkMuted),
                    ),
                  ]),
                ),
              ),
          ],
          const SizedBox(height: 8),
          Align(alignment: Alignment.centerRight, child: Text('Total Today: ${taka(today.orderValue)}', style: const TextStyle(fontSize: 14.5, color: AppColors.inkSoft))),
        ]),
      ),
    ]);
  }
}

class _Tinted extends StatelessWidget {
  const _Tinted({required this.color, required this.icon, required this.iconColor, required this.label, required this.value, required this.hint});
  final Color color, iconColor;
  final IconData icon;
  final String label, value, hint;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(18)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 19, color: iconColor),
            const SizedBox(width: 6),
            Expanded(child: Text(label, style: const TextStyle(fontSize: 13, letterSpacing: 0.8, color: AppColors.inkSoft))),
          ]),
          const SizedBox(height: 12),
          FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: AppColors.ink))),
          const SizedBox(height: 6),
          Text(hint, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
        ]),
      );
}

/// A tab with an optional ring and rows of figures.
class _Rows extends StatelessWidget {
  const _Rows({required this.title, required this.rows, this.ring, this.note});
  final String title;
  final double? ring;
  final List<(IconData, String, String)> rows;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final list = Column(children: [
      for (final (icon, label, value) in rows)
        Padding(
          key: Key('row-$label'),
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Row(children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(color: _blue.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(9)),
              child: Icon(icon, size: 18, color: _blue),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(label, style: const TextStyle(fontSize: 15.5, color: AppColors.inkSoft))),
            Flexible(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: Text(value, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink)))),
          ]),
        ),
    ]);
    return _Card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.ink)),
        const SizedBox(height: 10),
        if (ring == null)
          list
        else
          Row(children: [
            _Ring(value: ring! / 100, size: 112, child: Text('${_qty(ring!.roundToDouble())}%', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink))),
            const SizedBox(width: 14),
            Expanded(child: list),
          ]),
        if (note != null) ...[const SizedBox(height: 6), Text(note!, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted, height: 1.35))],
      ]),
    );
  }
}

/// Lifting and IMS: target, order, month to date, time gone and achievement.
class _MoneyTab extends StatelessWidget {
  const _MoneyTab({required this.title, required this.note, required this.target, required this.order, required this.mtd, required this.timePass});
  final String title, note;
  final double target, order, mtd, timePass;

  @override
  Widget build(BuildContext context) {
    final achievement = ratio(mtd, target);
    return _Rows(
      title: title,
      ring: achievement,
      note: note,
      rows: [
        (Icons.track_changes_rounded, 'Target', taka(target)),
        (Icons.check_circle_rounded, 'Order', taka(order)),
        (Icons.event_available_rounded, 'MTD', taka(mtd)),
        (Icons.schedule_rounded, 'Time Pass', _pct(timePass)),
        (Icons.military_tech_rounded, 'Achievement', _pct(achievement)),
      ],
    );
  }
}

/// ADS: the target per working day, sales per working day so far, and what is needed per day left.
class _AdsCard extends StatelessWidget {
  const _AdsCard({required this.t});
  final RtmTarget t;

  @override
  Widget build(BuildContext context) {
    final top = [t.targetAds, t.currentAds, t.perDayLeft].fold(0.0, math.max);
    Widget bar(String label, double value, List<Color> colors) => Padding(
          key: Key('ads-$label'),
          padding: const EdgeInsets.only(top: 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Text(label, style: const TextStyle(fontSize: 15.5, color: AppColors.inkSoft))),
              Text(value.toStringAsFixed(2), style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
            ]),
            const SizedBox(height: 8),
            Container(
              height: 10,
              decoration: BoxDecoration(color: const Color(0xFFDDE2EC), borderRadius: BorderRadius.circular(6)),
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: top > 0 ? (value / top).clamp(0.0, 1.0) : 0,
                child: Container(decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), gradient: LinearGradient(colors: colors))),
              ),
            ),
          ]),
        );
    return _Card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('ADS (Average Daily Sales)', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.ink)),
        bar('Target ADS', t.targetAds, const [_blue, _blue]),
        bar('Current ADS', t.currentAds, const [_blue, Color(0xFF7C3AED), _pink]),
        bar('Required ADS', t.perDayLeft, const [AppColors.orange, AppColors.danger]),
        const SizedBox(height: 10),
        Text(
          t.target <= 0 ? 'Target not set: set it in the ERP, RTM › Target Setup.' : (t.perDayLeft == 0 && t.achieved >= t.target ? 'Target met: no more needed per day.' : 'Required ADS: what is still to sell per working day left.'),
          style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted, height: 1.35),
        ),
      ]),
    );
  }
}

/// Strike rate, calls with no order and numeric distribution, for the month.
class _Strike extends StatelessWidget {
  const _Strike({required this.data});
  final RtmDashboard data;

  @override
  Widget build(BuildContext context) {
    final m = data.month;
    final strike = m.strikeRate;
    Widget tile(String label, String value, IconData icon, Color color, List<Color> tint) => Expanded(
          child: Container(
            key: Key('kpi-$label'),
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 6),
            decoration: _cardDecoration.copyWith(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: tint)),
            child: Column(children: [
              Icon(icon, color: color, size: 24),
              const SizedBox(height: 8),
              FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: AppColors.ink))),
              const SizedBox(height: 4),
              Text(label, textAlign: TextAlign.center, maxLines: 2, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft, height: 1.2)),
            ]),
          ),
        );
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        tile('Strike Rate', strike == null ? '—' : strike.toStringAsFixed(2), Icons.bolt_rounded, _blue, const [Color(0xFFE3E9FB), Colors.white]),
        const SizedBox(width: 10),
        tile('Non Bill', '${m.nonBill}', Icons.remove_shopping_cart_rounded, AppColors.danger, const [Color(0xFFFBE3E8), Colors.white]),
        const SizedBox(width: 10),
        tile('Numeric Distribution', '${data.numericDistribution.toStringAsFixed(2)}%', Icons.hub_rounded, AppColors.teal, const [Color(0xFFDDF3EE), Colors.white]),
      ]),
    );
  }
}

/// This week's route, Saturday to Friday.
class _RouteCard extends StatelessWidget {
  const _RouteCard({required this.week, required this.today});
  final List<RtmRouteDay> week;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    const names = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
    final set = week.where((d) => d.route != null).length;
    return _Card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Expanded(child: Text('Route', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.ink))),
          Text(set == 0 ? 'No route this week' : '$set of 7 days set', style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          for (final d in week)
            Expanded(
              child: Container(
                key: Key('route-${names[d.day.weekday - 1]}'),
                margin: const EdgeInsets.symmetric(horizontal: 2),
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: d.day == today ? _blue : (d.type != null && d.type != 'WORKING' ? const Color(0xFFF1F4FA) : Colors.transparent),
                ),
                child: Column(children: [
                  Text(names[d.day.weekday - 1], style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: d.day == today ? Colors.white : AppColors.inkSoft)),
                  Text('${d.day.day}', style: TextStyle(fontSize: 12, color: d.day == today ? Colors.white70 : AppColors.inkMuted)),
                  const SizedBox(height: 4),
                  Text(
                    d.route ?? (d.type == null || d.type == 'WORKING' ? '—' : d.type![0] + d.type!.substring(1).toLowerCase()),
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.5, height: 1.15, color: d.day == today ? Colors.white : AppColors.ink),
                  ),
                ]),
              ),
            ),
        ]),
      ]),
    );
  }
}

/// The period's figures, as on the ERP's RTM Dashboard.
class _Kpis extends StatelessWidget {
  const _Kpis({required this.data});
  final RtmDashboard data;

  @override
  Widget build(BuildContext context) {
    final tiles = [
      ('Orders', '${data.orders}', 'Booked', Icons.shopping_cart_rounded, AppColors.accent),
      ('Order value', taka(data.orderValue), null, Icons.receipt_long_rounded, AppColors.violet),
      ('Sales', taka(data.sales), 'Delivered', Icons.local_shipping_rounded, AppColors.success),
      ('Collection', taka(data.collection), null, Icons.payments_rounded, AppColors.teal),
      ('Returns', taka(data.returns), null, Icons.assignment_return_rounded, data.returns > 0 ? AppColors.warning : AppColors.inkMuted),
      ('Outlet due', taka(data.outstanding), 'All time', Icons.account_balance_wallet_rounded, data.outstanding > 0 ? AppColors.danger : AppColors.inkMuted),
    ];
    return LayoutBuilder(
      builder: (_, box) => Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final (label, value, hint, icon, color) in tiles)
            Container(
              key: Key('kpi-$label'),
              width: (box.maxWidth - 10) / 2,
              padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
              decoration: _cardDecoration,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(icon, size: 18, color: color),
                  const SizedBox(width: 6),
                  Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted))),
                ]),
                const SizedBox(height: 10),
                FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: color == AppColors.inkMuted ? AppColors.ink : color))),
                Text(hint ?? ' ', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: AppColors.inkMuted)),
              ]),
            ),
        ],
      ),
    );
  }
}

/// A titled card of names with their amounts and a bar against the largest.
class _BarCard extends StatelessWidget {
  const _BarCard({required this.title, required this.icon, required this.color, required this.rows, required this.empty, this.withQty = false});
  final String title, empty;
  final IconData icon;
  final Color color;
  final List<RtmTop> rows;
  final bool withQty;

  @override
  Widget build(BuildContext context) {
    final top = rows.fold(0.0, (m, r) => r.value > m ? r.value : m);
    return Container(
      decoration: _cardDecoration,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
          child: Row(children: [
            Container(width: 32, height: 32, decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)), child: Icon(icon, size: 18, color: color)),
            const SizedBox(width: 10),
            Expanded(child: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink))),
          ]),
        ),
        const Divider(height: 1, color: AppColors.line),
        if (rows.isEmpty)
          Padding(padding: const EdgeInsets.fromLTRB(16, 20, 16, 22), child: Text(empty, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, color: AppColors.inkMuted)))
        else
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(child: Text(r.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, color: AppColors.inkSoft))),
                  if (withQty) Text('${_qty(r.qty)} · ', style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                  Text(taka(r.value), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.ink)),
                ]),
                const SizedBox(height: 5),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(value: top > 0 ? (r.value / top).clamp(0.0, 1.0) : 0, minHeight: 5, backgroundColor: AppColors.control, color: color),
                ),
              ]),
            ),
        const SizedBox(height: 10),
      ]),
    );
  }
}

/// Sales and collection day by day.
class _DailyCard extends StatelessWidget {
  const _DailyCard({required this.rows});
  final List<({DateTime day, double sales, double collection})> rows;

  @override
  Widget build(BuildContext context) => Container(
        decoration: _cardDecoration,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(14, 14, 14, 10),
            child: Row(children: [
              Expanded(child: Text('Daily trend', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink))),
              SizedBox(width: 96, child: Text('Sales', textAlign: TextAlign.right, style: TextStyle(fontSize: 13, color: AppColors.inkMuted))),
              SizedBox(width: 96, child: Text('Collection', textAlign: TextAlign.right, style: TextStyle(fontSize: 13, color: AppColors.inkMuted))),
            ]),
          ),
          const Divider(height: 1, color: AppColors.line),
          if (rows.isEmpty)
            const Padding(padding: EdgeInsets.fromLTRB(16, 20, 16, 22), child: Text('No sales or collection in this period.', textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: AppColors.inkMuted)))
          else
            for (final r in rows.reversed)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
                child: Row(children: [
                  Expanded(child: Text(_date(r.day), style: const TextStyle(fontSize: 14, color: AppColors.inkSoft))),
                  SizedBox(width: 96, child: FittedBox(alignment: Alignment.centerRight, fit: BoxFit.scaleDown, child: Text(taka(r.sales), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.success)))),
                  SizedBox(width: 96, child: FittedBox(alignment: Alignment.centerRight, fit: BoxFit.scaleDown, child: Text(taka(r.collection), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.teal)))),
                ]),
              ),
          const SizedBox(height: 6),
        ]),
      );
}

/// Pick dates: quick ranges, or From and To; Apply gives the range (up to a year, not past today).
class _RangeSheet extends StatefulWidget {
  const _RangeSheet({required this.today, required this.initial});
  final DateTime today;
  final DateTimeRange initial;

  @override
  State<_RangeSheet> createState() => _RangeSheetState();
}

class _RangeSheetState extends State<_RangeSheet> {
  late DateTime _from = widget.initial.start, _to = widget.initial.end;

  List<(String, DateTimeRange)> get _presets {
    final t = widget.today;
    DateTime d(int y, int m, int day) => DateTime(y, m, day);
    // The week starts on Saturday, as the dashboard's route week.
    final weekStart = d(t.year, t.month, t.day - (t.weekday + 1) % 7);
    return [
      ('Today', DateTimeRange(start: t, end: t)),
      ('Yesterday', DateTimeRange(start: d(t.year, t.month, t.day - 1), end: d(t.year, t.month, t.day - 1))),
      ('Last 7 days', DateTimeRange(start: d(t.year, t.month, t.day - 6), end: t)),
      ('This week', DateTimeRange(start: weekStart, end: t)),
      ('This month', DateTimeRange(start: d(t.year, t.month, 1), end: t)),
      ('Last month', DateTimeRange(start: d(t.year, t.month - 1, 1), end: d(t.year, t.month, 0))),
      ('Last 3 months', DateTimeRange(start: d(t.year, t.month - 2, 1), end: t)),
    ];
  }

  String? get _problem {
    if (_to.isBefore(_from)) return 'To Date must be on or after From Date.';
    if (_to.difference(_from).inDays > 366) return 'Pick at most one year.';
    return null;
  }

  Future<void> _pickDay(bool from) async {
    final p = await showDatePicker(
      context: context,
      initialDate: from ? _from : _to,
      firstDate: DateTime(2020),
      lastDate: widget.today,
      helpText: from ? 'From Date' : 'To Date',
    );
    if (p == null) return;
    setState(() {
      if (from) {
        _from = p;
        if (_to.isBefore(p)) _to = p;
      } else {
        _to = p;
        if (p.isBefore(_from)) _from = p;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final problem = _problem;
    final days = _to.difference(_from).inDays + 1;
    Widget day(String label, DateTime v, bool from) => Expanded(
          child: InkWell(
            key: Key(from ? 'range-from' : 'range-to'),
            borderRadius: BorderRadius.circular(16),
            onTap: () => _pickDay(from),
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.line)),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(label, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                    const SizedBox(height: 2),
                    FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(_date(v), style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink))),
                  ]),
                ),
                const Icon(Icons.calendar_month_rounded, color: AppColors.accent, size: 20),
              ]),
            ),
          ),
        );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Pick dates', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (label, r) in _presets)
              ChoiceChip(
                key: Key('range-$label'),
                label: Text(label),
                showCheckmark: false,
                selected: r.start == _from && r.end == _to,
                selectedColor: AppColors.accent,
                labelStyle: TextStyle(fontWeight: FontWeight.w600, color: r.start == _from && r.end == _to ? Colors.white : AppColors.inkSoft),
                backgroundColor: Colors.white,
                side: BorderSide(color: r.start == _from && r.end == _to ? AppColors.accent : AppColors.line),
                onSelected: (_) => setState(() {
                  _from = r.start;
                  _to = r.end;
                }),
              ),
          ]),
          const SizedBox(height: 16),
          Row(children: [day('From Date', _from, true), const SizedBox(width: 10), day('To Date', _to, false)]),
          const SizedBox(height: 8),
          Text(problem ?? '$days day${days == 1 ? '' : 's'}', style: TextStyle(fontSize: 13, color: problem == null ? AppColors.inkMuted : AppColors.danger)),
          const SizedBox(height: 14),
          FilledButton(
            key: const Key('range-apply'),
            onPressed: problem == null ? () => Navigator.pop(context, DateTimeRange(start: _from, end: _to)) : null,
            style: FilledButton.styleFrom(backgroundColor: AppColors.accent, minimumSize: const Size.fromHeight(50), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            child: const Text('Apply', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
        ]),
      ),
    );
  }
}

/// Greys a locked tile's logo.
const _grey = ColorFilter.matrix(<double>[0.2126, 0.7152, 0.0722, 0, 0, 0.2126, 0.7152, 0.0722, 0, 0, 0.2126, 0.7152, 0.0722, 0, 0, 0, 0, 0, 1, 0]);
