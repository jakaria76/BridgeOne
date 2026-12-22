part of 'rtm_report_api.dart';

/// Primary next to secondary, division, ranking and target reports.
extension on _Run {
  /// What a customer owes on [day]: submitted deliveries − returns − collections, plus posted journals.
  String _dueOn(String day) => '''
      SELECT k, sum(v)::float8 AS due FROM (
        SELECT d."customerId"::text AS k, d."totalAmount" AS v FROM sales_deliveries d WHERE d."businessUnitId" = @unit AND d.status::text = 'SUBMITTED' AND d."deletedAt" IS NULL AND d."deliveryDate" <= $day
        UNION ALL SELECT r."customerId"::text, -r."totalAmount" FROM sales_returns r WHERE r."businessUnitId" = @unit AND r.status::text = 'SUBMITTED' AND r."returnDate" <= $day
        UNION ALL SELECT c."customerId"::text, -c.amount FROM sales_collections c WHERE c."businessUnitId" = @unit AND c.status::text = 'SUBMITTED' AND c."collectionDate" <= $day
        UNION ALL SELECT l."partnerId"::text, l.debit - l.credit FROM journal_voucher_lines l JOIN journal_vouchers v ON v.id = l."voucherId"
         WHERE v.status::text = 'POSTED' AND l."partnerId"::text IN (SELECT id::text FROM customers WHERE "businessUnitId" = @unit) AND l."partnerType"::text = 'CUSTOMER' AND v."transactionDate" <= $day
           AND (v."sourceType" IS NULL OR v."sourceType"::text NOT IN ('SALES_DELIVERY', 'SALES_RETURN', 'SALES_COLLECTION'))
      ) x GROUP BY k''';

