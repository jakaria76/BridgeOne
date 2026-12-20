import 'dart:math';

import '../core/database.dart';
import 'order_api.dart';
import 'outlet_api.dart';
import 'retail_order_api.dart';
import 'rtm_access.dart';

/// The status tabs of Delivery › Order Wise: the order's status in the ERP
/// (PENDING: nothing delivered, APPROVED: partly delivered, COMPLETED: all delivered).
enum DeliveryStatus { pending, partial, completed }

const deliveryStatusNames = {DeliveryStatus.pending: 'Pending', DeliveryStatus.partial: 'Partial', DeliveryStatus.completed: 'Completed'};
const _statusCodes = {DeliveryStatus.pending: 'PENDING', DeliveryStatus.partial: 'APPROVED', DeliveryStatus.completed: 'COMPLETED'};

/// What a status code reads as on Delivery.
String deliveryStatusLabel(String status) => switch (status) {
  'PENDING' => 'Pending',
  'APPROVED' => 'Partly delivered',
  'COMPLETED' => 'Delivered',
  'REJECTED' => 'Rejected',
  'CANCELLED' => 'Cancelled',
  _ => status,
};

/// A line of a retail order, with how much of it is delivered.
class DeliveryLine {
  const DeliveryLine({required this.id, required this.itemId, required this.name, required this.uom, required this.qty, required this.delivered, required this.rate, this.isFree = false});
  final String id;
  final String itemId;
  final String name;
  final String uom;
  final double qty;
  final double delivered;
  final double rate;
  final bool isFree;

  /// Still to deliver.
  double get open => r3(max(0, qty - delivered));
}

/// A retail order on Delivery › Order Wise (the ERP's listOrders).
class DeliveryOrder {
  const DeliveryOrder({
    required this.id,
    required this.number,
    required this.orderDate,
    required this.outletId,
    required this.outletCode,
    required this.outletName,
    required this.distributor,
    required this.status,
    required this.subtotal,
    required this.discount,
    required this.total,
    required this.lines,
    this.phone,
    this.sr,
    this.remarks,
    this.deliveries = const [],
  });
  final String id;
  final String number;
  final DateTime orderDate;
  final String outletId;
  final String outletCode;
  final String outletName;
  final String? phone;
  final String distributor;
  final String? sr;
  final String status;
  final double subtotal;
  final double discount;
  final double total;
  final String? remarks;

  /// Numbers of the deliveries made against it.
  final List<String> deliveries;
  final List<DeliveryLine> lines;

  double get orderedQty => r3(lines.fold(0, (t, l) => t + l.qty));
  double get deliveredQty => r3(lines.fold(0, (t, l) => t + l.delivered));
  double get openQty => r3(lines.fold(0, (t, l) => t + l.open));

  /// Pending or partly delivered: it can still be delivered.
  bool get deliverable => status == 'PENDING' || status == 'APPROVED';

  /// About what delivering everything open adds to the outlet's due.
  double get openAmount => orderedQty > 0 ? r2(total * (orderedQty - deliveredQty) / orderedQty) : 0;
}

/// What Clear Order did: the orders delivered, and those that could not be (with why).
class ClearResult {
  const ClearResult({required this.delivered, required this.failed});
  final List<({String orderId, String number})> delivered;
  final List<({String orderId, String number, String message})> failed;
}

/// RTM › Delivery (Order Wise), ported from the ERP's delivery.service.ts and sales.service.ts
/// (listOrders, deliverOrder, deliverOrders): the retail orders of a Base Point › Route › Market
/// served by a distributor, delivered in full with Clear Order or line by line with Deliver.
/// A delivery ("RD-…") takes stock out of the distributor and goes on the outlet's due.
class DeliveryApi {
  DeliveryApi(this.db, {required this.userId, required this.userName, this.now});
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

  /// The employee's Base Points with their Routes and Markets.
  Future<SalesAreas> areas() => _retail.areasFor(RtmPage.delivery);

