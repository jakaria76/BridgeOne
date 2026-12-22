import '../attendance/attendance_month.dart' show dhakaTime, dhakaToday;
import '../core/database.dart';
import '../sales/sales_access.dart';
import 'day_plan.dart' show PlanKind, WorkCalendar, calendarForCode, dayPlans, isoDay, workCalendars;

class PayrollDashboardException implements Exception {
  PayrollDashboardException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The ERP's HR administration pages (hr-access.ts `HR_ADMIN_PAGES`): they show every
/// employee's salary, so whoever has one of them (or the master account) is HR.
const hrAdminPages = [
  '/hrm/attendance',
  '/hrm/calendar-assign',
  '/hrm/overtime',
  '/hrm/payroll',
  '/hrm/payroll-report',
  '/hrm/compensation/salary-disbursement',
  '/hrm/compensation/bonus',
  '/hrm/talent/increment',
  '/hrm/governance/pending-approval',
  '/hrm/governance/settings',
];

/// Me: the signed-in employee's day and service, as the ERP's My Dashboard shows them.
class PayrollMe {
  const PayrollMe({
    required this.name,
    required this.today,
    this.workMin,
    required this.shiftLabel,
    required this.shiftValue,
    required this.joiningDate,
    this.confirmationDate,
    this.supervisor,
    this.lineManager,
  });
  final String name;

  /// Today in Dhaka (UTC midnight).
  final DateTime today;

  /// From the first to the last punch today; null with fewer than two punches.
  final int? workMin;

  /// The calendar's name ("General-G"), else "Shift"; and its hours, or why there are none.
  final String shiftLabel, shiftValue;
  final DateTime joiningDate;
  final DateTime? confirmationDate;
  final String? supervisor, lineManager;
}

/// Present (on time), late and absent: person-days over a period.
class AttendanceSplit {
  const AttendanceSplit({required this.present, required this.late, required this.absent});
  final int present, late, absent;
  int get total => present + late + absent;
}

/// Approved leave and movement on a day.
class LeaveMovementDay {
  const LeaveMovementDay(this.label, this.leave, this.movement);
  final String label;
  final int leave, movement;
}

/// A department's people and what they are paid a month.
class DepartmentPay {
  const DepartmentPay(this.name, this.employees, this.salary);
  final String name;
  final int employees;
  final double salary;
}

/// Management: everyone in the offices the login may see.
class PayrollManagement {
  const PayrollManagement({required this.total, required this.today, required this.attendance, required this.leaveMovement, required this.statuses, required this.departments});

  /// Active employees.
  final int total;
  final DateTime today;

  /// "Today", "Yesterday" and "Last 7 Days".
  final Map<String, AttendanceSplit> attendance;
  final List<LeaveMovementDay> leaveMovement;

  /// Employee type and how many, the most first.
  final List<(String, int)> statuses;

  /// "Unassigned" first, then by name.
  final List<DepartmentPay> departments;
}

/// "1 Years 3 Months 0 Days" from [joining] to [today] (the ERP's `serviceLength`); "N/A" before it.
String serviceLength(DateTime joining, DateTime today) {
  if (joining.isAfter(today)) return 'N/A';
  var years = today.year - joining.year, months = today.month - joining.month, days = today.day - joining.day;
  if (days < 0) {
    months -= 1;
    days += DateTime.utc(today.year, today.month, 0).day;
  }
  if (months < 0) {
    years -= 1;
    months += 12;
  }
  return '$years Years $months Months $days Days';
}

/// A month's pay as the ERP's department analytics counts it: the gross of a gross salary,
/// else the structure's gross.
double monthlySalary({required String? option, num? grossOnly, num? structGross, num? sgGross}) {
  if (option == null) return 0;
  if (option == 'gross') return (grossOnly ?? 0).toDouble();
  final s = (structGross ?? 0).toDouble();
  return s != 0 ? s : (sgGross ?? 0).toDouble();
}

/// HR › Payroll Dashboard, read straight from the ERP database: Me for everyone, and
/// Management (the ERP's Workspace Analytics) for HR.
class PayrollDashboardApi {
  PayrollDashboardApi(this.db, {required this.userId, this.now});
  final Database db;
  final String userId;

  /// For tests: the moment taken as "now".
  final DateTime? now;

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DbException catch (e) {
      throw PayrollDashboardException(e.message);
    }
  }