  /// Primary Vs Secondary: per distributor, what the company sold to it next to what it sold to outlets.
  Future<ReportResult> primarySecondary() async {
    final lastMonthEnd = DateTime(from.year, from.month, 0);
    final rows = await q('''
      WITH dist AS (${distributors(territory: true)}),
      so AS (
        SELECT s."customerId" AS k,
               sum(s."salesTotal") FILTER (WHERE s.status::text IN ('PENDING_APPROVAL', 'APPROVED', 'COMPLETED')) AS req,
               sum(s."salesTotal") FILTER (WHERE s.status::text IN ('APPROVED', 'COMPLETED')) AS ord,
               sum(GREATEST(s."salesTotal" - coalesce((SELECT sum(d."totalAmount") FROM sales_deliveries d WHERE d."salesOrderId" = s.id AND d.status::text = 'SUBMITTED' AND d."deletedAt" IS NULL), 0), 0))
                 FILTER (WHERE s.status::text IN ('APPROVED', 'COMPLETED')) AS undelivered
          FROM sales_orders s WHERE s."businessUnitId" = @unit AND s."orderDate" BETWEEN @from::date AND @to::date AND s."customerId" IN (SELECT id FROM dist) GROUP BY 1
      ), del AS (
        SELECT d."customerId" AS k, sum(d."totalAmount") AS v FROM sales_deliveries d
         WHERE d."businessUnitId" = @unit AND d.status::text = 'SUBMITTED' AND d."deletedAt" IS NULL AND d."deliveryDate" BETWEEN @from::date AND @to::date GROUP BY 1
      ), dep AS (
        SELECT c."customerId" AS k, sum(c.amount) AS v FROM sales_collections c
         WHERE c."businessUnitId" = @unit AND c.status::text = 'SUBMITTED' AND c."collectionDate" BETWEEN @from::date AND @to::date GROUP BY 1
      ), lret AS (
        SELECT r."customerId" AS k, sum(r."totalAmount") AS v FROM sales_returns r
         WHERE r."businessUnitId" = @unit AND r.status::text = 'SUBMITTED' AND r."returnDate" BETWEEN @from::date AND @to::date GROUP BY 1
      ), due AS (${_dueOn('@to::date')}), ldue AS (${_dueOn('@last::date')}),
      tp AS (${tp('@to::date')}),
      stock AS (
        SELECT e."distributorId" AS k,
               sum(e.qty * coalesce(tp.tp, 0)) FILTER (WHERE e."postingDate" BETWEEN @from::date AND @to::date AND e.source::text = 'TRANSFER_IN')
                 - coalesce(sum(-e.qty * coalesce(tp.tp, 0)) FILTER (WHERE e."postingDate" BETWEEN @from::date AND @to::date AND e.source::text = 'TRANSFER_OUT'), 0) AS transfer,
               sum(e.qty * coalesce(tp.tp, 0)) AS closing
          FROM rtm_stock_entries e LEFT JOIN tp ON tp."itemId" = e."itemId" WHERE e."postingDate" <= @to::date GROUP BY 1
      ), ims AS (
        SELECT k, sum(v) AS v FROM (
          SELECT d."distributorId" AS k, d.total AS v FROM rtm_deliveries d WHERE d."businessUnitId" = @unit AND ${live('d')} AND ${between('d', 'deliveryDate')}
          UNION ALL SELECT r."distributorId", -r.total FROM rtm_returns r WHERE r."businessUnitId" = @unit AND ${posted('r')} AND ${between('r', 'returnDate')}
        ) x GROUP BY k
      ), ro AS (
        SELECT d."distributorId" AS k, sum(d.total) AS v FROM rtm_orders d WHERE d."businessUnitId" = @unit AND ${live('d')} AND ${between('d', 'orderDate')} GROUP BY 1
      ), oc AS (
        SELECT c."distributorId" AS k, sum(c.amount) AS v FROM rtm_collections c WHERE c."businessUnitId" = @unit AND ${live('c')} AND ${between('c', 'collectionDate')} GROUP BY 1
      ), it AS (
        SELECT "distributorId" AS k, sum("targetValue") AS v FROM rtm_targets
         WHERE "businessUnitId" = @unit AND month = ANY(@months::text[]) AND "employeeId" IS NULL AND "routeNodeId" IS NULL AND "itemId" IS NULL AND "distributorId" IS NOT NULL GROUP BY 1
      )
      SELECT c.code, c.name, coalesce(c."creditLimit", 0)::float8 AS "creditLimit",
             coalesce(so.req, 0)::float8 AS req, coalesce(so.ord, 0)::float8 AS ord, coalesce(so.undelivered, 0)::float8 AS undelivered,
             coalesce(del.v, 0)::float8 AS del, coalesce(dep.v, 0)::float8 AS dep, coalesce(lret.v, 0)::float8 AS lret,
             coalesce(due.due, 0)::float8 AS due, coalesce(ldue.due, 0)::float8 AS ldue, coalesce(stock.transfer, 0)::float8 AS transfer, coalesce(stock.closing, 0)::float8 AS closing,
             coalesce(ims.v, 0)::float8 AS ims, coalesce(ro.v, 0)::float8 AS ro, coalesce(oc.v, 0)::float8 AS oc, coalesce(it.v, 0)::float8 AS it
        FROM dist JOIN customers c ON c.id = dist.id LEFT JOIN so ON so.k = c.id LEFT JOIN del ON del.k = c.id LEFT JOIN dep ON dep.k = c.id
        LEFT JOIN lret ON lret.k = c.id LEFT JOIN due ON due.k = c.id::text LEFT JOIN ldue ON ldue.k = c.id::text LEFT JOIN stock ON stock.k = c.id
        LEFT JOIN ims ON ims.k = c.id LEFT JOIN ro ON ro.k = c.id LEFT JOIN oc ON oc.k = c.id LEFT JOIN it ON it.k = c.id
       ORDER BY c.name''', {...p, 'last': _day(lastMonthEnd)});
    final list = [
      for (final r in rows)
        {
          'name': '${r['code']} · ${r['name']}',
          'requisition': _r2(_n(r['req'])),
          'order': _r2(_n(r['ord'])),
          'orderPct': _pct(_n(r['ord']), _n(r['req'])),
          'delivery': _r2(_n(r['del'])),
          'deliveryPct': _pct(_n(r['del']), _n(r['ord'])),
          'undelivered': _r2(_n(r['undelivered'])),
          'deposit': _r2(_n(r['dep'])),
          'depositPct': _pct(_n(r['dep']), _n(r['del'])),
          'due': _r2(_n(r['due'])),
          'lastDue': _r2(_n(r['ldue'])),
          'creditLimit': _r2(_n(r['creditLimit'])),
          'scope': _r2(_n(r['creditLimit']) - _n(r['due'])),
          'liftingReturn': _r2(_n(r['lret'])),
          'transfer': _r2(_n(r['transfer'])),
          'imsTarget': _r2(_n(r['it'])),
          'ims': _r2(_n(r['ims'])),
          'imsPct': _pct(_n(r['ims']), _n(r['it'])),
          'retailOrder': _r2(_n(r['ro'])),
          'outletCollection': _r2(_n(r['oc'])),
          'closingStock': _r2(_n(r['closing'])),
        },
    ];
    return result(const [
      ReportColumn('name', 'Distributor'),
      ReportColumn('requisition', 'Requisition', ColumnKind.amount, true),
      ReportColumn('order', 'Order', ColumnKind.amount, true),
      ReportColumn('orderPct', 'Order %', ColumnKind.percent),
      ReportColumn('delivery', 'Delivery', ColumnKind.amount, true),
      ReportColumn('deliveryPct', 'Delivery %', ColumnKind.percent),
      ReportColumn('undelivered', 'Undelivered', ColumnKind.amount, true),
      ReportColumn('deposit', 'Deposit', ColumnKind.amount, true),
      ReportColumn('depositPct', 'Deposit %', ColumnKind.percent),
      ReportColumn('due', 'As of Due', ColumnKind.amount, true),
      ReportColumn('lastDue', 'Last Month Due', ColumnKind.amount, true),
      ReportColumn('creditLimit', 'Credit Limit', ColumnKind.amount, true),
      ReportColumn('scope', 'Scope', ColumnKind.amount, true),
      ReportColumn('liftingReturn', 'Lifting Return', ColumnKind.amount, true),
      ReportColumn('transfer', 'Transfer', ColumnKind.amount, true),
      ReportColumn('imsTarget', 'IMS Target', ColumnKind.amount, true),
      ReportColumn('ims', 'IMS', ColumnKind.amount, true),
      ReportColumn('imsPct', 'IMS %', ColumnKind.percent),
      ReportColumn('retailOrder', 'Retail Order', ColumnKind.amount, true),
      ReportColumn('outletCollection', 'Outlet Collection', ColumnKind.amount, true),
      ReportColumn('closingStock', 'Closing Stock', ColumnKind.amount, true),
    ], list);
  }

