import 'package:flutter/material.dart';

import '../auth/auth_service.dart';
import '../core/theme.dart';
import 'attendance_month.dart';
import 'attendance_widgets.dart';
import 'field_day.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import '../hr/hr_style.dart';

/// HR › Attendance Calendar: the work calendar month by month, Monday first. Past
/// days show how they went; days to come show what is planned (off day, holiday,
/// leave, movement). The arrows (or a swipe) change the month; (i) explains the colours.
class AttendanceCalendarScreen extends StatefulWidget {
  const AttendanceCalendarScreen({super.key, required this.auth, this.now});
  final AuthService auth;

  /// For tests: the moment taken as "now".
  final DateTime? now;

  static Future<void> open(BuildContext context, AuthService auth) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => AttendanceCalendarScreen(auth: auth)));

  /// How far back and ahead the arrows go.
  static const monthsBack = 24;
  static const monthsAhead = 12;

  @override
  State<AttendanceCalendarScreen> createState() => _AttendanceCalendarScreenState();
}

class _AttendanceCalendarScreenState extends State<AttendanceCalendarScreen> {
  late final _api = AttendanceMonthApi(widget.auth.db, userId: widget.auth.user!.id);
  late final DateTime _thisMonth = () {
    final t = dhakaToday(widget.now);
    return DateTime.utc(t.year, t.month);
  }();
  late DateTime _month = _thisMonth;

  /// Months already read, so moving back and forth is instant.
  final _cache = <DateTime, AttendanceMonth>{};
  String? _error;
  bool _loading = false;

  DateTime get _first => DateTime.utc(_thisMonth.year, _thisMonth.month - AttendanceCalendarScreen.monthsBack);
  DateTime get _last => DateTime.utc(_thisMonth.year, _thisMonth.month + AttendanceCalendarScreen.monthsAhead);
  bool get _canBack => _month.isAfter(_first);
  bool get _canAhead => _month.isBefore(_last);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool fresh = false}) async {
    final month = _month;
    if (!fresh && _cache.containsKey(month)) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _api.load(month, now: widget.now);
      _cache[month] = data;
    } on AttendanceException catch (e) {
      if (month == _month) _error = e.message;
    } finally {
      if (mounted && month == _month) setState(() => _loading = false);
    }
  }

  void _step(int months) {
    final next = DateTime.utc(_month.year, _month.month + months);
    if (next.isBefore(_first) || next.isAfter(_last)) return;
    setState(() {
      _month = next;
      _error = null;
    });
    _load();
  }

  void _showLegend() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: AppColors.surface,
      builder: (_) => const SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(24, 0, 24, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('What the colours mean', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink)),
              SizedBox(height: 18),
              AttendanceLegend(),
            ],
          ),
        ),
      ),
    );
  }

  void _showDay(AttendanceDay day) {
    final today = _cache[_month]?.today;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: AppColors.canvas,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: AttendanceDayCard(day: day, ahead: today != null && day.date.isAfter(today)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = _cache[_month];
    return Scaffold(
      backgroundColor: hrCanvas,
      appBar: AppBar(
        backgroundColor: Colors.white, surfaceTintColor: Colors.transparent, toolbarHeight: 66, titleSpacing: 2, shape: const Border(bottom: BorderSide(color: hrLine)), titleTextStyle: hrTitleStyle,title: const Text('Attendance calendar')),
      body: SafeArea(
        top: false,
        child: LogoRefresh(
          onRefresh: () => _load(fresh: true),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              FadeIn(child: _calendar(data)),
              if (_error != null) ...[const SizedBox(height: 12), _Problem(text: _error!, onRetry: () => _load(fresh: true))],
              if (data != null && !data.linked) ...[
                const SizedBox(height: 12),
                const _Problem(text: "This login isn't linked to an employee in the ERP, so there is no calendar to show. Ask your administrator."),
              ],
              const SizedBox(height: 14),
              FadeIn(
                delay: const Duration(milliseconds: 80),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
                  decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(20), boxShadow: softShadow),
                  child: const AttendanceLegend(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _calendar(AttendanceMonth? data) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 16),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(20), boxShadow: softShadow),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(monthName(_month), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink, letterSpacing: -0.2)),
              ),
              IconButton(tooltip: 'Previous month', onPressed: _canBack ? () => _step(-1) : null, icon: const Icon(Icons.chevron_left_rounded, size: 28)),
              IconButton(tooltip: 'Next month', onPressed: _canAhead ? () => _step(1) : null, icon: const Icon(Icons.chevron_right_rounded, size: 28)),
              IconButton(tooltip: 'What the colours mean', onPressed: _showLegend, icon: const Icon(Icons.info_rounded, color: AppColors.accent, size: 26)),
            ],
          ),
          const SizedBox(height: 10),
          const Padding(padding: EdgeInsets.only(right: 6), child: WeekdayHeader(mondayFirst: true, short: true)),
          const SizedBox(height: 10),
          // A swipe sideways changes the month too.
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragEnd: (d) {
              final v = d.primaryVelocity ?? 0;
              if (v < -250) _step(1);
              if (v > 250) _step(-1);
            },
            child: Padding(
              padding: const EdgeInsets.only(right: 6),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: data == null && _loading
                    ? const SizedBox(key: ValueKey('loading'), height: 300, child: Center(child: LogoLoader()))
                    : AttendanceGrid(key: ValueKey(_month), month: _month, data: data, onTap: _showDay, mondayFirst: true),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Problem extends StatelessWidget {
  const _Problem({required this.text, this.onRetry});
  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final color = onRetry == null ? AppColors.accent : AppColors.danger;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(12), border: Border.all(color: color.withValues(alpha: 0.18))),
      child: Row(children: [
        Icon(onRetry == null ? Icons.info_outline : Icons.error_outline, color: color, size: 20),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: TextStyle(color: color, height: 1.35))),
        if (onRetry != null) TextButton(onPressed: onRetry, style: TextButton.styleFrom(minimumSize: const Size(44, 44)), child: const Text('Retry')),
      ]),
    );
  }
}
