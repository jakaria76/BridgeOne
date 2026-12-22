import 'dart:math' as math;

import '../core/database.dart';
import '../rtm/order_api.dart' show officeSerialCode;
import 'order_api.dart';
import 'quotation_api.dart' show QuotationApi, QuotationItem, QuotationMasters, Category;
import 'sales_access.dart';
import 'sales_pricing.dart';

export 'order_api.dart' show OrderCustomer, CustomerCredit, OrderLineInput, OrderTotals, orderTotals, SalesException, SalesScope, round2;

/// Sales › Sales Delivery, ported from the ERP's delivery.service.ts, delivery.schema.ts and
/// stock.service.ts: the deliveries list, the approved orders waiting for delivery ("SO
/// Based"), and saving a Direct delivery or a delivery against an approved order — stock out
/// of the warehouse, the order's delivered quantities, money collected on delivery, and a
/// distributor's RTM stock, exactly as the website does.
class SalesDeliveryApi {
  SalesDeliveryApi(this.db, {required this.userId, Query? query, this.now})
      : _access = SalesAccess(db, userId: userId, query: query),
        _tx = query;
  final Database db;
  final String userId;
  final SalesAccess _access;
  final Query? _tx;
  final DateTime? now;

  static const page = '/sales/deliveries';
  static const listLimit = 1000;
  static const maxLines = 300;

  /// "Type" on a delivery: Sales, Sample or Export.
  static const salesTypes = ['SALES', 'SAMPLE', 'EXPORT'];
  static const typeLabels = {'SALES_ORDER': 'Sales Order', 'DIRECT': 'Direct', 'EXCHANGE': 'Exchange'};

  DateTime get today {
    final n = now ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Sales Delivery');

  SalesOrderApi get _orders => SalesOrderApi(db, userId: userId, query: _tx, now: now);

  // ── Lists ──────────────────────────────────────────────────────────────────

  /// Saved deliveries, newest first (the ERP's listDeliveries without paging).
  Future<List<DeliveryRow>> list(SalesScope scope, {String search = '', String? officeId, DateTime? from, DateTime? to, String? type, String? confirmation}) => SalesAccess.guard(() async {
    final term = search.trim();
    final filters = [
      if (officeId != null) scope.canSeeOffice(officeId) ? 'd."officeId" = @office::uuid' : 'FALSE' else if (scope.officeAccess != null) 'd."officeId"::text = ANY(@offices::text[])',
      if (from != null) 'd."deliveryDate" >= @from::date',
      if (to != null) 'd."deliveryDate" <= @to::date',
      if (type != null) 'd."deliveryType"::text = @type',
      if (confirmation != null) 'd.confirmation::text = @conf',
      if (term.isNotEmpty) '(d.number ILIKE @term OR d."challanNo" ILIKE @term OR d."buyerName" ILIKE @term OR so.number ILIKE @term OR c.name ILIKE @term OR c.code ILIKE @term)',
    ];
    final rows = await _access.q(
      '''
      SELECT d.id::text AS id, d.number, d."challanNo", d."deliveryType"::text AS type, d.confirmation::text AS confirmation, d."deliveryDate"::text AS date,
             COALESCE(NULLIF(d."contactPerson", ''), d."buyerMobile") AS contact, d."totalAmount"::float8 AS total, d."paidAmount"::float8 AS paid,
             c.name AS customer, c.code, so.number AS "orderNumber", o.name AS office
        FROM sales_deliveries d JOIN customers c ON c.id = d."customerId" JOIN offices o ON o.id = d."officeId" LEFT JOIN sales_orders so ON so.id = d."salesOrderId"
       WHERE d."businessUnitId" = @unit::uuid AND d.status::text = 'SUBMITTED' AND ${scope.areaSql('c')} ${filters.map((f) => 'AND $f').join(' ')}
       ORDER BY d."deliveryDate" DESC, d.number DESC
       LIMIT $listLimit''',
      {
        'unit': scope.unit.id,
        'offices': scope.officeAccess,
        'office': officeId,
        'from': from == null ? null : salesDay(from),
        'to': to == null ? null : salesDay(to),
        'type': type,
        'conf': confirmation,
        'term': '%$term%',
        ...scope.areaParams,
      },
    );
    return [
      for (final r in rows)
        DeliveryRow(
          id: r['id'] as String,
          number: r['number'] as String,
          challanNo: r['challanNo'] as String?,
          type: r['type'] as String,
          confirmation: r['confirmation'] as String,
          date: DateTime.parse(r['date'] as String),
          customer: r['customer'] as String,
          customerCode: r['code'] as String,
          contact: r['contact'] as String?,
          orderNumber: r['orderNumber'] as String?,
          office: r['office'] as String,
          total: (r['total'] as num).toDouble(),
          paid: (r['paid'] as num).toDouble(),
        ),
    ];
  });

  /// Approved orders with something left to deliver (the ERP's listApprovedOrders).
  Future<List<ApprovedOrderRow>> approvedOrders(SalesScope scope, {String search = '', String? officeId, DateTime? from, DateTime? to}) => SalesAccess.guard(() async {
    final term = search.trim();
    final filters = [
      if (officeId != null) scope.canSeeOffice(officeId) ? 's."officeId" = @office::uuid' : 'FALSE' else if (scope.officeAccess != null) 's."officeId"::text = ANY(@offices::text[])',
      if (from != null) 's."orderDate" >= @from::date',
      if (to != null) 's."orderDate" <= @to::date',
      if (term.isNotEmpty) '(s.number ILIKE @term OR s."refCustomerPo" ILIKE @term OR c.name ILIKE @term OR c.code ILIKE @term)',
    ];
    final rows = await _access.q(
      '''
      SELECT s.id::text AS id, s.number, s."orderDate"::text AS date, s."expectedDeliveryDate"::text AS "deliveryDate", s."salesTotal"::float8 AS total,
             c.name AS customer, c.code, sp.name AS "salesPerson", o.name AS office,
             (SELECT COALESCE(SUM(l.qty), 0) FROM sales_order_lines l WHERE l."orderId" = s.id)::float8 AS qty,
             (SELECT COALESCE(SUM(l."deliveredQty"), 0) FROM sales_order_lines l WHERE l."orderId" = s.id)::float8 AS delivered
        FROM sales_orders s JOIN customers c ON c.id = s."customerId" JOIN offices o ON o.id = s."officeId" LEFT JOIN sales_persons sp ON sp.id = s."salesPersonId"
       WHERE s."businessUnitId" = @unit::uuid AND s.status::text = 'APPROVED' AND ${scope.areaSql('c')} ${filters.map((f) => 'AND $f').join(' ')}
       ORDER BY s."orderDate" DESC, s.number DESC
       LIMIT $listLimit''',
      {'unit': scope.unit.id, 'offices': scope.officeAccess, 'office': officeId, 'from': from == null ? null : salesDay(from), 'to': to == null ? null : salesDay(to), 'term': '%$term%', ...scope.areaParams},
    );
    return [
      for (final r in rows)
        ApprovedOrderRow(
          id: r['id'] as String,
          number: r['number'] as String,
          date: DateTime.parse(r['date'] as String),
          deliveryDate: DateTime.parse(r['deliveryDate'] as String),
          customer: r['customer'] as String,
          customerCode: r['code'] as String,
          salesPerson: r['salesPerson'] as String?,
          office: r['office'] as String,
          total: (r['total'] as num).toDouble(),
          qty: round3((r['qty'] as num).toDouble()),
          delivered: round3((r['delivered'] as num).toDouble()),
        ),
    ];
  });

  // ── Detail ─────────────────────────────────────────────────────────────────

  Future<DeliveryDetail?> detail(SalesScope scope, String id) => SalesAccess.guard(() async {
    final h = await _access.one(
      '''
      SELECT d.id::text AS id, d.number, d."challanNo", d."deliveryType"::text AS type, d.confirmation::text AS confirmation, d."officeId"::text AS "officeId", o.name AS office,
             w.id::text AS "warehouseId", w.name AS warehouse, so.number AS "orderNumber", c.name AS customer, c.code, COALESCE(c."billingContactNo", c.phone) AS phone,
             sp.name AS "salesPerson", d."deliveryDate"::text AS date, d."dueDate"::text AS "dueDate", d."shippingAddress", d."contactPerson", d."refCustomerPo", d."refCustomerPoDate"::text AS "poDate",
             d."refProjectOutlet", d."paymentMethod"::text AS "paymentMethod", d."paymentTermDays", d."priceIncludesVat", d."salesType"::text AS "salesType", d.terms, d.remarks,
             d."totalQty"::float8 AS qty, d."itemsTotal"::float8 AS items, d."itemsBase"::float8 AS base, d."vatAmount"::float8 AS vat, d."aitAmount"::float8 AS ait,
             d."discountAmount"::float8 AS discount, d."deliveryCharge"::float8 AS delivery, d."unloadingCharge"::float8 AS unloading, d."totalAmount"::float8 AS total, d."paidAmount"::float8 AS paid,
             (SELECT COALESCE(SUM(r."totalAmount"), 0) FROM sales_returns r WHERE r."deliveryId" = d.id AND r.status::text = 'SUBMITTED')::float8 AS returned,
             d."vatChallanNo", d."refInvoice", d."referredBy", d."buyerName", d."buyerMobile", d."vehicleNo", d."driverName", d."driverPhone", d."transporterName", d."securityCode",
             de.name AS "driverEmployee", to_char(d."deliveredAt" AT TIME ZONE 'Asia/Dhaka', 'HH24:MI') AS "deliveryTime",
             COALESCE(v."vehicleSize", d."vehicleSize") AS "vehicleSize", COALESCE(v."vehicleName", d."vehicleName") AS "vehicleName",
             COALESCE(v."serviceProvider", d."serviceProvider") AS "serviceProvider"
        FROM sales_deliveries d JOIN customers c ON c.id = d."customerId" JOIN offices o ON o.id = d."officeId" LEFT JOIN warehouses w ON w.id = d."warehouseId"
        LEFT JOIN sales_orders so ON so.id = d."salesOrderId" LEFT JOIN sales_persons sp ON sp.id = d."salesPersonId"
        LEFT JOIN vehicles v ON v.id = d."vehicleId" LEFT JOIN employees de ON de.id = d."driverEmployeeId"
       WHERE d.id = @id::uuid AND d."businessUnitId" = @unit::uuid AND ${scope.areaSql('c')}''',
      {'id': id, 'unit': scope.unit.id, ...scope.areaParams},
    );
    if (h == null || !scope.canSeeOffice(h['officeId'] as String)) return null;
    final lines = await _access.q(
      '''
      SELECT i.code, i.name, l."itemId"::text AS "itemId", l.uom, l."altUom", l."altUomFactor"::float8 AS factor, l.qty::float8 AS qty, l.rate::float8 AS rate,
             l."discountPercent"::float8 AS disc, l."vatPercent"::float8 AS vat, l."aitPercent"::float8 AS ait, l.amount::float8 AS amount
        FROM sales_delivery_lines l JOIN items i ON i.id = l."itemId" WHERE l."deliveryId" = @id::uuid ORDER BY l."lineNo"''',
      {'id': id},
    );
    final total = (h['total'] as num).toDouble(), paid = (h['paid'] as num).toDouble(), returned = (h['returned'] as num).toDouble();
    return DeliveryDetail(
      id: h['id'] as String,
      number: h['number'] as String,
      challanNo: h['challanNo'] as String?,
      type: h['type'] as String,
      confirmation: h['confirmation'] as String,
      office: h['office'] as String,
      warehouse: h['warehouse'] as String?,
      orderNumber: h['orderNumber'] as String?,
      customer: h['customer'] as String,
      customerCode: h['code'] as String,
      customerPhone: h['phone'] as String?,
      salesPerson: h['salesPerson'] as String?,
      date: DateTime.parse(h['date'] as String),
      dueDate: DateTime.parse(h['dueDate'] as String),
      shippingAddress: h['shippingAddress'] as String?,
      contactPerson: h['contactPerson'] as String?,
      refCustomerPo: h['refCustomerPo'] as String?,
      refCustomerPoDate: h['poDate'] == null ? null : DateTime.parse(h['poDate'] as String),
      refProjectOutlet: h['refProjectOutlet'] as String?,
      paymentMethod: h['paymentMethod'] as String,
      paymentTermDays: h['paymentTermDays'] as int,
      priceIncludesVat: h['priceIncludesVat'] == true,
      salesType: h['salesType'] as String,
      terms: h['terms'] as String?,
      remarks: h['remarks'] as String?,
      deliveryTime: h['deliveryTime'] as String?,
      vatChallanNo: h['vatChallanNo'] as String?,
      refInvoice: h['refInvoice'] as String?,
      referredBy: h['referredBy'] as String?,
      buyer: [h['buyerName'], h['buyerMobile']].whereType<String>().where((v) => v.trim().isNotEmpty).join(' · '),
      vehicle: [h['vehicleNo'], h['vehicleName'], h['vehicleSize']].whereType<String>().where((v) => v.trim().isNotEmpty).join(' · '),
      driver: [h['driverEmployee'] ?? h['driverName'], h['driverPhone']].whereType<String>().where((v) => v.trim().isNotEmpty).join(' · '),
      transporter: [h['transporterName'], h['serviceProvider']].whereType<String>().where((v) => v.trim().isNotEmpty).join(' · '),
      securityCode: h['securityCode'] as String?,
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
        salesTotal: total,
      ),
      paid: paid,
      returned: returned,
      pending: round2(math.max(0, total - returned - paid)),
      lines: [
        for (final l in lines)
          (
            code: l['code'] as String,
            name: l['name'] as String,
            uom: l['uom'] as String? ?? '',
            altUom: l['altUom'] as String?,
            altUomFactor: (l['factor'] as num?)?.toDouble(),
            qty: (l['qty'] as num).toDouble(),
            rate: (l['rate'] as num).toDouble(),
            discountPercent: (l['disc'] as num).toDouble(),
            vatPercent: (l['vat'] as num).toDouble(),
            aitPercent: (l['ait'] as num).toDouble(),
            amount: (l['amount'] as num).toDouble(),
          ),
      ],
    );
  });

