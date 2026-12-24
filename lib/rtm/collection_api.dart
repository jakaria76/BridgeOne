import 'dart:math';

import '../core/database.dart';
import 'order_api.dart';
import 'outlet_api.dart';
import 'retail_order_api.dart';
import 'rtm_access.dart';

/// Collection Type: Regular (as the ERP's Retail Collection: outlets with an invoice or a
/// collection in the period, or that owe money) or Due (only outlets that still owe).
enum CollectionType { regular, due }

const collectionTypeNames = {CollectionType.regular: 'Regular', CollectionType.due: 'Due'};

/// An outlet's payment state: nothing owed, part paid, or nothing paid in the period.
enum PayStatus { paid, partly, unpaid }

const payStatusNames = {PayStatus.paid: 'Paid', PayStatus.partly: 'Partly paid', PayStatus.unpaid: 'Unpaid'};

/// The period tabs.
enum CollectionPeriod { all, today, week, month, year }

const collectionPeriodNames = {CollectionPeriod.all: 'All', CollectionPeriod.today: 'Today', CollectionPeriod.week: 'This Week', CollectionPeriod.month: 'This Month', CollectionPeriod.year: 'This Year'};

/// The first and last day of a period around [today] (the week starts on Saturday); null: no limit.
({DateTime? from, DateTime? to}) periodRange(CollectionPeriod p, DateTime today) {
  final d = DateTime.utc(today.year, today.month, today.day);
  return switch (p) {
    CollectionPeriod.all => (from: null, to: null),
    CollectionPeriod.today => (from: d, to: d),
    CollectionPeriod.week => (from: d.subtract(Duration(days: (d.weekday + 1) % 7)), to: d),
    CollectionPeriod.month => (from: DateTime.utc(d.year, d.month), to: d),
    CollectionPeriod.year => (from: DateTime.utc(d.year), to: d),
  };
}

/// An outlet on Retail Collection (the ERP's collectionSheet, over a period).
class CollectionRow {
  const CollectionRow({required this.outletId, required this.code, required this.name, required this.distributor, this.phone, this.area, this.sr, this.delivered = 0, this.collected = 0, this.todayCollected = 0, this.collections = 0, this.due = 0});
  final String outletId;
  final String code;
  final String name;
  final String distributor;
  final String? phone;
  final String? area;

  /// The sales force (the ERP's rule): who delivered to it in the period, else who collected
  /// from it, else the one SR covering its area.
  final String? sr;

  /// Invoices: deliveries in the period (after offer discounts).
  final double delivered;

  /// Collected in the period.
  final double collected;
  final double todayCollected;

  /// Collections in the period (to view or cancel them).
  final int collections;

  /// Everything the outlet owes now: the most that can be collected.
  final double due;

  /// What is left of the period's invoices (never more than it owes).
  double get rest => r2(min(due, max(0, delivered - collected)));

  PayStatus get status => due <= 0.005 ? PayStatus.paid : (collected > 0 ? PayStatus.partly : PayStatus.unpaid);
}

/// A collection (money receipt).
class CollectionEntry {
  const CollectionEntry({required this.id, required this.number, required this.date, required this.amount, required this.method, required this.status, this.reference, this.remarks, this.sr, this.canCancel = false});
  final String id;
  final String number;
  final DateTime date;
  final double amount;
  final String method;
  final String status;
  final String? reference;
  final String? remarks;
  final String? sr;

  /// The SR's own collection of today: it may be cancelled if taken by mistake.
  final bool canCancel;
}

/// RTM › Retail Collection, ported from the ERP's collection.service.ts and createCollection:
/// what each outlet of a Base Point › Route › Market was invoiced, paid and still owes, and
/// collecting money (numbered "RC-…", at most what the outlet owes).
class CollectionApi {
  CollectionApi(this.db, {required this.userId, required this.userName, this.now});
  final Database db;
  final String userId;
  final String userName;
  final DateTime? now;

  late final _access = RtmAccess(db, userId);
  late final _outlets = OutletApi(db, userId: userId, userName: userName);
  late final _retail = RetailOrderApi(db, userId: userId, userName: userName, now: now);
  late final _orders = OrderApi(db, userId: userId, userName: userName, now: now);