  /// [nodeId] and the nodes below it that the employee may use (the ERP's areaUnder).
  Future<List<String>> _under(Query q, Map<String, dynamic> self, String nodeId) async {
    final scope = await _outlets.areaScope(q, self);
    final byId = {for (final n in scope.nodes) n['id'] as String: n};
    if (!byId.containsKey(nodeId) || (scope.allowed != null && !scope.allowed!.contains(nodeId))) throw OutletException('Unknown base point, route or market.');
    bool below(String id) {
      final seen = <String>{};
      for (var n = byId[id]; n != null && seen.add(n['id'] as String); n = n['parentId'] == null ? null : byId[n['parentId']]) {
        if (n['id'] == nodeId) return true;
      }
      return false;
    }

    return [
      for (final id in byId.keys)
        if (below(id) && (scope.allowed == null || scope.allowed!.contains(id))) id,
    ];
  }

  static const _inArea = 'EXISTS (SELECT 1 FROM rtm_outlet_areas a WHERE a."outletId" = o.id AND a."nodeId"::text = ANY(@nodes::text[]))';

  /// "Delivered By": the distributors of the outlets in the area.
  Future<List<Distributor>> distributors(String nodeId) => _guard(() async {
    final q = db.query;
    final self = await _outlets.selfRecord(q);
    final nodes = await _under(q, self, nodeId);
    return [
      for (final d in await q(
        '''
        SELECT DISTINCT c.id, c.code, c.name FROM rtm_outlets o JOIN customers c ON c.id = o."distributorId"
         WHERE o."businessUnitId" = @unit AND $_inArea ORDER BY c.name''',
        {'unit': self['businessUnitId'], 'nodes': nodes},
      ))
        Distributor(d['id'] as String, d['code'] as String, d['name'] as String),
    ];
  });

  /// The retail orders (not cancelled) of the area's outlets served by [distributorId] and
  /// ordered between [from] and [to], newest first.
  Future<List<DeliveryOrder>> sheet(String nodeId, {required String distributorId, required DateTime from, required DateTime to, DeliveryStatus? status}) => _guard(() async {
    if (from.isAfter(to)) throw OutletException('From date is after To date.');
    final q = db.query;
    final self = await _outlets.selfRecord(q);
    final nodes = await _under(q, self, nodeId);
    final rows = await q(
      '''
      SELECT r.id, r.number, r."orderDate", r."outletId", o.code AS "outletCode", o.name AS "outletName", o.phone,
             c.code || ' · ' || c.name AS distributor, e.name AS sr, r.status::text AS status,
             r.subtotal::float8 AS subtotal, coalesce(r.discount, 0)::float8 AS discount, r.total::float8 AS total, r.remarks,
             (SELECT string_agg(d.number, ',' ORDER BY d."createdAt") FROM rtm_deliveries d WHERE d."orderId" = r.id) AS deliveries
        FROM rtm_orders r JOIN rtm_outlets o ON o.id = r."outletId" JOIN customers c ON c.id = r."distributorId"
        LEFT JOIN employees e ON e.id = r."srId"
       WHERE r."businessUnitId" = @unit AND r."distributorId"::text = @distributor AND r."orderDate" >= @from::date AND r."orderDate" <= @to::date
         AND r.status::text <> 'CANCELLED' AND (@status::text IS NULL OR r.status::text = @status::text) AND $_inArea
       ORDER BY r."orderDate" DESC, r."createdAt" DESC LIMIT 2000''',
      {'unit': self['businessUnitId'], 'distributor': distributorId, 'from': from, 'to': to, 'status': _statusCodes[status], 'nodes': nodes},
    );
    final lines = <String, List<DeliveryLine>>{};
    if (rows.isNotEmpty) {
      for (final l in await q(
        '''
        SELECT l.id, l."orderId", l."itemId", i.name, i.uom, l.qty::float8 AS qty, coalesce(l."deliveredQty", 0)::float8 AS delivered,
               l.rate::float8 AS rate, coalesce(l."isFree", false) AS "isFree"
          FROM rtm_order_lines l JOIN items i ON i.id = l."itemId"
         WHERE l."orderId"::text = ANY(@ids::text[]) ORDER BY l."lineNo"''',
        {
          'ids': [for (final r in rows) r['id'] as String],
        },
      )) {
        (lines[l['orderId'] as String] ??= []).add(
          DeliveryLine(id: l['id'] as String, itemId: l['itemId'] as String, name: l['name'] as String, uom: l['uom'] as String? ?? '', qty: (l['qty'] as num).toDouble(), delivered: (l['delivered'] as num).toDouble(), rate: (l['rate'] as num).toDouble(), isFree: l['isFree'] == true),
        );
      }
    }
    return [
      for (final r in rows)
        DeliveryOrder(
          id: r['id'] as String,
          number: r['number'] as String,
          orderDate: r['orderDate'] as DateTime,
          outletId: r['outletId'] as String,
          outletCode: r['outletCode'] as String,
          outletName: r['outletName'] as String,
          phone: r['phone'] as String?,
          distributor: r['distributor'] as String,
          sr: r['sr'] as String?,
          status: r['status'] as String,
          subtotal: (r['subtotal'] as num).toDouble(),
          discount: (r['discount'] as num).toDouble(),
          total: (r['total'] as num).toDouble(),
          remarks: r['remarks'] as String?,
          deliveries: (r['deliveries'] as String? ?? '').split(',').where((s) => s.isNotEmpty).toList(),
          lines: lines[r['id']] ?? const [],
        ),
    ];
  });

