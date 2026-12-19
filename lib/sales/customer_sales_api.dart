import 'dart:math' as math;

import '../core/database.dart';
import 'sales_access.dart';
import 'sales_pricing.dart';

export 'sales_access.dart' show SalesException, SalesScope;

class CustomerSalesQuery {
  const CustomerSalesQuery({required this.from, required this.to, this.officeId, this.areaId, this.customerGroupId, this.customerId, this.groupWise = false, this.netWeight = false});
  final DateTime from, to;

  /// [areaId]: a Sales Setup place; its customers and everyone below.
  final String? officeId, areaId, customerGroupId, customerId;

  /// Grouped by customer group instead of the sales area path.
  final bool groupWise;

  /// With the net weight sold (item net weight x net quantity).
  final bool netWeight;
}

/// The figures of a customer, or of many added up, by column key.
typedef CustomerSalesFigures = Map<String, double>;

/// Number columns in the ERP's order (quantities are hidden by "Amount Only").
const customerSalesColumns = <({String key, String label, bool qty})>[
  (key: 'opening', label: 'Opening Balance', qty: false),
  (key: 'salesQty', label: 'Sales Qty', qty: true),
  (key: 'sales', label: 'Sales', qty: false),
  (key: 'returnQty', label: 'Return Qty', qty: true),
  (key: 'returns', label: 'Sales Return', qty: false),
  (key: 'netQty', label: 'Net Sales Qty', qty: true),
  (key: 'netSales', label: 'Net Sales', qty: false),
  (key: 'netWeight', label: 'Net Weight', qty: true),
  (key: 'collection', label: 'Bank / Cash Collection', qty: false),
  (key: 'adjustment', label: 'Adjustments / discount', qty: false),
  (key: 'vatAit', label: 'VAT / AIT', qty: false),
  (key: 'closing', label: 'Closing Balance', qty: false),
  (key: 'overdue', label: 'OD', qty: false),
];

class CustomerSalesRow {
  const CustomerSalesRow({required this.customerId, required this.code, required this.name, required this.customerGroup, required this.salesForce, required this.figures});
  final String customerId, code, name;
  final String? customerGroup, salesForce;
  final CustomerSalesFigures figures;

  static CustomerSalesFigures sum(Iterable<CustomerSalesRow> rows) => {
        for (final c in customerSalesColumns) c.key: round3(rows.fold(0.0, (s, r) => s + (r.figures[c.key] ?? 0))),
      };
}

/// The customers of one place ("National", "Division", "Base") or customer group.
class CustomerSalesGroup {
  CustomerSalesGroup(this.path);
  final List<String> path;
  final rows = <CustomerSalesRow>[];
}

/// A line of the table: a group's heading, a customer, or the total of a group that ends.
sealed class CustomerSalesLine {
  const CustomerSalesLine();
}

class CustomerSalesHeading extends CustomerSalesLine {
  const CustomerSalesHeading(this.path);
  final List<String> path;
}

class CustomerSalesEntry extends CustomerSalesLine {
  const CustomerSalesEntry(this.no, this.row);
  final int no;
  final CustomerSalesRow row;
}

class CustomerSalesTotal extends CustomerSalesLine {
  const CustomerSalesTotal(this.label, this.figures, {this.grand = false});
  final String label;
  final CustomerSalesFigures figures;
  final bool grand;
}

