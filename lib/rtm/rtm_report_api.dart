import 'dart:math' as math;

import 'package:flutter/material.dart' show IconData, Icons;

import '../core/database.dart';
import '../sales/report_api.dart' show ColumnKind, ReportColumn, ReportResult, ReportRow;
import '../sales/sales_access.dart';
import 'outlet_api.dart';

export '../sales/report_api.dart' show ColumnKind, ReportColumn, ReportResult, ReportRow;
export '../sales/sales_access.dart' show SalesException;

part 'rtm_reports_sales.dart';
part 'rtm_reports_targets.dart';
part 'rtm_reports_field.dart';

double _r2(num v) => (v * 100).round() / 100;
double _r3(num v) => (v * 1000).round() / 1000;
double _n(Object? v) => (v as num?)?.toDouble() ?? 0;
int _i(Object? v) => (v as num?)?.toInt() ?? 0;
double? _pct(num part, num whole) => whole > 0 ? _r2(part / whole * 100) : null;
String _day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
DateTime _date(DateTime d) => DateTime(d.year, d.month, d.day);

/// Every day From – To.
List<DateTime> _days(DateTime from, DateTime to) => [for (var d = _date(from); !d.isAfter(_date(to)); d = DateTime(d.year, d.month, d.day + 1)) d];

/// Every YYYY-MM From – To touches.
List<String> _months(DateTime from, DateTime to) => {for (final d in _days(from, to)) d.toIso8601String().substring(0, 7)}.toList();

/// A filter an RTM report shows.
enum RtmFilter { office, customerGroup, distributor, item, category, area, from, to, date, month, salesForce, basis, quantityWise, distributorWise, outletWise, rankWhat, rankBy, compare, userRoute }

/// One report of RTM Sales Analytics (the ERP's RTM Sales Reports), by its Report Type.
class RtmReportDef {
  const RtmReportDef(this.label, this.key, this.icon, this.filters, {this.required = const [], this.page = RtmReportApi.analyticsPage, this.about});
  final String label;

  /// The ERP Report Type.
  final String key;
  final IconData icon;
  final List<RtmFilter> filters;
  final List<RtmFilter> required;

  /// The ERP page whose View opens it.
  final String page;

  /// What it shows, under the filters.
  final String? about;
}

const _period = [RtmFilter.from, RtmFilter.to];
const _sales = [RtmFilter.office, ..._period, RtmFilter.customerGroup, RtmFilter.distributor, RtmFilter.item, RtmFilter.area];
const _salesAbout = 'Sales: deliveries to outlets after discounts; Returns: posted returns; Net = Sales − Returns; Collection: outlet collections (left out with an Item picked).';

/// The Distributor Stock Report on its own (Quick Access › Stock Report): RTM › Distributor Stock.
const rtmStockReport = RtmReportDef(
  'Stock Report',
  'DISTRIBUTOR_STOCK',
  Icons.inventory_2_rounded,
  [RtmFilter.office, RtmFilter.customerGroup, ..._period, RtmFilter.distributor, RtmFilter.item, RtmFilter.area],
  required: _period,
  page: '/rtm/distributor-stock',
  about: 'Per distributor and item: opening, received (Stock), adjustments, returned to the company, secondary sales and returns, transfers and the balance at TP.',
);