  /// Division Wise: per Territory (the territory layer), from its distributors' Base Points.
  Future<ReportResult> divisionWise() async {
    final territoryLevels = {for (final l in c.layers) if (l['isTerritory'] == true) l['name'] as String};
    String? territoryOf(String? node) => node == null ? null : c.path(node).where((id) => territoryLevels.contains(c.nodes[id]?['layerName'])).firstOrNull;
    final back = [for (var i = 3; i >= 1; i--) DateTime(from.year, from.month - i)];
    final rows = await q('''
      WITH dist AS (${distributors(territory: true)}),
      x AS (
        SELECT s."customerId" AS k, s."salesTotal" AS ord, 0 AS del, 0 AS coll, 0 AS ims, 0 AS mc, 0 AS b1, 0 AS b2, 0 AS b3 FROM sales_orders s
         WHERE s."businessUnitId" = @unit AND s.status::text IN ('APPROVED', 'COMPLETED') AND s."orderDate" BETWEEN @from::date AND @to::date
        UNION ALL SELECT d."customerId", 0, d."totalAmount", 0, 0, 0, 0, 0, 0 FROM sales_deliveries d
         WHERE d."businessUnitId" = @unit AND d.status::text = 'SUBMITTED' AND d."deletedAt" IS NULL AND d."deliveryDate" BETWEEN @from::date AND @to::date
        UNION ALL SELECT c."customerId", 0, 0, c.amount, 0, 0, 0, 0, 0 FROM sales_collections c
         WHERE c."businessUnitId" = @unit AND c.status::text = 'SUBMITTED' AND c."collectionDate" BETWEEN @from::date AND @to::date
        UNION ALL SELECT d."distributorId", 0, 0, 0,
               CASE WHEN d."deliveryDate" >= @from::date THEN d.total ELSE 0 END, 0,
               CASE WHEN date_trunc('month', d."deliveryDate") = @m1::date THEN d.total ELSE 0 END,
               CASE WHEN date_trunc('month', d."deliveryDate") = @m2::date THEN d.total ELSE 0 END,
               CASE WHEN date_trunc('month', d."deliveryDate") = @m3::date THEN d.total ELSE 0 END
          FROM rtm_deliveries d WHERE d."businessUnitId" = @unit AND ${live('d')} AND d."deliveryDate" BETWEEN @m1::date AND @to::date
        UNION ALL SELECT r."distributorId", 0, 0, 0,
               CASE WHEN r."returnDate" >= @from::date THEN -r.total ELSE 0 END, 0,
               CASE WHEN date_trunc('month', r."returnDate") = @m1::date THEN -r.total ELSE 0 END,
               CASE WHEN date_trunc('month', r."returnDate") = @m2::date THEN -r.total ELSE 0 END,
               CASE WHEN date_trunc('month', r."returnDate") = @m3::date THEN -r.total ELSE 0 END
          FROM rtm_returns r WHERE r."businessUnitId" = @unit AND ${posted('r')} AND r."returnDate" BETWEEN @m1::date AND @to::date
        UNION ALL SELECT c."distributorId", 0, 0, 0, 0, c.amount, 0, 0, 0 FROM rtm_collections c
         WHERE c."businessUnitId" = @unit AND ${live('c')} AND ${between('c', 'collectionDate')}
      ), it AS (
        SELECT "distributorId" AS k, sum("targetValue") AS v FROM rtm_targets
         WHERE "businessUnitId" = @unit AND month = ANY(@months::text[]) AND "employeeId" IS NULL AND "routeNodeId" IS NULL AND "itemId" IS NULL AND "distributorId" IS NOT NULL GROUP BY 1
      ), due AS (${_dueOn('@to::date')})
      SELECT c.id::text AS id, c."basePointId"::text AS bp, coalesce(sum(x.ord), 0)::float8 AS ord, coalesce(sum(x.del), 0)::float8 AS del, coalesce(sum(x.coll), 0)::float8 AS coll,
             coalesce(sum(x.ims), 0)::float8 AS ims, coalesce(sum(x.mc), 0)::float8 AS mc, coalesce(sum(x.b1), 0)::float8 AS b1, coalesce(sum(x.b2), 0)::float8 AS b2, coalesce(sum(x.b3), 0)::float8 AS b3,
             coalesce(max(it.v), 0)::float8 AS it, coalesce(max(due.due), 0)::float8 AS due,
             (SELECT x2."nodeId"::text FROM rtm_outlets o JOIN rtm_outlet_areas x2 ON x2."outletId" = o.id WHERE o."distributorId" = c.id ORDER BY x2."lineNo" LIMIT 1) AS area
        FROM dist JOIN customers c ON c.id = dist.id LEFT JOIN x ON x.k = c.id LEFT JOIN it ON it.k = c.id LEFT JOIN due ON due.k = c.id::text
       GROUP BY c.id, c."basePointId"''', {...p, 'm1': _day(back[0]), 'm2': _day(back[1]), 'm3': _day(back[2])});
    final byTerritory = <String, Map<String, double>>{};
    const keys = ['ord', 'del', 'coll', 'it', 'ims', 'mc', 'due', 'b1', 'b2', 'b3'];
    for (final r in rows) {
      final t = territoryOf(r['bp'] as String?) ?? territoryOf(r['area'] as String?) ?? '';
      final m = byTerritory[t] ??= {for (final k in keys) k: 0};
      for (final k in keys) {
        m[k] = m[k]! + _n(r[k]);
      }
    }
    String label(DateTime d) => '${_monthNames[d.month - 1]} ${d.year} IMS';
    final list = [
      for (final e in byTerritory.entries)
        {
          'name': e.key.isEmpty ? 'No territory' : c.nodes[e.key]!['name'],
          'priTarget': 0.0,
          'order': _r2(e.value['ord']!),
          'delivery': _r2(e.value['del']!),
          'deliveryPct': _pct(e.value['del']!, e.value['ord']!),
          'collection': _r2(e.value['coll']!),
          'imsTarget': _r2(e.value['it']!),
          'ims': _r2(e.value['ims']!),
          'imsPct': _pct(e.value['ims']!, e.value['it']!),
          'marketCollection': _r2(e.value['mc']!),
          'marketPct': _pct(e.value['mc']!, e.value['ims']!),
          'due': _r2(e.value['due']!),
          'b1': _r2(e.value['b1']!),
          'b2': _r2(e.value['b2']!),
          'b3': _r2(e.value['b3']!),
        },
    ]..sort((a, b) => '${a['name']}'.compareTo('${b['name']}'));
    return result([
      const ReportColumn('name', 'Territory'),
      const ReportColumn('priTarget', 'PRI Target', ColumnKind.amount, true),
      const ReportColumn('order', 'Order', ColumnKind.amount, true),
      const ReportColumn('delivery', 'Delivery', ColumnKind.amount, true),
      const ReportColumn('deliveryPct', 'Delivery %', ColumnKind.percent),
      const ReportColumn('collection', 'Collection', ColumnKind.amount, true),
      const ReportColumn('imsTarget', 'IMS Target', ColumnKind.amount, true),
      const ReportColumn('ims', 'IMS', ColumnKind.amount, true),
      const ReportColumn('imsPct', 'IMS %', ColumnKind.percent),
      const ReportColumn('marketCollection', 'Market Coll.', ColumnKind.amount, true),
      const ReportColumn('marketPct', 'Market Coll. %', ColumnKind.percent),
      const ReportColumn('due', 'As of Due', ColumnKind.amount, true),
      ReportColumn('b1', label(back[0]), ColumnKind.amount, true),
      ReportColumn('b2', label(back[1]), ColumnKind.amount, true),
      ReportColumn('b3', label(back[2]), ColumnKind.amount, true),
    ], list);
  }