  String get _by => userName.length > 150 ? userName.substring(0, 150) : userName;
  DateTime get today => _retail.today;

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DbException catch (e) {
      throw OutletException(e.message);
    }
  }

  /// The SR's Base Points with their routes and markets.
  Future<SalesAreas> areas() => _retail.areasFor(RtmPage.collection);

  /// Today's Route in SR Calendar Setup (the page opens on it), or null.
  Future<String?> routeToday() => _guard(() async {
    final q = db.query;
    return (await _retail.dayRoute(q, await _outlets.selfRecord(q), today))?.id;
  });

  /// The nodes at and below [nodeId] that the employee may use, and who covers each node
  /// (the ERP's territory sales force).
  Future<({List<String> under, String? Function(String?) pathOf, List<String> Function(String?) covering})> _area(Query q, Map<String, dynamic> self, String nodeId, {bool cover = false}) async {
    final scope = await _outlets.areaScope(q, self);
    final byId = {for (final n in scope.nodes) n['id'] as String: n};
    if (!byId.containsKey(nodeId) || (scope.allowed != null && !scope.allowed!.contains(nodeId))) throw OutletException('Unknown base point, route or market.');
    bool below(String id) {
      for (var n = byId[id]; n != null; n = n['parentId'] == null ? null : byId[n['parentId']]) {
        if (n['id'] == nodeId) return true;
      }
      return false;
    }

    String? pathOf(String? id) {
      final names = <String>[];
      for (var n = id == null ? null : byId[id]; n != null && names.length < 3; n = n['parentId'] == null ? null : byId[n['parentId']]) {
        names.insert(0, n['name'] as String);
        if (scope.bases.contains(n['id'])) break;
      }
      return names.isEmpty ? null : names.join(' › ');
    }

    // Sales force of a node, as the ERP's territoryFilters: someone shows under the node they
    // are placed on and every node above it; someone on a Base Point, Route or Market also
    // covers every node below it.
    bool field(Map<String, dynamic> n) {
      final code = (n['layerCode'] as String? ?? '').toUpperCase();
      final name = (n['layerName'] as String? ?? '').trim().toLowerCase();
      return const {'BP', 'RTE', 'MKT'}.contains(code) || const {'base point', 'route', 'market'}.contains(name);
    }

    List<String> chain(String id) {
      final out = <String>[];
      for (var n = byId[id]; n != null && !out.contains(n['id']); n = n['parentId'] == null ? null : byId[n['parentId']]) {
        out.add(n['id'] as String);
      }
      return out;
    }

    final placed = !cover
        ? const <Map<String, dynamic>>[]
        : await q(
            '''
      SELECT t."nodeId", e.id, e.name FROM sales_territory_employees t
        JOIN employees e ON e.id = t."employeeId" JOIN sales_territory_nodes n ON n.id = t."nodeId"
       WHERE n."businessUnitId" = @unit AND e."isActive"''',
            {'unit': self['businessUnitId']},
          );
    final children = <String, List<String>>{};
    for (final n in scope.nodes) {
      if (n['parentId'] != null) (children[n['parentId'] as String] ??= []).add(n['id'] as String);
    }
    final covers = <String, Map<String, String>>{};
    for (final p in placed) {
      final at = p['nodeId'] as String;
      if (!byId.containsKey(at)) continue;
      final nodes = {...chain(at)};
      if (field(byId[at]!)) {
        final stack = [...?children[at]];
        while (stack.isNotEmpty) {
          final id = stack.removeLast();
          if (nodes.add(id)) stack.addAll(children[id] ?? const []);
        }
      }
      for (final id in nodes) {
        (covers[id] ??= {})[p['id'] as String] = p['name'] as String;
      }
    }

    return (
      under: [
        for (final id in byId.keys)
          if (below(id) && (scope.allowed == null || scope.allowed!.contains(id))) id,
      ],
      pathOf: pathOf,
      covering: (String? id) => id == null ? const <String>[] : (covers[id]?.values.toList() ?? const <String>[]),
    );
  }

  /// The Outlet filter: the outlets of the picked Base Point, Route or Market.
  Future<List<({String id, String code, String name})>> outlets(String nodeId) => _guard(() async {
    final q = db.query;
    final self = await _outlets.selfRecord(q);
    final area = await _area(q, self, nodeId);
    return [
      for (final o in await q(
        '''
        SELECT o.id, o.code, o.name FROM rtm_outlets o
         WHERE o."businessUnitId" = @unit AND EXISTS (SELECT 1 FROM rtm_outlet_areas a WHERE a."outletId" = o.id AND a."nodeId"::text = ANY(@nodes::text[]))
         ORDER BY o.name''',
        {'unit': self['businessUnitId'], 'nodes': area.under},
      ))
        (id: o['id'] as String, code: o['code'] as String, name: o['name'] as String),
    ];
  });

  /// The outlets of the area with their invoices, collections and dues in the period.
  Future<List<CollectionRow>> sheet(String nodeId, {CollectionPeriod period = CollectionPeriod.all, CollectionType type = CollectionType.regular, PayStatus? status, String? outletId}) => _guard(() async {
    final q = db.query;
    final self = await _outlets.selfRecord(q);
    final area = await _area(q, self, nodeId, cover: true);
    final range = periodRange(period, today);
    final rows = await q(
      '''
      SELECT o.id, o.code, o.name, o.phone, c.code || ' · ' || c.name AS distributor,
             (SELECT string_agg(a."nodeId"::text, ',' ORDER BY a."lineNo") FROM rtm_outlet_areas a WHERE a."outletId" = o.id) AS "areaIds",
             (SELECT coalesce(sum(d.total), 0) FROM rtm_deliveries d WHERE d."outletId" = o.id AND d.status::text <> 'CANCELLED'
                 AND (@from::date IS NULL OR d."deliveryDate" >= @from::date) AND (@to::date IS NULL OR d."deliveryDate" <= @to::date))::float8 AS delivered,
             (SELECT coalesce(sum(x.amount), 0) FROM rtm_collections x WHERE x."outletId" = o.id AND x.status::text <> 'CANCELLED'
                 AND (@from::date IS NULL OR x."collectionDate" >= @from::date) AND (@to::date IS NULL OR x."collectionDate" <= @to::date))::float8 AS collected,
             (SELECT count(*) FROM rtm_collections x WHERE x."outletId" = o.id
                 AND (@from::date IS NULL OR x."collectionDate" >= @from::date) AND (@to::date IS NULL OR x."collectionDate" <= @to::date))::int AS "collectionCount",
             (SELECT coalesce(sum(x.amount), 0) FROM rtm_collections x WHERE x."outletId" = o.id AND x.status::text <> 'CANCELLED' AND x."collectionDate" = @today)::float8 AS "todayCollected",
             ((SELECT coalesce(sum(d.total), 0) FROM rtm_deliveries d WHERE d."outletId" = o.id AND d.status::text <> 'CANCELLED')
               - (SELECT coalesce(sum(x.amount), 0) FROM rtm_collections x WHERE x."outletId" = o.id AND x.status::text <> 'CANCELLED')
               - (SELECT coalesce(sum(r.total), 0) FROM rtm_returns r WHERE r."outletId" = o.id AND r.status::text = 'COMPLETED'))::float8 AS due,
             (SELECT e.name FROM rtm_deliveries d JOIN employees e ON e.id = d."srId" WHERE d."outletId" = o.id AND d.status::text <> 'CANCELLED'
                 AND (@from::date IS NULL OR d."deliveryDate" >= @from::date) AND (@to::date IS NULL OR d."deliveryDate" <= @to::date)
               ORDER BY d."deliveryDate" DESC, d."createdAt" DESC LIMIT 1) AS "deliverySr",
             (SELECT e.name FROM rtm_collections x JOIN employees e ON e.id = x."srId" WHERE x."outletId" = o.id AND x.status::text <> 'CANCELLED'
                 AND (@from::date IS NULL OR x."collectionDate" >= @from::date) AND (@to::date IS NULL OR x."collectionDate" <= @to::date)
               ORDER BY x."collectionDate", x."createdAt" LIMIT 1) AS "collectionSr"
        FROM rtm_outlets o JOIN customers c ON c.id = o."distributorId"
       WHERE o."businessUnitId" = @unit AND (@outlet::text IS NULL OR o.id::text = @outlet::text)
         AND EXISTS (SELECT 1 FROM rtm_outlet_areas a WHERE a."outletId" = o.id AND a."nodeId"::text = ANY(@nodes::text[]))
       ORDER BY o.name''',
      {'unit': self['businessUnitId'], 'nodes': area.under, 'from': range.from, 'to': range.to, 'today': today, 'outlet': outletId},
    );
    // The outlet's main area: its first area inside the picked one (else its first area).
    String? mainOf(Object? ids) {
      final list = (ids as String? ?? '').split(',').where((s) => s.isNotEmpty).toList();
      return list.where(area.under.contains).firstOrNull ?? list.firstOrNull;
    }

    final all = [
      for (final r in rows)
        CollectionRow(
          outletId: r['id'] as String,
          code: r['code'] as String,
          name: r['name'] as String,
          phone: r['phone'] as String?,
          distributor: r['distributor'] as String,
          area: area.pathOf(mainOf(r['areaIds'])),
          sr:
              (r['deliverySr'] ??
                      r['collectionSr'] ??
                      switch (area.covering(mainOf(r['areaIds']))) {
                        [final only] => only,
                        _ => null,
                      })
                  as String?,
          delivered: r2((r['delivered'] as num).toDouble()),
          collected: r2((r['collected'] as num).toDouble()),
          collections: r['collectionCount'] as int,
          todayCollected: r2((r['todayCollected'] as num).toDouble()),
          due: r2(max(0, (r['due'] as num).toDouble())),
        ),
    ];
    return [
      for (final r in all)
        if ((type == CollectionType.due ? r.due > 0 : (r.delivered > 0 || r.collected > 0 || r.due > 0)) && (status == null || r.status == status)) r,
    ];
  });

  /// The outlet with [code] (a scanned QR code or typed code) in the SR's area, with its
  /// Base Point, Route and Market.
  Future<({String outletId, String code, String name, List<String> path})> findOutlet(String code) => _guard(() async {
    final q = db.query;
    final self = await _outlets.selfRecord(q);
    final scope = await _outlets.areaScope(q, self);
    final text = code.trim();
    if (text.isEmpty) throw OutletException('Scan or type the outlet code.');
    final o = (await q(
      '''
      SELECT o.id, o.code, o.name, (SELECT a."nodeId" FROM rtm_outlet_areas a WHERE a."outletId" = o.id ORDER BY a."lineNo" LIMIT 1) AS "mainNode"
        FROM rtm_outlets o WHERE o."businessUnitId" = @unit AND (upper(o.code) = upper(@code) OR o.id::text = @code OR o."partnerCode" = @code)
         AND (@all OR EXISTS (SELECT 1 FROM rtm_outlet_areas a WHERE a."outletId" = o.id AND a."nodeId"::text = ANY(@nodes::text[])))
       LIMIT 1''',
      {'unit': self['businessUnitId'], 'code': text, 'all': scope.allowed == null, 'nodes': (scope.allowed ?? const <String>{}).toList()},
    )).firstOrNull;
    if (o == null) throw OutletException('No outlet $text in your area.');
    final byId = {for (final n in scope.nodes) n['id'] as String: n};
    final path = <String>[];
    for (var n = byId[o['mainNode']]; n != null; n = n['parentId'] == null ? null : byId[n['parentId']]) {
      path.insert(0, n['id'] as String);
      if (scope.bases.contains(n['id'])) break;
    }
    return (outletId: o['id'] as String, code: o['code'] as String, name: o['name'] as String, path: path);
  });

  Future<Map<String, dynamic>> _outlet(Query q, Map<String, dynamic> self, String outletId) async {
    final scope = await _outlets.areaScope(q, self);
    final o = (await q(
      '''
      SELECT o.id, o.name, o."distributorId" FROM rtm_outlets o
       WHERE o.id = @id AND o."businessUnitId" = @unit
         AND (@all OR EXISTS (SELECT 1 FROM rtm_outlet_areas a WHERE a."outletId" = o.id AND a."nodeId"::text = ANY(@nodes::text[])))''',
      {'id': outletId, 'unit': self['businessUnitId'], 'all': scope.allowed == null, 'nodes': (scope.allowed ?? const <String>{}).toList()},
    )).firstOrNull;
    if (o == null) throw OutletException('Outlet not found in your area.');
    return o;
  }

  /// Collects money from the outlet today (the ERP's createCollection): at most what it owes.
  Future<({String number, double due})> collect(String outletId, {required double amount, String method = 'CASH', String? reference, String remarks = ''}) => _guard(() async {
    await _access.need(RtmPage.collection, 'create');
    final q = db.query;
    final self = await _outlets.selfRecord(q);
    if (self['isActive'] != true) throw OutletException('Your employment record is inactive. Contact HR.');
    final outlet = await _outlet(q, self, outletId);
    final ref = reference?.trim() ?? '';
    final note = remarks.trim();
    if (!(amount > 0)) throw OutletException('Enter the amount collected.');
    if (!paymentMethods.containsKey(method)) throw OutletException('Pick how the outlet paid.');
    if (method != 'CASH' && ref.isEmpty) throw OutletException('Bank, mobile money and cheque collections need a reference (transaction or cheque no.).');
    await _orders.assertSrLevel(q, self, 'collections');
    return db.inTransaction((t) async {
      // One collection of an outlet at a time, so two cannot both take the same due.
      await t('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@key))', {'key': 'rtm-collect:$outletId'});
      final due = await _orders.ledgerOf(t, outletId);
      if (due <= 0.005) throw OutletException('${outlet['name']} owes nothing.');
      if (amount > due + 0.005) throw OutletException('${outlet['name']} owes ${due.toStringAsFixed(2)}; collect at most that.');
      final number = await _orders.documentNumber(t, self['businessUnitId'], outlet['distributorId'] as String, kind: 'COLLECTION', prefix: 'RC-');
      await t(
        '''
        INSERT INTO rtm_collections (id, "businessUnitId", number, "collectionDate", "outletId", "distributorId", "srId", amount, method, reference, remarks, "createdBy")
        VALUES (gen_random_uuid(), @unit, @number, @day, @outlet, @distributor, @sr, @amount, @method::"RtmPaymentMethod", @reference, @remarks, @by)''',
        {
          'unit': self['businessUnitId'],
          'number': number,
          'day': today,
          'outlet': outletId,
          'distributor': outlet['distributorId'],
          'sr': self['id'],
          'amount': r2(amount),
          'method': method,
          'reference': ref.isEmpty ? null : (ref.length > 100 ? ref.substring(0, 100) : ref),
          'remarks': note.isEmpty ? null : (note.length > 500 ? note.substring(0, 500) : note),
          'by': _by,
        },
      );
      return (number: number, due: r2(due - amount));
    });
  });

  /// The outlet's collections in the period, newest first.
  Future<List<CollectionEntry>> collections(String outletId, {CollectionPeriod period = CollectionPeriod.all}) => _guard(() async {
    final q = db.query;
    final self = await _outlets.selfRecord(q);
    await _outlet(q, self, outletId);
    final range = periodRange(period, today);
    return [
      for (final c in await q(
        '''
        SELECT x.id, x.number, x."collectionDate", x.amount::float8 AS amount, x.method::text AS method, x.reference, x.remarks, x.status::text AS status, x."srId", e.name AS sr
          FROM rtm_collections x LEFT JOIN employees e ON e.id = x."srId"
         WHERE x."outletId" = @outlet AND (@from::date IS NULL OR x."collectionDate" >= @from::date) AND (@to::date IS NULL OR x."collectionDate" <= @to::date)
         ORDER BY x."collectionDate" DESC, x."createdAt" DESC''',
        {'outlet': outletId, 'from': range.from, 'to': range.to},
      ))
        CollectionEntry(
          id: c['id'] as String,
          number: c['number'] as String,
          date: c['collectionDate'] as DateTime,
          amount: (c['amount'] as num).toDouble(),
          method: c['method'] as String,
          status: c['status'] as String,
          reference: c['reference'] as String?,
          remarks: c['remarks'] as String?,
          sr: c['sr'] as String?,
          canCancel: c['status'] != 'CANCELLED' && c['srId'] == self['id'] && _sameDay(c['collectionDate'] as DateTime, today),
        ),
    ];
  });

  static bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  /// Cancels the SR's own collection of today taken by mistake: the outlet owes it again.
  Future<String> cancel(String collectionId) => _guard(() async {
    await _access.need(RtmPage.collection, 'edit');
    final q = db.query;
    final self = await _outlets.selfRecord(q);
    final c = (await q('SELECT id, number, "outletId", "srId", "collectionDate", status::text AS status FROM rtm_collections WHERE id::text = @id', {'id': collectionId})).firstOrNull;
    if (c == null) throw OutletException('Collection not found.');
    await _outlet(q, self, c['outletId'] as String);
    if (c['status'] == 'CANCELLED') throw OutletException('${c['number']} is already cancelled.');
    if (c['srId'] != self['id'] || !_sameDay(c['collectionDate'] as DateTime, today)) throw OutletException('Only your own collection of today can be cancelled here; ask the office for ${c['number']}.');
    await q('''UPDATE rtm_collections SET status = 'CANCELLED'::"RtmDocStatus" WHERE id::text = @id''', {'id': collectionId});
    return c['number'] as String;
  });
}