/// The 25 Report Types of the ERP's RTM Sales Reports, in its order.
const rtmReports = <RtmReportDef>[
  RtmReportDef('Channel Wise Order Vs Delivery Report', 'CHANNEL_ORDER_DELIVERY', Icons.hub_rounded, [RtmFilter.office, ..._period, RtmFilter.distributor, RtmFilter.area],
      required: _period, about: "Per distributor and outlet channel: the distributor's target, retail orders and IMS for the period, and on To Date."),
  RtmReportDef('Date Wise Sales Report', 'DATE_WISE', Icons.calendar_month_rounded, [RtmFilter.office, ..._period, RtmFilter.area],
      required: _period, about: 'One row per day: orders, sales, returns, net sales and collections, with the route target, TWD, DWD and RADT.'),
  RtmReportDef('Delivery Report', 'DELIVERY_REPORT', Icons.local_shipping_rounded, [..._period, RtmFilter.salesForce, RtmFilter.area],
      required: _period, about: 'The retail orders of the period with what was ordered and what has been delivered against each.'),
  RtmReportDef('Distributor Stock Report', 'DISTRIBUTOR_STOCK', Icons.inventory_2_rounded, [RtmFilter.office, RtmFilter.customerGroup, ..._period, RtmFilter.distributor, RtmFilter.item, RtmFilter.area],
      required: _period, about: 'Per distributor and item: opening, received, adjustments, returns, secondary sales, transfers and the balance at TP.'),
  RtmReportDef('Distributor Target VS Achievement', 'DISTRIBUTOR_TARGET', Icons.storefront_rounded, [RtmFilter.office, RtmFilter.month, RtmFilter.distributor, RtmFilter.quantityWise, RtmFilter.area],
      required: [RtmFilter.month], about: "Distributor Wise targets of the month against their deliveries to the area's outlets less posted returns."),
  RtmReportDef('Distributor Wise Sales', 'DISTRIBUTOR', Icons.local_shipping_outlined, _sales, required: _period, about: _salesAbout),
  RtmReportDef('Division Wise Report', 'DIVISION_WISE', Icons.account_tree_rounded, [RtmFilter.office, ..._period, RtmFilter.area],
      required: _period, about: 'Per Territory: primary order, delivery and collection, IMS against target, market collection, due and the IMS of the three months before.'),
  RtmReportDef('Employee Target VS Achievement', 'EMPLOYEE_TARGET', Icons.person_rounded, [RtmFilter.office, RtmFilter.month, RtmFilter.salesForce, RtmFilter.quantityWise, RtmFilter.area],
      required: [RtmFilter.month], about: 'Employee Wise targets of the month against net sales under their name (deliveries less returns of those deliveries).'),
  RtmReportDef('GEO Achievement', 'GEO', Icons.public_rounded, [RtmFilter.office, ..._period, RtmFilter.customerGroup, RtmFilter.distributor, RtmFilter.area],
      required: _period, about: "Per Route: the Route Wise targets of the months against the route's net sales."),
  RtmReportDef('GEO Sales Report', 'GEO_SALES', Icons.place_rounded, [RtmFilter.area, RtmFilter.date],
      required: [RtmFilter.area, RtmFilter.date], about: "A market's orders of the day, with how far and how long from the same sales force's previous order."),
  RtmReportDef('Item Category Wise Sales', 'ITEM_CATEGORY_SALES', Icons.category_rounded, [RtmFilter.office, ..._period, RtmFilter.customerGroup, RtmFilter.category, RtmFilter.area],
      required: _period, about: 'Per item under its category: paid quantity and sales after discounts, returns and net sale.'),
  RtmReportDef('Item Wise Order & Delivery Report', 'ITEM_ORDER_DELIVERY', Icons.inventory_rounded, [RtmFilter.office, ..._period, RtmFilter.distributor, RtmFilter.item, RtmFilter.distributorWise, RtmFilter.outletWise, RtmFilter.area],
      required: _period, about: 'Per item: ordered, free, pending, delivered, returned and net.'),
  RtmReportDef('Item Wise Order Status Report', 'ITEM_ORDER_STATUS', Icons.fact_check_rounded, [RtmFilter.office, ..._period, RtmFilter.area],
      required: _period, about: "Per item: the period's order quantity by status, delivered and undelivered."),
  RtmReportDef('Item Wise Sales', 'ITEM', Icons.shopping_bag_rounded, _sales, required: _period, about: _salesAbout),
  RtmReportDef('Item Wise Target & Achievement Report', 'ITEM_TARGET', Icons.track_changes_rounded, [RtmFilter.office, ..._period, RtmFilter.basis, RtmFilter.area],
      required: _period, about: 'Per item: the Quantity targets of the months against the paid quantity sold less returns.'),
  RtmReportDef('Outlet Report', 'OUTLET_REPORT', Icons.store_mall_directory_rounded, [RtmFilter.area, RtmFilter.date], required: [RtmFilter.area, RtmFilter.date]),
  RtmReportDef('Outlet Wise Sales', 'OUTLET', Icons.storefront_outlined, _sales, required: _period, about: _salesAbout),
  RtmReportDef('Primary Vs Secondary Report', 'PRIMARY_SECONDARY', Icons.compare_arrows_rounded, [RtmFilter.office, ..._period, RtmFilter.area],
      required: _period, about: 'Per distributor: what the company sold to it (primary) next to what it sold to outlets (secondary).'),
  RtmReportDef('Ranking Report', 'RANKING', Icons.leaderboard_rounded, [RtmFilter.office, RtmFilter.rankWhat, RtmFilter.rankBy, ..._period, RtmFilter.compare, RtmFilter.area],
      required: _period, about: 'Rank 1 is the highest; ties share a rank.'),
  RtmReportDef('Route Wise Collection', 'ROUTE_COLLECTION', Icons.alt_route_rounded, [RtmFilter.userRoute, ..._period],
      required: [RtmFilter.userRoute, ..._period], about: "Each outlet of an SR's route: opening due, delivery, return, collection by method and closing due."),
  RtmReportDef('Route Wise Target & Delivery Report', 'ROUTE_TARGET', Icons.route_rounded, [RtmFilter.office, RtmFilter.month, RtmFilter.area],
      required: [RtmFilter.month], about: 'Per route: outlets, orders and net delivery against the Route Wise target.'),
  RtmReportDef('RTM Summary Report', 'RTM_SUMMARY', Icons.summarize_rounded, [RtmFilter.office, ..._period, RtmFilter.distributor, RtmFilter.item, RtmFilter.area],
      required: _period, about: 'Per distributor: outlets, orders, deliveries, returns, net sales and collection.'),
  RtmReportDef('SR Performance Daily Report', 'SR_PERFORMANCE', Icons.today_rounded, [RtmFilter.date, RtmFilter.area],
      required: [RtmFilter.date], about: 'Each sales force member on the day: route, Day In and Out, visits, productive calls, strike rate, LPC and values.'),
  RtmReportDef('SR Performance Monthly Report', 'SR_MONTHLY', Icons.date_range_rounded, [..._period, RtmFilter.area],
      required: _period, about: 'Each sales force member From – To: working and attended days, target against net sales, calls and values.'),
  RtmReportDef('SR Wise Sales', 'SR', Icons.badge_rounded, _sales, required: _period, about: _salesAbout),
];