/// Heading, customers, then "Total of …" for every level that ends (deepest first), and the
/// grand total (the ERP's layout).
List<CustomerSalesLine> customerSalesLines(List<CustomerSalesGroup> groups) {
  final lines = <CustomerSalesLine>[];
  bool under(List<String> path, List<String> prefix) => path.length >= prefix.length && [for (var i = 0; i < prefix.length; i++) path[i] == prefix[i]].every((same) => same);
  for (final (at, g) in groups.indexed) {
    lines.add(CustomerSalesHeading(g.path));
    for (final (i, r) in g.rows.indexed) {
      lines.add(CustomerSalesEntry(i + 1, r));
    }
    final next = at + 1 < groups.length ? groups[at + 1].path : const <String>[];
    var common = 0;
    while (common < g.path.length && common < next.length && next[common] == g.path[common]) {
      common++;
    }
    for (var level = g.path.length - 1; level >= common; level--) {
      final prefix = g.path.sublist(0, level + 1);
      lines.add(CustomerSalesTotal('Total of ${g.path[level]}', CustomerSalesRow.sum(groups.where((c) => under(c.path, prefix)).expand((c) => c.rows))));
    }
  }
  if (groups.isNotEmpty) lines.add(CustomerSalesTotal('Grand Total', CustomerSalesRow.sum(groups.expand((g) => g.rows)), grand: true));
  return lines;
}

/// Sales Setup down to the layer customers are linked to (e.g. National, Division, Base).
class SalesAreaTree {
  const SalesAreaTree(this.layers, this.nodes);
  final List<({String id, String name})> layers;
  final List<SalesAreaNode> nodes;

  List<String> pathOf(SalesAreaNode node) {
    final byId = {for (final n in nodes) n.id: n};
    final path = <String>[];
    for (SalesAreaNode? at = node; at != null && path.length < 20; at = byId[at.parentId]) {
      path.insert(0, at.name);
    }
    return path;
  }

  /// The places of [layerId], only those below [above] when one is chosen.
  List<SalesAreaNode> under(String layerId, String? above) {
    final byId = {for (final n in nodes) n.id: n};
    bool below(SalesAreaNode node) {
      var steps = 0;
      for (SalesAreaNode? at = node; at != null && steps++ < 20; at = byId[at.parentId]) {
        if (at.id == above) return true;
      }
      return false;
    }

    return [for (final n in nodes) if (n.layerId == layerId && (above == null || below(n))) n];
  }
}

typedef SalesAreaNode = ({String id, String layerId, String? parentId, String name, String? salesAreaId});

enum LedgerDocument { order, delivery, salesReturn, collection }

class CustomerLedgerEntry {
  const CustomerLedgerEntry({required this.date, required this.office, required this.voucherId, required this.number, required this.contra, required this.narration, required this.debit, required this.credit, this.document, this.documentId, this.balance = 0});
  final String date, number, contra, narration;
  final String? office;

  /// The posted journal voucher; null = not posted to accounts yet.
  final String? voucherId;

  /// The sales document behind the entry (a sale made from an order: its order).
  final LedgerDocument? document;
  final String? documentId;
  final double debit, credit;

  /// Running balance, from the opening one.
  final double balance;
}

class CustomerLedger {
  const CustomerLedger({required this.code, required this.name, required this.opening, required this.entries, required this.debit, required this.credit});
  final String code, name;
  final double opening, debit, credit;
  final List<CustomerLedgerEntry> entries;

  /// During the period.
  double get balance => round2(debit - credit);
  double get closing => round2(opening + balance);
}

class JournalDetail {
  const JournalDetail({required this.number, required this.date, required this.type, required this.office, required this.narration, required this.createdBy, required this.lines});
  final String number, date, type, narration, createdBy;
  final String? office;
  final List<({String code, String name, String? remarks, double debit, double credit})> lines;
}

double _n(Object? v) => (v as num?)?.toDouble() ?? 0;

/// Vouchers the sales documents post.
const _salesSources = "('SALES_DELIVERY', 'SALES_RETURN', 'SALES_COLLECTION')";

/// Sales Analytics › Customer Sales (Details) with its customer ledger and journal details,
/// ported from the ERP's reports/customer-sales.service.ts.
class CustomerSalesApi {
  CustomerSalesApi(Database db, {required String userId, Query? query}) : _access = SalesAccess(db, userId: userId, query: query);
  final SalesAccess _access;

  Query get _q => _access.q;

