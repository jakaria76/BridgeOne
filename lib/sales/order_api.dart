import 'dart:math' as math;
import 'dart:typed_data';

import '../approvals/approval_engine.dart' show featureAliases;
import '../core/cloudinary.dart';
import '../core/database.dart';
import '../rtm/outlet_api.dart' show OutletFile;
import 'quotation_api.dart' show QuotationItem, QuotationMasters, QuotationApi, Category;
import 'sales_access.dart';
import 'sales_pricing.dart';

export 'sales_access.dart' show SalesException, SalesScope;
export 'sales_pricing.dart' show ResolvedPrice, round2;

/// Sales › Sales Order, ported from the ERP's order service (features/sales/orders:
/// order.service.ts, order.schema.ts, lib/order-totals.ts, lib/packing.ts), with its pricing,
/// credit rules (lib/receivables.ts, masters openOrderValue / getCustomerCredit) and numbering
/// (lib/sequence.ts salesOrderNumber): an order saved here goes to Multilayer Approval as
/// Pending, held for credit exactly as the website would hold it.
class SalesOrderApi {
  SalesOrderApi(this.db, {required this.userId, Query? query, this.now, this.store})
      : _access = SalesAccess(db, userId: userId, query: query),
        _tx = query;
  final Database db;
  final String userId;
  final SalesAccess _access;

  /// A transaction the caller runs this in (the check tool rolls one back); saves open their own otherwise.
  final Query? _tx;

  /// A fixed "now" for checks; the clock otherwise.
  final DateTime? now;

  /// Where attachments go (the ERP's file store); null when the app has no Cloudinary settings.
  final CloudinaryStore? store;

  static const page = '/sales/orders';
  static const listLimit = 1000;

  /// Pending orders (rejected ones too) may be edited; editing sends them to approval again.
  static const editableStatuses = ['DRAFT', 'PENDING_APPROVAL'];
  static const maxLines = 300;
  static const maxAmount = 999999999999.0;

  static const orderTypes = ['SALES', 'SAMPLE', 'GIFT', 'RND', 'WARRANTY', 'REPLACEMENT', 'SERVICE', 'MOCK_UP', 'OPENING', 'PROJECT'];
  static const orderTypeLabels = {
    'SALES': 'Sales',
    'SAMPLE': 'Sample',
    'GIFT': 'Gift',
    'RND': 'R&D',
    'WARRANTY': 'Warranty',
    'REPLACEMENT': 'Replacement',
    'SERVICE': 'Service',
    'MOCK_UP': 'Mock Up',
    'OPENING': 'Opening',
    'PROJECT': 'Project',
    'EXPORT': 'Export',
  };
  static const paymentMethods = ['CASH', 'CREDIT', 'BANK', 'CHEQUE', 'MOBILE_BANKING'];
  static const paymentMethodLabels = {'CASH': 'Cash', 'CREDIT': 'Credit', 'BANK': 'Bank', 'CHEQUE': 'Cheque', 'MOBILE_BANKING': 'Mobile Banking'};

  /// What the list shows (the ERP's ORDER_VIEW_STATUS_LABELS).
  static const viewStatusLabels = {
    'PENDING': 'Pending',
    'IN_REVIEW': 'In Review',
    'IN_PROGRESS': 'In Progress',
    'APPROVED_OPEN': 'Approved',
    'APPROVED_PARTIAL': 'Approved & Partially Delivered',
    'DELIVERED': 'Completed',
    'CLOSED': 'Closed',
    'CLOSED_PARTIAL': 'Closed & Partially Delivered',
    'REJECTED': 'Rejected',
    'CANCELLED': 'Cancelled',
  };
  static const holdReasonLabels = {'CREDIT_LIMIT_EXCEEDED': 'Credit limit exceeded', 'OVERDUE_BALANCE': 'Overdue balance', 'APPROVAL_PIPELINE': 'Approval pipeline'};