/// What a report is run with; the screen fills only the filters the report shows.
class RtmReportQuery {
  const RtmReportQuery({
    this.officeId,
    this.customerGroupId,
    this.distributorId,
    this.itemId,
    this.categoryId,
    this.nodeId,
    this.from,
    this.to,
    this.date,
    this.year,
    this.month,
    this.srId,
    this.routeId,
    this.basis = 'EMPLOYEE',
    this.quantityWise = false,
    this.distributorWise = false,
    this.outletWise = false,
    this.rankWhat = 'DISTRIBUTOR',
    this.rankBy = 'SALES_VALUE',
    this.compareFrom,
    this.compareTo,
  });
  final String? officeId, customerGroupId, distributorId, itemId, categoryId;

  /// The most specific Sales Setup node picked (National › … › Market).
  final String? nodeId;
  final DateTime? from, to, date;
  final int? year, month;

  /// Sales Force; with [routeId] the User Wise Route.
  final String? srId, routeId;

  /// Target basis: EMPLOYEE or DISTRIBUTOR.
  final String basis;
  final bool quantityWise, distributorWise, outletWise;

  /// Ranking: DISTRIBUTOR, PRODUCT or SALES_FORCE, by SALES_VALUE, SALES_QTY, ORDER_VALUE, COLLECTION or OUTLETS.
  final String rankWhat, rankBy;
  final DateTime? compareFrom, compareTo;
}

typedef RtmOption = ({String id, String name});

/// A layer of Sales Setup with its nodes (National, Division, Territory, Base Point, Route, Market).
class RtmLayer {
  const RtmLayer({required this.name, required this.level, required this.nodes});
  final String name;
  final int level;
  final List<({String id, String name, String? parentId})> nodes;
}

/// A sales force member placed in Sales Setup, with the routes under their places.
class RtmSalesForce {
  const RtmSalesForce({required this.id, required this.code, required this.name, required this.routes});
  final String id, code, name;
  final List<RtmOption> routes;
  String get label => '$name ($code)';
}

class RtmReportOptions {
  const RtmReportOptions({
    required this.unit,
    required this.offices,
    required this.groups,
    required this.distributors,
    required this.items,
    required this.categories,
    required this.layers,
    required this.salesForce,
    required this.limited,
  });
  final String unit;
  final List<RtmOption> offices, groups, items, categories;

  /// Distributors with their Customer Group and office.
  final List<({String id, String name, String? groupId, String? officeId})> distributors;

  /// Sales Setup down to the Market layer; an SR sees only the way to their own Base Points.
  final List<RtmLayer> layers;
  final List<RtmSalesForce> salesForce;

  /// The login sees only its own Base Points.
  final bool limited;
}

