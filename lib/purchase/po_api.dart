import 'dart:math' as math;

import '../approvals/approval_engine.dart';
import '../core/database.dart';
import '../rtm/order_api.dart' show officeSerialCode;
import '../sales/sales_access.dart';
import '../sales/sales_pricing.dart' show salesDay, round3;

export '../sales/sales_access.dart' show SalesException, SalesScope;

double _r2(double v) => (v * 100).roundToDouble() / 100;
double _pct(double v) => v.isFinite ? v.clamp(0, 100).toDouble() : 0;

/// One line priced as the ERP's priceLine: qty × rate, less the discount %, plus VAT % on the rest.
({double gross, double discount, double tax, double total}) priceLine(double qty, double rate, [double discountPercent = 0, double vatPercent = 0]) {
  final gross = _r2(qty * rate);
  final discount = _r2(gross * _pct(discountPercent) / 100);
  final tax = _r2((gross - discount) * _pct(vatPercent) / 100);
  return (gross: gross, discount: discount, tax: tax, total: _r2(gross - discount + tax));
}

/// The ERP form's computeVatLine: the base rate stored on the line and the line total, from a
/// rate (or, with "Amount Wise VAT", a total amount) entered with or without VAT.
({double baseRate, double vatPercent, double vat, double total}) vatLine({required double qty, required double rate, required double amount, required double vatPercent, required bool includesVat, required bool amountDriven}) {
  final q = qty > 0 ? qty : 0.0;
  final vat = _pct(vatPercent);
  var display = rate > 0 ? rate : 0.0;
  var total = amount > 0 ? amount : 0.0;
  if (amountDriven && q > 0) {
    display = includesVat || vat == 0 ? _r2(total / q) : _r2(total / (q * (1 + vat / 100)));
  } else if (q > 0) {
    total = includesVat ? _r2(q * display) : _r2(q * display * (1 + vat / 100));
  } else {
    total = 0;
  }
  final base = includesVat && vat > 0 ? _r2(display / (1 + vat / 100)) : _r2(display);
  final p = priceLine(q, base, 0, vat);
  return (baseRate: base, vatPercent: vat, vat: p.tax, total: p.total);
}

class PoLine {
  const PoLine({this.id, this.total = 0, this.itemId, required this.code, required this.name, required this.uom, required this.qty, required this.rate, this.vatPercent = 0, this.received = 0, this.remarks});
  final String? id, itemId, remarks;
  final String code, name, uom;
  final double qty, rate, vatPercent, received;

  /// The stored line total (after discount and VAT); 0 on lines not yet saved.
  final double total;
  double get outstanding => math.max(0, round3(qty - received));
}

class PurchaseOrderRow {
  const PurchaseOrderRow({
    required this.id,
    required this.number,
    required this.date,
    this.expected,
    required this.supplierId,
    required this.supplier,
    required this.officeId,
    required this.office,
    this.warehouseId,
    this.warehouse,
    this.requisitionId,
    this.requisition,
    this.reference,
    this.project,
    this.paymentTerms,
    this.deliveryTerms,
    required this.status,
    required this.subtotal,
    required this.discount,
    required this.tax,
    required this.shipping,
    required this.total,
    required this.createdBy,
    this.notes,
    required this.history,
    required this.lines,
  });
  final String id, number, supplierId, supplier, officeId, office, status, createdBy;
  final String? warehouseId, warehouse, requisitionId, requisition, reference, project, paymentTerms, deliveryTerms, notes;
  final DateTime date;
  final DateTime? expected;
  final double subtotal, discount, tax, shipping, total;
  final List<({String action, String by, DateTime at, String? comment})> history;
  final List<PoLine> lines;

  double get qty => round3(lines.fold(0.0, (s, l) => s + l.qty));
  double get received => round3(lines.fold(0.0, (s, l) => s + l.received));
  bool get anyReceived => lines.any((l) => l.received > 0);

  /// The ERP's ORDER_STATUS labels as its list shows them.
  String get statusLabel => switch (status) {
        'DRAFT' => 'Draft',
        'PENDING' => 'Pending Approval',
        'APPROVED' => 'Approved',
        'PARTIAL_RECEIVED' => 'Approved & Partially Received',
        'RECEIVED' || 'CLOSED' => 'Completed',
        'CANCELLED' => 'Cancelled',
        _ => status,
      };

  /// Orders can be edited while waiting for approval and before anything is received (the ERP list's canEdit).
  bool get editable => (status == 'DRAFT' || status == 'PENDING') && !anyReceived;
  bool get cancellable => !anyReceived && !(status == 'CANCELLED' || status == 'CLOSED' || status == 'RECEIVED');
  bool get closable => status == 'APPROVED' || status == 'PARTIAL_RECEIVED';
  bool get reversible => status == 'CLOSED' || (status == 'APPROVED' && !anyReceived);
}

class PoInput {
  const PoInput({
    required this.officeId,
    required this.warehouseId,
    required this.supplierId,
    this.requisitionId,
    this.project,
    required this.date,
    required this.expected,
    this.reference = '',
    this.paymentDays,
    this.shippingAddress = '',
    this.notes = const [],
    this.discountPercent = 0,
    this.shipping = 0,
    required this.lines,
  });
  final String officeId, warehouseId, supplierId, reference, shippingAddress;
  final String? requisitionId, project;
  final DateTime date, expected;
  final int? paymentDays;
  final List<String> notes;
  final double discountPercent, shipping;
  final List<PoLine> lines;
}