  DateTime get today {
    final n = now ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Sales Order');

  // ── List and detail ────────────────────────────────────────────────────────

  /// The orders this login may see, newest first, with the list's status (the ERP's listOrders).
  Future<List<OrderRow>> list(SalesScope scope, {String search = '', String? officeId, DateTime? from, DateTime? to}) => SalesAccess.guard(() async {
    final term = search.trim();
    final p = <String, Object?>{'unit': scope.unit.id, 'offices': scope.officeAccess, 'office': officeId, 'term': '%$term%', 'from': from == null ? null : salesDay(from), 'to': to == null ? null : salesDay(to), ...scope.areaParams};
    final filters = [
      if (officeId != null) scope.canSeeOffice(officeId) ? 's."officeId" = @office::uuid' : 'FALSE' else if (scope.officeAccess != null) 's."officeId"::text = ANY(@offices::text[])',
      if (from != null) 's."orderDate" >= @from::date',
      if (to != null) 's."orderDate" <= @to::date',
      if (term.isNotEmpty) '(s.number ILIKE @term OR s."refCustomerPo" ILIKE @term OR s."refProjectOutlet" ILIKE @term OR c.name ILIKE @term OR c.code ILIKE @term)',
    ];
    final rows = await _access.q(
      '''
      SELECT s.id::text AS id, s.number, s.status::text AS status, s."holdReason"::text AS hold, s."orderDate"::text AS date, s."salesTotal"::float8 AS total,
             s."submittedAt", c.name AS customer, c.code, sp.name AS "salesPerson", o.name AS office,
             EXISTS (SELECT 1 FROM sales_order_lines l WHERE l."orderId" = s.id AND l."deliveredQty" > 0) AS delivered,
             EXISTS (SELECT 1 FROM sales_order_events e WHERE e."orderId" = s.id AND e.action = 'CLOSED') AS closed
        FROM sales_orders s JOIN customers c ON c.id = s."customerId" JOIN offices o ON o.id = s."officeId" LEFT JOIN sales_persons sp ON sp.id = s."salesPersonId"
       WHERE s."businessUnitId" = @unit::uuid AND ${scope.areaSql('c')} ${filters.map((f) => 'AND $f').join(' ')}
       ORDER BY s."orderDate" DESC, s.number DESC
       LIMIT $listLimit''',
      p,
    );
    final waiting = [for (final r in rows) if (r['status'] == 'PENDING_APPROVAL') (id: r['id'] as String, submittedAt: r['submittedAt'] as DateTime?)];
    final kinds = await _pendingKinds(waiting);
    final rejected = await _rejectedDrafts([for (final r in rows) if (r['status'] == 'DRAFT') r['id'] as String]);
    return [
      for (final r in rows)
        OrderRow(
          id: r['id'] as String,
          number: r['number'] as String,
          status: r['status'] as String,
          viewStatus: viewStatusOf(r['status'] as String, delivered: r['delivered'] == true, closedByHand: r['closed'] == true, pending: kinds[r['id']], rejected: rejected.contains(r['id'])),
          holdReason: r['hold'] as String?,
          date: DateTime.parse(r['date'] as String),
          customer: r['customer'] as String,
          customerCode: r['code'] as String,
          salesPerson: r['salesPerson'] as String?,
          office: r['office'] as String,
          total: (r['total'] as num).toDouble(),
        ),
    ];
  });

  /// Where each order waiting in Multilayer Approval stands: a stage approved this round =
  /// In Progress; a review note since it was sent = In Review; else Pending.
  Future<Map<String, String>> _pendingKinds(List<({String id, DateTime? submittedAt})> orders) async {
    if (orders.isEmpty) return const {};
    final ids = {'ids': [for (final o in orders) o.id]};
    final stages = await _access.q(
      '''SELECT "documentId" AS id, status, COALESCE(array_length("approvedUserIds", 1), 0) AS approvers FROM document_approvals WHERE feature = 'Sales Order' AND "documentId" = ANY(@ids::text[])''',
      ids,
    );
    final reviews = await _access.q('''SELECT "orderId"::text AS id, "createdAt" AS at FROM sales_order_events WHERE action = 'REVIEWED' AND "orderId"::text = ANY(@ids::text[])''', ids);
    return {
      for (final o in orders)
        o.id: () {
          final trail = [for (final s in stages) if (s['id'] == o.id) s];
          // A rejected round's rows are stale: the next approval starts over.
          final live = trail.any((s) => s['status'] == 'REJECTED') ? const <Map<String, dynamic>>[] : trail;
          if (live.any((s) => s['status'] == 'APPROVED' || (s['approvers'] as int) > 0)) return 'IN_PROGRESS';
          final reviewed = reviews.any((r) => r['id'] == o.id && (o.submittedAt == null || !(r['at'] as DateTime).isBefore(o.submittedAt!)));
          return reviewed ? 'IN_REVIEW' : 'PENDING';
        }(),
    };
  }

  /// Drafts whose latest step was a rejection: the list shows them as Rejected.
  Future<Set<String>> _rejectedDrafts(List<String> ids) async {
    if (ids.isEmpty) return const {};
    final rows = await _access.q(
      '''SELECT DISTINCT ON ("orderId") "orderId"::text AS id, action FROM sales_order_events WHERE "orderId"::text = ANY(@ids::text[]) ORDER BY "orderId", "createdAt" DESC''',
      {'ids': ids},
    );
    return {for (final r in rows) if (r['action'] == 'REJECTED') r['id'] as String};
  }

  /// The list's status of a stored order (the ERP's viewStatusOf).
  static String viewStatusOf(String status, {required bool delivered, required bool closedByHand, String? pending, bool rejected = false}) => switch (status) {
        'DRAFT' => rejected ? 'REJECTED' : 'PENDING',
        'PENDING_APPROVAL' => pending ?? 'PENDING',
        'APPROVED' => delivered ? 'APPROVED_PARTIAL' : 'APPROVED_OPEN',
        'COMPLETED' => closedByHand ? (delivered ? 'CLOSED_PARTIAL' : 'CLOSED') : 'DELIVERED',
        _ => 'CANCELLED',
      };

  /// One order with its lines and history; null if this login may not see it.
  Future<OrderDetail?> detail(SalesScope scope, String id) => SalesAccess.guard(() async {
    final h = await _access.one(
      '''
      SELECT s.id::text AS id, s.number, s.status::text AS status, s."holdReason"::text AS hold, s."officeId"::text AS "officeId", o.name AS office,
             c.name AS customer, c.code, c.phone, sp.name AS "salesPerson", pl.name AS "priceList", q.number AS quotation,
             s."orderType"::text AS "orderType", s."paymentMethod"::text AS "paymentMethod", s."orderDate"::text AS date, s."expectedDeliveryDate"::text AS "deliveryDate",
             s."priceIncludesVat", s."shippingAddress", s."contactPerson", s."referredBy", s."refCustomerPo", s."refInvoice", s."refProjectOutlet", s."paymentTermDays", s."dueLimit"::float8 AS "dueLimit",
             s.remarks, s.terms, s."totalQty"::float8 AS qty, s."itemsTotal"::float8 AS items, s."itemsBase"::float8 AS base, s."vatAmount"::float8 AS vat, s."aitAmount"::float8 AS ait,
             s."discountAmount"::float8 AS discount, s."deliveryCharge"::float8 AS delivery, s."unloadingCharge"::float8 AS unloading, s."salesTotal"::float8 AS total, s."submittedAt",
             EXISTS (SELECT 1 FROM sales_order_lines l WHERE l."orderId" = s.id AND l."deliveredQty" > 0) AS delivered,
             EXISTS (SELECT 1 FROM sales_order_events e WHERE e."orderId" = s.id AND e.action = 'CLOSED') AS closed
        FROM sales_orders s JOIN customers c ON c.id = s."customerId" JOIN offices o ON o.id = s."officeId"
        LEFT JOIN sales_persons sp ON sp.id = s."salesPersonId" LEFT JOIN price_lists pl ON pl.id = s."priceListId" LEFT JOIN sales_quotations q ON q.id = s."quotationId"
       WHERE s.id = @id::uuid AND s."businessUnitId" = @unit::uuid AND ${scope.areaSql('c')}''',
      {'id': id, 'unit': scope.unit.id, ...scope.areaParams},
    );
    if (h == null || !scope.canSeeOffice(h['officeId'] as String)) return null;
    final lines = await _access.q(
      '''
      SELECT i.code, i.name, l.uom, l."altUom", l."altUomFactor"::float8 AS "altUomFactor", l.qty::float8 AS qty, l."deliveredQty"::float8 AS delivered, l."unitPrice"::float8 AS rate,
             l."discountPercent"::float8 AS disc, l."vatPercent"::float8 AS vat, l."aitPercent"::float8 AS ait, l."lineTotal"::float8 AS total
        FROM sales_order_lines l JOIN items i ON i.id = l."itemId" WHERE l."orderId" = @id::uuid ORDER BY l."lineNo"''',
      {'id': id},
    );
    final events = await _access.q(
      '''
      SELECT e.action, e."toStatus"::text AS "to", e.remarks, e."createdAt" AS at, u.name AS actor
        FROM sales_order_events e LEFT JOIN users u ON u.id::text = e."actorId" WHERE e."orderId" = @id::uuid ORDER BY e."createdAt" DESC''',
      {'id': id},
    );
    final pending = h['status'] == 'PENDING_APPROVAL' ? (await _pendingKinds([(id: id, submittedAt: h['submittedAt'] as DateTime?)]))[id] : null;
    final rejected = h['status'] == 'DRAFT' && (await _rejectedDrafts([id])).contains(id);
    return OrderDetail(
      id: h['id'] as String,
      number: h['number'] as String,
      status: h['status'] as String,
      viewStatus: viewStatusOf(h['status'] as String, delivered: h['delivered'] == true, closedByHand: h['closed'] == true, pending: pending, rejected: rejected),
      holdReason: h['hold'] as String?,
      office: h['office'] as String,
      customer: h['customer'] as String,
      customerCode: h['code'] as String,
      customerPhone: h['phone'] as String?,
      salesPerson: h['salesPerson'] as String?,
      priceList: h['priceList'] as String?,
      quotation: h['quotation'] as String?,
      orderType: h['orderType'] as String,
      paymentMethod: h['paymentMethod'] as String,
      date: DateTime.parse(h['date'] as String),
      deliveryDate: DateTime.parse(h['deliveryDate'] as String),
      priceIncludesVat: h['priceIncludesVat'] == true,
      shippingAddress: h['shippingAddress'] as String?,
      contactPerson: h['contactPerson'] as String?,
      referredBy: h['referredBy'] as String?,
      refCustomerPo: h['refCustomerPo'] as String?,
      refInvoice: h['refInvoice'] as String?,
      refProjectOutlet: h['refProjectOutlet'] as String?,
      paymentTermDays: h['paymentTermDays'] as int,
      remarks: h['remarks'] as String?,
      terms: h['terms'] as String?,
      totals: OrderTotals(
        lines: const [],
        totalQty: (h['qty'] as num).toDouble(),
        itemsTotal: (h['items'] as num).toDouble(),
        itemsBase: (h['base'] as num).toDouble(),
        vatAmount: (h['vat'] as num).toDouble(),
        aitAmount: (h['ait'] as num).toDouble(),
        discountAmount: (h['discount'] as num).toDouble(),
        deliveryCharge: (h['delivery'] as num).toDouble(),
        unloadingCharge: (h['unloading'] as num).toDouble(),
        salesTotal: (h['total'] as num).toDouble(),
      ),
      lines: [
        for (final l in lines)
          OrderLineView(
            code: l['code'] as String,
            name: l['name'] as String,
            uom: l['uom'] as String,
            altUom: l['altUom'] as String?,
            altUomFactor: (l['altUomFactor'] as num?)?.toDouble(),
            qty: (l['qty'] as num).toDouble(),
            delivered: (l['delivered'] as num).toDouble(),
            rate: (l['rate'] as num).toDouble(),
            discountPercent: (l['disc'] as num).toDouble(),
            vatPercent: (l['vat'] as num).toDouble(),
            aitPercent: (l['ait'] as num).toDouble(),
            total: (l['total'] as num).toDouble(),
          ),
      ],
      events: [
        for (final e in events) (action: e['action'] as String, toStatus: e['to'] as String, remarks: e['remarks'] as String?, at: (e['at'] as DateTime).toLocal(), actor: e['actor'] as String?),
      ],
    );
  });

  // ── Form masters ───────────────────────────────────────────────────────────

  /// Items, categories and item types (as on the quotation form), plus the Standard Price
  /// types, the territories that have customers here, and the unit's default order terms.
  Future<OrderMasters> masters(SalesScope scope) => SalesAccess.guard(() async {
    final base = await QuotationApi(db, userId: userId, query: _tx).masters(scope);
    final unit = {'unit': scope.unit.id, ...scope.areaParams};
    final lists = await _access.q('SELECT id::text AS id, name FROM price_lists WHERE "businessUnitId" = @unit::uuid', unit);
    final byName = {for (final l in lists) (l['name'] as String).trim().toLowerCase(): l};
    final priceTypes = [
      for (final name in standardPriceTypes)
        if (byName[name.toLowerCase()] case final l?) (id: l['id'] as String, name: l['name'] as String),
    ];
    final territories = await _access.q(
      '''
      SELECT DISTINCT a.id::text AS id, a.name FROM sales_areas a JOIN customers c ON c."territoryId" = a.id
       WHERE a."businessUnitId" = @unit::uuid AND c."isActive" AND ${scope.areaSql('c')} ORDER BY a.name''',
      unit,
    );
    final terms = await _access.q(
      '''
      SELECT t.content, t."isDefault" FROM terms_conditions t
       WHERE t."businessUnitId" = @unit::uuid AND t.domain::text = 'SALES'
         AND EXISTS (SELECT 1 FROM term_applicability a WHERE a."termId" = t.id AND a."documentType"::text = 'SALES_ORDER')
       ORDER BY t."sortOrder"''',
      unit,
    );
    final persons = await _access.q('SELECT id::text AS id, name, designation FROM sales_persons WHERE "businessUnitId" = @unit::uuid AND "isActive" ORDER BY name', unit);
    return OrderMasters(
      base: base,
      priceTypes: priceTypes,
      territories: [for (final t in territories) (id: t['id'] as String, name: t['name'] as String)],
      salesPersons: [for (final s in persons) (id: s['id'] as String, name: s['name'] as String, designation: s['designation'] as String?)],
      terms: [for (final (i, t) in terms.where((t) => t['isDefault'] == true).indexed) '${i + 1}. ${t['content']}'].join('\n'),
      termChoices: [for (final t in terms) (text: (t['content'] as String).trim(), isDefault: t['isDefault'] == true)],
    );
  });

  /// Active customers of the unit in this login's sales area (in [territoryId] when given), A–Z:
  /// the first 50, or those whose name, code or phone has [search]. Each brings its sales force
  /// (its own, else its base point's in Sales Setup), ship-to addresses and credit days.
  Future<List<OrderCustomer>> customers(SalesScope scope, {String search = '', String? territoryId}) => _customers(scope, search: search, territoryId: territoryId);

  /// One customer as the picker gives it; null when it is off or outside this login's sales area.
  Future<OrderCustomer?> customer(SalesScope scope, String id) async => (await _customers(scope, id: id)).firstOrNull;

  Future<List<OrderCustomer>> _customers(SalesScope scope, {String search = '', String? territoryId, String? id, bool activeOnly = true}) => SalesAccess.guard(() async {
    final term = search.trim();
    final rows = await _access.q(
      '''
      SELECT c.id::text AS id, c.code, c.name, c.phone, c."billingContactNo", c."contactPerson", c.address, c."creditDays", c."creditLimit"::float8 AS "creditLimit",
             c."salesPersonId"::text AS "salesPersonId", c."basePointId"::text AS "basePointId", a.name AS territory
        FROM customers c LEFT JOIN sales_areas a ON a.id = c."territoryId"
       WHERE c."businessUnitId" = @unit::uuid ${activeOnly ? 'AND c."isActive"' : ''} AND ${scope.areaSql('c')}
             ${id == null ? '' : 'AND c.id = @id::uuid'}
             ${territoryId == null ? '' : 'AND c."territoryId" = @territory::uuid'}
             ${term.isEmpty ? '' : 'AND (c.name ILIKE @term OR c.code ILIKE @term OR c.phone ILIKE @term)'}
       ORDER BY c.name LIMIT 50''',
      {'unit': scope.unit.id, 'term': '%$term%', 'territory': territoryId, 'id': ?id, ...scope.areaParams},
    );
    if (rows.isEmpty) return const [];
    final addresses = await _access.q(
      'SELECT id::text AS id, "customerId"::text AS customer, label, address, "isDefault" FROM customer_addresses WHERE "customerId"::text = ANY(@ids::text[]) ORDER BY "sortOrder", label',
      {'ids': [for (final r in rows) r['id'] as String]},
    );
    final areaRep = await _areaSalesPersons(scope.unit.id);
    return [
      for (final r in rows)
        OrderCustomer(
          id: r['id'] as String,
          code: r['code'] as String,
          name: r['name'] as String,
          phone: r['phone'] as String?,
          billingContactNo: r['billingContactNo'] as String?,
          contactPerson: r['contactPerson'] as String?,
          address: r['address'] as String?,
          creditDays: r['creditDays'] as int,
          territory: r['territory'] as String?,
          salesPersonId: r['salesPersonId'] as String? ?? (r['basePointId'] == null ? null : areaRep(r['basePointId'] as String)),
          addresses: [
            for (final a in addresses)
              if (a['customer'] == r['id']) (id: a['id'] as String, label: a['label'] as String, address: a['address'] as String, isDefault: a['isDefault'] == true),
          ],
        ),
    ];
  });

  /// The sales person of a Sales Setup node: the first active one on it, else on the nearest node above.
  Future<String? Function(String nodeId)> _areaSalesPersons(String unit) async {
    final nodes = await _access.q('SELECT id::text AS id, "parentId"::text AS parent FROM sales_territory_nodes WHERE "businessUnitId" = @unit::uuid', {'unit': unit});
    final persons = await _access.q(
      'SELECT id::text AS id, "territoryNodeId"::text AS node FROM sales_persons WHERE "businessUnitId" = @unit::uuid AND "isActive" AND "territoryNodeId" IS NOT NULL ORDER BY name',
      {'unit': unit},
    );
    final parentOf = {for (final n in nodes) n['id'] as String: n['parent'] as String?};
    final personAt = <String, String>{};
    for (final p in persons) {
      personAt.putIfAbsent(p['node'] as String, () => p['id'] as String);
    }
    return (nodeId) {
      String? at = nodeId;
      for (var depth = 0; at != null && depth < 20; depth++) {
        if (personAt[at] case final id?) return id;
        at = parentOf[at];
      }
      return null;
    };
  }

  /// The customer's credit as of today (the ERP's getCustomerCredit): limit, outstanding,
  /// overdue, open orders, and what is still available.
  Future<CustomerCredit> credit(SalesScope scope, String customerId) => SalesAccess.guard(() => _credit(_access.q, scope.unit.id, customerId));

  Future<CustomerCredit> _credit(Query q, String unit, String customerId, {String? excludeOrderId}) async {
    final c = (await q('SELECT "creditLimit"::float8 AS "limit" FROM customers WHERE id = @id::uuid', {'id': customerId})).firstOrNull;
    final balance = await _balance(q, unit, customerId);
    final open = await _openOrderValue(q, customerId, excludeOrderId: excludeOrderId);
    final limit = (c?['limit'] as num?)?.toDouble();
    return CustomerCredit(creditLimit: limit, outstanding: balance.outstanding, overdue: balance.overdue, openOrders: open, available: limit == null ? null : round2(limit - balance.outstanding - open));
  }

  /// The customer's receivable as of today, aged first-in-first-out (the ERP's customerBalances).
  Future<({double overdue, double outstanding})> _balance(Query q, String unit, String customerId) async {
    final r = (await q(
      '''
      SELECT COALESCE(SUM(CASE WHEN d."dueDate" < @day::date THEN d."totalAmount" END), 0)::float8 AS "pastDue",
             COALESCE(SUM(CASE WHEN d."dueDate" = @day::date THEN d."totalAmount" END), 0)::float8 AS "dueToday",
             COALESCE(SUM(CASE WHEN d."dueDate" > @day::date THEN d."totalAmount" END), 0)::float8 AS "notYetDue",
             COUNT(*)::int AS n,
             (SELECT COALESCE(SUM(amount), 0) FROM sales_collections WHERE "businessUnitId" = @unit::uuid AND status::text = 'SUBMITTED' AND "customerId" = @c::uuid AND "collectionDate" <= @day::date)::float8 AS collected,
             (SELECT COALESCE(SUM("totalAmount"), 0) FROM sales_returns WHERE "businessUnitId" = @unit::uuid AND status::text = 'SUBMITTED' AND "customerId" = @c::uuid AND "returnDate" <= @day::date)::float8 AS returned
        FROM sales_deliveries d
       WHERE d."businessUnitId" = @unit::uuid AND d.status::text = 'SUBMITTED' AND d."customerId" = @c::uuid AND d."deliveryDate" <= @day::date''',
      {'unit': unit, 'c': customerId, 'day': salesDay(today)},
    ))
        .single;
    // Only customers with deliveries have a balance.
    if ((r['n'] as int) == 0) return (overdue: 0.0, outstanding: 0.0);
    final pastDue = (r['pastDue'] as num).toDouble(), dueToday = (r['dueToday'] as num).toDouble(), notYetDue = (r['notYetDue'] as num).toDouble();
    final credits = (r['collected'] as num).toDouble() + (r['returned'] as num).toDouble();
    final overdue = math.max(0.0, pastDue - credits);
    final total = math.max(0.0, pastDue + dueToday + notYetDue - credits);
    return (overdue: round2(overdue), outstanding: round2(round2(overdue) + round2(total - overdue)));
  }

  /// Undelivered value of the customer's submitted orders, pro rata by remaining quantity.
  Future<double> _openOrderValue(Query q, String customerId, {String? excludeOrderId}) async {
    final rows = await q(
      '''
      SELECT s."salesTotal"::float8 AS total, COALESCE(SUM(l.qty), 0)::float8 AS qty, COALESCE(SUM(l.qty - l."deliveredQty"), 0)::float8 AS remaining
        FROM sales_orders s LEFT JOIN sales_order_lines l ON l."orderId" = s.id
       WHERE s."customerId" = @c::uuid AND s.status::text IN ('PENDING_APPROVAL', 'APPROVED') ${excludeOrderId == null ? '' : 'AND s.id <> @x::uuid'}
       GROUP BY s.id''',
      {'c': customerId, 'x': excludeOrderId},
    );
    var total = 0.0;
    for (final r in rows) {
      final qty = (r['qty'] as num).toDouble();
      total += qty > 0 ? (r['total'] as num).toDouble() * (r['remaining'] as num).toDouble() / qty : 0;
    }
    return round2(total);
  }

  /// The Sales Config rate of each item for the customer at the price type (read-only on the form, as in the ERP).
  Future<Map<String, ResolvedPrice>> rates(SalesScope scope, {required String officeId, required String customerId, String? priceListId, required Map<String, double> qtyOf}) => SalesAccess.guard(() async {
    final pricing = SalesPricing(_access.q);
    final cs = await pricing.customer(scope.unit.id, customerId, priceListId: priceListId);
    return pricing.prices(unit: scope.unit.id, officeId: officeId, customerId: customerId, cs: cs, date: today, qtyOf: qtyOf);
  });

  /// The item's stock in the office's warehouse (the first by name, as the ERP's form picks it)
  /// and what submitted orders still wait for; stock is null with "Hide Stock In Sales".
  Future<({double? stock, double pending})> itemPosition(SalesScope scope, String officeId, String itemId) => SalesAccess.guard(() async {
    final r = (await _access.q(
      '''
      SELECT (SELECT COALESCE(SUM(s.qty), 0) FROM stock_entries s WHERE s."itemId" = @item::uuid
                AND s."warehouseId" = (SELECT id FROM warehouses WHERE "officeId" = @office::uuid ORDER BY name LIMIT 1))::float8 AS stock,
             EXISTS (SELECT 1 FROM warehouses WHERE "officeId" = @office::uuid) AS "hasWarehouse",
             (SELECT COALESCE(SUM(l.qty - l."deliveredQty"), 0) FROM sales_order_lines l JOIN sales_orders o ON o.id = l."orderId"
               WHERE l."itemId" = @item::uuid AND o.status::text IN ('PENDING_APPROVAL', 'APPROVED'))::float8 AS pending''',
      {'item': itemId, 'office': officeId},
    ))
        .single;
    return (stock: scope.hideStock || r['hasWarehouse'] != true ? null : round3((r['stock'] as num).toDouble()), pending: round3((r['pending'] as num).toDouble()));
  });

  /// Approved quotations of the office (and customer) still valid today: "Order From Quotation".
  Future<List<({String id, String number, String customerId, String customer, double total})>> openQuotations(SalesScope scope, {required String officeId, String? customerId}) => SalesAccess.guard(() async {
    final rows = await _access.q(
      '''
      SELECT q.id::text AS id, q.number, q."customerId"::text AS "customerId", c.name AS customer, q."grandTotal"::float8 AS total
        FROM sales_quotations q JOIN customers c ON c.id = q."customerId"
       WHERE q."businessUnitId" = @unit::uuid AND q."officeId" = @office::uuid AND q.status::text = 'SUBMITTED' AND q."validTill" >= @day::date AND ${scope.areaSql('c')}
             ${customerId == null ? '' : 'AND q."customerId" = @customer::uuid'}
       ORDER BY q."quotationDate" DESC, q.number DESC LIMIT 200''',
      {'unit': scope.unit.id, 'office': officeId, 'day': salesDay(today), 'customer': customerId, ...scope.areaParams},
    );
    return [for (final r in rows) (id: r['id'] as String, number: r['number'] as String, customerId: r['customerId'] as String, customer: r['customer'] as String, total: (r['total'] as num).toDouble())];
  });

  /// A quotation's lines and settings, to start an order from it.
  Future<({bool includingVat, List<({String itemId, double qty, double rate, double discountPercent, double vatPercent, double aitPercent})> lines})> quotationLines(String quotationId) =>
      SalesAccess.guard(() async {
        final h = (await _access.q('SELECT "includingVat" FROM sales_quotations WHERE id = @id::uuid', {'id': quotationId})).single;
        final lines = await _access.q(
          'SELECT "itemId"::text AS item, qty::float8 AS qty, rate::float8 AS rate, "discountPercent"::float8 AS disc, "vatPercent"::float8 AS vat, "aitPercent"::float8 AS ait FROM sales_quotation_lines WHERE "quotationId" = @id::uuid ORDER BY "lineNo"',
          {'id': quotationId},
        );
        return (
          includingVat: h['includingVat'] == true,
          lines: [
            for (final l in lines)
              (itemId: l['item'] as String, qty: (l['qty'] as num).toDouble(), rate: (l['rate'] as num).toDouble(), discountPercent: (l['disc'] as num).toDouble(), vatPercent: (l['vat'] as num).toDouble(), aitPercent: (l['ait'] as num).toDouble()),
          ],
        );
      });

  // ── Save ───────────────────────────────────────────────────────────────────

  /// What placing [input] would store: offers applied, minimum prices checked, totals, and the
  /// credit hold it would get. Throws a [SalesException] the way the ERP would.
  Future<PreparedOrder> preview(SalesScope scope, OrderInput input, {String? orderId}) => SalesAccess.guard(() => _prepare(_access.q, scope, input, orderId: orderId));

  /// A pending order as its form edits it (the ERP's fromOrder), with the version the edit starts from.
  Future<OrderForEdit?> forEdit(SalesScope scope, String id) => SalesAccess.guard(() async {
    final h = await _access.one(
      '''
      SELECT s.id::text AS id, s.number, s.status::text AS status, s."officeId"::text AS "officeId", s."customerId"::text AS "customerId", s."salesPersonId"::text AS "salesPersonId",
             s."quotationId"::text AS "quotationId", q.number AS quotation, s."priceListId"::text AS "priceListId", s."shipToAddressId"::text AS "shipToAddressId",
             s."orderType"::text AS "orderType", s."paymentMethod"::text AS "paymentMethod", s."orderDate"::text AS date, s."expectedDeliveryDate"::text AS "deliveryDate",
             s."priceIncludesVat", s."isForeign", s."shippingAddress", s."contactPerson", s."referredBy", s."refCustomerPo", s."refInvoice", s."refProjectOutlet",
             s."refCustomerPoDate"::text AS "poDate", s."refCustomerPoAmount"::float8 AS "poAmount",
             s."paymentTermDays", s."dueLimit"::float8 AS "dueLimit", s.remarks, s.terms, s."discountAmount"::float8 AS discount, s."deliveryCharge"::float8 AS delivery,
             s."unloadingCharge"::float8 AS unloading, s."updatedAt"::text AS version
        FROM sales_orders s JOIN customers c ON c.id = s."customerId" LEFT JOIN sales_quotations q ON q.id = s."quotationId"
       WHERE s.id = @id::uuid AND s."businessUnitId" = @unit::uuid AND ${scope.areaSql('c')}''',
      {'id': id, 'unit': scope.unit.id, ...scope.areaParams},
    );
    if (h == null || !scope.canSeeOffice(h['officeId'] as String)) return null;
    final customer = (await _customers(scope, id: h['customerId'] as String, activeOnly: false)).firstOrNull;
    if (customer == null) return null;
    final lines = await _access.q(
      '''
      SELECT l."itemId"::text AS id, i.code, i.name, l.uom, i."itemType", l.qty::float8 AS qty, l."unitPrice"::float8 AS rate, l."discountPercent"::float8 AS disc,
             l."vatPercent"::float8 AS vat, l."aitPercent"::float8 AS ait
        FROM sales_order_lines l JOIN items i ON i.id = l."itemId" WHERE l."orderId" = @id::uuid ORDER BY l."lineNo"''',
      {'id': id},
    );
    String text(String k) => h[k] as String? ?? '';
    final files = await _access.q('SELECT id::text AS id, "originalName" AS name, "mimeType" AS mime, size FROM sales_order_attachments WHERE "orderId" = @id::uuid ORDER BY "createdAt"', {'id': id});
    return OrderForEdit(
      attachments: [for (final f in files) (id: f['id'] as String, name: f['name'] as String, mimeType: f['mime'] as String, size: f['size'] as int)],
      id: id,
      number: h['number'] as String,
      status: h['status'] as String,
      version: h['version'] as String,
      customer: customer,
      quotationNumber: h['quotation'] as String?,
      items: [
        for (final l in lines)
          QuotationItem(id: l['id'] as String, code: l['code'] as String, name: l['name'] as String, uom: l['uom'] as String, itemType: l['itemType'] as String?, salesRate: (l['rate'] as num).toDouble(), vatPercent: (l['vat'] as num).toDouble()),
      ],
      input: OrderInput(
        officeId: h['officeId'] as String,
        customerId: h['customerId'] as String,
        salesPersonId: h['salesPersonId'] as String?,
        quotationId: h['quotationId'] as String?,
        priceListId: h['priceListId'] as String?,
        shipToAddressId: h['shipToAddressId'] as String?,
        orderType: h['orderType'] as String,
        paymentMethod: h['paymentMethod'] as String,
        orderDate: DateTime.parse(h['date'] as String),
        expectedDeliveryDate: DateTime.parse(h['deliveryDate'] as String),
        priceIncludesVat: h['priceIncludesVat'] == true,
        isForeign: h['isForeign'] == true,
        // A picked ship-to address is the customer's; the typed one only when none is picked.
        shippingAddress: h['shipToAddressId'] == null ? text('shippingAddress') : '',
        contactPerson: text('contactPerson'),
        referredBy: text('referredBy'),
        refCustomerPo: text('refCustomerPo'),
        refInvoice: text('refInvoice'),
        refProjectOutlet: text('refProjectOutlet'),
        refCustomerPoDate: h['poDate'] == null ? null : DateTime.parse(h['poDate'] as String),
        refCustomerPoAmount: (h['poAmount'] as num?)?.toDouble(),
        paymentTermDays: h['paymentTermDays'] as int,
        dueLimit: (h['dueLimit'] as num).toDouble(),
        remarks: text('remarks'),
        terms: text('terms'),
        discountAmount: (h['discount'] as num).toDouble(),
        deliveryCharge: (h['delivery'] as num).toDouble(),
        unloadingCharge: (h['unloading'] as num).toDouble(),
        lines: [
          for (final l in lines)
            OrderLineInput(itemId: l['id'] as String, qty: (l['qty'] as num).toDouble(), unitPrice: (l['rate'] as num).toDouble(), discountPercent: (l['disc'] as num).toDouble(), vatPercent: (l['vat'] as num).toDouble(), aitPercent: (l['ait'] as num).toDouble()),
        ],
      ),
    );
  });

  /// Saves the edit of a pending order (the ERP's updateOrder): it goes back to Multilayer
  /// Approval, which starts over; the quotation link stays as created. Refused when someone
  /// changed the order since [version].
  Future<void> update(SalesScope scope, String id, String version, OrderInput raw) => SalesAccess.guard(() async {
    if (!scope.may('edit')) throw SalesException('You do not have permission to edit sales orders. Ask your administrator for it.');
    final existing = await forEdit(scope, id);
    if (existing == null) throw SalesException('This sales order was not found, or you may not see it.');
    if (!editableStatuses.contains(existing.status)) throw SalesException('Only a pending sales order can be edited.');
    final input = raw.copyWith(quotationId: existing.input.quotationId);
    if (!scope.offices.any((o) => o.id == input.officeId)) throw SalesException('The office must stay in the same business unit. Create a new order instead.');
    final p = await _prepare(_access.q, scope, input, orderId: id);
    Future<T> inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);
    await inTx((t) async {
      final hit = await t(
        '''
        UPDATE sales_orders SET "officeId" = @office::uuid, "customerId" = @customer::uuid, "salesPersonId" = @person::uuid, "priceListId" = @list::uuid, "offerId" = NULL,
               "shipToAddressId" = @shipTo::uuid, "orderType" = @type::"SalesOrderType", "paymentMethod" = @method::"PaymentMethod", "orderDate" = @date::date,
               "expectedDeliveryDate" = @delivery::date, "priceIncludesVat" = @vat, "isForeign" = @foreign, "shippingAddress" = @shipping, "billingAddress" = @billing,
               "contactPerson" = @contact, "referredBy" = @referred, "refCustomerPo" = @po, "refCustomerPoDate" = @poDate::date, "refCustomerPoAmount" = @poAmount, "refInvoice" = @invoice, "refProjectOutlet" = @project,
               "paymentTermDays" = @termDays, "dueLimit" = @dueLimit, remarks = @remarks, terms = @terms, "totalQty" = @qty, "itemsTotal" = @items, "itemsBase" = @base,
               "vatAmount" = @vatAmt, "aitAmount" = @ait, "discountAmount" = @discount, "deliveryCharge" = @deliveryCharge, "unloadingCharge" = @unloading, "salesTotal" = @total,
               status = 'PENDING_APPROVAL', "holdReason" = @hold::"OrderHoldReason", "submittedAt" = CASE WHEN status::text = 'DRAFT' THEN now() ELSE "submittedAt" END,
               "updatedBy" = @by, "updatedAt" = now()
         WHERE id = @id::uuid AND status::text = @status AND "updatedAt"::text = @version
         RETURNING id''',
        {
          ..._headerParams(input, p),
          'id': id,
          'status': existing.status,
          'version': version,
        },
      );
      if (hit.isEmpty) throw SalesException('Someone else changed this order. Reload it and try again.');
      await t('DELETE FROM sales_order_lines WHERE "orderId" = @id::uuid', {'id': id});
      await _insertLines(t, id, p);
      final pending = existing.status == 'PENDING_APPROVAL';
      if (pending) {
        // What was approved so far was the old order: every stage approves the edited one again.
        await t('DELETE FROM document_approvals WHERE feature = ANY(@aliases::text[]) AND "documentId" = @doc', {'aliases': featureAliases('Sales Order'), 'doc': id});
      }
      await t(
        '''INSERT INTO sales_order_events (id, "orderId", action, "fromStatus", "toStatus", remarks, "actorId") VALUES (gen_random_uuid(), @order::uuid, 'UPDATED', @from::"SalesOrderStatus", 'PENDING_APPROVAL', @remarks, @by)''',
        {'order': id, 'from': existing.status, 'remarks': pending ? 'Edited while pending approval; approval starts over.' : (p.holdMessage ?? 'Edited and sent to Multilayer Approval.'), 'by': userId},
      );
    });
  });

