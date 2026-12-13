import '../core/database.dart';
import 'field_day.dart';

/// How a day went, as the ERP's RTM › Attendance (Day Wise) judges it, plus Holiday
/// (the unit's Calendar Setup marks the day off) and Movement (an approved movement
/// application covers a working day without a check-in).
enum DayStatus {
  present('Present'),
  late('Late'),
  halfDay('Half day'),
  absent('Absent'),
  notInYet('Not in yet'),
  leave('Leave'),
  movement('Movement'),
  holiday('Holiday'),
  offDay('Off day'),

  /// A day that has not come yet (and is not planned off).
  upcoming('Upcoming'),

  /// Before joining or after leaving.
  none('');

  const DayStatus(this.label);
  final String label;

  /// Days counted as working days: the employee was expected to work.
  bool get working => this == present || this == late || this == halfDay || this == absent || this == notInYet || this == movement;
}

/// A day of the month with its attendance.
class AttendanceDay {
  AttendanceDay({required this.date, required this.status, this.checkIn, this.checkOut, this.lateMin, this.workMin, this.flags = const [], this.note});

  /// The calendar day (UTC midnight of that date).
  final DateTime date;
  final DayStatus status;

  /// "HH:MM", Dhaka time.
  final String? checkIn;
  final String? checkOut;
  final int? lateMin;
  final int? workMin;

  /// Marks such as "Out of area" or "No check-out", in words.
  final List<String> flags;

  /// The leave type, or why the day is off.
  final String? note;
}

/// One employee's month of attendance.
class AttendanceMonth {
  AttendanceMonth({required this.month, required this.linked, required this.days, required this.today});

  /// The first day of the month (UTC).
  final DateTime month;

  /// False when the login is not linked to an employee.
  final bool linked;
  final List<AttendanceDay> days;

  /// Today in Dhaka, as UTC midnight.
  final DateTime today;

  /// The days up to today, newest first (for the in-out list).
  List<AttendanceDay> get pastDays => [for (final d in days.reversed) if (!d.date.isAfter(today) && d.status != DayStatus.none) d];

  /// Days with status [s] up to today.
  int count(DayStatus s) => days.where((d) => d.status == s && !d.date.isAfter(today)).length;

  /// Working days up to today.
  int get working => days.where((d) => d.status.working && !d.date.isAfter(today)).length;
}

/// Bangladesh keeps +06:00 all year, so a calendar day is a fixed window.
const _dhaka = Duration(hours: 6);

/// Today's date in Dhaka, as UTC midnight.
DateTime dhakaToday([DateTime? now]) {
  final d = (now ?? DateTime.now()).toUtc().add(_dhaka);
  return DateTime.utc(d.year, d.month, d.day);
}

/// "HH:MM" of a moment, Dhaka time.
String dhakaTime(DateTime at) => at.toUtc().add(_dhaka).toIso8601String().substring(11, 16);

int _toMin(String hhmm) => int.parse(hhmm.substring(0, 2)) * 60 + int.parse(hhmm.substring(3, 5));

const _weekdays = ['MONDAY', 'TUESDAY', 'WEDNESDAY', 'THURSDAY', 'FRIDAY', 'SATURDAY', 'SUNDAY'];

/// What the phone recorded on a day.
class DayEvents {
  DateTime? checkIn;
  DateTime? checkOut;
  DateTime? firstVisit;
  DateTime? lastActivity;
  bool outOfArea = false;
}

/// An approved or pending manual check-in / check-out (RTM › Manual Attendance).
class ManualEntry {
  ManualEntry({required this.status, this.checkIn, this.checkOut});
  final String status;
  final String? checkIn;
  final String? checkOut;
}

/// Why a day is not a working day, when it is not.
enum OffReason { leave, holiday, offDay }