  /// One ranking period: name and value per row.
  Future<Map<String, ({String name, double value, double? qty})>> _rankValues(DateTime s, DateTime e) async {
    final what = f.rankWhat, by = f.rankBy;
    final pp = {...p, 'from': _day(s), 'to': _day(e)};
    final key = switch (what) { 'PRODUCT' => 'l."itemId"', 'SALES_FORCE' => 'd."srId"', _ => 'd."distributorId"' };
    final String sql;
    switch (by) {
      case 'ORDER_VALUE':
        sql = what == 'PRODUCT'
            ? '''SELECT $key AS k, sum(l.amount - l.discount) AS v FROM rtm_orders d JOIN rtm_order_lines l ON l."orderId" = d.id
                 WHERE ${docs('d')} AND ${live('d')} AND ${between('d', 'orderDate')} AND NOT l."isFree" GROUP BY 1'''
            : 'SELECT $key AS k, sum(d.total) AS v FROM rtm_orders d WHERE ${docs('d')} AND ${live('d')} AND ${between('d', 'orderDate')} GROUP BY 1';
      case 'COLLECTION':
        sql = 'SELECT ${key.replaceAll('d.', 'c.')} AS k, sum(c.amount) AS v FROM rtm_collections c WHERE ${docs('c')} AND ${live('c')} AND ${between('c', 'collectionDate')} GROUP BY 1';
      case 'OUTLETS':
        sql = what == 'PRODUCT'
            ? '''SELECT $key AS k, count(DISTINCT d."outletId") AS v FROM rtm_deliveries d JOIN rtm_delivery_lines l ON l."deliveryId" = d.id
                 WHERE ${docs('d')} AND ${live('d')} AND ${between('d', 'deliveryDate')} AND l.rate > 0 GROUP BY 1'''
            : 'SELECT $key AS k, count(DISTINCT d."outletId") AS v FROM rtm_deliveries d WHERE ${docs('d')} AND ${live('d')} AND ${between('d', 'deliveryDate')} GROUP BY 1';
      default: // SALES_VALUE, SALES_QTY: net of posted returns
        sql = what == 'PRODUCT'
            ? '''SELECT k, sum(v) AS v, sum(qty) AS qty FROM (
                   SELECT l."itemId" AS k, $_netLine AS v, CASE WHEN l.rate > 0 THEN l.qty ELSE 0 END AS qty FROM rtm_deliveries d JOIN rtm_delivery_lines l ON l."deliveryId" = d.id
                    WHERE ${docs('d')} AND ${live('d')} AND ${between('d', 'deliveryDate')}
                   UNION ALL SELECT l."itemId", -l.amount, -l.qty FROM rtm_returns r JOIN rtm_return_lines l ON l."returnId" = r.id
                    WHERE ${docs('r')} AND ${posted('r')} AND ${between('r', 'returnDate')}) x GROUP BY k'''
            : '''SELECT k, sum(v) AS v FROM (
                   SELECT $key AS k, d.total AS v FROM rtm_deliveries d WHERE ${docs('d')} AND ${live('d')} AND ${between('d', 'deliveryDate')}
                   UNION ALL SELECT ${what == 'SALES_FORCE' ? 'rd."srId"' : 'r."distributorId"'}, -r.total FROM rtm_returns r LEFT JOIN rtm_deliveries rd ON rd.id = r."deliveryId"
                    WHERE ${docs('r')} AND ${posted('r')} AND ${between('r', 'returnDate')}) x GROUP BY k''';
    }
    final rows = await q('''
      WITH v AS ($sql)
      SELECT v.k::text AS k, v.v::float8 AS v, ${what == 'PRODUCT' && by != 'ORDER_VALUE' && by != 'OUTLETS' ? 'v.qty::float8' : 'NULL::float8'} AS qty,
             ${switch (what) {
      'PRODUCT' => "i.code || ' · ' || i.name AS name FROM v JOIN items i ON i.id = v.k",
      'SALES_FORCE' => "coalesce(e.name || ' (' || e.\"employeeCode\" || ')', 'No sales force') AS name FROM v LEFT JOIN employees e ON e.id = v.k",
      _ => "dc.code || ' · ' || dc.name AS name FROM v JOIN customers dc ON dc.id = v.k",
    }}''', pp);
    return {for (final r in rows) '${r['k']}': (name: r['name'] as String, value: by == 'SALES_QTY' ? _n(r['qty']) : _n(r['v']), qty: r['qty'] == null ? null : _n(r['qty']))};
  }