  Map<String, Object?> _headerParams(OrderInput input, PreparedOrder p) {
    final h = p.totals;
    return {
      'office': input.officeId,
      'customer': input.customerId,
      'person': input.salesPersonId,
      'list': input.priceListId,
      'shipTo': input.shipToAddressId,
      'type': input.orderType,
      'method': input.paymentMethod,
      'hold': p.holdReason,
      'date': salesDay(input.orderDate),
      'delivery': salesDay(input.expectedDeliveryDate),
      'vat': input.priceIncludesVat,
      'foreign': input.isForeign,
      'shipping': p.shippingAddress,
      'billing': p.billingAddress,
      'contact': _text(input.contactPerson),
      'referred': _text(input.referredBy),
      'po': _text(input.refCustomerPo),
      'poDate': input.refCustomerPoDate == null ? null : salesDay(input.refCustomerPoDate!),
      'poAmount': input.refCustomerPoAmount,
      'invoice': _text(input.refInvoice),
      'project': _text(input.refProjectOutlet),
      'termDays': input.paymentTermDays,
      'dueLimit': input.dueLimit,
      'remarks': _text(input.remarks),
      'terms': _text(input.terms),
      'qty': h.totalQty,
      'items': h.itemsTotal,
      'base': h.itemsBase,
      'vatAmt': h.vatAmount,
      'ait': h.aitAmount,
      'discount': h.discountAmount,
      'deliveryCharge': h.deliveryCharge,
      'unloading': h.unloadingCharge,
      'total': h.salesTotal,
      'by': userId,
    };
  }