/// Who runs the report: the unit, Sales Setup and the SR's area.
class _Ctx {
  _Ctx({required this.unit, required this.unitName, required this.self, required this.nodes, required this.layers, required this.allowed});
  final String unit, unitName;
  final Map<String, dynamic>? self;

  /// The unit's active Sales Setup nodes, with their layer.
  final Map<String, Map<String, dynamic>> nodes;
  final List<Map<String, dynamic>> layers;

  /// The SR's nodes; null = not limited.
  final Set<String>? allowed;

  late final Map<String, List<String>> children = () {
    final c = <String, List<String>>{};
    for (final n in nodes.values) {
      if (n['parentId'] != null) (c[n['parentId'] as String] ??= []).add(n['id'] as String);
    }
    return c;
  }();

  bool _is(Map<String, dynamic>? n, String code, String name) => n != null && ((n['layerCode'] as String).toUpperCase() == code || (n['layerName'] as String).trim().toLowerCase() == name);
  bool isBase(String id) => _is(nodes[id], 'BP', 'base point');
  bool isRoute(String id) => _is(nodes[id], 'RTE', 'route');
  bool isMarket(String id) => _is(nodes[id], 'MKT', 'market');

  /// [id] and its ancestors, nearest first.
  List<String> path(String id) {
    final out = <String>[];
    for (var n = nodes[id]; n != null && !out.contains(n['id']); n = n['parentId'] == null ? null : nodes[n['parentId']]) {
      out.add(n['id'] as String);
    }
    return out;
  }

  /// [id] and everything under it, inside the SR's area.
  List<String> under(String id) {
    final out = <String>{};
    final stack = [id];
    while (stack.isNotEmpty) {
      final x = stack.removeLast();
      if (!out.add(x)) continue;
      stack.addAll(children[x] ?? const []);
    }
    return [for (final x in out) if (allowed == null || allowed!.contains(x)) x];
  }

  /// The route [id] is on or under.
  String? routeOf(String id) => path(id).where(isRoute).firstOrNull;
}

/// Route to Market › RTM Sales Analytics (the ERP's RTM Sales Reports, features/rtm/server), with
/// Distributor Stock. Read only. Like the other RTM pages it works in the employee's business unit;
/// an SR sees only the outlets of their own Base Points.
class RtmReportApi {
  RtmReportApi(this.db, {required this.userId, this.now});
  final Database db;
  final String userId;
  final DateTime? now;

  static const analyticsPage = '/rtm/sales-analytics';

