import '../core/database.dart';

/// What an employee is meant to do on each day, ported from the ERP's
/// features/hrm/attendance/services/day-plan.service.ts. In order of precedence:
///   1. Calendar Assign: the calendar (or OFF / HOL) picked for that day.
///   2. Holidays: a holiday of the employee's office (or of every office).
///   3. Off Day: a weekly off day of the office, from its effective date.
///   4. Roster: the employee's calendar over a period (fixed or rotational).
/// Days with none of these have no plan; attendance then falls back to the Atten Process rule.

/// A work calendar of HR Governance › Calendar Setup. Times are "HH:MM", 24-hour.
class WorkCalendar {
  const WorkCalendar({required this.id, required this.officeId, required this.name, required this.shortCode, required this.startTime, required this.endTime, this.graceTime, this.lastStartTime});
  final String id;
  final String? officeId;
  final String name;
  final String shortCode;
  final String startTime;
  final String endTime;

  /// Punching in after this is Late.
  final String? graceTime;

  /// Punching in after this is Absent.
  final String? lastStartTime;

  /// Ends the next day (Night 22:00–06:00).
  bool get overnight => minutesOf(endTime) <= minutesOf(startTime);

  /// As the ERP's Calendar column: "Field Forces- G (FF-G)".
  String get label => '$name ($shortCode)';
}

enum PlanKind { work, off, holiday }

class DayPlan {
  const DayPlan.work(WorkCalendar this.calendar)
      : kind = PlanKind.work,
        title = null;
  const DayPlan.off()
      : kind = PlanKind.off,
        calendar = null,
        title = null;
  const DayPlan.holiday(String this.title)
      : kind = PlanKind.holiday,
        calendar = null;
  final PlanKind kind;
  final WorkCalendar? calendar;
  final String? title;
}

int minutesOf(String hhmm) => int.parse(hhmm.substring(0, 2)) * 60 + int.parse(hhmm.substring(3, 5));

final _time = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');
bool isTime(Object? v) => v is String && _time.hasMatch(v);

String isoDay(DateTime d) => d.toIso8601String().substring(0, 10);

/// Every day from [from] to [to] (UTC midnights).
List<DateTime> daysBetween(DateTime from, DateTime to) => [for (var d = from; !d.isAfter(to); d = d.add(const Duration(days: 1))) d];

const _weekdayNames = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

Map _record(Object? v) => v is Map ? v : const {};

/// The calendars of Calendar Setup that have usable times.
Future<List<WorkCalendar>> workCalendars(Query q) async => [
      for (final r in await q("SELECT id, \"officeId\", data FROM hr_policy_records WHERE tab = 'calendar-setup'"))
        if (_record(r['data']) case final d when d['name'] is String && d['shortCode'] is String && isTime(d['startTime']) && isTime(d['endTime']))
          WorkCalendar(
            id: r['id'] as String,
            officeId: r['officeId'] as String?,
            name: d['name'] as String,
            shortCode: (d['shortCode'] as String).trim(),
            startTime: d['startTime'] as String,
            endTime: d['endTime'] as String,
            graceTime: isTime(d['graceTime']) ? d['graceTime'] as String : null,
            lastStartTime: isTime(d['lastStartTime']) ? d['lastStartTime'] as String : null,
          ),
    ];

/// The calendar an office uses for a code: its own first, then an every-office one (codes are case-sensitive).
WorkCalendar? calendarForCode(List<WorkCalendar> calendars, String officeId, String code) {
  final matching = calendars.where((c) => c.shortCode == code.trim());
  return matching.where((c) => c.officeId == officeId).firstOrNull ?? matching.where((c) => c.officeId == null).firstOrNull;
}

WorkCalendar? _calendarForName(List<WorkCalendar> calendars, String officeId, Object? name) {
  if (name is! String) return null;
  final matching = calendars.where((c) => c.name.trim().toLowerCase() == name.trim().toLowerCase());
  return matching.where((c) => c.officeId == officeId).firstOrNull ?? matching.where((c) => c.officeId == null).firstOrNull;
}

