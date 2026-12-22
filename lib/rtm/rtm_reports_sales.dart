part of 'rtm_report_api.dart';

/// Secondary sales reports: what distributors sold to outlets (features/rtm/server/sales-analytics.service.ts and friends).
extension on _Run {
  /// Distributor, Outlet and SR Wise Sales: deliveries, posted returns, net and collections per row.
  Future<ReportResult> salesBy() async {
    final kind = def.key;
    String key(String a) => switch (kind) { 'OUTLET' => '$a."outletId"', 'SR' => '$a."srId"', _ => '$a."distributorId"' };
    final item = hasItem;
    final rows = await q('''
      WITH x AS (
        SELECT ${key('d')} AS k, ${item ? '(SELECT coalesce(sum($_netLine), 0) FROM rtm_delivery_lines l WHERE l."deliveryId" = d.id AND l."itemId"::text = @item)' : 'd.total'} AS sales,
               0 AS ret, 0 AS coll, d.id AS del, d."outletId" AS outlet
          FROM rtm_deliveries d WHERE ${docs('d')} AND ${live('d')} AND ${between('d', 'deliveryDate')}
               ${item ? 'AND EXISTS (SELECT 1 FROM rtm_delivery_lines l WHERE l."deliveryId" = d.id AND l."itemId"::text = @item)' : ''}
        UNION ALL
        SELECT ${kind == 'SR' ? 'rd."srId"' : key('r')}, 0, ${item ? '(SELECT coalesce(sum(l.amount), 0) FROM rtm_return_lines l WHERE l."returnId" = r.id AND l."itemId"::text = @item)' : 'r.total'}, 0, NULL, NULL
          FROM rtm_returns r LEFT JOIN rtm_deliveries rd ON rd.id = r."deliveryId"
         WHERE ${docs('r')} AND ${posted('r')} AND ${between('r', 'returnDate')}
               ${item ? 'AND EXISTS (SELECT 1 FROM rtm_return_lines l WHERE l."returnId" = r.id AND l."itemId"::text = @item)' : ''}
        ${item ? '' : '''UNION ALL
        SELECT ${key('c')}, 0, 0, c.amount, NULL, NULL FROM rtm_collections c WHERE ${docs('c')} AND ${live('c')} AND ${between('c', 'collectionDate')}'''}
      ), t AS (
        SELECT k, sum(sales)::float8 AS sales, sum(ret)::float8 AS returns, sum(coll)::float8 AS collection, count(DISTINCT del)::int AS deliveries, count(DISTINCT outlet)::int AS outlets FROM x GROUP BY k
      )
      SELECT t.*, ${switch (kind) {
      'OUTLET' => 'o.code, o.name, dc.name AS extra FROM t LEFT JOIN rtm_outlets o ON o.id = t.k LEFT JOIN customers dc ON dc.id = o."distributorId"',
      'SR' => 'e."employeeCode" AS code, e.name, e.designation AS extra FROM t LEFT JOIN employees e ON e.id = t.k',
      _ => 'dc.code, dc.name, g.name AS extra FROM t LEFT JOIN customers dc ON dc.id = t.k LEFT JOIN customer_groups g ON g.id = dc."customerGroupId"',
    }}''', p);
    final list = [
      for (final r in rows)
        {
          'code': r['code'] ?? '—',
          'name': r['name'] ?? (kind == 'SR' ? 'No sales force' : '—'),
          'extra': r['extra'],
          'sales': _r2(_n(r['sales'])),
          'returns': _r2(_n(r['returns'])),
          'net': _r2(_n(r['sales']) - _n(r['returns'])),
          if (!item) 'collection': _r2(_n(r['collection'])),
          'deliveries': _i(r['deliveries']),
          'outlets': _i(r['outlets']),
        },
    ]..sort((a, b) => (b['net'] as double).compareTo(a['net'] as double) != 0 ? (b['net'] as double).compareTo(a['net'] as double) : '${a['name']}'.compareTo('${b['name']}'));
    return result([
      const ReportColumn('name', 'Name'),
      const ReportColumn('code', 'Code'),
      ReportColumn('extra', switch (kind) { 'OUTLET' => 'Distributor', 'SR' => 'Designation', _ => 'Customer Group' }),
      const ReportColumn('sales', 'Sales', ColumnKind.amount, true),
      const ReportColumn('returns', 'Returns', ColumnKind.amount, true),
      const ReportColumn('net', 'Net Sales', ColumnKind.amount, true),
      if (!item) const ReportColumn('collection', 'Collection', ColumnKind.amount, true),
      const ReportColumn('deliveries', 'Deliveries', ColumnKind.number, true),
      const ReportColumn('outlets', 'Outlets', ColumnKind.number),
    ], list);
  }

