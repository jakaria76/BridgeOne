import 'dart:math' as math;

import '../core/database.dart';
import '../rtm/order_api.dart' show officeSerialCode;
import 'order_api.dart';
import 'sales_access.dart';
import 'sales_pricing.dart';

export 'order_api.dart' show OrderCustomer, SalesException, SalesScope, round2;

/// Sales › Sales Return, ported from the ERP's return.service.ts, return.schema.ts and
/// return-totals.ts: the deliveries that can still be returned ("Delivery List"), the saved
/// returns ("Return List" and "Market Return"), and raising a Full, Partial or Without
/// Reference return. A return is saved Pending (DRAFT); approval, factory receipt and QC
/// stay on the website, as stock moves only on approval.
class SalesReturnApi {
  SalesReturnApi(this.db, {required this.userId, Query? query, this.now})
      : _access = SalesAccess(db, userId: userId, query: query),
        _tx = query;
  final Database db;
  final String userId;
  final SalesAccess _access;
  final Query? _tx;
  final DateTime? now;

  static const page = '/sales/returns';
  static const listLimit = 1000;
  static const maxLines = 300;

  static const kinds = ['SALES', 'MARKET'];
  static const kindLabels = {'SALES': 'Sales Return', 'MARKET': 'Market Return'};
  static const modes = ['FULL', 'PARTIAL', 'WITHOUT_REFERENCE', 'EXCHANGE'];
  static const modeLabels = {'FULL': 'Full Return', 'PARTIAL': 'Partial Return', 'WITHOUT_REFERENCE': 'Return Without Reference', 'EXCHANGE': 'Exchange'};
  static const statusLabels = {'DRAFT': 'Pending', 'SUBMITTED': 'Approved', 'CANCELLED': 'Deleted'};
  static const marketStageLabels = {'PENDING': 'Pending', 'APPROVED': 'Approved', 'FACTORY_RECEIVED': 'Factory Received', 'QC_DONE': 'QC Done', 'DELETED': 'Deleted'};
  static const deliveryTypeLabels = {'SALES_ORDER': 'Sales', 'DIRECT': 'Direct', 'EXCHANGE': 'Exchange'};

  /// Managerium's numbers: SRF- / SRP- full / partial, RWF- without reference, SRE- exchange, MRT- market.
  static const _prefixes = {'FULL': 'SRF', 'PARTIAL': 'SRP', 'WITHOUT_REFERENCE': 'RWF', 'EXCHANGE': 'SRE'};

