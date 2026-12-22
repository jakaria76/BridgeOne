part of 'rtm_report_api.dart';

/// Field reports: a route's collections, GEO sales and the sales force's day and month.
extension on _Run {
  /// Outlets whose first area is on or under [route].
  Future<List<Map<String, dynamic>>> _routeOutlets(List<String> routes) async {
    final nodes = {for (final r in routes) ...c.under(r)}.toList();
    return q('''
      SELECT o.id::text AS id, o.code, o.name, o.phone, a."nodeId"::text AS node FROM rtm_outlets o
        JOIN LATERAL (SELECT x."nodeId" FROM rtm_outlet_areas x WHERE x."outletId" = o.id ORDER BY x."lineNo" LIMIT 1) a ON TRUE
       WHERE o."businessUnitId" = @unit AND o."isActive" AND o."approvalStatus"::text = 'APPROVED' AND a."nodeId"::text = ANY(@nodes::text[])
       ORDER BY o.name''', {'unit': c.unit, 'nodes': nodes});
  }

  /// Route Wise Collection: each outlet of the SR's route with its due and collections by method.
  Future<ReportResult> routeCollection() async {
    final route = f.routeId!;
    if (!c.nodes.containsKey(route) || (c.allowed != null && !c.path(route).any(c.allowed!.contains))) throw SalesException('Unknown route: pick it again.');
    final outlets = await _routeOutlets([route]);
    final ids = [for (final o in outlets) o['id'] as String];
    final rows = await q('''
      SELECT x.outlet::text AS outlet,
             sum(x.v) FILTER (WHERE x.day < @from::date)::float8 AS opening,
             sum(x.v) FILTER (WHERE x.day >= @from::date AND x.kind = 'D')::float8 AS delivery,
             -sum(x.v) FILTER (WHERE x.day >= @from::date AND x.kind = 'R')::float8 AS returns,
             -sum(x.v) FILTER (WHERE x.day >= @from::date AND x.kind = 'CASH')::float8 AS cash,
             -sum(x.v) FILTER (WHERE x.day >= @from::date AND x.kind = 'BANK')::float8 AS bank,
             -sum(x.v) FILTER (WHERE x.day >= @from::date AND x.kind = 'MFS')::float8 AS mfs,
             -sum(x.v) FILTER (WHERE x.day >= @from::date AND x.kind = 'CHEQUE')::float8 AS cheque,
             max(x.day) FILTER (WHERE x.kind NOT IN ('D', 'R')) AS last
        FROM (
          SELECT d."outletId" AS outlet, d."deliveryDate" AS day, 'D' AS kind, d.total AS v FROM rtm_deliveries d
           WHERE d."businessUnitId" = @unit AND ${live('d')} AND d."deliveryDate" <= @to::date AND d."outletId"::text = ANY(@ids::text[])
          UNION ALL SELECT r."outletId", r."returnDate", 'R', -r.total FROM rtm_returns r
           WHERE r."businessUnitId" = @unit AND ${posted('r')} AND r."returnDate" <= @to::date AND r."outletId"::text = ANY(@ids::text[])
          UNION ALL SELECT c."outletId", c."collectionDate", c.method::text, -c.amount FROM rtm_collections c
           WHERE c."businessUnitId" = @unit AND ${live('c')} AND c."collectionDate" <= @to::date AND c."outletId"::text = ANY(@ids::text[])
        ) x GROUP BY x.outlet''', {...p, 'ids': ids});
    final by = {for (final r in rows) r['outlet'] as String: r};
    final list = [
      for (final o in outlets)
        () {
          final r = by[o['id']];
          final opening = _n(r?['opening']), delivery = _n(r?['delivery']), returns = _n(r?['returns']);
          final cash = _n(r?['cash']), bank = _n(r?['bank']), mfs = _n(r?['mfs']), cheque = _n(r?['cheque']);
          final total = cash + bank + mfs + cheque;
          return <String, Object?>{
            'name': '${o['code']} · ${o['name']}',
            'phone': o['phone'],
            'market': c.nodes[o['node']]?['name'],
            'opening': _r2(opening),
            'delivery': _r2(delivery),
            'returns': _r2(returns),
            'cash': _r2(cash),
            'bank': _r2(bank),
            'mfs': _r2(mfs),
            'cheque': _r2(cheque),
            'total': _r2(total),
            'percent': _pct(total, opening + delivery - returns),
            'closing': _r2(opening + delivery - returns - total),
            'last': r?['last'] == null ? null : _dmy(r!['last'] as DateTime),
          };
        }(),
    ];
    final sr = (await q('SELECT name, "employeeCode" FROM employees WHERE id::text = @id', {'id': f.srId})).firstOrNull;
    return result(const [
      ReportColumn('name', 'Outlet'),
      ReportColumn('phone', 'Contact'),
      ReportColumn('market', 'Market'),
      ReportColumn('opening', 'Opening Due', ColumnKind.amount, true),
      ReportColumn('delivery', 'Delivery', ColumnKind.amount, true),
      ReportColumn('returns', 'Return', ColumnKind.amount, true),
      ReportColumn('cash', 'Cash', ColumnKind.amount, true),
      ReportColumn('bank', 'Bank', ColumnKind.amount, true),
      ReportColumn('mfs', 'MFS', ColumnKind.amount, true),
      ReportColumn('cheque', 'Cheque', ColumnKind.amount, true),
      ReportColumn('total', 'Total Collection', ColumnKind.amount, true),
      ReportColumn('percent', 'Collection %', ColumnKind.percent),
      ReportColumn('closing', 'Closing Due', ColumnKind.amount, true),
      ReportColumn('last', 'Last Collection', ColumnKind.date),
    ], list, note: '${sr == null ? '' : '${sr['name']} (${sr['employeeCode']}) · '}${c.nodes[route]!['name']}. ${def.about}');
  }