  /// Item Wise Sales: per item, delivered and returned quantity and value.
  Future<ReportResult> itemSales() async {
    final rows = await q('''
      SELECT i.code, i.name, i.uom, sum(x.sq)::float8 AS "salesQty", sum(x.sv)::float8 AS sales, sum(x.rq)::float8 AS "returnQty", sum(x.rv)::float8 AS returns,
             count(DISTINCT x.outlet)::int AS outlets
        FROM (
          SELECT l."itemId" AS item, l.qty AS sq, $_netLine AS sv, 0 AS rq, 0 AS rv, d."outletId" AS outlet
            FROM rtm_deliveries d JOIN rtm_delivery_lines l ON l."deliveryId" = d.id
           WHERE ${docs('d')} AND ${live('d')} AND ${between('d', 'deliveryDate')} ${hasItem ? 'AND l."itemId"::text = @item' : ''}
          UNION ALL
          SELECT l."itemId", 0, 0, l.qty, l.amount, NULL FROM rtm_returns r JOIN rtm_return_lines l ON l."returnId" = r.id
           WHERE ${docs('r')} AND ${posted('r')} AND ${between('r', 'returnDate')} ${hasItem ? 'AND l."itemId"::text = @item' : ''}
        ) x JOIN items i ON i.id = x.item
       GROUP BY i.id, i.code, i.name, i.uom''', p);
    final list = [
      for (final r in rows)
        {
          'name': r['name'],
          'code': r['code'],
          'uom': r['uom'],
          'salesQty': _r3(_n(r['salesQty'])),
          'sales': _r2(_n(r['sales'])),
          'returnQty': _r3(_n(r['returnQty'])),
          'returns': _r2(_n(r['returns'])),
          'netQty': _r3(_n(r['salesQty']) - _n(r['returnQty'])),
          'net': _r2(_n(r['sales']) - _n(r['returns'])),
          'outlets': _i(r['outlets']),
        },
    ]..sort((a, b) => (b['net'] as double).compareTo(a['net'] as double));
    return result(const [
      ReportColumn('name', 'Item'),
      ReportColumn('code', 'Code'),
      ReportColumn('uom', 'UoM'),
      ReportColumn('salesQty', 'Sales Qty', ColumnKind.qty, true),
      ReportColumn('sales', 'Sales', ColumnKind.amount, true),
      ReportColumn('returnQty', 'Return Qty', ColumnKind.qty, true),
      ReportColumn('returns', 'Returns', ColumnKind.amount, true),
      ReportColumn('netQty', 'Net Qty', ColumnKind.qty, true),
      ReportColumn('net', 'Net Sales', ColumnKind.amount, true),
      ReportColumn('outlets', 'Outlets', ColumnKind.number),
    ], list);
  }

  /// Distributor Stock: per distributor and item, the stock at the start and every movement in the period.
  Future<ReportResult> distributorStock() async {
    final rows = await q('''
      WITH dist AS (${distributors(territory: true)}),
      mv AS (
        SELECT e."distributorId" AS d, e."itemId" AS i,
               sum(e.qty) FILTER (WHERE e."postingDate" < @from::date) AS opening,
               sum(e.qty) FILTER (WHERE e."postingDate" >= @from::date AND e.source::text = 'PRIMARY') AS stock,
               sum(e.qty) FILTER (WHERE e."postingDate" >= @from::date AND e.source::text IN ('ADJUSTMENT', 'OPENING')) AS adjustment,
               -sum(e.qty) FILTER (WHERE e."postingDate" >= @from::date AND e.source::text = 'PRIMARY_RETURN') AS returned,
               -sum(e.qty) FILTER (WHERE e."postingDate" >= @from::date AND e.source::text = 'DELIVERY') AS "secondarySales",
               sum(e.qty) FILTER (WHERE e."postingDate" >= @from::date AND e.source::text = 'RETURN') AS "secondaryReturn",
               sum(e.qty) FILTER (WHERE e."postingDate" >= @from::date AND e.source::text = 'TRANSFER_IN') AS "transferIn",
               -sum(e.qty) FILTER (WHERE e."postingDate" >= @from::date AND e.source::text = 'TRANSFER_OUT') AS "transferOut"
          FROM rtm_stock_entries e WHERE e."distributorId" IN (SELECT id FROM dist) AND e."postingDate" <= @to::date ${hasItem ? 'AND e."itemId"::text = @item' : ''}
         GROUP BY 1, 2
      ), tp AS (${tp('@to::date')})
      SELECT c.code AS "distCode", c.name AS distributor, c.phone, i.code, i.name, i.uom, coalesce(tp.tp, 0) AS tp,
             coalesce(mv.opening, 0)::float8 AS opening, coalesce(mv.stock, 0)::float8 AS stock, coalesce(mv.adjustment, 0)::float8 AS adjustment,
             coalesce(mv.returned, 0)::float8 AS returned, coalesce(mv."secondarySales", 0)::float8 AS "secondarySales",
             coalesce(mv."secondaryReturn", 0)::float8 AS "secondaryReturn", coalesce(mv."transferIn", 0)::float8 AS "transferIn",
             coalesce(mv."transferOut", 0)::float8 AS "transferOut"
        FROM mv JOIN customers c ON c.id = mv.d JOIN items i ON i.id = mv.i LEFT JOIN tp ON tp."itemId" = mv.i
       ORDER BY c.name, i.name''', p);
    final list = [
      for (final r in rows)
        () {
          final balance = _r3(_n(r['opening']) + _n(r['stock']) + _n(r['adjustment']) - _n(r['returned']) - _n(r['secondarySales']) + _n(r['secondaryReturn']) + _n(r['transferIn']) - _n(r['transferOut']));
          return <String, Object?>{
            'item': '${r['name']}',
            'code': r['code'],
            'distributor': '${r['distCode']} · ${r['distributor']}',
            'phone': r['phone'],
            'uom': r['uom'],
            'opening': _r3(_n(r['opening'])),
            'stock': _r3(_n(r['stock'])),
            'adjustment': _r3(_n(r['adjustment'])),
            'returned': _r3(_n(r['returned'])),
            'secondarySales': _r3(_n(r['secondarySales'])),
            'secondaryReturn': _r3(_n(r['secondaryReturn'])),
            'transferIn': _r3(_n(r['transferIn'])),
            'transferOut': _r3(_n(r['transferOut'])),
            'balance': balance,
            'tp': _r2(_n(r['tp'])),
            'value': _r2(balance * _n(r['tp'])),
          };
        }(),
    ];
    return result(const [
      ReportColumn('item', 'Item'),
      ReportColumn('distributor', 'Distributor'),
      ReportColumn('code', 'Item Code'),
      ReportColumn('uom', 'UoM'),
      ReportColumn('opening', 'Opening Qty', ColumnKind.qty, true),
      ReportColumn('stock', 'Stock Qty', ColumnKind.qty, true),
      ReportColumn('adjustment', 'Stock Adj. Qty', ColumnKind.qty, true),
      ReportColumn('returned', 'Return Qty', ColumnKind.qty, true),
      ReportColumn('secondarySales', 'Secondary Sales Qty', ColumnKind.qty, true),
      ReportColumn('secondaryReturn', 'Secondary Sales Return Qty', ColumnKind.qty, true),
      ReportColumn('transferIn', 'Transfer In', ColumnKind.qty, true),
      ReportColumn('transferOut', 'Transfer Out', ColumnKind.qty, true),
      ReportColumn('balance', 'Balance Qty', ColumnKind.qty, true),
      ReportColumn('tp', 'TP Rate', ColumnKind.amount),
      ReportColumn('value', 'Stock Value', ColumnKind.amount, true),
    ], list, note: '${def.about} Items a distributor never moved are left out.');
  }