  /// The ERP's assertMayDeliver: an active employee, the orders' outlets in their area, and
  /// Branch Config › Order Create Above SR Level.
  Future<Map<String, dynamic>> _mayDeliver(Query q, List<String> orderIds) async {
    final self = await _outlets.selfRecord(q);
    if (self['isActive'] != true) throw OutletException('Your employment record is inactive. Contact HR.');
    final scope = await _outlets.areaScope(q, self);
    final found = await q(
      '''
      SELECT r.id FROM rtm_orders r WHERE r.id::text = ANY(@ids::text[]) AND r."businessUnitId" = @unit
         AND (@all OR EXISTS (SELECT 1 FROM rtm_outlet_areas a WHERE a."outletId" = r."outletId" AND a."nodeId"::text = ANY(@nodes::text[])))''',
      {'ids': orderIds, 'unit': self['businessUnitId'], 'all': scope.allowed == null, 'nodes': (scope.allowed ?? const <String>{}).toList()},
    );
    if (found.length != orderIds.toSet().length) throw OutletException('Order not found in your area.');
    await _orders.assertSrLevel(q, self, 'deliveries');
    return self;
  }

  /// Delivers (part of) the order today, in transaction [t] (the ERP's deliverInTx): at most
  /// what is open per line ([wanted] null: everything open). Returns the delivery number.
  Future<String> _deliverIn(Query t, Map<String, dynamic> self, String orderId, Map<String, double>? wanted, String remarks) async {
    // One delivery of an order at a time, so two cannot both deliver the same open quantity.
    await t('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@key))', {'key': 'rtm-order:$orderId'});
    final order = (await t(
      '''
      SELECT id, number, "businessUnitId", "orderDate", "outletId", "distributorId", "srId", status::text AS status,
             subtotal::float8 AS subtotal, coalesce(discount, 0)::float8 AS discount
        FROM rtm_orders WHERE id::text = @id AND "businessUnitId" = @unit''',
      {'id': orderId, 'unit': self['businessUnitId']},
    )).firstOrNull;
    if (order == null) throw OutletException('Order not found.');
    final number = order['number'] as String;
    if (order['status'] == 'COMPLETED') throw OutletException('$number is already delivered.');
    if (order['status'] != 'PENDING' && order['status'] != 'APPROVED') throw OutletException('$number is ${deliveryStatusLabel(order['status'] as String).toLowerCase()}.');
    if ((order['orderDate'] as DateTime).isAfter(today)) throw OutletException('$number is ordered for a later day; deliver on or after that day.');

    final lines = await t(
      '''
      SELECT l.id, l."itemId", l.qty::float8 AS qty, coalesce(l."deliveredQty", 0)::float8 AS delivered, l.rate::float8 AS rate, i.name
        FROM rtm_order_lines l JOIN items i ON i.id = l."itemId" WHERE l."orderId" = @id ORDER BY l."lineNo"''',
      {'id': order['id']},
    );
    final take = [for (final l in lines) (line: l, qty: r3(min(wanted == null ? double.infinity : (wanted[l['id']] ?? 0), (l['qty'] as num).toDouble() - (l['delivered'] as num).toDouble())))].where((x) => x.qty > 0).toList();
    if (take.isEmpty) throw OutletException('Enter a quantity to deliver.');
    final subtotal = r2(take.fold(0.0, (t, x) => t + x.qty * (x.line['rate'] as num).toDouble()));
    // The order's discount is shared in proportion to what is delivered.
    final orderSubtotal = order['subtotal'] as double;
    final discount = orderSubtotal > 0 ? r2((order['discount'] as double) * subtotal / orderSubtotal) : 0.0;
    final total = r2(subtotal - discount);
    await _assertCredit(t, order['outletId'] as String, order['businessUnitId'], total);

    final unit = order['businessUnitId'];
    final distributorId = order['distributorId'] as String;
    final delivery = await _orders.documentNumber(t, unit, distributorId, kind: 'DELIVERY', prefix: 'RD-');
    final deliveryId =
        (await t(
              '''
      INSERT INTO rtm_deliveries (id, "businessUnitId", number, "deliveryDate", "orderId", "outletId", "distributorId", "srId", subtotal, discount, total, remarks, "createdBy")
      VALUES (gen_random_uuid(), @unit, @number, @day, @order, @outlet, @distributor, @sr, @subtotal, @discount, @total, @remarks, @by) RETURNING id''',
              {
                'unit': unit,
                'number': delivery,
                'day': today,
                'order': order['id'],
                'outlet': order['outletId'],
                'distributor': distributorId,
                'sr': order['srId'],
                'subtotal': subtotal,
                'discount': discount,
                'total': total,
                'remarks': remarks.isEmpty ? null : (remarks.length > 500 ? remarks.substring(0, 500) : remarks),
                'by': _by,
              },
            )).single['id']
            as String;
    for (final (i, x) in take.indexed) {
      final rate = (x.line['rate'] as num).toDouble();
      await t(
        '''
        INSERT INTO rtm_delivery_lines (id, "deliveryId", "lineNo", "itemId", qty, rate, amount)
        VALUES (gen_random_uuid(), @delivery, @no, @item, @qty, @rate, @amount)''',
        {'delivery': deliveryId, 'no': i + 1, 'item': x.line['itemId'], 'qty': x.qty, 'rate': rate, 'amount': r2(x.qty * rate)},
      );
    }

    // Stock leaves the distributor (the ERP's postDistributorStock): never below zero.
    final byItem = <String, double>{};
    final names = <String, String>{};
    for (final x in take) {
      final item = x.line['itemId'] as String;
      byItem[item] = (byItem[item] ?? 0) + x.qty;
      names[item] = x.line['name'] as String;
    }
    await t('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@key))', {'key': 'rtm-stock:$distributorId'});
    final stock = {
      for (final s in await t('''SELECT "itemId", sum(qty)::float8 AS qty FROM rtm_stock_entries WHERE "distributorId" = @d AND "itemId"::text = ANY(@items::text[]) GROUP BY "itemId"''', {'d': distributorId, 'items': byItem.keys.toList()})) s['itemId'] as String: r3((s['qty'] as num).toDouble()),
    };
    final short = [
      for (final MapEntry(key: item, value: need) in byItem.entries)
        if ((stock[item] ?? 0) + 1e-9 < need) '${names[item]} (need ${_qty(need)}, in stock ${_qty(stock[item] ?? 0)})',
    ];
    if (short.isNotEmpty) throw OutletException('Not enough distributor stock: ${short.join('; ')}.');
    for (final MapEntry(key: item, value: qty) in byItem.entries) {
      await t(
        '''
        INSERT INTO rtm_stock_entries (id, "businessUnitId", "distributorId", "itemId", qty, source, "sourceId", "postingDate", remarks, "createdBy")
        VALUES (gen_random_uuid(), @unit, @distributor, @item, @qty, 'DELIVERY'::"RtmStockSource", @source, @day, @remarks, @by)''',
        {'unit': unit, 'distributor': distributorId, 'item': item, 'qty': r3(-qty), 'source': deliveryId, 'day': today, 'remarks': delivery, 'by': _by},
      );
    }

    for (final x in take) {
      await t('UPDATE rtm_order_lines SET "deliveredQty" = coalesce("deliveredQty", 0) + @qty WHERE id = @id', {'id': x.line['id'], 'qty': x.qty});
    }
    final left = await t('SELECT qty::float8 AS qty, coalesce("deliveredQty", 0)::float8 AS delivered FROM rtm_order_lines WHERE "orderId" = @id', {'id': order['id']});
    final done = left.every((l) => (l['delivered'] as num).toDouble() + 1e-9 >= (l['qty'] as num).toDouble());
    await t('''UPDATE rtm_orders SET status = @status::"RtmDocStatus", "updatedAt" = now() WHERE id = @id''', {'id': order['id'], 'status': done ? 'COMPLETED' : 'APPROVED'});
    return delivery;
  }

