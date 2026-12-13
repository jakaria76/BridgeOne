import 'package:flutter/material.dart';

import '../core/theme.dart';
import 'attendance_month.dart';

/// Pieces shared by HR › Attendance and HR › Attendance Calendar.

/// The colour of a status.
Color statusColor(DayStatus s) => switch (s) {
      DayStatus.present => AppColors.success,
      DayStatus.late => AppColors.warning,
      DayStatus.halfDay => AppColors.orange,
      DayStatus.absent => AppColors.danger,
      DayStatus.leave => AppColors.violet,
      DayStatus.movement => AppColors.teal,
      DayStatus.holiday => AppColors.accent,
      DayStatus.offDay || DayStatus.notInYet || DayStatus.upcoming || DayStatus.none => AppColors.inkMuted,
    };


/// The weekday initials above [AttendanceGrid].
class WeekdayHeader extends StatelessWidget {
  const WeekdayHeader({super.key, this.mondayFirst = false, this.short = false});
  final bool mondayFirst;

  /// One letter ("M") instead of three ("MON").
  final bool short;

  @override
  Widget build(BuildContext context) {
    const names = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
    final order = mondayFirst ? names : ['SUN', ...names.take(6)];
    // The same gaps as the grid's columns, so each letter sits over its column.
    return Row(children: [
      for (final (i, d) in order.indexed) ...[
        if (i > 0) const SizedBox(width: AttendanceGrid.gap),
        Expanded(
          child: Text(short ? d[0] : d, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.inkMuted, letterSpacing: 0.4)),
        ),
      ],
    ]);
  }
}

/// The month as a 7-column grid, Sunday first (or Monday first).
class AttendanceGrid extends StatelessWidget {
  const AttendanceGrid({super.key, required this.month, required this.data, required this.onTap, this.mondayFirst = false});
  final DateTime month;
  final AttendanceMonth? data;
  final ValueChanged<AttendanceDay> onTap;
  final bool mondayFirst;

  /// Space between days, across and down.
  static const gap = 6.0;