  /// Net sales (deliveries − posted returns) per outlet with its areas in Outlet Setup order.
  Future<List<({String outlet, double net, List<String> areas})>> _netByOutlet(String extra) async => [
        for (final r in await q('''
          SELECT x.outlet::text AS outlet, sum(x.v)::float8 AS net,
                 (SELECT array_agg(a."nodeId"::text ORDER BY a."lineNo") FROM rtm_outlet_areas a WHERE a."outletId" = x.outlet) AS areas
            FROM (
              SELECT d."outletId" AS outlet, d.total AS v FROM rtm_deliveries d WHERE ${docs('d')} AND ${live('d')} AND $extra
              UNION ALL
              SELECT r."outletId", -r.total FROM rtm_returns r WHERE ${docs('r')} AND ${posted('r')} AND ${extra.replaceAll('d."deliveryDate"', 'r."returnDate"')}
            ) x GROUP BY x.outlet''', p))
          (outlet: r['outlet'] as String, net: _n(r['net']), areas: [for (final a in (r['areas'] as List?) ?? const []) '$a']),
      ];

  /// GEO Achievement: per route, its Route Wise targets of the months against its net sales.
  Future<ReportResult> geoAchievement() async {
    final layers = geoLayers();
    final routes = {for (final id in (under ?? c.nodes.keys)) if (c.isRoute(id)) id};
    final targets = {
      for (final r in await q('''SELECT "routeNodeId"::text AS route, sum("targetValue")::float8 AS t FROM rtm_targets
          WHERE "businessUnitId" = @unit AND "routeNodeId" IS NOT NULL AND "itemId" IS NULL AND month = ANY(@months::text[]) GROUP BY 1''', p))
        r['route'] as String: _n(r['t']),
    };
    final achieved = <String, double>{};
    for (final o in await _netByOutlet('d."deliveryDate" BETWEEN @from::date AND @to::date')) {
      final route = o.areas.map(c.routeOf).whereType<String>().firstOrNull;
      if (route != null) achieved[route] = (achieved[route] ?? 0) + o.net;
    }
    final list = [
      for (final id in routes)
        if (targets.containsKey(id) || achieved.containsKey(id))
          () {
            final t = _r2(targets[id] ?? 0), a = _r2(achieved[id] ?? 0);
            return <String, Object?>{...geo(id, layers), 'target': t, 'achievement': a, 'percent': _pct(a, t), 'deviation': _r2(a - t)};
          }(),
    ]..sort((x, y) => [for (final l in layers) '${x['geo${l.level}'] ?? ''}'].join('\u0000').compareTo([for (final l in layers) '${y['geo${l.level}'] ?? ''}'].join('\u0000')));
    return result([
      ...geoColumns(layers.reversed.toList()),
      const ReportColumn('target', 'Target', ColumnKind.amount, true),
      const ReportColumn('achievement', 'Achievement', ColumnKind.amount, true),
      const ReportColumn('percent', 'Achievement %', ColumnKind.percent),
      const ReportColumn('deviation', 'Deviation', ColumnKind.amount, true),
    ], list);
  }

  /// Date Wise Sales: one row per day, with the route target, TWD, DWD and RADT.
  Future<ReportResult> dateWise() async {
    final rows = await q('''
      SELECT x.day, count(x.ord)::int AS orders, sum(x.ov)::float8 AS "orderValue", sum(x.sv)::float8 AS sales, sum(x.rv)::float8 AS returns, sum(x.cv)::float8 AS collection
        FROM (
          SELECT d."orderDate" AS day, d.id AS ord, d.total AS ov, 0 AS sv, 0 AS rv, 0 AS cv FROM rtm_orders d WHERE ${docs('d')} AND ${live('d')} AND ${between('d', 'orderDate')}
          UNION ALL SELECT d."deliveryDate", NULL, 0, d.total, 0, 0 FROM rtm_deliveries d WHERE ${docs('d')} AND ${live('d')} AND ${between('d', 'deliveryDate')}
          UNION ALL SELECT r."returnDate", NULL, 0, 0, r.total, 0 FROM rtm_returns r WHERE ${docs('r')} AND ${posted('r')} AND ${between('r', 'returnDate')}
          UNION ALL SELECT c."collectionDate", NULL, 0, 0, 0, c.amount FROM rtm_collections c WHERE ${docs('c')} AND ${live('c')} AND ${between('c', 'collectionDate')}
        ) x GROUP BY x.day''', p);
    final byDay = {for (final r in rows) _date(r['day'] as DateTime): r};
    // The routes of the area (a market: its route).
    final picked = f.nodeId;
    final routes = picked == null ? (c.allowed == null ? null : {for (final id in c.allowed!) if (c.isRoute(id)) id}) : (c.isMarket(picked) ? {...[c.routeOf(picked)].nonNulls} : {for (final id in c.under(picked)) if (c.isRoute(id)) id});
    final target = _n((await q('''SELECT coalesce(sum("targetValue"), 0)::float8 AS t FROM rtm_targets WHERE "businessUnitId" = @unit AND "routeNodeId" IS NOT NULL AND "itemId" IS NULL
        AND month = ANY(@months::text[]) ${routes == null ? '' : 'AND "routeNodeId"::text = ANY(@routes::text[])'}''', {...p, 'routes': routes?.toList() ?? const <String>[]})).single['t']);
    final list = [
      for (final d in _days(from, to))
        {
          'day': '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}',
          'orders': _i(byDay[d]?['orders']),
          'orderValue': _r2(_n(byDay[d]?['orderValue'])),
          'sales': _r2(_n(byDay[d]?['sales'])),
          'returns': _r2(_n(byDay[d]?['returns'])),
          'net': _r2(_n(byDay[d]?['sales']) - _n(byDay[d]?['returns'])),
          'collection': _r2(_n(byDay[d]?['collection'])),
        },
    ];
    final mtd = _r2(list.fold(0.0, (s, r) => s + (r['net'] as double)));
    final w = await workingDays();
    final left = w.twd - w.dwd;
    final radt = left > 0 && target > mtd ? _r2((target - mtd) / left) : 0;
    return result(const [
      ReportColumn('day', 'Date', ColumnKind.date),
      ReportColumn('orders', 'Orders', ColumnKind.number, true),
      ReportColumn('orderValue', 'Order Value', ColumnKind.amount, true),
      ReportColumn('sales', 'Sales', ColumnKind.amount, true),
      ReportColumn('returns', 'Returns', ColumnKind.amount, true),
      ReportColumn('net', 'Net Sales', ColumnKind.amount, true),
      ReportColumn('collection', 'Collection', ColumnKind.amount, true),
    ], list,
        note: 'Total Target Value ${_r2(target)} · MTD $mtd · TWD ${w.twd} · DWD ${w.dwd} · Achievement ${_pct(mtd, target)?.toStringAsFixed(2) ?? '—'}% · RADT $radt');
  }