  /// GEO Sales: a market's orders of the day with distance and time from the same SR's previous order.
  Future<ReportResult> geoSales() async {
    final day = _day(f.date!);
    final rows = await q('''
      SELECT d.number, d."createdAt" AS at, d.total::float8 AS total, d."srId"::text AS sr, e.name AS "srName", e."employeeCode" AS "srCode",
             o.code, o.name, o.latitude::float8 AS olat, o.longitude::float8 AS olng,
             (SELECT array[v.latitude::float8, v.longitude::float8] FROM rtm_visits v
               WHERE v."outletId" = d."outletId" AND v."employeeId" = d."srId" AND v.latitude IS NOT NULL
                 AND (v."visitedAt" + interval '6 hours')::date = @day::date
               ORDER BY abs(extract(epoch FROM v."visitedAt" - d."createdAt")) LIMIT 1) AS gps
        FROM rtm_orders d JOIN rtm_outlets o ON o.id = d."outletId" LEFT JOIN employees e ON e.id = d."srId"
       WHERE ${docs('d')} AND ${live('d')} AND d."orderDate" = @day::date
       ORDER BY e.name NULLS LAST, d."createdAt"''', {...p, 'day': day});
    final last = <String, ({double? lat, double? lng, DateTime at})>{};
    final list = <ReportRow>[];
    for (final r in rows) {
      final gps = r['gps'] as List?;
      final lat = gps != null ? _n(gps[0]) : (r['olat'] == null ? null : _n(r['olat']));
      final lng = gps != null ? _n(gps[1]) : (r['olng'] == null ? null : _n(r['olng']));
      final at = (r['at'] as DateTime).toUtc().add(const Duration(hours: 6));
      final key = r['sr'] as String? ?? '';
      final prev = last[key];
      double? metres;
      int? minutes;
      if (prev != null) {
        minutes = at.difference(prev.at).inMinutes;
        if (prev.lat != null && prev.lng != null && lat != null && lng != null) metres = _r2(_haversine(prev.lat!, prev.lng!, lat, lng));
      }
      last[key] = (lat: lat, lng: lng, at: at);
      list.add({
        'sr': r['srName'] == null ? 'No sales force' : '${r['srName']} (${r['srCode']})',
        'time': '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}',
        'number': r['number'],
        'outlet': '${r['code']} · ${r['name']}',
        'total': _r2(_n(r['total'])),
        'location': lat == null || lng == null ? null : '${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)}${gps == null ? ' (outlet)' : ''}',
        'distance': metres,
        'minutes': minutes,
      });
    }
    return result(const [
      ReportColumn('sr', 'Sales Force'),
      ReportColumn('time', 'Time'),
      ReportColumn('number', 'Order No'),
      ReportColumn('outlet', 'Outlet'),
      ReportColumn('total', 'Order Value', ColumnKind.amount, true),
      ReportColumn('location', 'Location'),
      ReportColumn('distance', 'Distance (m)', ColumnKind.qty),
      ReportColumn('minutes', 'Minutes', ColumnKind.number),
    ], list);
  }

