import '../core/database.dart';
import 'collection_api.dart';
import 'report_api.dart' show SalesReportApi;
import 'sales_access.dart';

export 'sales_access.dart' show SalesException, SalesScope;

/// The day-wise buckets of the ERP's Customer Aging report (days past the due date).
const agingBuckets = [
  (key: 'notDue', label: 'Not Due', min: 0, max: 0),
  (key: 'd30', label: '1–30 Days', min: 1, max: 30),
  (key: 'd60', label: '31–60 Days', min: 31, max: 60),
  (key: 'd90', label: '61–90 Days', min: 61, max: 90),
  (key: 'd120', label: '91–120 Days', min: 91, max: 120),
  (key: 'over', label: 'Over 120 Days', min: 121, max: 1 << 30),
];

String agingBucketOf(int overdueDays) => agingBuckets.firstWhere((b) => overdueDays >= b.min && overdueDays <= b.max).key;

/// One customer at one branch (office), with its due per bucket.
class AgingRow {
  AgingRow({required this.customerId, required this.code, required this.customer, required this.branch, this.salesPerson});
  final String customerId, code, customer, branch;
  final String? salesPerson;
  final buckets = <String, double>{for (final b in agingBuckets) b.key: 0};
  final invoices = <({String number, DateTime date, DateTime dueDate, int days, double due})>[];

  double get total => buckets.values.fold(0.0, (s, v) => s + v);
  double get overdue => total - (buckets['notDue'] ?? 0);
  int get oldestDays => invoices.fold(0, (m, i) => i.days > m ? i.days : m);
}

/// Sales Report › Sales Aging Report, ported from the ERP's "Customer Aging (Day Wise)" report
/// (report.service.ts customer-aging over listDueInvoices): what is still owed on approved
/// invoices as of the To Date, by days past the due date, per customer and branch (office).
class SalesAgingApi {
  SalesAgingApi(this.db, {required this.userId, Query? query, this.now})
      : _access = SalesAccess(db, userId: userId, query: query),
        _tx = query;
  final Database db;
  final String userId;
  final SalesAccess _access;
  final Query? _tx;
  final DateTime? now;

  DateTime get today {
    final n = now ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  Future<SalesScope> scope() => _access.scope(page: SalesReportApi.page, title: 'Sales Report');

  Future<List<({String id, String label})>> customers(SalesScope scope, String search) => SalesReportApi(db, userId: userId, query: _tx).customers(scope, search);

  /// Invoices dated from [from] to [to] with a due as of [to], aged by days past their due date.
  Future<List<AgingRow>> load(SalesScope scope, {String? customerId, String? officeId, required DateTime from, required DateTime to}) => SalesAccess.guard(() async {
    if (to.isBefore(from)) throw SalesException('From Date must be on or before To Date.');
    final dues = await SalesCollectionApi(db, userId: userId, query: _tx).dues(scope, officeId: officeId, customerId: customerId, asOf: to);
    final rows = <String, AgingRow>{};
    for (final d in dues) {
      if (d.date.isBefore(from) || d.date.isAfter(to)) continue;
      final row = rows['${d.customerId}|${d.officeId}'] ??= AgingRow(customerId: d.customerId, code: d.customerCode, customer: d.customer, branch: d.office, salesPerson: d.salesPerson);
      final key = agingBucketOf(d.overdueDays);
      row.buckets[key] = ((row.buckets[key] ?? 0) + d.due);
      row.invoices.add((number: d.number, date: d.date, dueDate: d.dueDate, days: d.overdueDays, due: d.due));
    }
    for (final r in rows.values) {
      for (final k in r.buckets.keys.toList()) {
        r.buckets[k] = (r.buckets[k]! * 100).round() / 100;
      }
      r.invoices.sort((a, b) => b.days.compareTo(a.days));
    }
    return rows.values.toList()..sort((a, b) => b.total.compareTo(a.total));
  });
}
