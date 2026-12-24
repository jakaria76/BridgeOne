import 'dart:math';
import 'dart:typed_data';

import '../attendance/field_day.dart';
import '../core/cloudinary.dart';
import '../core/database.dart';
import 'outlet_api.dart';
import 'outlet_geofence.dart';
import 'rtm_access.dart';

/// The status of an outlet on the Retail Order sheet for the day.
enum SheetStatus { pending, ordered, noOrder }

/// Sales Setup the employee works in: their Base Points, and the Routes / Markets under them.
class SalesAreas {
  const SalesAreas({required this.basePoints, required this.children, required this.names});
  final List<AreaNode> basePoints;
  final Map<String, List<AreaNode>> children;
  final Map<String, String> names;
  List<AreaNode> under(String? id) => id == null ? const [] : children[id] ?? const [];
}

/// An outlet's line on the Retail Order sheet.
class SheetOutlet {
  const SheetOutlet({
    required this.id,
    required this.code,
    required this.name,
    required this.distributor,
    this.phone,
    this.ownerName,
    this.address,
    this.area,
    this.latitude,
    this.longitude,
    this.orderId,
    this.orderNumber,
    this.orderStatus,
    this.total = 0,
    this.orderItems = 0,
    this.noOrderId,
    this.noOrderReason,
    this.prevTotal = 0,
    this.prevItems = 0,
    this.prevDate,
    this.deliveredTotal = 0,
    this.deliveredItems = 0,
    this.pendingOrders = 0,
    this.firstVisit,
  });
  final String id;
  final String code;
  final String name;
  final String distributor;
  final String? phone;
  final String? ownerName;
  final String? address;
  final String? area;
  final double? latitude;
  final double? longitude;

  /// Today's order.
  final String? orderId;
  final String? orderNumber;

  /// PENDING, APPROVED or COMPLETED.
  final String? orderStatus;
  final double total;
  final int orderItems;

  /// Today's No Order.
  final String? noOrderId;
  final String? noOrderReason;

  /// The last order before today, and what was delivered against it.
  final double prevTotal;
  final int prevItems;
  final DateTime? prevDate;
  final double deliveredTotal;
  final int deliveredItems;

  /// Orders still waiting for delivery.
  final int pendingOrders;

  /// The first visit to the outlet on the day (Dhaka time).
  final DateTime? firstVisit;

  SheetStatus get status => orderId != null ? SheetStatus.ordered : (noOrderId != null ? SheetStatus.noOrder : SheetStatus.pending);

  /// Today's order is delivered.
  bool get completed => orderStatus == 'COMPLETED';
}

/// A No Order reason of Configuration › Order Configuration.
class NoOrderReason {
  const NoOrderReason({required this.id, required this.label, this.remarks, this.imageRequired = false, this.reasonRequired = false});
  final String id;
  final String label;
  final String? remarks;
  final bool imageRequired;
  final bool reasonRequired;
}

/// RTM › Retail Order, ported from the ERP's retail-order.service.ts: pick Base Point ›
/// Route › Market and today's approved outlets there are listed with what each ordered
/// ("Pending" until an order or a No Order is saved). The phone must be within
/// [orderRadiusM] of an outlet to take its order or mark No Order.
class RetailOrderApi {
  RetailOrderApi(this.db, {required this.userId, required this.userName, this.store, this.now});
  final Database db;
  final String userId;
  final String userName;
  final CloudinaryStore? store;

  /// The time now; tests fix it.
  final DateTime? now;

  late final _access = RtmAccess(db, userId);
  late final _outlets = OutletApi(db, userId: userId, userName: userName, store: store);

  String get _by => userName.length > 150 ? userName.substring(0, 150) : userName;

