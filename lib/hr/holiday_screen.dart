import 'package:flutter/material.dart';

import '../auth/auth_service.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import 'holiday_api.dart';
import 'leave_screen.dart' show HrProblem, leaveDate;
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';

const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

Color _typeColor(String type) => switch (type) {
      'Religious' => const Color(0xFF7C3AED),
      'Company' => const Color(0xFF0D9488),
      'Optional' => const Color(0xFFD97706),
      _ => const Color(0xFF2563EB),
    };

const _cardRadius = BorderRadius.all(Radius.circular(20));

/// A white glass card with a title, as on the other HR pages.
class _Card extends StatelessWidget {
  const _Card({required this.title, required this.child, this.trailing});
  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          borderRadius: _cardRadius,
          gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFF9FAFE), Color(0xFFE6EBFA)]),
          border: Border.all(color: Colors.white.withValues(alpha: 0.9)),
          boxShadow: const [BoxShadow(color: Color(0x1A1E1B4B), blurRadius: 10, offset: Offset(0, 4))],
        ),
        child: ClipRRect(
          borderRadius: _cardRadius,
          child: Material(
            color: Colors.transparent,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 14, 6),
                child: Row(children: [
                  Expanded(child: Text(title, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w600, color: AppColors.ink))),
                  ?trailing,
                ]),
              ),
              child,
            ]),
          ),
        ),
      );
}

/// HR › Holidays & Policy: the year's holidays and the written HR policies that apply.
class HolidayPolicyScreen extends StatefulWidget {
  const HolidayPolicyScreen({super.key, required this.auth, this.now});
  final AuthService auth;
  final DateTime? now;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => HolidayPolicyScreen(auth: auth)));

  @override
  State<HolidayPolicyScreen> createState() => _HolidayPolicyScreenState();
}

class _HolidayPolicyScreenState extends State<HolidayPolicyScreen> {
  late final _api = HolidayApi(widget.auth.db, userId: widget.auth.user!.id, now: widget.now);
  HolidaysAndPolicy? _data;
  String? _error;
  int? _year;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load([int? year]) async {
    setState(() => _error = null);
    try {
      final data = await _api.load(year: year ?? _year);
      if (mounted) {
        setState(() {
          _data = data;
          _year = data.year;
        });
      }
    } on HolidayException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _openPolicy(HrPolicy p) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (context) => ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
          child: ListView(
            shrinkWrap: true,
            padding: EdgeInsets.fromLTRB(20, 0, 20, 24 + MediaQuery.paddingOf(context).bottom),
            children: [
              Text(p.name, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: AppColors.ink)),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 6, children: [
                _Pill(p.category, AppColors.violet),
                if (p.assigned) const _Pill('Your policy', AppColors.success),
                if (p.effectiveFrom != null) _Pill('${p.effectiveFrom!.isAfter(_api.today) ? 'From' : 'Since'} ${leaveDate(p.effectiveFrom!)}', AppColors.inkMuted),
                _Pill(p.office ?? 'All offices', AppColors.teal),
              ]),
              const SizedBox(height: 16),
              SelectableText(p.description.isEmpty ? 'No description.' : p.description, style: const TextStyle(fontSize: 15.5, height: 1.55, color: AppColors.inkSoft)),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final today = _api.today;
    final years = data?.years ?? const <int>[];
    final i = _year == null ? -1 : years.indexOf(_year!);
    return Scaffold(
      body: SoftBackground(
        child: SafeArea(
          bottom: false,
          child: Column(children: [
            Container(
              color: Colors.white.withValues(alpha: 0.5),
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              child: Row(children: [
                IconButton(tooltip: 'Back', onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink)),
                const SizedBox(width: 12),
                const Expanded(child: Text('Holidays & Policy', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w500, color: AppColors.ink))),
                if (_year != null) ...[
                  IconButton(tooltip: 'Previous year', onPressed: i > 0 ? () => _load(years[i - 1]) : null, icon: const Icon(Icons.chevron_left_rounded)),
                  Text('$_year', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink)),
                  IconButton(tooltip: 'Next year', onPressed: i >= 0 && i < years.length - 1 ? () => _load(years[i + 1]) : null, icon: const Icon(Icons.chevron_right_rounded)),
                ],
              ]),
            ),
            Expanded(
              child: data == null && _error == null
                  ? const Center(child: LogoLoader())
                  : LogoRefresh(
                      onRefresh: _load,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(16, 16, 16, 32 + MediaQuery.paddingOf(context).bottom),
                        children: [
                          if (_error != null) ...[HrProblem(text: _error!, onRetry: _load), const SizedBox(height: 12)],
                          if (data != null) ...[
                            if (!data.linked) ...[
                              const HrProblem(text: "This login isn't linked to an employee in the ERP, so only holidays and policies for every office are shown."),
                              const SizedBox(height: 12),
                            ],
                            if (_next(data, today) case final next?) ...[_NextHoliday(holiday: next, today: today), const SizedBox(height: 12)],
                            if (data.weeklyOff.isNotEmpty) ...[_WeeklyOff(days: data.weeklyOff), const SizedBox(height: 12)],
                            _Card(
                              title: 'Company Policy',
                              child: data.policies.isEmpty
                                  ? const Padding(padding: EdgeInsets.fromLTRB(16, 14, 16, 22), child: Text('No policy found', textAlign: TextAlign.center, style: TextStyle(fontSize: 15.5, color: AppColors.inkMuted)))
                                  : Column(children: [
                                      for (final p in data.policies) _PolicyRow(policy: p, onTap: () => _openPolicy(p)),
                                      const SizedBox(height: 6),
                                    ]),
                            ),
                            const SizedBox(height: 12),
                            _Card(
                              title: 'Holidays',
                              trailing: data.holidays.isEmpty ? null : _Pill('${data.holidays.length} in ${data.year}', AppColors.accent),
                              child: data.holidays.isEmpty
                                  ? Padding(
                                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 22),
                                      child: Text('No holidays for ${data.year}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 15.5, color: AppColors.inkMuted)),
                                    )
                                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                                      for (final (n, h) in data.holidays.indexed) ...[
                                        if (n == 0 || data.holidays[n - 1].date.month != h.date.month)
                                          Padding(
                                            padding: const EdgeInsets.fromLTRB(18, 12, 18, 4),
                                            child: Text(_months[h.date.month - 1].toUpperCase(), style: const TextStyle(fontSize: 12.5, letterSpacing: 1, fontWeight: FontWeight.w600, color: AppColors.inkMuted)),
                                          ),
                                        _HolidayRow(holiday: h, today: today),
                                      ],
                                      const SizedBox(height: 8),
                                    ]),
                            ),
                          ],
                        ],
                      ),
                    ),
            ),
          ]),
        ),
      ),
    );
  }

  /// Today's or the next holiday, in the year shown.
  static Holiday? _next(HolidaysAndPolicy data, DateTime today) => data.holidays.where((h) => !h.date.isBefore(today)).firstOrNull;
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, this.color);
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
        child: Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: color)),
      );
}