  DateTime get today {
    final n = now ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Sales Return');

  SalesOrderApi get _orders => SalesOrderApi(db, userId: userId, query: _tx, now: now);

  String _officeSql(SalesScope scope, String col, String? officeId) =>
      officeId != null ? (scope.canSeeOffice(officeId) ? '$col = @office::uuid' : 'FALSE') : (scope.officeAccess != null ? '$col::text = ANY(@offices::text[])' : 'TRUE');

  // ── Delivery List tab ──────────────────────────────────────────────────────

  /// Approved deliveries with what was returned on live returns (the ERP's listReturnableDeliveries).
  Future<List<ReturnableDelivery>> returnableDeliveries(SalesScope scope, {String search = '', String? officeId, DateTime? from, DateTime? to}) => SalesAccess.guard(() async {
    final term = search.trim();
    final filters = [
      'd."officeId" IS NOT NULL',
      _officeSql(scope, 'd."officeId"', officeId),
      if (from != null) 'd."deliveryDate" >= @from::date',
      if (to != null) 'd."deliveryDate" <= @to::date',
      if (term.isNotEmpty) '(d.number ILIKE @term OR d."challanNo" ILIKE @term OR so.number ILIKE @term OR c.name ILIKE @term OR c.code ILIKE @term)',
    ];
    final rows = await _access.q(
      '''
      SELECT d.id::text AS id, d.number, d."challanNo", d."deliveryType"::text AS type, d."deliveryDate"::text AS date, d."totalQty"::float8 AS qty, d."totalAmount"::float8 AS total,
             so.number AS "orderNumber", c.code, c.name AS customer, sp.name AS "salesPerson",
             (SELECT COALESCE(SUM(r."totalQty"), 0) FROM sales_returns r WHERE r."deliveryId" = d.id AND r.status::text <> 'CANCELLED')::float8 AS returned
        FROM sales_deliveries d JOIN customers c ON c.id = d."customerId" LEFT JOIN sales_orders so ON so.id = d."salesOrderId" LEFT JOIN sales_persons sp ON sp.id = d."salesPersonId"
       WHERE d."businessUnitId" = @unit::uuid AND d.status::text = 'SUBMITTED' AND ${scope.areaSql('c')} ${filters.map((f) => 'AND $f').join(' ')}
       ORDER BY d."deliveryDate" DESC, d.number DESC
       LIMIT $listLimit''',
      {'unit': scope.unit.id, 'offices': scope.officeAccess, 'office': officeId, 'from': from == null ? null : salesDay(from), 'to': to == null ? null : salesDay(to), 'term': '%$term%', ...scope.areaParams},
    );
    return [
      for (final r in rows)
        ReturnableDelivery(
          id: r['id'] as String,
          number: r['number'] as String,
          challanNo: r['challanNo'] as String?,
          deliveryType: r['type'] as String,
          date: DateTime.parse(r['date'] as String),
          orderNumber: r['orderNumber'] as String?,
          customerCode: r['code'] as String,
          customer: r['customer'] as String,
          salesPerson: r['salesPerson'] as String?,
          deliveredQty: round3((r['qty'] as num).toDouble()),
          returnedQty: round3((r['returned'] as num).toDouble()),
          totalAmount: (r['total'] as num).toDouble(),
        ),
    ];
  });

  /// A delivery with what can still be returned per line (the ERP's getDeliveryForReturn).
  Future<DeliveryForReturn> deliveryForReturn(SalesScope scope, String deliveryId) => SalesAccess.guard(() => _deliveryForReturn(_access.q, scope, deliveryId));

  Future<DeliveryForReturn> _deliveryForReturn(Query q, SalesScope scope, String deliveryId) async {
    final h = (await q(
      '''
      SELECT d.id::text AS id, d.number, d."challanNo", d."deliveryDate"::text AS date, d.status::text AS status, d."officeId"::text AS "officeId", o.name AS office,
             d."warehouseId"::text AS "warehouseId", d."customerId"::text AS "customerId", c.code, c.name AS customer, c.phone, g.name AS "group", t.name AS territory,
             d."salesPersonId"::text AS "salesPersonId", sp.name AS "salesPerson", d."priceIncludesVat", d."refProjectOutlet", d."shippingAddress", d.remarks,
             d."totalAmount"::float8 AS total, d."itemsTotal"::float8 AS items, d."discountAmount"::float8 AS discount
        FROM sales_deliveries d JOIN customers c ON c.id = d."customerId" LEFT JOIN offices o ON o.id = d."officeId"
        LEFT JOIN customer_groups g ON g.id = c."customerGroupId" LEFT JOIN sales_areas t ON t.id = c."territoryId" LEFT JOIN sales_persons sp ON sp.id = d."salesPersonId"
       WHERE d.id = @id::uuid AND d."businessUnitId" = @unit::uuid AND ${scope.areaSql('c')}''',
      {'id': deliveryId, 'unit': scope.unit.id, ...scope.areaParams},
    ))
        .firstOrNull;
    if (h == null || h['officeId'] == null || !scope.canSeeOffice(h['officeId'] as String)) throw SalesException('Delivery not found.');
    if (h['status'] != 'SUBMITTED') throw SalesException('This delivery was deleted and cannot be returned.');
    final lines = await q(
      '''
      SELECT l.id::text AS id, l."itemId"::text AS "itemId", i.code, i.name, l.uom, l.qty::float8 AS qty, l.rate::float8 AS rate, l."vatPercent"::float8 AS vat,
             l."baseAmount"::float8 AS base, l."vatAmount"::float8 AS "vatAmt", l."aitAmount"::float8 AS ait, l.amount::float8 AS amount,
             (SELECT COALESCE(SUM(rl.qty), 0) FROM sales_return_lines rl JOIN sales_returns r ON r.id = rl."returnId" WHERE rl."deliveryLineId" = l.id AND r.status::text <> 'CANCELLED')::float8 AS returned
        FROM sales_delivery_lines l JOIN items i ON i.id = l."itemId" WHERE l."deliveryId" = @id::uuid ORDER BY l."lineNo"''',
      {'id': deliveryId},
    );
    return DeliveryForReturn(
      id: h['id'] as String,
      number: h['number'] as String,
      challanNo: h['challanNo'] as String?,
      date: DateTime.parse(h['date'] as String),
      officeId: h['officeId'] as String,
      office: h['office'] as String,
      warehouseId: h['warehouseId'] as String?,
      customerId: h['customerId'] as String,
      customerCode: h['code'] as String,
      customer: h['customer'] as String,
      customerPhone: h['phone'] as String?,
      customerGroup: h['group'] as String?,
      territory: h['territory'] as String?,
      salesPersonId: h['salesPersonId'] as String?,
      salesPerson: h['salesPerson'] as String?,
      priceIncludesVat: h['priceIncludesVat'] == true,
      refProjectOutlet: h['refProjectOutlet'] as String?,
      shippingAddress: h['shippingAddress'] as String?,
      remarks: h['remarks'] as String?,
      totalAmount: (h['total'] as num).toDouble(),
      itemsTotal: (h['items'] as num).toDouble(),
      discountAmount: (h['discount'] as num).toDouble(),
      lines: [
        for (final l in lines)
          () {
            final delivered = (l['qty'] as num).toDouble(), returned = round3((l['returned'] as num).toDouble());
            return DeliveryLineForReturn(
              deliveryLineId: l['id'] as String,
              itemId: l['itemId'] as String,
              code: l['code'] as String,
              name: l['name'] as String,
              uom: l['uom'] as String?,
              deliveredQty: delivered,
              returnedQty: returned,
              returnable: round3(math.max(0, delivered - returned)),
              rate: (l['rate'] as num).toDouble(),
              vatPercent: (l['vat'] as num).toDouble(),
              baseAmount: (l['base'] as num).toDouble(),
              vatAmount: (l['vatAmt'] as num).toDouble(),
              aitAmount: (l['ait'] as num).toDouble(),
              amount: (l['amount'] as num).toDouble(),
            );
          }(),
      ],
    );
  }

  // ── Return List / Market Return ────────────────────────────────────────────

  /// Saved returns, newest first (the ERP's listReturns). With no [status] deleted ones show too, as in Managerium.
  Future<List<ReturnRow>> list(SalesScope scope, {String search = '', String? kind, String? mode, String? status, String? officeId, String? salesPersonId, DateTime? from, DateTime? to}) =>
      SalesAccess.guard(() async {
    final term = search.trim();
    final filters = [
      if (officeId != null || scope.officeAccess != null) _officeSql(scope, 'r."officeId"', officeId),
      if (kind != null) 'r.kind::text = @kind',
      if (mode != null) 'r.mode::text = @mode',
      if (status != null) 'r.status::text = @status',
      if (salesPersonId != null) 'r."salesPersonId" = @person::uuid',
      if (from != null) 'r."returnDate" >= @from::date',
      if (to != null) 'r."returnDate" <= @to::date',
      if (term.isNotEmpty) '(r.number ILIKE @term OR r."refNo" ILIKE @term OR r."requestNo" ILIKE @term OR d.number ILIKE @term OR c.name ILIKE @term OR c.code ILIKE @term)',
    ];
    final rows = await _access.q(
      '''
      SELECT r.id::text AS id, r.number, r.kind::text AS kind, r.mode::text AS mode, r.status::text AS status, r."returnDate"::text AS date,
             r."factoryReceivedAt" IS NOT NULL AS received, r."qcAt" IS NOT NULL AS qc, d.number AS "deliveryNumber", o.name AS office,
             c.code, c.name AS customer, r."refProjectOutlet", r."refNo", r."requestNo", r."totalQty"::float8 AS qty, r."totalAmount"::float8 AS total,
             sp.name AS "salesPerson", t.name AS territory,
             (SELECT COALESCE(SUM(l."receivedQty"), 0) FROM sales_return_lines l WHERE l."returnId" = r.id)::float8 AS "receivedQty",
             (SELECT COALESCE(SUM(l."qcQty"), 0) FROM sales_return_lines l WHERE l."returnId" = r.id)::float8 AS "qcQty"
        FROM sales_returns r JOIN customers c ON c.id = r."customerId" LEFT JOIN sales_deliveries d ON d.id = r."deliveryId" LEFT JOIN offices o ON o.id = r."officeId"
        LEFT JOIN sales_persons sp ON sp.id = r."salesPersonId" LEFT JOIN sales_areas t ON t.id = c."territoryId"
       WHERE r."businessUnitId" = @unit::uuid AND ${scope.areaSql('c')} ${filters.map((f) => 'AND $f').join(' ')}
       ORDER BY r."returnDate" DESC, r.number DESC
       LIMIT $listLimit''',
      {
        'unit': scope.unit.id,
        'offices': scope.officeAccess,
        'office': officeId,
        'kind': kind,
        'mode': mode,
        'status': status,
        'person': salesPersonId,
        'from': from == null ? null : salesDay(from),
        'to': to == null ? null : salesDay(to),
        'term': '%$term%',
        ...scope.areaParams,
      },
    );
    return [
      for (final r in rows)
        ReturnRow(
          id: r['id'] as String,
          number: r['number'] as String,
          kind: r['kind'] as String,
          mode: r['mode'] as String,
          status: r['status'] as String,
          marketStage: marketStage(r['status'] as String, received: r['received'] == true, qc: r['qc'] == true),
          date: DateTime.parse(r['date'] as String),
          deliveryNumber: r['deliveryNumber'] as String?,
          office: r['office'] as String?,
          customerCode: r['code'] as String,
          customer: r['customer'] as String,
          refProjectOutlet: r['refProjectOutlet'] as String?,
          refNo: r['refNo'] as String?,
          requestNo: r['requestNo'] as String?,
          totalQty: (r['qty'] as num).toDouble(),
          receivedQty: round3((r['receivedQty'] as num).toDouble()),
          qcQty: round3((r['qcQty'] as num).toDouble()),
          totalAmount: (r['total'] as num).toDouble(),
          salesPerson: r['salesPerson'] as String?,
          territory: r['territory'] as String?,
        ),
    ];
  });

  /// Where a market return is in its flow.
  static String marketStage(String status, {required bool received, required bool qc}) {
    if (status == 'CANCELLED') return 'DELETED';
    if (status == 'DRAFT') return 'PENDING';
    if (qc) return 'QC_DONE';
    if (received) return 'FACTORY_RECEIVED';
    return 'APPROVED';
  }

  // ── Detail ─────────────────────────────────────────────────────────────────

  Future<ReturnDetail?> detail(SalesScope scope, String id) => SalesAccess.guard(() async {
    final h = await _access.one(
      '''
      SELECT r.id::text AS id, r.number, r.kind::text AS kind, r.mode::text AS mode, r.status::text AS status, r."officeId"::text AS "officeId", o.name AS office, w.name AS warehouse,
             d.number AS "deliveryNumber", d."challanNo", c.code, c.name AS customer, c.phone, g.name AS "group", t.name AS territory, sp.name AS "salesPerson",
             r."returnDate"::text AS date, r."priceIncludesVat", r."withoutInvoice", r."shippingAddress", r."refProjectOutlet", r."refNo", r."refDate"::text AS "refDate",
             r."refAmount"::float8 AS "refAmount", r."requestNo", r.reason, r.remarks, r."factoryReceivedAt" IS NOT NULL AS received, r."qcAt" IS NOT NULL AS qc, r."deleteReason",
             r."totalQty"::float8 AS qty, r."itemsTotal"::float8 AS items, r."itemsBase"::float8 AS base, r."vatAmount"::float8 AS vat, r."aitAmount"::float8 AS ait,
             r."discountAmount"::float8 AS discount, r."totalAmount"::float8 AS total
        FROM sales_returns r JOIN customers c ON c.id = r."customerId" LEFT JOIN offices o ON o.id = r."officeId" LEFT JOIN warehouses w ON w.id = r."warehouseId"
        LEFT JOIN sales_deliveries d ON d.id = r."deliveryId" LEFT JOIN customer_groups g ON g.id = c."customerGroupId" LEFT JOIN sales_areas t ON t.id = c."territoryId"
        LEFT JOIN sales_persons sp ON sp.id = r."salesPersonId"
       WHERE r.id = @id::uuid AND r."businessUnitId" = @unit::uuid AND ${scope.areaSql('c')}''',
      {'id': id, 'unit': scope.unit.id, ...scope.areaParams},
    );
    if (h == null) return null;
    final officeId = h['officeId'] as String?;
    if (officeId != null && !scope.canSeeOffice(officeId)) return null;
    final lines = await _access.q(
      '''
      SELECT i.code, i.name, l.uom, l.qty::float8 AS qty, l.rate::float8 AS rate, l."vatPercent"::float8 AS "vatPercent", l."baseAmount"::float8 AS base, l."vatAmount"::float8 AS vat,
             l."aitAmount"::float8 AS ait, l.amount::float8 AS amount, l.reason, l."receivedQty"::float8 AS received, l."qcQty"::float8 AS qc
        FROM sales_return_lines l JOIN items i ON i.id = l."itemId" WHERE l."returnId" = @id::uuid ORDER BY l."lineNo"''',
      {'id': id},
    );
    return ReturnDetail(
      id: h['id'] as String,
      number: h['number'] as String,
      kind: h['kind'] as String,
      mode: h['mode'] as String,
      status: h['status'] as String,
      marketStage: marketStage(h['status'] as String, received: h['received'] == true, qc: h['qc'] == true),
      office: h['office'] as String?,
      warehouse: h['warehouse'] as String?,
      deliveryNumber: h['deliveryNumber'] as String?,
      challanNo: h['challanNo'] as String?,
      customerCode: h['code'] as String,
      customer: h['customer'] as String,
      customerPhone: h['phone'] as String?,
      customerGroup: h['group'] as String?,
      territory: h['territory'] as String?,
      salesPerson: h['salesPerson'] as String?,
      date: DateTime.parse(h['date'] as String),
      priceIncludesVat: h['priceIncludesVat'] == true,
      withoutInvoice: h['withoutInvoice'] == true,
      shippingAddress: h['shippingAddress'] as String?,
      refProjectOutlet: h['refProjectOutlet'] as String?,
      refNo: h['refNo'] as String?,
      refDate: h['refDate'] == null ? null : DateTime.parse(h['refDate'] as String),
      refAmount: (h['refAmount'] as num?)?.toDouble(),
      requestNo: h['requestNo'] as String?,
      reason: h['reason'] as String?,
      remarks: h['remarks'] as String?,
      deleteReason: h['deleteReason'] as String?,
      totals: ReturnTotals(
        totalQty: (h['qty'] as num).toDouble(),
        itemsTotal: (h['items'] as num).toDouble(),
        itemsBase: (h['base'] as num).toDouble(),
        vatAmount: (h['vat'] as num).toDouble(),
        aitAmount: (h['ait'] as num).toDouble(),
        discountAmount: (h['discount'] as num).toDouble(),
        totalAmount: (h['total'] as num).toDouble(),
      ),
      lines: [
        for (final l in lines)
          (
            code: l['code'] as String,
            name: l['name'] as String,
            uom: l['uom'] as String?,
            qty: (l['qty'] as num).toDouble(),
            rate: (l['rate'] as num).toDouble(),
            vatPercent: (l['vatPercent'] as num).toDouble(),
            vatAmount: (l['vat'] as num).toDouble(),
            amount: (l['amount'] as num).toDouble(),
            reason: l['reason'] as String?,
            receivedQty: (l['received'] as num?)?.toDouble(),
            qcQty: (l['qc'] as num?)?.toDouble(),
          ),
      ],
    );
  });

  // ── Form masters ───────────────────────────────────────────────────────────

  /// Warehouses, return reasons, price types, sales forces, territories and the unit's items.
  Future<ReturnMasters> masters(SalesScope scope) => SalesAccess.guard(() async {
    final p = {'unit': scope.unit.id};
    final o = await _orders.masters(scope);
    final warehouses = await _access.q(
      'SELECT w.id::text AS id, w.name, w."officeId"::text AS office FROM warehouses w JOIN offices o ON o.id = w."officeId" WHERE o."businessUnitId" = @unit::uuid ORDER BY w.name',
      p,
    );
    final lists = await _access.q('SELECT id::text AS id, name, "isDefault" FROM price_lists WHERE "businessUnitId" = @unit::uuid ORDER BY "isDefault" DESC, name', p);
    final items = await _access.q(
      '''
      SELECT id::text AS id, code, name, uom, "itemType", "salesRate"::float8 AS rate, "vatPercent"::float8 AS vat, "purchasePrice"::float8 AS cost, mrp::float8 AS mrp
        FROM items WHERE "businessUnitId" = @unit::uuid AND "isActive" ORDER BY name''',
      p,
    );
    final prices = await _access.q(
      'SELECT ip."itemId"::text AS item, ip."priceListId"::text AS list, ip.rate::float8 AS rate FROM item_prices ip JOIN price_lists pl ON pl.id = ip."priceListId" WHERE pl."businessUnitId" = @unit::uuid',
      p,
    );
    final byItem = <String, Map<String, double>>{};
    for (final r in prices) {
      (byItem[r['item'] as String] ??= {})[r['list'] as String] = (r['rate'] as num).toDouble();
    }
    return ReturnMasters(
      warehouses: [for (final w in warehouses) (id: w['id'] as String, name: w['name'] as String, officeId: w['office'] as String)],
      reasons: await reasons(scope),
      priceLists: [for (final l in lists) (id: l['id'] as String, name: l['name'] as String, isDefault: l['isDefault'] == true)],
      salesPersons: o.salesPersons,
      territories: o.territories,
      items: [
        for (final i in items)
          ReturnItem(
            id: i['id'] as String,
            code: i['code'] as String,
            name: i['name'] as String,
            uom: i['uom'] as String,
            itemType: i['itemType'] as String?,
            salesRate: (i['rate'] as num).toDouble(),
            vatPercent: (i['vat'] as num).toDouble(),
            costPrice: (i['cost'] as num?)?.toDouble(),
            mrp: (i['mrp'] as num?)?.toDouble(),
            prices: byItem[i['id']] ?? const {},
          ),
      ],
    );
  });

  /// The unit's return reasons (Sales Setup › Return Reasons), by name.
  Future<List<String>> reasons(SalesScope scope) => SalesAccess.guard(() async => [
        for (final r in await _access.q('SELECT name FROM sales_return_reasons WHERE "businessUnitId" = @unit::uuid ORDER BY name', {'unit': scope.unit.id})) r['name'] as String,
      ]);

  /// The reasons are kept in the ERP's Sales Setup, so adding one needs Create there.
  Future<bool> mayAddReason() => SalesAccess.guard(() => _access.may('/configuration/sales-config/sales-setup', 'create'));

  /// "Manage Return Reasons": adds a reason to the unit's list (the ERP's createSetupRecord "return-reasons").
  Future<void> addReason(SalesScope scope, String name) => SalesAccess.guard(() async {
    if (!await mayAddReason()) throw SalesException('You do not have permission to add return reasons. Ask your administrator for Create on Sales Setup.');
    final n = name.trim();
    if (n.isEmpty) throw SalesException('Enter a name.');
    if (n.length > 100) throw SalesException('Name can be at most 100 characters.');
    final taken = await _access.one('SELECT 1 FROM sales_return_reasons WHERE "businessUnitId" = @unit::uuid AND lower(name) = lower(@name)', {'unit': scope.unit.id, 'name': n});
    if (taken != null) throw SalesException('A return reason with this name already exists.');
    await _access.q(
      'INSERT INTO sales_return_reasons (id, "businessUnitId", name, "createdAt", "updatedAt") VALUES (gen_random_uuid(), @unit::uuid, @name, now(), now())',
      {'unit': scope.unit.id, 'name': n},
    );
  });

  Future<List<OrderCustomer>> customers(SalesScope scope, {String search = '', String? territoryId}) => _orders.customers(scope, search: search, territoryId: territoryId);

  /// The Return Price Setup rate for [reason] effective on [date] (the ERP's returnRates +
  /// returnRateFor); null when the item has none.
  Future<double?> returnRate(SalesScope scope, {required String itemId, required DateTime date, required String reason}) => SalesAccess.guard(() async {
    final r = await _access.one(
      '''
      SELECT "damageRate"::float8 AS damage, "expireRate"::float8 AS expire, "damageExpireRate"::float8 AS both, "soundStockRate"::float8 AS sound
        FROM sales_return_prices WHERE "businessUnitId" = @unit::uuid AND "itemId" = @item::uuid AND "effectiveFrom" <= @date::date
       ORDER BY "effectiveFrom" DESC LIMIT 1''',
      {'unit': scope.unit.id, 'item': itemId, 'date': salesDay(date)},
    );
    if (r == null) return null;
    final rate = returnRateFor((damage: (r['damage'] as num).toDouble(), expire: (r['expire'] as num).toDouble(), both: (r['both'] as num).toDouble(), sound: (r['sound'] as num).toDouble()), reason);
    return rate > 0 ? rate : null;
  });

  // ── Save ───────────────────────────────────────────────────────────────────

  /// The ERP's schema checks, before anything is read.
  static String? validate(ReturnInput input) {
    if (input.officeId.isEmpty) return 'Select an office.';
    if (input.warehouseId.isEmpty) return 'Select a warehouse.';
    if (!kinds.contains(input.kind)) return 'Select a return type.';
    if (input.reason.trim().length > 500) return 'Return reason can be at most 500 characters.';
    if (input.refNo.trim().length > 60) return 'Return ref. no can be at most 60 characters.';
    if (input.requestNo.trim().length > 60) return 'Return req. no can be at most 60 characters.';
    if (input.remarks.trim().length > 500) return 'Remarks can be at most 500 characters.';
    if (input.refAmount != null && input.refAmount! < 0) return 'Return ref. amount cannot be negative.';
    if (input.isReferenced) {
      if (input.deliveryId == null) return 'Select a delivery.';
      if (input.refLines.isEmpty) return 'Enter a return quantity for at least one item.';
      if (input.refLines.length > maxLines) return 'At most $maxLines items.';
      for (final l in input.refLines) {
        if (!(l.qty > 0)) return 'Quantity must be more than 0.';
        if ((l.reason ?? '').trim().length > 100) return 'Return reason can be at most 100 characters.';
      }
    } else {
      if (input.customerId == null) return 'Select a customer.';
      if (input.shippingAddress.trim().length > 500) return 'Shipping address can be at most 500 characters.';
      if (input.lines.isEmpty) return 'Add at least one item.';
      if (input.lines.length > maxLines) return 'At most $maxLines items.';
      for (final l in input.lines) {
        if (!(l.qty > 0)) return 'Quantity must be more than 0.';
        if (l.rate < 0) return 'Return price cannot be negative.';
        if (l.vatPercent < 0 || l.vatPercent > 100) return 'VAT % must be between 0 and 100.';
        if ((l.reason ?? '').trim().length > 100) return 'Return reason can be at most 100 characters.';
      }
    }
    return null;
  }

  /// Validates and prices the return as the ERP's plan() does.
  Future<PreparedReturn> preview(SalesScope scope, ReturnInput input) => SalesAccess.guard(() => _plan(_access.q, scope, input));

  /// Saves the return as Pending. Returns its id and number.
  Future<({String id, String number})> create(SalesScope scope, ReturnInput input) => SalesAccess.guard(() async {
    if (!scope.may('create')) throw SalesException('You do not have permission to create sales returns. Ask your administrator for it.');
    final p = await _plan(_access.q, scope, input);
    Future<T> inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);
    return inTx((t) async {
      await _assertReturnable(t, p);
      final unit = scope.unit.id;
      final prefix = input.kind == 'MARKET' ? 'MRT' : _prefixes[input.mode]!;
      final number = await _number(t, unit, input.officeId, 'SALES_RETURN_$prefix', prefix, input.returnDate);
      final h = p.totals;
      final id = (await t(
        '''
        INSERT INTO sales_returns (id, "businessUnitId", number, kind, mode, status, "officeId", "warehouseId", "customerId", "salesPersonId", "deliveryId", "returnDate",
               "priceIncludesVat", "withoutInvoice", "shippingAddress", "refProjectOutlet", reason, "refNo", "refDate", "refAmount", "requestNo", remarks,
               "totalQty", "itemsTotal", "itemsBase", "vatAmount", "aitAmount", "discountAmount", "totalAmount", "createdBy", "updatedBy", "updatedAt")
        VALUES (gen_random_uuid(), @unit::uuid, @number, @kind::"SalesReturnKind", @mode::"SalesReturnMode", 'DRAFT', @office::uuid, @warehouse::uuid, @customer::uuid, @person::uuid, @delivery::uuid, @date::date,
               @vat, @noInvoice, @shipping, @project, @reason, @refNo, @refDate::date, @refAmount, @requestNo, @remarks,
               @qty, @items, @base, @vatAmt, @ait, @discount, @total, @by, @by, now())
        RETURNING id::text AS id''',
        {
          'unit': unit,
          'number': number,
          'kind': input.kind,
          'mode': input.mode,
          'office': input.officeId,
          'warehouse': input.warehouseId,
          'customer': p.customerId,
          'person': p.salesPersonId,
          'delivery': input.isReferenced ? input.deliveryId : null,
          'date': salesDay(input.returnDate),
          'vat': p.priceIncludesVat,
          'noInvoice': p.withoutInvoice,
          'shipping': p.shippingAddress,
          'project': p.refProjectOutlet,
          'reason': _text(input.reason),
          'refNo': _text(input.refNo),
          'refDate': input.refDate == null ? null : salesDay(input.refDate!),
          'refAmount': input.refAmount,
          'requestNo': _text(input.requestNo),
          'remarks': _text(input.remarks),
          'qty': h.totalQty,
          'items': h.itemsTotal,
          'base': h.itemsBase,
          'vatAmt': h.vatAmount,
          'ait': h.aitAmount,
          'discount': h.discountAmount,
          'total': h.totalAmount,
          'by': userId,
        },
      ))
          .single['id'] as String;
      for (final (n, l) in p.lines.indexed) {
        await t(
          '''
          INSERT INTO sales_return_lines (id, "returnId", "lineNo", "itemId", "deliveryLineId", uom, qty, rate, "vatPercent", "baseAmount", "vatAmount", "aitAmount", amount, reason)
          VALUES (gen_random_uuid(), @r::uuid, @no, @item::uuid, @line::uuid, @uom, @qty, @rate, @vatP, @base, @vat, @ait, @amount, @reason)''',
          {
            'r': id,
            'no': n + 1,
            'item': l.itemId,
            'line': l.deliveryLineId,
            'uom': l.uom,
            'qty': l.qty,
            'rate': l.rate,
            'vatP': l.vatPercent,
            'base': l.baseAmount,
            'vat': l.vatAmount,
            'ait': l.aitAmount,
            'amount': l.amount,
            'reason': _text(l.reason),
          },
        );
      }
      return (id: id, number: number);
    });
  });

