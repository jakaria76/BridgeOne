import '../core/database.dart';
import 'outlet_api.dart';
import 'rtm_access.dart';

/// Where a retail order stands, as the Order Report's chips group them.
enum OrderStage {
  pending('Pending'),
  partial('Partial Delivery'),
  full('Full Delivery'),
  reject('Reject');

  const OrderStage(this.label);
  final String label;
}

/// A retail order on the Order Report.
class RtmOrderRow {
  const RtmOrderRow({
    required this.id,
    required this.number,
    required this.date,
    required this.status,
    required this.outlet,
    required this.distributor,
    this.area,
    this.sr,
    this.total = 0,
    this.items = 0,
    this.orderedQty = 0,
    this.deliveredQty = 0,
    this.deliveredValue = 0,
  });
  final String id, number, status, outlet, distributor;
  final DateTime date;
  final String? area, sr;
  final double total, orderedQty, deliveredQty, deliveredValue;
  final int items;

  OrderStage get stage {
    if (status == 'REJECTED' || status == 'CANCELLED') return OrderStage.reject;
    if (status == 'COMPLETED' || (orderedQty > 0 && deliveredQty >= orderedQty)) return OrderStage.full;
    if (deliveredQty > 0 || deliveredValue > 0) return OrderStage.partial;
    return OrderStage.pending;
  }

  String get statusLabel => switch (status) { 'PENDING' => 'Pending', 'APPROVED' => 'Approved', 'COMPLETED' => 'Completed', 'REJECTED' => 'Rejected', 'CANCELLED' => 'Cancelled', _ => status };
}

/// A line of a retail order.
typedef RtmOrderLine = ({String item, double qty, double deliveredQty, double rate, double amount, bool free});

/// Quick Access › Order Report: the retail orders of a Base Point › Route › Market From – To,
/// for those who may view Retail Order; an SR sees only their own Base Points.
class RtmOrderReportApi {
  RtmOrderReportApi(this.db, {required this.userId, this.now});
  final Database db;
  final String userId;
  final DateTime? now;

  late final _access = RtmAccess(db, userId);
  late final _outlets = OutletApi(db, userId: userId, userName: '');