  // ── Form masters ───────────────────────────────────────────────────────────

  /// Items, categories, price types (the default first), territories, sales forces,
  /// warehouses of the offices, and the unit's default terms to pick from.
  Future<DeliveryMasters> masters(SalesScope scope) => SalesAccess.guard(() async {
    final base = await QuotationApi(db, userId: userId, query: _tx).masters(scope);
    final o = await _orders.masters(scope);
    final p = {'unit': scope.unit.id};
    final lists = await _access.q('SELECT id::text AS id, name, "isDefault" FROM price_lists WHERE "businessUnitId" = @unit::uuid ORDER BY "isDefault" DESC, name', p);
    final warehouses = await _access.q(
      'SELECT w.id::text AS id, w.name, w."officeId"::text AS office FROM warehouses w JOIN offices o ON o.id = w."officeId" WHERE o."businessUnitId" = @unit::uuid ORDER BY w.name',
      p,
    );
    final terms = await _access.q(
      '''
      SELECT t.content, t."isDefault" FROM terms_conditions t
       WHERE t."businessUnitId" = @unit::uuid AND t.domain::text = 'SALES'
         AND EXISTS (SELECT 1 FROM term_applicability a WHERE a."termId" = t.id AND a."documentType"::text IN ('SALES_ORDER', 'SALES_DELIVERY'))
       ORDER BY t."sortOrder", t."createdAt"''',
      p,
    );
    final vehicles = await _access.q(
      '''
      SELECT v.id::text AS id, v."vehicleNumber" AS number, v."vehicleSize" AS size, v."vehicleName" AS name, v."chassisNumber" AS chassis, v."serviceProvider" AS provider,
             v."contactNumber" AS contact, v."driverEmployeeId"::text AS "driverId", e.name AS "driverEmployee", v."driverName", v."driverContact", v."securityCode"
        FROM vehicles v LEFT JOIN employees e ON e.id = v."driverEmployeeId"
       WHERE v."businessUnitId" = @unit::uuid AND v."isActive" ORDER BY v."vehicleNumber"''',
      p,
    );
    final drivers = await _access.q(
      '''
      SELECT e.id::text AS id, e.name, COALESCE(NULLIF(e.mobile, ''), e."officialContact") AS mobile, e."employeeCode" AS code
        FROM employees e JOIN offices o ON o.id = e."officeId"
       WHERE o."businessUnitId" = @unit::uuid AND e."isActive" ORDER BY e.name''',
      p,
    );
    return DeliveryMasters(
      base: base,
      vehicles: [
        for (final v in vehicles)
          DeliveryVehicle(
            id: v['id'] as String,
            number: v['number'] as String,
            size: v['size'] as String?,
            name: v['name'] as String?,
            chassisNumber: v['chassis'] as String?,
            serviceProvider: v['provider'] as String?,
            contactNumber: v['contact'] as String?,
            driverEmployeeId: v['driverId'] as String?,
            driverEmployeeName: v['driverEmployee'] as String?,
            driverName: v['driverName'] as String?,
            driverContact: v['driverContact'] as String?,
            securityCode: v['securityCode'] as String?,
          ),
      ],
      drivers: [for (final d in drivers) (id: d['id'] as String, name: d['name'] as String, mobile: d['mobile'] as String?, code: d['code'] as String?)],
      priceLists: [for (final l in lists) (id: l['id'] as String, name: l['name'] as String, isDefault: l['isDefault'] == true)],
      territories: o.territories,
      salesPersons: o.salesPersons,
      warehouses: [for (final w in warehouses) (id: w['id'] as String, name: w['name'] as String, officeId: w['office'] as String)],
      terms: [for (final t in terms) (text: t['content'] as String, isDefault: t['isDefault'] == true)],
    );
  });

