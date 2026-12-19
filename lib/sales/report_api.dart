import 'dart:math' as math;

import '../core/database.dart';
import '../core/money.dart';
import 'collection_api.dart';
import 'sales_access.dart';
import 'sales_pricing.dart';

export 'sales_access.dart' show SalesException, SalesScope;

part 'analytics_api.dart';

/// A filter a report shows.
enum ReportFilter { office, customerGroup, customer, salesPerson, territory, category, from, to, summary, utilization, viewBy, zone, route, item }

enum ColumnKind { text, date, amount, qty, number, percent }

class ReportColumn {
  const ReportColumn(this.key, this.label, [this.kind = ColumnKind.text, this.total = false]);
  final String key, label;
  final ColumnKind kind;

  /// Added up in the total row.
  final bool total;
}

typedef ReportRow = Map<String, Object?>;

class ReportResult {
  const ReportResult({required this.title, required this.columns, required this.rows, this.note});
  final String title;
  final List<ReportColumn> columns;
  final List<ReportRow> rows;
  final String? note;
}

/// One report of the Sales Report list: the menu name, the ERP builder it runs, its filters.
class ReportDef {
  const ReportDef(this.label, this.key, this.filters, {this.required = const [], this.erpName});
  final String label;

  /// The ERP report key (features/sales/reports report.schema.ts), "commission" or "target".
  final String key;
  final List<ReportFilter> filters;
  final List<ReportFilter> required;

  /// The report's name in the ERP, when it differs.
  final String? erpName;
}

class ReportQuery {
  const ReportQuery({this.officeId, this.customerGroupId, this.customerId, this.salesPersonId, this.territoryId, this.categoryId, this.from, this.to, this.summary = false, this.utilization, this.viewBy = 'EMPLOYEE', this.zoneId, this.routeId, this.itemId});
  final String? officeId, customerGroupId, customerId, salesPersonId, territoryId, categoryId;

  /// Sales Analytics: National, Base Point and "Select Item".
  final String? zoneId, routeId, itemId;
  final DateTime? from, to;
  final bool summary;
  final double? utilization;

  /// Commission report: EMPLOYEE or ITEM.
  final String viewBy;
}

class ReportOptions {
  const ReportOptions({required this.offices, required this.groups, required this.salesPersons, required this.territories, required this.categories});
  final List<({String id, String name})> offices, groups, salesPersons, territories, categories;
}

const _party = [ReportFilter.office, ReportFilter.customerGroup, ReportFilter.customer, ReportFilter.salesPerson];
const _range = [ReportFilter.from, ReportFilter.to];
const _area = [ReportFilter.office, ReportFilter.from, ReportFilter.to, ReportFilter.customerGroup, ReportFilter.territory];

/// The 24 reports of Sales › Sales Report, each run by the ERP report it matches.
const salesReports = <ReportDef>[
  ReportDef('Sales Target Report', 'target', []),
  ReportDef('Commission Report', 'commission', [ReportFilter.viewBy, ReportFilter.office, ReportFilter.category, ..._range, ReportFilter.summary], required: _range),
  ReportDef('Sales Report By Customer', 'customer', [..._party, ..._range, ReportFilter.summary], erpName: 'Customer'),
  ReportDef('Sales Report By Item', 'item', [ReportFilter.office, ReportFilter.category, ReportFilter.customerGroup, ReportFilter.customer, ReportFilter.salesPerson, ..._range], erpName: 'Item'),
  ReportDef('Sales Report By Salesforce', 'employee-sales-collection', [ReportFilter.office, ReportFilter.salesPerson, ..._range], erpName: 'Employee Wise Sales Collection'),
  ReportDef('Sales Report By Territory', 'territory-sales', [ReportFilter.office, ReportFilter.territory, ..._range], erpName: 'Base Wise Sales'),
  ReportDef('Customer Wise Ledger Report', 'customer-ledger', [ReportFilter.customer, ..._range], required: [ReportFilter.customer, ..._range]),
  ReportDef('Over Due Reports', 'overdue', _party),
  ReportDef('Month Wise Sales Report', 'month-sales', [ReportFilter.office, ..._range]),
  ReportDef('Sales Delivery Report', 'delivery-report', [..._party, ..._range]),
  ReportDef('Customer Wise Due Report', 'received-due', [ReportFilter.office, ReportFilter.customerGroup, ReportFilter.customer, ..._range], erpName: 'Received and Due Collection'),
  ReportDef('Product Wise Sales Report', 'item-average', [ReportFilter.office, ReportFilter.category, ..._range], erpName: 'Item Wise Average Details'),
  ReportDef('Territory Wise Sales Report', 'group-summary', [ReportFilter.customerGroup, ..._range], erpName: 'Customer Group Summary'),
  ReportDef('Sales And Collection Report', 'month-sales-collection', [ReportFilter.customerGroup, ..._range], erpName: 'Month Wise Sales VS Collection (Division)'),
  ReportDef('Sales Details Report', 'master-invoice', _area, required: _range, erpName: 'Master Report (Invoice Wise)'),
  ReportDef('Sales Aging Report', 'customer-aging', _area, required: _range, erpName: 'Customer Aging (Day Wise)'),
  ReportDef('Target Vs Achievement Report', 'abp-target', _area, required: _range, erpName: 'ABP Target vs Achievement'),
  ReportDef('Field Collection Report', 'collection', _area, required: _range, erpName: 'Collection'),
  ReportDef('Transaction Detail Report', 'customer-details', [ReportFilter.office, ReportFilter.customer, ReportFilter.salesPerson, ..._range], erpName: 'Customer Details'),
  ReportDef('Sales Analysis Report', 'category-comparison', _area, required: _range, erpName: 'Category Wise Sales Comparison Report'),
  ReportDef('Sales Order Status Report', 'order-booking', [..._party, ..._range], erpName: 'Order Wise Booking'),
  ReportDef('Customer Credit Limit Utilization Report', 'credit-utilization', [ReportFilter.office, ReportFilter.customerGroup, ReportFilter.customer, ReportFilter.territory, ReportFilter.salesPerson, ReportFilter.utilization]),
  ReportDef('Sales Return Details Report', 'return-report', [..._party, ..._range], erpName: 'Sales Return Report'),
  ReportDef('Employee Wise Sales Collection', 'employee-sales-collection', [ReportFilter.office, ReportFilter.salesPerson, ..._range]),
];

const _readLimit = 20000;
const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const _paymentLabels = {'CASH': 'Cash', 'CREDIT': 'Credit', 'BANK': 'Bank', 'CHEQUE': 'Cheque', 'MOBILE_BANKING': 'Mobile Banking'};
const _orderStatusLabels = {'DRAFT': 'Pending', 'PENDING_APPROVAL': 'Pending', 'APPROVED': 'Approved', 'COMPLETED': 'Completed', 'CANCELLED': 'Cancelled'};
const _deliveryTypeLabels = {'SALES_ORDER': 'Sales', 'DIRECT': 'Direct', 'EXCHANGE': 'Exchange'};
const _confirmationLabels = {'PENDING': 'Pending', 'CONFIRMED': 'Confirmed'};
const _returnModeLabels = {'FULL': 'Full Return', 'PARTIAL': 'Partial Return', 'WITHOUT_REFERENCE': 'Return Without Reference', 'EXCHANGE': 'Exchange'};
const _returnKindLabels = {'SALES': 'Sales Return', 'MARKET': 'Market Return'};
const _returnStatusLabels = {'DRAFT': 'Pending', 'SUBMITTED': 'Approved', 'CANCELLED': 'Deleted'};
const _methodLabels = {'CASH': 'Cash', 'BANK': 'Bank', 'CHEQUE': 'Cheque', 'MOBILE_BANKING': 'Mobile Banking'};

double _n(Object? v) => (v as num?)?.toDouble() ?? 0;
double? _pct(double part, double whole) => whole > 0 ? (part / whole * 10000).round() / 100 : null;
String _day(DateTime d) => salesDay(d);
String _monthLabel(String ym) => '${_months[int.parse(ym.substring(5, 7)) - 1]} ${ym.substring(0, 4)}';

class _Totals {
  int invoices = 0;
  double qty = 0, sales = 0, returnQty = 0, returns = 0, collection = 0;
}

class _ItemTotals {
  double qty = 0, amount = 0, returnQty = 0, returns = 0, minRate = double.infinity, maxRate = 0;
  final invoices = <String>{};
}