  /// Whether this login sees Management: the master account, or one of [hrAdminPages].
  Future<bool> isHr() => _guard(() async {
        final access = SalesAccess(db, userId: userId);
        if ((await access.actionsOn(hrAdminPages)).values.any((a) => a.contains('view'))) return true;
        return access.may(hrAdminPages.first, 'view');
      });

  /// Null when the login is not linked to an employee.
  Future<PayrollMe?> me() => _guard(() async {
        final q = db.query;
        final e = (await q('''
          SELECT id, name, "officeId", "joiningDate", "confirmationDate", NULLIF(btrim(supervisor), '') AS supervisor, NULLIF(btrim("lineManager"), '') AS "lineManager"
            FROM employees WHERE "userId" = @user ORDER BY "isActive" DESC LIMIT 1''', {'user': userId})).firstOrNull;
        if (e == null) return null;
        final today = dhakaToday(now);
        final start = today.subtract(const Duration(hours: 6));
        final punches = (await q('''
          SELECT min("punchTime") AS first, max("punchTime") AS last, count(*)::int AS n FROM attendance_punches
           WHERE "employeeId" = @id AND "punchTime" >= @from AND "punchTime" < @to''', {'id': e['id'], 'from': start, 'to': start.add(const Duration(days: 1))})).first;
        int? workMin;
        if (((punches['n'] as int?) ?? 0) >= 2) {
          final minutes = (punches['last'] as DateTime).difference(punches['first'] as DateTime).inMinutes;
          workMin = minutes > 0 ? minutes : null;
        }
        final plan = (await dayPlans(q, employeeId: e['id'] as String, officeId: e['officeId'] as String, from: today, to: today)).plans[isoDay(today)];
        final (label, value) = switch (plan?.kind) {
          PlanKind.work => (plan!.calendar!.name, '${clock12(plan.calendar!.startTime)} - ${clock12(plan.calendar!.endTime)}'),
          PlanKind.off => ('Shift', 'Weekly Off'),
          PlanKind.holiday => ('Shift', plan!.title ?? 'Holiday'),
          null => ('Shift', 'Not assigned'),
        };
        return PayrollMe(
          name: (e['name'] as String).trim(),
          today: today,
          workMin: workMin,
          shiftLabel: label,
          shiftValue: value,
          joiningDate: e['joiningDate'] as DateTime,
          confirmationDate: e['confirmationDate'] as DateTime?,
          supervisor: e['supervisor'] as String?,
          lineManager: e['lineManager'] as String?,
        );
      });

