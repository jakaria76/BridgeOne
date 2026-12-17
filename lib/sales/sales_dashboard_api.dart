import '../core/database.dart';
import 'sales_access.dart';

export 'sales_access.dart' show SalesException, SalesScope, SalesArea;

/// Sales › Sales Dashboard, ported from the ERP's dashboard service
/// (features/sales/dashboard/services/dashboard.service.ts, lib/aggregate.ts,
/// sales/lib/receivables.ts and sales/lib/scope.ts), so the app shows the same figures
/// as the website for the same business unit, office and dates.
///
/// - Sales are submitted deliveries minus submitted returns; collections are submitted.
/// - Only the active business unit (Mariners Group when the login may use it, else its
///   first unit), the offices the login may see, and the customers of its sales area.
/// - Dues are aged first-in-first-out as of the To Date.
class SalesDashboardApi {
  SalesDashboardApi(this.db, {required this.userId, Query? query}) : _access = SalesAccess(db, userId: userId, query: query);
  final Database db;
  final String userId;

  /// Where queries run: the database, or a transaction (the check tool rolls one back).
  final SalesAccess _access;

  /// Rows in each "Top" list and in the overdue lists.
  static const topLimit = 10;

  /// Longest range the ERP aggregates in one request.
  static const maxRangeDays = 366;

  /// Who is asking and what they may see; read once per screen.
  Future<SalesScope> scope() => _access.scope(page: '/sales/dashboard', title: 'the Sales Dashboard');

  /// The dashboard for [from]–[to] (inclusive), optionally for one office.
  Future<SalesDashboard> load(SalesScope scope, {required DateTime from, required DateTime to, String? officeId}) => _guard(() async {
    if (to.isBefore(from)) throw SalesDashboardException('From Date must be on or before To Date.');
    if (to.difference(from).inDays >= maxRangeDays) throw SalesDashboardException('The date range can be at most $maxRangeDays days.');

    final params = <String, Object?>{
      'unit': scope.unit.id,
      'from': _day(from),
      'to': _day(to),
      'monthStart': _day(DateTime(to.year, to.month)),
      ...scope.areaParams,
    };
    // The office asked for (if this login may see it, else nothing), or the login's offices.
    final String office;
    if (officeId != null) {
      office = scope.canSeeOffice(officeId) ? 'AND d."officeId" = @office::uuid' : 'AND FALSE';
      params['office'] = officeId;
    } else if (scope.officeAccess != null) {
      office = 'AND d."officeId"::text = ANY(@offices::text[])';
      params['offices'] = scope.officeAccess;
    } else {
      office = '';
    }
    // A submitted document of the unit, office and sales area; `d` joined to its customer `c`.
    final docs = '''d."businessUnitId" = @unit::uuid AND d.status::text = 'SUBMITTED' $office AND ${scope.areaSql('c')}''';

    final results = await Future.wait([
      _totals(docs, params),
      _itemTotals(docs, params),
      _customerTotals(docs, params),
      _personTotals(docs, params),
      _targets(params, from, to),
      _balances(scope, officeId, params),
    ]);
    final totals = results[0] as ({double sales, double monthSales, double collection});
    final items = results[1] as List<RankedEntry>;
    final customers = results[2] as List<RankedEntry>;
    final persons = results[3] as Map<String, ({String name, String? detail, double amount, double qty})>;
    final targets = results[4] as Map<String, ({String name, String? designation, double amount})>;
    final balances = results[5] as List<({String id, String name, double overdue, double dueToday, double due})>;

    final ranked = persons.entries.where((e) => e.value.amount > 0).toList()
      ..sort((a, b) {
        final byAmount = b.value.amount.compareTo(a.value.amount);
        return byAmount != 0 ? byAmount : a.key.compareTo(b.key);
      });
    final salesPersons = [
      for (final e in targets.entries)
        TargetRow(name: e.value.name, designation: e.value.designation, target: _money(e.value.amount), achieved: _money(_max0(persons[e.key]?.amount ?? 0))),
    ]..sort((a, b) {
        final byTarget = b.target.compareTo(a.target);
        return byTarget != 0 ? byTarget : a.name.compareTo(b.name);
      });

    final overdue = balances.where((b) => b.overdue > 0).toList()..sort((a, b) => b.overdue.compareTo(a.overdue));
    final dueToday = balances.where((b) => b.dueToday > 0).toList()..sort((a, b) => b.dueToday.compareTo(a.dueToday));

    return SalesDashboard(
      from: from,
      to: to,
      sales: totals.sales,
      monthSales: totals.monthSales,
      collection: totals.collection,
      target: _money(salesPersons.fold(0.0, (s, r) => s + r.target)),
      achieved: _money(salesPersons.fold(0.0, (s, r) => s + r.achieved)),
      salesPersons: salesPersons,
      overdue: [for (final b in overdue.take(topLimit)) OverdueRow(name: b.name, overdue: b.overdue, due: b.due)],
      dueToday: [for (final b in dueToday.take(topLimit)) DueTodayRow(name: b.name, amount: b.dueToday)],
      topItems: items,
      topCustomers: customers,
      topSalesPersons: [
        for (final e in ranked.take(topLimit)) RankedEntry(name: e.value.name, detail: e.value.detail, amount: _money(e.value.amount), qty: _qty(e.value.qty)),
      ],
    );
  });