/// Judges one day, as the ERP's `judgeDay` (features/rtm/server/attendance.service.ts).
/// [config] is the SR Attendance Config row, or null; [nowTime] is "HH:MM" in Dhaka.
AttendanceDay judgeDay({
  required DateTime date,
  required DateTime today,
  required String nowTime,
  required Map<String, dynamic>? config,
  required String workStartTime,
  required OffReason? off,
  required bool movement,
  required DayEvents events,
  required ManualEntry? manual,
  String? note,
}) {
  final c = config;
  final flags = <String>[];
  final approved = manual?.status == 'APPROVED' ? manual : null;
  if (approved != null) {
    flags.add('Manual entry');
  } else if (manual?.status == 'PENDING') {
    flags.add('Manual entry pending');
  }

  final checkIn = approved?.checkIn ?? (events.checkIn == null ? null : dhakaTime(events.checkIn!));
  var checkOut = approved?.checkOut ?? (events.checkOut == null ? null : dhakaTime(events.checkOut!));
  final outTime = c?['outTime'] as String?;
  final past = date.isBefore(today);

  if (checkIn == null) {
    if (off != null) {
      final status = switch (off) { OffReason.leave => DayStatus.leave, OffReason.holiday => DayStatus.holiday, OffReason.offDay => DayStatus.offDay };
      return AttendanceDay(date: date, status: status, flags: flags, note: note);
    }
    if (movement) return AttendanceDay(date: date, status: DayStatus.movement, flags: flags, note: note);
    // Today, before the day can be called: not in yet.
    final cutoff = (c?['absentAfter'] as String?) ?? outTime ?? '23:59';
    final status = !past && nowTime.compareTo(cutoff) < 0 ? DayStatus.notInYet : DayStatus.absent;
    return AttendanceDay(date: date, status: status, checkOut: checkOut, flags: flags);
  }

  final inMin = _toMin(checkIn);
  final grace = (c?['lateGraceMin'] as int?) ?? 0;
  final start = c != null ? _toMin(c['inTime'] as String) + grace : _toMin(workStartTime);
  final lateMin = inMin > start ? inMin - (c != null ? _toMin(c['inTime'] as String) : start) : null;
  final absentAfter = c?['absentAfter'] as String?;
  final halfDayAfter = c?['halfDayAfter'] as String?;
  final DayStatus status;
  if (absentAfter != null && inMin > _toMin(absentAfter)) {
    status = DayStatus.absent;
  } else if (halfDayAfter != null && inMin > _toMin(halfDayAfter)) {
    status = DayStatus.halfDay;
  } else {
    status = lateMin != null ? DayStatus.late : DayStatus.present;
  }
  if (off != null) flags.add(off == OffReason.leave ? 'Worked on leave' : 'Worked on off day');
  if (events.outOfArea && approved?.checkIn == null) flags.add('Out of area');

  // No check-out: once the day is over, filled in by the config's auto check-out.
  final dayOver = past || (outTime != null && nowTime.compareTo(outTime) >= 0);
  if (checkOut == null && dayOver) {
    final auto = c?['autoCheckOut'];
    if (auto == 'OUT_TIME') {
      checkOut = outTime;
    } else if (auto == 'LAST_ACTIVITY' && events.lastActivity != null && dhakaTime(events.lastActivity!).compareTo(checkIn) > 0) {
      checkOut = dhakaTime(events.lastActivity!);
    }
    flags.add(checkOut != null ? 'Auto check-out' : 'No check-out');
  } else if (checkOut != null && c != null && _toMin(checkOut) < _toMin(c['outTime'] as String) - ((c['earlyLeaveGraceMin'] as int?) ?? 0)) {
    flags.add('Early leave');
  }

  final workMin = checkOut != null && _toMin(checkOut) > inMin ? _toMin(checkOut) - inMin : null;
  final minHours = (c?['minWorkHours'] as num?)?.toDouble();
  if (minHours != null && checkOut != null && (workMin ?? 0) < minHours * 60) flags.add('Short hours');

  final within = c?['firstVisitWithinMin'] as int?;
  if (within != null) {
    if (events.firstVisit != null) {
      if (_toMin(dhakaTime(events.firstVisit!)) > inMin + within) flags.add('Late first visit');
    } else if (dayOver) {
      flags.add('No outlet visit');
    }
  }
  return AttendanceDay(date: date, status: status, checkIn: checkIn, checkOut: checkOut, lateMin: lateMin, workMin: workMin, flags: flags, note: note);
}

/// Reads a month of the signed-in employee's attendance from the ERP database.
class AttendanceMonthApi {
  AttendanceMonthApi(this.db, {required this.userId});
  final Database db;
  final String userId;

  /// [month]: any day of the month wanted.
  Future<AttendanceMonth> load(DateTime month, {DateTime? now}) async {
    try {
      return await _load(month, now ?? DateTime.now());
    } on DbException catch (e) {
      throw AttendanceException(e.message);
    }
  }