  /// Everyone active in the offices the login may see (hr-access.ts `officeScope`). Only HR.
  Future<PayrollManagement> management() => _guard(() async {
        if (!await isHr()) throw PayrollDashboardException('Only HR can open payroll and HR administration.');
        final q = db.query;
        final offices = await SalesAccess(db, userId: userId).officeAccess();
        final employees = await q('''
          SELECT e.id, e."officeId"::text AS office, NULLIF(btrim(e.department), '') AS department, NULLIF(btrim(e."employeeType"), '') AS type,
                 s."salaryOption" AS option, s."grossOnly"::float8 AS "grossOnly", s."structGross"::float8 AS "structGross", s."sgGross"::float8 AS "sgGross"
            FROM employees e LEFT JOIN employee_salaries s ON s."employeeId" = e.id
           WHERE e."isActive" ${offices == null ? '' : 'AND e."officeId"::text = ANY(@offices::text[])'}''', {'offices': ?offices});
        final officeOf = {for (final e in employees) e['id'] as String: e['office'] as String?};
        final ids = officeOf.keys.toSet();
        final today = dhakaToday(now);
        final week = today.subtract(const Duration(days: 6));

        // The first punch of each employee on each Dhaka day of the last 7 days.
        final firsts = <String, Map<String, DateTime>>{};
        for (final r in await q('''
          SELECT "employeeId"::text AS id, (("punchTime" AT TIME ZONE 'Asia/Dhaka')::date) AS day, min("punchTime") AS first FROM attendance_punches
           WHERE "employeeId" IS NOT NULL AND "punchTime" >= @from AND "punchTime" < @to GROUP BY 1, 2''', {'from': week.subtract(const Duration(hours: 6)), 'to': today.add(const Duration(hours: 18))})) {
          if (!ids.contains(r['id'])) continue;
          (firsts[isoDay(r['day'] as DateTime)] ??= {})[r['id'] as String] = r['first'] as DateTime;
        }
        // The calendar each one was given for the day: punching in after its grace time is Late.
        final list = await workCalendars(q);
        final calendars = {for (final c in list) c.id: c};
        final assigned = <String, WorkCalendar>{};
        for (final r in await q('SELECT "employeeId"::text AS id, date, code, "calendarId"::text AS calendar FROM employee_calendar_days WHERE date BETWEEN @from AND @to', {'from': week, 'to': today})) {
          final office = officeOf[r['id']];
          final code = ((r['code'] as String?) ?? '').trim();
          if (office == null || code == 'OFF' || code == 'HOL') continue;
          final c = calendars[r['calendar']] ?? calendarForCode(list, office, code);
          if (c != null) assigned['${r['id']}|${isoDay(r['date'] as DateTime)}'] = c;
        }
        AttendanceSplit split(List<DateTime> days) {
          var present = 0, late = 0;
          for (final day in days) {
            for (final MapEntry(key: id, value: first) in (firsts[isoDay(day)] ?? const <String, DateTime>{}).entries) {
              final c = assigned['$id|${isoDay(day)}'];
              final limit = c?.graceTime ?? c?.startTime;
              if (limit != null && !c!.overnight && dhakaTime(first).compareTo(limit) > 0) {
                late++;
              } else {
                present++;
              }
            }
          }
          return AttendanceSplit(present: present, late: late, absent: (ids.length * days.length - present - late).clamp(0, 1 << 30));
        }

        // Approved leave and movement around today.
        final yesterday = today.subtract(const Duration(days: 1)), tomorrow = today.add(const Duration(days: 1));
        Future<int Function(DateTime)> holding(String table) async {
          final rows = [
            for (final r in await q('SELECT "employeeId"::text AS id, "fromDate", "toDate" FROM $table WHERE status = \'Approved\' AND "fromDate" <= @to AND "toDate" >= @from', {'from': yesterday, 'to': tomorrow}))
              if (ids.contains(r['id'])) r,
          ];
          return (day) => {for (final r in rows) if (!(r['fromDate'] as DateTime).isAfter(day) && !(r['toDate'] as DateTime).isBefore(day)) r['id']}.length;
        }

        final leave = await holding('leave_applications'), movement = await holding('movement_applications');

        final types = <String, int>{};
        final departments = <String, (int, double)>{};
        for (final e in employees) {
          final type = (e['type'] as String?) ?? 'Not specified';
          types[type] = (types[type] ?? 0) + 1;
          final dept = (e['department'] as String?) ?? 'Unassigned';
          final (n, pay) = departments[dept] ?? (0, 0.0);
          departments[dept] = (n + 1, pay + monthlySalary(option: e['option'] as String?, grossOnly: e['grossOnly'] as num?, structGross: e['structGross'] as num?, sgGross: e['sgGross'] as num?));
        }
        final names = departments.keys.toList()
          ..sort((a, b) {
            if ((a == 'Unassigned') != (b == 'Unassigned')) return a == 'Unassigned' ? -1 : 1;
            return a.toLowerCase().compareTo(b.toLowerCase());
          });

        return PayrollManagement(
          total: ids.length,
          today: today,
          attendance: {
            'Today': split([today]),
            'Yesterday': split([yesterday]),
            'Last 7 Days': split([for (var d = week; !d.isAfter(today); d = d.add(const Duration(days: 1))) d]),
          },
          leaveMovement: [for (final (label, day) in [('Today', today), ('Tomorrow', tomorrow), ('Yesterday', yesterday)]) LeaveMovementDay(label, leave(day), movement(day))],
          statuses: types.entries.map((e) => (e.key, e.value)).toList()..sort((a, b) => b.$2.compareTo(a.$2)),
          departments: [for (final n in names) DepartmentPay(n, departments[n]!.$1, departments[n]!.$2)],
        );
      });
}

/// "09:00" → "9:00 AM".
String clock12(String hhmm) {
  final h = int.parse(hhmm.substring(0, 2)), m = hhmm.substring(3, 5);
  return '${h % 12 == 0 ? 12 : h % 12}:$m ${h < 12 ? 'AM' : 'PM'}';
}