  Future<List<OrderCustomer>> customers(SalesScope scope, {String search = '', String? territoryId}) => _orders.customers(scope, search: search, territoryId: territoryId);

  Future<CustomerCredit> credit(SalesScope scope, String customerId) => _orders.credit(scope, customerId);

  /// One customer of the sales area (after Add Customer), as the picker gives it.
  Future<OrderCustomer?> customer(SalesScope scope, String id) => _orders.customer(scope, id);

  /// The default rate of each item for the customer at the price type (Sales Config), still editable on the delivery.
  Future<Map<String, ResolvedPrice>> rates(SalesScope scope, {required String officeId, required String customerId, String? priceListId, required List<String> itemIds}) =>
      _orders.rates(scope, officeId: officeId, customerId: customerId, priceListId: priceListId, qtyOf: {for (final i in itemIds) i: 0});

  /// Stock of an item in a warehouse; null with "Hide Stock In Sales".
  Future<double?> stock(SalesScope scope, String warehouseId, String itemId) => SalesAccess.guard(() async {
    if (scope.hideStock) return null;
    final r = await _access.one('SELECT COALESCE(SUM(qty), 0)::float8 AS qty FROM stock_entries WHERE "warehouseId" = @w::uuid AND "itemId" = @i::uuid', {'w': warehouseId, 'i': itemId});
    return round3((r!['qty'] as num).toDouble());
  });

  /// An approved order with what is left to deliver per line (the ERP's getOrderForDelivery).
  Future<OrderForDelivery> orderForDelivery(SalesScope scope, String orderId) => SalesAccess.guard(() async {
    final h = await _access.one(
      '''
      SELECT s.id::text AS id, s.number, s.status::text AS status, s."officeId"::text AS "officeId", o.name AS office, s."customerId"::text AS "customerId", c.name AS customer, c.code,
             COALESCE(c."billingContactNo", c.phone) AS phone, c."creditLimit"::float8 AS "creditLimit", s."salesPersonId"::text AS "salesPersonId", sp.name AS "salesPerson",
             s."shipToAddressId"::text AS "shipToAddressId", s."shippingAddress", s."contactPerson", s."refCustomerPo", s."refCustomerPoDate"::text AS "poDate", s."refProjectOutlet",
             s."orderDate"::text AS date, s."expectedDeliveryDate"::text AS "deliveryDate", s.terms, s.remarks, s."orderType"::text AS "orderType",
             s."paymentMethod"::text AS "paymentMethod", s."paymentTermDays", s."priceIncludesVat", s."discountAmount"::float8 AS discount, s."itemsTotal"::float8 AS "itemsTotal",
             s."deliveryCharge"::float8 AS "deliveryCharge", s."unloadingCharge"::float8 AS "unloadingCharge",
             EXISTS (SELECT 1 FROM sales_deliveries d WHERE d."salesOrderId" = s.id AND d.status::text = 'SUBMITTED' AND d."deliveryCharge" + d."unloadingCharge" > 0) AS "chargesBilled"
        FROM sales_orders s JOIN customers c ON c.id = s."customerId" JOIN offices o ON o.id = s."officeId" LEFT JOIN sales_persons sp ON sp.id = s."salesPersonId"
       WHERE s.id = @id::uuid AND s."businessUnitId" = @unit::uuid AND ${scope.areaSql('c')}''',
      {'id': orderId, 'unit': scope.unit.id, ...scope.areaParams},
    );
    if (h == null || !scope.canSeeOffice(h['officeId'] as String)) throw SalesException('Sales order not found.');
    if (h['status'] != 'APPROVED') throw SalesException('Only approved orders can be delivered.');
    final lines = await _access.q(
      '''
      SELECT l.id::text AS id, l."itemId"::text AS "itemId", i.code, i.name, l.uom, l."altUom", l."altUomFactor"::float8 AS factor, l.qty::float8 AS qty, l."deliveredQty"::float8 AS delivered,
             COALESCE(i."deliveryTolerancePercent", 0)::float8 AS tolerance, l."unitPrice"::float8 AS rate, l."discountPercent"::float8 AS disc, l."vatPercent"::float8 AS vat, l."aitPercent"::float8 AS ait
        FROM sales_order_lines l JOIN items i ON i.id = l."itemId" WHERE l."orderId" = @id::uuid ORDER BY l."lineNo"''',
      {'id': orderId},
    );
    final addresses = await _access.q('SELECT id::text AS id, label, address, "isDefault" FROM customer_addresses WHERE "customerId" = @c::uuid ORDER BY "isDefault" DESC, "sortOrder"', {'c': h['customerId']});
    return OrderForDelivery(
      id: h['id'] as String,
      number: h['number'] as String,
      officeId: h['officeId'] as String,
      office: h['office'] as String,
      customerId: h['customerId'] as String,
      customer: h['customer'] as String,
      customerCode: h['code'] as String,
      customerPhone: h['phone'] as String?,
      creditLimit: (h['creditLimit'] as num?)?.toDouble(),
      salesPersonId: h['salesPersonId'] as String?,
      salesPerson: h['salesPerson'] as String?,
      shipToAddressId: h['shipToAddressId'] as String?,
      shippingAddress: h['shippingAddress'] as String?,
      contactPerson: h['contactPerson'] as String?,
      refCustomerPo: h['refCustomerPo'] as String?,
      refCustomerPoDate: h['poDate'] == null ? null : DateTime.parse(h['poDate'] as String),
      refProjectOutlet: h['refProjectOutlet'] as String?,
      date: DateTime.parse(h['date'] as String),
      deliveryDate: DateTime.parse(h['deliveryDate'] as String),
      terms: h['terms'] as String?,
      remarks: h['remarks'] as String?,
      orderType: h['orderType'] as String,
      paymentMethod: h['paymentMethod'] as String,
      paymentTermDays: h['paymentTermDays'] as int,
      priceIncludesVat: h['priceIncludesVat'] == true,
      discountAmount: (h['discount'] as num).toDouble(),
      itemsTotal: (h['itemsTotal'] as num).toDouble(),
      deliveryCharge: h['chargesBilled'] == true ? 0 : (h['deliveryCharge'] as num).toDouble(),
      unloadingCharge: h['chargesBilled'] == true ? 0 : (h['unloadingCharge'] as num).toDouble(),
      addresses: [for (final a in addresses) (id: a['id'] as String, label: a['label'] as String, address: a['address'] as String, isDefault: a['isDefault'] == true)],
      lines: [
        for (final l in lines)
          () {
            final qty = (l['qty'] as num).toDouble(), delivered = (l['delivered'] as num).toDouble(), tolerance = (l['tolerance'] as num).toDouble();
            return OrderLineForDelivery(
              orderLineId: l['id'] as String,
              itemId: l['itemId'] as String,
              code: l['code'] as String,
              name: l['name'] as String,
              uom: l['uom'] as String,
              altUom: l['altUom'] as String?,
              altUomFactor: (l['factor'] as num?)?.toDouble(),
              qty: qty,
              delivered: round3(delivered),
              remaining: round3(math.max(0, qty - delivered)),
              maxQty: round3(math.max(0, qty * (1 + tolerance / 100) - delivered)),
              unitPrice: (l['rate'] as num).toDouble(),
              discountPercent: (l['disc'] as num).toDouble(),
              vatPercent: (l['vat'] as num).toDouble(),
              aitPercent: (l['ait'] as num).toDouble(),
            );
          }(),
      ],
    );
  });