  DateTime get today {
    final l = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 6));
    return DateTime(l.year, l.month, l.day);
  }

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DbException catch (e) {
      throw OutletException(e.message);
    }
  }

  static String _day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// The orders of [nodeId] (null: the whole area the login sees) From – To, newest first.
  Future<List<RtmOrderRow>> orders({String? nodeId, required DateTime from, required DateTime to}) => _guard(() async {
        await _access.need(RtmPage.order, 'view');
        if (to.isBefore(from)) throw OutletException('To Date must be on or after From Date.');
        if (to.difference(from).inDays > 366) throw OutletException('Pick at most one year.');
        final q = db.query;
        final self = await _outlets.selfRecord(q);
        final scope = await _outlets.areaScope(q, self);
        final byId = {for (final n in scope.nodes) n['id'] as String: n};
        if (nodeId != null && (!byId.containsKey(nodeId) || (scope.allowed != null && !scope.allowed!.contains(nodeId)))) throw OutletException('Unknown base point, route or market.');
        bool below(String id) {
          for (var n = byId[id]; n != null; n = n['parentId'] == null ? null : byId[n['parentId']]) {
            if (n['id'] == nodeId) return true;
          }
          return false;
        }

        final List<String>? nodes = nodeId == null ? scope.allowed?.toList() : [for (final id in byId.keys) if (below(id) && (scope.allowed == null || scope.allowed!.contains(id))) id];
        String? pathOf(String? id) {
          final names = <String>[];
          for (var n = id == null ? null : byId[id]; n != null && names.length < 3; n = n['parentId'] == null ? null : byId[n['parentId']]) {
            names.insert(0, n['name'] as String);
            if (scope.bases.contains(n['id'])) break;
          }
          return names.isEmpty ? null : names.join(' › ');
        }

        final rows = await q('''
          SELECT d.id::text AS id, d.number, d."orderDate", d.status::text AS status, d.total::float8 AS total,
                 o.code || ' · ' || o.name AS outlet, c.name AS distributor, e.name AS sr, e."employeeCode" AS "srCode",
                 (SELECT a."nodeId"::text FROM rtm_outlet_areas a WHERE a."outletId" = o.id ORDER BY a."lineNo" LIMIT 1) AS node,
                 (SELECT count(*) FILTER (WHERE NOT l."isFree") FROM rtm_order_lines l WHERE l."orderId" = d.id)::int AS items,
                 (SELECT coalesce(sum(l.qty), 0) FROM rtm_order_lines l WHERE l."orderId" = d.id)::float8 AS qty,
                 (SELECT coalesce(sum(l."deliveredQty"), 0) FROM rtm_order_lines l WHERE l."orderId" = d.id)::float8 AS delivered,
                 (SELECT coalesce(sum(v.total), 0) FROM rtm_deliveries v WHERE v."orderId" = d.id AND v.status::text <> 'CANCELLED')::float8 AS "deliveredValue"
            FROM rtm_orders d JOIN rtm_outlets o ON o.id = d."outletId" JOIN customers c ON c.id = d."distributorId" LEFT JOIN employees e ON e.id = d."srId"
           WHERE d."businessUnitId" = @unit AND d."orderDate" BETWEEN @from::date AND @to::date
             AND (@all OR EXISTS (SELECT 1 FROM rtm_outlet_areas a WHERE a."outletId" = o.id AND a."nodeId"::text = ANY(@nodes::text[])))
           ORDER BY d."orderDate" DESC, d."createdAt" DESC LIMIT 3000''', {
          'unit': self['businessUnitId'],
          'from': _day(from),
          'to': _day(to),
          'all': nodes == null,
          'nodes': nodes ?? const <String>[],
        });
        return [
          for (final r in rows)
            RtmOrderRow(
              id: r['id'] as String,
              number: r['number'] as String,
              date: r['orderDate'] as DateTime,
              status: r['status'] as String,
              outlet: r['outlet'] as String,
              distributor: r['distributor'] as String,
              area: pathOf(r['node'] as String?),
              sr: r['sr'] == null ? null : '${r['sr']} (${r['srCode']})',
              total: (r['total'] as num?)?.toDouble() ?? 0,
              items: (r['items'] as num?)?.toInt() ?? 0,
              orderedQty: (r['qty'] as num?)?.toDouble() ?? 0,
              deliveredQty: (r['delivered'] as num?)?.toDouble() ?? 0,
              deliveredValue: (r['deliveredValue'] as num?)?.toDouble() ?? 0,
            ),
        ];
      });

  /// The lines of order [orderId].
  Future<List<RtmOrderLine>> lines(String orderId) => _guard(() async {
        await _access.need(RtmPage.order, 'view');
        final self = await _outlets.selfRecord(db.query);
        return [
          for (final r in await db.query('''
              SELECT i.code || ' · ' || i.name AS item, l.qty::float8 AS qty, l."deliveredQty"::float8 AS delivered, l.rate::float8 AS rate,
                     (l.amount - l.discount)::float8 AS amount, l."isFree" AS free
                FROM rtm_order_lines l JOIN rtm_orders d ON d.id = l."orderId" JOIN items i ON i.id = l."itemId"
               WHERE d.id::text = @id AND d."businessUnitId" = @unit ORDER BY l."isFree", i.name''', {'id': orderId, 'unit': self['businessUnitId']}))
            (
              item: r['item'] as String,
              qty: (r['qty'] as num?)?.toDouble() ?? 0,
              deliveredQty: (r['delivered'] as num?)?.toDouble() ?? 0,
              rate: (r['rate'] as num?)?.toDouble() ?? 0,
              amount: (r['amount'] as num?)?.toDouble() ?? 0,
              free: r['free'] == true,
            ),
        ];
      });
}
