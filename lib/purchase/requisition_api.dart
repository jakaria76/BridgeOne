import 'dart:math' as math;

import '../approvals/approval_engine.dart';
import '../core/database.dart';
import '../rtm/order_api.dart' show officeSerialCode;
import '../sales/sales_access.dart';
import '../sales/sales_pricing.dart' show salesDay, round3;

export '../sales/sales_access.dart' show SalesException, SalesScope;

double _r2(double v) => (v * 100).roundToDouble() / 100;

/// Who a requisition is for (the ERP form's Employee / Department; a department requisition has
/// the department as its requester).
const requestTypes = ['Employee', 'Department'];

/// The ERP form's departments (Section).
const requisitionDepartments = ['Operations', 'Production', 'IT & Multimedia', 'Corporate Relations', 'Distribution', 'Accounts & Finance', 'HR & Admin', 'Supply Chain'];

/// Inventory Type: an Asset requisition is stored as request type URGENT, the rest LOCAL.
const inventoryTypes = ['Inventory Item', 'Non-Inventory Item', 'Asset', 'Service'];

class RequisitionLine {
  const RequisitionLine({this.id, this.itemId, required this.code, required this.name, required this.uom, required this.qty, required this.rate, this.remarks, this.poQty = 0});
  final String? id, itemId, remarks;
  final String code, name, uom;
  final double qty, rate, poQty;
  double get total => _r2(qty * rate);
}

class Requisition {
  const Requisition({
    required this.id,
    required this.number,
    required this.date,
    required this.requiredDate,
    required this.officeId,
    required this.office,
    this.warehouseId,
    this.warehouse,
    required this.department,
    required this.requestedBy,
    required this.requestType,
    required this.purchaseMethod,
    required this.status,
    required this.budget,
    this.remarks,
    this.orders = '',
    required this.history,
    required this.lines,
  });
  final String id, number, officeId, office, department, requestedBy, requestType, purchaseMethod, status, orders;
  final String? warehouseId, warehouse, remarks;
  final DateTime date, requiredDate;
  final double budget;
  final List<({String action, String by, DateTime at, String? comment})> history;
  final List<RequisitionLine> lines;

  /// Department when the requester is the department itself, else Employee.
  String get target => requestedBy == department ? 'Department' : 'Employee';
  String get inventoryType => requestType == 'URGENT' ? 'Asset' : 'Inventory Item';
  double get qty => round3(lines.fold(0.0, (s, l) => s + l.qty));
  double get poQty => round3(lines.fold(0.0, (s, l) => s + l.poQty));
  double get remaining => round3(math.max(0, qty - poQty));

  String get statusLabel => switch (status) {
        'DRAFT' || 'PENDING' => 'Pending',
        'APPROVED' => 'Approved',
        'ORDERED' => 'Ordered',
        'REJECTED' => 'Rejected',
        'CANCELLED' => 'Closed',
        _ => status,
      };

  String get methodLabel {
    if (purchaseMethod == 'DIRECT' || purchaseMethod == 'PURCHASE_ORDER' || purchaseMethod.isEmpty) return 'Purchase Order Method';
    if (purchaseMethod == 'CONTRACT') return 'Contract / Rate Agreement';
    final label = purchaseMethod.replaceAll('_', ' ').toLowerCase().split(' ').map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}').join(' ');
    return label.endsWith('Method') ? label : '$label Method';
  }

  /// Requisitions can be edited until they are approved (the ERP's requisitionEditable).
  bool get editable => status == 'DRAFT' || status == 'PENDING' || status == 'REJECTED';
  bool get closable => status != 'ORDERED' && status != 'CANCELLED';
  bool get reversible => status == 'APPROVED' || status == 'REJECTED' || status == 'CANCELLED';
}

class RequisitionInput {
  const RequisitionInput({
    required this.officeId,
    required this.warehouseId,
    required this.date,
    required this.requiredDate,
    required this.target,
    required this.requester,
    required this.department,
    required this.inventoryType,
    this.remarks = '',
    required this.lines,
  });
  final String officeId, warehouseId, target, requester, department, inventoryType, remarks;
  final DateTime date, requiredDate;
  final List<RequisitionLine> lines;
}