class PoItem {
  const PoItem({required this.id, required this.code, required this.name, required this.uom, this.categoryId, this.brand, required this.cost, required this.vatPercent, this.itemType});
  final String id, code, name, uom;
  final String? categoryId, brand;

  /// The item's own type (Raw Material, Service …).
  final String? itemType;
  final double cost, vatPercent;
}

class PoOptions {
  const PoOptions({required this.offices, required this.warehouses, required this.suppliers, required this.items, required this.categories, required this.projects, required this.requisitions, required this.terms});
  final List<({String id, String name, String? address})> offices;
  final List<({String id, String name, String officeId})> warehouses;
  final List<({String id, String code, String name, String? phone, String? address})> suppliers;
  final List<PoItem> items;
  final List<({String id, String name, String? parentId, int level})> categories;
  final List<({String id, String label})> projects;

  /// Approved requisitions without an order ("Create From Requisition").
  final List<({String id, String number, String officeId, String? warehouseId, List<PoLine> lines})> requisitions;
  final List<String> terms;

  String? get defaultOfficeId => offices.where((o) => warehouses.any((w) => w.officeId == o.id)).firstOrNull?.id ?? offices.firstOrNull?.id;
  String? warehouseOf(String? officeId) => warehouses.where((w) => w.officeId == officeId).firstOrNull?.id;
}

/// Purchase › Purchase Order (Local PO), ported from the ERP's purchase store (getPurchaseOrders,
/// insertPurchaseOrder, updatePurchaseOrder, updatePurchaseOrderStatus) and rules.ts: orders of
/// the offices this login may see, numbered `PO-<office><YY><MM><00001>`, PENDING while a
/// "Purchase Order" approval stage applies (else APPROVED); an order from a requisition marks it ORDERED.
/// The ERP's purchase methods of a requisition (METHOD_LABEL of the Purchase Order page).
const purchaseMethods = {'DIRECT': 'Purchase Order Method', 'QUOTATION': 'Quotation Method', 'TENDER': 'Tender Method', 'CONTRACT': 'Contract / Rate Agreement'};

class PurchaseOrderApi {
  PurchaseOrderApi(this.db, {required this.userId, Query? query, this.now})
      : _access = SalesAccess(db, userId: userId, query: query),
        _tx = query;
  final Database db;
  final String userId;
  final SalesAccess _access;
  final Query? _tx;
  final DateTime? now;

  static const page = '/purchase/orders';
  static const feature = 'Purchase Order';

  DateTime get today {
    final n = now ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Purchase Order');

  Future<T> _inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);
  static Query _filtered(Query t) => (sql, [params = const {}]) => t(sql, {for (final e in params.entries) if (RegExp('@${e.key}\\b').hasMatch(sql)) e.key: e.value});
  Future<String> _userName(Query q) async => (await q('SELECT name FROM users WHERE id = @id', {'id': userId})).firstOrNull?['name'] as String? ?? 'User';

  static final _historyLine = RegExp(r'^\[(\d{4}-\d{2}-\d{2}T\S+) ([A-Z_]+) by ([^\]]+)\](?: (.*))?$');

