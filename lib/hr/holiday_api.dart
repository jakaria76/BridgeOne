import '../core/database.dart';

/// Holidays & Policy could not be read, with the message to show.
class HolidayException implements Exception {
  HolidayException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// One holiday (a line of a holiday group).
class Holiday {
  const Holiday({required this.date, required this.title, required this.type, required this.group});
  final DateTime date;
  final String title;

  /// Public, Religious, Company or Optional.
  final String type;
  final String group;
}

/// A written HR policy.
class HrPolicy {
  const HrPolicy({required this.id, required this.name, required this.category, required this.description, this.effectiveFrom, this.office, this.assigned = false});
  final String id;
  final String name;
  final String category;
  final String description;
  final DateTime? effectiveFrom;

  /// The office it is for; null for every office.
  final String? office;

  /// Given to this employee by HR (Employee Assign).
  final bool assigned;
}

class HolidaysAndPolicy {
  const HolidaysAndPolicy({required this.linked, required this.year, required this.years, required this.holidays, required this.policies, required this.weeklyOff, this.office});
  final bool linked;
  final int year;

  /// Years that have holidays, for the year picker (always with this year).
  final List<int> years;
  final List<Holiday> holidays;
  final List<HrPolicy> policies;

  /// Weekly off days, e.g. ["Friday"].
  final List<String> weeklyOff;
  final String? office;
}

/// HR › Holidays & Policy, from HR Governance (hr_policy_records): the holiday groups
/// ("holidays") and written policies ("policy") of the employee's office and of every
/// office, the holiday group and policy HR assigned to the employee ("employee-assign"),
/// and the weekly off days ("off-day"), as the ERP's day plan reads them.
class HolidayApi {
  HolidayApi(this.db, {required this.userId, this.now});
  final Database db;
  final String userId;

  /// The time now; tests fix it.
  final DateTime? now;

  /// Today in Dhaka (UTC+6), as a date.
  DateTime get today {
    final d = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 6));
    return DateTime.utc(d.year, d.month, d.day);
  }

  static DateTime? _day(Object? v) {
    if (v is DateTime) return DateTime.utc(v.year, v.month, v.day);
    if (v is String) {
      final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(v);
      if (m != null) return DateTime.utc(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
    }
    return null;
  }

  static String _text(Map data, String key) => '${data[key] ?? ''}'.trim();

  Future<HolidaysAndPolicy> load({int? year}) async {
    final today = this.today;
    try {
      final q = db.query;
      final self = (await q('''
        SELECT e.id, e."officeId", o.name AS office FROM employees e JOIN offices o ON o.id = e."officeId"
         WHERE e."userId" = @user ORDER BY e."isActive" DESC LIMIT 1''', {'user': userId})).firstOrNull;
      final officeId = self?['officeId'] as String?;
      final rows = await q('''
        SELECT r.id, r.tab, r."officeId", r."employeeId", r."effectiveFrom", r."effectiveTo", r.data, o.name AS office
          FROM hr_policy_records r LEFT JOIN offices o ON o.id = r."officeId"
         WHERE (r.tab IN ('holidays', 'policy', 'off-day') AND r."employeeId" IS NULL)
            OR (r.tab = 'employee-assign' AND r."employeeId" = @employee)
         ORDER BY r."effectiveFrom" DESC NULLS LAST, r."createdAt" DESC''', {'employee': self?['id']});

      Map data(Map<String, dynamic> r) => r['data'] is Map ? r['data'] as Map : const {};
      bool mine(Map<String, dynamic> r) => r['officeId'] == null || (officeId != null && r['officeId'] == officeId);
      bool current(Map<String, dynamic> r) {
        final from = _day(r['effectiveFrom']), to = _day(r['effectiveTo']);
        return (from == null || !from.isAfter(today)) && (to == null || !to.isBefore(today));
      }

      // What HR assigned to this employee (the newest assignment in force).
      final assign = rows.where((r) => r['tab'] == 'employee-assign' && current(r)).firstOrNull;
      final assignedGroup = assign == null ? '' : _text(data(assign), 'holidayGroup');
      final assignedPolicy = assign == null ? '' : _text(data(assign), 'policy');

      // Holidays: the groups of this office and of every office, and the assigned group.
      final groups = rows.where((r) => r['tab'] == 'holidays' && (mine(r) || (assignedGroup.isNotEmpty && _text(data(r), 'name') == assignedGroup))).toList();
      final years = <int>{today.year, for (final g in groups) ?int.tryParse(_text(data(g), 'year'))}.toList()..sort();
      final shown = year ?? today.year;
      final seen = <String>{};
      final holidays = <Holiday>[];
      for (final g in groups) {
        final d = data(g);
        if (_text(d, 'year') != '$shown') continue;
        for (final line in d['holidays'] is List ? d['holidays'] as List : const []) {
          if (line is! Map) continue;
          final date = _day(line['date']);
          final title = _text(line, 'title');
          if (date == null || title.isEmpty || date.year != shown) continue;
          // The same day listed by two groups (every office and this one) shows once.
          if (!seen.add('${date.toIso8601String()}|${title.toLowerCase()}')) continue;
          final type = _text(line, 'holidayType');
          holidays.add(Holiday(date: date, title: title, type: type.isEmpty ? 'Public' : type, group: _text(d, 'name')));
        }
      }
      holidays.sort((a, b) => a.date.compareTo(b.date));

      // Policies of this office and every office (and the assigned one), newest first.
      final policies = <HrPolicy>[
        for (final r in rows.where((r) => r['tab'] == 'policy'))
          if (mine(r) || (assignedPolicy.isNotEmpty && _text(data(r), 'name') == assignedPolicy))
            HrPolicy(
              id: r['id'] as String,
              name: _text(data(r), 'name').isEmpty ? 'Policy' : _text(data(r), 'name'),
              category: _text(data(r), 'category').isEmpty ? 'Other' : _text(data(r), 'category'),
              description: _text(data(r), 'description'),
              effectiveFrom: _day(r['effectiveFrom']),
              office: r['office'] as String?,
              assigned: assignedPolicy.isNotEmpty && _text(data(r), 'name') == assignedPolicy,
            ),
      ]..sort((a, b) => a.assigned != b.assigned ? (a.assigned ? -1 : 1) : (b.effectiveFrom ?? DateTime(0)).compareTo(a.effectiveFrom ?? DateTime(0)));

      // Weekly off: the office's newest rule in force, else every office's.
      bool started(Map<String, dynamic> r) => _day(r['effectiveFrom']) != null && !_day(r['effectiveFrom'])!.isAfter(today);
      final offRules = rows.where((r) => r['tab'] == 'off-day' && started(r));
      final off = offRules.where((r) => officeId != null && r['officeId'] == officeId).firstOrNull ?? offRules.where((r) => r['officeId'] == null).firstOrNull;
      const order = ['Saturday', 'Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday'];
      final days = off == null ? const <String>[] : [for (final d in data(off)['days'] is List ? data(off)['days'] as List : const []) '$d'];

      return HolidaysAndPolicy(
        linked: self != null,
        office: self?['office'] as String?,
        year: shown,
        years: years,
        holidays: holidays,
        policies: policies,
        weeklyOff: [for (final d in order) if (days.contains(d)) d],
      );
    } on DbException catch (e) {
      throw HolidayException(e.message);
    }
  }
}