  /// The routes under the places of a sales force member.
  Set<String> _routesOf(Set<String> placed) {
    final out = <String>{};
    for (final id in placed) {
      if (c.isMarket(id) || c.isRoute(id)) {
        if (c.routeOf(id) case final r?) out.add(r);
      } else {
        out.addAll(c.under(id).where(c.isRoute));
      }
    }
    return out;
  }

  /// Per SR From – To: visits, orders, no orders, deliveries and collections, by day.
  Future<List<Map<String, dynamic>>> _fieldFigures(List<String> ids, DateTime s, DateTime e) => q('''
      SELECT x.sr, x.day, x.kind, x.outlet, x.v, x.q, x.lines, x.at FROM (
        SELECT v."employeeId"::text AS sr, (v."visitedAt" + interval '6 hours')::date AS day, v.kind::text AS kind, v."outletId"::text AS outlet, 0::float8 AS v, 0::float8 AS q, 0 AS lines, v."visitedAt" AS at
          FROM rtm_visits v WHERE v."businessUnitId" = @unit AND v."visitedAt" >= @s::date - interval '6 hours' AND v."visitedAt" < @e::date + interval '18 hours'
        UNION ALL SELECT d."srId"::text, d."orderDate", 'ORDER', d."outletId"::text, d.total::float8,
               (SELECT coalesce(sum(l.qty), 0) FROM rtm_order_lines l WHERE l."orderId" = d.id AND NOT l."isFree")::float8,
               (SELECT count(*) FROM rtm_order_lines l WHERE l."orderId" = d.id AND NOT l."isFree")::int, NULL
          FROM rtm_orders d WHERE d."businessUnitId" = @unit AND ${live('d')} AND d."orderDate" BETWEEN @s::date AND @e::date
        UNION ALL SELECT n."srId"::text, n."orderDate", 'NO_ORDER', n."outletId"::text, 0, 0, 0, NULL
          FROM rtm_no_orders n WHERE n."businessUnitId" = @unit AND n."orderDate" BETWEEN @s::date AND @e::date
        UNION ALL SELECT d."srId"::text, d."deliveryDate", 'DELIVERY', d."outletId"::text, d.total::float8, 0, 0, NULL
          FROM rtm_deliveries d WHERE d."businessUnitId" = @unit AND ${live('d')} AND d."deliveryDate" BETWEEN @s::date AND @e::date
        UNION ALL SELECT r_d."srId"::text, r."returnDate", 'RETURN', r."outletId"::text, r.total::float8, 0, 0, NULL
          FROM rtm_returns r JOIN rtm_deliveries r_d ON r_d.id = r."deliveryId" WHERE r."businessUnitId" = @unit AND ${posted('r')} AND r."returnDate" BETWEEN @s::date AND @e::date
        UNION ALL SELECT c."srId"::text, c."collectionDate", 'COLLECTION', c."outletId"::text, c.amount::float8, 0, 0, NULL
          FROM rtm_collections c WHERE c."businessUnitId" = @unit AND ${live('c')} AND c."collectionDate" BETWEEN @s::date AND @e::date
      ) x WHERE x.sr = ANY(@ids::text[])''', {'unit': c.unit, 'ids': ids, 's': _day(s), 'e': _day(e)});

  /// Counts of one SR's figures.
  Map<String, num> _tally(Iterable<Map<String, dynamic>> rows) {
    final visited = <String>{}, productive = <String>{}, noOrder = <String>{};
    var orders = 0, lines = 0;
    double qty = 0, value = 0, delivery = 0, returns = 0, collection = 0;
    for (final r in rows) {
      final outlet = r['outlet'] as String?;
      switch (r['kind']) {
        case 'VISIT' || 'CHECK_IN' || 'CHECK_OUT':
          if (outlet != null) visited.add('${r['day']}|$outlet');
        case 'ORDER':
          orders++;
          lines += _i(r['lines']);
          qty += _n(r['q']);
          value += _n(r['v']);
          productive.add('${r['day']}|$outlet');
          visited.add('${r['day']}|$outlet');
        case 'NO_ORDER':
          noOrder.add('${r['day']}|$outlet');
          visited.add('${r['day']}|$outlet');
        case 'DELIVERY':
          delivery += _n(r['v']);
        case 'RETURN':
          returns += _n(r['v']);
        case 'COLLECTION':
          collection += _n(r['v']);
      }
    }
    return {
      'visited': visited.length,
      'productive': productive.length,
      'noOrder': noOrder.difference(productive).length,
      'orders': orders,
      'lines': lines,
      'qty': qty,
      'value': value,
      'delivery': delivery,
      'returns': returns,
      'collection': collection,
    };
  }