  static String _entry(String action, String by, [String? comment]) {
    final clean = (comment ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    final who = by.replaceAll(RegExp(r'[\]\n]'), ' ');
    return '[${DateTime.now().toUtc().toIso8601String()} $action by ${who.length > 80 ? who.substring(0, 80) : who}]${clean.isEmpty ? '' : ' ${clean.length > 300 ? clean.substring(0, 300) : clean}'}';
  }

  /// Appends an audit line within the 1000-character column, dropping the oldest audit lines first.
  static String _append(String? notes, String entry) {
    final lines = [...((notes ?? '').trim().isEmpty ? <String>[] : notes!.trim().split('\n')), entry];
    while (lines.join('\n').length > 1000) {
      final i = lines.indexWhere((l) => _historyLine.hasMatch(l));
      if (i < 0 || i == lines.length - 1) break;
      lines.removeAt(i);
    }
    final out = lines.join('\n');
    return out.length > 1000 ? out.substring(out.length - 1000) : out;
  }

  // ── List ───────────────────────────────────────────────────────────────────

  Future<List<PurchaseOrderRow>> list(SalesScope scope, {String search = '', String? officeId, String? supplierId, String? status, DateTime? from, DateTime? to}) => SalesAccess.guard(() async {
    final rows = await _access.q(
      '''
      SELECT po.id::text AS id, po.number, po."orderDate"::text AS date, po."expectedDeliveryDate"::text AS expected, po."supplierId"::text AS "supplierId", s.name AS supplier,
             po."officeId"::text AS "officeId", o.name AS office, po."warehouseId"::text AS "warehouseId", w.name AS warehouse, po."requisitionId"::text AS "requisitionId",
             r.number AS requisition, po."referenceNumber", po."projectCostCenter", po."paymentTerms", po."deliveryTerms", po.status::text AS status,
             po.subtotal::float8 AS subtotal, po."totalDiscount"::float8 AS discount, po."totalTax"::float8 AS tax, po."shippingFee"::float8 AS shipping,
             po."totalAmount"::float8 AS total, po."createdBy", po.notes
        FROM purchase_orders po JOIN suppliers s ON s.id = po."supplierId" JOIN offices o ON o.id = po."officeId" LEFT JOIN warehouses w ON w.id = po."warehouseId"
        LEFT JOIN purchase_requisitions r ON r.id = po."requisitionId"
       WHERE po."businessUnitId" = @unit::uuid AND po."officeId"::text = ANY(@offices::text[])
             ${officeId == null ? '' : 'AND po."officeId" = @office::uuid'} ${supplierId == null ? '' : 'AND po."supplierId" = @supplier::uuid'}
             ${from == null ? '' : 'AND po."orderDate" >= @from::date'} ${to == null ? '' : 'AND po."orderDate" <= @to::date'}
       ORDER BY po."orderDate" DESC, po."createdAt" DESC LIMIT 1000''',
      {'unit': scope.unit.id, 'offices': [for (final o in scope.offices) o.id], 'office': officeId, 'supplier': supplierId, 'from': from == null ? null : salesDay(from), 'to': to == null ? null : salesDay(to)},
    );
    if (rows.isEmpty) return const [];
    final lines = await _access.q(
      '''SELECT "orderId"::text AS o, id::text AS id, "lineTotal"::float8 AS total, "itemId"::text AS item, "itemCode" AS code, "itemName" AS name, uom, quantity::float8 AS qty, "unitPrice"::float8 AS rate,
                "vatPercent"::float8 AS vat, "receivedQuantity"::float8 AS received, remarks
           FROM purchase_order_lines WHERE "orderId"::text = ANY(@ids::text[]) ORDER BY "lineNo"''',
      {'ids': [for (final r in rows) r['id'] as String]},
    );
    final term = search.trim().toLowerCase();
    final out = <PurchaseOrderRow>[];
    for (final r in rows) {
      final po = PurchaseOrderRow(
        id: r['id'] as String,
        number: r['number'] as String,
        date: DateTime.parse(r['date'] as String),
        expected: r['expected'] == null ? null : DateTime.parse(r['expected'] as String),
        supplierId: r['supplierId'] as String,
        supplier: r['supplier'] as String,
        officeId: r['officeId'] as String,
        office: r['office'] as String,
        warehouseId: r['warehouseId'] as String?,
        warehouse: r['warehouse'] as String?,
        requisitionId: r['requisitionId'] as String?,
        requisition: r['requisition'] as String?,
        reference: r['referenceNumber'] as String?,
        project: r['projectCostCenter'] as String?,
        paymentTerms: r['paymentTerms'] as String?,
        deliveryTerms: r['deliveryTerms'] as String?,
        status: r['status'] as String,
        subtotal: (r['subtotal'] as num).toDouble(),
        discount: (r['discount'] as num).toDouble(),
        tax: (r['tax'] as num).toDouble(),
        shipping: (r['shipping'] as num).toDouble(),
        total: (r['total'] as num).toDouble(),
        createdBy: r['createdBy'] as String,
        notes: [for (final l in ((r['notes'] as String?) ?? '').split('\n')) if (l.trim().isNotEmpty && !_historyLine.hasMatch(l)) l].join('\n'),
        history: [
          for (final l in ((r['notes'] as String?) ?? '').split('\n'))
            if (_historyLine.firstMatch(l) case final m?) (action: m.group(2)!, by: m.group(3)!.trim(), at: DateTime.tryParse(m.group(1)!)?.toLocal() ?? DateTime.now(), comment: m.group(4)),
        ],
        lines: [
          for (final l in lines)
            if (l['o'] == r['id'])
              PoLine(
                id: l['id'] as String,
                total: (l['total'] as num).toDouble(),
                itemId: l['item'] as String?,
                code: l['code'] as String,
                name: l['name'] as String,
                uom: l['uom'] as String,
                qty: (l['qty'] as num).toDouble(),
                rate: (l['rate'] as num).toDouble(),
                vatPercent: (l['vat'] as num).toDouble(),
                received: (l['received'] as num).toDouble(),
                remarks: l['remarks'] as String?,
              ),
        ],
      );
      if (status != null && po.statusLabel != status) continue;
      if (term.isNotEmpty &&
          !(po.number.toLowerCase().contains(term) || po.supplier.toLowerCase().contains(term) || (po.requisition ?? '').toLowerCase().contains(term) || (po.reference ?? '').toLowerCase().contains(term))) {
        continue;
      }
      out.add(po);
    }
    return out;
  });

  // ── Form ───────────────────────────────────────────────────────────────────

  Future<PoOptions> options(SalesScope scope) => SalesAccess.guard(() async {
    final p = {'unit': scope.unit.id, 'offices': [for (final o in scope.offices) o.id]};
    final offices = await _access.q('SELECT id::text AS id, name, address FROM offices WHERE id::text = ANY(@offices::text[]) ORDER BY name', p);
    final warehouses = await _access.q('SELECT id::text AS id, name, "officeId"::text AS office FROM warehouses WHERE "officeId"::text = ANY(@offices::text[]) ORDER BY name', p);
    final suppliers = await _access.q('SELECT id::text AS id, code, name, phone, address FROM suppliers WHERE "businessUnitId" = @unit::uuid AND "isActive" ORDER BY name', p);
    final items = await _access.q(
      '''SELECT id::text AS id, code, name, uom, "categoryId"::text AS cat, brand, COALESCE("purchasePrice", "salesRate", 0)::float8 AS cost, "vatPercent"::float8 AS vat, "itemType"
           FROM items WHERE "businessUnitId" = @unit::uuid AND "isActive" AND "canBePurchased" IS NOT FALSE ORDER BY name''',
      p,
    );
    final cats = await _access.q('SELECT id::text AS id, name, "parentId"::text AS parent, level FROM item_categories WHERE "businessUnitId" = @unit::uuid ORDER BY level, name', p);
    final projects = await _access.q('''SELECT code, name FROM cost_centers WHERE status::text = 'ACTIVE' AND ("officeId" IS NULL OR "officeId"::text = ANY(@offices::text[])) ORDER BY code''', p);
    final reqs = await _access.q(
      '''SELECT r.id::text AS id, r.number, r."officeId"::text AS office, r."warehouseId"::text AS wh FROM purchase_requisitions r
          WHERE r."businessUnitId" = @unit::uuid AND r.status::text = 'APPROVED' AND r."officeId"::text = ANY(@offices::text[]) ORDER BY r."requisitionDate" DESC''',
      p,
    );
    final reqLines = reqs.isEmpty
        ? const <Map<String, dynamic>>[]
        : await _access.q(
            'SELECT "requisitionId"::text AS r, "itemId"::text AS item, "itemCode" AS code, "itemName" AS name, uom, quantity::float8 AS qty, "estimatedUnitPrice"::float8 AS rate, remarks FROM purchase_requisition_lines WHERE "requisitionId"::text = ANY(@ids::text[]) ORDER BY "lineNo"',
            {'ids': [for (final r in reqs) r['id'] as String]},
          );
    final terms = await _access.q('''SELECT content FROM terms_conditions WHERE "businessUnitId" = @unit::uuid AND domain::text = 'PURCHASE' ORDER BY "isDefault" DESC, "sortOrder"''', p);
    return PoOptions(
      offices: [for (final o in offices) (id: o['id'] as String, name: o['name'] as String, address: o['address'] as String?)],
      warehouses: [for (final w in warehouses) (id: w['id'] as String, name: w['name'] as String, officeId: w['office'] as String)],
      suppliers: [for (final s in suppliers) (id: s['id'] as String, code: s['code'] as String? ?? '', name: s['name'] as String, phone: s['phone'] as String?, address: s['address'] as String?)],
      items: [
        for (final i in items)
          PoItem(id: i['id'] as String, code: i['code'] as String, name: i['name'] as String, uom: i['uom'] as String? ?? 'PCS', categoryId: i['cat'] as String?, brand: i['brand'] as String?, itemType: i['itemType'] as String?, cost: (i['cost'] as num).toDouble(), vatPercent: (i['vat'] as num).toDouble()),
      ],
      categories: [for (final c in cats) (id: c['id'] as String, name: c['name'] as String, parentId: c['parent'] as String?, level: c['level'] as int)],
      projects: [for (final c in projects) (id: '${c['code']} - ${c['name']}', label: '${c['code']} - ${c['name']}')],
      requisitions: [
        for (final r in reqs)
          (
            id: r['id'] as String,
            number: r['number'] as String,
            officeId: r['office'] as String,
            warehouseId: r['wh'] as String?,
            lines: [
              for (final l in reqLines)
                if (l['r'] == r['id'])
                  PoLine(itemId: l['item'] as String?, code: l['code'] as String, name: l['name'] as String, uom: l['uom'] as String, qty: (l['qty'] as num).toDouble(), rate: (l['rate'] as num).toDouble(), remarks: l['remarks'] as String?),
            ],
          ),
      ],
      terms: [for (final t in terms) t['content'] as String],
    );
  });

  /// Items this supplier was ordered before ("Item Filter By Supplier").
  Future<Set<String>> supplierItems(String supplierId) => SalesAccess.guard(() async => {
        for (final r in await _access.q(
          'SELECT DISTINCT pl."itemId"::text AS item FROM purchase_order_lines pl JOIN purchase_orders po ON po.id = pl."orderId" WHERE po."supplierId" = @s::uuid AND pl."itemId" IS NOT NULL',
          {'s': supplierId},
        ))
          r['item'] as String,
      });

  static String? validate(PoInput i) {
    if (i.officeId.isEmpty) return 'Office is required.';
    if (i.warehouseId.isEmpty) return 'Select the warehouse the goods will be received into.';
    if (i.supplierId.isEmpty) return 'Select a supplier.';
    if (i.lines.isEmpty) return 'Select or add at least one item to the Purchase Order.';
    if (i.expected.isBefore(i.date)) return 'The expected delivery date cannot be before the order date.';
    for (final (n, l) in i.lines.indexed) {
      if (!(round3(l.qty) > 0)) return 'Line ${n + 1}: enter a quantity greater than 0.';
      if (l.rate < 0) return 'Line ${n + 1}: the unit price cannot be negative.';
    }
    return null;
  }

  /// Checks the place, supplier and requisition; prices the lines (the ERP's buildOrderLines + orderTotals).
  Future<({String office, List<Map<String, Object?>> lines, double subtotal, double discount, double tax, double total})> _prepare(Query q, SalesScope scope, PoInput i) async {
    final office = (await q('SELECT name FROM offices WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': i.officeId, 'unit': scope.unit.id})).firstOrNull;
    if (office == null || !scope.canSeeOffice(i.officeId)) throw SalesException('The selected office does not exist.');
    final wh = (await q('SELECT "officeId"::text AS office FROM warehouses WHERE id = @id::uuid', {'id': i.warehouseId})).firstOrNull;
    if (wh == null) throw SalesException('The selected warehouse does not exist.');
    if (wh['office'] != i.officeId) throw SalesException('The warehouse does not belong to the selected office.');
    final supplier = (await q('SELECT name, "isActive" FROM suppliers WHERE id = @id::uuid', {'id': i.supplierId})).firstOrNull;
    if (supplier == null) throw SalesException('The selected supplier does not exist.');
    if (supplier['isActive'] != true) throw SalesException('${supplier['name']} is inactive; activate the supplier before ordering.');
    final ids = {for (final l in i.lines) ?l.itemId}.toList();
    final master = {
      for (final r in ids.isEmpty ? const <Map<String, dynamic>>[] : await q('SELECT id::text AS id, code, name, uom, "businessUnitId"::text AS unit FROM items WHERE id::text = ANY(@ids::text[])', {'ids': ids})) r['id'] as String: r,
    };
    var subtotal = 0.0, discount = 0.0, tax = 0.0, total = 0.0;
    final lines = <Map<String, Object?>>[];
    for (final (n, l) in i.lines.indexed) {
      final m = l.itemId == null ? null : master[l.itemId];
      if (l.itemId != null && m == null) throw SalesException('Line ${n + 1}: the item does not exist.');
      if (m != null && m['unit'] != scope.unit.id) throw SalesException('${m['name']} belongs to another business unit.');
      final qty = round3(l.qty), rate = _r2(l.rate);
      final p = priceLine(qty, rate, i.discountPercent, l.vatPercent);
      subtotal += p.gross;
      discount += p.discount;
      tax += p.tax;
      total += p.total;
      String cut(String s, int max) => s.length > max ? s.substring(0, max) : s;
      lines.add({
        'no': n + 1,
        'item': l.itemId,
        'code': cut((m?['code'] as String?) ?? l.code, 50),
        'name': cut((m?['name'] as String?) ?? l.name, 200),
        'uom': cut((m?['uom'] as String?) ?? (l.uom.isEmpty ? 'PCS' : l.uom), 20),
        'qty': qty,
        'rate': rate,
        'disc': _pct(i.discountPercent),
        'vat': _pct(l.vatPercent),
        'total': p.total,
        'remarks': (l.remarks ?? '').trim().isEmpty ? null : cut(l.remarks!.trim(), 500),
      });
    }
    final shipping = i.shipping > 0 ? _r2(i.shipping) : 0.0;
    return (office: office['name'] as String, lines: lines, subtotal: _r2(subtotal), discount: _r2(discount), tax: _r2(tax), total: _r2(total + shipping));
  }

