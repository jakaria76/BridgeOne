import '../core/database.dart';
import 'workspace_access.dart';
import 'approvals.dart';
import 'day_plan.dart';

/// Daily Attendance could not be read or a change could not be asked for, with the message to show.
class DailyAttendanceException implements Exception {
  DailyAttendanceException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The statuses an employee may ask for (the ERP's ADJUSTABLE_STATUSES).
const adjustableStatuses = ['Present', 'Late', 'Absent', 'Leave', 'Offday', 'Holiday'];

/// The statuses a day can show; "Pending" is today before any punch.
const dayStatuses = ['Present', 'Late', 'Absent', 'Leave', 'Offday', 'Holiday', 'Pending'];

/// Approval Setup feature that decides attendance changes.
const attendanceApprovalFeature = 'Employee Attendance';

/// How far back an employee may ask for a change (the ERP's SELF_REQUEST_DAYS).
const selfRequestDays = 60;

/// Longest range read at once (the ERP's limit).
const maxRangeDays = 93;

/// A punch: from a fingerprint device, or a check-in / check-out in this app.
class Punch {
  const Punch({required this.at, this.device, this.latitude, this.longitude});
  final DateTime at;

  /// The device's name; null for the app.
  final String? device;
  final double? latitude;
  final double? longitude;

  bool get fromApp => device == null;
}

/// An attendance change asked for (attendance_adjustments).
class AttendanceRequest {
  const AttendanceRequest({required this.id, required this.requestedStatus, required this.status, required this.createdAt, this.originalStatus, this.inTime, this.outTime, this.remarks, this.decidedBy});
  final String id;
  final String? originalStatus;
  final String requestedStatus;
  final String? inTime;
  final String? outTime;
  final String? remarks;

  /// Pending or Approved.
  final String status;
  final DateTime createdAt;
  final String? decidedBy;
}

/// One day of the employee's attendance, as HR sees it in Daily Attendance.
class AttendanceDayRow {
  AttendanceDayRow({required this.date, required this.calendar, required this.status, this.inTime, this.outTime, this.inPunch, this.outPunch, this.remarks, this.canEdit = false});
  final DateTime date;

  /// "Field Forces- G (FF-G)", Weekly Off, Holiday or Not assigned.
  String calendar;
  String status;

  /// "08:29 AM".
  String? inTime;
  String? outTime;
  final Punch? inPunch;
  final Punch? outPunch;
  String? remarks;

  /// The newest approved change (it set the status) and the newest pending one.
  AttendanceRequest? approved;
  AttendanceRequest? pending;

  /// Whether the employee may ask to change this day.
  bool canEdit;

  /// Times recorded by a punch cannot be changed.
  bool get inLocked => inPunch != null;
  bool get outLocked => outPunch != null;
}

class DailyAttendance {
  const DailyAttendance({required this.linked, required this.from, required this.to, required this.rows, this.employeeName, this.employeeCode});
  final bool linked;
  final String? employeeName;
  final String? employeeCode;
  final DateTime from;
  final DateTime to;

  /// Newest first.
  final List<AttendanceDayRow> rows;
}

/// HR › Daily Attendance: the signed-in employee's days, built with the ERP's own rules
/// (features/hrm/attendance/services/attendance.service.ts and Self Service's
/// ess-attendance.service.ts): the day plan (Calendar Assign, Holidays, Off Day, Roster),
/// punches rated against the day's calendar (grace → Late, last start → Absent) or else
/// the Atten Process rule, night calendars, approved changes applied and pending ones shown.
/// Punches are the fingerprint devices' and, for field staff, this app's check-in and
/// check-out. Changes are asked for as the ERP's Self Service does (attendance_adjustments,
/// approved through "Employee Attendance").
class DailyAttendanceApi {
  DailyAttendanceApi(this.db, {required this.userId, required this.userName, this.now});
  final Database db;
  final String userId;
  final String userName;

  /// The time now; tests fix it.
  final DateTime? now;

  static const _dhaka = Duration(hours: 6);
  DateTime _local(DateTime t) => t.toUtc().add(_dhaka);
  String _dayOf(DateTime t) => isoDay(_local(t));
  String _hhmm(DateTime t) {
    final l = _local(t);
    return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
  }

  /// "08:29 AM", as the ERP's attendance table writes times.
  String clock(DateTime t) {
    final l = _local(t);
    final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
    return '${h.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')} ${l.hour < 12 ? 'AM' : 'PM'}';
  }

