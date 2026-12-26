import '../core/database.dart';
import '../sales/sales_access.dart';
import 'outlet_api.dart';

double _r2(num v) => (v * 100).round() / 100;
double _money(Object? v) => _r2((v as num?)?.toDouble() ?? 0);
double _num(Object? v) => (v as num?)?.toDouble() ?? 0;
int _int(Object? v) => (v as num?)?.toInt() ?? 0;
String _day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// [part] of [whole] in %, with 2 decimals; 0 when there is no whole.
double ratio(num part, num whole) => whole > 0 ? _r2(part / whole * 100) : 0;

/// A name with an amount (and a quantity for items), for the top lists.
typedef RtmTop = ({String name, double value, double qty});

/// An outlet of today's list: where it is, its phone, and today's order (number and value) or
/// No Order reason.
typedef RtmOutlet = ({String id, String name, String? code, String? phone, String? place, double value, String? note});

/// Target against net sales for the month of the period's end.
class RtmTarget {
  const RtmTarget({
    required this.month,
    required this.target,
    required this.achieved,
    required this.workingDays,
    required this.daysGone,
    required this.personal,
    this.qty = 0,
    this.offToday = false,
  });
  final String month;
  final double target, achieved;

  /// Net quantity sold in the month.
  final double qty;

  /// Working days of the month (RTM Calendar Setup's off days left out), and those up to today.
  final int workingDays, daysGone;

  /// True: the login's own target; false: every employee target of the unit.
  final bool personal;

  /// Today is an off day in RTM Calendar Setup.
  final bool offToday;

  double? get percent => target > 0 ? _r2(achieved / target * 100) : null;

  /// What is still to sell per working day left (the ERP's RADT); 0 once met or with no day left.
  double get perDayLeft => workingDays > daysGone && target > achieved ? _r2((target - achieved) / (workingDays - daysGone)) : 0;

  /// The month's working days gone, in %.
  double get timePass => ratio(daysGone, workingDays);

  /// Target ADS: the target per working day.
  double get targetAds => workingDays > 0 ? _r2(target / workingDays) : 0;

  /// Current ADS: net sales per working day gone.
  double get currentAds => daysGone > 0 ? _r2(achieved / daysGone) : 0;

  /// Today's share of the target: nothing on an off day.
  double get todayTarget => offToday ? 0 : targetAds;
}

/// A category of today's orders against its share of the month's item targets.
class RtmCategory {
  const RtmCategory({required this.name, required this.value, required this.qty, required this.dayTarget, required this.items});
  final String name;
  final double value, qty;

  /// The category's item targets of the month per working day; 0 when none is set.
  final double dayTarget;
  final List<RtmTop> items;

  double? get percent => dayTarget > 0 ? _r2(value / dayTarget * 100) : null;

  /// Behind today's share of its target.
  bool get below => dayTarget > 0 && value < dayTarget;
}

/// Today on the outlets of today's route, or of the whole area without one.
class RtmToday {
  const RtmToday({
    required this.outlets,
    required this.ordered,
    required this.noOrder,
    required this.visited,
    required this.orderValue,
    this.categories = const [],
    this.lists = const {},
  });
  final int outlets, ordered, noOrder, visited;
  final double orderValue;
  final List<RtmCategory> categories;

  /// The outlets behind each count: visited, ordered, noOrder, pending.
  final Map<String, List<RtmOutlet>> lists;

  /// Outlets with neither an order nor a No Order yet.
  int get pending => (outlets - ordered - noOrder).clamp(0, outlets);
}

/// The month to date: primary (Lifting) and secondary (IMS) sales, and the outlet calls.
class RtmMonth {
  const RtmMonth({
    this.liftingOrder = 0,
    this.liftingMtd = 0,
    this.imsTarget = 0,
    this.imsOrder = 0,
    this.imsMtd = 0,
    this.scheduled = 0,
    this.visited = 0,
    this.productive = 0,
    this.orders = 0,
    this.lines = 0,
    this.ordering = 0,
  });

  /// Lifting: approved Sales Orders and submitted Sales Deliveries to the area's distributors.
  /// Its target is 0: the ERP keeps none yet (Target Setup's distributor targets are IMS ones).
  final double liftingOrder, liftingMtd;
  double get liftingTarget => 0;