  /// Ranking: distributors, products or the sales force by the chosen figure; ties share a rank.
  Future<ReportResult> ranking() async {
    final what = f.rankWhat, by = f.rankBy;
    if (what == 'PRODUCT' && by == 'COLLECTION') throw SalesException('Products cannot be ranked by Collection.');
    if (what != 'PRODUCT' && by == 'SALES_QTY') throw SalesException('Only products can be ranked by Sales Qty.');
    final now = await _rankValues(from, to);
    final compare = f.compareFrom != null && f.compareTo != null ? await _rankValues(f.compareFrom!, f.compareTo!) : null;
    Map<String, int> ranks(Map<String, ({String name, double value, double? qty})> m) {
      final sorted = m.entries.toList()..sort((a, b) => b.value.value.compareTo(a.value.value));
      final out = <String, int>{};
      for (var i = 0; i < sorted.length; i++) {
        out[sorted[i].key] = i > 0 && sorted[i].value.value == sorted[i - 1].value.value ? out[sorted[i - 1].key]! : i + 1;
      }
      return out;
    }

    final rank = ranks(now), before = compare == null ? null : ranks(compare);
    final total = now.values.fold(0.0, (s, v) => s + v.value);
    final isQty = by == 'SALES_QTY', isCount = by == 'OUTLETS';
    final kind = isQty ? ColumnKind.qty : (isCount ? ColumnKind.number : ColumnKind.amount);
    final list = [
      for (final e in (now.entries.toList()..sort((a, b) => rank[a.key]!.compareTo(rank[b.key]!) != 0 ? rank[a.key]!.compareTo(rank[b.key]!) : a.value.name.compareTo(b.value.name))))
        {
          'rank': rank[e.key],
          'name': e.value.name,
          'value': isCount ? e.value.value.toInt() : (isQty ? _r3(e.value.value) : _r2(e.value.value)),
          'share': _pct(e.value.value, total),
          if (compare != null) ...{
            'before': compare[e.key] == null ? null : (isCount ? compare[e.key]!.value.toInt() : _r2(compare[e.key]!.value)),
            'beforeRank': before![e.key],
            'growth': compare[e.key] == null ? null : _pct(e.value.value - compare[e.key]!.value, compare[e.key]!.value),
          },
        },
    ];
    final byLabel = switch (by) { 'SALES_QTY' => 'Sales Qty', 'ORDER_VALUE' => 'Order Value', 'COLLECTION' => 'Collection', 'OUTLETS' => 'Outlets', _ => 'Sales Value' };
    return result([
      const ReportColumn('rank', 'Rank', ColumnKind.number),
      ReportColumn('name', switch (what) { 'PRODUCT' => 'Product', 'SALES_FORCE' => 'Sales Force', _ => 'Distributor' }),
      ReportColumn('value', byLabel, kind, true),
      const ReportColumn('share', 'Contribution %', ColumnKind.percent),
      if (compare != null) ...[
        ReportColumn('before', 'Compare $byLabel', kind, true),
        const ReportColumn('beforeRank', 'Compare Rank', ColumnKind.number),
        const ReportColumn('growth', 'Growth %', ColumnKind.percent),
      ],
    ], list);
  }