  /// Adds the picked files to the order and takes off the removed ones (the ERP's order
  /// attachments). A removed file stays in the file store: the app may not delete files there.
  Future<void> saveAttachments(SalesScope scope, String orderId, {List<OrderFile> add = const [], List<String> remove = const []}) => SalesAccess.guard(() async {
    if (add.isEmpty && remove.isEmpty) return;
    if (!scope.may('create') && !scope.may('edit')) throw SalesException('You do not have permission to change sales order attachments.');
    if (add.isNotEmpty && store == null) throw SalesException('File upload is not set up in this app. Ask your administrator.');
    for (final id in remove) {
      await _access.q('DELETE FROM sales_order_attachments WHERE id = @id::uuid AND "orderId" = @order::uuid', {'id': id, 'order': orderId});
    }
    for (final f in add) {
      final key = 'sales-orders/$orderId/${(await _access.one('SELECT gen_random_uuid()::text AS id'))!['id']}';
      try {
        await store!.put(key, f.bytes);
      } on CloudinaryException catch (e) {
        throw SalesException('${f.name} could not be uploaded: ${e.message}');
      }
      await _access.q(
        'INSERT INTO sales_order_attachments (id, "orderId", "storageKey", "originalName", "mimeType", size) VALUES (gen_random_uuid(), @order::uuid, @key, @name, @mime, @size)',
        {'order': orderId, 'key': key, 'name': f.name, 'mime': f.mimeType, 'size': f.bytes.length},
      );
    }
  });