class RequisitionItem {
  const RequisitionItem({required this.id, required this.code, required this.name, required this.uom, this.itemType, this.categoryId, required this.cost, required this.stock});
  final String id, code, name, uom;
  final String? itemType, categoryId;
  final double cost, stock;
}

class RequisitionOptions {
  const RequisitionOptions({required this.offices, required this.warehouses, required this.employees, required this.items, required this.categories, required this.salesOrders, this.me});
  final List<({String id, String name})> offices;
  final List<({String id, String name, String officeId})> warehouses;
  final List<({String id, String name, String? code, String? department, String? phone})> employees;
  final List<RequisitionItem> items;
  final List<({String id, String name, String? parentId, int level})> categories;
  final List<({String id, String number, String customer, String officeId, List<({String? itemId, String code, String name, String uom, double qty})> lines})> salesOrders;

  /// The signed-in user's employee, the default requester.
  final String? me;

  /// The first office that has warehouses (the ERP form's default).
  String? get defaultOfficeId => offices.where((o) => warehouses.any((w) => w.officeId == o.id)).firstOrNull?.id ?? offices.firstOrNull?.id;
  String? warehouseOf(String? officeId) => warehouses.where((w) => w.officeId == officeId).firstOrNull?.id;
}

/// Purchase › Purchase Requisition, ported from the ERP's purchase store (getRequisitions,
/// createRequisition, updateRequisition, updateRequisitionStatus CANCEL / REVERSE,
/// getRequisitionSummary) and rules.ts: requisitions of the offices this login may see,
/// numbered `PR-<office><YY><MM><00001>`, saved PENDING for the "Purchase Requisition" approval.
class RequisitionApi {
  RequisitionApi(this.db, {required this.userId, Query? query, this.now})
      : _access = SalesAccess(db, userId: userId, query: query),
        _tx = query;
  final Database db;
  final String userId;
  final SalesAccess _access;
  final Query? _tx;
  final DateTime? now;

  static const page = '/purchase/requisitions';
  static const feature = 'Purchase Requisition';

  DateTime get today {
    final n = now ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Purchase Requisition');

  Future<T> _inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);
  static Query _filtered(Query t) => (sql, [params = const {}]) => t(sql, {for (final e in params.entries) if (RegExp('@${e.key}\\b').hasMatch(sql)) e.key: e.value});

  Future<String> _userName(Query q) async => (await q('SELECT name FROM users WHERE id = @id', {'id': userId})).firstOrNull?['name'] as String? ?? 'User';

  // ── Notes (justification + history lines, as the ERP keeps them) ─────────────

  static final _historyLine = RegExp(r'^\[(\d{4}-\d{2}-\d{2}T\S+) ([A-Z_]+) by ([^\]]+)\](?: (.*))?$');

  static ({String body, List<({String action, String by, DateTime at, String? comment})> history}) _split(String? notes) {
    final body = <String>[];
    final history = <({String action, String by, DateTime at, String? comment})>[];
    for (final line in (notes ?? '').split('\n')) {
      final m = _historyLine.firstMatch(line);
      if (m != null) {
        history.add((action: m.group(2)!, by: m.group(3)!, at: DateTime.tryParse(m.group(1)!)?.toLocal() ?? DateTime.now(), comment: m.group(4)));
      } else if (line.trim().isNotEmpty) {
        body.add(line);
      }
    }
    return (body: body.join('\n'), history: history);
  }