  // ── Save ───────────────────────────────────────────────────────────────────

  /// The ERP's PHONE and "HH:MM" patterns.
  static final phonePattern = RegExp(r'^\+?[0-9()\-\s]{5,30}$');
  static final timePattern = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');

  /// The ERP's deliveryInputSchema checks, with its messages.
  static String? validate(DeliveryInput input) {
    if (input.officeId.isEmpty) return 'Select an office.';
    if (input.warehouseId.isEmpty) return 'Select a warehouse.';
    if (input.salesOrderId == null && (input.customerId ?? '').isEmpty) return 'Select a customer.';
    for (final (label, value, max) in [
      ('Ship to', input.shippingAddress, 500),
      ('Contact to', input.contactPerson, 150),
      ('Ref customer PO', input.refCustomerPo, 60),
      ('Ref project/outlet', input.refProjectOutlet, 150),
      ('Remarks', input.remarks, 500),
      ('Terms and conditions', input.terms, 4000),
      ('Challan no', input.challanNo, 30),
      ('VAT challan no', input.vatChallanNo, 40),
      ('Ref invoice', input.refInvoice, 60),
      ('Referred by', input.referredBy, 150),
      ('Name', input.buyerName, 150),
      ('Vehicle no', input.transport.vehicleNo, 40),
      ('Vehicle size', input.transport.vehicleSize, 50),
      ('Vehicle name', input.transport.vehicleName, 100),
      ('Chassis number', input.transport.chassisNumber, 60),
      ('Service provider', input.transport.serviceProvider, 150),
      ('Driver name', input.transport.driverName, 100),
      ('Transporter', input.transport.transporterName, 150),
      ('Security code', input.transport.securityCode, 40),
    ]) {
      if (value.trim().length > max) return '$label must be at most $max characters.';
    }
    for (final (label, value) in [('Mobile no', input.buyerMobile), ('Driver mobile', input.transport.driverPhone), ('Vehicle contact number', input.transport.vehicleContact)]) {
      final v = value.trim();
      if (v.isNotEmpty && (v.length > 30 || !phonePattern.hasMatch(v))) return 'Enter a valid ${label.toLowerCase()}.';
    }
    if (input.deliveryTime case final time? when !timePattern.hasMatch(time)) return 'Use a time like 09:30.';
    if (input.paymentTermDays < 0 || input.paymentTermDays > 365) return 'Payment term days must be from 0 to 365.';
    for (final (label, v) in [('Discount', input.discountAmount), ('Delivery charge', input.deliveryCharge), ('Unloading charge', input.unloadingCharge), ('Payment amount', input.paidAmount)]) {
      if (v < 0) return '$label cannot be negative.';
    }
    final all = input.orderLines.length + input.lines.length;
    if (all == 0) return input.salesOrderId == null ? 'Add at least one item.' : 'Enter a delivery quantity for at least one item.';
    if (all > maxLines) return 'At most $maxLines items.';
    if ({for (final l in input.orderLines) l.orderLineId}.length != input.orderLines.length) return 'An order line appears twice.';
    for (final l in input.orderLines) {
      if (!(l.qty > 0)) return 'Quantity must be more than 0.';
    }
    for (final l in input.lines) {
      final e = SalesOrderApi.validateLine(l);
      if (e != null) return e;
    }
    return null;
  }

  /// Validates and prices the delivery as the ERP's plan() does: lines, totals and header.
  Future<PreparedDelivery> preview(SalesScope scope, DeliveryInput input) => SalesAccess.guard(() => _plan(_access.q, scope, input));