  Future<SalesAreaTree> tree(SalesScope scope) => SalesAccess.guard(() async {
    final p = {'unit': scope.unit.id};
    // The layers above and including the territory layer (all of them when none is marked).
    final layers = await _q(
      '''SELECT l.id::text AS id, l.name FROM sales_territory_layers l WHERE l."businessUnitId" = @unit::uuid
            AND l.level <= COALESCE((SELECT MIN(t.level) FROM sales_territory_layers t WHERE t."businessUnitId" = l."businessUnitId" AND t."isTerritory"), l.level) ORDER BY l.level''',
      p,
    );
    final ids = [for (final l in layers) l['id'] as String];
    final nodes = ids.isEmpty
        ? const <Map<String, dynamic>>[]
        : await _q('SELECT id::text AS id, "layerId"::text AS layer, "parentId"::text AS parent, name, "salesAreaId"::text AS area FROM sales_territory_nodes WHERE "layerId"::text = ANY(@ids::text[]) AND "isActive" ORDER BY name', {'ids': ids});
    return SalesAreaTree(
      [for (final l in layers) (id: l['id'] as String, name: l['name'] as String)],
      [for (final n in nodes) (id: n['id'] as String, layerId: n['layer'] as String, parentId: n['parent'] as String?, name: n['name'] as String, salesAreaId: n['area'] as String?)],
    );
  });

  static String _office(String? officeId, String x) => officeId == null ? '' : 'AND $x."officeId" = @office::uuid';

  /// Posted vouchers not made from a sales document (manual journals, imported ledgers).
  static String _gl(String? officeId) => '''v.status = 'POSTED' AND (v."sourceType" IS NULL OR v."sourceType" NOT IN $_salesSources) ${_office(officeId, 'v')}''';

  /// The report column a journal against a customer belongs to; anything else is an adjustment.
  static String _column(String? transType, String? journalType) => switch (transType) {
        'CUSTOMER_OPENING' => 'opening',
        'CUSTOMER_SALES' => 'sales',
        'CUSTOMER_SALES_RETURN' => 'returns',
        'CUSTOMER_COLLECTION' => 'collection',
        'CUSTOMER_VAT_AIT' => 'vatAit',
        _ => journalType == 'RECEIPT' ? 'collection' : 'adjustment',
      };

  static void _check(DateTime from, DateTime to) {
    if (to.isBefore(from)) throw SalesException('From Date must be on or before To Date.');
  }