const _salesColumns = [
  ReportColumn('qty', 'Quantity', ColumnKind.qty, true),
  ReportColumn('sales', 'Sales', ColumnKind.amount, true),
  ReportColumn('returns', 'Returns', ColumnKind.amount, true),
  ReportColumn('net', 'Net Sales', ColumnKind.amount, true),
  ReportColumn('collection', 'Collection', ColumnKind.amount, true),
];

ReportRow _salesCells(_Totals v) => {
      'invoices': v.invoices,
      'qty': round3(v.qty - v.returnQty),
      'sales': round2(v.sales),
      'returns': round2(v.returns),
      'net': round2(v.sales - v.returns),
      'collection': round2(v.collection),
    };

const _itemColumns = [
  ReportColumn('qty', 'Sold Qty', ColumnKind.qty, true),
  ReportColumn('amount', 'Sales Amount', ColumnKind.amount, true),
  ReportColumn('returnQty', 'Return Qty', ColumnKind.qty, true),
  ReportColumn('returns', 'Return Amount', ColumnKind.amount, true),
  ReportColumn('netQty', 'Net Qty', ColumnKind.qty, true),
  ReportColumn('net', 'Net Amount', ColumnKind.amount, true),
];

ReportRow _itemCells(_ItemTotals v) => {
      'qty': round3(v.qty),
      'amount': round2(v.amount),
      'returnQty': round3(v.returnQty),
      'returns': round2(v.returns),
      'netQty': round3(v.qty - v.returnQty),
      'net': round2(v.amount - v.returns),
    };

int _byName(ReportRow a, ReportRow b, [String key = 'name']) => '${a[key] ?? ''}'.compareTo('${b[key] ?? ''}');

/// Sales › Sales Report, ported from the ERP's reports/report.service.ts (getReport and its
/// builders), target.service.ts commissionReport and the receivables helpers: each report reads
/// approved deliveries, returns and collections of the active business unit (narrowed by the
/// login's sales area) and gives columns and rows.
class SalesReportApi {
  SalesReportApi(this.db, {required this.userId, Query? query, this.now})
      : _access = SalesAccess(db, userId: userId, query: query),
        _tx = query;
  final Query? _tx;
  final Database db;
  final String userId;
  final SalesAccess _access;
  final DateTime? now;

  static const page = '/sales/reports';

  DateTime get today {
    final n = now ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Sales Report');

  Future<ReportOptions> options(SalesScope scope) => SalesAccess.guard(() async {
    final p = {'unit': scope.unit.id};
    List<({String id, String name})> list(List<Map<String, dynamic>> rows) => [for (final r in rows) (id: r['id'] as String, name: r['name'] as String)];
    return ReportOptions(
      offices: scope.offices,
      groups: list(await _access.q('SELECT id::text AS id, name FROM customer_groups WHERE "businessUnitId" = @unit::uuid ORDER BY name', p)),
      salesPersons: list(await _access.q('SELECT id::text AS id, name FROM sales_persons WHERE "businessUnitId" = @unit::uuid AND "isActive" ORDER BY name', p)),
      territories: list(await _access.q('''SELECT id::text AS id, name FROM sales_areas WHERE "businessUnitId" = @unit::uuid AND kind::text = 'TERRITORY' AND "isActive" ORDER BY name''', p)),
      categories: list(await _access.q('SELECT id::text AS id, name FROM item_categories WHERE "businessUnitId" = @unit::uuid ORDER BY level, name', p)),
    );
  });

  /// Customers for the Customer filter.
  Future<List<({String id, String label})>> customers(SalesScope scope, String search) => SalesAccess.guard(() async {
    final term = search.trim();
    return [
      for (final r in await _access.q(
        '''SELECT c.id::text AS id, c.code, c.name FROM customers c WHERE c."businessUnitId" = @unit::uuid AND ${scope.areaSql('c')}
           ${term.isEmpty ? '' : 'AND (c.name ILIKE @term OR c.code ILIKE @term OR c.phone ILIKE @term)'} ORDER BY c.name LIMIT 50''',
        {'unit': scope.unit.id, 'term': '%$term%', ...scope.areaParams},
      ))
        (id: r['id'] as String, label: '${r['code']} - ${r['name']}'),
    ];
  });

  /// Runs a report (the ERP's getReport): checks the required filters, then the builder.
  Future<ReportResult> run(SalesScope scope, ReportDef def, ReportQuery query) => SalesAccess.guard(() async {
    final missing = [
      for (final f in def.required)
        if ((f == ReportFilter.customer && query.customerId == null) || (f == ReportFilter.from && query.from == null) || (f == ReportFilter.to && query.to == null))
          switch (f) {
            ReportFilter.from => 'From Date',
            ReportFilter.to => 'To Date',
            _ => 'customer',
          },
    ];
    if (missing.isNotEmpty) throw SalesException('Select ${missing.join(', ')} for this report.');
    if (query.from != null && query.to != null && query.to!.isBefore(query.from!)) throw SalesException('From Date must be on or before To Date.');
    final ctx = await _Ctx.make(this, scope, query);
    final r = await switch (def.key) {
      'commission' => ctx.commission(),
      'customer' => ctx.customer(),
      'item' => ctx.item(),
      'employee-sales-collection' => ctx.employeeSalesCollection(),
      'territory-sales' => ctx.territorySales(),
      'customer-ledger' => ctx.customerLedger(),
      'overdue' => ctx.overdue(),
      'month-sales' => ctx.monthSales(),
      'delivery-report' => ctx.deliveryReport(),
      'received-due' => ctx.receivedDue(),
      'item-average' => ctx.itemAverage(),
      'group-summary' => ctx.groupSummary(),
      'month-sales-collection' => ctx.monthSalesCollection(),
      'master-invoice' => ctx.masterInvoice(),
      'customer-aging' => ctx.customerAging(),
      'abp-target' => ctx.abpTarget(),
      'collection' => ctx.collection(),
      'customer-details' => ctx.customerDetails(),
      'category-comparison' => ctx.categoryComparison(),
      'order-booking' => ctx.orderBooking(),
      'credit-utilization' => ctx.creditUtilization(),
      'return-report' => ctx.returnReport(),
      'credit-note' => ctx.creditNote(),
      'customer-category-sales' => ctx.customerCategorySales(),
      'season-closing' => ctx.seasonClosing(),
      'customer-credit-invoice' => ctx.customerCreditInvoice(),
      'group-recovery' => ctx.groupRecovery(),
      'item-pending-delivery' => ctx.itemPendingDelivery(),
      _ => throw SalesException('This report is not available.'),
    };
    return ReportResult(title: def.label, columns: r.columns, rows: r.rows, note: r.note);
  });
}

typedef _Built = ({List<ReportColumn> columns, List<ReportRow> rows, String? note});

/// One run: the query, its resolved Territory filter, and the shared loaders.
class _Ctx {
  _Ctx(this.api, this.scope, this.query, this.territories);
  final SalesReportApi api;
  final SalesScope scope;
  final ReportQuery query;

  /// Sales territories (sales_areas) the Territory filter stands for; null = no filter.
  final List<String>? territories;

  static Future<_Ctx> make(SalesReportApi api, SalesScope scope, ReportQuery query) async {
    List<String>? territories;
    final id = query.territoryId;
    if (id != null) {
      // A Sales Setup node stands for every Sales territory linked below it (the ERP's territoryCustomerWhere).
      final node = await api._access.one('SELECT "businessUnitId"::text AS unit FROM sales_territory_nodes WHERE id = @id::uuid', {'id': id});
      if (node == null) {
        territories = [id];
      } else {
        final nodes = await api._access.q('SELECT id::text AS id, "parentId"::text AS parent, "salesAreaId"::text AS area FROM sales_territory_nodes WHERE "businessUnitId" = @u::uuid', {'u': node['unit']});
        final ids = {id};
        for (var grew = true; grew;) {
          grew = false;
          for (final n in nodes) {
            if (n['parent'] != null && ids.contains(n['parent']) && ids.add(n['id'] as String)) grew = true;
          }
        }
        territories = [for (final n in nodes) if (ids.contains(n['id']) && n['area'] != null) n['area'] as String];
      }
    }
    return _Ctx(api, scope, query, territories);
  }

  Query get q => api._access.q;
  String get unit => scope.unit.id;

  Map<String, Object?> get params => {
        'unit': unit,
        'office': query.officeId,
        'customer': query.customerId,
        'person': query.salesPersonId,
        'group': query.customerGroupId,
        'territories': territories,
        'zone': query.zoneId,
        'route': query.routeId,
        'item': query.itemId,
        'from': query.from == null ? null : _day(query.from!),
        'to': query.to == null ? null : _day(query.to!),
        ...scope.areaParams,
      };