  /// Today in Dhaka, as a date.
  DateTime get today {
    final l = _local(now ?? DateTime.now());
    return DateTime.utc(l.year, l.month, l.day);
  }

  static DateTime _date(DateTime d) => DateTime.utc(d.year, d.month, d.day);

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DbException catch (e) {
      throw DailyAttendanceException(e.message);
    }
  }

  Future<Map<String, dynamic>?> _self(Query q) async => (await q('''
        SELECT e.id, e."employeeCode", e.name, e."officeId", e."isActive", e."joiningDate", e."terminationDate", o."businessUnitId"
          FROM employees e JOIN offices o ON o.id = e."officeId"
         WHERE e."userId" = @user ORDER BY e."isActive" DESC LIMIT 1''', {'user': userId})).firstOrNull;

  /// The days from [from] to [to] (default: the last 30 days), newest first, optionally of one status.
  Future<DailyAttendance> load({DateTime? from, DateTime? to, String status = 'All'}) => _guard(() async {
        final today = this.today;
        to = _date(to ?? today);
        from = _date(from ?? today.subtract(const Duration(days: 30)));
        if (from!.isAfter(to!)) throw DailyAttendanceException('The From Date must be on or before the To Date.');
        if (to!.difference(from!).inDays + 1 > maxRangeDays) throw DailyAttendanceException('Choose at most $maxRangeDays days at a time.');
        final self = await _self(db.query);
        if (self == null) return DailyAttendance(linked: false, from: from!, to: to!, rows: const []);
        final rows = await _days(db.query, self, from!, to!);
        final wanted = status == 'All' ? rows : rows.where((r) => r.status == status).toList();
        return DailyAttendance(linked: true, employeeName: self['name'] as String, employeeCode: self['employeeCode'] as String, from: from!, to: to!, rows: wanted.reversed.toList());
      });

  /// The Atten Process rule in force on [date]: the office's own, else every office's, else the default.
  static ({String lateAfter, String absentAfter}) _ruleFor(List<Map<String, dynamic>> rules, String officeId, String date) {
    String from(Map<String, dynamic> r) => r['effectiveFrom'] == null ? '' : isoDay(r['effectiveFrom'] as DateTime);
    final inForce = rules.where((r) => from(r).compareTo(date) <= 0 && (r['effectiveTo'] == null || isoDay(r['effectiveTo'] as DateTime).compareTo(date) >= 0)).toList()
      ..sort((a, b) => from(b).compareTo(from(a)));
    final pick = inForce.where((r) => r['officeId'] == officeId).firstOrNull ?? inForce.where((r) => r['officeId'] == null).firstOrNull;
    final d = pick?['data'] as Map?;
    return d == null ? (lateAfter: '09:25', absentAfter: '12:00') : (lateAfter: d['lateAfter'] as String, absentAfter: d['absentAfter'] as String);
  }

  /// Present, Late or Absent against a calendar (night calendars compare from 4 h before the start).
  String _calendarStatus(DateTime first, WorkCalendar c, ({String lateAfter, String absentAfter}) rule) {
    final lateAfter = c.graceTime ?? rule.lateAfter;
    final absentAfter = c.lastStartTime ?? rule.absentAfter;
    final base = c.overnight ? (minutesOf(c.startTime) - 240 + 1440) % 1440 : 0;
    int rel(int m) => (m - base + 1440) % 1440;
    final at = rel(minutesOf(_hhmm(first)));
    if (at > rel(minutesOf(absentAfter))) return 'Absent';
    if (at > rel(minutesOf(lateAfter))) return 'Late';
    return 'Present';
  }

  Future<List<AttendanceDayRow>> _days(Query q, Map<String, dynamic> self, DateTime from, DateTime to) async {
    final today = this.today;
    final employeeId = self['id'] as String, officeId = self['officeId'] as String;
    // Only days the employee worked here, and no day that has not come.
    final joined = self['joiningDate'] is DateTime ? _date(self['joiningDate'] as DateTime) : null;
    final left = self['terminationDate'] is DateTime ? _date(self['terminationDate'] as DateTime) : null;
    final start = joined != null && joined.isAfter(from) ? joined : from;
    var end = left != null && left.isBefore(to) ? left : to;
    if (end.isAfter(today)) end = today;
    if (start.isAfter(end)) return [];

    final dayBefore = start.subtract(const Duration(days: 1)), dayAfter = end.add(const Duration(days: 1));
    final plan = await dayPlans(q, employeeId: employeeId, officeId: officeId, from: dayBefore, to: dayAfter);
    final plans = plan.plans;
    final rules = [
      for (final r in await q('''SELECT "officeId", "effectiveFrom", "effectiveTo", data FROM hr_policy_records
                                  WHERE tab = 'attendance-process' AND ("effectiveFrom" IS NULL OR "effectiveFrom" <= @to)''', {'to': end}))
        if (r['data'] is Map && isTime((r['data'] as Map)['lateAfter']) && isTime((r['data'] as Map)['absentAfter'])) r,
    ];

    // Punches two days either side (time zones, night calendars).
    final window = {'id': employeeId, 'from': start.subtract(const Duration(days: 2)), 'to': end.add(const Duration(days: 2))};
    final punches = <Punch>[
      for (final p in await q('''SELECT p."punchTime", d.name AS device FROM attendance_punches p JOIN attendance_devices d ON d.id = p."deviceId"
                                  WHERE p."employeeId" = @id AND p."punchTime" >= @from AND p."punchTime" < @to''', window))
        Punch(at: p['punchTime'] as DateTime, device: p['device'] as String),
      for (final v in await q('''SELECT "visitedAt", latitude::float8 AS latitude, longitude::float8 AS longitude FROM rtm_visits
                                  WHERE "employeeId" = @id AND kind::text IN ('CHECK_IN', 'CHECK_OUT') AND "visitedAt" >= @from AND "visitedAt" < @to''', window))
        Punch(at: v['visitedAt'] as DateTime, latitude: v['latitude'] as double?, longitude: v['longitude'] as double?),
    ]..sort((a, b) => a.at.compareTo(b.at));
    final byDay = <String, List<Punch>>{};
    for (final p in punches) {
      (byDay[_dayOf(p.at)] ??= []).add(p);
    }

    // Night calendars: the next morning's punches (until 4 h after the end, and an hour
    // before that day's own shift) belong to the night they started.
    for (final date in daysBetween(dayBefore, end)) {
      final key = isoDay(date), p = plans[key];
      if (p?.kind != PlanKind.work || !p!.calendar!.overnight) continue;
      final next = isoDay(date.add(const Duration(days: 1)));
      final nextPlan = plans[next];
      var cutoff = [minutesOf(p.calendar!.endTime) + 240, 12 * 60].reduce((a, b) => a < b ? a : b);
      if (nextPlan?.kind == PlanKind.work && !nextPlan!.calendar!.overnight) cutoff = [cutoff, minutesOf(nextPlan.calendar!.startTime) - 60].reduce((a, b) => a < b ? a : b);
      final morning = byDay[next] ?? const <Punch>[];
      final moved = morning.where((x) => minutesOf(_hhmm(x.at)) <= cutoff).toList();
      if (moved.isEmpty) continue;
      byDay[key] = [...?byDay[key], ...moved];
      final rest = morning.where((x) => !moved.contains(x)).toList();
      if (rest.isEmpty) {
        byDay.remove(next);
      } else {
        byDay[next] = rest;
      }
    }

    String label(DayPlan? p) => p == null ? 'Not assigned' : (p.kind == PlanKind.off ? 'Weekly Off' : (p.kind == PlanKind.holiday ? 'Holiday' : p.calendar!.label));
    final earliest = today.subtract(const Duration(days: selfRequestDays));
    bool editable(DateTime d) => self['isActive'] == true && !d.isAfter(today) && !d.isBefore(earliest);

    final rows = <String, AttendanceDayRow>{};
    for (final date in daysBetween(start, end)) {
      final key = isoDay(date);
      final times = byDay[key] ?? const <Punch>[];
      final p = plans[key];
      if (times.isEmpty && p == null) continue;
      final first = times.firstOrNull, last = times.length > 1 ? times.last : null;
      String status;
      String? remarks = times.length > 2 ? '${times.length} punches' : null;
      if (p?.kind == PlanKind.off) {
        status = 'Offday';
        if (first != null) remarks = 'Punched on an off day';
      } else if (p?.kind == PlanKind.holiday) {
        status = 'Holiday';
        remarks = first != null ? 'Punched on a holiday (${p!.title})' : p!.title;
      } else if (first == null) {
        status = 'Absent';
        remarks = 'No punch';
      } else if (p?.kind == PlanKind.work) {
        status = _calendarStatus(first.at, p!.calendar!, _ruleFor(rules, officeId, key));
      } else {
        final rule = _ruleFor(rules, officeId, key), at = _hhmm(first.at);
        status = at.compareTo(rule.absentAfter) > 0 ? 'Absent' : (at.compareTo(rule.lateAfter) > 0 ? 'Late' : 'Present');
      }
      rows[key] = AttendanceDayRow(
        date: date,
        calendar: label(p),
        status: status,
        inTime: first == null ? null : clock(first.at),
        outTime: last == null ? null : clock(last.at),
        inPunch: first,
        outPunch: last,
        remarks: remarks,
        canEdit: editable(date),
      );
    }

    // Changes: the newest approved one sets the status (punched times stay); a pending one is shown.
    for (final a in await q('''
        SELECT id, date, "originalStatus", "requestedStatus", "inTime", "outTime", remarks, status, "createdAt", "decidedByName"
          FROM attendance_adjustments WHERE "employeeId" = @id AND date BETWEEN @from AND @to AND status IN ('Pending', 'Approved')
         ORDER BY "createdAt" ASC''', {'id': employeeId, 'from': start, 'to': end})) {
      final date = _date(a['date'] as DateTime), key = isoDay(date);
      final request = AttendanceRequest(
        id: a['id'] as String,
        originalStatus: a['originalStatus'] as String?,
        requestedStatus: a['requestedStatus'] as String,
        inTime: a['inTime'] as String?,
        outTime: a['outTime'] as String?,
        remarks: a['remarks'] as String?,
        status: a['status'] as String,
        createdAt: a['createdAt'] as DateTime,
        decidedBy: a['decidedByName'] as String?,
      );
      final row = rows[key] ??= AttendanceDayRow(date: date, calendar: label(plans[key]), status: 'Absent', canEdit: editable(date));
      if (request.status == 'Approved') {
        row
          ..approved = request
          ..status = request.requestedStatus
          ..inTime = row.inLocked ? row.inTime : (request.inTime ?? row.inTime)
          ..outTime = row.outLocked ? row.outTime : (request.outTime ?? row.outTime)
          ..remarks = request.remarks ?? row.remarks;
      } else {
        row.pending = request;
      }
    }

    // As Self Service shows it: approved leave covers a working day without a punch, and
    // today without a punch is not an absence yet.
    final leaves = await q('''
      SELECT "fromDate", "toDate" FROM leave_applications
       WHERE "employeeId" = @id AND status = 'Approved' AND "fromDate" <= @to AND "toDate" >= @from''', {'id': employeeId, 'from': start, 'to': end});
    bool onLeave(DateTime d) => leaves.any((l) => !_date(l['fromDate'] as DateTime).isAfter(d) && !_date(l['toDate'] as DateTime).isBefore(d));
    for (final row in rows.values) {
      if (row.status == 'Absent' && row.inTime == null && row.approved == null && onLeave(row.date)) row.status = 'Leave';
      if (row.date == today && row.status == 'Absent' && row.inTime == null && row.approved == null) row.status = 'Pending';
    }
    return rows.values.toList()..sort((a, b) => a.date.compareTo(b.date));
  }

  /// "09:05" or "9:05 am" → "09:05 AM"; null when empty.
  static String? to12h(String? value) {
    final raw = value?.trim() ?? '';
    if (raw.isEmpty) return null;
    final m24 = RegExp(r'^([01]?\d|2[0-3]):([0-5]\d)$').firstMatch(raw);
    if (m24 != null) {
      final h = int.parse(m24[1]!);
      return '${((h + 11) % 12 + 1).toString().padLeft(2, '0')}:${m24[2]} ${h < 12 ? 'AM' : 'PM'}';
    }
    final m12 = RegExp(r'^(\d{1,2}):([0-5]\d)\s*(AM|PM)$', caseSensitive: false).firstMatch(raw);
    if (m12 != null && int.parse(m12[1]!) >= 1 && int.parse(m12[1]!) <= 12) return '${int.parse(m12[1]!).toString().padLeft(2, '0')}:${m12[2]} ${m12[3]!.toUpperCase()}';
    throw DailyAttendanceException('Enter the time as 09:05 AM.');
  }

  /// Asks HR to change the day [date] to [requestedStatus], as the ERP's Self Service does:
  /// today or the last 60 days, with a reason; a punched time cannot be changed. A pending
  /// request for the day is replaced (its approval starts over).
  Future<void> requestChange({required DateTime date, required String requestedStatus, required String remarks, String? inTime, String? outTime}) => _guard(() async {
        final refusal = await workspaceRefusal(db, userId, const ['/employee/daily-attendance', '/employee/attendance'], 'attendance');
        if (refusal != null) throw DailyAttendanceException(refusal);
        date = _date(date);
        final today = this.today;
        if (date.isAfter(today)) throw DailyAttendanceException('You can only ask to change today or an earlier day.');
        if (date.isBefore(today.subtract(const Duration(days: selfRequestDays)))) throw DailyAttendanceException('You can only ask to change the last $selfRequestDays days.');
        if (!adjustableStatuses.contains(requestedStatus)) throw DailyAttendanceException('Choose the status to change to.');
        final reason = remarks.trim();
        if (reason.isEmpty) throw DailyAttendanceException('Enter the reason for the change.');
        var inAt = to12h(inTime), outAt = to12h(outTime);

        final q = db.query;
        final self = await _self(q);
        if (self == null) throw DailyAttendanceException('No employee record is linked to your account. Ask HR to link your login to your employee record.');
        if (self['isActive'] != true) throw DailyAttendanceException('Your employment record is inactive. Contact HR.');
        // The current status is read here, never taken from the screen.
        final current = (await _days(q, self, date, date)).firstOrNull;
        if (current != null && current.inLocked) {
          if (inAt != null && inAt != current.inTime) throw DailyAttendanceException('In-Time (${current.inTime}) was recorded by a punch and cannot be changed.');
          inAt = null;
        }
        if (current != null && current.outLocked) {
          if (outAt != null && outAt != current.outTime) throw DailyAttendanceException('Out-Time (${current.outTime}) was recorded by a punch and cannot be changed.');
          outAt = null;
        }
        if (current != null && current.status == requestedStatus && inAt == null && outAt == null) {
          throw DailyAttendanceException('Your attendance on this day is already $requestedStatus.');
        }
        final original = current == null ? null : (current.status == 'Pending' ? 'Absent' : current.status);
        final values = {
          'employee': self['id'],
          'date': date,
          'requested': requestedStatus,
          'original': original,
          'in': inAt,
          'out': outAt,
          'remarks': reason.length > 500 ? reason.substring(0, 500) : reason,
          'user': userId,
          'by': userName.length > 150 ? userName.substring(0, 150) : userName,
        };
        await db.inTransaction((t) async {
          await t('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@key))', {'key': 'attendance:${self['id']}:${isoDay(date)}'});
          final pending = (await t('''SELECT id FROM attendance_adjustments WHERE "employeeId" = @employee AND date = @date AND status = 'Pending' LIMIT 1''', values)).firstOrNull;
          if (pending != null) {
            await t('DELETE FROM document_approvals WHERE feature = @feature AND "documentId" = @id', {'feature': attendanceApprovalFeature, 'id': pending['id']});
            await t('''
              UPDATE attendance_adjustments SET "requestedStatus" = @requested, "originalStatus" = @original, "inTime" = @in, "outTime" = @out,
                     remarks = @remarks, "createdById" = @user, "createdByName" = @by, "updatedAt" = now()
               WHERE id = @id''', {...values, 'id': pending['id']});
          } else {
            await t('''
              INSERT INTO attendance_adjustments (id, "employeeId", date, "originalStatus", "requestedStatus", "inTime", "outTime", remarks, status, "createdById", "createdByName", "updatedAt")
              VALUES (gen_random_uuid(), @employee, @date, @original, @requested, @in, @out, @remarks, 'Pending', @user, @by, now())''', values);
          }
        });
        final day = isoDay(date);
        await notifyUsers(q, await firstApprovers(q, attendanceApprovalFeature, businessUnitId: self['businessUnitId'], applicantUserId: userId, withSuper: false),
            kind: 'attendance', title: 'Attendance correction to approve', body: '${self['name']} (${self['employeeCode']}): $day, ${original ?? 'no record'} → $requestedStatus. $reason', link: '/hrm/governance/pending-approval?kind=attendance');
      });

  /// Withdraws the employee's own pending request.
  Future<void> withdraw(String requestId) => _guard(() async {
        final self = await _self(db.query);
        if (self == null) throw DailyAttendanceException('No employee record is linked to your account.');
        await db.inTransaction((t) async {
          final gone = await t('''DELETE FROM attendance_adjustments WHERE id = @id AND "employeeId" = @employee AND status = 'Pending' RETURNING id''', {'id': requestId, 'employee': self['id']});
          if (gone.isEmpty) throw DailyAttendanceException('Only a pending request can be withdrawn.');
          await t('DELETE FROM document_approvals WHERE feature = @feature AND "documentId" = @id', {'feature': attendanceApprovalFeature, 'id': requestId});
        });
      });
}