class _NextHoliday extends StatelessWidget {
  const _NextHoliday({required this.holiday, required this.today});
  final Holiday holiday;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final days = holiday.date.difference(today).inDays;
    final when = days == 0 ? 'Today' : (days == 1 ? 'Tomorrow' : 'In $days days');
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF3346DB), Color(0xFF5B3BE0)]),
        borderRadius: _cardRadius,
        boxShadow: const [BoxShadow(color: Color(0x404338CA), blurRadius: 16, offset: Offset(0, 6))],
      ),
      child: Row(children: [
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(16)),
          child: const Icon(Icons.celebration_rounded, color: Colors.white, size: 30),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(days == 0 ? 'HOLIDAY TODAY' : 'NEXT HOLIDAY', style: TextStyle(fontSize: 12, letterSpacing: 1, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.8))),
            const SizedBox(height: 2),
            Text(holiday.title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: Colors.white)),
            const SizedBox(height: 2),
            Text('${_weekdays[holiday.date.weekday - 1]}, ${leaveDate(holiday.date)}', style: TextStyle(fontSize: 14, color: Colors.white.withValues(alpha: 0.85))),
          ]),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.white.withValues(alpha: 0.4))),
          child: Text(when, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white)),
        ),
      ]),
    );
  }
}

class _WeeklyOff extends StatelessWidget {
  const _WeeklyOff({required this.days});
  final List<String> days;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.7), borderRadius: _cardRadius, border: Border.all(color: Colors.white)),
        child: Row(children: [
          const Icon(Icons.weekend_rounded, color: AppColors.teal),
          const SizedBox(width: 12),
          const Text('Weekly off', style: TextStyle(fontSize: 15.5, color: AppColors.inkSoft)),
          const SizedBox(width: 12),
          Expanded(child: Text(days.join(', '), textAlign: TextAlign.right, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink))),
        ]),
      );
}

class _PolicyRow extends StatelessWidget {
  const _PolicyRow({required this.policy, required this.onTap});
  final HrPolicy policy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = policy;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
        child: Row(children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: AppColors.violet.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(11)),
            child: const Icon(Icons.policy_rounded, color: AppColors.violet, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.name, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w500, color: AppColors.ink)),
              const SizedBox(height: 2),
              Text(
                [p.category, if (p.assigned) 'Your policy', if (p.effectiveFrom != null) 'Since ${leaveDate(p.effectiveFrom!)}'].join(' · '),
                style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted),
              ),
            ]),
          ),
          const Icon(Icons.chevron_right_rounded, color: AppColors.inkSoft),
        ]),
      ),
    );
  }
}

class _HolidayRow extends StatelessWidget {
  const _HolidayRow({required this.holiday, required this.today});
  final Holiday holiday;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final h = holiday;
    final past = h.date.isBefore(today);
    final isToday = h.date == today;
    final color = _typeColor(h.type);
    return Opacity(
      opacity: past ? 0.55 : 1,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        decoration: isToday ? BoxDecoration(color: AppColors.accent.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(14)) : null,
        child: Row(children: [
          Container(
            width: 50,
            height: 54,
            decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(14)),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text('${h.date.day}', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: color, height: 1.1)),
              Text(_months[h.date.month - 1].substring(0, 3).toUpperCase(), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color)),
            ]),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(h.title, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w500, color: AppColors.ink)),
              const SizedBox(height: 2),
              Text('${_weekdays[h.date.weekday - 1]} · ${h.type}', style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted)),
            ]),
          ),
          if (isToday) const _Pill('Today', AppColors.accent) else if (past) const Text('Passed', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
        ]),
      ),
    );
  }
}