  // ── Figures ────────────────────────────────────────────────────────────────

  Future<({double sales, double monthSales, double collection})> _totals(String docs, Map<String, Object?> p) async {
    final r = (await _one(
      '''
      SELECT
        (SELECT COALESCE(SUM(d."totalAmount"), 0)::float8 FROM sales_deliveries d JOIN customers c ON c.id = d."customerId" WHERE $docs AND d."deliveryDate" BETWEEN @from::date AND @to::date) AS sales,
        (SELECT COALESCE(SUM(d."totalAmount"), 0)::float8 FROM sales_returns d JOIN customers c ON c.id = d."customerId" WHERE $docs AND d."returnDate" BETWEEN @from::date AND @to::date) AS returns,
        (SELECT COALESCE(SUM(d."totalAmount"), 0)::float8 FROM sales_deliveries d JOIN customers c ON c.id = d."customerId" WHERE $docs AND d."deliveryDate" BETWEEN @monthStart::date AND @to::date) AS "monthSales",
        (SELECT COALESCE(SUM(d."totalAmount"), 0)::float8 FROM sales_returns d JOIN customers c ON c.id = d."customerId" WHERE $docs AND d."returnDate" BETWEEN @monthStart::date AND @to::date) AS "monthReturns",
        (SELECT COALESCE(SUM(d.amount), 0)::float8 FROM sales_collections d JOIN customers c ON c.id = d."customerId" WHERE $docs AND d."collectionDate" BETWEEN @from::date AND @to::date) AS collection''',
      p,
    ))!;
    double n(String k) => (r[k] as num).toDouble();
    return (sales: _money(n('sales') - n('returns')), monthSales: _money(n('monthSales') - n('monthReturns')), collection: _money(n('collection')));
  }

  /// Items by net amount (delivery lines minus return lines).
  Future<List<RankedEntry>> _itemTotals(String docs, Map<String, Object?> p) async {
    final rows = await _q(
      '''
      WITH s AS (
        SELECT l."itemId" AS id, SUM(l.amount) AS amount, SUM(l.qty) AS qty
          FROM sales_delivery_lines l JOIN sales_deliveries d ON d.id = l."deliveryId" JOIN customers c ON c.id = d."customerId"
         WHERE $docs AND d."deliveryDate" BETWEEN @from::date AND @to::date GROUP BY 1),
      r AS (
        SELECT l."itemId" AS id, SUM(l.amount) AS amount, SUM(l.qty) AS qty
          FROM sales_return_lines l JOIN sales_returns d ON d.id = l."returnId" JOIN customers c ON c.id = d."customerId"
         WHERE $docs AND d."returnDate" BETWEEN @from::date AND @to::date GROUP BY 1),
      net AS (
        SELECT COALESCE(s.id, r.id) AS id, (COALESCE(s.amount, 0) - COALESCE(r.amount, 0))::float8 AS amount, (COALESCE(s.qty, 0) - COALESCE(r.qty, 0))::float8 AS qty
          FROM s FULL JOIN r ON r.id = s.id)
      SELECT n.id::text AS id, i.name, i.code AS detail, n.amount, n.qty
        FROM net n LEFT JOIN items i ON i.id = n.id
       WHERE n.amount > 0 ORDER BY n.amount DESC, n.id::text LIMIT $topLimit''',
      p,
    );
    return [for (final r in rows) _entry(r)];
  }

