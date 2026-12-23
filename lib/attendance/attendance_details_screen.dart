import 'package:flutter/material.dart';

import '../auth/auth_service.dart';
import '../core/theme.dart';
import 'attendance_month.dart';
import 'attendance_widgets.dart';
import 'field_day.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import '../hr/hr_style.dart';

/// HR › Attendance: a month's calendar coloured by how each day went, the month's
/// counts, and each day's check-in, check-out and hours worked.
class AttendanceDetailsScreen extends StatefulWidget {
  const AttendanceDetailsScreen({super.key, required this.auth, this.now});
  final AuthService auth;

  /// For tests: the moment taken as "now".
  final DateTime? now;

  static Future<void> open(BuildContext context, AuthService auth) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => AttendanceDetailsScreen(auth: auth)));

  @override
  State<AttendanceDetailsScreen> createState() => _AttendanceDetailsScreenState();
}

class _AttendanceDetailsScreenState extends State<AttendanceDetailsScreen> {
  late final _api = AttendanceMonthApi(widget.auth.db, userId: widget.auth.user!.id);
  late final DateTime _thisMonth = () {
    final t = dhakaToday(widget.now);
    return DateTime.utc(t.year, t.month);
  }();
  late DateTime _month = _thisMonth;

  AttendanceMonth? _data;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final month = _month;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _api.load(month, now: widget.now);
      if (!mounted || month != _month) return;
      setState(() => _data = data);
    } on AttendanceException catch (e) {
      if (mounted && month == _month) setState(() => _error = e.message);
    } finally {
      if (mounted && month == _month) setState(() => _loading = false);
    }
  }

  void _pick(DateTime month) {
    if (month == _month) return;
    setState(() {
      _month = month;
      _data = null;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return Scaffold(
      backgroundColor: hrCanvas,
      appBar: AppBar(
        backgroundColor: Colors.white, surfaceTintColor: Colors.transparent, toolbarHeight: 66, titleSpacing: 2, shape: const Border(bottom: BorderSide(color: hrLine)), titleTextStyle: hrTitleStyle,title: const Text('Attendance details')),
      body: SafeArea(
        top: false,
        child: LogoRefresh(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              FadeIn(child: _calendarCard(data)),
              if (_error != null) ...[const SizedBox(height: 12), _Notice(text: _error!, onRetry: _load)],
              if (data != null && !data.linked) ...[
                const SizedBox(height: 12),
                const _Notice(text: "This login isn't linked to an employee in the ERP, so there is no attendance to show. Ask your administrator."),
              ],
              if (data != null && data.linked) ...[
                const SizedBox(height: 24),
                const Padding(
                  padding: EdgeInsets.only(left: 4, bottom: 10),
                  child: Text('IN-OUT TIME DETAILS', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 0.8, color: AppColors.inkMuted)),
                ),
                if (data.pastDays.isEmpty)
                  const _Empty()
                else
                  for (final (i, day) in data.pastDays.indexed) FadeIn(delay: Duration(milliseconds: 30 * i.clamp(0, 10)), child: AttendanceDayCard(day: day)),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _calendarCard(AttendanceMonth? data) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(20), boxShadow: softShadow),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(child: Text('Attendance calendar', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink))),
              _MonthPicker(month: _month, latest: _thisMonth, onPick: _pick),
            ],
          ),
          const SizedBox(height: 12),
          _Summary(data: data),
          const SizedBox(height: 14),
          const WeekdayHeader(),
          const SizedBox(height: 8),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: _loading && data == null
                ? const SizedBox(key: ValueKey('loading'), height: 260, child: Center(child: LogoLoader()))
                : AttendanceGrid(key: ValueKey(_month), month: _month, data: data, onTap: (d) => _showDay(context, d)),
          ),
          if (data != null && data.linked) ...[const SizedBox(height: 14), AttendanceLegend(data: data)],
        ],
      ),
    );
  }

  void _showDay(BuildContext context, AttendanceDay day) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: AppColors.canvas,
      builder: (_) => SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), child: AttendanceDayCard(day: day))),
    );
  }
}

/// The month shown, picked from the last twelve.
class _MonthPicker extends StatelessWidget {
  const _MonthPicker({required this.month, required this.latest, required this.onPick});
  final DateTime month;
  final DateTime latest;
  final ValueChanged<DateTime> onPick;

  @override
  Widget build(BuildContext context) {
    final months = [for (var i = 0; i < 12; i++) DateTime.utc(latest.year, latest.month - i)];
    return PopupMenuButton<DateTime>(
      tooltip: 'Choose a month',
      initialValue: month,
      onSelected: onPick,
      position: PopupMenuPosition.under,
      constraints: const BoxConstraints(maxHeight: 360),
      itemBuilder: (_) => [for (final m in months) PopupMenuItem(value: m, child: Text(monthName(m)))],
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(12)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(monthName(month, short: month.year == latest.year), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.accent)),
          const SizedBox(width: 4),
          const Icon(Icons.expand_more_rounded, color: AppColors.accent, size: 22),
        ]),
      ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.data});
  final AttendanceMonth? data;

  @override
  Widget build(BuildContext context) {
    final d = data;
    final cells = [
      ('Present', d?.count(DayStatus.present), AppColors.success),
      ('Late', d?.count(DayStatus.late), AppColors.warning),
      ('Absent', d?.count(DayStatus.absent), AppColors.danger),
      ('Working', d?.working, AppColors.ink),
    ];
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(color: AppColors.control, borderRadius: BorderRadius.circular(14)),
      child: IntrinsicHeight(
        child: Row(
          children: [
            for (final (i, (label, value, color)) in cells.indexed) ...[
              if (i > 0) const VerticalDivider(width: 1, thickness: 1, color: AppColors.line),
              Expanded(
                child: Column(children: [
                  Text(value == null ? '–' : '$value', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: color)),
                  const SizedBox(height: 2),
                  Text(label, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                ]),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, this.onRetry});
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

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.line)),
        child: const Text('No days to show for this month yet.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.inkMuted)),
      );
}