  /// "Name (01700000000)" as one Contact To, as the order keeps it.
  static String contactOf(String person, String phone) {
    final p = person.trim(), n = phone.trim();
    if (n.isEmpty) return p;
    return p.isEmpty ? n : '$p ($n)';
  }

  /// Contact To split back into the person and the number.
  static ({String person, String phone}) splitContact(String contact) {
    final c = contact.trim();
    if (RegExp(r'^\+?[0-9\-\s]{5,30}$').hasMatch(c)) return (person: '', phone: c);
    final m = RegExp(r'^(.*?)\s*\((\+?[0-9\-\s]{5,30})\)$').firstMatch(c);
    return m == null ? (person: c, phone: '') : (person: m[1]!, phone: m[2]!);
  }

  Future<void> _insertLines(Query t, String orderId, PreparedOrder p) async {
    final h = p.totals;
    for (final (n, l) in p.lines.indexed) {
      final a = h.lines[n];
      await t(
        '''
        INSERT INTO sales_order_lines (id, "orderId", "lineNo", "itemId", uom, "altUom", "altUomFactor", qty, "unitPrice", mrp, "discountPercent", "vatPercent", "aitPercent",
               "grossAmount", "lineTotal", "baseAmount", "vatAmount", "aitAmount")
        VALUES (gen_random_uuid(), @order::uuid, @no, @item::uuid, @uom, @altUom, @factor, @qty, @rate, @mrp, @disc, @vat, @ait, @gross, @total, @base, @vatAmt, @aitAmt)''',
        {
          'order': orderId,
          'no': n + 1,
          'item': l.itemId,
          'uom': l.uom,
          'altUom': l.altUom,
          'factor': l.altUomFactor,
          'qty': l.qty,
          'rate': l.unitPrice,
          'mrp': l.mrp,
          'disc': l.discountPercent,
          'vat': l.vatPercent,
          'ait': l.aitPercent,
          'gross': a.grossAmount,
          'total': a.lineTotal,
          'base': a.baseAmount,
          'vatAmt': a.vatAmount,
          'aitAmt': a.aitAmount,
        },
      );
    }
  }