  @override
  Widget build(BuildContext context) {
    final daysInMonth = DateTime.utc(month.year, month.month + 1, 0).day;
    final weekday = DateTime.utc(month.year, month.month).weekday; // Monday = 1 … Sunday = 7
    final lead = mondayFirst ? weekday - 1 : weekday % 7;
    final byDay = {for (final d in data?.days ?? const <AttendanceDay>[]) d.date.day: d};
    final today = data?.today;
    return GridView.count(
      crossAxisCount: 7,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: gap,
      crossAxisSpacing: gap,
      children: [
        for (var i = 0; i < lead; i++) const SizedBox.shrink(),
        for (var n = 1; n <= daysInMonth; n++)
          _Cell(
            number: n,
            day: byDay[n],
            isToday: today != null && today.year == month.year && today.month == month.month && today.day == n,
            onTap: onTap,
          ),
      ],
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({required this.number, required this.day, required this.isToday, required this.onTap});
  final int number;
  final AttendanceDay? day;
  final bool isToday;
  final ValueChanged<AttendanceDay> onTap;

  @override
  Widget build(BuildContext context) {
    final status = day?.status ?? DayStatus.none;
    final plain = status == DayStatus.upcoming || status == DayStatus.none || status == DayStatus.notInYet;
    final color = statusColor(status);
    final tappable = day != null && status != DayStatus.none && status != DayStatus.upcoming;
    return Semantics(
      button: tappable,
      label: '$number${status.label.isEmpty ? '' : ', ${status.label}'}${isToday ? ', today' : ''}',
      excludeSemantics: true,
      child: Material(
        color: plain ? AppColors.surface : color.withValues(alpha: 0.13),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(11),
          side: isToday ? const BorderSide(color: AppColors.accent, width: 2) : BorderSide(color: plain ? AppColors.line : Colors.transparent),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(11),
          onTap: tappable ? () => onTap(day!) : null,
          child: Center(
            child: Text(
              '$number',
              style: TextStyle(
                fontSize: 15,
                fontWeight: plain ? FontWeight.w500 : FontWeight.w700,
                color: status == DayStatus.none ? AppColors.line : (plain ? AppColors.inkSoft : color),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What each colour means. With [data] each status shows its count for the month;
/// without, the statuses sit in two even columns.
class AttendanceLegend extends StatelessWidget {
  const AttendanceLegend({super.key, this.data});
  final AttendanceMonth? data;

  @override
  Widget build(BuildContext context) {
    final d = data;
    final shown = [
      DayStatus.present,
      DayStatus.late,
      if (d == null || d.count(DayStatus.halfDay) > 0) DayStatus.halfDay,
      DayStatus.absent,
      DayStatus.offDay,
      DayStatus.movement,
      DayStatus.holiday,
      DayStatus.leave,
    ];
    Widget entry(DayStatus s, {double size = 13, double font = 13}) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(color: statusColor(s).withValues(alpha: 0.18), borderRadius: BorderRadius.circular(4), border: Border.all(color: statusColor(s).withValues(alpha: 0.55))),
          ),
          SizedBox(width: size / 2 + 2),
          Flexible(child: Text(s.label, style: TextStyle(fontSize: font, color: AppColors.inkSoft))),
          if (d != null) ...[
            const SizedBox(width: 4),
            Text('${d.count(s)}', style: TextStyle(fontSize: font, fontWeight: FontWeight.w700, color: AppColors.ink)),
          ],
        ]);
    if (d != null) return Wrap(spacing: 14, runSpacing: 10, children: [for (final s in shown) entry(s)]);
    return LayoutBuilder(
      builder: (context, box) => Wrap(
        spacing: 12,
        runSpacing: 14,
        children: [for (final s in shown) SizedBox(width: (box.maxWidth - 12) / 2, child: entry(s, size: 18, font: 15))],
      ),
    );
  }
}

/// One day: its date, status, check-in, check-out and hours worked.
class AttendanceDayCard extends StatelessWidget {
  const AttendanceDayCard({super.key, required this.day, this.ahead = false});
  final AttendanceDay day;

  /// A day still to come: only its plan (no check-in times).
  final bool ahead;

  @override
  Widget build(BuildContext context) {
    final color = statusColor(day.status);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(16), boxShadow: softShadow),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text.rich(TextSpan(children: [
                  TextSpan(text: _shortDate(day.date), style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                  TextSpan(text: '   ${_weekdayNames[day.date.weekday - 1]}', style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted)),
                ])),
              ),
              if (day.status.label.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20)),
                  child: Text(day.status.label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: color)),
                ),
            ],
          ),
          if (ahead)
            const Padding(padding: EdgeInsets.only(top: 6), child: Text('Planned in your work calendar.', style: TextStyle(fontSize: 13.5, color: AppColors.inkMuted)))
          else ...[
          const SizedBox(height: 10),
          Container(
            decoration: BoxDecoration(color: AppColors.control, borderRadius: BorderRadius.circular(12)),
            child: IntrinsicHeight(
              child: Row(children: [
                _Figure(label: 'Check in', value: day.checkIn == null ? '--:--' : _clock12(day.checkIn!), sub: day.lateMin == null ? null : '${day.lateMin} min late', subColor: AppColors.warning),
                const VerticalDivider(width: 1, thickness: 1, color: AppColors.line),
                _Figure(label: 'Check out', value: day.checkOut == null ? '--:--' : _clock12(day.checkOut!)),
                const VerticalDivider(width: 1, thickness: 1, color: AppColors.line),
                _Figure(label: 'Worked', value: day.workMin == null ? 'N/A' : _hours(day.workMin!)),
              ]),
            ),
          ),
          ],
          if (day.note != null || day.flags.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              if (day.note != null) _Tag(text: day.note!, color: color),
              for (final f in day.flags) _Tag(text: f, color: f == 'Out of area' || f == 'No check-out' ? AppColors.danger : AppColors.inkMuted),
            ]),
          ],
        ],
      ),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure({required this.label, required this.value, this.sub, this.subColor});
  final String label;
  final String value;
  final String? sub;
  final Color? subColor;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
            const SizedBox(height: 2),
            Text(value, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
            if (sub != null) Text(sub!, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: subColor)),
          ]),
        ),
      );
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
        child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color)),
      );
}

const monthNames = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const _weekdayNames = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

String monthName(DateTime m, {bool short = false}) => short ? monthNames[m.month - 1] : '${monthNames[m.month - 1]} ${m.year}';
String _shortDate(DateTime d) => '${monthNames[d.month - 1].substring(0, 3)} ${d.day}, ${d.year}';

/// "09:05" → "9:05 AM".
String _clock12(String hhmm) {
  final h = int.parse(hhmm.substring(0, 2));
  final m = hhmm.substring(3, 5);
  return '${h % 12 == 0 ? 12 : h % 12}:$m ${h < 12 ? 'AM' : 'PM'}';
}

/// 485 → "8h 05m".
String _hours(int minutes) => '${minutes ~/ 60}h ${(minutes % 60).toString().padLeft(2, '0')}m';