  /// Delivery Report: each retail order with what was ordered and delivered.
  Future<ReportResult> deliveryReport() async {
    final rows = await q('''
      SELECT d.number, d."orderDate", d.status::text AS status, d.total::float8 AS "orderValue", e."employeeCode" AS enroll, e.name AS sr,
             o.code AS "outletCode", o.name AS outlet, o.phone, dc.name AS distributor,
             (SELECT coalesce(sum(l.qty), 0) FROM rtm_order_lines l WHERE l."orderId" = d.id)::float8 AS "orderQty",
             (SELECT coalesce(sum(dl.qty), 0) FROM rtm_deliveries v JOIN rtm_delivery_lines dl ON dl."deliveryId" = v.id WHERE v."orderId" = d.id AND v.status::text <> 'CANCELLED')::float8 AS "deliveryQty",
             (SELECT coalesce(sum(v.total), 0) FROM rtm_deliveries v WHERE v."orderId" = d.id AND v.status::text <> 'CANCELLED')::float8 AS "deliveryValue",
             (SELECT string_agg(v.number, ', ' ORDER BY v."deliveryDate") FROM rtm_deliveries v WHERE v."orderId" = d.id AND v.status::text <> 'CANCELLED') AS deliveries
        FROM rtm_orders d JOIN rtm_outlets o ON o.id = d."outletId" JOIN customers dc ON dc.id = d."distributorId" LEFT JOIN employees e ON e.id = d."srId"
       WHERE ${docs('d', party: false)} AND ${live('d')} AND ${between('d', 'orderDate')} ${f.srId != null ? 'AND d."srId"::text = @sr' : ''}
       ORDER BY d."orderDate" DESC, d."createdAt" DESC LIMIT 5000''', {...p, 'sr': f.srId});
    final list = [
      for (final r in rows)
        {
          'number': r['number'],
          'date': _dmy(r['orderDate'] as DateTime),
          'sr': r['sr'] == null ? null : '${r['sr']} (${r['enroll']})',
          'outlet': '${r['outletCode']} · ${r['outlet']}',
          'phone': r['phone'],
          'distributor': r['distributor'],
          'status': _status(r['status'] as String),
          'orderQty': _r3(_n(r['orderQty'])),
          'orderValue': _r2(_n(r['orderValue'])),
          'deliveryQty': _r3(_n(r['deliveryQty'])),
          'deliveryValue': _r2(_n(r['deliveryValue'])),
          'deliveries': r['deliveries'],
        },
    ];
    return result(const [
      ReportColumn('number', 'Order No'),
      ReportColumn('date', 'Date', ColumnKind.date),
      ReportColumn('sr', 'Sales Force'),
      ReportColumn('outlet', 'Retailer'),
      ReportColumn('phone', 'Retail Contact'),
      ReportColumn('distributor', 'Distributor'),
      ReportColumn('status', 'Status'),
      ReportColumn('orderQty', 'Order Qty', ColumnKind.qty, true),
      ReportColumn('orderValue', 'Order Value', ColumnKind.amount, true),
      ReportColumn('deliveryQty', 'Delivery Qty', ColumnKind.qty, true),
      ReportColumn('deliveryValue', 'Delivery Value', ColumnKind.amount, true),
      ReportColumn('deliveries', 'Deliveries'),
    ], list);
  }

