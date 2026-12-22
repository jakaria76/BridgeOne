import '../approvals/approval_api.dart';
import '../approvals/approval_engine.dart' show ApprovalException;
import '../approvals/approval_sources.dart';
import '../core/database.dart';
import '../core/money.dart';

/// The tabs of HR › Pending Approval, each with the Multilayer Approval categories it lists.
const pendingTabs = <(String, List<String>)>[
  ('Attendance Register', ['attendance-device', 'attendance-location']),
  ('Leave', ['employee-leave']),
  ('Movement', ['employee-movement']),
  ('Attendance', ['employee-attendance']),
  ('Overtime', ['overtime']),
  ('Salary Sheet', ['salary-sheet']),
];

/// A pending application as its card shows it.
class PendingCard {
  const PendingCard({required this.item, required this.title, this.code, this.role, this.facts = const []});
  final ApprovalItem item;

  /// The employee (a salary sheet: its reference).
  final String title;
  final String? code;

  /// "SR · Mymensingh Region": designation and department.
  final String? role;

  /// Label and value, in order; "Waiting On" comes last.
  final List<(String, String)> facts;
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "Nov 15, 2026".
String pendingDate(DateTime d) => '${_months[d.month - 1]} ${d.day.toString().padLeft(2, '0')}, ${d.year}';

/// "WEEKLY_OFF" → "Weekly Off".
String _status(String? s) {
  if (s == null || s.trim().isEmpty) return 'N/A';
  return s.trim().toLowerCase().split(RegExp(r'[_\s]+')).where((w) => w.isNotEmpty).map((w) => w[0].toUpperCase() + w.substring(1)).join(' ');
}

/// The card's columns of each category: SQL on the document `t` (and its employee `e`).
const _facts = <String, List<(String, String)>>{
  'attendance-device': [('Device', 't."deviceName"')],
  'attendance-location': [('Device', 'NULL'), ('Location', '''t.name || ' (within ' || t."radiusM" || ' m)' ''')],
  'employee-leave': [('Leave Type', 't."leaveType"'), ('From', 't."fromDate"::text'), ('To', 't."toDate"::text'), ('Applied', '(t."createdAt" AT TIME ZONE \'Asia/Dhaka\')::date::text')],
  'employee-movement': [('Movement Type', 't."movementType"'), ('From', 't."fromDate"::text'), ('To', 't."toDate"::text'), ('Applied', '(t."createdAt" AT TIME ZONE \'Asia/Dhaka\')::date::text')],
  'employee-attendance': [('Date', 't.date::text'), ('Actual', 't."originalStatus"'), ('Requested', 't."requestedStatus"'), ('Remarks', 't.remarks')],
  'overtime': [('Date', 't.date::text'), ('Minutes', 't.minutes::text'), ('Reason', 't.reason')],
};

const _tables = {
  'attendance-device': 'employee_devices',
  'attendance-location': 'employee_attendance_locations',
  'employee-leave': 'leave_applications',
  'employee-movement': 'movement_applications',
  'employee-attendance': 'attendance_adjustments',
  'overtime': 'overtime_entries',
};

/// HR › Pending Approval (the ERP's Governance › Pending Approval): the applications waiting in the
/// categories this login approves, as Multilayer Approval finds them, with who each waits on.
/// A card opens the approval page, where the ones the app can decide are approved or rejected.
class PendingApprovalApi {
  PendingApprovalApi(this.db, {required String userId, required String userName}) : approvals = ApprovalApi(db, userId: userId, userName: userName);
  final Database db;
  final ApprovalApi approvals;

  /// The cards of tab [tab] of [pendingTabs], oldest first.
  Future<List<PendingCard>> load(int tab) async {
    final items = <ApprovalItem>[];
    for (final id in pendingTabs[tab].$2) {
      final source = approvalSources.firstWhere((s) => s.id == id);
      items.addAll(await approvals.list(ApprovalView.public, only: source));
    }
    items.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    try {
      final rows = <String, Map<String, dynamic>>{};
      for (final id in pendingTabs[tab].$2) {
        final ids = [for (final i in items) if (i.source.id == id) i.id];
        final facts = _facts[id];
        if (ids.isEmpty || facts == null) continue;
        for (final r in await db.query('''
          SELECT t.id::text AS id, e.name, e."employeeCode" AS code, NULLIF(btrim(e.designation), '') AS designation, NULLIF(btrim(e.department), '') AS department,
                 ${[for (final (i, (_, sql)) in facts.indexed) '($sql)::text AS f$i'].join(', ')}
            FROM ${_tables[id]} t JOIN employees e ON e.id = t."employeeId" WHERE t.id::text = ANY(@ids::text[])''', {'ids': ids})) {
          rows[r['id'] as String] = r;
        }
      }
      return [for (final i in items) _card(i, rows[i.id])];
    } on DbException catch (e) {
      throw ApprovalException(e.message);
    }
  }

  PendingCard _card(ApprovalItem i, Map<String, dynamic>? r) {
    final waiting = ('Waiting On', i.waitingNames.isEmpty ? 'Whoever holds Approve' : i.waitingNames.join(' // '));
    if (r == null) {
      // A salary sheet (or a document without an employee): its reference and amount.
      return PendingCard(item: i, title: i.reference, facts: [if (i.amount != null) ('Total Net', taka(i.amount!)), ('Created', pendingDate(i.createdAt.toUtc().add(const Duration(hours: 6)))), waiting]);
    }
    String show(String label, String? v) {
      if (v == null || v.trim().isEmpty) return 'N/A';
      if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v)) return pendingDate(DateTime.parse(v));
      if (label == 'Actual' || label == 'Requested') return _status(v);
      return v.trim();
    }

    return PendingCard(
      item: i,
      title: (r['name'] as String).trim(),
      code: r['code'] as String?,
      role: [r['designation'], r['department']].whereType<String>().join(' · '),
      facts: [for (final (n, (label, _)) in _facts[i.source.id]!.indexed) (label, show(label, r['f$n'] as String?)), waiting],
    );
  }
}