  /// Today in Dhaka, as a date.
  DateTime get today {
    final l = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 6));
    return DateTime.utc(l.year, l.month, l.day);
  }

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DbException catch (e) {
      throw OutletException(e.message);
    } on CloudinaryException catch (e) {
      throw OutletException('The photo could not be uploaded: ${e.message}');
    }
  }

  /// The employee's Base Points with their Routes and Markets; with a Route set for today in
  /// SR Calendar Setup, only that Route (and the Base Point above it).
  Future<SalesAreas> areas() => _guard(() async {
        final all = await areasFor(RtmPage.order);
        final q = db.query;
        final route = await dayRoute(q, await _outlets.selfRecord(q), today);
        if (route == null) return all;
        final parentOf = <String, String>{for (final MapEntry(key: parent, value: kids) in all.children.entries) for (final k in kids) k.id: parent};
        final keep = {...route.nodes};
        for (String? id = parentOf[route.id]; id != null && keep.add(id); id = parentOf[id]) {}
        return SalesAreas(
          basePoints: [for (final b in all.basePoints) if (keep.contains(b.id)) b],
          children: {
            for (final MapEntry(:key, :value) in all.children.entries)
              if (keep.contains(key)) key: [for (final n in value) if (keep.contains(n.id)) n],
          },
          names: all.names,
        );
      });

  /// The Route set for the employee on [day] in SR Calendar Setup (see [OutletApi.dayRoute]).
  /// On that day Retail Order works only on that Route.
  Future<({String id, String name, Set<String> nodes})?> dayRoute(Query q, Map<String, dynamic> self, DateTime day) => _outlets.dayRoute(q, self, day);

  /// Throws unless the outlet is on the employee's Route today (no-op without one).
  Future<void> checkDayRoute(Query q, Map<String, dynamic> self, String outletId, String outletName) async {
    final route = await dayRoute(q, self, today);
    if (route == null) return;
    final on = (await q('SELECT 1 AS x FROM rtm_outlet_areas WHERE "outletId" = @id AND "nodeId"::text = ANY(@nodes::text[]) LIMIT 1', {'id': outletId, 'nodes': route.nodes.toList()})).isNotEmpty;
    if (!on) throw OutletException('$outletName is not on your route. Your route today is ${route.name} (SR Calendar Setup).');
  }

  /// The same for [page], for those who may view it.
  Future<SalesAreas> areasFor(RtmPage page) => _guard(() async {
        await _access.need(page, 'view');
        final q = db.query;
        final scope = await _outlets.areaScope(q, await _outlets.selfRecord(q));
        AreaNode node(Map<String, dynamic> n) => AreaNode(id: n['id'] as String, name: n['name'] as String, code: n['code'] as String, parentId: n['parentId'] as String?);
        final children = <String, List<AreaNode>>{};
        for (final n in scope.nodes) {
          if (n['parentId'] != null && !scope.bases.contains(n['id']) && (scope.allowed == null || scope.allowed!.contains(n['id']))) (children[n['parentId'] as String] ??= []).add(node(n));
        }
        return SalesAreas(
          basePoints: [for (final n in scope.nodes) if (scope.bases.contains(n['id'])) node(n)],
          children: children,
          names: {for (final n in scope.nodes) n['id'] as String: n['name'] as String},
        );
      });

  /// Today's (or [date]'s) outlets of [nodeId] (a Base Point, Route or Market) and everything
  /// under it; with [page] the login must be able to view it (the Outlet Report).
  Future<List<SheetOutlet>> sheet(String nodeId, {DateTime? date, RtmPage? page}) => _guard(() async {
        if (page != null) await _access.need(page, 'view');
        final day = date == null ? today : DateTime.utc(date.year, date.month, date.day);
        final q = db.query;
        final self = await _outlets.selfRecord(q);
        final scope = await _outlets.areaScope(q, self);
        final byId = {for (final n in scope.nodes) n['id'] as String: n};
        if (!byId.containsKey(nodeId) || (scope.allowed != null && !scope.allowed!.contains(nodeId))) throw OutletException('Unknown base point, route or market.');
        bool below(String id) {
          for (var n = byId[id]; n != null; n = n['parentId'] == null ? null : byId[n['parentId']]) {
            if (n['id'] == nodeId) return true;
          }
          return false;
        }

        // Retail Order (no page): only the Route of the day in SR Calendar Setup, when one is set.
        final route = page == null ? await dayRoute(q, self, day) : null;
        final under = [for (final id in byId.keys) if (below(id) && (scope.allowed == null || scope.allowed!.contains(id)) && (route == null || route.nodes.contains(id))) id];
        if (route != null && under.isEmpty) throw OutletException('Your route today is ${route.name} (SR Calendar Setup).');
        String? pathOf(String? id) {
          final names = <String>[];
          for (var n = id == null ? null : byId[id]; n != null && names.length < 3; n = n['parentId'] == null ? null : byId[n['parentId']]) {
            names.insert(0, n['name'] as String);
            if (scope.bases.contains(n['id'])) break;
          }
          return names.isEmpty ? null : names.join(' › ');
        }

        final rows = await q('''
          SELECT o.id, o.code, o.name, o.phone, o."ownerName", o.address, o.latitude::float8 AS latitude, o.longitude::float8 AS longitude,
                 c.code || ' · ' || c.name AS distributor,
                 (SELECT a."nodeId" FROM rtm_outlet_areas a WHERE a."outletId" = o.id ORDER BY a."lineNo" LIMIT 1) AS "mainNode",
                 t.id AS "orderId", t.number AS "orderNumber", t.status AS "orderStatus", t.total AS total, t.items AS "orderItems",
                 n.id AS "noOrderId", n.reason AS "noOrderReason", n.note AS "noOrderNote",
                 p.total AS "prevTotal", p.items AS "prevItems", p."orderDate" AS "prevDate",
                 dl.total AS "deliveredTotal", dl.items AS "deliveredItems",
                 (SELECT count(*)::int FROM rtm_orders x WHERE x."outletId" = o.id AND x.status::text IN ('PENDING', 'APPROVED')) AS "pendingOrders",
                 (SELECT min(v."visitedAt") FROM rtm_visits v WHERE v."outletId" = o.id AND v."visitedAt" >= (@day::date)::timestamp - interval '6 hours' AND v."visitedAt" < (@day::date)::timestamp + interval '18 hours') AS "firstVisit"
            FROM rtm_outlets o JOIN customers c ON c.id = o."distributorId"
            LEFT JOIN LATERAL (
              SELECT r.id, r.number, r.status::text AS status, r.total::float8 AS total,
                     (SELECT count(*)::int FROM rtm_order_lines l WHERE l."orderId" = r.id AND NOT l."isFree") AS items
                FROM rtm_orders r WHERE r."outletId" = o.id AND r."orderDate" = @day AND r.status::text <> 'CANCELLED'
               ORDER BY r."createdAt" DESC LIMIT 1) t ON true
            LEFT JOIN rtm_no_orders n ON n."outletId" = o.id AND n."orderDate" = @day
            LEFT JOIN LATERAL (
              SELECT r.id, r.total::float8 AS total, r."orderDate",
                     (SELECT count(*)::int FROM rtm_order_lines l WHERE l."orderId" = r.id AND NOT l."isFree") AS items
                FROM rtm_orders r WHERE r."outletId" = o.id AND r."orderDate" < @day AND r.status::text <> 'CANCELLED'
               ORDER BY r."orderDate" DESC, r."createdAt" DESC LIMIT 1) p ON true
            LEFT JOIN LATERAL (
              SELECT sum(d.total)::float8 AS total,
                     (SELECT count(*)::int FROM rtm_delivery_lines x JOIN rtm_deliveries y ON y.id = x."deliveryId" WHERE y."orderId" = p.id AND y.status::text <> 'CANCELLED') AS items
                FROM rtm_deliveries d WHERE d."orderId" = p.id AND d.status::text <> 'CANCELLED') dl ON true
           WHERE o."businessUnitId" = @unit AND o."isActive" AND o."approvalStatus"::text = 'APPROVED'
             AND EXISTS (SELECT 1 FROM rtm_outlet_areas a WHERE a."outletId" = o.id AND a."nodeId"::text = ANY(@nodes::text[]))
           ORDER BY o.name LIMIT 3000''', {'unit': self['businessUnitId'], 'day': day, 'nodes': under});
        double money(Object? v) => (v as num?)?.toDouble() ?? 0;
        return [
          for (final r in rows)
            SheetOutlet(
              id: r['id'] as String,
              code: r['code'] as String,
              name: r['name'] as String,
              distributor: r['distributor'] as String,
              phone: r['phone'] as String?,
              ownerName: r['ownerName'] as String?,
              address: r['address'] as String?,
              area: pathOf(r['mainNode'] as String?),
              latitude: r['latitude'] as double?,
              longitude: r['longitude'] as double?,
              orderId: r['orderId'] as String?,
              orderNumber: r['orderNumber'] as String?,
              orderStatus: r['orderStatus'] as String?,
              total: money(r['total']),
              orderItems: r['orderItems'] as int? ?? 0,
              noOrderId: r['noOrderId'] as String?,
              noOrderReason: [r['noOrderReason'], r['noOrderNote']].whereType<String>().where((s) => s.isNotEmpty).join(': ').ifEmpty,
              prevTotal: money(r['prevTotal']),
              prevItems: r['prevItems'] as int? ?? 0,
              prevDate: r['prevDate'] as DateTime?,
              deliveredTotal: money(r['deliveredTotal']),
              deliveredItems: r['deliveredItems'] as int? ?? 0,
              pendingOrders: r['pendingOrders'] as int? ?? 0,
              firstVisit: (r['firstVisit'] as DateTime?)?.toUtc().add(const Duration(hours: 6)),
            ),
        ];
      });

  /// The business unit's active No Order reasons; empty = the SR writes the reason.
  Future<List<NoOrderReason>> noOrderReasons() => _guard(() async {
        final self = await _outlets.selfRecord(db.query);
        return [
          for (final r in await db.query('''
              SELECT id, label, remarks, "isImageRequired", "isReasonRequired" FROM rtm_no_order_reasons
               WHERE "businessUnitId" = @unit AND "isActive" ORDER BY "createdAt"''', {'unit': self['businessUnitId']}))
            NoOrderReason(id: r['id'] as String, label: r['label'] as String, remarks: r['remarks'] as String?, imageRequired: r['isImageRequired'] == true, reasonRequired: r['isReasonRequired'] == true),
        ];
      });

  /// Reasons the SR can pick when Order Configuration sets none.
  static const commonNoOrderReasons = [
    'Shop closed',
    'Owner not present',
    'Enough stock',
    'No cash',
    'Price is high',
    'Buys from another company',
    'Will order next visit',
    'Old dues not cleared',
  ];

  /// The outlet, if the employee may work there and it can take orders (active, approved).
  Future<Map<String, dynamic>> checkOutlet(Query q, Map<String, dynamic> self, String outletId) async {
    final scope = await _outlets.areaScope(q, self);
    final o = (await q('''
      SELECT o.id, o.name, o.latitude::float8 AS latitude, o.longitude::float8 AS longitude, o."approvalStatus"::text AS status, o."isActive"
        FROM rtm_outlets o
       WHERE o.id = @id AND o."businessUnitId" = @unit
         AND (@all OR EXISTS (SELECT 1 FROM rtm_outlet_areas a WHERE a."outletId" = o.id AND a."nodeId"::text = ANY(@nodes::text[])))''', {
      'id': outletId,
      'unit': self['businessUnitId'],
      'all': scope.allowed == null,
      'nodes': (scope.allowed ?? const <String>{}).toList(),
    })).firstOrNull;
    if (o == null) throw OutletException('Outlet not found in your area.');
    if (o['isActive'] != true || o['status'] != 'APPROVED') throw OutletException('${o['name']} is not approved for orders yet.');
    return o;
  }

  /// Checks the phone is within [orderRadiusM] of the outlet, as taking its order needs.
  Future<OutletDistance> atOutlet(String outletId, ({double lat, double lng, double accuracy}) at) => _guard(() async {
        final q = db.query;
        final o = await checkOutlet(q, await _outlets.selfRecord(q), outletId);
        return OutletGeofence.distance(o['name'] as String, o['latitude'] as double?, o['longitude'] as double?, at);
      });

  static String _uuid() {
    final r = Random.secure();
    final b = List<int>.generate(16, (_) => r.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  /// "No Order": the SR is at the outlet and it ordered nothing today (as the ERP's
  /// markNoOrder). Logged as the SR's visit to the outlet.
  Future<void> markNoOrder(String outletId, {required ({double lat, double lng, double accuracy}) at, String? reasonId, String reason = '', Uint8List? photo}) => _guard(() async {
        await _access.need(RtmPage.order, 'create');
        final q = db.query;
        final self = await _outlets.selfRecord(q);
        if (self['isActive'] != true) throw OutletException('Your employment record is inactive. Contact HR.');
        final o = await checkOutlet(q, self, outletId);
        await checkDayRoute(q, self, outletId, o['name'] as String);
        final distance = OutletGeofence.distance(o['name'] as String, o['latitude'] as double?, o['longitude'] as double?, at);
        final day = today;
        final existing = (await q('''SELECT number FROM rtm_orders WHERE "outletId" = @id AND "orderDate" = @day AND status::text <> 'CANCELLED' LIMIT 1''', {'id': outletId, 'day': day})).firstOrNull;
        if (existing != null) throw OutletException('This outlet already has order ${existing['number']} today.');

        final written = reason.trim().length > 500 ? reason.trim().substring(0, 500) : reason.trim();
        final reasons = await noOrderReasons();
        String? label = written.isEmpty ? null : written;
        String? note;
        String? pickedId;
        // A reason of Order Configuration, or one the SR picks or writes.
        final picked = reasonId == null ? null : reasons.where((r) => r.id == reasonId).firstOrNull;
        if (reasonId != null && picked == null) throw OutletException('Pick the No Order reason again.');
        if (picked != null) {
          if (picked.reasonRequired && written.isEmpty) throw OutletException('"${picked.label}" needs a written reason.');
          pickedId = picked.id;
          label = picked.label;
          note = written.isEmpty ? null : written;
        } else if (written.isEmpty) {
          throw OutletException('Pick a reason or write why the outlet did not order.');
        }
        // The photo proves the SR was at the outlet (and only then does the No Order count).
        if (photo == null) throw OutletException('Take a photo of the outlet. A No Order needs one.');

        ({String key, String type})? file;
        {
          final type = OutletFile.sniff(photo);
          if (type == null || !type.startsWith('image/')) throw OutletException('The photo must be a PNG, JPEG or WebP image.');
          if (photo.length > maxAttachmentBytes) throw OutletException('The photo must be 5 MB or smaller.');
          if (store == null) throw OutletException('Photo upload is not set up in this app. Ask the administrator.');
          final key = 'rtm-no-orders/$outletId/${_uuid()}';
          await store!.put(key, photo);
          file = (key: key, type: type);
        }

        final text = [?label, ?note].join(': ');
        final remarks = 'No Order${text.isEmpty ? '' : ': $text'}';
        await db.inTransaction((t) async {
          await t('''
            INSERT INTO rtm_no_orders (id, "businessUnitId", "outletId", "orderDate", "srId", reason, "reasonId", note, "imageKey", "imageName", "imageType", "createdBy")
            VALUES (gen_random_uuid(), @unit, @outlet, @day, @sr, @reason, @reasonId, @note, @key, @name, @type, @by)
            ON CONFLICT ("outletId", "orderDate") DO UPDATE SET "srId" = EXCLUDED."srId", reason = EXCLUDED.reason, "reasonId" = EXCLUDED."reasonId", note = EXCLUDED.note,
                   "imageKey" = EXCLUDED."imageKey", "imageName" = EXCLUDED."imageName", "imageType" = EXCLUDED."imageType"''', {
            'unit': self['businessUnitId'],
            'outlet': outletId,
            'day': day,
            'sr': self['id'],
            'reason': label,
            'reasonId': pickedId,
            'note': note,
            'key': file?.key,
            'name': file == null ? null : 'photo',
            'type': file?.type,
            'by': _by,
          });
          await t('''
            INSERT INTO rtm_visits (id, "businessUnitId", "employeeId", "outletId", kind, "visitedAt", latitude, longitude, remarks, "accuracyM", "distanceM", "createdBy")
            VALUES (gen_random_uuid(), @unit, @employee, @outlet, 'VISIT'::"RtmVisitKind", now(), @lat, @lng, @remarks, @accuracy, @distance, @by)''', {
            'unit': self['businessUnitId'],
            'employee': self['id'],
            'outlet': outletId,
            'lat': double.parse(at.lat.toStringAsFixed(7)),
            'lng': double.parse(at.lng.toStringAsFixed(7)),
            'remarks': remarks.length > 300 ? remarks.substring(0, 300) : remarks,
            'accuracy': at.accuracy.round(),
            'distance': distance.meters,
            'by': _by,
          });
        });
        FieldDayApi.outletsChanged.value++;
      });

  /// Undoes today's No Order so the outlet is Pending again.
  Future<void> clearNoOrder(String noOrderId) => _guard(() async {
        await _access.need(RtmPage.order, 'create');
        final q = db.query;
        final self = await _outlets.selfRecord(q);
        final row = (await q('SELECT "outletId" FROM rtm_no_orders WHERE id = @id AND "businessUnitId" = @unit AND "orderDate" = @day', {'id': noOrderId, 'unit': self['businessUnitId'], 'day': today})).firstOrNull;
        if (row == null) throw OutletException("Only today's No Order can be undone.");
        await checkOutlet(q, self, row['outletId'] as String);
        await q('DELETE FROM rtm_no_orders WHERE id = @id', {'id': noOrderId});
        FieldDayApi.outletsChanged.value++;
      });
}

extension on String {
  String? get ifEmpty => isEmpty ? null : this;
}