  /// RTM Summary: per distributor, outlets, orders, deliveries, returns, net sales and collection.
  Future<ReportResult> summary() async {
    final item = hasItem;
    final rows = await q('''
      WITH x AS (
        SELECT d."distributorId" AS k, 1 AS orders, d."outletId" AS outlet,
               ${item ? '(SELECT coalesce(sum(l.qty) FILTER (WHERE NOT l."isFree"), 0) FROM rtm_order_lines l WHERE l."orderId" = d.id AND l."itemId"::text = @item)' : '(SELECT coalesce(sum(l.qty) FILTER (WHERE NOT l."isFree"), 0) FROM rtm_order_lines l WHERE l."orderId" = d.id)'} AS oq,
               ${item ? '(SELECT coalesce(sum(l.amount - l.discount), 0) FROM rtm_order_lines l WHERE l."orderId" = d.id AND l."itemId"::text = @item)' : 'd.total'} AS ov,
               0 AS dels, 0 AS dq, 0 AS dv, 0 AS rq, 0 AS rv, 0 AS cv
          FROM rtm_orders d WHERE ${docs('d', party: false)} ${hasDist ? 'AND d."distributorId"::text = @dist' : ''} AND ${live('d')} AND ${between('d', 'orderDate')}
               ${item ? 'AND EXISTS (SELECT 1 FROM rtm_order_lines l WHERE l."orderId" = d.id AND l."itemId"::text = @item)' : ''}
        UNION ALL
        SELECT d."distributorId", 0, NULL, 0, 0, 1,
               (SELECT coalesce(sum(l.qty) FILTER (WHERE l.rate > 0), 0) FROM rtm_delivery_lines l WHERE l."deliveryId" = d.id ${item ? 'AND l."itemId"::text = @item' : ''}),
               ${item ? '(SELECT coalesce(sum($_netLine), 0) FROM rtm_delivery_lines l WHERE l."deliveryId" = d.id AND l."itemId"::text = @item)' : 'd.total'}, 0, 0, 0
          FROM rtm_deliveries d WHERE ${docs('d', party: false)} ${hasDist ? 'AND d."distributorId"::text = @dist' : ''} AND ${live('d')} AND ${between('d', 'deliveryDate')}
               ${item ? 'AND EXISTS (SELECT 1 FROM rtm_delivery_lines l WHERE l."deliveryId" = d.id AND l."itemId"::text = @item)' : ''}
        UNION ALL
        SELECT r."distributorId", 0, NULL, 0, 0, 0, 0, 0,
               (SELECT coalesce(sum(l.qty), 0) FROM rtm_return_lines l WHERE l."returnId" = r.id ${item ? 'AND l."itemId"::text = @item' : ''}),
               ${item ? '(SELECT coalesce(sum(l.amount), 0) FROM rtm_return_lines l WHERE l."returnId" = r.id AND l."itemId"::text = @item)' : 'r.total'}, 0
          FROM rtm_returns r WHERE ${docs('r', party: false)} ${hasDist ? 'AND r."distributorId"::text = @dist' : ''} AND ${posted('r')} AND ${between('r', 'returnDate')}
               ${item ? 'AND EXISTS (SELECT 1 FROM rtm_return_lines l WHERE l."returnId" = r.id AND l."itemId"::text = @item)' : ''}
        ${item ? '' : '''UNION ALL
        SELECT c."distributorId", 0, NULL, 0, 0, 0, 0, 0, 0, 0, c.amount FROM rtm_collections c
         WHERE ${docs('c', party: false)} ${hasDist ? 'AND c."distributorId"::text = @dist' : ''} AND ${live('c')} AND ${between('c', 'collectionDate')}'''}
      ), outlets AS (
        SELECT o."distributorId" AS k, count(*)::int AS n FROM rtm_outlets o
         WHERE o."businessUnitId" = @unit AND o."isActive" AND o."approvalStatus"::text = 'APPROVED' AND ${outletIn('o')}
               ${hasOffice ? 'AND o."distributorId" IN (SELECT id FROM customers WHERE "officeId"::text = @office)' : ''} ${hasDist ? 'AND o."distributorId"::text = @dist' : ''}
         GROUP BY 1
      ), t AS (
        SELECT k, sum(orders)::int AS orders, count(DISTINCT outlet)::int AS ordered, sum(oq)::float8 AS "orderQty", sum(ov)::float8 AS "orderValue",
               sum(dels)::int AS deliveries, sum(dq)::float8 AS "deliveryQty", sum(dv)::float8 AS "deliveryValue", sum(rq)::float8 AS "returnQty", sum(rv)::float8 AS "returnValue",
               sum(cv)::float8 AS collection FROM x GROUP BY k
      )
      SELECT dc.code, dc.name, g.name AS "group", coalesce(outlets.n, 0) AS outlets, t.*
        FROM t FULL JOIN outlets ON outlets.k = t.k JOIN customers dc ON dc.id = coalesce(t.k, outlets.k) LEFT JOIN customer_groups g ON g.id = dc."customerGroupId"''', p);
    final list = [
      for (final r in rows)
        {
          'name': r['name'],
          'code': r['code'],
          'group': r['group'],
          'outlets': _i(r['outlets']),
          'ordered': _i(r['ordered']),
          'orders': _i(r['orders']),
          'orderQty': _r3(_n(r['orderQty'])),
          'orderValue': _r2(_n(r['orderValue'])),
          'deliveries': _i(r['deliveries']),
          'deliveryQty': _r3(_n(r['deliveryQty'])),
          'deliveryValue': _r2(_n(r['deliveryValue'])),
          'returnQty': _r3(_n(r['returnQty'])),
          'returnValue': _r2(_n(r['returnValue'])),
          'net': _r2(_n(r['deliveryValue']) - _n(r['returnValue'])),
          if (!item) 'collection': _r2(_n(r['collection'])),
        },
    ]..sort((a, b) => (b['net'] as double).compareTo(a['net'] as double) != 0 ? (b['net'] as double).compareTo(a['net'] as double) : '${a['name']}'.compareTo('${b['name']}'));
    return result([
      const ReportColumn('name', 'Distributor'),
      const ReportColumn('code', 'Code'),
      const ReportColumn('group', 'Customer Group'),
      const ReportColumn('outlets', 'Outlets', ColumnKind.number, true),
      const ReportColumn('ordered', 'Ordered Outlets', ColumnKind.number, true),
      const ReportColumn('orders', 'Orders', ColumnKind.number, true),
      const ReportColumn('orderQty', 'Order Qty', ColumnKind.qty, true),
      const ReportColumn('orderValue', 'Order Value', ColumnKind.amount, true),
      const ReportColumn('deliveries', 'Deliveries', ColumnKind.number, true),
      const ReportColumn('deliveryQty', 'Delivery Qty', ColumnKind.qty, true),
      const ReportColumn('deliveryValue', 'Delivery Value', ColumnKind.amount, true),
      const ReportColumn('returnQty', 'Return Qty', ColumnKind.qty, true),
      const ReportColumn('returnValue', 'Return Value', ColumnKind.amount, true),
      const ReportColumn('net', 'Net Sales', ColumnKind.amount, true),
      if (!item) const ReportColumn('collection', 'Collection', ColumnKind.amount, true),
    ], list);
  }