  /// Employee / Distributor Target VS Achievement for the month.
  Future<ReportResult> targetAchievement() async {
    final employee = def.key == 'EMPLOYEE_TARGET';
    final qtyWise = f.quantityWise;
    final w = await workingDays();
    final left = w.twd - w.dwd;
    double radt(double t, double a) => left > 0 && t > a ? _r2((t - a) / left) : 0;

    // Who: the field force, or the distributors serving the area.
    final List<({String id, String name, String? extra, String? area})> who;
    if (employee) {
      final force = await fieldForce();
      who = [
        for (final e in force)
          if (f.srId == null || e.id == f.srId) (id: e.id, name: '${e.name} (${e.code})', extra: e.designation, area: e.nodes.map((n) => c.nodes[n]?['name']).whereType<String>().join(', ')),
      ];
    } else {
      who = [
        for (final r in await q('SELECT c.id::text AS id, c.code, c.name, g.name AS g FROM customers c LEFT JOIN customer_groups g ON g.id = c."customerGroupId" WHERE c.id IN (${distributors()}) ORDER BY c.name', p))
          (id: r['id'] as String, name: '${r['code']} · ${r['name']}', extra: r['g'] as String?, area: null),
      ];
    }
    final ids = [for (final x in who) x.id];
    final pp = {...p, 'ids': ids};
    final whoCol = employee ? '"employeeId"' : '"distributorId"';
    final targets = await q('''
      SELECT $whoCol::text AS k, ${qtyWise ? '"itemId"::text' : 'NULL'} AS item, sum(${qtyWise ? '"targetQty"' : '"targetValue"'})::float8 AS t FROM rtm_targets
       WHERE "businessUnitId" = @unit AND month = ANY(@months::text[]) AND $whoCol::text = ANY(@ids::text[]) AND "routeNodeId" IS NULL
             ${employee ? 'AND "distributorId" IS NULL' : 'AND "employeeId" IS NULL'} AND "itemId" IS ${qtyWise ? 'NOT NULL' : 'NULL'}
       GROUP BY 1, 2''', pp);
    final achieved = await q(qtyWise
        ? '''SELECT k, item, sum(v)::float8 AS a FROM (
               SELECT ${employee ? 'd."srId"' : 'd."distributorId"'}::text AS k, l."itemId"::text AS item, l.qty AS v FROM rtm_deliveries d JOIN rtm_delivery_lines l ON l."deliveryId" = d.id
                WHERE d."businessUnitId" = @unit AND ${live('d')} AND ${between('d', 'deliveryDate')} AND l.rate > 0 ${employee ? '' : "AND ${docs('d', party: false)}"}
               UNION ALL SELECT ${employee ? 'rd."srId"' : 'r."distributorId"'}::text, l."itemId"::text, -l.qty FROM rtm_returns r JOIN rtm_return_lines l ON l."returnId" = r.id LEFT JOIN rtm_deliveries rd ON rd.id = r."deliveryId"
                WHERE r."businessUnitId" = @unit AND ${posted('r')} AND ${between('r', 'returnDate')} ${employee ? '' : "AND ${docs('r', party: false)}"}
             ) x WHERE k = ANY(@ids::text[]) GROUP BY 1, 2'''
        : '''SELECT k, NULL AS item, sum(v)::float8 AS a FROM (
               SELECT ${employee ? 'd."srId"' : 'd."distributorId"'}::text AS k, d.total AS v FROM rtm_deliveries d
                WHERE d."businessUnitId" = @unit AND ${live('d')} AND ${between('d', 'deliveryDate')} ${employee ? '' : "AND ${docs('d', party: false)}"}
               UNION ALL SELECT ${employee ? 'rd."srId"' : 'r."distributorId"'}::text, -r.total FROM rtm_returns r LEFT JOIN rtm_deliveries rd ON rd.id = r."deliveryId"
                WHERE r."businessUnitId" = @unit AND ${posted('r')} AND ${between('r', 'returnDate')} ${employee ? '' : "AND ${docs('r', party: false)}"}
             ) x WHERE k = ANY(@ids::text[]) GROUP BY 1''', pp);
    final t = {for (final r in targets) '${r['k']}|${r['item']}': _n(r['t'])};
    final a = {for (final r in achieved) '${r['k']}|${r['item']}': _n(r['a'])};
    final itemNames = qtyWise
        ? {
            for (final r in await q('SELECT id::text AS id, code, name FROM items WHERE id::text = ANY(@items::text[])',
                {'items': {...t.keys, ...a.keys}.map((k) => k.split('|')[1]).where((x) => x != 'null').toList()}))
              r['id'] as String: '${r['code']} · ${r['name']}',
          }
        : const <String, String>{};
    final list = <ReportRow>[];
    for (final x in who) {
      final items = qtyWise ? {...t.keys, ...a.keys}.where((k) => k.startsWith('${x.id}|')).map((k) => k.split('|')[1]).toList() : ['null'];
      for (final item in items..sort((m, n) => (itemNames[m] ?? '').compareTo(itemNames[n] ?? ''))) {
        final target = t['${x.id}|$item'] ?? 0, got = a['${x.id}|$item'] ?? 0;
        list.add({
          'name': x.name,
          'extra': x.extra,
          if (employee) 'area': x.area,
          if (qtyWise) 'item': itemNames[item],
          'target': qtyWise ? _r3(target) : _r2(target),
          'achieved': qtyWise ? _r3(got) : _r2(got),
          'percent': _pct(got, target),
          'deviation': qtyWise ? _r3(got - target) : _r2(got - target),
          'radt': radt(target, got),
        });
      }
    }
    final kind = qtyWise ? ColumnKind.qty : ColumnKind.amount;
    return result([
      ReportColumn('name', employee ? 'Employee' : 'Distributor'),
      ReportColumn('extra', employee ? 'Designation' : 'Customer Group'),
      if (employee) const ReportColumn('area', 'Area'),
      if (qtyWise) const ReportColumn('item', 'Item'),
      ReportColumn('target', qtyWise ? 'Target Qty' : 'Target', kind, true),
      ReportColumn('achieved', qtyWise ? 'Achieved Qty' : 'Achievement', kind, true),
      const ReportColumn('percent', 'Achievement %', ColumnKind.percent),
      ReportColumn('deviation', 'Deviation', kind, true),
      ReportColumn('radt', 'RADT', kind),
    ], list, note: '${def.about} TWD ${w.twd} · DWD ${w.dwd}.');
  }