  Future<PreparedReturn> _plan(Query q, SalesScope scope, ReturnInput input) async {
    final invalid = validate(input);
    if (invalid != null) throw SalesException(invalid);
    final unit = scope.unit.id;
    final office = (await q('SELECT id::text AS id FROM offices WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': input.officeId, 'unit': unit})).firstOrNull;
    if (office == null || !scope.canSeeOffice(input.officeId)) throw SalesException('Office not found.');
    final warehouse = (await q('SELECT "officeId"::text AS office FROM warehouses WHERE id = @id::uuid', {'id': input.warehouseId})).firstOrNull;
    if (warehouse == null) throw SalesException('Warehouse not found.');
    if (warehouse['office'] != input.officeId) throw SalesException('The warehouse belongs to another office.');
    if (input.salesPersonId != null) {
      final person = await q('SELECT 1 FROM sales_persons WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': input.salesPersonId, 'unit': unit});
      if (person.isEmpty) throw SalesException('Sales force does not belong to the office\'s business unit.');
    }

    if (!input.isReferenced) {
      final customer = (await q(
        'SELECT c."isActive", ${scope.areaSql('c')} AS "inArea" FROM customers c WHERE c.id = @id::uuid AND c."businessUnitId" = @unit::uuid',
        {'id': input.customerId, 'unit': unit, ...scope.areaParams},
      ))
          .firstOrNull;
      if (customer == null) throw SalesException('Customer does not belong to the office\'s business unit.');
      if (customer['isActive'] != true) throw SalesException('Customer is disabled.');
      if (customer['inArea'] != true) throw SalesException('This customer is outside your sales area.');
      final ids = {for (final l in input.lines) l.itemId}.toList();
      final items = {
        for (final i in await q('SELECT id::text AS id, uom FROM items WHERE id::text = ANY(@ids::text[]) AND "businessUnitId" = @unit::uuid', {'ids': ids, 'unit': unit})) i['id'] as String: i['uom'] as String?,
      };
      if (items.length != ids.length) throw SalesException('An item does not belong to the office\'s business unit.');
      final lines = [
        for (final l in input.lines)
          () {
            // No invoice, no VAT to give back.
            final vat = input.withoutInvoice ? 0.0 : l.vatPercent;
            final a = returnLineAmounts(l.qty, l.rate, vat, input.priceIncludesVat);
            return PreparedReturnLine(
              itemId: l.itemId,
              uom: items[l.itemId],
              qty: l.qty,
              rate: round2(l.rate),
              vatPercent: vat,
              baseAmount: a.baseAmount,
              vatAmount: a.vatAmount,
              aitAmount: 0,
              amount: a.amount,
              reason: l.reason,
            );
          }(),
      ];
      return PreparedReturn(
        customerId: input.customerId!,
        salesPersonId: input.salesPersonId,
        priceIncludesVat: input.priceIncludesVat,
        withoutInvoice: input.withoutInvoice,
        shippingAddress: _text(input.shippingAddress),
        lines: lines,
        totals: returnTotals(lines, 0),
      );
    }

    final d = await _deliveryForReturn(q, scope, input.deliveryId!);
    final lines = referencedReturnLines(d, input.refLines);
    final itemsTotal = round2(lines.fold(0.0, (s, l) => s + l.amount));
    return PreparedReturn(
      customerId: d.customerId,
      salesPersonId: input.salesPersonId ?? d.salesPersonId,
      priceIncludesVat: d.priceIncludesVat,
      withoutInvoice: false,
      shippingAddress: d.shippingAddress,
      mode: input.mode,
      refProjectOutlet: d.refProjectOutlet,
      delivery: d,
      lines: lines,
      totals: returnTotals(lines, discountShare(d.discountAmount, d.itemsTotal, itemsTotal)),
    );
  }

  /// Inside the transaction: the delivery is still live and nothing is returned twice (the ERP's assertReturnable).
  Future<void> _assertReturnable(Query t, PreparedReturn p) async {
    final d = p.delivery;
    if (d == null) return;
    await t('SELECT pg_advisory_xact_lock(hashtext(@k))', {'k': 'return:${d.id}'});
    final status = (await t('SELECT status::text AS status FROM sales_deliveries WHERE id = @id::uuid', {'id': d.id})).single['status'];
    if (status != 'SUBMITTED') throw SalesException('This delivery was deleted and cannot be returned.');
    final returned = {
      for (final r in await t(
        '''
        SELECT rl."deliveryLineId"::text AS line, COALESCE(SUM(rl.qty), 0)::float8 AS qty
          FROM sales_return_lines rl JOIN sales_returns r ON r.id = rl."returnId" JOIN sales_delivery_lines dl ON dl.id = rl."deliveryLineId"
         WHERE dl."deliveryId" = @id::uuid AND r.status::text <> 'CANCELLED' GROUP BY rl."deliveryLineId"''',
        {'id': d.id},
      ))
        r['line'] as String: round3((r['qty'] as num).toDouble()),
    };
    final requested = {for (final l in p.lines) l.deliveryLineId!: l.qty};
    for (final l in d.lines) {
      final left = round3(l.deliveredQty - (returned[l.deliveryLineId] ?? 0));
      final want = requested[l.deliveryLineId] ?? 0;
      if (want > left + 1e-9) throw SalesException('${l.name}: only ${_qty(math.max(0, left))} can still be returned.');
    }
    if (p.mode == 'FULL') {
      if (returned.values.any((q) => q > 0)) throw SalesException('Part of this delivery was already returned. Use a partial return.');
      final short = d.lines.where((l) => ((requested[l.deliveryLineId] ?? 0) - l.deliveredQty).abs() > 1e-9).firstOrNull;
      if (short != null) throw SalesException('A full return takes back everything delivered (${short.name}: ${_qty(short.deliveredQty)}).');
    }
  }

  /// `<PREFIX>-<office><YY><MM><00001>`, one counter per document type, office and month (the ERP's officeDocumentNumber).
  Future<String> _number(Query t, String unit, String officeId, String docType, String prefix, DateTime date) async {
    final office = (await t('SELECT code, name FROM offices WHERE id = @id::uuid', {'id': officeId})).firstOrNull;
    final code = (office?['code'] as String?)?.trim() ?? '';
    final officeCode = officeSerialCode(code.isEmpty ? (office?['name'] as String?) : code);
    final seq = await t(
      '''
      INSERT INTO document_sequences ("businessUnitId", "docType", year, "lastNumber", "updatedAt") VALUES (@unit::uuid, @type, @period, 1, now())
      ON CONFLICT ("businessUnitId", "docType", year) DO UPDATE SET "lastNumber" = document_sequences."lastNumber" + 1, "updatedAt" = now()
      RETURNING "lastNumber"''',
      {'unit': unit, 'type': '${docType}_$officeCode', 'period': date.year * 100 + date.month},
    );
    final yy = (date.year % 100).toString().padLeft(2, '0'), mm = date.month.toString().padLeft(2, '0');
    return '$prefix-$officeCode$yy$mm${(seq.single['lastNumber'] as int).toString().padLeft(5, '0')}';
  }
}