  /// Item Category Wise Sales: per item under its category, paid quantity, sales, returns and net.
  Future<ReportResult> itemCategorySales() async {
    final rows = await q('''
      WITH RECURSIVE cats AS (
        SELECT id FROM item_categories WHERE ${f.categoryId == null ? 'FALSE' : 'id::text = @cat'}
        UNION SELECT k.id FROM item_categories k JOIN cats ON k."parentId" = cats.id
      )
      SELECT coalesce(ic.name, 'No category') AS category, i.code, i.name, i.uom, i."altUom", i."altUomFactor"::float8 AS factor,
             sum(x.sq)::float8 AS qty, sum(x.sv)::float8 AS sales, sum(x.rq)::float8 AS "returnQty", sum(x.rv)::float8 AS returns
        FROM (
          SELECT l."itemId" AS item, l.qty AS sq, $_netLine AS sv, 0 AS rq, 0 AS rv FROM rtm_deliveries d JOIN rtm_delivery_lines l ON l."deliveryId" = d.id
           WHERE ${docs('d')} AND ${live('d')} AND ${between('d', 'deliveryDate')} AND l.rate > 0
          UNION ALL
          SELECT l."itemId", 0, 0, l.qty, l.amount FROM rtm_returns r JOIN rtm_return_lines l ON l."returnId" = r.id
           WHERE ${docs('r')} AND ${posted('r')} AND ${between('r', 'returnDate')}
        ) x JOIN items i ON i.id = x.item LEFT JOIN item_categories ic ON ic.id = i."categoryId"
       ${f.categoryId == null ? '' : 'WHERE i."categoryId" IN (SELECT id FROM cats)'}
       GROUP BY ic.name, i.id, i.code, i.name, i.uom, i."altUom", i."altUomFactor"
       ORDER BY 1, i.name''', {...p, 'cat': f.categoryId});
    final list = [
      for (final r in rows)
        {
          'name': r['name'],
          'category': r['category'],
          'code': r['code'],
          'uom': r['uom'],
          'qty': _r3(_n(r['qty'])),
          'alt': _n(r['factor']) > 0 && r['altUom'] != null ? '${_r3(_n(r['qty']) / _n(r['factor']))} ${r['altUom']}' : null,
          'sales': _r2(_n(r['sales'])),
          'returnQty': _r3(_n(r['returnQty'])),
          'returns': _r2(_n(r['returns'])),
          'net': _r2(_n(r['sales']) - _n(r['returns'])),
        },
    ];
    return result(const [
      ReportColumn('name', 'Item'),
      ReportColumn('category', 'Item Category'),
      ReportColumn('code', 'Code'),
      ReportColumn('uom', 'UoM'),
      ReportColumn('qty', 'Qty', ColumnKind.qty, true),
      ReportColumn('alt', 'Alt. Qty'),
      ReportColumn('sales', 'Sales Amount', ColumnKind.amount, true),
      ReportColumn('returnQty', 'Return Qty', ColumnKind.qty, true),
      ReportColumn('returns', 'Return Amount', ColumnKind.amount, true),
      ReportColumn('net', 'Net Sale', ColumnKind.amount, true),
    ], list);
  }