  /// Saves the delivery (Pending confirmation) and applies its effects. Returns its number and challan.
  Future<({String id, String number, String challanNo})> create(SalesScope scope, DeliveryInput input) => SalesAccess.guard(() async {
    if (!scope.may('create')) throw SalesException('You do not have permission to create sales deliveries. Ask your administrator for it.');
    final p = await _plan(_access.q, scope, input);
    Future<T> inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);
    return inTx((t) async {
      final unit = scope.unit.id;
      final number = await _number(t, unit, input.officeId, 'SALES_DELIVERY', 'SD', input.deliveryDate);
      final challanNo = _text(input.challanNo) ?? await _number(t, unit, input.officeId, 'DELIVERY_CHALLAN', 'CH', input.deliveryDate);
      final tr = input.transport;
      final others = tr.vehicleId == null;
      final h = p.totals;
      final id = (await t(
        '''
        INSERT INTO sales_deliveries (id, "businessUnitId", number, "challanNo", "officeId", "warehouseId", "salesOrderId", "customerId", "salesPersonId", "deliveryType",
               "deliveryDate", "deliveredAt", "dueDate", status, confirmation, "shipToAddressId", "shippingAddress", "billingAddress", "contactPerson",
               "refCustomerPo", "refCustomerPoDate", "refProjectOutlet", "paymentMethod", "paymentTermDays", "priceIncludesVat", "salesType",
               "totalQty", "itemsTotal", "itemsBase", "vatAmount", "aitAmount", "discountAmount", "deliveryCharge", "unloadingCharge", "totalAmount", "paidAmount",
               terms, remarks, "vatChallanNo", "refInvoice", "referredBy", "buyerName", "buyerMobile", "vehicleId", "vehicleNo", "vehicleSize", "vehicleName",
               "chassisNumber", "serviceProvider", "vehicleContact", "driverEmployeeId", "driverName", "driverPhone", "transporterName", "securityCode",
               "createdBy", "updatedBy", "updatedAt")
        VALUES (gen_random_uuid(), @unit::uuid, @number, @challan, @office::uuid, @warehouse::uuid, @order::uuid, @customer::uuid, @person::uuid, @type::"DeliveryType",
               @date::date, (@date::date + @time::time) AT TIME ZONE 'Asia/Dhaka', @due::date, 'SUBMITTED', 'PENDING', @shipTo::uuid, @shipping, @billing, @contact,
               @po, @poDate::date, @project, @method::"PaymentMethod", @termDays, @vat, @salesType::"SalesOrderType",
               @qty, @items, @base, @vatAmt, @ait, @discount, @delivery, @unloading, @total, @paid,
               @terms, @remarks, @vatChallan, @refInvoice, @referredBy, @buyerName, @buyerMobile, @vehicle::uuid, @vehicleNo, @vehicleSize, @vehicleName,
               @chassis, @provider, @vehicleContact, @driver::uuid, @driverName, @driverPhone, @transporter, @security,
               @by, @by, now())
        RETURNING id::text AS id''',
        {
          'unit': unit,
          'number': number,
          'challan': challanNo,
          'office': input.officeId,
          'warehouse': input.warehouseId,
          'order': input.salesOrderId,
          'customer': p.customerId,
          'person': p.salesPersonId,
          'type': input.salesOrderId == null ? 'DIRECT' : 'SALES_ORDER',
          'date': salesDay(input.deliveryDate),
          'due': salesDay(input.deliveryDate.add(Duration(days: input.paymentTermDays))),
          'shipTo': p.shipToAddressId,
          'shipping': p.shippingAddress,
          'billing': p.billingAddress,
          'contact': p.contactPerson,
          'po': _text(input.refCustomerPo),
          'poDate': input.refCustomerPoDate == null ? null : salesDay(input.refCustomerPoDate!),
          'project': _text(input.refProjectOutlet),
          'method': input.paymentMethod,
          'termDays': input.paymentTermDays,
          'vat': p.priceIncludesVat,
          'salesType': input.salesType,
          'qty': h.totalQty,
          'items': h.itemsTotal,
          'base': h.itemsBase,
          'vatAmt': h.vatAmount,
          'ait': h.aitAmount,
          'discount': h.discountAmount,
          'delivery': h.deliveryCharge,
          'unloading': h.unloadingCharge,
          'total': h.salesTotal,
          'paid': round2(input.paidAmount),
          'terms': _text(input.terms),
          'remarks': _text(input.remarks),
          'time': input.deliveryTime,
          'vatChallan': _text(input.vatChallanNo),
          'refInvoice': _text(input.refInvoice),
          'referredBy': _text(input.referredBy),
          'buyerName': _text(input.buyerName),
          'buyerMobile': _text(input.buyerMobile),
          'vehicle': tr.vehicleId,
          'vehicleNo': p.vehicleNo,
          // An "Others" vehicle keeps its typed details; a registered one reads them from the vehicle list.
          'vehicleSize': others ? _text(tr.vehicleSize) : null,
          'vehicleName': others ? _text(tr.vehicleName) : null,
          'chassis': others ? _text(tr.chassisNumber) : null,
          'provider': others ? _text(tr.serviceProvider) : null,
          'vehicleContact': others ? _text(tr.vehicleContact) : null,
          'driver': tr.driverEmployeeId,
          'driverName': _text(tr.driverName),
          'driverPhone': _text(tr.driverPhone),
          'transporter': _text(tr.transporterName),
          'security': _text(tr.securityCode),
          'by': userId,
        },
      ))
          .single['id'] as String;
      for (final (n, l) in p.lines.indexed) {
        final a = h.lines[n];
        await t(
          '''
          INSERT INTO sales_delivery_lines (id, "deliveryId", "lineNo", "itemId", "orderLineId", uom, "altUom", "altUomFactor", qty, rate, "discountPercent", "vatPercent", "aitPercent",
                 "grossAmount", "baseAmount", "vatAmount", "aitAmount", amount)
          VALUES (gen_random_uuid(), @d::uuid, @no, @item::uuid, @orderLine::uuid, @uom, @altUom, @factor, @qty, @rate, @disc, @vat, @ait, @gross, @base, @vatAmt, @aitAmt, @amount)''',
          {
            'd': id,
            'no': n + 1,
            'item': l.itemId,
            'orderLine': l.orderLineId,
            'uom': l.uom,
            'altUom': l.altUom,
            'factor': l.altUomFactor,
            'qty': l.qty,
            'rate': l.unitPrice,
            'disc': l.discountPercent,
            'vat': l.vatPercent,
            'ait': l.aitPercent,
            'gross': a.grossAmount,
            'base': a.baseAmount,
            'vatAmt': a.vatAmount,
            'aitAmt': a.aitAmount,
            'amount': a.lineTotal,
          },
        );
      }
      await _applyEffects(t, unit, id, number, input, p);
      return (id: id, number: number, challanNo: challanNo);
    });
  });

  /// Stock out of the warehouse, the order's delivered quantities, money collected on
  /// delivery, and the distributor's stock (the ERP's applyEffects).
  Future<void> _applyEffects(Query t, String unit, String deliveryId, String number, DeliveryInput input, PreparedDelivery p) async {
    final warehouseId = input.warehouseId;
    await t('SELECT pg_advisory_xact_lock(hashtext(@k))', {'k': 'stock:$warehouseId'});
    final needs = <String, double>{};
    for (final l in p.lines) {
      needs[l.itemId] = (needs[l.itemId] ?? 0) + l.qty;
    }
    final levels = {
      for (final r in await t(
        'SELECT "itemId"::text AS item, COALESCE(SUM(qty), 0)::float8 AS qty FROM stock_entries WHERE "warehouseId" = @w::uuid AND "itemId"::text = ANY(@ids::text[]) GROUP BY "itemId"',
        {'w': warehouseId, 'ids': needs.keys.toList()},
      ))
        r['item'] as String: round3((r['qty'] as num).toDouble()),
    };
    final names = {for (final l in p.lines) l.itemId: l.name};
    final short = [
      for (final e in needs.entries)
        if ((levels[e.key] ?? 0) + 1e-9 < e.value) '${names[e.key]} (need ${round3(e.value)}, in stock ${levels[e.key] ?? 0})',
    ];
    if (short.isNotEmpty) throw SalesException('Not enough stock in the warehouse: ${short.join('; ')}.');
    for (final l in p.lines) {
      await t(
        '''INSERT INTO stock_entries (id, "businessUnitId", "warehouseId", "itemId", qty, source, "sourceId", "postingDate", remarks, "createdBy")
           VALUES (gen_random_uuid(), @unit::uuid, @w::uuid, @item::uuid, @qty, 'SALES_DELIVERY', @d::uuid, @date::date, @number, @by)''',
        {'unit': unit, 'w': warehouseId, 'item': l.itemId, 'qty': -l.qty, 'd': deliveryId, 'date': salesDay(input.deliveryDate), 'number': number, 'by': userId},
      );
    }

    if (input.salesOrderId case final orderId?) {
      final status = (await t('SELECT status::text AS status FROM sales_orders WHERE id = @id::uuid FOR UPDATE', {'id': orderId})).single['status'];
      if (status != 'APPROVED') throw SalesException('The sales order is no longer open for delivery.');
      for (final l in p.lines) {
        if (l.orderLineId == null) continue;
        final updated = await t(
          '''
          UPDATE sales_order_lines l SET "deliveredQty" = l."deliveredQty" + @qty FROM items i
           WHERE l.id = @id::uuid AND i.id = l."itemId" AND l."deliveredQty" <= round(l.qty * (1 + COALESCE(i."deliveryTolerancePercent", 0) / 100) - @qty, 3)
          RETURNING l.id''',
          {'id': l.orderLineId, 'qty': l.qty},
        );
        if (updated.isEmpty) {
          final r = (await t(
            'SELECT (l.qty * (1 + COALESCE(i."deliveryTolerancePercent", 0) / 100) - l."deliveredQty")::float8 AS left FROM sales_order_lines l JOIN items i ON i.id = l."itemId" WHERE l.id = @id::uuid',
            {'id': l.orderLineId},
          ))
              .single;
          throw SalesException('${l.name}: only ${round3(math.max(0, (r['left'] as num).toDouble()))} can still be delivered on this order.');
        }
      }
      final complete = (await t('SELECT bool_and("deliveredQty" >= qty) AS done FROM sales_order_lines WHERE "orderId" = @id::uuid', {'id': orderId})).single['done'] == true;
      if (complete) {
        await t(
          '''UPDATE sales_orders SET status = 'COMPLETED', "closedAt" = now(), "deliveryPendingReasonId" = NULL, "updatedBy" = @by, "updatedAt" = now() WHERE id = @id::uuid''',
          {'id': orderId, 'by': userId},
        );
      }
      await t(
        '''INSERT INTO sales_order_events (id, "orderId", action, "fromStatus", "toStatus", remarks, "actorId")
           VALUES (gen_random_uuid(), @id::uuid, @action, 'APPROVED', @to::"SalesOrderStatus", @remarks, @by)''',
        {'id': orderId, 'action': complete ? 'DELIVERED' : 'PARTIALLY_DELIVERED', 'to': complete ? 'COMPLETED' : 'APPROVED', 'remarks': 'Delivery $number', 'by': userId},
      );
    }

    if (input.paidAmount > 0) {
      final collection = await _number(t, unit, input.officeId, 'SALES_COLLECTION', 'CR', input.deliveryDate);
      final method = input.paymentMethod == 'CREDIT' ? 'CASH' : input.paymentMethod;
      final cid = (await t(
        '''
        INSERT INTO sales_collections (id, "businessUnitId", number, "customerId", "salesPersonId", "collectionDate", method, amount, reference, status, remarks, "deliveryId", kind, "officeId", "createdBy", "updatedAt")
        VALUES (gen_random_uuid(), @unit::uuid, @number, @c::uuid, @person::uuid, @date::date, @method::"CollectionMethod", @amount, @ref, 'SUBMITTED', 'Collected on delivery', @d::uuid, 'INVOICE', @office::uuid, @by, now())
        RETURNING id::text AS id''',
        {
          'unit': unit,
          'number': collection,
          'c': p.customerId,
          'person': p.salesPersonId,
          'date': salesDay(input.deliveryDate),
          'method': method,
          'amount': round2(input.paidAmount),
          'ref': number,
          'd': deliveryId,
          'office': input.officeId,
          'by': userId,
        },
      ))
          .single['id'];
      await t(
        'INSERT INTO sales_collection_allocations (id, "collectionId", "deliveryId", amount, "updatedAt") VALUES (gen_random_uuid(), @c::uuid, @d::uuid, @amount, now())',
        {'c': cid, 'd': deliveryId, 'amount': round2(input.paidAmount)},
      );
    }

    // A delivery to a distributor adds its goods to the distributor's RTM stock.
    final distributor = (await t(
      '''SELECT ("customerType"::text = 'DISTRIBUTOR' OR "isDistributor") AS yes FROM customers WHERE id = @id::uuid''',
      {'id': p.customerId},
    ))
        .single['yes'] == true;
    if (distributor) {
      for (final l in p.lines.where((l) => l.qty > 0)) {
        await t(
          '''INSERT INTO rtm_stock_entries (id, "businessUnitId", "distributorId", "itemId", qty, source, "sourceId", "postingDate", remarks, "createdBy")
             VALUES (gen_random_uuid(), @unit::uuid, @c::uuid, @item::uuid, @qty, 'PRIMARY', @d::uuid, @date::date, @number, @by)''',
          {'unit': unit, 'c': p.customerId, 'item': l.itemId, 'qty': l.qty, 'd': deliveryId, 'date': salesDay(input.deliveryDate), 'number': number, 'by': userId},
        );
      }
    }
  }

  Future<PreparedDelivery> _plan(Query q, SalesScope scope, DeliveryInput input) async {
    final invalid = validate(input);
    if (invalid != null) throw SalesException(invalid);
    final unit = scope.unit.id;
    if (!scope.canSeeOffice(input.officeId) || !scope.offices.any((o) => o.id == input.officeId)) throw SalesException('Office not found.');
    final warehouse = (await q('SELECT "officeId"::text AS office FROM warehouses WHERE id = @id::uuid', {'id': input.warehouseId})).firstOrNull;
    if (warehouse == null) throw SalesException('Warehouse not found.');
    if (warehouse['office'] != input.officeId) throw SalesException('The warehouse belongs to another office.');

    late String customerId;
    late bool priceIncludesVat;
    late double discountAmount;
    ({String? shipToAddressId, String? shippingAddress, String? salesPersonId, String? contactPerson})? orderDefaults;
    final lines = <PreparedDeliveryLine>[];

    if (input.salesOrderId case final orderId?) {
      final order = (await q(
        '''SELECT "customerId"::text AS customer, "shipToAddressId"::text AS "shipTo", "shippingAddress", "salesPersonId"::text AS person, "contactPerson", "priceIncludesVat",
                  "discountAmount"::float8 AS discount, "itemsTotal"::float8 AS items
             FROM sales_orders WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid''',
        {'id': orderId, 'unit': unit},
      ))
          .firstOrNull;
      if (order == null) throw SalesException('Sales order not found in the office\'s business unit.');
      customerId = order['customer'] as String;
      priceIncludesVat = order['priceIncludesVat'] == true;
      orderDefaults = (shipToAddressId: order['shipTo'] as String?, shippingAddress: order['shippingAddress'] as String?, salesPersonId: order['person'] as String?, contactPerson: order['contactPerson'] as String?);
      final orderLines = {
        for (final l in await q(
          '''SELECT l.id::text AS id, l."itemId"::text AS item, i.code, i.name, l.uom, l."altUom", l."altUomFactor"::float8 AS factor, l."unitPrice"::float8 AS rate,
                    l."discountPercent"::float8 AS disc, l."vatPercent"::float8 AS vat, l."aitPercent"::float8 AS ait
               FROM sales_order_lines l JOIN items i ON i.id = l."itemId" WHERE l."orderId" = @id::uuid''',
          {'id': orderId},
        ))
          l['id'] as String: l,
      };
      for (final e in input.orderLines) {
        final l = orderLines[e.orderLineId];
        if (l == null) throw SalesException('A delivery line does not belong to this order.');
        lines.add(PreparedDeliveryLine(
          itemId: l['item'] as String,
          orderLineId: e.orderLineId,
          code: l['code'] as String,
          name: l['name'] as String,
          uom: l['uom'] as String,
          altUom: l['altUom'] as String?,
          altUomFactor: (l['factor'] as num?)?.toDouble(),
          qty: e.qty,
          unitPrice: (l['rate'] as num).toDouble(),
          discountPercent: (l['disc'] as num).toDouble(),
          vatPercent: (l['vat'] as num).toDouble(),
          aitPercent: (l['ait'] as num).toDouble(),
        ));
      }
      // The order's header discount is shared out by delivered value (order lines only).
      final deliveredValue = orderTotals(lines, priceIncludesVat: priceIncludesVat).itemsTotal;
      final itemsTotal = (order['items'] as num).toDouble();
      discountAmount = itemsTotal > 0 ? round2((order['discount'] as num).toDouble() * deliveredValue / itemsTotal) : 0;
    } else {
      customerId = input.customerId!;
      priceIncludesVat = input.priceIncludesVat;
      discountAmount = input.discountAmount;
    }
    lines.addAll(await _pricedLines(q, unit, input.lines));

    final customer = (await q('SELECT "isActive", address FROM customers c WHERE c.id = @id::uuid AND c."businessUnitId" = @unit::uuid AND ${scope.areaSql('c')}', {'id': customerId, 'unit': unit, ...scope.areaParams})).firstOrNull;
    if (customer == null) throw SalesException('Customer does not belong to the office\'s business unit.');
    if (customer['isActive'] != true && input.salesOrderId == null) throw SalesException('Customer is disabled.');
    if (input.salesPersonId != null && (await q('SELECT 1 FROM sales_persons WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': input.salesPersonId, 'unit': unit})).isEmpty) {
      throw SalesException('Sales force does not belong to the office\'s business unit.');
    }
    final challan = _text(input.challanNo);
    if (challan != null && (await q('SELECT 1 FROM sales_deliveries WHERE "businessUnitId" = @unit::uuid AND "challanNo" = @challan', {'unit': unit, 'challan': challan})).isNotEmpty) {
      throw SalesException('Challan no $challan is already used.');
    }
    var vehicleNo = _text(input.transport.vehicleNo);
    if (input.transport.vehicleId case final vehicleId?) {
      final v = (await q('SELECT "vehicleNumber" AS number FROM vehicles WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid AND "isActive"', {'id': vehicleId, 'unit': unit})).firstOrNull;
      if (v == null) throw SalesException('Vehicle does not belong to the office\'s business unit.');
      vehicleNo = v['number'] as String;
    }
    if (input.transport.driverEmployeeId case final driverId?) {
      final ok = await q(
        'SELECT 1 FROM employees e JOIN offices o ON o.id = e."officeId" WHERE e.id = @id::uuid AND e."isActive" AND o."businessUnitId" = @unit::uuid',
        {'id': driverId, 'unit': unit},
      );
      if (ok.isEmpty) throw SalesException('Driver must be an active employee of this business unit.');
    }
    final useOrderAddress = input.shipToAddressId == null && input.shippingAddress.trim().isEmpty && orderDefaults != null;
    final shipToAddressId = useOrderAddress ? orderDefaults.shipToAddressId : input.shipToAddressId;
    var shippingAddress = useOrderAddress ? orderDefaults.shippingAddress : _text(input.shippingAddress);
    if (input.shipToAddressId != null) {
      shippingAddress = (await q('SELECT address FROM customer_addresses WHERE id = @id::uuid AND "customerId" = @c::uuid', {'id': input.shipToAddressId, 'c': customerId})).firstOrNull?['address'] as String?;
      if (shippingAddress == null) throw SalesException('Ship-to address does not belong to the customer.');
    }

    final totals = orderTotals(lines, priceIncludesVat: priceIncludesVat, discountAmount: discountAmount, deliveryCharge: input.deliveryCharge, unloadingCharge: input.unloadingCharge);
    if (input.paidAmount > totals.salesTotal + 1e-9) throw SalesException('Payment amount cannot be more than ${totals.salesTotal.toStringAsFixed(2)}.');
    return PreparedDelivery(
      customerId: customerId,
      salesPersonId: input.salesPersonId ?? orderDefaults?.salesPersonId,
      contactPerson: _text(input.contactPerson) ?? orderDefaults?.contactPerson,
      shipToAddressId: shipToAddressId,
      shippingAddress: shippingAddress,
      billingAddress: customer['address'] as String?,
      priceIncludesVat: priceIncludesVat,
      lines: lines,
      totals: totals,
      vehicleNo: vehicleNo,
    );
  }

  /// Lines priced on the delivery itself (direct, or added to an order delivery).
  Future<List<PreparedDeliveryLine>> _pricedLines(Query q, String unit, List<OrderLineInput> input) async {
    if (input.isEmpty) return const [];
    final ids = {for (final l in input) l.itemId}.toList();
    final items = {
      for (final i in await q(
        'SELECT id::text AS id, code, name, uom, "altUom", "altUomFactor"::float8 AS factor, "isActive" FROM items WHERE id::text = ANY(@ids::text[]) AND "businessUnitId" = @unit::uuid',
        {'ids': ids, 'unit': unit},
      ))
        i['id'] as String: i,
    };
    for (final id in ids) {
      final i = items[id];
      if (i == null) throw SalesException('An item does not belong to the office\'s business unit.');
      if (i['isActive'] != true) throw SalesException('${i['name']} is disabled.');
    }
    return [
      for (final l in input)
        () {
          final i = items[l.itemId]!;
          final pack = packingOf(name: i['name'] as String, altUom: i['altUom'] as String?, altUomFactor: (i['factor'] as num?)?.toDouble());
          return PreparedDeliveryLine(
            itemId: l.itemId,
            code: i['code'] as String,
            name: i['name'] as String,
            uom: i['uom'] as String,
            altUom: pack.altUom,
            altUomFactor: pack.altUomFactor,
            qty: l.qty,
            unitPrice: l.unitPrice,
            discountPercent: l.discountPercent,
            vatPercent: l.vatPercent,
            aitPercent: l.aitPercent,
          );
        }(),
    ];
  }

  /// `<PREFIX>-<office><YY><MM><00001>`, one counter per document type, office and month
  /// (the ERP's officeDocumentNumber).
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