  /// Customer filters: group, territory and the login's sales area.
  String get customerSql => [
        if (query.customerGroupId != null) 'c."customerGroupId" = @group::uuid',
        if (territories != null) 'c."territoryId"::text = ANY(@territories::text[])',
        if (query.zoneId != null) 'c."zoneId" = @zone::uuid',
        if (query.routeId != null) 'c."routeId" = @route::uuid',
        scope.areaSql('c'),
      ].join(' AND ');

  /// Shared where-clause of deliveries, returns and collections (the ERP's partyWhere).
  String party(String x, {bool office = true, String status = "= 'SUBMITTED'"}) => [
        '$x."businessUnitId" = @unit::uuid',
        '$x.status::text $status',
        if (office && query.officeId != null) '$x."officeId" = @office::uuid',
        if (query.customerId != null) '$x."customerId" = @customer::uuid',
        if (query.salesPersonId != null) '$x."salesPersonId" = @person::uuid',
        customerSql,
      ].join(' AND ');

  String range(String column, [ReportQuery? override]) {
    final r = override ?? query;
    return [if (r.from != null) '$column >= @from::date', if (r.to != null) '$column <= @to::date'].map((c) => 'AND $c').join(' ');
  }

  static const _customerJoins = 'JOIN customers c ON c.id = x."customerId" LEFT JOIN customer_groups g ON g.id = c."customerGroupId" LEFT JOIN sales_areas t ON t.id = c."territoryId" LEFT JOIN sales_persons sp ON sp.id = x."salesPersonId"';
  static const _partySelect = 'x."customerId"::text AS "customerId", c.code, c.name, g.name AS grp, t.name AS territory, x."salesPersonId"::text AS "personId", sp.name AS person';

  Future<List<Map<String, dynamic>>> deliveries([ReportQuery? override]) => q(
        '''
        SELECT x.id::text AS id, x.number, x."challanNo" AS challan, x."deliveryDate"::text AS date, x."dueDate"::text AS "dueDate", x."deliveryType"::text AS type, x.confirmation::text AS conf,
               x."totalQty"::float8 AS qty, x."totalAmount"::float8 AS amount, x."paidAmount"::float8 AS paid, o.name AS office, so.number AS so, $_partySelect
          FROM sales_deliveries x $_customerJoins LEFT JOIN offices o ON o.id = x."officeId" LEFT JOIN sales_orders so ON so.id = x."salesOrderId"
         WHERE ${party('x')} AND x."officeId" IS NOT NULL ${range('x."deliveryDate"', override)}
         ORDER BY x."deliveryDate", x.number LIMIT $_readLimit''',
        _with(override),
      );

  Future<List<Map<String, dynamic>>> deliveryLines([ReportQuery? override]) => q(
        '''
        SELECT x.id::text AS doc, l."itemId"::text AS item, l.qty::float8 AS qty, l.amount::float8 AS amount, i.code AS "itemCode", i.name AS "itemName", i.uom, i."categoryId"::text AS cat, $_partySelect
          FROM sales_delivery_lines l JOIN sales_deliveries x ON x.id = l."deliveryId" JOIN items i ON i.id = l."itemId" $_customerJoins
         WHERE ${party('x')} AND x."officeId" IS NOT NULL ${range('x."deliveryDate"', override)} LIMIT ${_readLimit * 5}''',
        _with(override),
      );

  Future<List<Map<String, dynamic>>> returns([ReportQuery? override]) => q(
        '''SELECT x.id::text AS id, x."returnDate"::text AS date, x."totalQty"::float8 AS qty, x."totalAmount"::float8 AS amount, $_partySelect
             FROM sales_returns x $_customerJoins WHERE ${party('x')} ${range('x."returnDate"', override)} LIMIT $_readLimit''',
        _with(override),
      );

  Future<List<Map<String, dynamic>>> returnLines([ReportQuery? override]) => q(
        '''
        SELECT x.id::text AS doc, l."itemId"::text AS item, l.qty::float8 AS qty, l.amount::float8 AS amount, i.code AS "itemCode", i.name AS "itemName", i.uom, i."categoryId"::text AS cat, $_partySelect
          FROM sales_return_lines l JOIN sales_returns x ON x.id = l."returnId" JOIN items i ON i.id = l."itemId" $_customerJoins
         WHERE ${party('x')} ${range('x."returnDate"', override)} LIMIT ${_readLimit * 5}''',
        _with(override),
      );

  Future<List<Map<String, dynamic>>> collections() => q(
        '''SELECT x."collectionDate"::text AS date, x.amount::float8 AS amount, $_partySelect
             FROM sales_collections x $_customerJoins WHERE ${party('x')} ${range('x."collectionDate"')} LIMIT $_readLimit''',
        params,
      );

  Map<String, Object?> _with(ReportQuery? o) => o == null ? params : {...params, 'from': o.from == null ? null : _day(o.from!), 'to': o.to == null ? null : _day(o.to!)};

  /// Sales, returns and collections added up per key (null skips the row).
  Future<Map<String, _Totals>> totalsBy(String? Function(Map<String, dynamic> row, String date) keyOf) async {
    final totals = <String, _Totals>{};
    _Totals at(String k) => totals[k] ??= _Totals();
    for (final r in await deliveries()) {
      final k = keyOf(r, r['date'] as String);
      if (k == null) continue;
      at(k)
        ..invoices += 1
        ..qty += _n(r['qty'])
        ..sales += _n(r['amount']);
    }
    for (final r in await returns()) {
      final k = keyOf(r, r['date'] as String);
      if (k == null) continue;
      at(k)
        ..returnQty += _n(r['qty'])
        ..returns += _n(r['amount']);
    }
    for (final r in await collections()) {
      final k = keyOf(r, r['date'] as String);
      if (k == null) continue;
      at(k).collection += _n(r['amount']);
    }
    return totals;
  }

  /// The category and every category under it.
  Future<Set<String>?> categoryTree() async {
    final id = query.categoryId;
    if (id == null) return null;
    final cats = await q('SELECT id::text AS id, "parentId"::text AS parent FROM item_categories WHERE "businessUnitId" = @unit::uuid', {'unit': unit});
    final ids = {id};
    for (var grew = true; grew;) {
      grew = false;
      for (final c in cats) {
        if (c['parent'] != null && ids.contains(c['parent']) && ids.add(c['id'] as String)) grew = true;
      }
    }
    return ids;
  }

  Future<String Function(String?)> categoryPaths() async {
    final cats = {for (final c in await q('SELECT id::text AS id, name, "parentId"::text AS parent FROM item_categories WHERE "businessUnitId" = @unit::uuid', {'unit': unit})) c['id'] as String: c};
    String path(String? id, [int depth = 0]) {
      final c = id == null ? null : cats[id];
      if (c == null || depth > 10) return 'No category';
      return c['parent'] == null ? c['name'] as String : '${path(c['parent'] as String?, depth + 1)} › ${c['name']}';
    }

    return path;
  }

  /// Item sales less per-line returns per key (the ERP's itemTotals).
  Future<Map<String, _ItemTotals>> itemTotals(String? Function(Map<String, dynamic> line) keyOf, [ReportQuery? override]) async {
    final cats = await categoryTree();
    bool allowed(Map<String, dynamic> l) => cats == null || (l['cat'] != null && cats.contains(l['cat']));
    final totals = <String, _ItemTotals>{};
    for (final l in await deliveryLines(override)) {
      if (!allowed(l)) continue;
      final k = keyOf(l);
      if (k == null) continue;
      final v = totals[k] ??= _ItemTotals();
      final qty = _n(l['qty']), amount = _n(l['amount']);
      v
        ..qty += qty
        ..amount += amount
        ..invoices.add(l['doc'] as String);
      if (qty > 0) {
        v
          ..minRate = math.min(v.minRate, amount / qty)
          ..maxRate = math.max(v.maxRate, amount / qty);
      }
    }
    for (final l in await returnLines(override)) {
      if (!allowed(l)) continue;
      final k = keyOf(l);
      if (k == null) continue;
      final v = totals[k] ??= _ItemTotals();
      v
        ..returnQty += _n(l['qty'])
        ..returns += _n(l['amount']);
    }
    return totals;
  }

  /// Invoice dues as of [asOf] (the ERP's listDueInvoices).
  Future<List<DueInvoice>> dues({DateTime? asOf, String? customerId, String? salesPersonId}) =>
      SalesCollectionApi(api.db, userId: api.userId, query: api._tx).dues(scope, officeId: query.officeId, customerId: customerId, salesPersonId: salesPersonId, asOf: asOf ?? api.today);