  /// Today in Dhaka.
  DateTime get today {
    final l = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 6));
    return DateTime(l.year, l.month, l.day);
  }

  late final _access = SalesAccess(db, userId: userId);
  Query get _q => _access.q;
  _Ctx? _ctx;

  Future<void> _need(String page) async {
    if (!await _access.may(page, 'view')) {
      throw SalesException('You do not have access to ${page == analyticsPage ? 'RTM Sales Analytics' : 'Distributor Stock'}. Ask your administrator for it.');
    }
  }

  Future<_Ctx> _context() async {
    if (_ctx != null) return _ctx!;
    final self = (await _q('''
      SELECT e.id, e.name, e.designation, e."isActive", e."officeId", o."businessUnitId", b.name AS unit, b."disabledModules" AS off
        FROM employees e JOIN offices o ON o.id = e."officeId" JOIN business_units b ON b.id = o."businessUnitId"
       WHERE e."userId" = @user ORDER BY e."isActive" DESC LIMIT 1''', {'user': userId})).firstOrNull;
    final ({String id, String name})? branch = self == null ? _access.active(await _access.units()) : (id: self['businessUnitId'] as String, name: self['unit'] as String);
    if (branch == null) throw SalesException('Your login has no business unit. Ask your administrator to give you one.');
    final off = self?['off'] as List? ?? ((await _q('SELECT "disabledModules" FROM business_units WHERE id = @id::uuid', {'id': branch.id})).firstOrNull?['disabledModules'] as List?) ?? const [];
    if (off.contains('rtm')) throw SalesException('Route to Market is not used in ${branch.name}.');
    final outlets = OutletApi(db, userId: userId, userName: '');
    final scope = self == null
        ? (
            nodes: await _q('''
              SELECT n.id, n.name, n.code, n."parentId", n."officeId", l.code AS "layerCode", l.name AS "layerName"
                FROM sales_territory_nodes n JOIN sales_territory_layers l ON l.id = n."layerId"
               WHERE n."businessUnitId" = @unit AND n."isActive" ORDER BY n.name''', {'unit': branch.id}),
            allowed: null as Set<String>?,
          )
        : await outlets.areaScope(_q, self).then((s) => (nodes: s.nodes, allowed: s.allowed));
    final layers = await _q('SELECT id, name, code, level, "isTerritory" FROM sales_territory_layers WHERE "businessUnitId" = @unit ORDER BY level, name', {'unit': branch.id});
    final levels = await _q('''SELECT n.id, l.level FROM sales_territory_nodes n JOIN sales_territory_layers l ON l.id = n."layerId" WHERE n."businessUnitId" = @unit AND n."isActive"''', {'unit': branch.id});
    final levelOf = {for (final r in levels) r['id'] as String: _i(r['level'])};
    return _ctx = _Ctx(
      unit: branch.id,
      unitName: branch.name,
      self: self,
      nodes: {for (final n in scope.nodes) n['id'] as String: {...n, 'level': levelOf[n['id']] ?? 0}},
      layers: layers,
      allowed: scope.allowed,
    );
  }

  /// The filter choices: offices, Customer Groups, distributors, items, categories, Sales Setup and the sales force.
  Future<RtmReportOptions> options(RtmReportDef def) => SalesAccess.guard(() async {
        await _need(def.page);
        final c = await _context();
        final offices = await _access.officeAccess();
        final p = {'unit': c.unit, 'offices': offices ?? const <String>[]};
        final rows = await _q('''
          SELECT 'office' AS kind, id::text AS id, name, NULL AS extra, NULL AS extra2 FROM offices WHERE "businessUnitId" = @unit ${offices == null ? '' : 'AND id::text = ANY(@offices::text[])'}
          UNION ALL
          SELECT 'distributor', c.id::text, c.code || ' · ' || c.name, c."customerGroupId"::text, c."officeId"::text FROM customers c
           WHERE c."businessUnitId" = @unit AND c."isActive" AND (c."customerType"::text = 'DISTRIBUTOR' OR c."isDistributor")
          UNION ALL
          SELECT 'group', g.id::text, g.name, NULL, NULL FROM customer_groups g
           WHERE g.id IN (SELECT c."customerGroupId" FROM customers c WHERE c."businessUnitId" = @unit AND (c."customerType"::text = 'DISTRIBUTOR' OR c."isDistributor"))
              OR g.id IN (SELECT c."subGroupId" FROM customers c WHERE c."businessUnitId" = @unit AND (c."customerType"::text = 'DISTRIBUTOR' OR c."isDistributor"))
          UNION ALL
          SELECT 'item', i.id::text, i.code || ' · ' || i.name, NULL, NULL FROM items i WHERE i."businessUnitId" = @unit AND i."isActive"
          UNION ALL
          SELECT 'category', k.id::text, k.name, k.level::text, NULL FROM item_categories k WHERE k."businessUnitId" = @unit
          UNION ALL
          SELECT 'force', e.id::text, e.name, e."employeeCode", te."nodeId"::text FROM sales_territory_employees te JOIN employees e ON e.id = te."employeeId"
            JOIN sales_territory_nodes n ON n.id = te."nodeId" AND n."businessUnitId" = @unit AND n."isActive"
           WHERE e."isActive"
          ORDER BY 1, 3''', p);
        List<RtmOption> of(String kind) => [for (final r in rows) if (r['kind'] == kind) (id: r['id'] as String, name: r['name'] as String)];

        // The layers, limited to the way down to an SR's Base Points.
        final visible = c.allowed == null ? null : {for (final id in c.allowed!) ...c.path(id)};
        final byLevel = <int, RtmLayer>{};
        for (final l in c.layers) {
          final level = _i(l['level']);
          final nodes = [
            for (final n in c.nodes.values)
              if ((n['layerCode'] == l['code'] && n['layerName'] == l['name']) && (visible == null || visible.contains(n['id']))) (id: n['id'] as String, name: n['name'] as String, parentId: n['parentId'] as String?),
          ]..sort((a, b) => a.name.compareTo(b.name));
          final was = byLevel[level];
          if (was == null) {
            byLevel[level] = RtmLayer(name: l['name'] as String, level: level, nodes: nodes);
          } else {
            byLevel[level] = RtmLayer(name: was.nodes.length >= nodes.length ? was.name : l['name'] as String, level: level, nodes: [...was.nodes, ...nodes]);
          }
        }

        // The field force (placed on a Base Point, Route or Market) with the routes of their places.
        final force = <String, ({String code, String name, Set<String> nodes})>{};
        for (final r in rows) {
          if (r['kind'] != 'force') continue;
          final node = r['extra2'] as String;
          if (!c.nodes.containsKey(node) || !(c.isBase(node) || c.isRoute(node) || c.isMarket(node))) continue;
          if (c.allowed != null && !c.allowed!.contains(node)) continue;
          (force[r['id'] as String] ??= (code: r['extra'] as String? ?? '', name: r['name'] as String, nodes: <String>{})).nodes.add(node);
        }
        List<RtmOption> routesOf(Set<String> placed) {
          final routes = <String>{};
          for (final id in placed) {
            if (c.isMarket(id) || c.isRoute(id)) {
              if (c.routeOf(id) case final r?) routes.add(r);
            } else {
              routes.addAll(c.under(id).where(c.isRoute));
            }
          }
          return [for (final id in routes) (id: id, name: c.nodes[id]!['name'] as String)]..sort((a, b) => a.name.compareTo(b.name));
        }

        return RtmReportOptions(
          unit: c.unitName,
          offices: of('office'),
          groups: of('group'),
          distributors: [for (final r in rows) if (r['kind'] == 'distributor') (id: r['id'] as String, name: r['name'] as String, groupId: r['extra'] as String?, officeId: r['extra2'] as String?)],
          items: of('item'),
          categories: of('category'),
          layers: [for (final l in byLevel.values.toList()..sort((a, b) => a.level.compareTo(b.level))) if (l.nodes.isNotEmpty) l],
          salesForce: [for (final e in force.entries) RtmSalesForce(id: e.key, code: e.value.code, name: e.value.name, routes: routesOf(e.value.nodes))]..sort((a, b) => a.name.compareTo(b.name)),
          limited: c.allowed != null,
        );
      });

  /// Runs [def] with [query].
  Future<ReportResult> run(RtmReportDef def, RtmReportQuery query) => SalesAccess.guard(() async {
        await _need(def.page);
        final c = await _context();
        for (final f in def.required) {
          final missing = switch (f) {
            RtmFilter.from => query.from == null,
            RtmFilter.to => query.to == null,
            RtmFilter.date => query.date == null,
            RtmFilter.month => query.year == null || query.month == null,
            RtmFilter.userRoute => query.srId == null || query.routeId == null,
            RtmFilter.area => query.nodeId == null,
            _ => false,
          };
          if (missing) {
            throw SalesException(switch (f) {
              RtmFilter.from => 'Pick the From Date.',
              RtmFilter.to => 'Pick the To Date.',
              RtmFilter.date => 'Pick the date.',
              RtmFilter.month => 'Pick the year and month.',
              RtmFilter.userRoute => 'Pick the User Wise Route.',
              _ => 'Pick the market.',
            });
          }
        }
        if (query.from != null && query.to != null) {
          if (query.to!.isBefore(query.from!)) throw SalesException('To Date must be on or after From Date.');
          if (query.to!.difference(query.from!).inDays > 366) throw SalesException('Pick at most one year.');
        }
        final nodeId = query.nodeId;
        if (nodeId != null && (!c.nodes.containsKey(nodeId) || (c.allowed != null && !c.path(nodeId).any(c.allowed!.contains)))) {
          throw SalesException('Unknown area: pick it again.');
        }
        final r = _Run(this, c, def, query);
        return switch (def.key) {
          'DISTRIBUTOR' || 'OUTLET' || 'SR' => r.salesBy(),
          'ITEM' => r.itemSales(),
          'DISTRIBUTOR_STOCK' => r.distributorStock(),
          'GEO' => r.geoAchievement(),
          'DATE_WISE' => r.dateWise(),
          'DELIVERY_REPORT' => r.deliveryReport(),
          'RTM_SUMMARY' => r.summary(),
          'ITEM_CATEGORY_SALES' => r.itemCategorySales(),
          'ITEM_ORDER_DELIVERY' => r.itemOrderDelivery(),
          'ITEM_ORDER_STATUS' => r.itemOrderStatus(),
          'CHANNEL_ORDER_DELIVERY' => r.channelOrderDelivery(),
          'PRIMARY_SECONDARY' => r.primarySecondary(),
          'DIVISION_WISE' => r.divisionWise(),
          'RANKING' => r.ranking(),
          'EMPLOYEE_TARGET' || 'DISTRIBUTOR_TARGET' => r.targetAchievement(),
          'ITEM_TARGET' => r.itemTarget(),
          'ROUTE_TARGET' => r.routeTarget(),
          'ROUTE_COLLECTION' => r.routeCollection(),
          'GEO_SALES' => r.geoSales(),
          'SR_PERFORMANCE' => r.srDaily(),
          'SR_MONTHLY' => r.srMonthly(),
          _ => throw SalesException('${def.label} opens on its own page.'),
        };
      });
}