  /// One row per customer with any balance or activity, grouped by sales area.
  Future<List<CustomerSalesGroup>> report(SalesScope scope, SalesAreaTree tree, CustomerSalesQuery query) => SalesAccess.guard(() async {
    _check(query.from, query.to);
    final p = {
      'unit': scope.unit.id,
      'from': salesDay(query.from),
      'to': salesDay(query.to),
      'office': query.officeId,
      'area': query.areaId,
      'group': query.customerGroupId,
      'customer': query.customerId,
      ...scope.areaParams,
    };
    final customerSql = [
      'c."businessUnitId" = @unit::uuid',
      if (query.customerId != null) 'c.id = @customer::uuid',
      if (query.customerGroupId != null) 'c."customerGroupId" = @group::uuid',
      if (query.areaId != null)
        '''c."territoryId" IN (WITH RECURSIVE below AS (SELECT id, "salesAreaId" FROM sales_territory_nodes WHERE id = @area::uuid UNION SELECT n.id, n."salesAreaId" FROM sales_territory_nodes n JOIN below b ON n."parentId" = b.id)
             SELECT "salesAreaId" FROM below WHERE "salesAreaId" IS NOT NULL)''',
      scope.areaSql('c'),
    ].join(' AND ');
    String live(String table, String date) =>
        '''FROM $table x JOIN customers c ON c.id = x."customerId" WHERE x."businessUnitId" = @unit::uuid AND x.status::text = 'SUBMITTED' ${_office(query.officeId, 'x')} AND x."$date" <= @to::date AND $customerSql''';
    String documents(String table, String date) =>
        '''SELECT x."customerId"::text AS id, SUM(x."totalAmount") FILTER (WHERE x."$date" < @from::date)::float8 AS opening, SUM(x."totalQty") FILTER (WHERE x."$date" >= @from::date)::float8 AS qty,
                  SUM(x."totalAmount") FILTER (WHERE x."$date" >= @from::date)::float8 AS amount ${live(table, date)} GROUP BY 1''';
    String weights(String table, String lines, String key, String date) =>
        '''SELECT x."customerId"::text AS id, SUM((SELECT SUM(l.qty * COALESCE(i."netWeight", 0)) FROM $lines l JOIN items i ON i.id = l."itemId" WHERE l."$key" = x.id))::float8 AS weight
             ${live(table, date)} AND x."$date" >= @from::date GROUP BY 1''';

    final [customers, delivered, returned, collected, journals, soldWeight, returnedWeight] = await Future.wait([
      _q(
        '''SELECT c.id::text AS id, c.code, c.name, g.name AS grp, c."territoryId"::text AS area, t.name AS territory, sp.name AS person
             FROM customers c LEFT JOIN customer_groups g ON g.id = c."customerGroupId" LEFT JOIN sales_areas t ON t.id = c."territoryId" LEFT JOIN sales_persons sp ON sp.id = c."salesPersonId" WHERE $customerSql''',
        p,
      ),
      _q(documents('sales_deliveries', 'deliveryDate'), p),
      _q(documents('sales_returns', 'returnDate'), p),
      // VAT / AIT the customer deducted at source is kept apart; "Adjust With GL" is an adjustment.
      _q(
        '''SELECT x."customerId"::text AS id, x."collectionDate" < @from::date AS before, x."adjustAccountId" IS NOT NULL AS adjust, SUM(x.amount)::float8 AS amount,
                  SUM((SELECT SUM(d.amount) FROM sales_collection_deductions d WHERE d."collectionId" = x.id AND d.expense ~* '\\y(vat|ait|tds|tax)\\y'))::float8 AS vat ${live('sales_collections', 'collectionDate')} GROUP BY 1, 2, 3''',
        p,
      ),
      _q(
        '''SELECT l."partnerId"::text AS id, v."transactionDate" < @from::date AS before, v."transType" AS type, v."journalType" AS journal, SUM(l.debit)::float8 AS debit, SUM(l.credit)::float8 AS credit
             FROM journal_voucher_lines l JOIN journal_vouchers v ON v.id = l."voucherId" JOIN customers c ON c.id = l."partnerId"
            WHERE l."partnerType" = 'CUSTOMER' AND ${_gl(query.officeId)} AND v."transactionDate" <= @to::date AND $customerSql GROUP BY 1, 2, 3, 4''',
        p,
      ),
      if (query.netWeight) ...[_q(weights('sales_deliveries', 'sales_delivery_lines', 'deliveryId', 'deliveryDate'), p), _q(weights('sales_returns', 'sales_return_lines', 'returnId', 'returnDate'), p)] else ...[Future.value(const <Map<String, dynamic>>[]), Future.value(const <Map<String, dynamic>>[])],
    ]);

    final totals = <String, Map<String, double>>{};
    void add(Object? id, String key, double v) => (totals[id as String] ??= {}).update(key, (old) => old + v, ifAbsent: () => v);
    for (final r in delivered) {
      add(r['id'], 'opening', _n(r['opening']));
      add(r['id'], 'salesQty', _n(r['qty']));
      add(r['id'], 'sales', _n(r['amount']));
    }
    for (final r in returned) {
      add(r['id'], 'opening', -_n(r['opening']));
      add(r['id'], 'returnQty', _n(r['qty']));
      add(r['id'], 'returns', _n(r['amount']));
    }
    for (final r in collected) {
      final amount = _n(r['amount']), vat = _n(r['vat']);
      if (r['before'] == true) {
        add(r['id'], 'opening', -amount);
      } else {
        add(r['id'], 'vatAit', vat);
        add(r['id'], r['adjust'] == true ? 'adjustment' : 'collection', amount - vat);
      }
    }
    for (final r in journals) {
      final column = r['before'] == true ? 'opening' : _column(r['type'] as String?, r['journal'] as String?);
      final net = _n(r['debit']) - _n(r['credit']);
      add(r['id'], column, column == 'opening' || column == 'sales' ? net : -net);
    }
    for (final r in soldWeight) {
      add(r['id'], 'weight', _n(r['weight']));
    }
    for (final r in returnedWeight) {
      add(r['id'], 'weight', -_n(r['weight']));
    }

    final active = [
      for (final c in customers)
        if (totals[c['id']] case final v? when const ['opening', 'sales', 'returns', 'collection', 'adjustment', 'vatAit'].any((k) => (v[k] ?? 0).abs() >= 0.005)) c,
    ];
    final overdue = await _overdue(scope.unit.id, p['to'] as String, [for (final c in active) c['id'] as String]);
    final pathOfArea = {for (final n in tree.nodes) ?n.salesAreaId: tree.pathOf(n)};

    final groups = <String, CustomerSalesGroup>{};
    for (final c in active) {
      final v = totals[c['id']]!;
      double at(String key) => v[key] ?? 0;
      // A territory not placed in Sales Setup, or no territory at all, is a group of its own.
      final path = query.groupWise
          ? [c['grp'] as String? ?? 'No Customer Group']
          : pathOfArea[c['area']] ?? [c['territory'] == null ? 'No Sales Territory' : '${c['territory']} (not in Sales Setup)'];
      final opening = round2(at('opening')), netSales = round2(at('sales') - at('returns'));
      (groups[path.join('\u0000')] ??= CustomerSalesGroup(path)).rows.add(
        CustomerSalesRow(
          customerId: c['id'] as String,
          code: c['code'] as String,
          name: c['name'] as String,
          customerGroup: c['grp'] as String?,
          salesForce: c['person'] as String?,
          figures: {
            'opening': opening,
            'salesQty': round3(at('salesQty')),
            'sales': round2(at('sales')),
            'returnQty': round3(at('returnQty')),
            'returns': round2(at('returns')),
            'netQty': round3(at('salesQty') - at('returnQty')),
            'netSales': netSales,
            'collection': round2(at('collection')),
            'adjustment': round2(at('adjustment')),
            'vatAit': round2(at('vatAit')),
            'closing': round2(opening + netSales - at('collection') - at('adjustment') - at('vatAit')),
            'overdue': overdue[c['id']] ?? 0,
            if (query.netWeight) 'netWeight': round3(at('weight')),
          },
        ),
      );
    }
    int byText(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());
    for (final g in groups.values) {
      g.rows.sort((a, b) => byText(a.name, b.name));
    }
    return groups.values.toList()
      ..sort((a, b) {
        for (var i = 0; i < a.path.length; i++) {
          final order = byText(a.path[i], i < b.path.length ? b.path[i] : '');
          if (order != 0) return order;
        }
        return a.path.length - b.path.length;
      });
  });