  /// Customers in the chosen sales area (null when no area filter is set).
  Future<Set<String>?> areaCustomers() async {
    if (query.customerGroupId == null && territories == null && query.zoneId == null && query.routeId == null) return null;
    return {
      for (final r in await q('SELECT c.id::text AS id FROM customers c WHERE c."businessUnitId" = @unit::uuid AND $customerSql', params)) r['id'] as String,
    };
  }

  // ── Builders ───────────────────────────────────────────────────────────────

  Future<_Built> customer() async {
    if (query.summary) {
      final names = <String, Map<String, dynamic>>{};
      final totals = await totalsBy((r, _) {
        names[r['customerId'] as String] ??= r;
        return r['customerId'] as String;
      });
      return (
        columns: const [ReportColumn('code', 'Customer Code'), ReportColumn('name', 'Customer'), ReportColumn('group', 'Customer Group'), ReportColumn('invoices', 'Invoices', ColumnKind.number, true), ..._salesColumns],
        rows: [for (final e in totals.entries) {'code': names[e.key]?['code'], 'name': names[e.key]?['name'], 'group': names[e.key]?['grp'], ..._salesCells(e.value)}]..sort(_byName),
        note: null,
      );
    }
    final rows = <String, (ReportRow, _ItemTotals)>{};
    _ItemTotals at(Map<String, dynamic> l) => (rows['${l['customerId']}:${l['item']}'] ??= ({'code': l['code'], 'name': l['name'], 'item': '${l['itemCode']} - ${l['itemName']}', 'uom': l['uom']}, _ItemTotals())).$2;
    for (final l in await deliveryLines()) {
      at(l)
        ..qty += _n(l['qty'])
        ..amount += _n(l['amount']);
    }
    for (final l in await returnLines()) {
      at(l)
        ..returnQty += _n(l['qty'])
        ..returns += _n(l['amount']);
    }
    return (
      columns: const [ReportColumn('code', 'Customer Code'), ReportColumn('name', 'Customer'), ReportColumn('item', 'Item'), ReportColumn('uom', 'UOM'), ..._itemColumns],
      rows: [for (final (head, v) in rows.values) {...head, ..._itemCells(v)}]..sort((a, b) => _byName(a, b) != 0 ? _byName(a, b) : _byName(a, b, 'item')),
      note: null,
    );
  }

  Future<_Built> item() async {
    final totals = await itemTotals((l) => '${l['itemCode']}\u0000${l['itemName']}\u0000${l['uom']}');
    return (
      columns: const [ReportColumn('code', 'Item Code'), ReportColumn('name', 'Item'), ReportColumn('uom', 'UOM'), ..._itemColumns],
      rows: [
        for (final e in totals.entries)
          () {
            final p = e.key.split('\u0000');
            return <String, Object?>{'code': p[0], 'name': p[1], 'uom': p[2], ..._itemCells(e.value)};
          }(),
      ]..sort(_byName),
      note: null,
    );
  }

  Future<_Built> employeeSalesCollection() async {
    final totals = await totalsBy((r, _) => r['person'] as String? ?? 'No sales force');
    return (
      columns: const [ReportColumn('name', 'Employee'), ReportColumn('invoices', 'Invoices', ColumnKind.number, true), ..._salesColumns, ReportColumn('percent', 'Collection %', ColumnKind.percent)],
      rows: [for (final e in totals.entries) {'name': e.key, ..._salesCells(e.value), 'percent': _pct(e.value.collection, e.value.sales - e.value.returns)}]..sort(_byName),
      note: null,
    );
  }

  Future<_Built> territorySales() async {
    final customers = <String, Set<String>>{};
    final totals = await totalsBy((r, _) {
      final name = r['territory'] as String? ?? 'No base';
      (customers[name] ??= {}).add(r['customerId'] as String);
      return name;
    });
    return (
      columns: const [ReportColumn('name', 'Base'), ReportColumn('customers', 'Customers', ColumnKind.number, true), ReportColumn('invoices', 'Invoices', ColumnKind.number, true), ..._salesColumns],
      rows: [for (final e in totals.entries) {'name': e.key, 'customers': customers[e.key]?.length ?? 0, ..._salesCells(e.value)}]..sort(_byName),
      note: null,
    );
  }

  Future<_Built> groupSummary() async {
    final customers = <String, Set<String>>{};
    final totals = await totalsBy((r, _) {
      final name = r['grp'] as String? ?? 'No group';
      (customers[name] ??= {}).add(r['customerId'] as String);
      return name;
    });
    return (
      columns: const [ReportColumn('name', 'Customer Group'), ReportColumn('customers', 'Customers', ColumnKind.number, true), ReportColumn('invoices', 'Invoices', ColumnKind.number, true), ..._salesColumns],
      rows: [for (final e in totals.entries) {'name': e.key, 'customers': customers[e.key]?.length ?? 0, ..._salesCells(e.value)}]..sort(_byName),
      note: null,
    );
  }

  Future<_Built> customerLedger() async {
    final p = {...params, 'customer': query.customerId};
    const scopeSql = 'x."businessUnitId" = @unit::uuid AND x.status::text = \'SUBMITTED\' AND x."customerId" = @customer::uuid';
    Future<double> sum(String table, String col, String date) async =>
        _n((await q('SELECT COALESCE(SUM(x.$col), 0)::float8 AS s FROM $table x WHERE $scopeSql AND x."$date" < @from::date', p)).single['s']);
    final opening = round2(await sum('sales_deliveries', '"totalAmount"', 'deliveryDate') - await sum('sales_returns', '"totalAmount"', 'returnDate') - await sum('sales_collections', 'amount', 'collectionDate'));
    final entries = <({String date, String type, String? reference, String? description, double debit, double credit})>[
      for (final r in await q('SELECT x."deliveryDate"::text AS date, x.number, x."challanNo", x."totalAmount"::float8 AS amount FROM sales_deliveries x WHERE $scopeSql AND x."deliveryDate" BETWEEN @from::date AND @to::date', p))
        (date: r['date'] as String, type: 'Sales Invoice', reference: r['number'] as String, description: r['challanNo'] == null ? null : 'Challan ${r['challanNo']}', debit: _n(r['amount']), credit: 0),
      for (final r in await q('SELECT x."returnDate"::text AS date, x.number, x.mode::text AS mode, x."totalAmount"::float8 AS amount FROM sales_returns x WHERE $scopeSql AND x."returnDate" BETWEEN @from::date AND @to::date', p))
        (date: r['date'] as String, type: 'Sales Return', reference: r['number'] as String, description: _returnModeLabels[r['mode']], debit: 0, credit: _n(r['amount'])),
      for (final r in await q('SELECT x."collectionDate"::text AS date, x.number, x.method::text AS method, x.reference, x.amount::float8 AS amount FROM sales_collections x WHERE $scopeSql AND x."collectionDate" BETWEEN @from::date AND @to::date', p))
        (date: r['date'] as String, type: 'Collection', reference: r['number'] as String, description: [_methodLabels[r['method']], r['reference']].whereType<String>().where((s) => s.isNotEmpty).join(' · '), debit: 0, credit: _n(r['amount'])),
    ]..sort((a, b) => a.date != b.date ? a.date.compareTo(b.date) : b.debit.compareTo(a.debit));
    var balance = opening;
    final rows = <ReportRow>[
      {'date': _day(query.from!), 'type': 'Opening Balance', 'reference': null, 'description': null, 'debit': null, 'credit': null, 'balance': balance},
    ];
    for (final e in entries) {
      balance = round2(balance + e.debit - e.credit);
      rows.add({'date': e.date, 'type': e.type, 'reference': e.reference, 'description': e.description, 'debit': e.debit, 'credit': e.credit, 'balance': balance});
    }
    rows.add({'date': _day(query.to!), 'type': 'Closing Balance', 'reference': null, 'description': null, 'debit': null, 'credit': null, 'balance': balance});
    return (
      columns: const [
        ReportColumn('date', 'Date', ColumnKind.date),
        ReportColumn('type', 'Type'),
        ReportColumn('reference', 'Reference'),
        ReportColumn('description', 'Description'),
        ReportColumn('debit', 'Debit', ColumnKind.amount, true),
        ReportColumn('credit', 'Credit', ColumnKind.amount, true),
        ReportColumn('balance', 'Balance', ColumnKind.amount),
      ],
      rows: rows,
      note: 'Debit = invoices; Credit = returns and collections. Balance is what the customer owes (negative = paid ahead).',
    );
  }