  /// IMS: distributor targets, retail orders, and deliveries to outlets less posted returns.
  final double imsTarget, imsOrder, imsMtd;

  /// Outlet calls: on the SR Calendar's routes (scheduled), visited (an order, a No Order or a
  /// visit; one per outlet a day) and productive (with an order).
  final int scheduled, visited, productive;

  /// Orders, their paid lines, and the outlets that ordered.
  final int orders, lines, ordering;

  double get productivity => ratio(productive, scheduled);

  /// Lines per call: paid order lines per order.
  double get lpc => orders > 0 ? _r2(lines / orders) : 0;

  /// Productive calls per visited call in %; null without a visit (never 100% of nothing).
  double? get strikeRate => visited > 0 ? ratio(productive, visited) : null;

  /// Calls with no order.
  int get nonBill => (visited - productive).clamp(0, visited);
}

/// A day of this week's route (Saturday to Friday).
typedef RtmRouteDay = ({DateTime day, String? route, String? type});

class RtmDashboard {
  const RtmDashboard({
    required this.unit,
    required this.from,
    required this.to,
    required this.employee,
    required this.limited,
    required this.route,
    required this.orders,
    required this.orderValue,
    required this.sales,
    required this.collection,
    required this.returns,
    required this.outstanding,
    required this.activeOutlets,
    required this.orderingOutlets,
    required this.visits,
    required this.target,
    required this.today,
    required this.distributors,
    required this.channels,
    required this.items,
    required this.daily,
    this.month = const RtmMonth(),
    this.week = const [],
    this.territory = 'All Territories',
  });
  final String unit;
  final DateTime from, to;

  /// The signed-in employee's name; null for a login without one.
  final String? employee;

  /// True when the login sees only its own Base Points (an SR), as the ERP's srAreaScope.
  final bool limited;

  /// Today's route from the SR Calendar or the Tour Plan; null when none is set.
  final String? route;

  /// The Base Points an SR works on, or "All Territories".
  final String territory;

  final int orders, activeOutlets, orderingOutlets, visits;
  final double orderValue, sales, collection, returns, outstanding;
  final RtmTarget target;
  final RtmToday today;
  final RtmMonth month;
  final List<RtmRouteDay> week;
  final List<RtmTop> distributors, channels, items;
  final List<({DateTime day, double sales, double collection})> daily;

  /// Outlets that ordered, of the active ones, in %.
  int get coverage => activeOutlets > 0 ? (orderingOutlets / activeOutlets * 100).round() : 0;

  /// Orders per visit in %; null without a visit (never 100% for nothing).
  int? get strikeRate => visits > 0 ? (orders / visits * 100).round() : null;

  /// Numeric distribution: active outlets that ordered this month, in %.
  double get numericDistribution => ratio(month.ordering, activeOutlets);
}

/// Route to Market › RTM Dashboard, ported from the ERP's rtmDashboard (reports.service.ts):
/// orders, sales (what was delivered), collection, posted returns, what outlets owe, coverage and
/// strike rate for a period, with the top distributors, channels and items and the daily trend.
/// An SR sees only the outlets of their Base Points, as everywhere in RTM; with it come today's
/// route and visits, the month's target against net sales (Target VS Achievement), Lifting and IMS
/// (Primary Vs Secondary) and the calls (SR Performance).
class RtmDashboardApi {
  RtmDashboardApi(this.db, {required this.userId, this.now});
  final Database db;
  final String userId;
  final DateTime? now;

  static const page = '/rtm/dashboard';