/// One run of a report: the filters as SQL.
class _Run {
  _Run(this.api, this.c, this.def, this.f);
  final RtmReportApi api;
  final _Ctx c;
  final RtmReportDef def;
  final RtmReportQuery f;

  Query get q => api._q;
  DateTime get today => api.today;

  /// The picked node and everything under it; with nothing picked, an SR's own area (null: all).
  late final List<String>? under = f.nodeId != null ? c.under(f.nodeId!) : c.allowed?.toList();

  /// The SR's own area, whatever is picked (null: not limited).
  List<String>? get scope => c.allowed?.toList();

  late final DateTime from = f.from ?? (f.year != null ? DateTime(f.year!, f.month!) : today);
  late final DateTime to = f.to ?? (f.year != null ? DateTime(f.year!, f.month! + 1, 0) : today);

  late final Map<String, Object?> p = {
    'unit': c.unit,
    'office': f.officeId,
    'group': f.customerGroupId,
    'dist': f.distributorId,
    'item': f.itemId,
    'under': under ?? const <String>[],
    'scope': scope ?? const <String>[],
    'from': _day(from),
    'to': _day(to),
    'today': _day(today),
    'months': _months(from, to),
  };

  bool get hasOffice => f.officeId != null && def.filters.contains(RtmFilter.office);
  bool get hasGroup => f.customerGroupId != null && def.filters.contains(RtmFilter.customerGroup);
  bool get hasDist => f.distributorId != null && def.filters.contains(RtmFilter.distributor);
  bool get hasItem => f.itemId != null && def.filters.contains(RtmFilter.item);