  Future<_Built> overdue() async {
    final invoices = (await dues(customerId: query.customerId, salesPersonId: query.salesPersonId)).where((r) => r.overdueDays > 0).toList();
    Set<String>? inGroup;
    if (query.customerGroupId != null) {
      inGroup = {for (final r in await q('SELECT id::text AS id FROM customers WHERE "businessUnitId" = @unit::uuid AND "customerGroupId" = @group::uuid', params)) r['id'] as String};
    }
    String bucket(int d) => d <= 30 ? '1–30 days' : (d <= 60 ? '31–60 days' : (d <= 90 ? '61–90 days' : 'Over 90 days'));
    final shown = [for (final r in invoices) if (inGroup == null || inGroup.contains(r.customerId)) r]..sort((a, b) => b.overdueDays.compareTo(a.overdueDays));
    return (
      columns: const [
        ReportColumn('invoice', 'Invoice No'),
        ReportColumn('date', 'Invoice Date', ColumnKind.date),
        ReportColumn('dueDate', 'Due Date', ColumnKind.date),
        ReportColumn('days', 'Overdue Days', ColumnKind.number),
        ReportColumn('bucket', 'Age'),
        ReportColumn('code', 'Customer Code'),
        ReportColumn('name', 'Customer'),
        ReportColumn('person', 'Sales Force'),
        ReportColumn('amount', 'Invoice Amount', ColumnKind.amount, true),
        ReportColumn('due', 'Overdue Amount', ColumnKind.amount, true),
      ],
      rows: [
        for (final r in shown)
          {'invoice': r.number, 'date': _day(r.date), 'dueDate': _day(r.dueDate), 'days': r.overdueDays, 'bucket': bucket(r.overdueDays), 'code': r.customerCode, 'name': r.customer, 'person': r.salesPerson, 'amount': r.totalAmount, 'due': r.due},
      ],
      note: null,
    );
  }

  Future<_Built> monthSales() async {
    final totals = await totalsBy((_, date) => date.substring(0, 7));
    final keys = totals.keys.toList()..sort();
    return (
      columns: const [ReportColumn('month', 'Month'), ReportColumn('invoices', 'Invoices', ColumnKind.number, true), ..._salesColumns],
      rows: [for (final k in keys) {'month': _monthLabel(k), ..._salesCells(totals[k]!)}],
      note: null,
    );
  }

  Future<_Built> monthSalesCollection() async {
    final totals = await totalsBy((r, date) => '${date.substring(0, 7)}\u0000${r['grp'] ?? 'No group'}');
    final keys = totals.keys.toList()..sort();
    return (
      columns: const [
        ReportColumn('month', 'Month'),
        ReportColumn('group', 'Division'),
        ReportColumn('sales', 'Sales', ColumnKind.amount, true),
        ReportColumn('returns', 'Returns', ColumnKind.amount, true),
        ReportColumn('net', 'Net Sales', ColumnKind.amount, true),
        ReportColumn('collection', 'Collection', ColumnKind.amount, true),
        ReportColumn('percent', 'Collection %', ColumnKind.percent),
      ],
      rows: [
        for (final k in keys)
          () {
            final v = totals[k]!, p = k.split('\u0000'), net = round2(v.sales - v.returns);
            return <String, Object?>{'month': _monthLabel(p[0]), 'group': p[1], 'sales': round2(v.sales), 'returns': round2(v.returns), 'net': net, 'collection': round2(v.collection), 'percent': _pct(v.collection, net)};
          }(),
      ],
      note: 'Division = customer group.',
    );
  }

  Future<_Built> deliveryReport() async => (
        columns: const [
          ReportColumn('date', 'Delivery Date', ColumnKind.date),
          ReportColumn('invoice', 'Invoice No'),
          ReportColumn('challan', 'Challan No'),
          ReportColumn('so', 'SO No'),
          ReportColumn('office', 'Office'),
          ReportColumn('name', 'Customer'),
          ReportColumn('person', 'Sales Force'),
          ReportColumn('type', 'Type'),
          ReportColumn('confirmation', 'Confirmation'),
          ReportColumn('qty', 'Quantity', ColumnKind.qty, true),
          ReportColumn('amount', 'Amount', ColumnKind.amount, true),
          ReportColumn('paid', 'Paid on Delivery', ColumnKind.amount, true),
        ],
        rows: [
          for (final r in await deliveries())
            {
              'date': r['date'],
              'invoice': r['number'],
              'challan': r['challan'],
              'so': r['so'],
              'office': r['office'],
              'name': r['name'],
              'person': r['person'],
              'type': _deliveryTypeLabels[r['type']] ?? r['type'],
              'confirmation': _confirmationLabels[r['conf']] ?? r['conf'],
              'qty': _n(r['qty']),
              'amount': _n(r['amount']),
              'paid': _n(r['paid']),
            },
        ],
        note: null,
      );

  Future<_Built> receivedDue() async {
    final totals = await totalsBy((r, _) => r['customerId'] as String);
    final dueBy = <String, double>{};
    for (final d in await dues(customerId: query.customerId)) {
      dueBy[d.customerId] = (dueBy[d.customerId] ?? 0) + d.due;
    }
    final ids = {...totals.keys, if (query.customerGroupId == null) ...dueBy.keys}.toList();
    final customers = ids.isEmpty
        ? const <Map<String, dynamic>>[]
        : await q(
            'SELECT id::text AS id, code, name FROM customers WHERE id::text = ANY(@ids::text[]) ${query.customerGroupId == null ? '' : 'AND "customerGroupId" = @group::uuid'} ORDER BY code',
            {'ids': ids, 'group': query.customerGroupId},
          );
    return (
      columns: const [
        ReportColumn('code', 'Customer Code'),
        ReportColumn('name', 'Customer'),
        ReportColumn('sales', 'Net Sales', ColumnKind.amount, true),
        ReportColumn('received', 'Received', ColumnKind.amount, true),
        ReportColumn('due', 'Due Now', ColumnKind.amount, true),
      ],
      rows: [
        for (final c in customers)
          () {
            final v = totals[c['id']] ?? _Totals();
            return <String, Object?>{'code': c['code'], 'name': c['name'], 'sales': round2(v.sales - v.returns), 'received': round2(v.collection), 'due': round2(dueBy[c['id']] ?? 0)};
          }(),
      ],
      note: 'Sales and received are in the date range; due is what is owed on invoices today.',
    );
  }

  Future<_Built> itemAverage() async {
    final totals = await itemTotals((l) => '${l['itemCode']}\u0000${l['itemName']}\u0000${l['uom']}');
    return (
      columns: const [
        ReportColumn('code', 'Item Code'),
        ReportColumn('name', 'Item'),
        ReportColumn('uom', 'UOM'),
        ReportColumn('invoices', 'Invoices', ColumnKind.number, true),
        ReportColumn('qty', 'Quantity', ColumnKind.qty, true),
        ReportColumn('amount', 'Sales Amount', ColumnKind.amount, true),
        ReportColumn('average', 'Average Rate', ColumnKind.amount),
        ReportColumn('min', 'Min Rate', ColumnKind.amount),
        ReportColumn('max', 'Max Rate', ColumnKind.amount),
      ],
      rows: [
        for (final e in totals.entries)
          () {
            final p = e.key.split('\u0000'), v = e.value;
            return <String, Object?>{
              'code': p[0],
              'name': p[1],
              'uom': p[2],
              'invoices': v.invoices.length,
              'qty': round3(v.qty),
              'amount': round2(v.amount),
              'average': v.qty > 0 ? round2(v.amount / v.qty) : null,
              'min': v.minRate.isFinite ? round2(v.minRate) : null,
              'max': round2(v.maxRate),
            };
          }(),
      ]..sort(_byName),
      note: 'Rates are what invoices charged per unit (after line discount, VAT/AIT included).',
    );
  }