  /// Item Wise Order & Delivery: per item (and distributor / outlet), ordered, free, pending, delivered, returned and net.
  Future<ReportResult> itemOrderDelivery() async {
    final byDist = f.distributorWise, byOutlet = f.outletWise;
    final keys = ['x.item', if (byDist) 'x.dist', if (byOutlet) 'x.outlet'].join(', ');
    final rows = await q('''
      SELECT i.code, i.name, i.uom, ${byDist ? 'dc.name' : 'NULL'} AS distributor, ${byOutlet ? "o.code || ' · ' || o.name" : 'NULL'} AS outlet,
             sum(x.oq)::float8 AS "orderQty", sum(x.fq)::float8 AS "freeQty", sum(x.ov)::float8 AS "orderValue", sum(x.pq)::float8 AS "pendingQty",
             sum(x.dq)::float8 AS "deliveryQty", sum(x.dv)::float8 AS "deliveryValue", sum(x.rq)::float8 AS "returnQty", sum(x.rv)::float8 AS "returnValue"
        FROM (
          SELECT l."itemId" AS item, d."distributorId" AS dist, d."outletId" AS outlet,
                 CASE WHEN l."isFree" THEN 0 ELSE l.qty END AS oq, CASE WHEN l."isFree" THEN l.qty ELSE 0 END AS fq,
                 CASE WHEN l."isFree" THEN 0 ELSE l.amount - l.discount END AS ov, CASE WHEN l."isFree" THEN 0 ELSE GREATEST(l.qty - l."deliveredQty", 0) END AS pq,
                 0 AS dq, 0 AS dv, 0 AS rq, 0 AS rv
            FROM rtm_orders d JOIN rtm_order_lines l ON l."orderId" = d.id
           WHERE ${docs('d', party: false)} ${hasDist ? 'AND d."distributorId"::text = @dist' : ''} AND ${live('d')} AND ${between('d', 'orderDate')} ${hasItem ? 'AND l."itemId"::text = @item' : ''}
          UNION ALL
          SELECT l."itemId", d."distributorId", d."outletId", 0, 0, 0, 0, l.qty, $_netLine, 0, 0
            FROM rtm_deliveries d JOIN rtm_delivery_lines l ON l."deliveryId" = d.id
           WHERE ${docs('d', party: false)} ${hasDist ? 'AND d."distributorId"::text = @dist' : ''} AND ${live('d')} AND ${between('d', 'deliveryDate')} AND l.rate > 0 ${hasItem ? 'AND l."itemId"::text = @item' : ''}
          UNION ALL
          SELECT l."itemId", r."distributorId", r."outletId", 0, 0, 0, 0, 0, 0, l.qty, l.amount
            FROM rtm_returns r JOIN rtm_return_lines l ON l."returnId" = r.id
           WHERE ${docs('r', party: false)} ${hasDist ? 'AND r."distributorId"::text = @dist' : ''} AND ${posted('r')} AND ${between('r', 'returnDate')} ${hasItem ? 'AND l."itemId"::text = @item' : ''}
        ) x JOIN items i ON i.id = x.item ${byDist ? 'JOIN customers dc ON dc.id = x.dist' : ''} ${byOutlet ? 'JOIN rtm_outlets o ON o.id = x.outlet' : ''}
       GROUP BY $keys, i.code, i.name, i.uom ${byDist ? ', dc.name' : ''} ${byOutlet ? ', o.code, o.name' : ''}
       ORDER BY i.name ${byDist ? ', dc.name' : ''} ${byOutlet ? ', o.name' : ''}''', p);
    final list = [
      for (final r in rows)
        {
          'name': r['name'],
          'code': r['code'],
          'uom': r['uom'],
          'distributor': r['distributor'],
          'outlet': r['outlet'],
          'orderQty': _r3(_n(r['orderQty'])),
          'freeQty': _r3(_n(r['freeQty'])),
          'orderValue': _r2(_n(r['orderValue'])),
          'pendingQty': _r3(_n(r['pendingQty'])),
          'deliveryQty': _r3(_n(r['deliveryQty'])),
          'deliveryValue': _r2(_n(r['deliveryValue'])),
          'returnQty': _r3(_n(r['returnQty'])),
          'returnValue': _r2(_n(r['returnValue'])),
          'netQty': _r3(_n(r['deliveryQty']) - _n(r['returnQty'])),
          'netValue': _r2(_n(r['deliveryValue']) - _n(r['returnValue'])),
        },
    ];
    return result([
      const ReportColumn('name', 'Item'),
      const ReportColumn('code', 'Code'),
      const ReportColumn('uom', 'UoM'),
      if (byDist) const ReportColumn('distributor', 'Distributor'),
      if (byOutlet) const ReportColumn('outlet', 'Outlet'),
      const ReportColumn('orderQty', 'Order Qty', ColumnKind.qty, true),
      const ReportColumn('freeQty', 'Free Qty', ColumnKind.qty, true),
      const ReportColumn('orderValue', 'Order Value', ColumnKind.amount, true),
      const ReportColumn('pendingQty', 'Pending Qty', ColumnKind.qty, true),
      const ReportColumn('deliveryQty', 'Delivery Qty', ColumnKind.qty, true),
      const ReportColumn('deliveryValue', 'Delivery Value', ColumnKind.amount, true),
      const ReportColumn('returnQty', 'Return Qty', ColumnKind.qty, true),
      const ReportColumn('returnValue', 'Return Value', ColumnKind.amount, true),
      const ReportColumn('netQty', 'Net Qty', ColumnKind.qty, true),
      const ReportColumn('netValue', 'Net Value', ColumnKind.amount, true),
    ], list);
  }

  /// Item Wise Order Status: per item, the period's paid order quantity by the order's status.
  Future<ReportResult> itemOrderStatus() async {
    final rows = await q('''
      SELECT i.code, i.name, i.uom, count(DISTINCT d.id)::int AS orders, sum(l.qty)::float8 AS "orderQty",
             sum(l.qty) FILTER (WHERE d.status::text = 'PENDING')::float8 AS pending,
             sum(l.qty) FILTER (WHERE d.status::text = 'APPROVED')::float8 AS approved,
             sum(l.qty) FILTER (WHERE d.status::text = 'COMPLETED')::float8 AS completed,
             sum(l.qty) FILTER (WHERE d.status::text = 'REJECTED')::float8 AS rejected,
             sum(l.qty) FILTER (WHERE d.status::text = 'CANCELLED')::float8 AS cancelled,
             sum(l."deliveredQty")::float8 AS delivered,
             sum(l.amount - l.discount) FILTER (WHERE d.status::text NOT IN ('REJECTED', 'CANCELLED'))::float8 AS "orderValue"
        FROM rtm_orders d JOIN rtm_order_lines l ON l."orderId" = d.id JOIN items i ON i.id = l."itemId"
       WHERE ${docs('d')} AND ${between('d', 'orderDate')} AND NOT l."isFree"
       GROUP BY i.id, i.code, i.name, i.uom ORDER BY i.name''', p);
    final list = [
      for (final r in rows)
        {
          'name': r['name'],
          'code': r['code'],
          'uom': r['uom'],
          'orders': _i(r['orders']),
          'orderQty': _r3(_n(r['orderQty'])),
          'pending': _r3(_n(r['pending'])),
          'approved': _r3(_n(r['approved'])),
          'completed': _r3(_n(r['completed'])),
          'rejected': _r3(_n(r['rejected'])),
          'cancelled': _r3(_n(r['cancelled'])),
          'delivered': _r3(_n(r['delivered'])),
          'undelivered': _r3(math.max(0, _n(r['pending']) + _n(r['approved']) + _n(r['completed']) - _n(r['delivered']))),
          'orderValue': _r2(_n(r['orderValue'])),
        },
    ];
    return result(const [
      ReportColumn('name', 'Item'),
      ReportColumn('code', 'Code'),
      ReportColumn('uom', 'UoM'),
      ReportColumn('orders', 'Orders', ColumnKind.number, true),
      ReportColumn('orderQty', 'Order Qty', ColumnKind.qty, true),
      ReportColumn('pending', 'Pending', ColumnKind.qty, true),
      ReportColumn('approved', 'Approved', ColumnKind.qty, true),
      ReportColumn('completed', 'Completed', ColumnKind.qty, true),
      ReportColumn('rejected', 'Rejected', ColumnKind.qty, true),
      ReportColumn('cancelled', 'Cancelled', ColumnKind.qty, true),
      ReportColumn('delivered', 'Delivered Qty', ColumnKind.qty, true),
      ReportColumn('undelivered', 'Undelivered Qty', ColumnKind.qty, true),
      ReportColumn('orderValue', 'Order Value', ColumnKind.amount, true),
    ], list);
  }