  /// What is past due on [day] for each customer: credits settle the oldest first (the ERP's
  /// customerBalances and ageBalance).
  Future<Map<String, double>> _overdue(String unit, String day, List<String> ids) async {
    if (ids.isEmpty) return const {};
    String where(String date) => '"businessUnitId" = @unit::uuid AND status::text = \'SUBMITTED\' AND "customerId"::text = ANY(@ids::text[]) AND "$date" <= @day::date';
    final rows = await _q(
      '''
      WITH d AS (SELECT "customerId" AS id, COALESCE(SUM("totalAmount") FILTER (WHERE "dueDate" < @day::date), 0) AS past FROM sales_deliveries WHERE ${where('deliveryDate')} GROUP BY 1),
           k AS (SELECT "customerId" AS id, amount FROM sales_collections WHERE ${where('collectionDate')} UNION ALL SELECT "customerId", "totalAmount" FROM sales_returns WHERE ${where('returnDate')})
      SELECT d.id::text AS id, (d.past - COALESCE((SELECT SUM(k.amount) FROM k WHERE k.id = d.id), 0))::float8 AS overdue FROM d''',
      {'unit': unit, 'day': day, 'ids': ids},
    );
    return {for (final r in rows) r['id'] as String: round2(math.max(0, _n(r['overdue'])))};
  }