// ── Types ────────────────────────────────────────────────────────────────────

class DeliveryRow {
  const DeliveryRow({required this.id, required this.number, this.challanNo, required this.type, required this.confirmation, required this.date, required this.customer, required this.customerCode, this.contact, this.orderNumber, required this.office, required this.total, required this.paid});
  final String id, number, type, confirmation, customer, customerCode, office;
  final String? challanNo, contact, orderNumber;
  final DateTime date;
  final double total, paid;
}

class ApprovedOrderRow {
  const ApprovedOrderRow({required this.id, required this.number, required this.date, required this.deliveryDate, required this.customer, required this.customerCode, this.salesPerson, required this.office, required this.total, required this.qty, required this.delivered});
  final String id, number, customer, customerCode, office;
  final String? salesPerson;
  final DateTime date, deliveryDate;
  final double total, qty, delivered;

  /// "Approved", or "Partially Delivered" once something went out.
  String get status => delivered > 0 ? 'Partially Delivered' : 'Approved';
}

typedef DeliveryLineView = ({String code, String name, String uom, String? altUom, double? altUomFactor, double qty, double rate, double discountPercent, double vatPercent, double aitPercent, double amount});

class DeliveryDetail {
  const DeliveryDetail({
    required this.id,
    required this.number,
    this.challanNo,
    required this.type,
    required this.confirmation,
    required this.office,
    this.warehouse,
    this.orderNumber,
    required this.customer,
    required this.customerCode,
    this.customerPhone,
    this.salesPerson,
    required this.date,
    required this.dueDate,
    this.shippingAddress,
    this.contactPerson,
    this.refCustomerPo,
    this.refCustomerPoDate,
    this.refProjectOutlet,
    required this.paymentMethod,
    required this.paymentTermDays,
    required this.priceIncludesVat,
    required this.salesType,
    this.terms,
    this.remarks,
    this.deliveryTime,
    this.vatChallanNo,
    this.refInvoice,
    this.referredBy,
    this.buyer = '',
    this.vehicle = '',
    this.driver = '',
    this.transporter = '',
    this.securityCode,
    required this.totals,
    required this.paid,
    required this.returned,
    required this.pending,
    required this.lines,
  });
  final String id, number, type, confirmation, office, customer, customerCode, paymentMethod, salesType;
  final String? challanNo, warehouse, orderNumber, customerPhone, salesPerson, shippingAddress, contactPerson, refCustomerPo, refProjectOutlet, terms, remarks;
  final String? deliveryTime, vatChallanNo, refInvoice, referredBy, securityCode;