  static String _entry(String action, String by, [String? comment]) {
    final clean = (comment ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    final who = by.replaceAll(RegExp(r'[\]\n]'), ' ');
    return '[${DateTime.now().toUtc().toIso8601String()} $action by ${who.length > 80 ? who.substring(0, 80) : who}]${clean.isEmpty ? '' : ' ${clean.length > 300 ? clean.substring(0, 300) : clean}'}';
  }

  static String _append(String? notes, String entry) => [if ((notes ?? '').trim().isNotEmpty) notes!.trim(), entry].join('\n');

  // ── Lists ──────────────────────────────────────────────────────────────────

  Future<List<Requisition>> list(SalesScope scope, {String search = '', String? officeId, String? warehouseId, String? target, String? section, DateTime? from, DateTime? to, String? status}) => SalesAccess.guard(() async {
    final offices = [for (final o in scope.offices) o.id];
    final rows = await _access.q(
      '''
      SELECT r.id::text AS id, r.number, r."requisitionDate"::text AS date, r."requiredDate"::text AS required, r."officeId"::text AS "officeId", o.name AS office,
             r."warehouseId"::text AS "warehouseId", w.name AS warehouse, r.department, r."requestedBy", r."requestType", r."purchaseMethod", r.status::text AS status,
             r."totalEstimated"::float8 AS budget, r.notes,
             (SELECT string_agg(po.number, ', ' ORDER BY po."createdAt") FROM purchase_orders po WHERE po."requisitionId" = r.id AND po.status::text <> 'CANCELLED') AS orders
        FROM purchase_requisitions r JOIN offices o ON o.id = r."officeId" LEFT JOIN warehouses w ON w.id = r."warehouseId"
       WHERE r."businessUnitId" = @unit::uuid AND r."officeId"::text = ANY(@offices::text[])
             ${officeId == null ? '' : 'AND r."officeId" = @office::uuid'} ${warehouseId == null ? '' : 'AND r."warehouseId" = @warehouse::uuid'}
             ${from == null ? '' : 'AND r."requisitionDate" >= @from::date'} ${to == null ? '' : 'AND r."requisitionDate" <= @to::date'}
             ${section == null ? '' : 'AND r.department = @section'}
       ORDER BY r."requisitionDate" DESC, r."createdAt" DESC LIMIT 1000''',
      {'unit': scope.unit.id, 'offices': offices, 'office': officeId, 'warehouse': warehouseId, 'from': from == null ? null : salesDay(from), 'to': to == null ? null : salesDay(to), 'section': section},
    );
    if (rows.isEmpty) return const [];
    final ids = [for (final r in rows) r['id'] as String];
    final lines = await _access.q(
      '''SELECT l.id::text AS id, l."requisitionId"::text AS r, l."itemId"::text AS item, l."itemCode" AS code, l."itemName" AS name, l.uom, l.quantity::float8 AS qty,
                l."estimatedUnitPrice"::float8 AS rate, l.remarks
           FROM purchase_requisition_lines l WHERE l."requisitionId"::text = ANY(@ids::text[]) ORDER BY l."lineNo"''',
      {'ids': ids},
    );
    // PO Qty: what the requisition's live purchase orders order of each item.
    final ordered = <String, double>{};
    for (final o in await _access.q(
      '''SELECT po."requisitionId"::text AS r, pl."itemId"::text AS item, SUM(pl.quantity)::float8 AS qty
           FROM purchase_order_lines pl JOIN purchase_orders po ON po.id = pl."orderId"
          WHERE po."requisitionId"::text = ANY(@ids::text[]) AND po.status::text <> 'CANCELLED' GROUP BY 1, 2''',
      {'ids': ids},
    )) {
      ordered['${o['r']}|${o['item']}'] = (o['qty'] as num).toDouble();
    }
    final term = search.trim().toLowerCase();
    final out = <Requisition>[];
    for (final r in rows) {
      final notes = _split(r['notes'] as String?);
      final left = Map.of(ordered);
      final own = [
        for (final l in lines)
          if (l['r'] == r['id'])
            () {
              final key = '${r['id']}|${l['item']}';
              final qty = (l['qty'] as num).toDouble();
              final po = math.min(qty, left[key] ?? 0);
              if (left.containsKey(key)) left[key] = left[key]! - po;
              return RequisitionLine(
                id: l['id'] as String,
                itemId: l['item'] as String?,
                code: l['code'] as String,
                name: l['name'] as String,
                uom: l['uom'] as String,
                qty: qty,
                rate: (l['rate'] as num).toDouble(),
                remarks: l['remarks'] as String?,
                poQty: po,
              );
            }(),
      ];
      final req = Requisition(
        id: r['id'] as String,
        number: r['number'] as String,
        date: DateTime.parse(r['date'] as String),
        requiredDate: DateTime.parse(r['required'] as String),
        officeId: r['officeId'] as String,
        office: r['office'] as String,
        warehouseId: r['warehouseId'] as String?,
        warehouse: r['warehouse'] as String?,
        department: r['department'] as String,
        requestedBy: r['requestedBy'] as String,
        requestType: r['requestType'] as String,
        purchaseMethod: r['purchaseMethod'] as String,
        status: r['status'] as String,
        budget: (r['budget'] as num).toDouble(),
        remarks: notes.body.isEmpty ? null : notes.body,
        orders: r['orders'] as String? ?? '',
        history: notes.history,
        lines: own,
      );
      if (status != null && req.statusLabel != status) continue;
      if (target != null && req.target != target) continue;
      if (term.isNotEmpty &&
          !(req.number.toLowerCase().contains(term) ||
              req.requestedBy.toLowerCase().contains(term) ||
              req.department.toLowerCase().contains(term) ||
              req.lines.any((l) => l.name.toLowerCase().contains(term) || l.code.toLowerCase().contains(term)))) {
        continue;
      }
      out.add(req);
    }
    return out;
  });

  /// Requisition Summary: items of approved requisitions still to be bought, per item, with the
  /// current stock (the office's warehouses, or all) — the ERP's getRequisitionSummary.
  Future<List<({String? itemId, String code, String name, String uom, String category, double qty, int requisitions, double stock})>> summary(SalesScope scope, {String search = '', String? officeId, DateTime? from, DateTime? to}) =>
      SalesAccess.guard(() async {
    final rows = await _access.q(
      '''
      SELECT l."itemId"::text AS item, l."itemCode" AS code, l."itemName" AS name, l.uom, l.quantity::float8 AS qty, c.name AS cat, p.name AS parent
        FROM purchase_requisition_lines l JOIN purchase_requisitions r ON r.id = l."requisitionId"
        LEFT JOIN items i ON i.id = l."itemId" LEFT JOIN item_categories c ON c.id = i."categoryId" LEFT JOIN item_categories p ON p.id = c."parentId"
       WHERE r."businessUnitId" = @unit::uuid AND r.status::text = 'APPROVED' AND r."officeId"::text = ANY(@offices::text[])
             ${officeId == null ? '' : 'AND r."officeId" = @office::uuid'} ${from == null ? '' : 'AND r."requisitionDate" >= @from::date'} ${to == null ? '' : 'AND r."requisitionDate" <= @to::date'}''',
      {'unit': scope.unit.id, 'offices': [for (final o in scope.offices) o.id], 'office': officeId, 'from': from == null ? null : salesDay(from), 'to': to == null ? null : salesDay(to)},
    );
    final byItem = <String, ({String? itemId, String code, String name, String uom, String category, double qty, int requisitions})>{};
    for (final r in rows) {
      final key = r['item'] as String? ?? '${r['code']}|${r['name']}';
      final cur = byItem[key];
      byItem[key] = (
        itemId: r['item'] as String?,
        code: r['code'] as String,
        name: r['name'] as String,
        uom: r['uom'] as String,
        category: (r['parent'] ?? r['cat'] ?? 'Uncategorised') as String,
        qty: round3((cur?.qty ?? 0) + (r['qty'] as num).toDouble()),
        requisitions: (cur?.requisitions ?? 0) + 1,
      );
    }
    final itemIds = [for (final v in byItem.values) ?v.itemId];
    final stock = itemIds.isEmpty
        ? const <String, double>{}
        : {
            for (final s in await _access.q(
              '''SELECT s."itemId"::text AS item, SUM(s.qty)::float8 AS qty FROM stock_entries s ${officeId == null ? '' : 'JOIN warehouses w ON w.id = s."warehouseId"'}
                  WHERE s."itemId"::text = ANY(@ids::text[]) ${officeId == null ? '' : 'AND w."officeId" = @office::uuid'} GROUP BY 1''',
              {'ids': itemIds, 'office': officeId},
            ))
              s['item'] as String: round3((s['qty'] as num).toDouble()),
          };
    final term = search.trim().toLowerCase();
    return [
      for (final v in byItem.values)
        if (term.isEmpty || v.name.toLowerCase().contains(term) || v.code.toLowerCase().contains(term))
          (itemId: v.itemId, code: v.code, name: v.name, uom: v.uom, category: v.category, qty: v.qty, requisitions: v.requisitions, stock: v.itemId == null ? 0.0 : (stock[v.itemId] ?? 0.0)),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  });

  // ── Form ───────────────────────────────────────────────────────────────────

  Future<RequisitionOptions> options(SalesScope scope) => SalesAccess.guard(() async {
    final p = {'unit': scope.unit.id, 'offices': [for (final o in scope.offices) o.id]};
    final warehouses = await _access.q('SELECT id::text AS id, name, "officeId"::text AS office FROM warehouses WHERE "officeId"::text = ANY(@offices::text[]) ORDER BY name', p);
    final employees = await _access.q(
      '''SELECT e.id::text AS id, e.name, e."employeeCode" AS code, e.department, u.phone FROM employees e LEFT JOIN users u ON u.id = e."userId"
          WHERE e."isActive" AND e."officeId"::text = ANY(@offices::text[]) ORDER BY e.name LIMIT 500''',
      p,
    );
    final items = await _access.q(
      '''SELECT i.id::text AS id, i.code, i.name, i.uom, i."itemType", i."categoryId"::text AS cat, COALESCE(i."purchasePrice", i."salesRate", 0)::float8 AS cost,
                (SELECT COALESCE(SUM(s.qty), 0) FROM stock_entries s WHERE s."itemId" = i.id)::float8 AS stock
           FROM items i WHERE i."businessUnitId" = @unit::uuid AND i."isActive" ORDER BY i.name''',
      p,
    );
    final cats = await _access.q('SELECT id::text AS id, name, "parentId"::text AS parent, level FROM item_categories WHERE "businessUnitId" = @unit::uuid ORDER BY level, name', p);
    final orders = await _access.q(
      '''SELECT s.id::text AS id, s.number, c.name AS customer, s."officeId"::text AS office FROM sales_orders s JOIN customers c ON c.id = s."customerId"
          WHERE s."businessUnitId" = @unit::uuid AND s.status::text <> 'CANCELLED' AND s."officeId"::text = ANY(@offices::text[]) ORDER BY s."orderDate" DESC LIMIT 60''',
      p,
    );
    final orderLines = orders.isEmpty
        ? const <Map<String, dynamic>>[]
        : await _access.q(
            'SELECT l."orderId"::text AS o, l."itemId"::text AS item, i.code, i.name, COALESCE(l.uom, i.uom) AS uom, l.qty::float8 AS qty FROM sales_order_lines l JOIN items i ON i.id = l."itemId" WHERE l."orderId"::text = ANY(@ids::text[]) ORDER BY l."lineNo"',
            {'ids': [for (final o in orders) o['id'] as String]},
          );
    final me = await _access.one('SELECT id::text AS id FROM employees WHERE "userId" = @u AND "isActive" LIMIT 1', {'u': userId});
    return RequisitionOptions(
      offices: scope.offices,
      warehouses: [for (final w in warehouses) (id: w['id'] as String, name: w['name'] as String, officeId: w['office'] as String)],
      employees: [for (final e in employees) (id: e['id'] as String, name: e['name'] as String, code: e['code'] as String?, department: e['department'] as String?, phone: e['phone'] as String?)],
      items: [
        for (final i in items)
          RequisitionItem(
            id: i['id'] as String,
            code: i['code'] as String,
            name: i['name'] as String,
            uom: i['uom'] as String? ?? 'PCS',
            itemType: i['itemType'] as String?,
            categoryId: i['cat'] as String?,
            cost: (i['cost'] as num).toDouble(),
            stock: round3((i['stock'] as num).toDouble()),
          ),
      ],
      categories: [for (final c in cats) (id: c['id'] as String, name: c['name'] as String, parentId: c['parent'] as String?, level: c['level'] as int)],
      salesOrders: [
        for (final o in orders)
          (
            id: o['id'] as String,
            number: o['number'] as String,
            customer: o['customer'] as String,
            officeId: o['office'] as String,
            lines: [for (final l in orderLines) if (l['o'] == o['id']) (itemId: l['item'] as String?, code: l['code'] as String, name: l['name'] as String, uom: l['uom'] as String? ?? 'PCS', qty: (l['qty'] as num).toDouble())],
          ),
      ],
      me: me?['id'] as String?,
    );
  });

  static String? validate(RequisitionInput i) {
    if (i.officeId.isEmpty) return 'Office is required';
    if (i.warehouseId.isEmpty) return 'Warehouse is required';
    if (i.requiredDate.isBefore(i.date)) return 'The required delivery date cannot be before the request date.';
    if (i.requester.trim().isEmpty) return 'Select the ${i.target.toLowerCase()} the requisition is for.';
    if (i.lines.isEmpty) return 'Add at least one item to the requisition.';
    for (final (n, l) in i.lines.indexed) {
      if (!(round3(l.qty) > 0)) return 'Line ${n + 1}: enter a quantity greater than 0.';
      if (l.rate < 0) return 'Line ${n + 1}: the estimated price cannot be negative.';
    }
    return null;
  }

  /// Office + warehouse (the warehouse must belong to the office) and the lines from the item master.
  Future<({String office, List<Map<String, Object?>> lines, double total})> _prepare(Query q, SalesScope scope, RequisitionInput i) async {
    final office = (await q('SELECT name FROM offices WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': i.officeId, 'unit': scope.unit.id})).firstOrNull;
    if (office == null || !scope.canSeeOffice(i.officeId)) throw SalesException('The selected office does not exist.');
    final wh = (await q('SELECT "officeId"::text AS office FROM warehouses WHERE id = @id::uuid', {'id': i.warehouseId})).firstOrNull;
    if (wh == null) throw SalesException('The selected warehouse does not exist.');
    if (wh['office'] != i.officeId) throw SalesException('The warehouse does not belong to the selected office.');
    final ids = {for (final l in i.lines) ?l.itemId}.toList();
    final master = {
      for (final r in ids.isEmpty ? const <Map<String, dynamic>>[] : await q('SELECT id::text AS id, code, name, uom, "businessUnitId"::text AS unit FROM items WHERE id::text = ANY(@ids::text[])', {'ids': ids})) r['id'] as String: r,
    };
    var total = 0.0;
    final lines = <Map<String, Object?>>[];
    for (final (n, l) in i.lines.indexed) {
      final m = l.itemId == null ? null : master[l.itemId];
      if (l.itemId != null && m == null) throw SalesException('Line ${n + 1}: the item does not exist.');
      if (m != null && m['unit'] != scope.unit.id) throw SalesException('${m['name']} belongs to another business unit.');
      final qty = round3(l.qty), rate = _r2(l.rate), lineTotal = _r2(qty * rate);
      total += lineTotal;
      String cut(String s, int max) => s.length > max ? s.substring(0, max) : s;
      lines.add({
        'no': n + 1,
        'item': l.itemId,
        'code': cut((m?['code'] as String?) ?? l.code, 50),
        'name': cut((m?['name'] as String?) ?? l.name, 200),
        'uom': cut((m?['uom'] as String?) ?? (l.uom.isEmpty ? 'PCS' : l.uom), 20),
        'qty': qty,
        'rate': rate,
        'total': lineTotal,
        'remarks': (l.remarks ?? '').trim().isEmpty ? null : cut(l.remarks!.trim(), 500),
      });
    }
    return (office: office['name'] as String, lines: lines, total: _r2(total));
  }

  Future<void> _insertLines(Query t, String id, List<Map<String, Object?>> lines) async {
    for (final l in lines) {
      await t(
        '''INSERT INTO purchase_requisition_lines (id, "requisitionId", "lineNo", "itemId", "itemCode", "itemName", uom, quantity, "estimatedUnitPrice", "lineTotal", remarks)
           VALUES (gen_random_uuid(), @r::uuid, @no, @item::uuid, @code, @name, @uom, @qty, @rate, @total, @remarks)''',
        {...l, 'r': id},
      );
    }
  }

  String _requester(RequisitionInput i) => (i.target == 'Department' ? i.department : i.requester).trim();
  /// As the ERP form saves it: the department itself, or "Operations" for an employee requisition.
  String _department(RequisitionInput i) => i.target == 'Department' ? i.department : 'Operations';

  /// Saves a new requisition (PENDING). Returns its id and number.
  Future<({String id, String number})> create(SalesScope scope, RequisitionInput input) => SalesAccess.guard(() async {
    if (!scope.may('create')) throw SalesException('You do not have permission to create requisitions. Ask your administrator for it.');
    final invalid = validate(input);
    if (invalid != null) throw SalesException(invalid);
    return _inTx((raw) async {
      final t = _filtered(raw);
      final p = await _prepare(t, scope, input);
      final by = await _userName(t);
      final code = officeSerialCode(p.office);
      final yy = (input.date.year % 100).toString().padLeft(2, '0'), mm = input.date.month.toString().padLeft(2, '0');
      String number;
      do {
        final seq = (await t(
          '''INSERT INTO document_sequences ("businessUnitId", "docType", year, "lastNumber", "updatedAt") VALUES (@unit::uuid, @type, @period, 1, now())
             ON CONFLICT ("businessUnitId", "docType", year) DO UPDATE SET "lastNumber" = document_sequences."lastNumber" + 1, "updatedAt" = now() RETURNING "lastNumber"''',
          {'unit': scope.unit.id, 'type': 'PURCHASE_REQUISITION_$code', 'period': input.date.year * 100 + input.date.month},
        ))
            .single['lastNumber'] as int;
        number = 'PR-$code$yy$mm${seq.toString().padLeft(5, '0')}';
      } while ((await t('SELECT 1 FROM purchase_requisitions WHERE "businessUnitId" = @unit::uuid AND number = @n', {'unit': scope.unit.id, 'n': number})).isNotEmpty);
      final requester = _requester(input);
      final justification = input.remarks.trim().isNotEmpty ? input.remarks.trim() : 'Requisition requested by $requester for operational requirements';
      final id = (await t(
        '''INSERT INTO purchase_requisitions (id, "businessUnitId", "officeId", "warehouseId", number, department, "requestedBy", "requisitionDate", "requiredDate", status, "requestType", "purchaseMethod", "totalEstimated", notes, "updatedAt")
           VALUES (gen_random_uuid(), @unit::uuid, @office::uuid, @warehouse::uuid, @number, @dept, @by, @date::date, @required::date, 'PENDING', @type, 'DIRECT', @total, @notes, now())
           RETURNING id::text AS id''',
        {
          'unit': scope.unit.id,
          'office': input.officeId,
          'warehouse': input.warehouseId,
          'number': number,
          'dept': _department(input).length > 100 ? _department(input).substring(0, 100) : _department(input),
          'by': requester.length > 150 ? requester.substring(0, 150) : requester,
          'date': salesDay(input.date),
          'required': salesDay(input.requiredDate),
          'type': input.inventoryType == 'Asset' ? 'URGENT' : 'LOCAL',
          'total': p.total,
          'notes': _append(justification.length > 600 ? justification.substring(0, 600) : justification, _entry('SUBMITTED', by)),
        },
      ))
          .single['id'] as String;
      await _insertLines(t, id, p.lines);
      return (id: id, number: number);
    });
  });

  /// Edits a requisition until it is approved; approval starts over, and a rejected one goes back for approval.
  Future<void> update(SalesScope scope, String id, RequisitionInput input) => SalesAccess.guard(() async {
    if (!scope.may('edit')) throw SalesException('You do not have permission to edit requisitions. Ask your administrator for it.');
    final invalid = validate(input);
    if (invalid != null) throw SalesException(invalid);
    await _inTx((raw) async {
      final t = _filtered(raw);
      final req = (await t('SELECT status::text AS status, notes FROM purchase_requisitions WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': id, 'unit': scope.unit.id})).firstOrNull;
      if (req == null) throw SalesException('Requisition not found.');
      final status = req['status'] as String;
      if (!(status == 'DRAFT' || status == 'PENDING' || status == 'REJECTED')) throw SalesException('A ${status.toLowerCase()} requisition cannot be edited; reverse it first.');
      final p = await _prepare(t, scope, input);
      final by = await _userName(t);
      if (status == 'PENDING' || status == 'REJECTED') {
        await t('DELETE FROM document_approvals WHERE feature = ANY(@aliases::text[]) AND "documentId" = @doc', {'aliases': featureAliases(feature), 'doc': id});
      }
      await t('DELETE FROM purchase_requisition_lines WHERE "requisitionId" = @id::uuid', {'id': id});
      await _insertLines(t, id, p.lines);
      final history = [for (final l in ((req['notes'] as String?) ?? '').split('\n')) if (_historyLine.hasMatch(l)) l];
      final body = input.remarks.trim();
      final notes = [if (body.isNotEmpty) body.length > 600 ? body.substring(0, 600) : body, ...history].join('\n');
      final requester = _requester(input);
      await t(
        '''UPDATE purchase_requisitions SET "officeId" = @office::uuid, "warehouseId" = @warehouse::uuid, department = @dept, "requestedBy" = @by, "requestType" = @type,
                  "requisitionDate" = @date::date, "requiredDate" = @required::date, "totalEstimated" = @total, status = @status::"PurchaseRequisitionStatus", notes = @notes, "updatedAt" = now()
            WHERE id = @id::uuid''',
        {
          'id': id,
          'office': input.officeId,
          'warehouse': input.warehouseId,
          'dept': _department(input),
          'by': requester,
          'type': input.inventoryType == 'Asset' ? 'URGENT' : 'LOCAL',
          'date': salesDay(input.date),
          'required': salesDay(input.requiredDate),
          'total': p.total,
          'status': status == 'REJECTED' ? 'PENDING' : status,
          'notes': _append(notes, _entry(history.isNotEmpty && status == 'REJECTED' ? 'RESUBMITTED' : 'EDITED', by)),
        },
      );
    });
  });