  Future<void> _insertLines(Query t, String id, List<Map<String, Object?>> lines) async {
    for (final l in lines) {
      await t(
        '''INSERT INTO purchase_order_lines (id, "orderId", "lineNo", "itemId", "itemCode", "itemName", uom, quantity, "unitPrice", "discountPercent", "vatPercent", "lineTotal", remarks)
           VALUES (gen_random_uuid(), @o::uuid, @no, @item::uuid, @code, @name, @uom, @qty, @rate, @disc, @vat, @total, @remarks)''',
        {...l, 'o': id},
      );
    }
  }

  String? _text(String? v, int max) {
    final t = v?.trim() ?? '';
    return t.isEmpty ? null : (t.length > max ? t.substring(0, max) : t);
  }

  String _paymentTerms(int? days) => days != null && days > 0 ? 'Net $days Days' : 'Cash / Immediate';

  /// Saves a new order. Returns its id, number and status.
  Future<({String id, String number, String status})> create(SalesScope scope, PoInput input) => SalesAccess.guard(() async {
    if (!scope.may('create')) throw SalesException('You do not have permission to create purchase orders. Ask your administrator for it.');
    final invalid = validate(input);
    if (invalid != null) throw SalesException(invalid);
    return _inTx((raw) => insertOrder(_filtered(raw), scope, input));
  });

