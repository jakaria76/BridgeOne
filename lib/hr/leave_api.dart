import '../core/database.dart';
import 'approvals.dart';

/// A leave request that was refused, with the message to show.
class LeaveException implements Exception {
  LeaveException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A leave type the employee may take, from HR Governance › Policies › Leave
/// (or the ERP's built-in list when the office has no Leave policy).
class LeaveType {
  const LeaveType({required this.name, this.quota, this.carryForward = false, this.maxCarryDays, this.noticeDays, this.attachmentAfterDays});
  final String name;

  /// Yearly days; null = not limited.
  final int? quota;
  final bool carryForward;
  final int? maxCarryDays;

  /// Apply at least this many days ahead; null = any time.
  final int? noticeDays;

  /// Longer applications need a supporting document; null = never.
  final int? attachmentAfterDays;
}

/// One leave type's balance for a year.
class LeaveBalance {
  const LeaveBalance({required this.leaveType, required this.quota, required this.carried, required this.taken, required this.pending, required this.remaining});
  final String leaveType;
  final int? quota;
  final int carried;
  final int taken;
  final int pending;

  /// Null when the type is not limited.
  final int? remaining;
}

/// One of the employee's leave applications.
class LeaveApplication {
  const LeaveApplication({
    required this.id,
    required this.reference,
    required this.leaveType,
    required this.fromDate,
    required this.toDate,
    required this.days,
    required this.location,
    required this.reason,
    required this.status,
    required this.appliedAt,
    this.decidedBy,
    this.decidedAt,
    required this.stage,
  });
  final String id;

  /// "LV-2026-2D082C", as the ERP shows it.
  final String reference;
  final String leaveType;
  final DateTime fromDate;
  final DateTime toDate;
  final int days;
  final String location;
  final String reason;

  /// Pending, Approved, Rejected or Cancelled.
  final String status;
  final DateTime appliedAt;
  final String? decidedBy;
  final DateTime? decidedAt;

  /// Where a pending application waits ("Stage 1 of 1: Employee Leave Approval"), else the status.
  final String stage;

  bool get canCancel => status == 'Pending';
}

/// The year's balances and every application.
class LeaveOverview {
  const LeaveOverview({required this.linked, required this.year, required this.types, required this.balances, required this.applications, required this.canApply});
  final bool linked;
  final int year;
  final List<LeaveType> types;
  final List<LeaveBalance> balances;
  final List<LeaveApplication> applications;

  /// False once the employee is inactive or has left.
  final bool canApply;
}

/// What an application would charge, before it is sent.
class LeavePreview {
  const LeavePreview({required this.days, required this.calendarDays, required this.excluded, required this.remaining, required this.problems});
  final int days;
  final int calendarDays;

  /// Dates not charged, with why ("Weekly off", "Holiday").
  final List<(DateTime, String)> excluded;
  final int? remaining;
  final List<String> problems;
}

/// The ERP's built-in leave types (LEAVE_TYPES), used when the office has no Leave policy.
const _defaultTypes = [
  LeaveType(name: 'Casual Leave', quota: 10),
  LeaveType(name: 'Sick Leave', quota: 14),
  LeaveType(name: 'Earned Leave', quota: 18),
  LeaveType(name: 'Maternity Leave', quota: 112),
  LeaveType(name: 'Leave Without Pay'),
];

/// Approval Setup feature of leave applications.
const leaveApprovalFeature = 'Employee Leave';

/// The longest application.
const maxLeaveDays = 180;

const _weekdayNames = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// A calendar day as "YYYY-MM-DD".
String isoDay(DateTime d) => d.toIso8601String().substring(0, 10);

/// Today in Dhaka (+06:00 all year), as UTC midnight.
DateTime _today([DateTime? now]) {
  final d = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 6));
  return DateTime.utc(d.year, d.month, d.day);
}

int? _int(Object? v) {
  final n = v is num ? v : (v is String && v.trim().isNotEmpty ? num.tryParse(v) : null);
  return n?.truncate();
}

bool _truthy(Object? v) => v == true || v == 'true' || v == 'Yes';

/// The signed-in employee's leave, read and written straight in the ERP database with the
/// rules of the ERP's Employee Self Service › Leave (ess.service.ts, leave-movement.service.ts
/// and leave-policy.ts): leave types and quotas from HR policy, balances, working days from
/// the HR day plan, notice, overlap, and the Employee Leave approval pipeline.
class LeaveApi {
  LeaveApi(this.db, {required this.userId, this.now});
  final Database db;
  final String userId;