  Future<AttendanceMonth> _load(DateTime month, DateTime now) async {
    final q = db.query;
    final first = DateTime.utc(month.year, month.month);
    final last = DateTime.utc(month.year, month.month + 1, 0);
    final today = dhakaToday(now);

    final self = (await q('''
      SELECT e.id, e."officeId", e.designation, e."joiningDate", e."terminationDate", o."businessUnitId"
        FROM employees e JOIN offices o ON o.id = e."officeId"
       WHERE e."userId" = @user''', {'user': userId})).firstOrNull;
    if (self == null) return AttendanceMonth(month: first, linked: false, days: const [], today: today);
    final id = self['id'] as String;
    final unit = self['businessUnitId'] as String;
    final range = {'id': id, 'from': first, 'to': last};

    final visits = await q('''
      SELECT kind::text AS kind, "visitedAt", "outOfArea" FROM rtm_visits
       WHERE "employeeId" = @id AND "visitedAt" >= @start AND "visitedAt" < @end
       ORDER BY "visitedAt"''', {'id': id, 'start': first.subtract(_dhaka), 'end': last.add(const Duration(days: 1)).subtract(_dhaka)});
    final manuals = await q('SELECT date, "checkIn", "checkOut", status::text AS status FROM rtm_attendance_manuals WHERE "employeeId" = @id AND date BETWEEN @from AND @to', range);
    final leaves = await q('''SELECT "fromDate", "toDate", "leaveType" FROM leave_applications WHERE "employeeId" = @id AND status = 'Approved' AND "fromDate" <= @to AND "toDate" >= @from''', range);
    final movements = await q('''SELECT "fromDate", "toDate", "movementType" FROM movement_applications WHERE "employeeId" = @id AND status = 'Approved' AND "fromDate" <= @to AND "toDate" >= @from''', range);
    final srDays = await q('SELECT day, "dayType"::text AS "dayType" FROM rtm_sr_calendar_days WHERE "employeeId" = @id AND day BETWEEN @from AND @to', range);
    final unitDays = await q('SELECT day, "isOffDay" FROM rtm_calendar_days WHERE "businessUnitId" = @unit AND day BETWEEN @from AND @to', {'unit': unit, 'from': first, 'to': last});
    final settings = {
      for (final r in await q('''SELECT key, value FROM rtm_settings WHERE "businessUnitId" = @unit AND key IN ('weeklyHoliday', 'workStartTime')''', {'unit': unit})) r['key'] as String: r['value'] as String,
    };
    final config = await FieldDayApi.configFor(q, self);

    String key(DateTime d) => d.toIso8601String().substring(0, 10);
    final eventsOf = <String, DayEvents>{};
    for (final v in visits) {
      final at = v['visitedAt'] as DateTime;
      final e = eventsOf.putIfAbsent(key(dhakaToday(at)), DayEvents.new);
      switch (v['kind']) {
        case 'CHECK_IN' when e.checkIn == null:
          e.checkIn = at;
          e.outOfArea = v['outOfArea'] == true;
        case 'CHECK_OUT':
          e.checkOut = at;
        case 'VISIT':
          e.firstVisit ??= at;
      }
      e.lastActivity = at;
    }
    final manualOf = {for (final m in manuals) key(m['date'] as DateTime): ManualEntry(status: m['status'] as String, checkIn: m['checkIn'] as String?, checkOut: m['checkOut'] as String?)};
    final srDayOf = {for (final d in srDays) key(d['day'] as DateTime): d['dayType'] as String};
    final unitOffOf = {for (final d in unitDays) key(d['day'] as DateTime): d['isOffDay'] == true};
    String? coveredBy(List<Map<String, dynamic>> rows, DateTime day, String field) {
      for (final r in rows) {
        if (!day.isBefore(r['fromDate'] as DateTime) && !day.isAfter(r['toDate'] as DateTime)) return r[field] as String;
      }
      return null;
    }

    final weeklyHoliday = settings['weeklyHoliday'] ?? 'FRIDAY';
    final workStartTime = settings['workStartTime'] ?? '09:00';
    final joining = self['joiningDate'] as DateTime?;
    final leaving = self['terminationDate'] as DateTime?;
    final nowTime = dhakaTime(now);

    final days = <AttendanceDay>[];
    for (var d = first; !d.isAfter(last); d = d.add(const Duration(days: 1))) {
      if ((joining != null && d.isBefore(joining)) || (leaving != null && d.isAfter(leaving))) {
        days.add(AttendanceDay(date: d, status: DayStatus.none));
        continue;
      }
      // Leave first, then the SR's own calendar, the unit's calendar, the weekly holiday.
      final leaveType = coveredBy(leaves, d, 'leaveType');
      final srDay = srDayOf[key(d)];
      final unitOff = unitOffOf[key(d)];
      final OffReason? off = leaveType != null || srDay == 'LEAVE'
          ? OffReason.leave
          : srDay != null
              ? (srDay == 'WORKING' ? null : OffReason.offDay)
              : unitOff != null
                  ? (unitOff ? OffReason.holiday : null)
                  : (_weekdays[d.weekday - 1] == weeklyHoliday ? OffReason.offDay : null);
      final movementType = coveredBy(movements, d, 'movementType');
      if (d.isAfter(today)) {
        // Days to come show what is planned: leave, holiday, off day or an approved movement.
        final status = switch (off) {
          OffReason.leave => DayStatus.leave,
          OffReason.holiday => DayStatus.holiday,
          OffReason.offDay => DayStatus.offDay,
          null => movementType != null ? DayStatus.movement : DayStatus.upcoming,
        };
        days.add(AttendanceDay(date: d, status: status, note: leaveType ?? movementType));
        continue;
      }
      days.add(judgeDay(
        date: d,
        today: today,
        nowTime: nowTime,
        config: config,
        workStartTime: workStartTime,
        off: off,
        movement: movementType != null,
        events: eventsOf[key(d)] ?? DayEvents(),
        manual: manualOf[key(d)],
        note: leaveType ?? movementType,
      ));
    }
    return AttendanceMonth(month: first, linked: true, days: days, today: today);
  }
}