  /// Total active outlets on [routes].
  Future<Map<String, int>> _outletsPerRoute(Set<String> routes) async {
    final out = <String, int>{};
    if (routes.isEmpty) return out;
    final routeOfNode = <String, String>{for (final r in routes) for (final id in c.under(r)) id: r};
    for (final o in await _routeOutlets(routes.toList())) {
      final r = routeOfNode[o['node']];
      if (r != null) out[r] = (out[r] ?? 0) + 1;
    }
    return out;
  }

  /// SR Performance Daily: each sales force member on the day.
  Future<ReportResult> srDaily() async {
    final day = _date(f.date!);
    final force = await fieldForce();
    final ids = [for (final e in force) e.id];
    final cal = {
      for (final r in await q('SELECT "employeeId"::text AS e, "dayType"::text AS t, "routeNodeId"::text AS route FROM rtm_sr_calendar_days WHERE "businessUnitId" = @unit AND day = @d::date AND "employeeId"::text = ANY(@ids::text[])',
          {'unit': c.unit, 'd': _day(day), 'ids': ids}))
        r['e'] as String: r,
    };
    final figures = await _fieldFigures(ids, day, day);
    final routes = {for (final e in force) ...[(cal[e.id]?['route'] as String?) ?? _routesOf(e.nodes).firstOrNull].nonNulls};
    final perRoute = await _outletsPerRoute(routes);
    String hm(DateTime? t) {
      if (t == null) return '—';
      final l = t.toUtc().add(const Duration(hours: 6));
      return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
    }

    final list = <ReportRow>[];
    for (final e in force) {
      final mine = figures.where((r) => r['sr'] == e.id).toList();
      final t = _tally(mine);
      final route = (cal[e.id]?['route'] as String?) ?? _routesOf(e.nodes).firstOrNull;
      final ins = [for (final r in mine) if (r['kind'] == 'CHECK_IN' && r['at'] != null) r['at'] as DateTime]..sort();
      final outs = [for (final r in mine) if (r['kind'] == 'CHECK_OUT' && r['at'] != null) r['at'] as DateTime]..sort();
      list.add({
        'name': '${e.name} (${e.code})',
        'designation': e.designation,
        'route': route == null ? null : c.nodes[route]?['name'],
        'dayType': switch (cal[e.id]?['t']) { 'WORKING' => 'Working', 'WEEKEND' => 'Weekend', 'HOLIDAY' => 'Holiday', 'LEAVE' => 'Leave', _ => null },
        'dayIn': hm(ins.firstOrNull),
        'dayOut': hm(outs.lastOrNull),
        'outlets': route == null ? 0 : perRoute[route] ?? 0,
        'visited': t['visited'],
        'productive': t['productive'],
        'noOrder': t['noOrder'],
        'strike': _pct(t['productive']!, t['visited']!),
        'lpc': t['orders']! > 0 ? _r2(t['lines']! / t['orders']!) : null,
        'orderQty': _r3(t['qty']!),
        'orderValue': _r2(t['value']!),
        'delivery': _r2(t['delivery']!),
        'collection': _r2(t['collection']!),
      });
    }
    return result(const [
      ReportColumn('name', 'Sales Force'),
      ReportColumn('designation', 'Designation'),
      ReportColumn('route', 'Route'),
      ReportColumn('dayType', 'Day'),
      ReportColumn('dayIn', 'Day In'),
      ReportColumn('dayOut', 'Day Out'),
      ReportColumn('outlets', 'Total Outlets', ColumnKind.number, true),
      ReportColumn('visited', 'Visited', ColumnKind.number, true),
      ReportColumn('productive', 'Productive', ColumnKind.number, true),
      ReportColumn('noOrder', 'No Order', ColumnKind.number, true),
      ReportColumn('strike', 'Strike Rate %', ColumnKind.percent),
      ReportColumn('lpc', 'LPC', ColumnKind.qty),
      ReportColumn('orderQty', 'Order Qty', ColumnKind.qty, true),
      ReportColumn('orderValue', 'Order Value', ColumnKind.amount, true),
      ReportColumn('delivery', 'Delivery', ColumnKind.amount, true),
      ReportColumn('collection', 'Collection', ColumnKind.amount, true),
    ], list);
  }