  /// For tests: the moment taken as "now".
  final DateTime? now;

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DbException catch (e) {
      throw LeaveException(e.message);
    }
  }

  // ── Read ──

  /// This year's balances and the employee's applications.
  Future<LeaveOverview> overview() => _guard(() async {
    final q = db.query;
    final year = _today(now).year;
    final self = await _self(q);
    if (self == null) return LeaveOverview(linked: false, year: year, types: const [], balances: const [], applications: const [], canApply: false);
    final types = await _typesFor(q, self, _balanceDate(year));
    final balances = await _balances(q, self['id'] as String, types, year);
    final rows = await q(
      '''
          SELECT id, "leaveType", "fromDate", "toDate", days, location, reason, status, "createdAt", "decidedByName", "decidedAt"
            FROM leave_applications WHERE "employeeId" = @id
           ORDER BY "fromDate" DESC, "createdAt" DESC LIMIT 200''',
      {'id': self['id']},
    );
    final stageOf = await waitingStages(q, leaveApprovalFeature, [
      for (final r in rows)
        if (r['status'] == 'Pending') r['id'] as String,
    ]);
    final applications = [
      for (final r in rows)
        LeaveApplication(
          id: r['id'] as String,
          reference: 'LV-${(r['createdAt'] as DateTime).toUtc().year}-${(r['id'] as String).substring(0, 6).toUpperCase()}',
          leaveType: r['leaveType'] as String,
          fromDate: r['fromDate'] as DateTime,
          toDate: r['toDate'] as DateTime,
          days: r['days'] as int,
          location: (r['location'] as String?) ?? '',
          reason: r['reason'] as String,
          status: r['status'] as String,
          appliedAt: r['createdAt'] as DateTime,
          decidedBy: r['decidedByName'] as String?,
          decidedAt: r['decidedAt'] as DateTime?,
          stage: r['status'] == 'Pending' ? (stageOf[r['id']] ?? 'Waiting for approval') : r['status'] as String,
        ),
    ];
    return LeaveOverview(linked: true, year: year, types: types, balances: balances, applications: applications, canApply: _canApply(self));
  });

  /// What [leaveType] from [from] to [to] would charge, and anything that stops it.
  Future<LeavePreview> preview(String leaveType, DateTime from, DateTime to) => _guard(() async {
    final q = db.query;
    final self = await _requireSelf(q);
    _checkRange(from, to);
    final rule = await _rule(q, self, leaveType, from);
    final charge = await _chargeable(q, self, rule.name, from, to);
    final balance = (await _balances(q, self['id'] as String, [rule], from.year)).first;
    final overlap = await _overlap(q, self['id'] as String, from, to);
    final problems = <String>[
      if (from.year != to.year) 'A leave cannot cross into the next year. Apply separately for each year.',
      if (charge.days == 0) 'Every selected day is a weekly off or holiday.',
      if (balance.remaining != null && charge.days > balance.remaining!) 'Only ${balance.remaining! < 0 ? 0 : balance.remaining} day(s) of ${rule.name} remain; this needs ${charge.days}.',
      if (overlap != null) 'Overlaps your $overlap.',
      ...?_noticeProblem(rule, from),
      ...?_joiningProblem(self, from),
      ...?_attachmentProblem(rule, charge.days),
    ];
    return LeavePreview(days: charge.days, calendarDays: charge.calendarDays, excluded: charge.excluded, remaining: balance.remaining, problems: problems);
  });

  // ── Write ──

  /// Applies for leave; returns the reference. The ERP's rules apply, checked again under
  /// the same per-employee lock the ERP takes, so two quick submissions cannot both pass.
  Future<String> apply({required String leaveType, required DateTime from, required DateTime to, required String location, required String reason}) => _guard(() async {
    final q = db.query;
    final self = await _requireSelf(q);
    if (!_canApply(self)) throw LeaveException('Your employment record is inactive, so new requests cannot be submitted. Contact HR.');
    reason = reason.trim();
    location = location.trim();
    if (reason.isEmpty) throw LeaveException('Enter a reason.');
    if (reason.length > 500) throw LeaveException('Keep the reason to 500 characters.');
    if (location.length > 150) throw LeaveException('Keep the location to 150 characters.');
    _checkRange(from, to);
    final joining = _joiningProblem(self, from);
    if (joining != null) throw LeaveException(joining.first);
    if (from.year != to.year) throw LeaveException('A leave cannot cross into the next year. Apply separately for each year.');
    final rule = await _rule(q, self, leaveType, from);
    final charge = await _chargeable(q, self, rule.name, from, to);
    if (charge.days == 0) throw LeaveException('Every selected day is a weekly off or holiday, so there is nothing to apply for.');
    final notice = _noticeProblem(rule, from);
    if (notice != null) throw LeaveException(notice.first);
    final attachment = _attachmentProblem(rule, charge.days);
    if (attachment != null) throw LeaveException(attachment.first);

    final employeeId = self['id'] as String;
    final id = await db.inTransaction((t) async {
      await t('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@key))', {'key': 'leave:$employeeId'});
      final overlap = await _overlap(t, employeeId, from, to);
      if (overlap != null) throw LeaveException('These dates overlap $overlap.');
      if (rule.quota != null) {
        final remaining = (await _balances(t, employeeId, [rule], from.year)).first.remaining ?? rule.quota!;
        if (charge.days > remaining) throw LeaveException('Only ${remaining < 0 ? 0 : remaining} day(s) of ${rule.name} remain this year; this application needs ${charge.days}.');
      }
      final row = await t(
        '''
            INSERT INTO leave_applications (id, "employeeId", "leaveType", "fromDate", "toDate", days, location, reason, "createdById", "updatedAt")
            VALUES (gen_random_uuid(), @employee, @type, @from, @to, @days, @location, @reason, @user, now())
            RETURNING id, "createdAt"''',
        {'employee': employeeId, 'type': rule.name, 'from': from, 'to': to, 'days': charge.days, 'location': location.isEmpty ? null : location, 'reason': reason, 'user': userId},
      );
      return row.first;
    });

    final range = '${isoDay(from)} to ${isoDay(to)}';
    await notifyUsers(q, [userId], kind: 'leave', title: '${rule.name} application submitted', body: '${charge.days} day(s), $range. It is waiting for approval.', link: '/employee/leave/history');
    await notifyUsers(
      q,
      await firstApprovers(q, leaveApprovalFeature, businessUnitId: self['businessUnitId'], applicantUserId: userId, withSuper: false),
      kind: 'leave',
      title: 'Leave application to approve: ${rule.name}',
      body: '${self['name']} (${self['employeeCode']}): ${rule.name}, ${charge.days} day(s), $range.',
      link: '/hrm/self-service/leave-movement?leave=${id['id']}',
    );
    return 'LV-${(id['createdAt'] as DateTime).toUtc().year}-${(id['id'] as String).substring(0, 6).toUpperCase()}';
  });

  /// Withdraws a pending application; it is kept as Cancelled and uses no balance.
  Future<void> cancel(String applicationId) => _guard(() async {
    final q = db.query;
    final self = await _requireSelf(q);
    final row = (await q('SELECT status FROM leave_applications WHERE id = @id AND "employeeId" = @employee', {'id': applicationId, 'employee': self['id']})).firstOrNull;
    if (row == null) throw LeaveException('This leave application was not found.');
    if (row['status'] != 'Pending') throw LeaveException('This application is ${(row['status'] as String).toLowerCase()}; only a pending application can be cancelled.');
    await db.inTransaction((t) async {
      final done = await t(
        '''
            UPDATE leave_applications SET status = 'Cancelled', "decidedByName" = @name, "decidedAt" = now(), "updatedAt" = now()
             WHERE id = @id AND status = 'Pending' RETURNING id''',
        {'id': applicationId, 'name': (self['name'] as String).length > 150 ? (self['name'] as String).substring(0, 150) : self['name']},
      );
      if (done.isEmpty) throw LeaveException('This application was decided in the meantime.');
      await t('DELETE FROM document_approvals WHERE feature = @feature AND "documentId" = @id', {'feature': leaveApprovalFeature, 'id': applicationId});
    });
  });

  // ── Rules ──

  Future<Map<String, dynamic>?> _self(Query q) async => (await q(
    '''
        SELECT e.id, e."employeeCode", e.name, e."officeId", e.gender, e."joiningDate", e."terminationDate", e."isActive", o."businessUnitId"
          FROM employees e JOIN offices o ON o.id = e."officeId"
         WHERE e."userId" = @user ORDER BY e."isActive" DESC LIMIT 1''',
    {'user': userId},
  )).firstOrNull;

  Future<Map<String, dynamic>> _requireSelf(Query q) async {
    final self = await _self(q);
    if (self == null) throw LeaveException('Your login is not linked to an employee record yet. Ask HR to link it in Employee › ERP Access.');
    return self;
  }

  /// Employed and active: new applications are allowed.
  bool _canApply(Map<String, dynamic> self) {
    final leaving = self['terminationDate'] as DateTime?;
    return self['isActive'] == true && (leaving == null || !leaving.isBefore(_today(now)));
  }

  void _checkRange(DateTime from, DateTime to) {
    if (to.isBefore(from)) throw LeaveException('To Date cannot be before From Date.');
    if (to.difference(from).inDays + 1 > maxLeaveDays) throw LeaveException('An application can cover at most $maxLeaveDays days.');
  }

  List<String>? _noticeProblem(LeaveType rule, DateTime from) {
    final notice = rule.noticeDays;
    if (notice == null || notice == 0) return null;
    final earliest = _today(now).add(Duration(days: notice));
    return from.isBefore(earliest) ? ['${rule.name} must be applied for at least $notice day(s) in advance (from ${isoDay(earliest)}).'] : null;
  }

  List<String>? _joiningProblem(Map<String, dynamic> self, DateTime from) {
    final joining = self['joiningDate'] as DateTime?;
    return joining != null && from.isBefore(joining) ? ['You joined on ${isoDay(joining)}; leave cannot start before that.'] : null;
  }

  /// Supporting documents go to the ERP's file storage, which the app cannot reach.
  List<String>? _attachmentProblem(LeaveType rule, int days) {
    final after = rule.attachmentAfterDays;
    if (after == null || days <= after) return null;
    return [
      after == 0
          ? '${rule.name} needs a supporting document, which this app cannot attach yet. Apply from the ERP.'
          : '${rule.name} longer than $after day(s) needs a supporting document, which this app cannot attach yet. Apply from the ERP.',
    ];
  }

  /// The day the balance is counted on: today within [year], else its first or last day.
  DateTime _balanceDate(int year) {
    final t = _today(now);
    if (t.year > year) return DateTime.utc(year, 12, 31);
    if (t.year < year) return DateTime.utc(year);
    return t;
  }

  /// HR policy records of [tab] for the office (or every office) in force on [date]:
  /// the office's own first, then the newest.
  Future<List<Map<String, dynamic>>> _policiesInForce(Query q, String tab, String officeId, DateTime date) async {
    final rows = [
      ...await q(
        '''
      SELECT "officeId", "effectiveFrom", data FROM hr_policy_records
       WHERE tab = @tab AND "employeeId" IS NULL AND ("officeId" = @office OR "officeId" IS NULL)
         AND ("effectiveFrom" IS NULL OR "effectiveFrom" <= @date) AND ("effectiveTo" IS NULL OR "effectiveTo" >= @date)''',
        {'tab': tab, 'office': officeId, 'date': date},
      ),
    ];
    rows.sort((a, b) {
      if ((a['officeId'] == null) != (b['officeId'] == null)) return a['officeId'] != null ? -1 : 1;
      final af = a['effectiveFrom'] as DateTime?, bf = b['effectiveFrom'] as DateTime?;
      return (bf == null ? '' : isoDay(bf)).compareTo(af == null ? '' : isoDay(af));
    });
    return rows;
  }

  /// The leave types the employee may take on [date] (leave-policy.ts `leaveTypesFor`).
  Future<List<LeaveType>> _typesFor(Query q, Map<String, dynamic> self, DateTime date) async {
    final officeId = self['officeId'] as String;
    final any = await q('''SELECT count(*) AS n FROM hr_policy_records WHERE tab = 'leave' AND ("officeId" = @office OR "officeId" IS NULL)''', {'office': officeId});
    if ((any.first['n'] as int) == 0) return _defaultTypes;
    final gender = (self['gender'] as String?)?.trim().toLowerCase() ?? '';
    final seen = <String>{};
    final types = <LeaveType>[];
    for (final row in await _policiesInForce(q, 'leave', officeId, date)) {
      final d = row['data'] is Map ? row['data'] as Map : const {};
      final name = d['name'] is String ? (d['name'] as String).trim() : '';
      // The first (office's own, newest) record of a type decides it.
      if (name.isEmpty || !seen.add(name.toLowerCase())) continue;
      final appliesTo = d['gender'] is String ? (d['gender'] as String).trim().toLowerCase() : 'all';
      // Gender-specific types need the employee's gender on record.
      if (appliesTo.isNotEmpty && appliesTo != 'all' && appliesTo != gender) continue;
      types.add(
        LeaveType(
          name: name,
          quota: _int(d['yearlyQuota']),
          carryForward: _truthy(d['carryForward']),
          maxCarryDays: _int(d['maxCarryDays']),
          noticeDays: _int(d['noticeDays']),
          attachmentAfterDays: _int(d['attachmentAfterDays']),
        ),
      );
    }
    types.sort((a, b) => a.name.compareTo(b.name));
    return types;
  }

  Future<LeaveType> _rule(Query q, Map<String, dynamic> self, String leaveType, DateTime from) async {
    final rule = (await _typesFor(q, self, from)).where((t) => t.name.toLowerCase() == leaveType.trim().toLowerCase()).firstOrNull;
    if (rule == null) throw LeaveException('$leaveType is not available to you. Choose another leave type.');
    return rule;
  }

  /// Approved and pending days per leave type (lower case) in [year].
  Future<Map<(String, String), int>> _used(Query q, String employeeId, int year) async {
    final rows = await q(
      '''
      SELECT lower("leaveType") AS type, status, sum(days)::int AS days FROM leave_applications
       WHERE "employeeId" = @id AND status IN ('Pending', 'Approved') AND "fromDate" BETWEEN @from AND @to
       GROUP BY 1, 2''',
      {'id': employeeId, 'from': DateTime.utc(year), 'to': DateTime.utc(year, 12, 31)},
    );
    return {for (final r in rows) (r['type'] as String, r['status'] as String): (r['days'] as int?) ?? 0};
  }

  /// Balances (leave-movement.service.ts `balanceRow`): pending days are held back; types
  /// that carry forward add last year's unused days, up to the policy's maximum.
  Future<List<LeaveBalance>> _balances(Query q, String employeeId, List<LeaveType> types, int year) async {
    final used = await _used(q, employeeId, year);
    final lastYear = await _used(q, employeeId, year - 1);
    return [
      for (final t in types)
        () {
          final key = t.name.toLowerCase();
          final carried = t.carryForward && t.quota != null ? (t.quota! - (lastYear[(key, 'Approved')] ?? 0)).clamp(0, t.maxCarryDays ?? t.quota!) : 0;
          final quota = t.quota == null ? null : t.quota! + carried;
          final taken = used[(key, 'Approved')] ?? 0;
          final pending = used[(key, 'Pending')] ?? 0;
          return LeaveBalance(leaveType: t.name, quota: quota, carried: carried, taken: taken, pending: pending, remaining: quota == null ? null : quota - taken - pending);
        }(),
    ];
  }

  /// "Casual Leave from 2026-12-20 to 2026-12-21" when an open application holds any of these dates.
  Future<String?> _overlap(Query q, String employeeId, DateTime from, DateTime to) async {
    final row = (await q(
      '''
      SELECT "leaveType", "fromDate", "toDate" FROM leave_applications
       WHERE "employeeId" = @id AND status IN ('Pending', 'Approved') AND "fromDate" <= @to AND "toDate" >= @from
       LIMIT 1''',
      {'id': employeeId, 'from': from, 'to': to},
    )).firstOrNull;
    return row == null ? null : '${row['leaveType']} from ${isoDay(row['fromDate'] as DateTime)} to ${isoDay(row['toDate'] as DateTime)}';
  }

  /// Leave days charged for [from]–[to] (leave-policy.ts `chargeableDays`): working days of
  /// the HR day plan. Off days and holidays are not charged unless the Sandwich Leave rule
  /// counts those lying between two charged days. Days without a plan count as working days.
  Future<({int days, int calendarDays, List<(DateTime, String)> excluded})> _chargeable(Query q, Map<String, dynamic> self, String leaveType, DateTime from, DateTime to) async {
    final kinds = await dayKinds(q, self['id'] as String, self['officeId'] as String, from, to);
    final sandwich = (await _policiesInForce(q, 'sandwich-leave', self['officeId'] as String, from)).map((r) => r['data'] is Map ? r['data'] as Map : const {}).where((d) {
      final types = d['leaveTypes'] is String ? (d['leaveTypes'] as String).split(',').map((t) => t.trim().toLowerCase()).where((t) => t.isNotEmpty).toList() : const <String>[];
      return types.isEmpty || types.contains(leaveType.toLowerCase());
    }).firstOrNull;
    final dates = [for (var d = from; !d.isAfter(to); d = d.add(const Duration(days: 1))) d];
    final working = dates.where((d) => kinds[isoDay(d)] == null).toList();
    var days = 0;
    final excluded = <(DateTime, String)>[];
    for (final date in dates) {
      final kind = kinds[isoDay(date)];
      if (kind == null) {
        days++;
        continue;
      }
      final between = working.isNotEmpty && date.isAfter(working.first) && date.isBefore(working.last);
      final counts = between && (kind == 'off' ? _truthy(sandwich?['countOffDays']) : _truthy(sandwich?['countHolidays']));
      if (counts) {
        days++;
      } else {
        excluded.add((date, kind == 'off' ? 'Weekly off' : 'Holiday'));
      }
    }
    return (days: days, calendarDays: dates.length, excluded: excluded);
  }

  /// Off days and holidays of the employee's HR day plan (day-plan.service.ts `dayPlans`),
  /// "YYYY-MM-DD" → "off" or "holiday". Working days (a calendar, a roster or no plan) are left out.
  static Future<Map<String, String>> dayKinds(Query q, String employeeId, String officeId, DateTime from, DateTime to) async {
    final assigned = {
      for (final r in await q('SELECT date, code FROM employee_calendar_days WHERE "employeeId" = @id AND date BETWEEN @from AND @to', {'id': employeeId, 'from': from, 'to': to}))
        isoDay(r['date'] as DateTime): (r['code'] as String).trim(),
    };
    final policies = await q(
      '''
      SELECT tab, "officeId", "effectiveFrom", data FROM hr_policy_records
       WHERE (tab = 'holidays' AND ("officeId" IS NULL OR "officeId" = @office))
          OR (tab = 'off-day' AND ("officeId" IS NULL OR "officeId" = @office) AND "effectiveFrom" <= @to)''',
      {'office': officeId, 'to': to},
    );
    final years = {'${from.year}', '${to.year}'};
    final holidays = <String>{};
    for (final p in policies.where((p) => p['tab'] == 'holidays')) {
      final d = p['data'] is Map ? p['data'] as Map : const {};
      if (!years.contains('${d['year'] ?? ''}')) continue;
      for (final line in d['holidays'] is List ? d['holidays'] as List : const []) {
        if (line is Map && line['date'] is String) holidays.add('${p['officeId'] ?? '*'}:${line['date']}');
      }
    }
    final offRules = [
      for (final p in policies.where((p) => p['tab'] == 'off-day' && p['effectiveFrom'] != null))
        (
          officeId: p['officeId'] as String?,
          from: isoDay(p['effectiveFrom'] as DateTime),
          days: [for (final d in (p['data'] is Map && (p['data'] as Map)['days'] is List ? (p['data'] as Map)['days'] as List : const [])) '$d'],
        ),
    ]..sort((a, b) => b.from.compareTo(a.from));

    final out = <String, String>{};
    for (var d = from; !d.isAfter(to); d = d.add(const Duration(days: 1))) {
      final key = isoDay(d);
      final code = assigned[key];
      if (code != null) {
        // Calendar Assign wins: OFF, HOL, or a calendar (a working day).
        if (code == 'OFF') out[key] = 'off';
        if (code == 'HOL') out[key] = 'holiday';
        continue;
      }
      if (holidays.contains('$officeId:$key') || holidays.contains('*:$key')) {
        out[key] = 'holiday';
        continue;
      }
      final rule = offRules.where((r) => r.officeId == officeId && r.from.compareTo(key) <= 0).firstOrNull ?? offRules.where((r) => r.officeId == null && r.from.compareTo(key) <= 0).firstOrNull;
      if (rule != null && rule.days.contains(_weekdayNames[d.weekday - 1])) out[key] = 'off';
    }
    return out;
  }
}