  /// The customer's sales, returns, collections and journals in the period, each with its voucher.
  Future<CustomerLedger> ledger(SalesScope scope, {required String customerId, required DateTime from, required DateTime to, String? officeId}) => SalesAccess.guard(() async {
    _check(from, to);
    final p = {'unit': scope.unit.id, 'customer': customerId, 'office': officeId, 'from': salesDay(from), 'to': salesDay(to), ...scope.areaParams};
    final customer = await _access.one('SELECT c.code, c.name FROM customers c WHERE c.id = @customer::uuid AND c."businessUnitId" = @unit::uuid AND ${scope.areaSql('c')}', p);
    if (customer == null) throw SalesException('Customer not found.');
    final live = '''x."businessUnitId" = @unit::uuid AND x.status::text = 'SUBMITTED' AND x."customerId" = @customer::uuid ${_office(officeId, 'x')}''';
    String period(String date) => 'AND $date BETWEEN @from::date AND @to::date';
    // The voucher a sales document posted, and the accounts on the other side of the customer's entry.
    String voucher(String source, String side) =>
        '''(SELECT v.id::text FROM journal_vouchers v WHERE v."sourceType" = '$source' AND v."sourceId" = x.id) AS voucher, (SELECT v."voucherNumber" FROM journal_vouchers v WHERE v."sourceType" = '$source' AND v."sourceId" = x.id) AS posted,
           (SELECT string_agg(n.name, ', ' ORDER BY n.at) FROM (SELECT l."accountName" AS name, MIN(l."lineNo") AS at FROM journal_voucher_lines l JOIN journal_vouchers v ON v.id = l."voucherId" WHERE v."sourceType" = '$source' AND v."sourceId" = x.id AND l.$side > 0 GROUP BY 1) n) AS contra''';
    const own = '''l."partnerType" = 'CUSTOMER' AND l."partnerId" = @customer::uuid''';
    final [sales, returns, collections, journals, [opening]] = await Future.wait([
      _q(
        '''SELECT x.id::text AS id, x.number, x."challanNo" AS challan, x."deliveryDate"::text AS date, x."totalAmount"::float8 AS amount, o.name AS office, so.id::text AS "orderId", so.number AS so, ${voucher('SALES_DELIVERY', 'credit')}
             FROM sales_deliveries x LEFT JOIN offices o ON o.id = x."officeId" LEFT JOIN sales_orders so ON so.id = x."salesOrderId" WHERE $live ${period('x."deliveryDate"')}''',
        p,
      ),
      _q(
        '''SELECT x.id::text AS id, x.number, x."returnDate"::text AS date, x."totalAmount"::float8 AS amount, o.name AS office, d.number AS invoice, ${voucher('SALES_RETURN', 'debit')}
             FROM sales_returns x LEFT JOIN offices o ON o.id = x."officeId" LEFT JOIN sales_deliveries d ON d.id = x."deliveryId" WHERE $live ${period('x."returnDate"')}''',
        p,
      ),
      _q(
        '''SELECT x.id::text AS id, x.number, x."collectionDate"::text AS date, x.amount::float8 AS amount, x.method::text AS method, x.reference, x."moneyReceiptNo" AS receipt, o.name AS office, ${voucher('SALES_COLLECTION', 'debit')}
             FROM sales_collections x LEFT JOIN offices o ON o.id = x."officeId" WHERE $live ${period('x."collectionDate"')}''',
        p,
      ),
      _q(
        '''SELECT v.id::text AS id, v."voucherNumber" AS number, v."transactionDate"::text AS date, v."officeName" AS office, v.narration,
                  (SELECT SUM(l.debit) FROM journal_voucher_lines l WHERE l."voucherId" = v.id AND $own)::float8 AS debit, (SELECT SUM(l.credit) FROM journal_voucher_lines l WHERE l."voucherId" = v.id AND $own)::float8 AS credit,
                  (SELECT string_agg(n.name, ', ' ORDER BY n.at) FROM (SELECT COALESCE(NULLIF(l.narration, ''), l."accountName") AS name, MIN(l."lineNo") AS at FROM journal_voucher_lines l WHERE l."voucherId" = v.id AND ($own) IS NOT TRUE GROUP BY 1) n) AS contra
             FROM journal_vouchers v WHERE ${_gl(officeId)} ${period('v."transactionDate"')} AND EXISTS (SELECT 1 FROM journal_voucher_lines l WHERE l."voucherId" = v.id AND $own)''',
        p,
      ),
      _q(
        '''SELECT (COALESCE((SELECT SUM(x."totalAmount") FROM sales_deliveries x WHERE $live AND x."deliveryDate" < @from::date), 0) - COALESCE((SELECT SUM(x."totalAmount") FROM sales_returns x WHERE $live AND x."returnDate" < @from::date), 0)
                 - COALESCE((SELECT SUM(x.amount) FROM sales_collections x WHERE $live AND x."collectionDate" < @from::date), 0)
                 + COALESCE((SELECT SUM(l.debit - l.credit) FROM journal_voucher_lines l JOIN journal_vouchers v ON v.id = l."voucherId" WHERE $own AND ${_gl(officeId)} AND v."transactionDate" < @from::date), 0))::float8 AS amount''',
        p,
      ),
    ]);
    String notes(List<String?> parts) => parts.nonNulls.where((s) => s.isNotEmpty).join(', ');
    const methods = {'CASH': 'Cash', 'BANK': 'Bank', 'CHEQUE': 'Cheque', 'MOBILE_BANKING': 'Mobile Banking'};
    CustomerLedgerEntry entry(Map<String, dynamic> r, {required LedgerDocument document, String? documentId, required String contra, required String narration, bool debit = false}) => CustomerLedgerEntry(
          date: r['date'] as String,
          office: r['office'] as String?,
          voucherId: r['voucher'] as String?,
          number: (r['posted'] ?? r['number']) as String,
          document: document,
          documentId: documentId ?? r['id'] as String,
          contra: r['contra'] as String? ?? contra,
          narration: narration,
          debit: debit ? _n(r['amount']) : 0,
          credit: debit ? 0 : _n(r['amount']),
        );
    final entries = [
      for (final r in sales)
        entry(
          r,
          document: r['orderId'] == null ? LedgerDocument.delivery : LedgerDocument.order,
          documentId: r['orderId'] as String?,
          contra: 'Sales revenue',
          narration: notes(['Sales Invoice: ${r['number']}', if (r['so'] != null) 'Sales Order: ${r['so']}', if ('${r['challan'] ?? ''}'.isNotEmpty) 'Challan: ${r['challan']}']),
          debit: true,
        ),
      for (final r in returns) entry(r, document: LedgerDocument.salesReturn, contra: 'Sales return', narration: notes(['Sales Return: ${r['number']}', if (r['invoice'] != null) 'Sales Invoice: ${r['invoice']}'])),
      for (final r in collections)
        entry(
          r,
          document: LedgerDocument.collection,
          contra: methods[r['method']] ?? '${r['method']}',
          narration: notes(['Collection: ${r['number']} (${methods[r['method']] ?? r['method']})', if ('${r['receipt'] ?? ''}'.isNotEmpty) 'MR: ${r['receipt']}', r['reference'] as String?]),
        ),
      for (final r in journals)
        CustomerLedgerEntry(date: r['date'] as String, office: r['office'] as String?, voucherId: r['id'] as String, number: r['number'] as String, contra: r['contra'] as String? ?? '', narration: r['narration'] as String, debit: round2(_n(r['debit'])), credit: round2(_n(r['credit']))),
    ]..sort((a, b) {
        final byDate = a.date.compareTo(b.date), byDebit = b.debit.compareTo(a.debit);
        return byDate != 0 ? byDate : (byDebit != 0 ? byDebit : a.number.compareTo(b.number));
      });
    var balance = round2(_n(opening['amount']));
    return CustomerLedger(
      code: customer['code'] as String,
      name: customer['name'] as String,
      opening: balance,
      entries: [
        for (final e in entries)
          CustomerLedgerEntry(
            date: e.date,
            office: e.office,
            voucherId: e.voucherId,
            number: e.number,
            document: e.document,
            documentId: e.documentId,
            contra: e.contra,
            narration: e.narration,
            debit: e.debit,
            credit: e.credit,
            balance: balance = round2(balance + e.debit - e.credit),
          ),
      ],
      debit: round2(entries.fold(0, (s, e) => s + e.debit)),
      credit: round2(entries.fold(0, (s, e) => s + e.credit)),
    );
  });