/// The plan of one employee for every day of the range, by "YYYY-MM-DD"; days without a plan are left out.
Future<({Map<String, DayPlan> plans, List<WorkCalendar> calendars})> dayPlans(Query q, {required String employeeId, required String officeId, required DateTime from, required DateTime to}) async {
  final plans = <String, DayPlan>{};
  final calendars = await workCalendars(q);
  if (from.isAfter(to)) return (plans: plans, calendars: calendars);
  final years = {'${from.year}', '${to.year}'};
  final assigned = {
    for (final a in await q('SELECT date, code, "calendarId" FROM employee_calendar_days WHERE "employeeId" = @id AND date BETWEEN @from AND @to', {'id': employeeId, 'from': from, 'to': to}))
      isoDay(a['date'] as DateTime): a,
  };
  final policies = await q('''
    SELECT tab, "officeId", "employeeId", "effectiveFrom", "effectiveTo", data FROM hr_policy_records
     WHERE (tab = 'holidays' AND ("officeId" IS NULL OR "officeId" = @office))
        OR (tab = 'off-day' AND ("officeId" IS NULL OR "officeId" = @office) AND "effectiveFrom" <= @to)
        OR (tab = 'roster' AND "employeeId" = @employee AND ("effectiveFrom" IS NULL OR "effectiveFrom" <= @to))''', {'office': officeId, 'employee': employeeId, 'to': to});
  final byId = {for (final c in calendars) c.id: c};

  final holidays = <String, String>{};
  for (final p in policies.where((p) => p['tab'] == 'holidays')) {
    final d = _record(p['data']);
    if (!years.contains('${d['year'] ?? ''}')) continue;
    for (final line in d['holidays'] is List ? d['holidays'] as List : const []) {
      if (line is Map && line['date'] is String) holidays['${p['officeId'] ?? '*'}:${line['date']}'] = line['title'] is String ? line['title'] as String : 'Holiday';
    }
  }
  final offRules = [
    for (final p in policies.where((p) => p['tab'] == 'off-day' && p['effectiveFrom'] != null))
      (officeId: p['officeId'] as String?, from: isoDay(p['effectiveFrom'] as DateTime), days: [for (final d in _record(p['data'])['days'] is List ? _record(p['data'])['days'] as List : const []) '$d']),
  ]..sort((a, b) => b.from.compareTo(a.from));
  final rosters = policies.where((p) => p['tab'] == 'roster').toList();

  for (final date in daysBetween(from, to)) {
    final key = isoDay(date);
    final day = assigned[key];
    final holiday = holidays['$officeId:$key'] ?? holidays['*:$key'];
    if (day != null) {
      final code = (day['code'] as String).trim();
      if (code == 'OFF') {
        plans[key] = const DayPlan.off();
      } else if (code == 'HOL') {
        plans[key] = DayPlan.holiday(holiday ?? 'Holiday');
      } else {
        final calendar = byId[day['calendarId']] ?? calendarForCode(calendars, officeId, code);
        if (calendar != null) plans[key] = DayPlan.work(calendar);
      }
      continue;
    }
    if (holiday != null) {
      plans[key] = DayPlan.holiday(holiday);
      continue;
    }
    final weekday = _weekdayNames[date.weekday - 1];
    final offRule = offRules.where((r) => r.officeId == officeId && r.from.compareTo(key) <= 0).firstOrNull ?? offRules.where((r) => r.officeId == null && r.from.compareTo(key) <= 0).firstOrNull;
    if (offRule != null && offRule.days.contains(weekday)) {
      plans[key] = const DayPlan.off();
      continue;
    }
    String? since(Map<String, dynamic> r) => r['effectiveFrom'] == null ? null : isoDay(r['effectiveFrom'] as DateTime);
    final inForce = rosters.where((r) => (since(r) == null || since(r)!.compareTo(key) <= 0) && (r['effectiveTo'] == null || isoDay(r['effectiveTo'] as DateTime).compareTo(key) >= 0)).toList()
      ..sort((a, b) => (since(b) ?? '').compareTo(since(a) ?? ''));
    final roster = inForce.firstOrNull;
    if (roster != null) {
      final d = _record(roster['data']);
      Object? name = d['calendar'];
      final every = num.tryParse('${d['rotateEveryDays']}') ?? 0;
      if (d['pattern'] == 'Rotational' && d['nextCalendar'] != null && every >= 1 && roster['effectiveFrom'] != null) {
        // Rotational: the calendar for the first block of days, then the next one, alternating.
        final days = date.difference(roster['effectiveFrom'] as DateTime).inDays;
        if ((days ~/ every) % 2 == 1) name = d['nextCalendar'];
      }
      final calendar = _calendarForName(calendars, officeId, name);
      if (calendar != null) plans[key] = DayPlan.work(calendar);
    }
  }
  return (plans: plans, calendars: calendars);
}