  Future<_Built> masterInvoice() async {
    final rows = await q(
      '''
      SELECT x."deliveryDate"::text AS date, x.number, x."challanNo" AS challan, so.number AS so, o.name AS office, c.code, c.name, g.name AS grp, t.name AS territory, sp.name AS person,
             i.code AS "itemCode", i.name AS "itemName", i.uom, l.qty::float8 AS qty, l.rate::float8 AS rate, l."discountPercent"::float8 AS disc, l."vatAmount"::float8 AS vat, l.amount::float8 AS amount
        FROM sales_delivery_lines l JOIN sales_deliveries x ON x.id = l."deliveryId" JOIN items i ON i.id = l."itemId" $_customerJoins
        LEFT JOIN offices o ON o.id = x."officeId" LEFT JOIN sales_orders so ON so.id = x."salesOrderId"
       WHERE ${party('x')} AND x."officeId" IS NOT NULL ${range('x."deliveryDate"')}
       ORDER BY x."deliveryDate", x.number, l."lineNo" LIMIT $_readLimit''',
      params,
    );
    return (
      columns: const [
        ReportColumn('date', 'Invoice Date', ColumnKind.date),
        ReportColumn('invoice', 'Invoice No'),
        ReportColumn('challan', 'Challan No'),
        ReportColumn('so', 'SO No'),
        ReportColumn('office', 'Office'),
        ReportColumn('code', 'Customer Code'),
        ReportColumn('name', 'Customer'),
        ReportColumn('region', 'Division'),
        ReportColumn('territory', 'Base'),
        ReportColumn('person', 'Sales Force'),
        ReportColumn('item', 'Item'),
        ReportColumn('uom', 'UOM'),
        ReportColumn('qty', 'Quantity', ColumnKind.qty, true),
        ReportColumn('rate', 'Rate', ColumnKind.amount),
        ReportColumn('discount', 'Disc %', ColumnKind.percent),
        ReportColumn('vat', 'VAT', ColumnKind.amount, true),
        ReportColumn('amount', 'Amount', ColumnKind.amount, true),
      ],
      rows: [
        for (final r in rows)
          {
            'date': r['date'],
            'invoice': r['number'],
            'challan': r['challan'],
            'so': r['so'],
            'office': r['office'],
            'code': r['code'],
            'name': r['name'],
            'region': r['grp'],
            'territory': r['territory'],
            'person': r['person'],
            'item': '${r['itemCode']} - ${r['itemName']}',
            'uom': r['uom'],
            'qty': _n(r['qty']),
            'rate': _n(r['rate']),
            'discount': _n(r['disc']),
            'vat': _n(r['vat']),
            'amount': _n(r['amount']),
          },
      ],
      note: null,
    );
  }

  static const _aging = [('notDue', 'Not Due', 0, 0), ('d30', '1–30 Days', 1, 30), ('d60', '31–60 Days', 31, 60), ('d90', '61–90 Days', 61, 90), ('d120', '91–120 Days', 91, 120), ('over', 'Over 120 Days', 121, 1 << 30)];

  Future<List<DueInvoice>> areaDues() async {
    final all = await dues(asOf: query.to ?? api.today);
    final allowed = await areaCustomers();
    return [for (final d in all) if (allowed == null || allowed.contains(d.customerId)) d];
  }

  Future<_Built> customerAging() async {
    final byCustomer = <String, (String, String, Map<String, double>)>{};
    for (final d in await areaDues()) {
      final e = byCustomer[d.customerId] ??= (d.customerCode, d.customer, <String, double>{});
      final b = _aging.firstWhere((a) => d.overdueDays >= a.$3 && d.overdueDays <= a.$4);
      e.$3[b.$1] = round2((e.$3[b.$1] ?? 0) + d.due);
      e.$3['total'] = round2((e.$3['total'] ?? 0) + d.due);
    }
    final rows = [
      for (final e in byCustomer.values) <String, Object?>{'code': e.$1, 'name': e.$2, for (final a in _aging) a.$1: e.$3[a.$1] ?? 0, 'total': e.$3['total'] ?? 0},
    ]..sort((a, b) => (b['total'] as double).compareTo(a['total'] as double));
    return (
      columns: [const ReportColumn('code', 'Customer Code'), const ReportColumn('name', 'Customer'), for (final a in _aging) ReportColumn(a.$1, a.$2, ColumnKind.amount, true), const ReportColumn('total', 'Total Due', ColumnKind.amount, true)],
      rows: rows,
      note: 'Amounts still owed on invoices as of ${_day(query.to ?? api.today)}, by days past the due date.',
    );
  }

  Future<_Built> abpTarget() async {
    final from = DateTime(query.from!.year, query.from!.month, 1);
    final targets = await q(
      '''SELECT t."salesPersonId"::text AS person, SUM(t.amount)::float8 AS amount FROM sales_targets t JOIN sales_target_budgets b ON b.id = t."budgetId"
          WHERE t."businessUnitId" = @unit::uuid AND b.basis::text = 'AMOUNT' AND t.month BETWEEN @start::date AND @to::date GROUP BY t."salesPersonId"''',
      {...params, 'start': _day(from)},
    );
    final target = {for (final t in targets) t['person'] as String: _n(t['amount'])};
    final totals = await totalsBy((r, _) => r['personId'] as String? ?? 'null');
    final ids = {...target.keys, ...totals.keys.where((k) => k != 'null')}.toList();
    final persons = ids.isEmpty ? const <Map<String, dynamic>>[] : await q('SELECT id::text AS id, name, designation FROM sales_persons WHERE id::text = ANY(@ids::text[])', {'ids': ids});
    return (
      columns: const [
        ReportColumn('name', 'Sales Force'),
        ReportColumn('designation', 'Designation'),
        ReportColumn('target', 'Target', ColumnKind.amount, true),
        ReportColumn('achieved', 'Achieved', ColumnKind.amount, true),
        ReportColumn('gap', 'Gap', ColumnKind.amount, true),
        ReportColumn('percent', 'Achievement %', ColumnKind.percent),
      ],
      rows: [
        for (final p in persons)
          () {
            final v = totals[p['id']] ?? _Totals();
            final goal = round2(target[p['id']] ?? 0), achieved = round2(v.sales - v.returns);
            return <String, Object?>{'name': p['name'], 'designation': p['designation'], 'target': goal, 'achieved': achieved, 'gap': round2(goal - achieved), 'percent': _pct(achieved, goal)};
          }(),
      ]..sort(_byName),
      note: 'ABP = annual business plan: the amount based targets of the months in the range. Achieved is delivered less approved returns in the area.',
    );
  }

  Future<_Built> collection() async {
    final rows = await q(
      '''
      SELECT x."collectionDate"::text AS date, x.number, x.kind::text AS kind, x.method::text AS method, x.reference, x."bankName", x.amount::float8 AS amount, c.code, c.name, g.name AS grp, sp.name AS person,
             o.name AS office, d.number AS delivery
        FROM sales_collections x $_customerJoins LEFT JOIN offices o ON o.id = x."officeId" LEFT JOIN sales_deliveries d ON d.id = x."deliveryId"
       WHERE ${party('x')} ${range('x."collectionDate"')} ORDER BY x."collectionDate", x.number LIMIT $_readLimit''',
      params,
    );
    return (
      columns: const [
        ReportColumn('date', 'Date', ColumnKind.date),
        ReportColumn('number', 'Receipt No'),
        ReportColumn('kind', 'Type'),
        ReportColumn('office', 'Office'),
        ReportColumn('code', 'Customer Code'),
        ReportColumn('name', 'Customer'),
        ReportColumn('region', 'Division'),
        ReportColumn('method', 'Method'),
        ReportColumn('reference', 'Reference'),
        ReportColumn('person', 'Collect By'),
        ReportColumn('amount', 'Amount', ColumnKind.amount, true),
      ],
      rows: [
        for (final r in rows)
          {
            'date': r['date'],
            'number': r['number'],
            'kind': r['delivery'] != null ? 'On delivery ${r['delivery']}' : (r['kind'] == 'ADVANCE' ? 'Advance' : 'By Invoice'),
            'office': r['office'],
            'code': r['code'],
            'name': r['name'],
            'region': r['grp'],
            'method': _methodLabels[r['method']] ?? r['method'],
            'reference': [r['reference'], r['bankName']].whereType<String>().where((s) => s.isNotEmpty).join(' · ').let((s) => s.isEmpty ? null : s),
            'person': r['person'],
            'amount': _n(r['amount']),
          },
      ],
      note: null,
    );
  }