String? _text(String? v) {
  final t = v?.trim() ?? '';
  return t.isEmpty ? null : t;
}

String _qty(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

// ── Pure figures (shared by the form and the save) ───────────────────────────

/// Which Return Price Setup rate a reason uses ("Damaged", "Expired", "Packet Torn", …).
double returnRateFor(({double damage, double expire, double both, double sound}) rates, String reason) {
  final damaged = RegExp('damage|torn|broken|leak', caseSensitive: false).hasMatch(reason);
  final expired = RegExp('expir', caseSensitive: false).hasMatch(reason);
  if (damaged && expired) return rates.both;
  if (damaged) return rates.damage;
  if (expired) return rates.expire;
  return rates.sound;
}

/// Amount of [qty] units at [rate], split into base and VAT.
({double baseAmount, double vatAmount, double amount}) returnLineAmounts(double qty, double rate, double vatPercent, bool priceIncludesVat) {
  final gross = round2(qty * rate);
  if (priceIncludesVat) {
    final base = round2(gross / (1 + vatPercent / 100));
    return (baseAmount: base, vatAmount: round2(gross - base), amount: gross);
  }
  final vat = round2(gross * vatPercent / 100);
  return (baseAmount: gross, vatAmount: vat, amount: round2(gross + vat));
}

/// Share of a delivery's header discount given back for [returnedValue] of its [itemsTotal].
double discountShare(double deliveryDiscount, double deliveryItemsTotal, double returnedValue) {
  if (deliveryItemsTotal <= 0) return 0;
  return math.min(returnedValue, round2(deliveryDiscount * returnedValue / deliveryItemsTotal));
}

/// Return lines of a delivery: what the customer paid for these units, the line's own amounts pro rata.
List<PreparedReturnLine> referencedReturnLines(DeliveryForReturn d, List<({String deliveryLineId, double qty, String? reason})> picks) {
  final byId = {for (final l in d.lines) l.deliveryLineId: l};
  final seen = <String>{};
  return [
    for (final e in picks)
      () {
        final l = byId[e.deliveryLineId];
        if (l == null) throw SalesException('A return line does not belong to this delivery.');
        if (!seen.add(l.deliveryLineId)) throw SalesException('A delivery line appears twice.');
        final share = l.deliveredQty > 0 ? e.qty / l.deliveredQty : 0.0;
        final base = round2(l.baseAmount * share), vat = round2(l.vatAmount * share), ait = round2(l.aitAmount * share);
        return PreparedReturnLine(
          itemId: l.itemId,
          deliveryLineId: l.deliveryLineId,
          uom: l.uom,
          qty: e.qty,
          rate: round2(l.rate),
          vatPercent: l.vatPercent,
          baseAmount: base,
          vatAmount: vat,
          aitAmount: ait,
          amount: round2(base + vat + ait),
          reason: e.reason,
        );
      }(),
  ];
}

ReturnTotals returnTotals(List<PreparedReturnLine> lines, double discountAmount) {
  final itemsTotal = round2(lines.fold(0.0, (s, l) => s + l.amount));
  return ReturnTotals(
    totalQty: round3(lines.fold(0.0, (s, l) => s + l.qty)),
    itemsTotal: itemsTotal,
    itemsBase: round2(lines.fold(0.0, (s, l) => s + l.baseAmount)),
    vatAmount: round2(lines.fold(0.0, (s, l) => s + l.vatAmount)),
    aitAmount: round2(lines.fold(0.0, (s, l) => s + l.aitAmount)),
    discountAmount: discountAmount,
    totalAmount: round2(math.max(0, itemsTotal - discountAmount)),
  );
}

// ── Types ────────────────────────────────────────────────────────────────────

class ReturnableDelivery {
  const ReturnableDelivery({required this.id, required this.number, this.challanNo, required this.deliveryType, required this.date, this.orderNumber, required this.customerCode, required this.customer, this.salesPerson, required this.deliveredQty, required this.returnedQty, required this.totalAmount});
  final String id, number, deliveryType, customerCode, customer;
  final String? challanNo, orderNumber, salesPerson;
  final DateTime date;
  final double deliveredQty, returnedQty, totalAmount;

  /// Something is left to return; a full return only while nothing came back yet.
  bool get canReturn => deliveredQty - returnedQty > 1e-9;
  bool get canReturnFull => canReturn && returnedQty == 0;
}

class DeliveryLineForReturn {
  const DeliveryLineForReturn({
    required this.deliveryLineId,
    required this.itemId,
    required this.code,
    required this.name,
    this.uom,
    required this.deliveredQty,
    required this.returnedQty,
    required this.returnable,
    required this.rate,
    required this.vatPercent,
    required this.baseAmount,
    required this.vatAmount,
    required this.aitAmount,
    required this.amount,
  });
  final String deliveryLineId, itemId, code, name;
  final String? uom;
  final double deliveredQty, returnedQty, returnable, rate, vatPercent, baseAmount, vatAmount, aitAmount, amount;
}

class DeliveryForReturn {
  const DeliveryForReturn({
    required this.id,
    required this.number,
    this.challanNo,
    required this.date,
    required this.officeId,
    required this.office,
    this.warehouseId,
    required this.customerId,
    required this.customerCode,
    required this.customer,
    this.customerPhone,
    this.customerGroup,
    this.territory,
    this.salesPersonId,
    this.salesPerson,
    required this.priceIncludesVat,
    this.refProjectOutlet,
    this.shippingAddress,
    this.remarks,
    required this.totalAmount,
    required this.itemsTotal,
    required this.discountAmount,
    required this.lines,
  });
  final String id, number, officeId, office, customerId, customerCode, customer;
  final String? challanNo, warehouseId, customerPhone, customerGroup, territory, salesPersonId, salesPerson, refProjectOutlet, shippingAddress, remarks;
  final DateTime date;
  final bool priceIncludesVat;
  final double totalAmount, itemsTotal, discountAmount;
  final List<DeliveryLineForReturn> lines;

  bool get anyReturned => lines.any((l) => l.returnedQty > 0);
}

class ReturnRow {
  const ReturnRow({
    required this.id,
    required this.number,
    required this.kind,
    required this.mode,
    required this.status,
    required this.marketStage,
    required this.date,
    this.deliveryNumber,
    this.office,
    required this.customerCode,
    required this.customer,
    this.refProjectOutlet,
    this.refNo,
    this.requestNo,
    required this.totalQty,
    required this.receivedQty,
    required this.qcQty,
    required this.totalAmount,
    this.salesPerson,
    this.territory,
  });
  final String id, number, kind, mode, status, marketStage, customerCode, customer;
  final String? deliveryNumber, office, refProjectOutlet, refNo, requestNo, salesPerson, territory;
  final DateTime date;
  final double totalQty, receivedQty, qcQty, totalAmount;
}

typedef ReturnLineView = ({String code, String name, String? uom, double qty, double rate, double vatPercent, double vatAmount, double amount, String? reason, double? receivedQty, double? qcQty});

class ReturnTotals {
  const ReturnTotals({required this.totalQty, required this.itemsTotal, required this.itemsBase, required this.vatAmount, required this.aitAmount, required this.discountAmount, required this.totalAmount});
  final double totalQty, itemsTotal, itemsBase, vatAmount, aitAmount, discountAmount, totalAmount;
}

class ReturnDetail {
  const ReturnDetail({
    required this.id,
    required this.number,
    required this.kind,
    required this.mode,
    required this.status,
    required this.marketStage,
    this.office,
    this.warehouse,
    this.deliveryNumber,
    this.challanNo,
    required this.customerCode,
    required this.customer,
    this.customerPhone,
    this.customerGroup,
    this.territory,
    this.salesPerson,
    required this.date,
    required this.priceIncludesVat,
    required this.withoutInvoice,
    this.shippingAddress,
    this.refProjectOutlet,
    this.refNo,
    this.refDate,
    this.refAmount,
    this.requestNo,
    this.reason,
    this.remarks,
    this.deleteReason,
    required this.totals,
    required this.lines,
  });
  final String id, number, kind, mode, status, marketStage, customerCode, customer;
  final String? office, warehouse, deliveryNumber, challanNo, customerPhone, customerGroup, territory, salesPerson, shippingAddress, refProjectOutlet, refNo, requestNo, reason, remarks, deleteReason;
  final DateTime date;
  final DateTime? refDate;
  final double? refAmount;
  final bool priceIncludesVat, withoutInvoice;
  final ReturnTotals totals;
  final List<ReturnLineView> lines;

  /// "Pending", "Approved", … (a market return shows its stage).
  String get statusLabel => kind == 'MARKET' ? SalesReturnApi.marketStageLabels[marketStage]! : SalesReturnApi.statusLabels[status] ?? status;
}

class ReturnItem {
  const ReturnItem({required this.id, required this.code, required this.name, required this.uom, this.itemType, required this.salesRate, required this.vatPercent, this.costPrice, this.mrp, this.prices = const {}});
  final String id, code, name, uom;
  final String? itemType;
  final double salesRate, vatPercent;
  final double? costPrice, mrp;

  /// Rate per price type.
  final Map<String, double> prices;

  /// The item's rate at a price type, else its sales rate (the ERP form's rateFor).
  double rateFor(String? priceListId) => prices[priceListId] ?? salesRate;
}

class ReturnMasters {
  const ReturnMasters({required this.warehouses, required this.reasons, required this.priceLists, required this.salesPersons, required this.territories, required this.items});
  final List<({String id, String name, String officeId})> warehouses;
  final List<String> reasons;
  final List<({String id, String name, bool isDefault})> priceLists;
  final List<({String id, String name, String? designation})> salesPersons;
  final List<({String id, String name})> territories;
  final List<ReturnItem> items;

  String? get defaultPriceListId => priceLists.where((p) => p.isDefault).firstOrNull?.id ?? priceLists.firstOrNull?.id;

  /// The delivery's warehouse when it is the office's, else the office's first one.
  String? warehouseOf(String? officeId, {String? preferred}) =>
      warehouses.where((w) => w.officeId == officeId && w.id == preferred).firstOrNull?.id ?? warehouses.where((w) => w.officeId == officeId).firstOrNull?.id;
}

class ReturnLineInput {
  const ReturnLineInput({required this.itemId, required this.qty, required this.rate, this.vatPercent = 0, this.reason});
  final String itemId;
  final double qty, rate, vatPercent;
  final String? reason;
}

class ReturnInput {
  const ReturnInput({
    required this.mode,
    this.kind = 'SALES',
    required this.officeId,
    required this.warehouseId,
    required this.returnDate,
    this.salesPersonId,
    this.reason = '',
    this.refNo = '',
    this.refDate,
    this.refAmount,
    this.requestNo = '',
    this.remarks = '',
    this.deliveryId,
    this.refLines = const [],
    this.customerId,
    this.priceIncludesVat = true,
    this.withoutInvoice = false,
    this.shippingAddress = '',
    this.lines = const [],
  });

  /// FULL or PARTIAL (against [deliveryId]), or WITHOUT_REFERENCE.
  final String mode, kind, officeId, warehouseId;
  final DateTime returnDate;
  final String? salesPersonId;
  final String reason, refNo, requestNo, remarks;
  final DateTime? refDate;
  final double? refAmount;

  final String? deliveryId;
  final List<({String deliveryLineId, double qty, String? reason})> refLines;

  final String? customerId;
  final bool priceIncludesVat, withoutInvoice;
  final String shippingAddress;
  final List<ReturnLineInput> lines;

  bool get isReferenced => mode == 'FULL' || mode == 'PARTIAL';
}

class PreparedReturnLine {
  const PreparedReturnLine({required this.itemId, this.deliveryLineId, this.uom, required this.qty, required this.rate, required this.vatPercent, required this.baseAmount, required this.vatAmount, required this.aitAmount, required this.amount, this.reason});
  final String itemId;
  final String? deliveryLineId, uom, reason;
  final double qty, rate, vatPercent, baseAmount, vatAmount, aitAmount, amount;
}

class PreparedReturn {
  const PreparedReturn({required this.customerId, this.salesPersonId, required this.priceIncludesVat, required this.withoutInvoice, this.shippingAddress, this.refProjectOutlet, this.delivery, required this.lines, required this.totals, this.mode});
  final String customerId;
  final String? salesPersonId, shippingAddress, refProjectOutlet, mode;
  final bool priceIncludesVat, withoutInvoice;
  final DeliveryForReturn? delivery;
  final List<PreparedReturnLine> lines;
  final ReturnTotals totals;
}