  /// Close (CANCEL) or Reverse (back to PENDING, approval starts over) — the ERP's requisitionTransition.
  Future<void> act(SalesScope scope, String id, String action, {String comment = ''}) => SalesAccess.guard(() async {
    if (!scope.may(action == 'CANCEL' ? 'delete' : 'edit')) throw SalesException('You do not have permission to ${action == 'CANCEL' ? 'close' : 'reverse'} requisitions. Ask your administrator for it.');
    await _inTx((raw) async {
      final t = _filtered(raw);
      final req = (await t('SELECT status::text AS status, notes FROM purchase_requisitions WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': id, 'unit': scope.unit.id})).firstOrNull;
      if (req == null) throw SalesException('Requisition not found.');
      final status = req['status'] as String;
      const rules = {
        'CANCEL': (from: ['DRAFT', 'PENDING', 'APPROVED', 'REJECTED'], to: 'CANCELLED', past: 'closed', label: 'CANCELLED'),
        'REVERSE': (from: ['APPROVED', 'REJECTED', 'CANCELLED'], to: 'PENDING', past: 'reversed', label: 'REVERSED'),
      };
      final rule = rules[action];
      if (rule == null) throw SalesException("Unknown requisition action '$action'.");
      if (status == 'ORDERED') throw SalesException('A purchase order has been issued for this requisition; cancel the order first.');
      if (!rule.from.contains(status)) throw SalesException('A ${status.toLowerCase()} requisition cannot be ${rule.past}.');
      if (rule.to == 'PENDING') {
        await t('DELETE FROM document_approvals WHERE feature = ANY(@aliases::text[]) AND "documentId" = @doc', {'aliases': featureAliases(feature), 'doc': id});
      }
      await t(
        'UPDATE purchase_requisitions SET status = @s::"PurchaseRequisitionStatus", notes = @notes, "updatedAt" = now() WHERE id = @id::uuid',
        {'id': id, 's': rule.to, 'notes': _append(req['notes'] as String?, _entry(rule.label, await _userName(t), comment))},
      );
    });
  });
}