  Future<_Built> customerDetails() async {
    final rows = await q(
      '''
      SELECT x."deliveryDate"::text AS date, x.number, x."challanNo" AS challan, x."dueDate"::text AS "dueDate", x."totalAmount"::float8 AS amount, c.code, c.name, sp.name AS person,
             ((CASE WHEN er.status::text = 'SUBMITTED' THEN er."totalAmount" ELSE 0 END)
               + (SELECT COALESCE(SUM(r."totalAmount"), 0) FROM sales_returns r WHERE r."deliveryId" = x.id AND r.status::text = 'SUBMITTED'))::float8 AS returned,
             (SELECT COALESCE(SUM(a.amount), 0) FROM sales_collection_allocations a JOIN sales_collections sc ON sc.id = a."collectionId" WHERE a."deliveryId" = x.id AND sc.status::text = 'SUBMITTED')::float8 AS collected
        FROM sales_deliveries x $_customerJoins LEFT JOIN sales_returns er ON er.id = x."exchangeReturnId"
       WHERE ${party('x')} AND x."officeId" IS NOT NULL ${range('x."deliveryDate"')} ORDER BY x."deliveryDate", x.number LIMIT $_readLimit''',
      params,
    );
    return (
      columns: const [
        ReportColumn('date', 'Invoice Date', ColumnKind.date),
        ReportColumn('invoice', 'Invoice No'),
        ReportColumn('challan', 'Challan No'),
        ReportColumn('code', 'Customer Code'),
        ReportColumn('name', 'Customer'),
        ReportColumn('person', 'Sales Force'),
        ReportColumn('amount', 'Invoice Amount', ColumnKind.amount, true),
        ReportColumn('returned', 'Returned', ColumnKind.amount, true),
        ReportColumn('collected', 'Collected', ColumnKind.amount, true),
        ReportColumn('due', 'Due', ColumnKind.amount, true),
        ReportColumn('dueDate', 'Due Date', ColumnKind.date),
      ],
      rows: [
        for (final r in rows)
          () {
            final total = _n(r['amount']), returned = round2(_n(r['returned'])), collected = round2(_n(r['collected']));
            return <String, Object?>{
              'date': r['date'],
              'invoice': r['number'],
              'challan': r['challan'],
              'code': r['code'],
              'name': r['name'],
              'person': r['person'],
              'amount': total,
              'returned': returned,
              'collected': collected,
              'due': round2(math.max(0, total - returned - collected)),
              'dueDate': r['dueDate'],
            };
          }(),
      ],
      note: null,
    );
  }

  Future<_Built> categoryComparison() async {
    final days = query.to!.difference(query.from!).inDays;
    final previousTo = query.from!.subtract(const Duration(days: 1));
    final previous = ReportQuery(from: previousTo.subtract(Duration(days: days)), to: previousTo);
    final path = await categoryPaths();
    final current = await itemTotals((l) => path(l['cat'] as String?));
    final before = await itemTotals((l) => path(l['cat'] as String?), previous);
    final names = {...current.keys, ...before.keys}.toList()..sort();
    return (
      columns: const [
        ReportColumn('name', 'Item Category'),
        ReportColumn('previousQty', 'Previous Qty', ColumnKind.qty, true),
        ReportColumn('previous', 'Previous Net Sales', ColumnKind.amount, true),
        ReportColumn('currentQty', 'Current Qty', ColumnKind.qty, true),
        ReportColumn('current', 'Current Net Sales', ColumnKind.amount, true),
        ReportColumn('change', 'Change', ColumnKind.amount, true),
        ReportColumn('growth', 'Growth %', ColumnKind.percent),
      ],
      rows: [
        for (final name in names)
          () {
            final now = current[name], then = before[name];
            final currentNet = now == null ? 0.0 : round2(now.amount - now.returns), previousNet = then == null ? 0.0 : round2(then.amount - then.returns);
            return <String, Object?>{
              'name': name,
              'previousQty': then == null ? 0.0 : round3(then.qty - then.returnQty),
              'previous': previousNet,
              'currentQty': now == null ? 0.0 : round3(now.qty - now.returnQty),
              'current': currentNet,
              'change': round2(currentNet - previousNet),
              'growth': previousNet != 0 ? ((currentNet - previousNet) / previousNet.abs() * 10000).round() / 100 : null,
            };
          }(),
      ],
      note: 'Previous period: ${_day(previous.from!)} to ${_day(previous.to!)} (same number of days).',
    );
  }

  Future<_Built> orderBooking() async {
    final orders = await q(
      '''
      SELECT x."orderDate"::text AS date, x.number, x.status::text AS status, x."paymentMethod"::text AS payment, x."salesTotal"::float8 AS total, c.name, sp.name AS person,
             (SELECT COALESCE(SUM(l.qty), 0) FROM sales_order_lines l WHERE l."orderId" = x.id)::float8 AS ordered,
             (SELECT COALESCE(SUM(l."deliveredQty"), 0) FROM sales_order_lines l WHERE l."orderId" = x.id)::float8 AS delivered
        FROM sales_orders x $_customerJoins
       WHERE ${party('x', status: "<> 'CANCELLED'")} ${range('x."orderDate"')} ORDER BY x."orderDate", x.number LIMIT $_readLimit''',
      params,
    );
    return (
      columns: const [
        ReportColumn('date', 'SO Date', ColumnKind.date),
        ReportColumn('number', 'SO No'),
        ReportColumn('name', 'Customer'),
        ReportColumn('person', 'Sales Force'),
        ReportColumn('status', 'Status'),
        ReportColumn('payment', 'Payment'),
        ReportColumn('qty', 'Ordered Qty', ColumnKind.qty, true),
        ReportColumn('delivered', 'Delivered Qty', ColumnKind.qty, true),
        ReportColumn('percent', 'Delivered %', ColumnKind.percent),
        ReportColumn('amount', 'Amount', ColumnKind.amount, true),
      ],
      rows: [
        for (final o in orders)
          {
            'date': o['date'],
            'number': o['number'],
            'name': o['name'],
            'person': o['person'],
            'status': _orderStatusLabels[o['status']] ?? o['status'],
            'payment': _paymentLabels[o['payment']] ?? o['payment'],
            'qty': round3(_n(o['ordered'])),
            'delivered': round3(_n(o['delivered'])),
            'percent': _pct(_n(o['delivered']), _n(o['ordered'])),
            'amount': _n(o['total']),
          },
      ],
      note: null,
    );
  }

  Future<_Built> creditUtilization() async {
    final customers = await q(
      '''
      SELECT c.id::text AS id, c.code, c.name, c."creditLimit"::float8 AS "limit", g.name AS grp, t.name AS territory, sp.name AS person
        FROM customers c LEFT JOIN customer_groups g ON g.id = c."customerGroupId" LEFT JOIN sales_areas t ON t.id = c."territoryId" LEFT JOIN sales_persons sp ON sp.id = c."salesPersonId"
       WHERE c."businessUnitId" = @unit::uuid AND c."creditLimit" > 0 AND $customerSql
             ${query.customerId == null ? '' : 'AND c.id = @customer::uuid'} ${query.salesPersonId == null ? '' : 'AND c."salesPersonId" = @person::uuid'}
             ${query.officeId == null ? '' : '''AND EXISTS (SELECT 1 FROM sales_deliveries d WHERE d."customerId" = c.id AND d."officeId" = @office::uuid)'''}
       ORDER BY c.code''',
      params,
    );
    final outstanding = await _outstanding([for (final c in customers) c['id'] as String]);
    final rows = [
      for (final c in customers)
        () {
          final limit = _n(c['limit']), out = outstanding[c['id']] ?? 0;
          return <String, Object?>{'code': c['code'], 'name': c['name'], 'group': c['grp'], 'territory': c['territory'], 'person': c['person'], 'limit': limit, 'outstanding': out, 'available': round2(limit - out), 'utilization': _pct(out, limit)};
        }(),
    ];
    final at = query.utilization;
    return (
      columns: const [
        ReportColumn('code', 'Customer Code'),
        ReportColumn('name', 'Customer'),
        ReportColumn('group', 'Customer Group'),
        ReportColumn('territory', 'Base'),
        ReportColumn('person', 'Sales Person'),
        ReportColumn('limit', 'Credit Limit', ColumnKind.amount, true),
        ReportColumn('outstanding', 'Outstanding', ColumnKind.amount, true),
        ReportColumn('available', 'Available', ColumnKind.amount, true),
        ReportColumn('utilization', 'Credit Utilization %', ColumnKind.percent),
      ],
      rows: [for (final r in rows) if (at == null || ((r['utilization'] as double?) ?? 0) >= at) r],
      note: 'Outstanding is what is still owed as of today; utilization = outstanding ÷ credit limit.',
    );
  }