  /// Inserts an order inside the caller's transaction (the ERP's insertPurchaseOrder); [autoApprove]
  /// skips the approval stage, as a Direct Receive's own order does.
  Future<({String id, String number, String status})> insertOrder(Query t, SalesScope scope, PoInput input, {bool autoApprove = false, String deliveryDefault = 'FOB Warehouse'}) async {
      final p = await _prepare(t, scope, input);
      String? requisitionId;
      if (input.requisitionId != null) {
        final req = (await t('SELECT id::text AS id, status::text AS status, number FROM purchase_requisitions WHERE id = @id::uuid', {'id': input.requisitionId})).firstOrNull;
        if (req == null) throw SalesException('The selected requisition does not exist.');
        if (req['status'] != 'APPROVED') throw SalesException('Requisition ${req['number']} must be approved before a purchase order is issued.');
        requisitionId = req['id'] as String;
      }
      final by = await _userName(t);
      final code = officeSerialCode(p.office);
      final yy = (input.date.year % 100).toString().padLeft(2, '0'), mm = input.date.month.toString().padLeft(2, '0');
      String number;
      do {
        final seq = (await t(
          '''INSERT INTO document_sequences ("businessUnitId", "docType", year, "lastNumber", "updatedAt") VALUES (@unit::uuid, @type, @period, 1, now())
             ON CONFLICT ("businessUnitId", "docType", year) DO UPDATE SET "lastNumber" = document_sequences."lastNumber" + 1, "updatedAt" = now() RETURNING "lastNumber"''',
          {'unit': scope.unit.id, 'type': 'PURCHASE_ORDER_$code', 'period': input.date.year * 100 + input.date.month},
        ))
            .single['lastNumber'] as int;
        number = 'PO-$code$yy$mm${seq.toString().padLeft(5, '0')}';
      } while ((await t('SELECT 1 FROM purchase_orders WHERE "businessUnitId" = @unit::uuid AND number = @n', {'unit': scope.unit.id, 'n': number})).isNotEmpty);
      final pipeline = (await loadPipelines(t, [feature]))[feature];
      final status = !autoApprove && pipeline != null && pipeline.plan(amount: p.total, businessUnitId: scope.unit.id).isNotEmpty ? 'PENDING' : 'APPROVED';
      final office = (await t('SELECT address FROM offices WHERE id = @id::uuid', {'id': input.officeId})).single;
      final notes = _text(input.notes.where((s) => s.trim().isNotEmpty).join(' | '), 600);
      final id = (await t(
        '''INSERT INTO purchase_orders (id, "businessUnitId", "officeId", "warehouseId", "supplierId", "requisitionId", number, "orderDate", "expectedDeliveryDate", "referenceNumber",
                  "projectCostCenter", "paymentTerms", "deliveryTerms", status, subtotal, "totalDiscount", "totalTax", "shippingFee", "totalAmount", notes, "createdBy", "updatedAt")
           VALUES (gen_random_uuid(), @unit::uuid, @office::uuid, @warehouse::uuid, @supplier::uuid, @req::uuid, @number, @date::date, @expected::date, @ref,
                  @project, @terms, @delivery, @status::"PurchaseOrderStatus", @subtotal, @discount, @tax, @shipping, @total, @notes, @by, now())
           RETURNING id::text AS id''',
        {
          'unit': scope.unit.id,
          'office': input.officeId,
          'warehouse': input.warehouseId,
          'supplier': input.supplierId,
          'req': requisitionId,
          'number': number,
          'date': salesDay(input.date),
          'expected': salesDay(input.expected),
          'ref': _text(input.reference, 100),
          'project': _text(input.project, 100),
          'terms': _paymentTerms(input.paymentDays),
          'delivery': _text(input.shippingAddress.trim().isNotEmpty ? input.shippingAddress : (deliveryDefault != 'FOB Warehouse' ? deliveryDefault : (office['address'] as String? ?? deliveryDefault)), 100),
          'status': status,
          'subtotal': p.subtotal,
          'discount': p.discount,
          'tax': p.tax,
          'shipping': input.shipping > 0 ? _r2(input.shipping) : 0,
          'total': p.total,
          'notes': _append(notes, _entry('ISSUED', by)),
          'by': by.length > 150 ? by.substring(0, 150) : by,
        },
      ))
          .single['id'] as String;
      await _insertLines(t, id, p.lines);
      if (requisitionId != null) await t('''UPDATE purchase_requisitions SET status = 'ORDERED', "updatedAt" = now() WHERE id = @id::uuid''', {'id': requisitionId});
      return (id: id, number: number, status: status);
  }