  /// Channel Wise Order Vs Delivery: per distributor and outlet channel, target, orders and IMS.
  Future<ReportResult> channelOrderDelivery() async {
    final rows = await q('''
      WITH dist AS (${distributors()}),
      x AS (
        SELECT d."distributorId" AS dist, o."channelId" AS ch, d.total AS ov, CASE WHEN d."orderDate" = @to::date THEN d.total ELSE 0 END AS tov, 0 AS iv, 0 AS tiv
          FROM rtm_orders d JOIN rtm_outlets o ON o.id = d."outletId" WHERE ${docs('d', party: false)} AND d."distributorId" IN (SELECT id FROM dist) AND ${live('d')} AND ${between('d', 'orderDate')}
        UNION ALL
        SELECT d."distributorId", o."channelId", 0, 0, d.total, CASE WHEN d."deliveryDate" = @to::date THEN d.total ELSE 0 END
          FROM rtm_deliveries d JOIN rtm_outlets o ON o.id = d."outletId" WHERE ${docs('d', party: false)} AND d."distributorId" IN (SELECT id FROM dist) AND ${live('d')} AND ${between('d', 'deliveryDate')}
        UNION ALL
        SELECT r."distributorId", o."channelId", 0, 0, -r.total, CASE WHEN r."returnDate" = @to::date THEN -r.total ELSE 0 END
          FROM rtm_returns r JOIN rtm_outlets o ON o.id = r."outletId" WHERE ${docs('r', party: false)} AND r."distributorId" IN (SELECT id FROM dist) AND ${posted('r')} AND ${between('r', 'returnDate')}
      ), targets AS (
        SELECT "distributorId" AS dist, sum("targetValue")::float8 AS t FROM rtm_targets
         WHERE "businessUnitId" = @unit AND month = ANY(@months::text[]) AND "employeeId" IS NULL AND "routeNodeId" IS NULL AND "itemId" IS NULL AND "distributorId" IN (SELECT id FROM dist) GROUP BY 1
      )
      SELECT dc.id::text AS dist, dc.code, dc.name, coalesce(ch.name, 'No channel') AS channel, coalesce(targets.t, 0) AS target,
             coalesce(sum(x.ov), 0)::float8 AS "orderValue", coalesce(sum(x.iv), 0)::float8 AS ims, coalesce(sum(x.tov), 0)::float8 AS "todayOrder", coalesce(sum(x.tiv), 0)::float8 AS "todayIms"
        FROM dist JOIN customers dc ON dc.id = dist.id LEFT JOIN targets ON targets.dist = dc.id LEFT JOIN x ON x.dist = dc.id LEFT JOIN rtm_channels ch ON ch.id = x.ch
       GROUP BY dc.id, dc.code, dc.name, ch.name, targets.t
       ORDER BY dc.name, ch.name NULLS FIRST''', p);
    final list = <ReportRow>[];
    final byDist = <String, List<Map<String, dynamic>>>{};
    for (final r in rows) {
      (byDist[r['dist'] as String] ??= []).add(r);
    }
    for (final group in byDist.values) {
      final first = group.first;
      final target = _r2(_n(first['target']));
      double sum(String k) => group.fold(0.0, (s, r) => s + _n(r[k]));
      list.add({
        'name': '${first['code']} · ${first['name']}',
        'channel': 'All channels',
        'target': target,
        'orderValue': _r2(sum('orderValue')),
        'orderPct': _pct(sum('orderValue'), target),
        'ims': _r2(sum('ims')),
        'imsPct': _pct(sum('ims'), target),
        'todayOrder': _r2(sum('todayOrder')),
        'todayIms': _r2(sum('todayIms')),
      });
      for (final r in group) {
        if (_n(r['orderValue']) == 0 && _n(r['ims']) == 0 && _n(r['todayOrder']) == 0 && _n(r['todayIms']) == 0) continue;
        list.add({
          'name': '${first['name']} › ${r['channel']}',
          'channel': r['channel'],
          'orderValue': _r2(_n(r['orderValue'])),
          'ims': _r2(_n(r['ims'])),
          'todayOrder': _r2(_n(r['todayOrder'])),
          'todayIms': _r2(_n(r['todayIms'])),
        });
      }
    }
    return result(const [
      ReportColumn('name', 'Distributor'),
      ReportColumn('channel', 'Channel'),
      ReportColumn('target', 'Target Value', ColumnKind.amount, true),
      ReportColumn('orderValue', 'Order Value', ColumnKind.amount),
      ReportColumn('orderPct', '%(Ord/Tgt)', ColumnKind.percent),
      ReportColumn('ims', 'IMS Value', ColumnKind.amount),
      ReportColumn('imsPct', '%(IMS/Tgt)', ColumnKind.percent),
      ReportColumn('todayOrder', 'Order Value on To Date', ColumnKind.amount),
      ReportColumn('todayIms', 'IMS Value on To Date', ColumnKind.amount),
    ], list, note: '${def.about} Targets are per distributor, so channel rows have none; totals add up the distributor rows only.');
  }
}

const _netLine = _Run.netLine;
const _monthNames = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String _dmy(DateTime d) => '${d.day.toString().padLeft(2, '0')} ${_monthNames[d.month - 1]} ${d.year}';
String _status(String s) => switch (s) { 'PENDING' => 'Pending', 'APPROVED' => 'Approved', 'COMPLETED' => 'Completed', 'REJECTED' => 'Rejected', 'CANCELLED' => 'Cancelled', _ => s };