  /// Item Wise Target & Achievement: Quantity targets of the months against the paid quantity sold less returns.
  Future<ReportResult> itemTarget() async {
    final employee = f.basis != 'DISTRIBUTOR';
    final ids = employee ? [for (final e in await fieldForce()) e.id] : [for (final r in await q('SELECT c.id::text AS id FROM customers c WHERE c.id IN (${distributors()})', p)) r['id'] as String];
    final whoCol = employee ? '"employeeId"' : '"distributorId"';
    final rows = await q('''
      WITH t AS (
        SELECT "itemId" AS item, sum("targetQty") AS tq FROM rtm_targets
         WHERE "businessUnitId" = @unit AND month = ANY(@months::text[]) AND "itemId" IS NOT NULL AND $whoCol::text = ANY(@ids::text[])
               ${employee ? '' : 'AND "employeeId" IS NULL'} GROUP BY 1
      ), a AS (
        SELECT item, sum(q) AS aq, sum(v) AS av FROM (
          SELECT l."itemId" AS item, l.qty AS q, $_netLine AS v FROM rtm_deliveries d JOIN rtm_delivery_lines l ON l."deliveryId" = d.id
           WHERE d."businessUnitId" = @unit AND ${live('d')} AND ${between('d', 'deliveryDate')} AND l.rate > 0
                 AND ${employee ? 'd."srId"' : 'd."distributorId"'}::text = ANY(@ids::text[]) ${employee ? '' : "AND ${docs('d', party: false)}"}
          UNION ALL SELECT l."itemId", -l.qty, -l.amount FROM rtm_returns r JOIN rtm_return_lines l ON l."returnId" = r.id LEFT JOIN rtm_deliveries rd ON rd.id = r."deliveryId"
           WHERE r."businessUnitId" = @unit AND ${posted('r')} AND ${between('r', 'returnDate')}
                 AND ${employee ? 'rd."srId"' : 'r."distributorId"'}::text = ANY(@ids::text[]) ${employee ? '' : "AND ${docs('r', party: false)}"}
        ) x GROUP BY 1
      ), tp AS (${tp('@to::date')})
      SELECT i.code, i.name, i.uom, coalesce(t.tq, 0)::float8 AS tq, coalesce(a.aq, 0)::float8 AS aq, coalesce(a.av, 0)::float8 AS av, coalesce(tp.tp, 0)::float8 AS tp
        FROM t FULL JOIN a ON a.item = t.item JOIN items i ON i.id = coalesce(t.item, a.item) LEFT JOIN tp ON tp."itemId" = i.id
       ORDER BY i.name''', {...p, 'ids': ids});
    final w = await workingDays();
    final left = w.twd - w.dwd;
    final list = [
      for (final r in rows)
        {
          'name': r['name'],
          'code': r['code'],
          'uom': r['uom'],
          'targetQty': _r3(_n(r['tq'])),
          'targetValue': _r2(_n(r['tq']) * _n(r['tp'])),
          'achievedQty': _r3(_n(r['aq'])),
          'achievedValue': _r2(_n(r['av'])),
          'percent': _pct(_n(r['aq']), _n(r['tq'])),
          'radt': left > 0 && _n(r['tq']) > _n(r['aq']) ? _r3((_n(r['tq']) - _n(r['aq'])) / left) : 0.0,
        },
    ];
    return result(const [
      ReportColumn('name', 'Item'),
      ReportColumn('code', 'Code'),
      ReportColumn('uom', 'UoM'),
      ReportColumn('targetQty', 'Target Qty', ColumnKind.qty, true),
      ReportColumn('targetValue', 'Target Value', ColumnKind.amount, true),
      ReportColumn('achievedQty', 'Achieved Qty', ColumnKind.qty, true),
      ReportColumn('achievedValue', 'Achieved Value', ColumnKind.amount, true),
      ReportColumn('percent', 'Achievement %', ColumnKind.percent),
      ReportColumn('radt', 'RADT Qty', ColumnKind.qty),
    ], list, note: '${def.about} Basis: ${employee ? 'Employee' : 'Distributor'} · TWD ${w.twd} · DWD ${w.dwd}.');
  }