  /// Places the order: Pending in Multilayer Approval (the ERP's createOrder). Returns its number.
  Future<({String id, String number})> create(SalesScope scope, OrderInput input) => SalesAccess.guard(() async {
    if (!scope.may('create')) throw SalesException('You do not have permission to create sales orders. Ask your administrator for it.');
    final p = await _prepare(_access.q, scope, input);
    Future<T> inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);
    return inTx((t) async {
      if (input.quotationId != null) {
        final moved = await t('''UPDATE sales_quotations SET status = 'ORDERED', "updatedAt" = now() WHERE id = @id::uuid AND status::text = 'SUBMITTED' RETURNING id''', {'id': input.quotationId});
        if (moved.isEmpty) throw SalesException('The quotation is no longer open. Reload it and try again.');
      }
      final number = await _number(t, scope.unit.id, input.officeId, input.orderDate);
      final id = (await t(
        '''
        INSERT INTO sales_orders (id, "businessUnitId", "officeId", number, "customerId", "salesPersonId", "quotationId", "priceListId", "offerId", "shipToAddressId",
               "orderType", "paymentMethod", status, "holdReason", "orderDate", "expectedDeliveryDate", "priceIncludesVat", "isForeign", "shippingAddress", "billingAddress",
               "contactPerson", "referredBy", "refCustomerPo", "refCustomerPoDate", "refCustomerPoAmount", "refInvoice", "refProjectOutlet", "paymentTermDays", "dueLimit", remarks, terms,
               "totalQty", "itemsTotal", "itemsBase", "vatAmount", "aitAmount", "discountAmount", "deliveryCharge", "unloadingCharge", "salesTotal",
               "createdBy", "updatedBy", "submittedAt", "updatedAt")
        VALUES (gen_random_uuid(), @unit::uuid, @office::uuid, @number, @customer::uuid, @person::uuid, @quotation::uuid, @list::uuid, NULL, @shipTo::uuid,
               @type::"SalesOrderType", @method::"PaymentMethod", 'PENDING_APPROVAL', @hold::"OrderHoldReason", @date::date, @delivery::date, @vat, @foreign, @shipping, @billing,
               @contact, @referred, @po, @poDate::date, @poAmount, @invoice, @project, @termDays, @dueLimit, @remarks, @terms,
               @qty, @items, @base, @vatAmt, @ait, @discount, @deliveryCharge, @unloading, @total,
               @by, @by, now(), now())
        RETURNING id::text AS id''',
        {..._headerParams(input, p), 'unit': scope.unit.id, 'number': number, 'quotation': input.quotationId},
      ))
          .single['id'] as String;
      await _insertLines(t, id, p);
      final remarks = [if (input.quotationId != null) 'Created from quotation.', p.holdMessage ?? 'Sent to Multilayer Approval.'].join(' ');
      await t(
        '''INSERT INTO sales_order_events (id, "orderId", action, "fromStatus", "toStatus", remarks, "actorId") VALUES (gen_random_uuid(), @order::uuid, 'CREATED', NULL, 'PENDING_APPROVAL', @remarks, @by)''',
        {'order': id, 'remarks': remarks, 'by': userId},
      );
      return (id: id, number: number);
    });
  });

  /// The ERP's orderInputSchema checks, with its messages.
  static String? validate(OrderInput input) {
    if (input.officeId.isEmpty) return 'Select an office.';
    if (input.customerId.isEmpty) return 'Select a customer.';
    if (input.expectedDeliveryDate.isBefore(input.orderDate)) return 'Exp. delivery date cannot be before the create date.';
    for (final (label, value, max) in [
      ('Ship to', input.shippingAddress, 500),
      ('Contact to', input.contactPerson, 150),
      ('Referred by', input.referredBy, 150),
      ('Ref customer PO', input.refCustomerPo, 60),
      ('Ref invoice', input.refInvoice, 60),
      ('Ref project/outlet', input.refProjectOutlet, 150),
      ('Remarks', input.remarks, 500),
      ('Terms and conditions', input.terms, 4000),
    ]) {
      if (value.trim().length > max) return '$label must be at most $max characters.';
    }
    if (input.refCustomerPoAmount != null && (input.refCustomerPoAmount! < 0 || input.refCustomerPoAmount! > maxAmount)) return 'Ref customer PO amount must be 0 or more.';
    if (input.paymentTermDays < 0) return 'Payment term days cannot be negative.';
    if (input.paymentTermDays > 365) return 'Payment term days can be at most 365.';
    for (final (label, v) in [('Due limit', input.dueLimit), ('Discount', input.discountAmount), ('Delivery charge', input.deliveryCharge), ('Unloading charge', input.unloadingCharge)]) {
      if (v < 0) return '$label cannot be negative.';
      if (v > maxAmount) return '$label is too large.';
    }
    if (input.lines.isEmpty) return 'Add at least one item.';
    if (input.lines.length > maxLines) return 'At most $maxLines items.';
    if ({for (final l in input.lines) l.itemId}.length != input.lines.length) return 'An item can only be selected once per sales order.';
    for (final l in input.lines) {
      final e = validateLine(l);
      if (e != null) return e;
    }
    final itemsTotal = orderTotals(input.lines, priceIncludesVat: input.priceIncludesVat).itemsTotal;
    if (input.discountAmount > itemsTotal) return 'Discount cannot be more than the items total.';
    return null;
  }

  static String? validateLine(OrderLineInput l) {
    if (!(l.qty > 0)) return 'Quantity must be more than 0.';
    if (l.qty > maxAmount) return 'Quantity is too large.';
    if (l.unitPrice < 0) return 'Unit price cannot be negative.';
    if (l.unitPrice > maxAmount) return 'Unit price is too large.';
    for (final (label, v) in [('Discount %', l.discountPercent), ('VAT %', l.vatPercent), ('AIT %', l.aitPercent)]) {
      if (v < 0) return '$label cannot be negative.';
      if (v > 100) return '$label can be at most 100.';
    }
    return null;
  }

  /// Checks every reference against the office's business unit, applies offers and minimum
  /// prices, and works out the stored lines, totals and credit hold (the ERP's prepare and
  /// holdReasonForInput).
  Future<PreparedOrder> _prepare(Query q, SalesScope scope, OrderInput input, {String? orderId}) async {
    final invalid = validate(input);
    if (invalid != null) throw SalesException(invalid);
    final unit = scope.unit.id;
    if (!scope.canSeeOffice(input.officeId) || !scope.offices.any((o) => o.id == input.officeId)) throw SalesException('Office not found.');

    final customer = (await q('SELECT c."isActive", c.address FROM customers c WHERE c.id = @id::uuid AND c."businessUnitId" = @unit::uuid AND ${scope.areaSql('c')}', {'id': input.customerId, 'unit': unit, ...scope.areaParams})).firstOrNull;
    if (customer == null) throw SalesException('Customer does not belong to the office\'s business unit.');
    if (customer['isActive'] != true) throw SalesException('Customer is disabled.');
    if (input.salesPersonId != null && (await q('SELECT 1 FROM sales_persons WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': input.salesPersonId, 'unit': unit})).isEmpty) {
      throw SalesException('Sales force does not belong to the office\'s business unit.');
    }
    if (input.priceListId != null && (await q('SELECT 1 FROM price_lists WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': input.priceListId, 'unit': unit})).isEmpty) {
      throw SalesException('Price type does not belong to the office\'s business unit.');
    }
    String? shipTo;
    if (input.shipToAddressId != null) {
      shipTo = (await q('SELECT address FROM customer_addresses WHERE id = @id::uuid AND "customerId" = @c::uuid', {'id': input.shipToAddressId, 'c': input.customerId})).firstOrNull?['address'] as String?;
      if (shipTo == null) throw SalesException('Ship-to address does not belong to the customer.');
    }
    if (input.quotationId != null) {
      final quotation = (await q(
        'SELECT status::text AS status, EXISTS (SELECT 1 FROM sales_orders o WHERE o."quotationId" = q.id AND o.id::text = @order) AS linked FROM sales_quotations q WHERE q.id = @id::uuid AND q."businessUnitId" = @unit::uuid AND q."customerId" = @c::uuid',
        {'id': input.quotationId, 'unit': unit, 'c': input.customerId, 'order': orderId ?? ''},
      )).firstOrNull;
      if (quotation == null) throw SalesException('Quotation not found for this customer.');
      if (quotation['linked'] != true && quotation['status'] != 'SUBMITTED') throw SalesException('Only a submitted quotation can be turned into a sales order.');
    }

    final itemIds = {for (final l in input.lines) l.itemId}.toList();
    const itemSql = 'SELECT id::text AS id, code, name, uom, "altUom", "altUomFactor"::float8 AS factor, mrp::float8 AS mrp, "isActive" FROM items WHERE id::text = ANY(@ids::text[]) AND "businessUnitId" = @unit::uuid';
    final items = {for (final i in await q(itemSql, {'ids': itemIds, 'unit': unit})) i['id'] as String: i};
    for (final id in itemIds) {
      final i = items[id];
      if (i == null) throw SalesException('An item does not belong to the office\'s business unit.');
      if (i['isActive'] != true) throw SalesException('A selected item is disabled.');
    }

    // Sales Config: offer discounts, free items and invoice discount; minimum sales price.
    final pricing = SalesPricing(q);
    final cs = await pricing.customer(unit, input.customerId, priceListId: input.priceListId);
    final offerSet = await pricing.offers(unit, cs, input.orderDate);
    final candidates = computeOffers(offerSet.rules, const []).freeItemIds;
    final isOfferLine = [for (final l in input.lines) l.discountPercent >= 100 && candidates.contains(l.itemId)];
    final paid = [
      for (final (n, l) in input.lines.indexed)
        if (!isOfferLine[n]) l,
    ];
    final offers = computeOffers(offerSet.rules, [for (final l in paid) (itemId: l.itemId, qty: l.qty, unitPrice: l.unitPrice, discountPercent: l.discountPercent)]);
    final qtyOf = <String, double>{};
    for (final l in paid) {
      qtyOf[l.itemId] = (qtyOf[l.itemId] ?? 0) + l.qty;
    }
    for (final f in offers.free) {
      qtyOf[f.itemId] = qtyOf[f.itemId] ?? 0;
    }
    final prices = await pricing.prices(unit: unit, officeId: input.officeId, customerId: input.customerId, cs: cs, date: input.orderDate, qtyOf: qtyOf);
    final offerPercent = {for (final d in offers.discounts) d.itemId: d.percent};
    final paidLines = [for (final l in paid) l.copyWith(discountPercent: math.max(l.discountPercent, offerPercent[l.itemId] ?? 0))];
    for (final l in paidLines) {
      final min = prices[l.itemId]?.minSalesPrice;
      if (l.discountPercent < 100 && min != null && l.unitPrice + 1e-9 < min) {
        final i = items[l.itemId]!;
        throw SalesException('${i['code']} - ${i['name']}: unit price ${_plain(l.unitPrice)} is below the minimum sales price ${_plain(min)} (Standard Price Setup).');
      }
    }
    final freeIds = [for (final f in offers.free) if (!items.containsKey(f.itemId)) f.itemId];
    if (freeIds.isNotEmpty) {
      for (final i in await q(itemSql, {'ids': freeIds, 'unit': unit})) {
        items[i['id'] as String] = i;
      }
    }
    final freeLines = [
      for (final f in offers.free)
        if (items[f.itemId]?['isActive'] == true) (line: OrderLineInput(itemId: f.itemId, qty: f.qty, unitPrice: prices[f.itemId]?.rate ?? 0, discountPercent: 100), offer: f.offerName),
    ];
    final discountAmount = math.max(input.discountAmount, offers.invoiceDiscount);
    final all = [...paidLines, for (final f in freeLines) f.line];
    final totals = orderTotals(all, priceIncludesVat: input.priceIncludesVat, discountAmount: discountAmount, deliveryCharge: input.deliveryCharge, unloadingCharge: input.unloadingCharge);

    // Credit rules (cash orders are never held).
    String? hold, holdMessage;
    if (input.paymentMethod != 'CASH') {
      final c = await _credit(q, unit, input.customerId, excludeOrderId: orderId);
      final exposure = round2(c.outstanding + c.openOrders + totals.salesTotal);
      if (c.creditLimit != null && exposure > c.creditLimit!) {
        hold = 'CREDIT_LIMIT_EXCEEDED';
        holdMessage =
            'Exposure ${exposure.toStringAsFixed(2)} (outstanding ${c.outstanding.toStringAsFixed(2)} + open orders ${c.openOrders.toStringAsFixed(2)} + this order) exceeds the credit limit ${c.creditLimit!.toStringAsFixed(2)}.';
      } else if (c.overdue > 0) {
        hold = 'OVERDUE_BALANCE';
        holdMessage = 'Customer has ${c.overdue.toStringAsFixed(2)} overdue.';
      }
    }

    return PreparedOrder(
      lines: [
        for (final (n, l) in all.indexed)
          () {
            final i = items[l.itemId]!;
            final pack = packingOf(name: i['name'] as String, altUom: i['altUom'] as String?, altUomFactor: (i['factor'] as num?)?.toDouble());
            return PreparedOrderLine(
              itemId: l.itemId,
              code: i['code'] as String,
              name: i['name'] as String,
              uom: i['uom'] as String,
              altUom: pack.altUom,
              altUomFactor: pack.altUomFactor,
              mrp: (i['mrp'] as num?)?.toDouble(),
              qty: l.qty,
              unitPrice: l.unitPrice,
              discountPercent: l.discountPercent,
              vatPercent: l.vatPercent,
              aitPercent: l.aitPercent,
              freeOffer: n >= paidLines.length ? freeLines[n - paidLines.length].offer : null,
            );
          }(),
      ],
      totals: totals,
      offerDiscounts: offers.discounts,
      invoiceDiscount: offers.invoiceDiscount,
      invoiceOfferName: offers.invoiceOfferName,
      holdReason: hold ?? 'APPROVAL_PIPELINE',
      holdMessage: holdMessage,
      shippingAddress: shipTo ?? _text(input.shippingAddress),
      billingAddress: customer['address'] as String?,
    );
  }

  /// `SO-<office code><YY><MM><00001>`; an office without a code numbers as 1101 on the
  /// unit's SALES_ORDER counter (the ERP's salesOrderNumber).
  Future<String> _number(Query t, String unit, String officeId, DateTime date) async {
    final code = ((await t('SELECT code FROM offices WHERE id = @id::uuid', {'id': officeId})).firstOrNull?['code'] as String?)?.trim() ?? '';
    final officeCode = code.isEmpty ? '1101' : code;
    final seq = await t(
      '''
      INSERT INTO document_sequences ("businessUnitId", "docType", year, "lastNumber", "updatedAt") VALUES (@unit::uuid, @type, @period, 1, now())
      ON CONFLICT ("businessUnitId", "docType", year) DO UPDATE SET "lastNumber" = document_sequences."lastNumber" + 1, "updatedAt" = now()
      RETURNING "lastNumber"''',
      {'unit': unit, 'type': code.isEmpty ? 'SALES_ORDER' : 'SO:$code', 'period': date.year * 100 + date.month},
    );
    final yy = (date.year % 100).toString().padLeft(2, '0'), mm = date.month.toString().padLeft(2, '0');
    return 'SO-$officeCode$yy$mm${(seq.single['lastNumber'] as int).toString().padLeft(5, '0')}';
  }
}