  /// Edits an order until goods are received; an order in or through approval goes back for approval.
  Future<void> update(SalesScope scope, String id, PoInput input) => SalesAccess.guard(() async {
    if (!scope.may('edit')) throw SalesException('You do not have permission to edit purchase orders. Ask your administrator for it.');
    final invalid = validate(input);
    if (invalid != null) throw SalesException(invalid);
    await _inTx((raw) async {
      final t = _filtered(raw);
      final po = (await t('SELECT status::text AS status, notes FROM purchase_orders WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': id, 'unit': scope.unit.id})).firstOrNull;
      if (po == null) throw SalesException('Purchase order not found.');
      final status = po['status'] as String;
      final received = (await t('SELECT COALESCE(SUM("receivedQuantity"), 0)::float8 AS r FROM purchase_order_lines WHERE "orderId" = @id::uuid', {'id': id})).single['r'] as num;
      if (!(status == 'DRAFT' || status == 'PENDING' || status == 'APPROVED') || received > 0) throw SalesException('Goods have been received or the order is closed; it can no longer be edited.');
      final p = await _prepare(t, scope, input);
      final by = await _userName(t);
      final reapprove = status == 'PENDING' || status == 'APPROVED';
      await t('DELETE FROM purchase_order_lines WHERE "orderId" = @id::uuid', {'id': id});
      await _insertLines(t, id, p.lines);
      if (reapprove) await t('DELETE FROM document_approvals WHERE feature = ANY(@aliases::text[]) AND "documentId" = @doc', {'aliases': featureAliases(feature), 'doc': id});
      final office = (await t('SELECT address FROM offices WHERE id = @id::uuid', {'id': input.officeId})).single;
      await t(
        '''UPDATE purchase_orders SET status = @status::"PurchaseOrderStatus", "supplierId" = @supplier::uuid, "officeId" = @office::uuid, "warehouseId" = @warehouse::uuid,
                  "orderDate" = @date::date, "expectedDeliveryDate" = @expected::date, "referenceNumber" = @ref, "projectCostCenter" = @project, "paymentTerms" = @terms,
                  "deliveryTerms" = @delivery, "shippingFee" = @shipping, subtotal = @subtotal, "totalDiscount" = @discount, "totalTax" = @tax, "totalAmount" = @total,
                  notes = @notes, "updatedAt" = now()
            WHERE id = @id::uuid''',
        {
          'id': id,
          'status': reapprove ? 'PENDING' : status,
          'supplier': input.supplierId,
          'office': input.officeId,
          'warehouse': input.warehouseId,
          'date': salesDay(input.date),
          'expected': salesDay(input.expected),
          'ref': _text(input.reference, 100),
          'project': _text(input.project, 100),
          'terms': _paymentTerms(input.paymentDays),
          'delivery': _text(input.shippingAddress.trim().isNotEmpty ? input.shippingAddress : (office['address'] as String? ?? 'FOB Warehouse'), 100),
          'shipping': input.shipping > 0 ? _r2(input.shipping) : 0,
          'subtotal': p.subtotal,
          'discount': p.discount,
          'tax': p.tax,
          'total': p.total,
          // The form's remarks replace the old ones; the audit lines are kept.
          'notes': _append(
            [
              ?_text(input.notes.where((s) => s.trim().isNotEmpty).join(' | '), 600),
              for (final l in ((po['notes'] as String?) ?? '').split('\n')) if (_historyLine.hasMatch(l)) l,
            ].join('\n'),
            _entry('EDITED', by, status == 'APPROVED' ? 'Edited after approval; sent back for approval.' : null),
          ),
        },
      );
    });
  });

  /// Delete (CANCEL), Close (short-close) or Reverse — the ERP's orderTransition.
  Future<void> act(SalesScope scope, String id, String action, {String comment = ''}) => SalesAccess.guard(() async {
    if (!scope.may(action == 'CANCEL' ? 'delete' : 'edit')) throw SalesException('You do not have permission for this. Ask your administrator for it.');
    await _inTx((raw) async {
      final t = _filtered(raw);
      final po = (await t('SELECT status::text AS status, notes, "requisitionId"::text AS req FROM purchase_orders WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': id, 'unit': scope.unit.id})).firstOrNull;
      if (po == null) throw SalesException('Purchase order not found.');
      final status = po['status'] as String;
      final lines = await t('SELECT quantity::float8 AS q, "receivedQuantity"::float8 AS r FROM purchase_order_lines WHERE "orderId" = @id::uuid', {'id': id});
      final anyReceived = lines.any((l) => (l['r'] as num) > 0);
      final label = status.toLowerCase().replaceFirst('_', ' ');
      String to;
      switch (action) {
        case 'CLOSE':
          if (!(status == 'APPROVED' || status == 'PARTIAL_RECEIVED')) throw SalesException('A $label order cannot be closed.');
          to = 'CLOSED';
        case 'CANCEL':
          if (anyReceived) throw SalesException('Goods have been received against this order; close it instead of cancelling.');
          if (status == 'CANCELLED' || status == 'CLOSED' || status == 'RECEIVED') throw SalesException('A $label order cannot be cancelled.');
          to = 'CANCELLED';
        case 'REVERSE':
          if (status == 'CLOSED') {
            to = !anyReceived ? 'APPROVED' : (lines.every((l) => (l['r'] as num) + 1e-9 >= (l['q'] as num)) ? 'RECEIVED' : 'PARTIAL_RECEIVED');
          } else if (status == 'APPROVED' && !anyReceived) {
            to = 'PENDING';
          } else {
            throw SalesException('A $label order cannot be reversed.');
          }
        default:
          throw SalesException("Unknown order action '$action'.");
      }
      if (to == 'PENDING') await t('DELETE FROM document_approvals WHERE feature = ANY(@aliases::text[]) AND "documentId" = @doc', {'aliases': featureAliases(feature), 'doc': id});
      const past = {'CLOSE': 'CLOSED', 'CANCEL': 'CANCELLED', 'REVERSE': 'REVERSED'};
      await t(
        'UPDATE purchase_orders SET status = @s::"PurchaseOrderStatus", notes = @notes, "updatedAt" = now() WHERE id = @id::uuid',
        {'id': id, 's': to, 'notes': _append(po['notes'] as String?, _entry(past[action]!, await _userName(t), comment))},
      );
      // A cancelled order frees its requisition for another order.
      if (to == 'CANCELLED' && po['req'] != null) {
        final others = (await t('''SELECT count(*)::int AS n FROM purchase_orders WHERE "requisitionId" = @r::uuid AND id <> @id::uuid AND status::text <> 'CANCELLED' ''', {'r': po['req'], 'id': id})).single['n'] as int;
        if (others == 0) await t('''UPDATE purchase_requisitions SET status = 'APPROVED', "updatedAt" = now() WHERE id = @r::uuid''', {'r': po['req']});
      }
    });
  });

  /// A supplier belongs to the ERP's Supplier Profile, so adding one needs Create there.
  Future<bool> mayAddSupplier() => SalesAccess.guard(() => _access.may('/configuration/entity-master-data/supplier-profile', 'create'));

  /// "+ Add New Supplier" (the ERP's QuickAddSupplierModal → createSupplier): an active supplier
  /// of the office's unit, coded `SUP-00001` from the unit's SUPPLIER sequence.
  Future<({String id, String code, String name, String? phone, String? address})> addSupplier(
    SalesScope scope, {
    required String officeId,
    required String name,
    String phone = '',
    String contactPerson = '',
    String address = '',
    bool foreign = false,
  }) => SalesAccess.guard(() async {
    if (!await mayAddSupplier()) throw SalesException('You do not have permission to add suppliers. Ask your administrator for Create on Supplier Profile.');
    final n = name.trim();
    if (n.isEmpty) throw SalesException('Supplier name is required.');
    if (n.length > 150) throw SalesException('Supplier name must be 150 characters or fewer.');
    if (phone.trim().length > 30) throw SalesException('Mobile must be 30 characters or fewer.');
    if (!scope.canSeeOffice(officeId)) throw SalesException('Select an office.');
    return _inTx((raw) async {
      final t = _filtered(raw);
      String code;
      do {
        final seq = (await t(
          '''INSERT INTO document_sequences ("businessUnitId", "docType", year, "lastNumber", "updatedAt") VALUES (@unit::uuid, 'SUPPLIER', 0, 1, now())
             ON CONFLICT ("businessUnitId", "docType", year) DO UPDATE SET "lastNumber" = document_sequences."lastNumber" + 1, "updatedAt" = now() RETURNING "lastNumber"''',
          {'unit': scope.unit.id},
        ))
            .single['lastNumber'] as int;
        code = 'SUP-${seq.toString().padLeft(5, '0')}';
      } while ((await t('SELECT 1 FROM suppliers WHERE "businessUnitId" = @unit::uuid AND code = @c', {'unit': scope.unit.id, 'c': code})).isNotEmpty);
      final id = (await t(
        '''INSERT INTO suppliers (id, "businessUnitId", "officeId", code, name, phone, "contactPerson", address, type, "isForeign", "updatedAt")
           VALUES (gen_random_uuid(), @unit::uuid, @office::uuid, @code, @name, @phone, @contact, @address, @type, @foreign, now()) RETURNING id::text AS id''',
        {
          'unit': scope.unit.id,
          'office': officeId,
          'code': code,
          'name': n,
          'phone': _text(phone, 30),
          'contact': _text(contactPerson, 150),
          'address': _text(address, 500),
          'type': foreign ? 'FOREIGN' : 'LOCAL',
          'foreign': foreign,
        },
      ))
          .single['id'] as String;
      return (id: id, code: code, name: n, phone: _text(phone, 30), address: _text(address, 500));
    });
  });

  /// Purchase Method tab: how an approved requisition will be bought (the ERP's setRequisitionMethod).
  /// It changes the requisition, so it needs Edit on Purchase Requisition.
  Future<void> setMethod(SalesScope scope, String requisitionId, String method) => SalesAccess.guard(() async {
    if (!await _access.may('/purchase/requisitions', 'edit')) throw SalesException('You do not have permission to set the purchase method. Ask your administrator for Edit on Purchase Requisition.');
    if (!purchaseMethods.containsKey(method)) throw SalesException('Choose a valid purchase method.');
    await _inTx((raw) async {
      final t = _filtered(raw);
      final r = (await t('SELECT status::text AS status, notes, "officeId"::text AS office FROM purchase_requisitions WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': requisitionId, 'unit': scope.unit.id})).firstOrNull;
      if (r == null || !scope.canSeeOffice(r['office'] as String)) throw SalesException('Requisition not found.');
      final status = r['status'] as String;
      if (status == 'ORDERED' || status == 'CANCELLED') throw SalesException("A ${status.toLowerCase()} requisition's method cannot change.");
      await t(
        'UPDATE purchase_requisitions SET "purchaseMethod" = @m, notes = @notes, "updatedAt" = now() WHERE id = @id::uuid',
        {'id': requisitionId, 'm': method, 'notes': [if (((r['notes'] as String?) ?? '').trim().isNotEmpty) (r['notes'] as String).trim(), _entry('METHOD_SET', await _userName(t), method)].join('\n')},
      );
    });
  });

  /// Remaining to receive on an order (not for closed or cancelled ones).
  static double outstanding(PurchaseOrderRow po) =>
      po.status == 'CLOSED' || po.status == 'CANCELLED' ? 0 : round3(po.lines.fold(0.0, (s, l) => s + math.max(0, l.qty - l.received)));
}