  /// A document [a] (delivery, return, collection, order, No Order) of the unit, office,
  /// Customer Group, distributor and area.
  String docs(String a, {bool office = true, bool party = true, bool area = true}) => [
        '$a."businessUnitId" = @unit',
        if (office && hasOffice) '$a."distributorId" IN (SELECT id FROM customers WHERE "officeId"::text = @office)',
        if (party && hasGroup) '$a."distributorId" IN (SELECT id FROM customers WHERE "customerGroupId"::text = @group OR "subGroupId"::text = @group)',
        if (party && hasDist) '$a."distributorId"::text = @dist',
        if (area && under != null) '$a."outletId" IN (SELECT x."outletId" FROM rtm_outlet_areas x WHERE x."nodeId"::text = ANY(@under::text[]))',
      ].join(' AND ');

  /// An outlet [a] of the area.
  String outletIn(String a) => under == null ? 'TRUE' : '$a.id IN (SELECT x."outletId" FROM rtm_outlet_areas x WHERE x."nodeId"::text = ANY(@under::text[]))';

  String live(String a) => '$a.status::text <> \'CANCELLED\'';
  String posted(String a) => '$a.status::text = \'COMPLETED\'';
  String between(String a, String col) => '$a."$col" BETWEEN @from::date AND @to::date';

  /// A delivery line's value after the delivery's discounts, spread by value.
  static const netLine = 'CASE WHEN d.subtotal > 0 THEN l.amount * d.total / d.subtotal ELSE l.amount END';

  /// The office's distributors serving the area: their Base Point there, or an outlet there.
  String distributors({bool territory = false, bool party = true}) => '''
      SELECT c.id FROM customers c WHERE c."businessUnitId" = @unit AND (c."customerType"::text = 'DISTRIBUTOR' OR c."isDistributor")
      ${hasOffice ? 'AND c."officeId"::text = @office' : ''}
      ${party && hasDist ? 'AND c.id::text = @dist' : ''}
      ${party && hasGroup ? 'AND (c."customerGroupId"::text = @group OR c."subGroupId"::text = @group)' : ''}
      ${under == null ? '' : '''AND (c."basePointId"::text = ANY(@under::text[])
           ${territory ? 'OR c."territoryId" IN (SELECT n."salesAreaId" FROM sales_territory_nodes n WHERE n.id::text = ANY(@under::text[]) AND n."salesAreaId" IS NOT NULL)' : ''}
           OR c.id IN (SELECT o."distributorId" FROM rtm_outlets o JOIN rtm_outlet_areas x ON x."outletId" = o.id WHERE x."nodeId"::text = ANY(@under::text[])))'''}''';