  /// Joined for the detail: buyer name · mobile, vehicle no · name · size, driver · mobile, transporter · provider ('' = none).
  final String buyer, vehicle, driver, transporter;
  final DateTime date, dueDate;
  final DateTime? refCustomerPoDate;
  final int paymentTermDays;
  final bool priceIncludesVat;
  final OrderTotals totals;
  final double paid, returned, pending;
  final List<DeliveryLineView> lines;
}

/// A registered vehicle (Configuration › Vehicle) with its usual driver.
class DeliveryVehicle {
  const DeliveryVehicle({
    required this.id,
    required this.number,
    this.size,
    this.name,
    this.chassisNumber,
    this.serviceProvider,
    this.contactNumber,
    this.driverEmployeeId,
    this.driverEmployeeName,
    this.driverName,
    this.driverContact,
    this.securityCode,
  });
  final String id, number;
  final String? size, name, chassisNumber, serviceProvider, contactNumber, driverEmployeeId, driverEmployeeName, driverName, driverContact, securityCode;
}

class DeliveryMasters {
  const DeliveryMasters({
    required this.base,
    required this.priceLists,
    required this.territories,
    required this.salesPersons,
    required this.warehouses,
    required this.terms,
    this.vehicles = const [],
    this.drivers = const [],
  });
  final List<DeliveryVehicle> vehicles;

  /// Active employees of the unit, who may drive (the ERP's requireDriver).
  final List<({String id, String name, String? mobile, String? code})> drivers;
  final QuotationMasters base;
  final List<({String id, String name, bool isDefault})> priceLists;
  final List<({String id, String name})> territories;
  final List<({String id, String name, String? designation})> salesPersons;
  final List<({String id, String name, String officeId})> warehouses;
  final List<({String text, bool isDefault})> terms;

  List<QuotationItem> get items => base.items;
  List<Category> get categories => base.categories;
  List<Category> get subCategories => base.subCategories;
  List<String> get itemTypes => base.itemTypes;
  String? get defaultPriceListId => priceLists.where((p) => p.isDefault).firstOrNull?.id ?? priceLists.firstOrNull?.id;