  /// What each customer still owes as of today (the ERP's customerBalances + ageBalance).
  Future<Map<String, double>> _outstanding(List<String> ids) async {
    if (ids.isEmpty) return const {};
    final p = {'unit': unit, 'ids': ids, 'asOf': _day(api.today)};
    const s = '"businessUnitId" = @unit::uuid AND status::text = \'SUBMITTED\' AND "customerId"::text = ANY(@ids::text[])';
    final invoices = await q('''SELECT "customerId"::text AS c, SUM("totalAmount")::float8 AS a FROM sales_deliveries WHERE $s AND "deliveryDate" <= @asOf::date GROUP BY 1''', p);
    final collected = await q('SELECT "customerId"::text AS c, SUM(amount)::float8 AS a FROM sales_collections WHERE $s AND "collectionDate" <= @asOf::date GROUP BY 1', p);
    final returned = await q('SELECT "customerId"::text AS c, SUM("totalAmount")::float8 AS a FROM sales_returns WHERE $s AND "returnDate" <= @asOf::date GROUP BY 1', p);
    final owed = {for (final r in invoices) r['c'] as String: _n(r['a'])};
    final credits = <String, double>{};
    for (final r in [...collected, ...returned]) {
      if (owed.containsKey(r['c'])) credits[r['c'] as String] = (credits[r['c']] ?? 0) + _n(r['a']);
    }
    return {for (final e in owed.entries) e.key: round2(math.max(0, e.value - (credits[e.key] ?? 0)))};
  }

  Future<_Built> returnReport() async {
    final rows = await q(
      '''
      SELECT x."returnDate"::text AS date, x.number, x.kind::text AS kind, x.mode::text AS mode, x.status::text AS status, x."totalQty"::float8 AS qty, x."totalAmount"::float8 AS amount,
             c.name, sp.name AS person, d.number AS invoice
        FROM sales_returns x $_customerJoins LEFT JOIN sales_deliveries d ON d.id = x."deliveryId"
       WHERE ${party('x', status: "<> 'CANCELLED'")} ${range('x."returnDate"')} ORDER BY x."returnDate", x.number LIMIT $_readLimit''',
      params,
    );
    return (
      columns: const [
        ReportColumn('date', 'Return Date', ColumnKind.date),
        ReportColumn('number', 'Return No'),
        ReportColumn('type', 'Return Type'),
        ReportColumn('kind', 'Type'),
        ReportColumn('status', 'Status'),
        ReportColumn('invoice', 'Invoice No'),
        ReportColumn('name', 'Customer'),
        ReportColumn('person', 'Sales Force'),
        ReportColumn('qty', 'Quantity', ColumnKind.qty, true),
        ReportColumn('amount', 'Return Amount', ColumnKind.amount, true),
      ],
      rows: [
        for (final r in rows)
          {
            'date': r['date'],
            'number': r['number'],
            'type': _returnModeLabels[r['mode']],
            'kind': _returnKindLabels[r['kind']],
            'status': _returnStatusLabels[r['status']],
            'invoice': r['invoice'],
            'name': r['name'],
            'person': r['person'],
            'qty': _n(r['qty']),
            'amount': _n(r['amount']),
          },
      ],
      note: 'Pending returns are listed but credit the customer only once approved.',
    );
  }

  /// Commission Report (the ERP's commissionReport): delivered less approved returns of the
  /// commission's items, by its sales force, at the commission's rate.
  Future<_Built> commission() async {
    final cats = await categoryTree();
    final from = query.from!, to = query.to!;
    final commissions = await q(
      '''SELECT s.id::text AS id, s.name, s."salesPersonId"::text AS person, sp.name AS "personName", s."customerGroupId"::text AS grp, s."fromDate"::text AS "fromDate", s."toDate"::text AS "toDate"
           FROM sales_commissions s JOIN sales_persons sp ON sp.id = s."salesPersonId"
          WHERE s."businessUnitId" = @unit::uuid AND s.status::text = 'SUBMITTED' AND s."fromDate" <= @to::date AND s."toDate" >= @from::date''',
      params,
    );
    final lines = <ReportRow>[];
    for (final c in commissions) {
      final rates = {
        for (final r in await q('SELECT "itemId"::text AS item, basis::text AS basis, value::float8 AS value FROM sales_commission_lines WHERE "commissionId" = @id::uuid', {'id': c['id']})) r['item'] as String: r,
      };
      if (rates.isEmpty) continue;
      final start = DateTime.parse(c['fromDate'] as String), end = DateTime.parse(c['toDate'] as String);
      final dl = await q(
        '''
        SELECT l.id::text AS id, l."itemId"::text AS item, l.qty::float8 AS qty, l.amount::float8 AS amount, i.code, i.name AS "itemName", i."categoryId"::text AS cat,
               d.number, d."deliveryDate"::text AS date, cu.name AS customer,
               (SELECT COALESCE(SUM(rl.qty), 0) FROM sales_return_lines rl JOIN sales_returns r ON r.id = rl."returnId" WHERE rl."deliveryLineId" = l.id AND r.status::text = 'SUBMITTED')::float8 AS returned
          FROM sales_delivery_lines l JOIN sales_deliveries d ON d.id = l."deliveryId" JOIN items i ON i.id = l."itemId" JOIN customers cu ON cu.id = d."customerId"
         WHERE l."itemId"::text = ANY(@items::text[]) AND d.status::text = 'SUBMITTED' AND d."salesPersonId" = @person::uuid
               AND d."deliveryDate" BETWEEN @start::date AND @end::date ${query.officeId == null ? '' : 'AND d."officeId" = @office::uuid'}
               ${c['grp'] == null ? '' : 'AND cu."customerGroupId" = @grp::uuid'}''',
        {
          'items': rates.keys.toList(),
          'person': c['person'],
          'start': _day(from.isAfter(start) ? from : start),
          'end': _day(to.isBefore(end) ? to : end),
          'office': query.officeId,
          'grp': c['grp'],
        },
      );
      for (final l in dl) {
        if (cats != null && (l['cat'] == null || !cats.contains(l['cat']))) continue;
        final delivered = _n(l['qty']);
        final qty = round3(math.max(0, delivered - _n(l['returned'])));
        if (qty <= 0) continue;
        final amount = round2(_n(l['amount']) * qty / delivered);
        final rate = rates[l['item']]!;
        final value = _n(rate['value']);
        lines.add({
          'date': l['date'],
          'invoice': l['number'],
          'person': c['personName'],
          'name': l['customer'],
          'item': '${l['code']} - ${l['itemName']}',
          'qty': qty,
          'amount': amount,
          'basis': rate['basis'] == 'AMOUNT' ? 'Amount' : 'Percent',
          'rate': value,
          'commission': round2(rate['basis'] == 'AMOUNT' ? qty * value : amount * value / 100),
          'setup': c['name'],
        });
      }
    }
    lines.sort((a, b) => '${a['date']}${a['invoice']}'.compareTo('${b['date']}${b['invoice']}'));
    if (query.summary) {
      final sum = <String, ReportRow>{};
      for (final l in lines) {
        final name = query.viewBy == 'ITEM' ? l['item'] as String : l['person'] as String;
        final r = sum[name] ??= {'name': name, 'qty': 0.0, 'amount': 0.0, 'commission': 0.0};
        r['qty'] = round3((r['qty'] as double) + (l['qty'] as double));
        r['amount'] = round2((r['amount'] as double) + (l['amount'] as double));
        r['commission'] = round2((r['commission'] as double) + (l['commission'] as double));
      }
      return (
        columns: [
          ReportColumn('name', query.viewBy == 'ITEM' ? 'Item' : 'Employee'),
          const ReportColumn('qty', 'Quantity', ColumnKind.qty, true),
          const ReportColumn('amount', 'Sales Amount', ColumnKind.amount, true),
          const ReportColumn('commission', 'Commission', ColumnKind.amount, true),
        ],
        rows: sum.values.toList()..sort((a, b) => (b['commission'] as double).compareTo(a['commission'] as double)),
        note: 'Delivered less approved returns, at each Commission Setup rate.',
      );
    }
    return (
      columns: const [
        ReportColumn('date', 'Date', ColumnKind.date),
        ReportColumn('invoice', 'Invoice No'),
        ReportColumn('person', 'Employee'),
        ReportColumn('name', 'Customer'),
        ReportColumn('item', 'Item'),
        ReportColumn('qty', 'Quantity', ColumnKind.qty, true),
        ReportColumn('amount', 'Sales Amount', ColumnKind.amount, true),
        ReportColumn('basis', 'Basis'),
        ReportColumn('rate', 'Rate', ColumnKind.number),
        ReportColumn('commission', 'Commission', ColumnKind.amount, true),
        ReportColumn('setup', 'Commission Setup'),
      ],
      rows: lines,
      note: 'Delivered less approved returns, at each Commission Setup rate.',
    );
  }
}

extension<T> on T {
  R let<R>(R Function(T) f) => f(this);
}