  /// Today in Dhaka.
  DateTime get today {
    final l = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 6));
    return DateTime(l.year, l.month, l.day);
  }

  late final _access = SalesAccess(db, userId: userId);

  Future<RtmDashboard> load({required DateTime from, required DateTime to}) => SalesAccess.guard(() async {
        if (to.isBefore(from)) throw SalesException('Choose a valid date range.');
        if (!await _access.may(page, 'view')) throw SalesException('You do not have access to the RTM Dashboard. Ask your administrator for it.');
        final q = _access.q;
        final day = today;

        // The employee with today's route (SR Calendar, else Tour Plan). Like the other RTM pages,
        // the dashboard is for the employee's business unit; a login without one gets its branch.
        final self = (await q('''
          SELECT e.id, e.name, e.designation, e."isActive", e."officeId", o."businessUnitId", b.name AS unit, b."disabledModules" AS off,
                 (SELECT n.id || '|' || n.name FROM (
                    SELECT c."routeNodeId" AS node, 1 AS rank FROM rtm_sr_calendar_days c WHERE c."employeeId" = e.id AND c.day = @day::date AND c."routeNodeId" IS NOT NULL
                    UNION ALL
                    SELECT t."pointNodeId", 2 FROM rtm_tour_plans t WHERE t."employeeId" = e.id AND t."planDate" = @day::date AND t."pointNodeId" IS NOT NULL AND t.status::text <> 'CANCELLED') r
                    JOIN sales_territory_nodes n ON n.id = r.node ORDER BY r.rank LIMIT 1) AS route
            FROM employees e JOIN offices o ON o.id = e."officeId" JOIN business_units b ON b.id = o."businessUnitId"
           WHERE e."userId" = @user ORDER BY e."isActive" DESC LIMIT 1''', {'user': userId, 'day': _day(day)})).firstOrNull;
        final ({String id, String name})? branch = self == null ? _access.active(await _access.units()) : (id: self['businessUnitId'] as String, name: self['unit'] as String);
        if (branch == null) throw SalesException('Your login has no business unit. Ask your administrator to give you one.');
        final unit = branch.id;
        final off = self?['off'] as List? ?? ((await q('SELECT "disabledModules" FROM business_units WHERE id = @id::uuid', {'id': unit})).firstOrNull?['disabledModules'] as List?) ?? const [];
        if (off.contains('rtm')) throw SalesException('Route to Market is not used in ${branch.name}.');

        final area = self == null ? null : await OutletApi(db, userId: userId, userName: '').areaScope(q, self);
        final allowed = area?.allowed;
        final limited = allowed != null;
        final route = (self?['route'] as String?)?.split('|');
        final routeNodes = <String>[];
        if (route != null && area != null) {
          final children = <String, List<String>>{};
          for (final n in area.nodes) {
            if (n['parentId'] != null) (children[n['parentId'] as String] ??= []).add(n['id'] as String);
          }
          final stack = [route.first];
          while (stack.isNotEmpty) {
            final id = stack.removeLast();
            if (routeNodes.contains(id)) continue;
            routeNodes.add(id);
            stack.addAll(children[id] ?? const []);
          }
        }
        final territory = limited ? ([for (final n in area!.nodes) if (area.bases.contains(n['id'])) n['name'] as String]..sort()).join(', ') : 'All Territories';

        // A document's outlet is in the area (always true when not limited).
        String inAreaOf(String outlet) => '(NOT @limited OR $outlet IN (SELECT x."outletId" FROM rtm_outlet_areas x WHERE x."nodeId"::text = ANY(@nodes::text[])))';
        String inArea(String a) => inAreaOf('$a."outletId"');
        String period(String a, String date, {bool posted = false, bool month = false}) =>
            '$a."businessUnitId" = @unit AND $a.status::text ${posted ? "= 'COMPLETED'" : "<> 'CANCELLED'"} AND $a."$date" BETWEEN ${month ? '@first::date AND @last::date' : '@from::date AND @to::date'} AND ${inArea(a)}';
        const dhaka = "AT TIME ZONE 'Asia/Dhaka')::date";
        // The area's distributors: those of its outlets for an SR, else every distributor of the unit.
        final distributors = '''SELECT c.id FROM customers c WHERE c."businessUnitId" = @unit AND (c."customerType"::text = 'DISTRIBUTOR' OR c."isDistributor")
            AND (NOT @limited OR c.id IN (SELECT o."distributorId" FROM rtm_outlets o WHERE o."distributorId" IS NOT NULL AND ${inAreaOf('o.id')}))''';
        final month = '${to.year}-${to.month.toString().padLeft(2, '0')}';
        final first = DateTime(to.year, to.month), last = DateTime(to.year, to.month + 1, 0);
        final weekStart = DateTime(day.year, day.month, day.day - (day.weekday - DateTime.saturday) % 7);
        // An SR's own figures; a manager (TSM, DSM …) sees those of the area under them.
        final personal = limited && self != null && OutletApi.isSrDesignation(self['designation'] as String?);
        // A manager's targets: those of the people placed in their area.
        String teamTarget([String who = '"employeeId"']) => '(NOT @limited OR @personal OR $who IN (SELECT te."employeeId" FROM sales_territory_employees te WHERE te."nodeId"::text = ANY(@nodes::text[])))';
        final p = <String, Object?>{
          'unit': unit,
          'limited': limited,
          'nodes': allowed?.toList() ?? const <String>[],
          'from': _day(from),
          'to': _day(to),
          'day': _day(day),
          'route': routeNodes,
          'month': month,
          'first': _day(first),
          'last': _day(last),
          'personal': personal,
          'me': self?['id'] ?? '',
          'ws': _day(weekStart),
          'we': _day(DateTime(weekStart.year, weekStart.month, weekStart.day + 6)),
        };

        final outlets = await q('''
          -- outlets
          SELECT o.id, o.name, o.code, o.phone, o.address,
                 (SELECT n.name FROM rtm_outlet_areas a JOIN sales_territory_nodes n ON n.id = a."nodeId" WHERE a."outletId" = o.id ORDER BY a."lineNo" LIMIT 1) AS place,
                 EXISTS (SELECT 1 FROM rtm_outlet_areas a WHERE a."outletId" = o.id AND a."nodeId"::text = ANY(@route::text[])) AS "onRoute"
            FROM rtm_outlets o WHERE o."businessUnitId" = @unit AND o."isActive" AND ${inAreaOf('o.id')} ORDER BY o.name''', p);

        // The period's figures, what outlets owe, and the month's target, net sales, off days, Lifting and IMS.
        final k = (await q('''
          -- figures
          SELECT (SELECT count(*)::int FROM rtm_orders d WHERE ${period('d', 'orderDate')}) AS orders,
                 (SELECT coalesce(sum(d.total), 0)::float8 FROM rtm_orders d WHERE ${period('d', 'orderDate')}) AS "orderValue",
                 (SELECT count(DISTINCT d."outletId")::int FROM rtm_orders d WHERE ${period('d', 'orderDate')}) AS "orderingOutlets",
                 (SELECT coalesce(sum(d.total), 0)::float8 FROM rtm_deliveries d WHERE ${period('d', 'deliveryDate')}) AS sales,
                 (SELECT coalesce(sum(d.amount), 0)::float8 FROM rtm_collections d WHERE ${period('d', 'collectionDate')}) AS collection,
                 (SELECT coalesce(sum(d.total), 0)::float8 FROM rtm_returns d WHERE ${period('d', 'returnDate', posted: true)}) AS returns,
                 (SELECT count(*)::int FROM rtm_visits d WHERE d."businessUnitId" = @unit AND d.kind::text = 'VISIT' AND (d."visitedAt" $dhaka BETWEEN @from::date AND @to::date AND ${inArea('d')}) AS visits,
                 (SELECT coalesce(sum(GREATEST(b.due, 0)), 0)::float8 FROM (
                    SELECT coalesce((SELECT sum(total) FROM rtm_deliveries WHERE "outletId" = o.id AND status::text <> 'CANCELLED'), 0)
                         - coalesce((SELECT sum(amount) FROM rtm_collections WHERE "outletId" = o.id AND status::text <> 'CANCELLED'), 0)
                         - coalesce((SELECT sum(total) FROM rtm_returns WHERE "outletId" = o.id AND status::text = 'COMPLETED'), 0) AS due
                      FROM rtm_outlets o WHERE o."businessUnitId" = @unit AND o."isActive" AND ${inAreaOf('o.id')}) b) AS outstanding,
                 (SELECT coalesce(sum("targetValue"), 0)::float8 FROM rtm_targets WHERE "businessUnitId" = @unit AND month = @month AND "routeNodeId" IS NULL AND "itemId" IS NULL AND "distributorId" IS NULL
                     AND "employeeId" IS NOT NULL AND (NOT @personal OR "employeeId"::text = @me) AND ${teamTarget()}) AS target,
                 (SELECT coalesce(sum(d.total), 0)::float8 FROM rtm_deliveries d WHERE d."businessUnitId" = @unit AND d.status::text <> 'CANCELLED' AND d."deliveryDate" BETWEEN @first::date AND @last::date
                     AND (CASE WHEN @personal THEN d."srId"::text = @me ELSE ${inArea('d')} END))
               - (SELECT coalesce(sum(r.total), 0)::float8 FROM rtm_returns r LEFT JOIN rtm_deliveries d ON d.id = r."deliveryId" WHERE r."businessUnitId" = @unit AND r.status::text = 'COMPLETED' AND r."returnDate" BETWEEN @first::date AND @last::date
                     AND (CASE WHEN @personal THEN d."srId"::text = @me ELSE ${inArea('r')} END)) AS achieved,
                 (SELECT coalesce(sum(l.qty), 0)::float8 FROM rtm_deliveries d JOIN rtm_delivery_lines l ON l."deliveryId" = d.id WHERE d."businessUnitId" = @unit AND d.status::text <> 'CANCELLED' AND d."deliveryDate" BETWEEN @first::date AND @last::date
                     AND (CASE WHEN @personal THEN d."srId"::text = @me ELSE ${inArea('d')} END)) AS qty,
                 (SELECT count(*)::int FROM rtm_calendar_days WHERE "businessUnitId" = @unit AND "isOffDay" AND day BETWEEN @first::date AND @last::date) AS off,
                 (SELECT count(*)::int FROM rtm_calendar_days WHERE "businessUnitId" = @unit AND "isOffDay" AND day BETWEEN @first::date AND @day::date) AS "offGone",
                 EXISTS (SELECT 1 FROM rtm_calendar_days WHERE "businessUnitId" = @unit AND "isOffDay" AND day = @day::date) AS "offToday",
                 (SELECT coalesce(sum(s."salesTotal"), 0)::float8 FROM sales_orders s WHERE s."businessUnitId" = @unit AND s.status::text IN ('APPROVED', 'COMPLETED')
                     AND s."orderDate" BETWEEN @first::date AND @last::date AND s."customerId" IN ($distributors)) AS "liftingOrder",
                 (SELECT coalesce(sum(s."totalAmount"), 0)::float8 FROM sales_deliveries s WHERE s."businessUnitId" = @unit AND s.status::text = 'SUBMITTED' AND s."deletedAt" IS NULL
                     AND s."deliveryDate" BETWEEN @first::date AND @last::date AND s."customerId" IN ($distributors)) AS "liftingMtd",
                 (SELECT coalesce(sum("targetValue"), 0)::float8 FROM rtm_targets WHERE "businessUnitId" = @unit AND month = @month AND "employeeId" IS NULL AND "routeNodeId" IS NULL AND "itemId" IS NULL
                     AND "distributorId" IN ($distributors)) AS "imsTarget",
                 (SELECT coalesce(sum(d.total), 0)::float8 FROM rtm_orders d WHERE ${period('d', 'orderDate', month: true)}) AS "imsOrder",
                 (SELECT coalesce(sum(d.total), 0)::float8 FROM rtm_deliveries d WHERE ${period('d', 'deliveryDate', month: true)})
               - (SELECT coalesce(sum(d.total), 0)::float8 FROM rtm_returns d WHERE ${period('d', 'returnDate', posted: true, month: true)}) AS "imsMtd"''', p)).single;

        // The month's outlet calls, and those scheduled on the SR Calendar's routes up to today.
        final c = (await q('''
          -- calls
          WITH RECURSIVE calls AS (
            SELECT d."orderDate" AS day, d."outletId" AS outlet, 'order' AS kind, d.id AS doc FROM rtm_orders d WHERE ${period('d', 'orderDate', month: true)}
            UNION ALL
            SELECT d."orderDate", d."outletId", 'noOrder', NULL FROM rtm_no_orders d WHERE d."businessUnitId" = @unit AND d."orderDate" BETWEEN @first::date AND @last::date AND ${inArea('d')}
            UNION ALL
            SELECT (d."visitedAt" $dhaka, d."outletId", 'visit', NULL FROM rtm_visits d WHERE d."businessUnitId" = @unit AND d.kind::text = 'VISIT' AND d."outletId" IS NOT NULL
               AND (d."visitedAt" $dhaka BETWEEN @first::date AND @last::date AND ${inArea('d')}
          ), days AS (
            SELECT c.id, c."routeNodeId" AS node FROM rtm_sr_calendar_days c WHERE c."businessUnitId" = @unit AND c."routeNodeId" IS NOT NULL AND c."dayType"::text = 'WORKING'
               AND c.day BETWEEN @first::date AND LEAST(@day::date, @last::date) AND (NOT @personal OR c."employeeId"::text = @me) AND (NOT @limited OR c."routeNodeId"::text = ANY(@nodes::text[]))
          ), tree AS (
            SELECT id, node FROM days
            UNION
            SELECT t.id, n.id FROM tree t JOIN sales_territory_nodes n ON n."parentId" = t.node
          )
          SELECT (SELECT count(DISTINCT day::text || outlet::text) FROM calls)::int AS visited,
                 (SELECT count(DISTINCT day::text || outlet::text) FROM calls WHERE kind = 'order')::int AS productive,
                 (SELECT count(*) FROM calls WHERE kind = 'order')::int AS orders,
                 (SELECT count(DISTINCT outlet) FROM calls WHERE kind = 'order')::int AS ordering,
                 (SELECT count(*) FROM rtm_order_lines l WHERE NOT l."isFree" AND l."orderId" IN (SELECT doc FROM calls WHERE kind = 'order'))::int AS lines,
                 (SELECT count(DISTINCT t.id::text || a."outletId"::text) FROM tree t JOIN rtm_outlet_areas a ON a."nodeId" = t.node
                    JOIN rtm_outlets o ON o.id = a."outletId" AND o."isActive" AND o."approvalStatus"::text = 'APPROVED')::int AS scheduled''', p)).single;

        // Today: orders, No Orders, visits and order lines per outlet, the month's item targets by
        // category, and this week's route.
        final todayRows = await q('''
          -- today
          SELECT d."outletId"::text AS outlet, 'order' AS kind, d.total::float8 AS value, d.number AS name, NULL::text AS cat, 0::float8 AS qty, NULL::date AS day
            FROM rtm_orders d WHERE d."businessUnitId" = @unit AND d."orderDate" = @day::date AND d.status::text <> 'CANCELLED'
          UNION ALL
          SELECT d."outletId"::text, 'noOrder', 0, nullif(concat_ws(': ', nullif(d.reason, ''), nullif(d.note, '')), ''), NULL, 0, NULL FROM rtm_no_orders d WHERE d."businessUnitId" = @unit AND d."orderDate" = @day::date
          UNION ALL
          SELECT d."outletId"::text, 'visit', 0, NULL, NULL, 0, NULL FROM rtm_visits d WHERE d."businessUnitId" = @unit AND d.kind::text = 'VISIT' AND (d."visitedAt" $dhaka = @day::date
          UNION ALL
          SELECT d."outletId"::text, 'line', sum(l.amount)::float8, i.name, coalesce(ic.name, 'No category'), sum(l.qty)::float8, NULL
            FROM rtm_orders d JOIN rtm_order_lines l ON l."orderId" = d.id JOIN items i ON i.id = l."itemId" LEFT JOIN item_categories ic ON ic.id = i."categoryId"
           WHERE d."businessUnitId" = @unit AND d."orderDate" = @day::date AND d.status::text <> 'CANCELLED' AND NOT l."isFree"
           GROUP BY d."outletId", i.id, i.name, ic.name
          UNION ALL
          SELECT NULL, 'catTarget', sum(t."targetValue")::float8, NULL, coalesce(ic.name, 'No category'), 0, NULL
            FROM rtm_targets t JOIN items i ON i.id = t."itemId" LEFT JOIN item_categories ic ON ic.id = i."categoryId"
           WHERE t."businessUnitId" = @unit AND t.month = @month AND t."targetValue" IS NOT NULL AND (NOT @personal OR t."employeeId"::text = @me) AND ${teamTarget('t."employeeId"')}
           GROUP BY ic.name
          UNION ALL
          SELECT NULL, 'week', 1, n.name, c."dayType"::text, 0, c.day FROM rtm_sr_calendar_days c LEFT JOIN sales_territory_nodes n ON n.id = c."routeNodeId"
           WHERE c."employeeId"::text = @me AND c.day BETWEEN @ws::date AND @we::date
          UNION ALL
          SELECT NULL, 'week', 2, n.name, 'WORKING', 0, t."planDate" FROM rtm_tour_plans t JOIN sales_territory_nodes n ON n.id = t."pointNodeId"
           WHERE t."employeeId"::text = @me AND t."planDate" BETWEEN @ws::date AND @we::date AND t.status::text <> 'CANCELLED' ''', p);

        // The top lists and the daily trend of the period's deliveries and collections.
        String top(String kind, String select, String join, String group) => '''
          (SELECT '$kind' AS kind, $select FROM rtm_deliveries d $join WHERE ${period('d', 'deliveryDate')} GROUP BY $group ORDER BY 3 DESC LIMIT 10)''';
        final lists = await q('''
          -- lists
          ${top('distributor', 'c.name, sum(d.total)::float8 AS value, 0::float8 AS qty, NULL::date AS day', 'JOIN customers c ON c.id = d."distributorId"', 'c.id, c.name')}
          UNION ALL
          ${top('channel', "coalesce(ch.name, 'No channel'), sum(d.total)::float8, 0::float8, NULL::date", 'JOIN rtm_outlets o ON o.id = d."outletId" LEFT JOIN rtm_channels ch ON ch.id = o."channelId"', '2')}
          UNION ALL
          ${top('item', 'i.name, sum(l.amount)::float8, sum(l.qty)::float8, NULL::date', 'JOIN rtm_delivery_lines l ON l."deliveryId" = d.id JOIN items i ON i.id = l."itemId"', 'i.id, i.name')}
          UNION ALL
          (SELECT 'sales', NULL, sum(d.total)::float8, 0::float8, d."deliveryDate" FROM rtm_deliveries d WHERE ${period('d', 'deliveryDate')} GROUP BY d."deliveryDate")
          UNION ALL
          (SELECT 'collection', NULL, sum(d.amount)::float8, 0::float8, d."collectionDate" FROM rtm_collections d WHERE ${period('d', 'collectionDate')} GROUP BY d."collectionDate")''', p);

        // Today, on the route's outlets when there is a route.
        final byOutlet = {for (final o in outlets) o['id'] as String: o};
        final orderOf = <String, ({String? number, double value})>{};
        final reasonOf = <String, String?>{};
        final base = {for (final o in outlets) if (routeNodes.isEmpty || o['onRoute'] == true) o['id'] as String};
        final ordered = <String>{}, noOrder = <String>{}, visited = <String>{};
        final byCategory = <String, Map<String, ({double value, double qty})>>{};
        final catTargets = <String, double>{};
        final week = <DateTime, ({String? route, String? type, int rank})>{};
        var todayValue = 0.0;
        for (final r in todayRows) {
          final kind = r['kind'];
          if (kind == 'catTarget') {
            catTargets[r['cat'] as String] = (catTargets[r['cat']] ?? 0) + _num(r['value']);
            continue;
          }
          if (kind == 'week') {
            final d = r['day'] as DateTime;
            final at = DateTime(d.year, d.month, d.day);
            final rank = _int(r['value']);
            if (week[at] == null || week[at]!.rank > rank) week[at] = (route: r['name'] as String?, type: r['cat'] as String?, rank: rank);
            continue;
          }
          final id = r['outlet'] as String?;
          if (id == null || !base.contains(id)) continue;
          final value = _num(r['value']);
          switch (kind) {
            case 'order':
              ordered.add(id);
              todayValue += value;
              final was = orderOf[id];
              orderOf[id] = (number: [?was?.number, ?(r['name'] as String?)].join(', '), value: (was?.value ?? 0) + value);
            case 'noOrder':
              noOrder.add(id);
              reasonOf[id] = r['name'] as String?;
            case 'visit':
              visited.add(id);
            default:
              final items = byCategory[r['cat'] as String] ??= {};
              final was = items[r['name'] as String] ?? (value: 0.0, qty: 0.0);
              items[r['name'] as String] = (value: was.value + value, qty: was.qty + _num(r['qty']));
          }
        }
        noOrder.removeAll(ordered);
        // An order or a No Order is taken at the outlet: it counts as a visit too.
        visited.addAll([...ordered, ...noOrder]);
        List<RtmOutlet> named(Iterable<String> ids) => [
              for (final id in ids)
                (
                  id: id,
                  name: byOutlet[id]?['name'] as String? ?? '',
                  code: byOutlet[id]?['code'] as String?,
                  phone: byOutlet[id]?['phone'] as String?,
                  place: [byOutlet[id]?['place'], byOutlet[id]?['address']].whereType<String>().where((s) => s.trim().isNotEmpty).firstOrNull,
                  value: _money(orderOf[id]?.value ?? 0),
                  note: orderOf[id]?.number ?? (noOrder.contains(id) && !ordered.contains(id) ? reasonOf[id] ?? 'No Order' : null),
                ),
            ]..sort((a, b) => a.name.compareTo(b.name));

        List<RtmTop> tops(String kind) => [
              for (final r in lists)
                if (r['kind'] == kind) (name: r['name'] as String, value: _money(r['value']), qty: _r2(_num(r['qty']))),
            ];
        final daily = <DateTime, ({double sales, double collection})>{};
        for (final r in lists) {
          if (r['kind'] != 'sales' && r['kind'] != 'collection') continue;
          final d = r['day'] as DateTime;
          final was = daily[d] ?? (sales: 0.0, collection: 0.0);
          daily[d] = r['kind'] == 'sales' ? (sales: was.sales + _money(r['value']), collection: was.collection) : (sales: was.sales, collection: was.collection + _money(r['value']));
        }
        final daysGone = day.isBefore(first) ? 0 : (day.isAfter(last) ? last.day : day.day);
        final target = RtmTarget(
          month: month,
          target: _money(k['target']),
          achieved: _money(k['achieved']),
          qty: _r2(_num(k['qty'])),
          workingDays: last.day - _int(k['off']),
          daysGone: (daysGone - _int(k['offGone'])).clamp(0, last.day),
          personal: personal,
          offToday: k['offToday'] == true,
        );
        RtmCategory category(String name) {
          final list = [for (final e in (byCategory[name] ?? const {}).entries) (name: e.key, value: _r2(e.value.value), qty: _r2(e.value.qty))]..sort((a, b) => b.value.compareTo(a.value));
          return RtmCategory(
            name: name,
            value: _r2(list.fold(0.0, (t, i) => t + i.value)),
            qty: _r2(list.fold(0.0, (t, i) => t + i.qty)),
            dayTarget: target.offToday || target.workingDays <= 0 ? 0 : _r2((catTargets[name] ?? 0) / target.workingDays),
            items: list,
          );
        }

        final categories = [for (final name in {...byCategory.keys, ...catTargets.keys}) category(name)]
          ..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : a.name.compareTo(b.name));

        return RtmDashboard(
          unit: branch.name,
          from: from,
          to: to,
          employee: self?['name'] as String?,
          limited: limited,
          route: route?.skip(1).join('|'),
          territory: territory.isEmpty ? 'No Base Point set' : territory,
          orders: _int(k['orders']),
          orderValue: _money(k['orderValue']),
          sales: _money(k['sales']),
          collection: _money(k['collection']),
          returns: _money(k['returns']),
          outstanding: _money(k['outstanding']),
          activeOutlets: outlets.length,
          orderingOutlets: _int(k['orderingOutlets']),
          visits: _int(k['visits']),
          target: target,
          today: RtmToday(
            outlets: base.length,
            ordered: ordered.length,
            noOrder: noOrder.length,
            visited: visited.length,
            orderValue: _r2(todayValue),
            categories: categories,
            lists: {
              'visited': named(visited),
              'ordered': named(ordered),
              'noOrder': named(noOrder),
              'pending': named(base.difference({...ordered, ...noOrder})),
            },
          ),
          month: RtmMonth(
            liftingOrder: _money(k['liftingOrder']),
            liftingMtd: _money(k['liftingMtd']),
            imsTarget: _money(k['imsTarget']),
            imsOrder: _money(k['imsOrder']),
            imsMtd: _money(k['imsMtd']),
            scheduled: _int(c['scheduled']),
            visited: _int(c['visited']),
            productive: _int(c['productive']),
            orders: _int(c['orders']),
            lines: _int(c['lines']),
            ordering: _int(c['ordering']),
          ),
          week: [
            for (var i = 0; i < 7; i++)
              if (DateTime(weekStart.year, weekStart.month, weekStart.day + i) case final d) (day: d, route: week[d]?.route, type: week[d]?.type),
          ],
          distributors: tops('distributor'),
          channels: tops('channel'),
          items: tops('item'),
          daily: [for (final d in daily.keys.toList()..sort()) (day: d, sales: daily[d]!.sales, collection: daily[d]!.collection)],
        );
      });
}