  /// The office's first warehouse by name, as the ERP's form picks it.
  String? warehouseOf(String? officeId) => warehouses.where((w) => w.officeId == officeId).firstOrNull?.id;
}

class OrderLineForDelivery {
  const OrderLineForDelivery({
    required this.orderLineId,
    required this.itemId,
    required this.code,
    required this.name,
    required this.uom,
    this.altUom,
    this.altUomFactor,
    required this.qty,
    required this.delivered,
    required this.remaining,
    required this.maxQty,
    required this.unitPrice,
    required this.discountPercent,
    required this.vatPercent,
    required this.aitPercent,
  });
  final String orderLineId, itemId, code, name, uom;
  final String? altUom;
  final double? altUomFactor;
  final double qty, delivered, remaining, maxQty, unitPrice, discountPercent, vatPercent, aitPercent;
}

class OrderForDelivery {
  const OrderForDelivery({
    required this.id,
    required this.number,
    required this.officeId,
    required this.office,
    required this.customerId,
    required this.customer,
    required this.customerCode,
    this.customerPhone,
    this.creditLimit,
    this.salesPersonId,
    this.salesPerson,
    this.shipToAddressId,
    this.shippingAddress,
    this.contactPerson,
    this.refCustomerPo,
    this.refCustomerPoDate,
    this.refProjectOutlet,
    required this.date,
    required this.deliveryDate,
    this.terms,
    this.remarks,
    required this.orderType,
    required this.paymentMethod,
    required this.paymentTermDays,
    required this.priceIncludesVat,
    required this.discountAmount,
    required this.itemsTotal,
    required this.deliveryCharge,
    required this.unloadingCharge,
    required this.addresses,
    required this.lines,
  });
  final String id, number, officeId, office, customerId, customer, customerCode, orderType, paymentMethod;
  final String? customerPhone, salesPersonId, salesPerson, shipToAddressId, shippingAddress, contactPerson, refCustomerPo, refProjectOutlet, terms, remarks;
  final double? creditLimit;
  final DateTime? refCustomerPoDate;
  final DateTime date, deliveryDate;
  final int paymentTermDays;
  final bool priceIncludesVat;
  final double discountAmount, itemsTotal, deliveryCharge, unloadingCharge;
  final List<({String id, String label, String address, bool isDefault})> addresses;
  final List<OrderLineForDelivery> lines;
}

class DeliveryInput {
  const DeliveryInput({
    required this.officeId,
    required this.warehouseId,
    this.salesOrderId,
    this.customerId,
    required this.deliveryDate,
    this.salesPersonId,
    this.shipToAddressId,
    this.shippingAddress = '',
    this.contactPerson = '',
    this.refCustomerPo = '',
    this.refCustomerPoDate,
    this.refProjectOutlet = '',
    this.remarks = '',
    this.terms = '',
    this.salesType = 'SALES',
    this.paymentMethod = 'CASH',
    this.paymentTermDays = 0,
    this.priceIncludesVat = true,
    this.discountAmount = 0,
    this.deliveryCharge = 0,
    this.unloadingCharge = 0,
    this.paidAmount = 0,
    this.orderLines = const [],
    this.lines = const [],
    this.deliveryTime,
    this.challanNo = '',
    this.vatChallanNo = '',
    this.refInvoice = '',
    this.referredBy = '',
    this.buyerName = '',
    this.buyerMobile = '',
    this.transport = const DeliveryTransport(),
  });
  final String officeId, warehouseId;

  /// "HH:MM" the goods left; null = not given.
  final String? deliveryTime;

  /// Blank [challanNo] = the next challan number.
  final String challanNo, vatChallanNo, refInvoice, referredBy, buyerName, buyerMobile;
  final DeliveryTransport transport;

  /// Set for a delivery against an approved order; [customerId] for a direct one.
  final String? salesOrderId, customerId, salesPersonId, shipToAddressId;
  final DateTime deliveryDate;
  final DateTime? refCustomerPoDate;
  final String shippingAddress, contactPerson, refCustomerPo, refProjectOutlet, remarks, terms, salesType, paymentMethod;
  final int paymentTermDays;
  final bool priceIncludesVat;

  /// Direct deliveries only: an order delivery shares out the order's discount.
  final double discountAmount;
  final double deliveryCharge, unloadingCharge, paidAmount;

  /// Order lines delivered now.
  final List<({String orderLineId, double qty})> orderLines;

  /// Lines priced on the delivery (direct, or products added to an order delivery).
  final List<OrderLineInput> lines;

  /// The same delivery with another payment amount (the review prices it with 0).
  DeliveryInput withPaid(double paid) => DeliveryInput(
        officeId: officeId,
        warehouseId: warehouseId,
        salesOrderId: salesOrderId,
        customerId: customerId,
        deliveryDate: deliveryDate,
        salesPersonId: salesPersonId,
        shipToAddressId: shipToAddressId,
        shippingAddress: shippingAddress,
        contactPerson: contactPerson,
        refCustomerPo: refCustomerPo,
        refCustomerPoDate: refCustomerPoDate,
        refProjectOutlet: refProjectOutlet,
        remarks: remarks,
        terms: terms,
        salesType: salesType,
        paymentMethod: paymentMethod,
        paymentTermDays: paymentTermDays,
        priceIncludesVat: priceIncludesVat,
        discountAmount: discountAmount,
        deliveryCharge: deliveryCharge,
        unloadingCharge: unloadingCharge,
        paidAmount: paid,
        orderLines: orderLines,
        lines: lines,
        deliveryTime: deliveryTime,
        challanNo: challanNo,
        vatChallanNo: vatChallanNo,
        refInvoice: refInvoice,
        referredBy: referredBy,
        buyerName: buyerName,
        buyerMobile: buyerMobile,
        transport: transport,
      );
}

/// The delivery's Vehicle card: a registered vehicle ([vehicleId], its number copied), a typed
/// number, or an "Others" vehicle with every detail typed; then the driver and security code.
class DeliveryTransport {
  const DeliveryTransport({
    this.vehicleId,
    this.vehicleNo = '',
    this.vehicleSize = '',
    this.vehicleName = '',
    this.chassisNumber = '',
    this.serviceProvider = '',
    this.vehicleContact = '',
    this.driverEmployeeId,
    this.driverName = '',
    this.driverPhone = '',
    this.transporterName = '',
    this.securityCode = '',
  });
  final String? vehicleId, driverEmployeeId;
  final String vehicleNo, vehicleSize, vehicleName, chassisNumber, serviceProvider, vehicleContact, driverName, driverPhone, transporterName, securityCode;

  bool get isEmpty => vehicleId == null && driverEmployeeId == null && [vehicleNo, vehicleSize, vehicleName, chassisNumber, serviceProvider, vehicleContact, driverName, driverPhone, transporterName, securityCode].every((v) => v.trim().isEmpty);
}

class PreparedDeliveryLine extends OrderLineInput {
  const PreparedDeliveryLine({
    required super.itemId,
    this.orderLineId,
    required this.code,
    required this.name,
    required this.uom,
    this.altUom,
    this.altUomFactor,
    required super.qty,
    required super.unitPrice,
    super.discountPercent,
    super.vatPercent,
    super.aitPercent,
  });
  final String? orderLineId;
  final String code, name, uom;
  final String? altUom;
  final double? altUomFactor;
}

class PreparedDelivery {
  const PreparedDelivery({
    required this.customerId,
    this.salesPersonId,
    this.contactPerson,
    this.shipToAddressId,
    this.shippingAddress,
    this.billingAddress,
    required this.priceIncludesVat,
    required this.lines,
    required this.totals,
    this.vehicleNo,
  });
  final String customerId;
  final String? salesPersonId, contactPerson, shipToAddressId, shippingAddress, billingAddress;

  /// The registered vehicle's number, else the one typed.
  final String? vehicleNo;
  final bool priceIncludesVat;
  final List<PreparedDeliveryLine> lines;
  final OrderTotals totals;
}