  /// Customers by net amount (deliveries minus returns).
  Future<List<RankedEntry>> _customerTotals(String docs, Map<String, Object?> p) async {
    final rows = await _q(
      '''
      WITH s AS (
        SELECT d."customerId" AS id, SUM(d."totalAmount") AS amount, SUM(d."totalQty") AS qty
          FROM sales_deliveries d JOIN customers c ON c.id = d."customerId"
         WHERE $docs AND d."deliveryDate" BETWEEN @from::date AND @to::date GROUP BY 1),
      r AS (
        SELECT d."customerId" AS id, SUM(d."totalAmount") AS amount, SUM(d."totalQty") AS qty
          FROM sales_returns d JOIN customers c ON c.id = d."customerId"
         WHERE $docs AND d."returnDate" BETWEEN @from::date AND @to::date GROUP BY 1),
      net AS (
        SELECT COALESCE(s.id, r.id) AS id, (COALESCE(s.amount, 0) - COALESCE(r.amount, 0))::float8 AS amount, (COALESCE(s.qty, 0) - COALESCE(r.qty, 0))::float8 AS qty
          FROM s FULL JOIN r ON r.id = s.id)
      SELECT n.id::text AS id, cu.name, a.name AS detail, n.amount, n.qty
        FROM net n LEFT JOIN customers cu ON cu.id = n.id LEFT JOIN sales_areas a ON a.id = cu."territoryId"
       WHERE n.amount > 0 ORDER BY n.amount DESC, n.id::text LIMIT $topLimit''',
      p,
    );
    return [for (final r in rows) _entry(r)];
  }

  /// Every sales person's net amount. A document without a sales person counts for the
  /// customer's default sales person, else for whoever made the customer's latest delivery
  /// up to the To Date.
  Future<Map<String, ({String name, String? detail, double amount, double qty})>> _personTotals(String docs, Map<String, Object?> p) async {
    // `docs` speaks of `d` and `c`; the latest-delivery lookup reuses it on `d`/`c` of its own.
    final latest = '''
      (SELECT d."salesPersonId" FROM sales_deliveries d JOIN customers c ON c.id = d."customerId"
        WHERE $docs AND d."customerId" = x."customerId" AND d."salesPersonId" IS NOT NULL AND d."deliveryDate" <= @to::date
        ORDER BY d."deliveryDate" DESC, d."createdAt" DESC LIMIT 1)''';
    final rows = await _q(
      '''
      WITH sd AS (
        SELECT d."customerId", d."salesPersonId", c."salesPersonId" AS "customerPerson", d."totalAmount" AS amount, d."totalQty" AS qty
          FROM sales_deliveries d JOIN customers c ON c.id = d."customerId"
         WHERE $docs AND d."deliveryDate" BETWEEN @from::date AND @to::date),
      sr AS (
        SELECT d."customerId", d."salesPersonId", c."salesPersonId" AS "customerPerson", d."totalAmount" AS amount, d."totalQty" AS qty
          FROM sales_returns d JOIN customers c ON c.id = d."customerId"
         WHERE $docs AND d."returnDate" BETWEEN @from::date AND @to::date),
      s AS (SELECT COALESCE(x."salesPersonId", x."customerPerson", $latest) AS id, SUM(x.amount) AS amount, SUM(x.qty) AS qty FROM sd x GROUP BY 1),
      r AS (SELECT COALESCE(x."salesPersonId", x."customerPerson", $latest) AS id, SUM(x.amount) AS amount, SUM(x.qty) AS qty FROM sr x GROUP BY 1),
      net AS (
        SELECT COALESCE(s.id, r.id) AS id, (COALESCE(s.amount, 0) - COALESCE(r.amount, 0))::float8 AS amount, (COALESCE(s.qty, 0) - COALESCE(r.qty, 0))::float8 AS qty
          FROM s FULL JOIN r ON r.id = s.id)
      SELECT n.id::text AS id, sp.name, sp.designation AS detail, n.amount, n.qty
        FROM net n LEFT JOIN sales_persons sp ON sp.id = n.id
       WHERE n.id IS NOT NULL''',
      p,
    );
    return {
      for (final r in rows)
        r['id'] as String: (name: (r['name'] as String?) ?? 'Unknown', detail: r['detail'] as String?, amount: (r['amount'] as num).toDouble(), qty: (r['qty'] as num).toDouble()),
    };
  }