  /// Working days From – To (RTM Calendar Setup's off days left out) and those up to today.
  Future<({int twd, int dwd})> workingDays([DateTime? start, DateTime? end]) async {
    final s = start ?? from, e = end ?? to;
    final off = {
      for (final r in await q('SELECT day FROM rtm_calendar_days WHERE "businessUnitId" = @unit AND "isOffDay" AND day BETWEEN @s::date AND @e::date', {'unit': c.unit, 's': _day(s), 'e': _day(e)}))
        _date(r['day'] as DateTime),
    };
    final working = [for (final d in _days(s, e)) if (!off.contains(d)) d];
    return (twd: working.length, dwd: working.where((d) => !d.isAfter(today)).length);
  }

  /// TP (Standard Price Setup) of every priced item on [day].
  String tp(String day) => '''SELECT DISTINCT ON (sp."itemId") sp."itemId", sp."tradingPrice"::float8 AS tp FROM standard_prices sp
       WHERE sp."businessUnitId" = @unit AND sp."effectiveFrom" <= $day ORDER BY sp."itemId", sp."effectiveFrom" DESC''';

  /// The field force: active employees placed on a Base Point, Route or Market; with a node
  /// picked, those placed on it.
  Future<List<({String id, String code, String name, String? designation, Set<String> nodes})>> fieldForce() async {
    final rows = await q('''
      SELECT e.id::text AS id, e."employeeCode" AS code, e.name, e.designation, te."nodeId"::text AS node
        FROM sales_territory_employees te JOIN employees e ON e.id = te."employeeId"
        JOIN sales_territory_nodes n ON n.id = te."nodeId" AND n."businessUnitId" = @unit AND n."isActive"
       WHERE e."isActive" ${hasOffice ? 'AND e."officeId"::text = @office' : ''}''', p);
    final out = <String, ({String id, String code, String name, String? designation, Set<String> nodes})>{};
    for (final r in rows) {
      final node = r['node'] as String;
      if (!(c.isBase(node) || c.isRoute(node) || c.isMarket(node))) continue;
      if (c.allowed != null && !c.allowed!.contains(node)) continue;
      (out[r['id'] as String] ??= (id: r['id'] as String, code: r['code'] as String? ?? '', name: r['name'] as String, designation: r['designation'] as String?, nodes: <String>{})).nodes.add(node);
    }
    return [for (final e in out.values) if (f.nodeId == null || e.nodes.contains(f.nodeId)) e]..sort((a, b) => a.name.compareTo(b.name));
  }

  /// The Sales Setup layers from the top down to the Route layer, for GEO columns.
  List<({String name, int level})> geoLayers() {
    final routeLevel = c.nodes.values.where((n) => c.isRoute(n['id'] as String)).map((n) => _i(n['level'])).fold<int?>(null, (m, l) => m == null ? l : math.min(m, l));
    final byLevel = <int, String>{};
    for (final l in c.layers) {
      final level = _i(l['level']);
      if (routeLevel != null && level > routeLevel) continue;
      if (c.nodes.values.any((n) => _i(n['level']) == level && n['layerName'] == l['name'])) byLevel[level] = l['name'] as String;
    }
    return [for (final e in byLevel.entries.toList()..sort((a, b) => a.key.compareTo(b.key))) (name: e.value, level: e.key)];
  }

  /// The GEO columns of a node: its places, top first.
  Map<String, Object?> geo(String id, List<({String name, int level})> layers) {
    final out = <String, Object?>{for (final l in layers) 'geo${l.level}': null};
    for (final x in c.path(id)) {
      final level = _i(c.nodes[x]?['level']);
      if (out.containsKey('geo$level')) out['geo$level'] = c.nodes[x]!['name'];
    }
    return out;
  }

  List<ReportColumn> geoColumns(List<({String name, int level})> layers) => [for (final l in layers) ReportColumn('geo${l.level}', l.name)];

  String get title => def.label;
  ReportResult result(List<ReportColumn> columns, List<ReportRow> rows, {String? note}) => ReportResult(title: title, columns: columns, rows: rows, note: note ?? def.about);
}
