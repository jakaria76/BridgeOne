import 'dart:convert';

import '../core/database.dart';
import '../rtm/order_api.dart' show officeSerialCode;
import '../sales/sales_access.dart';
import '../sales/sales_pricing.dart' show round3, salesDay;

export '../sales/sales_access.dart' show SalesException, SalesScope;

/// The statuses of a transfer request, as the ERP's Request List shows them.
const transferRequestStatuses = ['Pending', 'In Progress', 'Approved', 'Review', 'Rejected', 'Closed'];
const transferRequestItemTypes = ['Inventory Item', 'Asset Item'];

double _num(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
String _cut(String v, int max) => v.length > max ? v.substring(0, max) : v;

/// The next number of an inventory document: `<prefix><office><YY><MM><00001>`, as the ERP's
/// issueMonthlySequenceNumber gives it; numbers already taken are skipped.
Future<String> inventoryNumber(Query t, SalesScope scope, {required String type, required String prefix, required String officeName, required DateTime date}) async {
  final code = officeSerialCode(officeName);
  final yy = (date.year % 100).toString().padLeft(2, '0'), mm = date.month.toString().padLeft(2, '0');
  while (true) {
    final seq = (await t(
      '''INSERT INTO document_sequences ("businessUnitId", "docType", year, "lastNumber", "updatedAt") VALUES (@unit::uuid, @type, @period, 1, now())
         ON CONFLICT ("businessUnitId", "docType", year) DO UPDATE SET "lastNumber" = document_sequences."lastNumber" + 1, "updatedAt" = now() RETURNING "lastNumber"''',
      {'unit': scope.unit.id, 'type': 'INVENTORY_${type}_$code', 'period': date.year * 100 + date.month},
    ))
        .single['lastNumber'] as int;
    final number = '$prefix$code$yy$mm${seq.toString().padLeft(5, '0')}';
    if ((await t('SELECT 1 FROM inventory_documents WHERE "businessUnitId" = @unit::uuid AND number = @n', {'unit': scope.unit.id, 'n': number})).isEmpty) return number;
  }
}

/// Refuses items of another business unit, or not allowed in one of [warehouses].
Future<void> checkInventoryItems(Query t, SalesScope scope, Iterable<String> ids, List<TransferWarehouse> warehouses) async {
  final unique = {...ids}.toList();
  final items = await t('SELECT code, name, "allowedWarehouseIds" AS allowed FROM items WHERE id::text = ANY(@ids::text[]) AND "businessUnitId" = @unit::uuid', {'ids': unique, 'unit': scope.unit.id});
  if (items.length != unique.length) throw SalesException("Some items do not belong to the warehouse's business unit.");
  for (final i in items) {
    final allowed = (i['allowed'] as List?) ?? const [];
    for (final w in warehouses) {
      if (allowed.isNotEmpty && !allowed.contains(w.id)) throw SalesException('Item ${i['code']} (${i['name']}) is not allowed in warehouse "${w.name}".');
    }
  }
}

class TransferRequestLine {
  const TransferRequestLine({required this.itemId, required this.code, required this.name, required this.uom, required this.qty, this.sentQty = 0, this.remarks});
  final String itemId, code, name, uom;
  final double qty;

  /// Already sent out by transfers.
  final double sentQty;
  final String? remarks;

  TransferRequestLine withQty(double qty, {String? remarks}) =>
      TransferRequestLine(itemId: itemId, code: code, name: name, uom: uom, qty: qty, sentQty: sentQty, remarks: remarks ?? this.remarks);
}

class TransferRequest {
  const TransferRequest({
    required this.id,
    required this.number,
    required this.date,
    required this.expectedDate,
    required this.salesOrder,
    required this.office,
    required this.warehouse,
    required this.requestTo,
    required this.itemType,
    required this.remarks,
    required this.reviewComment,
    required this.createdBy,
    required this.status,
    required this.inQty,
    required this.lines,
  });
  final String id, number, salesOrder, office, warehouse, requestTo, itemType, createdBy;
  final DateTime date;
  final DateTime? expectedDate;
  final String? remarks, reviewComment;

  /// One of [transferRequestStatuses].
  final String status;

  /// Received at the requesting warehouse.
  final double inQty;
  final List<TransferRequestLine> lines;

  double get qty => round3(lines.fold(0.0, (t, l) => t + l.qty.abs()));

  /// Sent out by transfers.
  double get outQty => round3(lines.fold(0.0, (t, l) => t + l.sentQty));
  double get remaining {
    final left = round3(qty - outQty);
    return left > 0 ? left : 0;
  }

  bool matches(String term) {
    final s = term.trim().toLowerCase();
    return s.isEmpty || [number, office, warehouse, salesOrder, createdBy, requestTo].any((v) => v.toLowerCase().contains(s));
  }

  /// The ERP's toRequestRows: what a stored status is called in the list.
  static String statusOf(String stored, {required bool reviewed, required double outQty}) => switch (stored) {
        'PENDING' => reviewed ? 'Review' : 'Pending',
        'REJECTED' => 'Rejected',
        'COMPLETED' || 'CANCELLED' => 'Closed',
        _ => outQty > 0 ? 'In Progress' : 'Approved',
      };
}

typedef TransferWarehouse = ({String id, String name, String officeId, String officeName});

/// Someone who may have raised requests. A request keeps only the name of who raised it.
class TransferPerson {
  const TransferPerson({required this.name, this.phone, this.loginName});
  final String name;
  final String? phone, loginName;

  String get label => (phone ?? '').isEmpty ? name : '$name ($phone)';

  bool raised(String createdBy) {
    final by = createdBy.trim().toLowerCase();
    return by == name.trim().toLowerCase() || by == loginName?.trim().toLowerCase();
  }
}

class TransferItem {
  const TransferItem({
    required this.id,
    required this.code,
    required this.name,
    required this.uom,
    this.barcode,
    this.itemType,
    required this.category,
    this.subCategory,
    this.minorCategory,
    this.batch = false,
    this.warehouseIds = const [],
    this.supplierIds = const {},
  });
  final String id, code, name, uom, category;
  final String? barcode, itemType, subCategory, minorCategory;

  /// Tracked by batch: its line carries a batch code.
  final bool batch;

  /// The warehouses it may go to; empty = every warehouse.
  final List<String> warehouseIds;

  /// Who delivered it before (goods receipts).
  final Set<String> supplierIds;

  bool allowedIn(String? warehouseId) => warehouseId == null || warehouseIds.isEmpty || warehouseIds.contains(warehouseId);
}

/// What the create form chooses from.
class TransferRequestOptions {
  const TransferRequestOptions({required this.offices, required this.warehouses, required this.items, required this.employees, required this.salesOrders, required this.suppliers});

  /// Every office this login may see, also those without a warehouse.
  final List<({String id, String name})> offices;
  final List<TransferWarehouse> warehouses;
  final List<TransferItem> items;
  final List<({String id, String code, String name, String? phone})> employees;
  final List<({String id, String number})> salesOrders;
  final List<({String id, String code, String name})> suppliers;
}

class TransferRequestInput {
  const TransferRequestInput({
    required this.date,
    required this.expectedDate,
    required this.warehouseId,
    required this.itemType,
    this.requestTo,
    this.salesOrder,
    this.remarks = '',
    required this.lines,
  });
  final DateTime date, expectedDate;

  /// The requesting warehouse (where the stock should come).
  final String? warehouseId;
  final String itemType;
  final ({String id, String name})? requestTo;
  final ({String id, String number})? salesOrder;
  final String remarks;
  final List<TransferRequestLine> lines;
}

/// Inventory › Transfer Request, ported from the ERP's inventory.service.ts (listDocuments,
/// createDocument for TRANSFER_REQUEST) and its masters route: requests of the business unit,
/// numbered `TRQ-<office><YY><MM><00001>`, saved PENDING for the "Transfer Request" approval.
/// Saving moves no stock; the warehouse that sends it is chosen when the transfer is made.
class TransferRequestApi {
  TransferRequestApi(this.db, {required this.userId, Query? query, this.now})
      : _access = SalesAccess(db, userId: userId, query: query),
        _tx = query;
  final Database db;
  final String userId;
  final SalesAccess _access;
  final Query? _tx;
  final DateTime? now;

  static const page = '/inventory/transfer-request';

  DateTime get today {
    final n = now ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Transfer Request', module: 'inventory', moduleName: 'Inventory');

  Future<T> _inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);
  static Query _filtered(Query t) => (sql, [params = const {}]) => t(sql, {for (final e in params.entries) if (RegExp('@${e.key}\\b').hasMatch(sql)) e.key: e.value});

  /// The requests dated in the period, newest first (the ERP shows at most 1,000).
  Future<List<TransferRequest>> list(SalesScope scope, {required DateTime from, required DateTime to}) => SalesAccess.guard(() async {
        if (to.isBefore(from)) throw SalesException('From Date must be on or before To Date.');
        final rows = await _access.q(
          '''
          SELECT d.id::text AS id, d.number, d."docDate" AS date, d."expectedDate" AS expected, d.status::text AS status, d.reference, d.remarks,
                 d."reviewComment" AS review, d."createdBy" AS by, d.meta->>'requestTo' AS request_to, d.meta->>'itemType' AS item_type,
                 tw.name AS warehouse, o.name AS office, sw.name AS source,
                 (SELECT json_agg(json_build_object('item', l."itemId", 'code', i.code, 'name', i.name, 'uom', i.uom, 'qty', l.qty, 'sent', l."processedQty", 'remarks', l.remarks) ORDER BY l."lineNo")
                    FROM inventory_document_lines l JOIN items i ON i.id = l."itemId" WHERE l."documentId" = d.id)::text AS lines,
                 (SELECT sum(CASE WHEN f.type::text = 'TRANSFER' THEN fl."processedQty" ELSE fl.qty END)
                    FROM inventory_documents f JOIN inventory_document_lines fl ON fl."documentId" = f.id WHERE f."requestId" = d.id AND f.status::text = 'COMPLETED')::float8 AS received
            FROM inventory_documents d
            LEFT JOIN warehouses tw ON tw.id = d."toWarehouseId" LEFT JOIN offices o ON o.id = tw."officeId" LEFT JOIN warehouses sw ON sw.id = d."warehouseId"
           WHERE d."businessUnitId" = @unit::uuid AND d.type::text = 'TRANSFER_REQUEST' AND d."docDate" BETWEEN @from::date AND @to::date
           ORDER BY d."docDate" DESC, d."createdAt" DESC LIMIT 1000''',
          {'unit': scope.unit.id, 'from': salesDay(from), 'to': salesDay(to)},
        );
        return [for (final r in rows) _request(r)];
      });

  static TransferRequest _request(Map<String, dynamic> r) {
    final lines = [
      for (final l in (jsonDecode((r['lines'] as String?) ?? '[]') as List).cast<Map<String, dynamic>>())
        TransferRequestLine(itemId: l['item'] as String, code: l['code'] as String, name: l['name'] as String, uom: l['uom'] as String, qty: _num(l['qty']), sentQty: _num(l['sent']), remarks: l['remarks'] as String?),
    ];
    final review = r['review'] as String?;
    return TransferRequest(
      id: r['id'] as String,
      number: r['number'] as String,
      date: r['date'] as DateTime,
      expectedDate: r['expected'] as DateTime?,
      salesOrder: (r['reference'] as String?) ?? '',
      office: (r['office'] as String?) ?? '',
      warehouse: (r['warehouse'] as String?) ?? '',
      // Older requests named the supplying warehouse instead of a person.
      requestTo: (r['request_to'] as String?) ?? (r['source'] as String?) ?? '',
      itemType: (r['item_type'] as String?) ?? '',
      remarks: r['remarks'] as String?,
      reviewComment: review,
      createdBy: r['by'] as String,
      status: TransferRequest.statusOf(r['status'] as String, reviewed: (review ?? '').isNotEmpty, outQty: round3(lines.fold(0.0, (t, l) => t + l.sentQty))),
      inQty: round3(_num(r['received'])),
      lines: lines,
    );
  }

  /// The unit's active employees, A–Z, for the "Requesting Person" filter.
  Future<List<TransferPerson>> people(SalesScope scope) => SalesAccess.guard(() async => [
        for (final e in await _access.q(
          'SELECT e.name, e.mobile, u.name AS login FROM employees e JOIN offices o ON o.id = e."officeId" LEFT JOIN users u ON u.id = e."userId" WHERE e."isActive" AND o."businessUnitId" = @unit::uuid ORDER BY e.name',
          {'unit': scope.unit.id},
        ))
          TransferPerson(name: e['name'] as String, phone: e['mobile'] as String?, loginName: e['login'] as String?),
      ]);

  /// The unit's warehouses this login may use (the ERP's Org Access: offices and warehouses).
  Future<List<TransferWarehouse>> warehouses(Query q, SalesScope scope) async {
    final access = (await q(
      '''
      SELECT u."isMaster" AS master, u."allBusinessUnits" OR u."allOffices" OR u."allWarehouses" AS any_all, u."allWarehouses" AS every,
             (SELECT count(*) FROM user_business_unit_access WHERE "userId" = u.id)::int + (SELECT count(*) FROM user_office_access WHERE "userId" = u.id)::int AS places,
             (SELECT array_agg("warehouseId"::text) FROM user_warehouse_access WHERE "userId" = u.id) AS warehouses
        FROM users u WHERE u.id = @user''',
      {'user': userId},
    ))
        .firstOrNull;
    if (access == null) throw SalesException('Your login was not found. Sign in again.');
    final picked = [for (final w in (access['warehouses'] as List?) ?? const []) w as String];
    final configured = access['any_all'] == true || (access['places'] as int) > 0 || picked.isNotEmpty;
    final limited = access['master'] != true && configured && access['every'] != true;
    return [
      for (final w in await q(
        'SELECT w.id::text AS id, w.name, w."officeId"::text AS office_id, o.name AS office FROM warehouses w JOIN offices o ON o.id = w."officeId" WHERE o."businessUnitId" = @unit::uuid ORDER BY o.name, w.name',
        {'unit': scope.unit.id},
      ))
        if (scope.canSeeOffice(w['office_id'] as String) && (!limited || picked.contains(w['id'])))
          (id: w['id'] as String, name: w['name'] as String, officeId: w['office_id'] as String, officeName: w['office'] as String),
    ];
  }

  Future<TransferRequestOptions> options(SalesScope scope) => SalesAccess.guard(() async {
        final unit = {'unit': scope.unit.id};
        final [warehouses as List<TransferWarehouse>, items as List<Map<String, dynamic>>, categories as List<Map<String, dynamic>>, received as List<Map<String, dynamic>>, employees as List<Map<String, dynamic>>, orders as List<Map<String, dynamic>>, suppliers as List<Map<String, dynamic>>] = await Future.wait<Object>([
          this.warehouses(_access.q, scope),
          _access.q(
            'SELECT id::text AS id, code, name, uom, barcode, "itemType" AS type, "categoryId"::text AS category, tracking, "allowedWarehouseIds" AS allowed FROM items WHERE "businessUnitId" = @unit::uuid AND "isActive" ORDER BY name',
            unit,
          ),
          _access.q('SELECT id::text AS id, "parentId"::text AS parent, name FROM item_categories WHERE "businessUnitId" = @unit::uuid', unit),
          _access.q(
            'SELECT DISTINCT l."itemId"::text AS item, r."supplierId"::text AS supplier FROM goods_receipt_lines l JOIN goods_receipts r ON r.id = l."receiptId" WHERE r."businessUnitId" = @unit::uuid AND l."itemId" IS NOT NULL',
            unit,
          ),
          _access.q(
            'SELECT e.id::text AS id, e."employeeCode" AS code, e.name, e.mobile FROM employees e JOIN offices o ON o.id = e."officeId" WHERE e."isActive" AND o."businessUnitId" = @unit::uuid ORDER BY e.name',
            unit,
          ),
          _access.q('SELECT id::text AS id, number FROM sales_orders WHERE "businessUnitId" = @unit::uuid ORDER BY "createdAt" DESC LIMIT 200', unit),
          _access.q('SELECT id::text AS id, code, name FROM suppliers WHERE "businessUnitId" = @unit::uuid AND "isActive" ORDER BY name', unit),
        ]);
        final parents = {for (final c in categories) c['id'] as String: (parent: c['parent'] as String?, name: c['name'] as String)};
        // Category → Sub Category → Minor Category.
        List<String> path(String? id) {
          final chain = <String>[];
          var at = id == null ? null : parents[id];
          for (var guard = 0; at != null && guard < 6; guard++) {
            chain.insert(0, at.name);
            at = at.parent == null ? null : parents[at.parent];
          }
          return chain;
        }

        final deliveredBy = <String, Set<String>>{};
        for (final r in received) {
          (deliveredBy[r['item'] as String] ??= {}).add(r['supplier'] as String);
        }
        return TransferRequestOptions(
          offices: scope.offices,
          warehouses: warehouses,
          items: [
            for (final i in items)
              () {
                final p = path(i['category'] as String?);
                return TransferItem(
                  id: i['id'] as String,
                  code: i['code'] as String,
                  name: i['name'] as String,
                  uom: i['uom'] as String,
                  barcode: i['barcode'] as String?,
                  itemType: i['type'] as String?,
                  category: p.firstOrNull ?? 'Uncategorised',
                  subCategory: p.elementAtOrNull(1),
                  minorCategory: p.elementAtOrNull(2),
                  batch: i['tracking'] == 'BATCH',
                  warehouseIds: [for (final w in (i['allowed'] as List?) ?? const []) w as String],
                  supplierIds: deliveredBy[i['id']] ?? const {},
                );
              }(),
          ],
          employees: [for (final e in employees) (id: e['id'] as String, code: e['code'] as String, name: e['name'] as String, phone: e['mobile'] as String?)],
          salesOrders: [for (final s in orders) (id: s['id'] as String, number: s['number'] as String)],
          suppliers: [for (final s in suppliers) (id: s['id'] as String, code: s['code'] as String, name: s['name'] as String)],
        );
      });

  /// Stock of each item in [warehouseId]; items that never moved there are missing (0).
  Future<Map<String, double>> stock(SalesScope scope, String warehouseId) => SalesAccess.guard(() async => {
        for (final r in await _access.q(
          'SELECT "itemId"::text AS item, sum(qty)::float8 AS qty FROM stock_entries WHERE "businessUnitId" = @unit::uuid AND "warehouseId" = @warehouse::uuid GROUP BY "itemId"',
          {'unit': scope.unit.id, 'warehouse': warehouseId},
        ))
          r['item'] as String: round3(_num(r['qty'])),
      });

  /// What is wrong with [input], or null.
  static String? validate(TransferRequestInput input) {
    if (input.warehouseId == null) return 'Select the requesting warehouse.';
    if (!transferRequestItemTypes.contains(input.itemType)) return 'Enter Item Type.';
    if (input.lines.isEmpty) return 'Add at least one item.';
    if (input.lines.length > 200) return 'A request can have at most 200 items.';
    if (input.lines.any((l) => !(round3(l.qty) > 0))) return 'Quantities must be greater than 0.';
    return null;
  }

  /// The default batch code of a batch-tracked item: `BAT-<ITEM CODE>-<YYMMDD>-<01>`.
  static String batchCode(String itemCode, DateTime date, int seq) {
    final clean = _cut(itemCode.replaceAll(RegExp('[^A-Za-z0-9]'), '').toUpperCase(), 14);
    return 'BAT-${clean.isEmpty ? 'ITEM' : clean}-${salesDay(date).substring(2).replaceAll('-', '')}-${seq.toString().padLeft(2, '0')}';
  }

  /// Saves a new request and gives its number.
  Future<({String id, String number})> create(SalesScope scope, TransferRequestInput input) => SalesAccess.guard(() async {
        if (!scope.may('create')) throw SalesException('You do not have permission to create transfer requests. Ask your administrator for it.');
        final invalid = validate(input);
        if (invalid != null) throw SalesException(invalid);
        // The id is settled first: when the connection drops while saving, the database layer runs
        // the transaction again, and a request that was already saved is then found, not saved twice.
        final id = (await _access.one('SELECT gen_random_uuid()::text AS id'))!['id'] as String;
        return _inTx((raw) async {
          final t = _filtered(raw);
          final saved = (await t('SELECT number FROM inventory_documents WHERE id = @id::uuid', {'id': id})).firstOrNull;
          if (saved != null) return (id: id, number: saved['number'] as String);

          final warehouse = (await warehouses(t, scope)).where((w) => w.id == input.warehouseId).firstOrNull;
          if (warehouse == null) throw SalesException('Warehouse not found.');
          await checkInventoryItems(t, scope, [for (final l in input.lines) l.itemId], [warehouse]);

          final by = (await t('SELECT name FROM users WHERE id = @id', {'id': userId})).firstOrNull?['name'] as String? ?? userId;
          final number = await inventoryNumber(t, scope, type: 'TRANSFER_REQUEST', prefix: 'TRQ-', officeName: warehouse.officeName, date: input.date);

          final to = input.requestTo, order = input.salesOrder;
          final remarks = input.remarks.trim();
          await t(
            '''INSERT INTO inventory_documents (id, "businessUnitId", type, number, "docDate", "expectedDate", "toWarehouseId", status, reference, meta, remarks, "createdBy", "updatedAt")
               VALUES (@id::uuid, @unit::uuid, 'TRANSFER_REQUEST', @number, @date::date, @expected::date, @warehouse::uuid, 'PENDING', @reference, @meta::text::jsonb, @remarks, @by, now())''',
            {
              'id': id,
              'unit': scope.unit.id,
              'number': number,
              'date': salesDay(input.date),
              'expected': salesDay(input.expectedDate),
              'warehouse': warehouse.id,
              'reference': order == null ? null : _cut(order.number, 100),
              'meta': jsonEncode({
                if (to != null) ...{'requestTo': _cut(to.name, 200), 'requestToId': to.id},
                'itemType': input.itemType,
                if (order != null) 'salesOrderId': order.id,
              }),
              'remarks': remarks.isEmpty ? null : _cut(remarks, 500),
              'by': _cut(by, 150),
            },
          );
          await t(
            '''INSERT INTO inventory_document_lines (id, "documentId", "lineNo", "itemId", qty, remarks)
               SELECT gen_random_uuid(), @id::uuid, (l->>'no')::int, (l->>'item')::uuid, (l->>'qty')::numeric, l->>'remarks' FROM jsonb_array_elements(@lines::text::jsonb) l''',
            {
              'id': id,
              'lines': jsonEncode([
                for (final (i, l) in input.lines.indexed)
                  {'no': i + 1, 'item': l.itemId, 'qty': round3(l.qty), if ((l.remarks ?? '').trim().isNotEmpty) 'remarks': _cut(l.remarks!.trim(), 300)},
              ]),
            },
          );
          return (id: id, number: number);
        });
      });
}