  static String _qty(double n) => n == n.roundToDouble() ? n.toStringAsFixed(0) : n.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '');

  /// RTM Configuration › Enforce outlet credit limit (on unless turned off): the outlet may not
  /// owe more than its credit limit after the delivery.
  Future<void> _assertCredit(Query t, String outletId, Object? unit, double adding) async {
    final setting = (await t('SELECT value FROM rtm_settings WHERE "businessUnitId" = @unit AND key = @key', {'unit': unit, 'key': 'enforceCreditLimit'})).firstOrNull;
    if ((setting?['value'] ?? 'true') != 'true') return;
    final outlet = (await t('SELECT name, "creditLimit"::float8 AS "creditLimit" FROM rtm_outlets WHERE id = @id', {'id': outletId})).single;
    final limit = outlet['creditLimit'] as double?;
    if (limit == null) return;
    final due = await _orders.ledgerOf(t, outletId);
    if (due + adding > limit + 0.005) throw OutletException('${outlet['name']} would owe ${r2(due + adding).toStringAsFixed(2)}, over its credit limit of ${limit.toStringAsFixed(2)}.');
  }

  /// Deliver: delivers the quantities of [quantities] (line id → qty) of the order today.
  Future<String> deliver(String orderId, Map<String, double> quantities, {String remarks = ''}) => _guard(() async {
    await _access.need(RtmPage.delivery, 'create');
    final self = await _mayDeliver(db.query, [orderId]);
    return db.inTransaction((t) => _deliverIn(t, self, orderId, quantities, remarks.trim()));
  });

  /// Clear Order: delivers everything open on each order today. Each order is its own delivery
  /// (and transaction), so one short of stock does not stop the rest.
  Future<ClearResult> clear(List<String> orderIds) => _guard(() async {
    await _access.need(RtmPage.delivery, 'create');
    final ids = orderIds.toSet().toList();
    if (ids.isEmpty) throw OutletException('Tick the orders to deliver.');
    if (ids.length > 200) throw OutletException('Clear at most 200 orders at a time.');
    final self = await _mayDeliver(db.query, ids);
    final delivered = <({String orderId, String number})>[];
    final failed = <({String orderId, String number, String message})>[];
    for (final id in ids) {
      try {
        delivered.add((orderId: id, number: await db.inTransaction((t) => _deliverIn(t, self, id, null, ''))));
      } on Exception catch (e) {
        final number = (await db.query('SELECT number FROM rtm_orders WHERE id::text = @id', {'id': id})).firstOrNull?['number'] as String? ?? 'Order';
        failed.add((orderId: id, number: number, message: e is OutletException ? e.message : (e is DbException ? e.message : 'Could not deliver.')));
      }
    }
    return ClearResult(delivered: delivered, failed: failed);
  });
}