  /// Route Wise Target & Delivery for the month.
  Future<ReportResult> routeTarget() async {
    final layers = geoLayers();
    final picked = f.nodeId;
    final routes = picked == null
        ? [for (final id in (c.allowed ?? c.nodes.keys)) if (c.isRoute(id)) id]
        : (c.isMarket(picked) ? [...[c.routeOf(picked)].nonNulls] : [for (final id in c.under(picked)) if (c.isRoute(id)) id]);
    final routeOfNode = <String, String>{};
    for (final r in routes) {
      for (final id in c.under(r)) {
        routeOfNode[id] = r;
      }
    }
    final rows = await q('''
      WITH oa AS (
        SELECT DISTINCT ON (a."outletId") a."outletId" AS outlet, a."nodeId"::text AS node FROM rtm_outlet_areas a
         WHERE a."nodeId"::text = ANY(@nodes::text[]) ORDER BY a."outletId", a."lineNo"
      ), x AS (
        SELECT o.id AS outlet, 1 AS n, 0 AS ordered, 0 AS ov, 0 AS dv, 0 AS rv FROM rtm_outlets o WHERE o."businessUnitId" = @unit AND o."isActive" AND o."approvalStatus"::text = 'APPROVED'
        UNION ALL SELECT d."outletId", 0, 1, d.total, 0, 0 FROM rtm_orders d WHERE d."businessUnitId" = @unit AND ${live('d')} AND ${between('d', 'orderDate')} ${hasOffice ? 'AND ${docs('d', area: false)}' : ''}
        UNION ALL SELECT d."outletId", 0, 0, 0, d.total, 0 FROM rtm_deliveries d WHERE d."businessUnitId" = @unit AND ${live('d')} AND ${between('d', 'deliveryDate')} ${hasOffice ? 'AND ${docs('d', area: false)}' : ''}
        UNION ALL SELECT r."outletId", 0, 0, 0, 0, r.total FROM rtm_returns r WHERE r."businessUnitId" = @unit AND ${posted('r')} AND ${between('r', 'returnDate')} ${hasOffice ? 'AND ${docs('r', area: false)}' : ''}
      )
      SELECT oa.node, x.outlet::text AS outlet, sum(x.n)::int AS n, sum(x.ordered)::int AS ordered, sum(x.ov)::float8 AS ov, sum(x.dv)::float8 AS dv, sum(x.rv)::float8 AS rv
        FROM x JOIN oa ON oa.outlet = x.outlet GROUP BY oa.node, x.outlet''', {...p, 'nodes': routeOfNode.keys.toList()});
    final targets = {
      for (final r in await q('''SELECT "routeNodeId"::text AS route, sum("targetValue")::float8 AS t FROM rtm_targets
          WHERE "businessUnitId" = @unit AND "routeNodeId"::text = ANY(@routes::text[]) AND "itemId" IS NULL AND month = ANY(@months::text[]) GROUP BY 1''', {...p, 'routes': routes}))
        r['route'] as String: _n(r['t']),
    };
    final agg = <String, Map<String, double>>{for (final r in routes) r: {'outlets': 0, 'ordered': 0, 'ov': 0, 'dv': 0, 'rv': 0}};
    for (final r in rows) {
      final m = agg[routeOfNode[r['node']]];
      if (m == null) continue;
      m['outlets'] = m['outlets']! + (_i(r['n']) > 0 ? 1 : 0);
      m['ordered'] = m['ordered']! + (_i(r['ordered']) > 0 ? 1 : 0);
      m['ov'] = m['ov']! + _n(r['ov']);
      m['dv'] = m['dv']! + _n(r['dv']);
      m['rv'] = m['rv']! + _n(r['rv']);
    }
    final w = await workingDays();
    final left = w.twd - w.dwd;
    final list = [
      for (final r in routes)
        () {
          final m = agg[r]!, t = targets[r] ?? 0, net = m['dv']! - m['rv']!;
          return <String, Object?>{
            ...geo(r, layers),
            'outlets': m['outlets']!.toInt(),
            'ordered': m['ordered']!.toInt(),
            'orderValue': _r2(m['ov']!),
            'delivery': _r2(m['dv']!),
            'returns': _r2(m['rv']!),
            'net': _r2(net),
            'target': _r2(t),
            'percent': _pct(net, t),
            'deviation': _r2(net - t),
            'radt': left > 0 && t > net ? _r2((t - net) / left) : 0.0,
          };
        }(),
    ]..sort((x, y) => [for (final l in layers) '${x['geo${l.level}'] ?? ''}'].join('\u0000').compareTo([for (final l in layers) '${y['geo${l.level}'] ?? ''}'].join('\u0000')));
    return result([
      ...geoColumns(layers.reversed.toList()),
      const ReportColumn('outlets', 'Outlets', ColumnKind.number, true),
      const ReportColumn('ordered', 'Ordered Outlets', ColumnKind.number, true),
      const ReportColumn('orderValue', 'Order Value', ColumnKind.amount, true),
      const ReportColumn('delivery', 'Delivery', ColumnKind.amount, true),
      const ReportColumn('returns', 'Return', ColumnKind.amount, true),
      const ReportColumn('net', 'Net Delivery', ColumnKind.amount, true),
      const ReportColumn('target', 'Target', ColumnKind.amount, true),
      const ReportColumn('percent', 'Achievement %', ColumnKind.percent),
      const ReportColumn('deviation', 'Deviation', ColumnKind.amount, true),
      const ReportColumn('radt', 'RADT', ColumnKind.amount),
    ], list, note: '${def.about} TWD ${w.twd} · DWD ${w.dwd}.');
  }
}