// ── Pure rules ───────────────────────────────────────────────────────────────

/// One order line. With VAT-inclusive prices the taxes are carved out of the discounted
/// amount; otherwise they are added on top of it (the ERP's orderLineAmounts).
OrderLineAmounts orderLineAmounts(OrderLineInput l, {required bool priceIncludesVat}) {
  final gross = round2(l.qty * l.unitPrice);
  final net = round2(gross * (1 - l.discountPercent / 100));
  if (priceIncludesVat) {
    final taxPercent = l.vatPercent + l.aitPercent;
    final base = round2(net / (1 + taxPercent / 100));
    final taxes = round2(net - base);
    final vat = taxPercent > 0 ? round2(taxes * l.vatPercent / taxPercent) : 0.0;
    return OrderLineAmounts(grossAmount: gross, lineTotal: net, baseAmount: base, vatAmount: vat, aitAmount: round2(taxes - vat));
  }
  final vat = round2(net * l.vatPercent / 100);
  final ait = round2(net * l.aitPercent / 100);
  return OrderLineAmounts(grossAmount: gross, lineTotal: round2(net + vat + ait), baseAmount: net, vatAmount: vat, aitAmount: ait);
}

/// Order totals (the ERP's orderTotals): the header discount is capped at the items total.
OrderTotals orderTotals(List<OrderLineInput> lines, {required bool priceIncludesVat, double discountAmount = 0, double deliveryCharge = 0, double unloadingCharge = 0}) {
  final amounts = [for (final l in lines) orderLineAmounts(l, priceIncludesVat: priceIncludesVat)];
  double sum(double Function(OrderLineAmounts) pick) => round2(amounts.fold(0.0, (t, a) => t + pick(a)));
  final itemsTotal = sum((a) => a.lineTotal);
  final discount = round2(math.min(math.max(discountAmount, 0), itemsTotal));
  final delivery = round2(math.max(deliveryCharge, 0));
  final unloading = round2(math.max(unloadingCharge, 0));
  return OrderTotals(
    lines: amounts,
    totalQty: round3(lines.fold(0.0, (t, l) => t + l.qty)),
    itemsTotal: itemsTotal,
    itemsBase: sum((a) => a.baseAmount),
    vatAmount: sum((a) => a.vatAmount),
    aitAmount: sum((a) => a.aitAmount),
    discountAmount: discount,
    deliveryCharge: delivery,
    unloadingCharge: unloading,
    salesTotal: round2(itemsTotal - discount + delivery + unloading),
  );
}

/// Pack size from an item name: "(1x48)" → 48, "(24x36)" → 864, "500gx8" → 8 (the ERP's packSizeFromName).
int? packSizeFromName(String name) {
  var size = 0;
  final triple = RegExp(r'\(\s*\d+\s*[x×]\s*(\d+)\s*[x×]\s*(\d+)\s*\)', caseSensitive: false).firstMatch(name);
  final bracketed = RegExp(r'\(\s*(\d+)\s*[x×]\s*(\d+)\s*\)', caseSensitive: false).allMatches(name).lastOrNull;
  if (triple != null) {
    size = int.parse(triple[1]!) * int.parse(triple[2]!);
  } else if (bracketed != null) {
    size = int.parse(bracketed[1]!) * int.parse(bracketed[2]!);
  } else {
    final trailing = RegExp(r'\d\s*(?:g|gm|kg|ml|l|ltr|pcs)?\s*[x×]\s*(\d+)\s*$', caseSensitive: false).firstMatch(name);
    final countByWeight = RegExp(r'\b(\d+)\s*[x×]\s*\d+(?:\.\d+)?\s*(?:g|gm|kg|ml|l|ltr)\b', caseSensitive: false).firstMatch(name);
    size = int.tryParse(trailing?[1] ?? countByWeight?[1] ?? '0') ?? 0;
  }
  return size > 1 ? size : null;
}

/// Alt. UoM and factor: the master's own, else the pack size in the name as CTN.
({String? altUom, double? altUomFactor}) packingOf({required String name, String? altUom, double? altUomFactor}) {
  if (altUomFactor != null && altUom != null && altUom.isNotEmpty) return (altUom: altUom, altUomFactor: altUomFactor);
  final size = packSizeFromName(name);
  return size == null ? (altUom: null, altUomFactor: null) : (altUom: 'CTN', altUomFactor: size.toDouble());
}

String? _text(String? v) {
  final t = v?.trim() ?? '';
  return t.isEmpty ? null : t;
}

String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

// ── Types ────────────────────────────────────────────────────────────────────

class OrderRow {
  const OrderRow({required this.id, required this.number, required this.status, required this.viewStatus, this.holdReason, required this.date, required this.customer, required this.customerCode, this.salesPerson, required this.office, required this.total});
  final String id, number, status, viewStatus, customer, customerCode, office;
  final String? holdReason, salesPerson;
  final DateTime date;
  final double total;
}

class OrderLineView {
  const OrderLineView({required this.code, required this.name, required this.uom, this.altUom, this.altUomFactor, required this.qty, required this.delivered, required this.rate, required this.discountPercent, required this.vatPercent, required this.aitPercent, required this.total});
  final String code, name, uom;
  final String? altUom;
  final double? altUomFactor;
  final double qty, delivered, rate, discountPercent, vatPercent, aitPercent, total;
}