  /// SR Performance Monthly: each sales force member From – To.
  Future<ReportResult> srMonthly() async {
    final force = await fieldForce();
    final ids = [for (final e in force) e.id];
    final cal = await q('SELECT "employeeId"::text AS e, "dayType"::text AS t FROM rtm_sr_calendar_days WHERE "businessUnitId" = @unit AND day BETWEEN @from::date AND @to::date AND "employeeId"::text = ANY(@ids::text[])',
        {...p, 'ids': ids});
    final figures = await _fieldFigures(ids, from, to);
    final targets = {
      for (final r in await q('''SELECT "employeeId"::text AS e, sum("targetValue")::float8 AS t FROM rtm_targets WHERE "businessUnitId" = @unit AND month = ANY(@months::text[])
          AND "employeeId"::text = ANY(@ids::text[]) AND "itemId" IS NULL AND "routeNodeId" IS NULL AND "distributorId" IS NULL GROUP BY 1''', {...p, 'ids': ids}))
        r['e'] as String: _n(r['t']),
    };
    final unitWorking = (await workingDays()).twd;
    final allRoutes = {for (final e in force) ..._routesOf(e.nodes)};
    final perRoute = await _outletsPerRoute(allRoutes);
    final list = <ReportRow>[];
    for (final e in force) {
      final mine = figures.where((r) => r['sr'] == e.id).toList();
      final days = cal.where((r) => r['e'] == e.id).toList();
      final t = _tally(mine);
      final attended = {
        for (final r in mine)
          if (r['kind'] == 'CHECK_IN' || r['kind'] == 'ORDER' || r['kind'] == 'NO_ORDER') r['day'].toString(),
      }.length;
      final target = targets[e.id] ?? 0, net = t['delivery']! - t['returns']!;
      list.add({
        'name': '${e.name} (${e.code})',
        'designation': e.designation,
        'workingDays': days.isEmpty ? unitWorking : days.where((d) => d['t'] == 'WORKING').length,
        'attended': attended,
        'outlets': _routesOf(e.nodes).fold<int>(0, (s, r) => s + (perRoute[r] ?? 0)),
        'target': _r2(target),
        'net': _r2(net),
        'percent': _pct(net, target),
        'visited': t['visited'],
        'productive': t['productive'],
        'noOrder': t['noOrder'],
        'strike': _pct(t['productive']!, t['visited']!),
        'lpc': t['orders']! > 0 ? _r2(t['lines']! / t['orders']!) : null,
        'orders': t['orders'],
        'orderValue': _r2(t['value']!),
        'collection': _r2(t['collection']!),
      });
    }
    return result(const [
      ReportColumn('name', 'Sales Force'),
      ReportColumn('designation', 'Designation'),
      ReportColumn('workingDays', 'Working Days', ColumnKind.number),
      ReportColumn('attended', 'Attended Days', ColumnKind.number),
      ReportColumn('outlets', 'Total Outlets', ColumnKind.number, true),
      ReportColumn('target', 'Target', ColumnKind.amount, true),
      ReportColumn('net', 'Net Sales', ColumnKind.amount, true),
      ReportColumn('percent', 'Achievement %', ColumnKind.percent),
      ReportColumn('visited', 'Visited', ColumnKind.number, true),
      ReportColumn('productive', 'Productive', ColumnKind.number, true),
      ReportColumn('noOrder', 'No Order', ColumnKind.number, true),
      ReportColumn('strike', 'Strike Rate %', ColumnKind.percent),
      ReportColumn('lpc', 'LPC', ColumnKind.qty),
      ReportColumn('orders', 'Orders', ColumnKind.number, true),
      ReportColumn('orderValue', 'Order Value', ColumnKind.amount, true),
      ReportColumn('collection', 'Collection', ColumnKind.amount, true),
    ], list);
  }
}

/// Metres between two points on the earth.
double _haversine(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371000.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1), dLng = rad(lng2 - lng1);
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) + math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.sin(dLng / 2) * math.sin(dLng / 2);
  return 2 * r * math.asin(math.sqrt(a));
}