  /// Targets of every month the range touches, per sales person (business unit wide).
  Future<Map<String, ({String name, String? designation, double amount})>> _targets(Map<String, Object?> p, DateTime from, DateTime to) async {
    final months = <String>[];
    for (var m = DateTime(from.year, from.month); !m.isAfter(DateTime(to.year, to.month)); m = DateTime(m.year, m.month + 1)) {
      months.add(_day(m));
    }
    final rows = await _q(
      '''
      SELECT t."salesPersonId"::text AS id, sp.name, sp.designation, SUM(t.amount)::float8 AS amount
        FROM sales_targets t LEFT JOIN sales_persons sp ON sp.id = t."salesPersonId"
       WHERE t."businessUnitId" = @unit::uuid AND t.month::text = ANY(@months::text[])
       GROUP BY 1, 2, 3 HAVING SUM(t.amount) > 0''',
      {'unit': p['unit'], 'months': months},
    );
    return {
      for (final r in rows) r['id'] as String: (name: (r['name'] as String?) ?? 'Unknown', designation: r['designation'] as String?, amount: (r['amount'] as num).toDouble()),
    };
  }

  /// Each customer's receivable as of the To Date, aged first-in-first-out. With an office,
  /// a sales area or limited offices, only those customers.
  Future<List<({String id, String name, double overdue, double dueToday, double due})>> _balances(SalesScope scope, String? officeId, Map<String, Object?> p) async {
    final limited = officeId != null || scope.area != null || scope.officeAccess != null;
    String customers = '';
    if (limited) {
      final office = officeId != null
          ? (scope.canSeeOffice(officeId) ? 'AND c."officeId" = @office::uuid' : 'AND FALSE')
          : scope.officeAccess != null
          ? 'AND c."officeId"::text = ANY(@offices::text[])'
          : '';
      customers = 'AND d."customerId" IN (SELECT c.id FROM customers c WHERE c."businessUnitId" = @unit::uuid $office AND ${scope.areaSql('c')})';
    }
    final docs = '''d."businessUnitId" = @unit::uuid AND d.status::text = 'SUBMITTED' $customers''';
    final rows = await _q(
      '''
      WITH led AS (
        SELECT d."customerId" AS id,
               SUM(CASE WHEN d."dueDate" < @to::date THEN d."totalAmount" ELSE 0 END) AS past,
               SUM(CASE WHEN d."dueDate" = @to::date THEN d."totalAmount" ELSE 0 END) AS today,
               SUM(CASE WHEN d."dueDate" > @to::date THEN d."totalAmount" ELSE 0 END) AS later
          FROM sales_deliveries d WHERE $docs AND d."deliveryDate" <= @to::date GROUP BY 1),
      col AS (SELECT d."customerId" AS id, SUM(d.amount) AS amount FROM sales_collections d WHERE $docs AND d."collectionDate" <= @to::date GROUP BY 1),
      ret AS (SELECT d."customerId" AS id, SUM(d."totalAmount") AS amount FROM sales_returns d WHERE $docs AND d."returnDate" <= @to::date GROUP BY 1)
      SELECT led.id::text AS id, cu.name, led.past::float8 AS past, led.today::float8 AS today, led.later::float8 AS later,
             (COALESCE(col.amount, 0) + COALESCE(ret.amount, 0))::float8 AS credits
        FROM led LEFT JOIN col ON col.id = led.id LEFT JOIN ret ON ret.id = led.id LEFT JOIN customers cu ON cu.id = led.id''',
      {...p, 'office': ?officeId, 'offices': ?scope.officeAccess},
    );
    return [
      for (final r in rows)
        () {
          final past = (r['past'] as num).toDouble(), today = (r['today'] as num).toDouble(), later = (r['later'] as num).toDouble(), credits = (r['credits'] as num).toDouble();
          // ageBalance: credits settle the oldest dues first.
          final overdue = _max0(past - credits);
          final throughToday = _max0(past + today - credits);
          final total = _max0(past + today + later - credits);
          return (id: r['id'] as String, name: (r['name'] as String?) ?? 'Unknown', overdue: _money(overdue), dueToday: _money(throughToday - overdue), due: _money(total - overdue));
        }(),
    ];
  }