  static const _voucherTypes = {
    'SALES_DELIVERY': 'Sales (Auto)',
    'SALES_RETURN': 'Sales Return (Auto)',
    'SALES_COLLECTION': 'Collection (Auto)',
    'CUSTOMER_SALES': 'Sales (Auto)',
    'CUSTOMER_SALES_RETURN': 'Sales Return',
    'CUSTOMER_COLLECTION': 'Bank Receive',
    'CUSTOMER_OPENING': 'Partner Opening Balance',
    'CUSTOMER_VAT_AIT': 'VAT Adjustment',
    'CUSTOMER_ADJUSTMENT': 'Journal Voucher',
  };

  /// Account Journal Details of a voucher of this login's customers.
  Future<JournalDetail> journal(SalesScope scope, String id) => SalesAccess.guard(() async {
    final p = {'id': id, 'unit': scope.unit.id, ...scope.areaParams};
    final v = await _access.one(
      '''SELECT "voucherNumber" AS number, "transactionDate"::text AS date, "journalType" AS journal, "transType" AS type, "sourceType" AS source, "officeName" AS office, narration, COALESCE("preparedBy", "createdBy") AS maker
           FROM journal_vouchers WHERE id = @id::uuid''',
      p,
    );
    final table = const {'SALES_DELIVERY': 'sales_deliveries', 'SALES_RETURN': 'sales_returns', 'SALES_COLLECTION': 'sales_collections'}[v?['source']];
    final area = 'c."businessUnitId" = @unit::uuid AND ${scope.areaSql('c')}';
    final mine = v == null
        ? null
        : await _access.one(
            table == null
                ? '''SELECT 1 AS ok FROM journal_voucher_lines l JOIN customers c ON c.id = l."partnerId" WHERE l."voucherId" = @id::uuid AND l."partnerType" = 'CUSTOMER' AND $area LIMIT 1'''
                : 'SELECT 1 AS ok FROM journal_vouchers v JOIN $table x ON x.id = v."sourceId" JOIN customers c ON c.id = x."customerId" WHERE v.id = @id::uuid AND x."businessUnitId" = @unit::uuid AND $area',
            p,
          );
    if (v == null || mine == null) throw SalesException('Voucher not found.');
    return JournalDetail(
      number: v['number'] as String,
      date: v['date'] as String,
      type: _voucherTypes[v['source']] ?? _voucherTypes[v['type']] ?? v['journal'] as String,
      office: v['office'] as String?,
      narration: v['narration'] as String,
      createdBy: v['maker'] as String,
      lines: [
        for (final l in await _q('SELECT "accountCode" AS code, "accountName" AS name, narration, debit::float8 AS debit, credit::float8 AS credit FROM journal_voucher_lines WHERE "voucherId" = @id::uuid ORDER BY "lineNo"', p))
          (code: l['code'] as String, name: l['name'] as String, remarks: l['narration'] as String?, debit: _n(l['debit']), credit: _n(l['credit'])),
      ],
    );
  });
}