class OrderDetail {
  const OrderDetail({
    required this.id,
    required this.number,
    required this.status,
    required this.viewStatus,
    this.holdReason,
    required this.office,
    required this.customer,
    required this.customerCode,
    this.customerPhone,
    this.salesPerson,
    this.priceList,
    this.quotation,
    required this.orderType,
    required this.paymentMethod,
    required this.date,
    required this.deliveryDate,
    required this.priceIncludesVat,
    this.shippingAddress,
    this.contactPerson,
    this.referredBy,
    this.refCustomerPo,
    this.refInvoice,
    this.refProjectOutlet,
    required this.paymentTermDays,
    this.remarks,
    this.terms,
    required this.totals,
    required this.lines,
    required this.events,
  });
  final String id, number, status, viewStatus, office, customer, customerCode, orderType, paymentMethod;
  final String? holdReason, customerPhone, salesPerson, priceList, quotation, shippingAddress, contactPerson, referredBy, refCustomerPo, refInvoice, refProjectOutlet, remarks, terms;
  final DateTime date, deliveryDate;
  final bool priceIncludesVat;
  final int paymentTermDays;
  final OrderTotals totals;
  final List<OrderLineView> lines;
  final List<({String action, String toStatus, String? remarks, DateTime at, String? actor})> events;
}

class OrderMasters {
  const OrderMasters({required this.base, required this.priceTypes, required this.territories, required this.salesPersons, required this.terms, this.termChoices = const []});

  /// Every Sales Order term of the unit (Terms & Conditions setup), the default ones ticked on a new order.
  final List<({String text, bool isDefault})> termChoices;

  /// Items, categories and item types.
  final QuotationMasters base;
  final List<({String id, String name})> priceTypes, territories;
  final List<({String id, String name, String? designation})> salesPersons;

  /// The unit's default order terms, numbered.
  final String terms;

  List<QuotationItem> get items => base.items;
  List<Category> get categories => base.categories;
  List<Category> get subCategories => base.subCategories;
  List<String> get itemTypes => base.itemTypes;

  /// A new order starts on Dealer Price.
  String? get dealerPriceId => priceTypes.where((p) => p.name.trim().toLowerCase() == 'dealer price').firstOrNull?.id ?? priceTypes.firstOrNull?.id;
}

typedef OrderAttachment = ({String id, String name, String mimeType, int size});

/// A file picked for an order: PDF, PNG, JPEG or WebP, up to 5 MB (the ERP's rule).
class OrderFile {
  OrderFile._(this.name, this.bytes, this.mimeType);
  final String name, mimeType;
  final Uint8List bytes;

  static const maxBytes = 5 * 1024 * 1024;

  static OrderFile of(String name, Uint8List bytes) {
    if (bytes.isEmpty) throw SalesException('The selected file is empty.');
    if (bytes.length > maxBytes) throw SalesException('Attachments must be 5 MB or smaller.');
    final type = OutletFile.sniff(bytes);
    if (type == null) throw SalesException('Only PDF, PNG, JPEG or WebP files are allowed.');
    var clean = name.replaceAll(RegExp(r'[\x00-\x1f\x7f"\\/]'), '_').trim();
    if (clean.length > 255) clean = clean.substring(0, 255);
    return OrderFile._(clean.isEmpty ? 'attachment' : clean, bytes, type);
  }
}

/// A pending order loaded into its form.
class OrderForEdit {
  const OrderForEdit({required this.id, required this.number, required this.status, required this.version, required this.customer, this.quotationNumber, required this.items, required this.input, this.attachments = const []});
  final List<OrderAttachment> attachments;
  final String id, number, status, version;
  final String? quotationNumber;
  final OrderCustomer customer;

  /// The items of the lines, in their order (also ones no longer sold).
  final List<QuotationItem> items;
  final OrderInput input;
}

class OrderCustomer {
  const OrderCustomer({required this.id, required this.code, required this.name, this.phone, this.billingContactNo, this.contactPerson, this.address, required this.creditDays, this.territory, this.salesPersonId, required this.addresses});
  final String id, code, name;
  final String? phone, billingContactNo, contactPerson, address, territory, salesPersonId;
  final int creditDays;
  final List<({String id, String label, String address, bool isDefault})> addresses;

  String get label => '${code.isEmpty ? '' : '$code - '}$name${phone == null || phone!.isEmpty ? '' : ' ($phone)'}';
}

class CustomerCredit {
  const CustomerCredit({this.creditLimit, required this.outstanding, required this.overdue, required this.openOrders, this.available});
  final double? creditLimit, available;
  final double outstanding, overdue, openOrders;
}

class OrderLineInput {
  const OrderLineInput({required this.itemId, required this.qty, required this.unitPrice, this.discountPercent = 0, this.vatPercent = 0, this.aitPercent = 0});
  final String itemId;
  final double qty, unitPrice, discountPercent, vatPercent, aitPercent;

  OrderLineInput copyWith({double? discountPercent}) =>
      OrderLineInput(itemId: itemId, qty: qty, unitPrice: unitPrice, discountPercent: discountPercent ?? this.discountPercent, vatPercent: vatPercent, aitPercent: aitPercent);
}

class OrderInput {
  const OrderInput({
    required this.officeId,
    required this.customerId,
    this.salesPersonId,
    this.quotationId,
    this.priceListId,
    this.shipToAddressId,
    this.orderType = 'SALES',
    this.paymentMethod = 'CASH',
    required this.orderDate,
    required this.expectedDeliveryDate,
    this.priceIncludesVat = true,
    this.isForeign = false,
    this.shippingAddress = '',
    this.contactPerson = '',
    this.referredBy = '',
    this.refCustomerPo = '',
    this.refInvoice = '',
    this.refProjectOutlet = '',
    this.refCustomerPoDate,
    this.refCustomerPoAmount,
    this.paymentTermDays = 0,
    this.dueLimit = 0,
    this.remarks = '',
    this.terms = '',
    this.discountAmount = 0,
    this.deliveryCharge = 0,
    this.unloadingCharge = 0,
    required this.lines,
  });
  final String officeId, customerId;
  final String? salesPersonId, quotationId, priceListId, shipToAddressId;
  final String orderType, paymentMethod;
  final DateTime orderDate, expectedDeliveryDate;
  final bool priceIncludesVat, isForeign;
  final String shippingAddress, contactPerson, referredBy, refCustomerPo, refInvoice, refProjectOutlet, remarks, terms;
  final int paymentTermDays;
  final double dueLimit, discountAmount, deliveryCharge, unloadingCharge;
  final DateTime? refCustomerPoDate;
  final double? refCustomerPoAmount;
  final List<OrderLineInput> lines;

  OrderInput copyWith({String? quotationId, List<OrderLineInput>? lines}) => OrderInput(
        officeId: officeId,
        customerId: customerId,
        salesPersonId: salesPersonId,
        quotationId: quotationId ?? this.quotationId,
        priceListId: priceListId,
        shipToAddressId: shipToAddressId,
        orderType: orderType,
        paymentMethod: paymentMethod,
        orderDate: orderDate,
        expectedDeliveryDate: expectedDeliveryDate,
        priceIncludesVat: priceIncludesVat,
        isForeign: isForeign,
        shippingAddress: shippingAddress,
        contactPerson: contactPerson,
        referredBy: referredBy,
        refCustomerPo: refCustomerPo,
        refInvoice: refInvoice,
        refProjectOutlet: refProjectOutlet,
        refCustomerPoDate: refCustomerPoDate,
        refCustomerPoAmount: refCustomerPoAmount,
        paymentTermDays: paymentTermDays,
        dueLimit: dueLimit,
        remarks: remarks,
        terms: terms,
        discountAmount: discountAmount,
        deliveryCharge: deliveryCharge,
        unloadingCharge: unloadingCharge,
        lines: lines ?? this.lines,
      );
}

class PreparedOrderLine extends OrderLineInput {
  const PreparedOrderLine({
    required super.itemId,
    required this.code,
    required this.name,
    required this.uom,
    this.altUom,
    this.altUomFactor,
    this.mrp,
    required super.qty,
    required super.unitPrice,
    super.discountPercent,
    super.vatPercent,
    super.aitPercent,
    this.freeOffer,
  });
  final String code, name, uom;
  final String? altUom;
  final double? altUomFactor, mrp;

  /// The offer that gives this line free; null for a bought line.
  final String? freeOffer;
}

class PreparedOrder {
  const PreparedOrder({
    required this.lines,
    required this.totals,
    required this.offerDiscounts,
    required this.invoiceDiscount,
    this.invoiceOfferName,
    required this.holdReason,
    this.holdMessage,
    this.shippingAddress,
    this.billingAddress,
  });
  final List<PreparedOrderLine> lines;
  final OrderTotals totals;
  final List<({String itemId, double percent, String offerName})> offerDiscounts;
  final double invoiceDiscount;
  final String? invoiceOfferName;

  /// CREDIT_LIMIT_EXCEEDED, OVERDUE_BALANCE or APPROVAL_PIPELINE.
  final String holdReason;
  final String? holdMessage, shippingAddress, billingAddress;
}

class OrderLineAmounts {
  const OrderLineAmounts({required this.grossAmount, required this.lineTotal, required this.baseAmount, required this.vatAmount, required this.aitAmount});
  final double grossAmount, lineTotal, baseAmount, vatAmount, aitAmount;
}

class OrderTotals {
  const OrderTotals({required this.lines, required this.totalQty, required this.itemsTotal, required this.itemsBase, required this.vatAmount, required this.aitAmount, required this.discountAmount, required this.deliveryCharge, required this.unloadingCharge, required this.salesTotal});
  final List<OrderLineAmounts> lines;
  final double totalQty, itemsTotal, itemsBase, vatAmount, aitAmount, discountAmount, deliveryCharge, unloadingCharge, salesTotal;
}