  /// [Database.query] with only the parameters [sql] names (the driver refuses the rest).
  Future<List<Map<String, dynamic>>> _q(String sql, [Map<String, Object?> params = const {}]) => _access.q(sql, params);

  Future<Map<String, dynamic>?> _one(String sql, [Map<String, Object?> params = const {}]) => _access.one(sql, params);

  Future<T> _guard<T>(Future<T> Function() fn) => SalesAccess.guard(fn);
}

// ── Helpers ──────────────────────────────────────────────────────────────────

String _day(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Rounds to paisa so float noise never reaches the screen.
double _money(double v) => (v * 100).round() / 100;
double _qty(double v) => (v * 1000).round() / 1000;
double _max0(double v) => v < 0 ? 0 : v;

RankedEntry _entry(Map<String, dynamic> r) =>
    RankedEntry(name: (r['name'] as String?) ?? 'Unknown', detail: r['detail'] as String?, amount: _money((r['amount'] as num).toDouble()), qty: _qty((r['qty'] as num).toDouble()));

// ── Types ────────────────────────────────────────────────────────────────────

/// The dashboard's errors are Sales errors.
typedef SalesDashboardException = SalesException;

class RankedEntry {
  const RankedEntry({required this.name, this.detail, required this.amount, required this.qty});
  final String name;
  final String? detail;
  final double amount, qty;
}

class TargetRow {
  const TargetRow({required this.name, this.designation, required this.target, required this.achieved});
  final String name;
  final String? designation;
  final double target, achieved;
}

class OverdueRow {
  const OverdueRow({required this.name, required this.overdue, required this.due});
  final String name;

  /// Outstanding whose due date is before the To Date.
  final double overdue;

  /// Outstanding not yet overdue.
  final double due;
}

class DueTodayRow {
  const DueTodayRow({required this.name, required this.amount});
  final String name;
  final double amount;
}

class SalesDashboard {
  const SalesDashboard({
    required this.from,
    required this.to,
    required this.sales,
    required this.monthSales,
    required this.collection,
    required this.target,
    required this.achieved,
    required this.salesPersons,
    required this.overdue,
    required this.dueToday,
    required this.topItems,
    required this.topCustomers,
    required this.topSalesPersons,
  });
  final DateTime from, to;

  /// Deliveries minus returns in the range.
  final double sales;

  /// Deliveries minus returns from the first of the To Date's month to the To Date.
  final double monthSales;
  final double collection;
  final double target, achieved;
  final List<TargetRow> salesPersons;
  final List<OverdueRow> overdue;
  final List<DueTodayRow> dueToday;
  final List<RankedEntry> topItems, topCustomers, topSalesPersons;
}
