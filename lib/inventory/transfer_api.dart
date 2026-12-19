import 'dart:convert';

import '../core/database.dart';
import '../sales/sales_access.dart';
import '../sales/sales_pricing.dart' show round3, salesDay;
import 'inventory_stock.dart';
import 'transfer_request_api.dart';

double _num(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
String _cut(String v, int max) => v.length > max ? v.substring(0, max) : v;

/// A warehouse on a document; empty when it has none.
class TransferPlace {
  const TransferPlace({this.id, this.warehouse = '', this.officeId, this.office = ''});
  final String? id, officeId;
  final String warehouse, office;

  String get label => [warehouse, office].where((v) => v.isNotEmpty).join(' · ');
}

class TransferLine {
  const TransferLine({required this.id, required this.itemId, required this.code, required this.name, required this.uom, required this.qty, required this.processedQty, this.remarks, this.category = '', this.altUom = '', this.altRequested = 0});
  final String id, itemId, code, name, uom, category, altUom;
  final double qty;

  /// Received (a transfer), or sent so far (a request).
  final double processedQty;

  /// What the fulfilled request asked of the item, in its alternative unit (in its own unit
  /// when it has no other); 0 without a request.
  final double altRequested;
  final String? remarks;
}

/// What the lists' search and filters look at.
abstract class TransferRow {
  const TransferRow();
  String get number;
  DateTime get date;
  TransferPlace get from;
  TransferPlace get to;

  /// Who was asked for the stock, and who asked.
  String get requestTo;
  String get requestBy;
  String get requestNumber;
  String? get remarks;
  List<TransferLine> get lines;

  double get total => round3(lines.fold(0.0, (t, l) => t + l.qty.abs()));
  double get processed => round3(lines.fold(0.0, (t, l) => t + l.processedQty));

  bool matches(String term) {
    final s = term.trim().toLowerCase();
    return s.isEmpty || [number, requestNumber, from.warehouse, to.warehouse, requestBy, requestTo].any((v) => v.toLowerCase().contains(s));
  }
}

/// An approved transfer request that still waits for stock.
class OpenTransferRequest extends TransferRow {
  const OpenTransferRequest({required this.id, required this.number, required this.date, required this.from, required this.to, required this.requestTo, required this.requestBy, required this.lines, this.remarks});
  final String id;
  @override
  final String number, requestTo, requestBy;
  @override
  final DateTime date;

  /// Usually empty: the sending warehouse is chosen when the stock is sent out.
  @override
  final TransferPlace from;
  @override
  final TransferPlace to;
  @override
  final List<TransferLine> lines;
  @override
  final String? remarks;

  @override
  String get requestNumber => number;
  double get open => round3(total - processed);
}

class StockTransfer extends TransferRow {
  const StockTransfer({
    required this.id,
    required this.number,
    required this.date,
    required this.received,
    required this.receivedAt,
    required this.receivedBy,
    required this.requestDate,
    required this.from,
    required this.to,
    required this.requestNumber,
    required this.requestTo,
    required this.requestBy,
    required this.createdBy,
    required this.remarks,
    required this.meta,
    required this.lines,
  });
  final String id, createdBy;
  @override
  final String number, requestNumber, requestTo, requestBy;
  @override
  final DateTime date;

  /// Completed; otherwise it is still on the way.
  final bool received;
  final DateTime? receivedAt, requestDate;

  /// Who received it; empty while it is on the way.
  final String receivedBy;
  @override
  final TransferPlace from;
  @override
  final TransferPlace to;
  @override
  final String? remarks;

  /// The extra fields of the form (vehicle, driver, GRN …).
  final Map<String, String> meta;
  @override
  final List<TransferLine> lines;

  double get receivedQty => received ? processed : 0;

  /// What did not arrive went back to the sending warehouse.
  double get returnQty => received ? round3(total - processed) : 0;
  double get inTransitQty => received ? 0 : total;

  /// The number the ERP lists the return under.
  String get returnNumber => '$number-R';
}

/// A goods receipt or production entry whose stock lies in the sending warehouse.
typedef TransferSource = ({String id, String number, DateTime date, String? supplierId, String note});

class TransferVehicle {
  const TransferVehicle({required this.number, this.name = '', this.driverId, this.driverName = '', this.contact = '', this.securityCode = ''});
  final String number, name, driverName, contact, securityCode;
  final String? driverId;
}

class TransferInput {
  const TransferInput({
    required this.date,
    required this.fromId,
    required this.toId,
    this.requestId,
    this.directIn = false,
    this.supplierWise = false,
    this.supplier,
    this.grn = '',
    this.productionEntry = '',
    this.vehicleNo = '',
    this.vehicleName = '',
    this.driver,
    this.driverName = '',
    this.driverPhone = '',
    this.securityCode = '',
    this.remarks = '',
    required this.lines,
  });
  final DateTime date;
  final String? fromId, toId;

  /// The approved request this fulfils.
  final String? requestId;

  /// "Direct Transfer in": received at once, with no in-transit step.
  final bool directIn;
  final bool supplierWise;
  final ({String id, String name})? supplier;
  final String grn, productionEntry, vehicleNo, vehicleName, driverName, driverPhone, securityCode, remarks;

  /// The driver, when an employee.
  final ({String id, String name})? driver;
  final List<TransferRequestLine> lines;
}

/// Inventory › Transfer, ported from the ERP's inventory.service.ts (createDocument and
/// receiveTransfer for TRANSFER). Saving takes the stock out of the sending warehouse at once;
/// receiving puts what arrived into the other one and the rest back.
class TransferApi {
  TransferApi(this.db, {required this.userId, Query? query, DateTime? now})
      : requests = TransferRequestApi(db, userId: userId, query: query, now: now),
        _access = SalesAccess(db, userId: userId, query: query),
        _tx = query;
  final Database db;
  final String userId;

  /// The same warehouses, items, employees and stock as Transfer Request.
  final TransferRequestApi requests;
  final SalesAccess _access;
  final Query? _tx;

  static const page = '/inventory/transfer';

  DateTime get today => requests.today;

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Transfer', module: 'inventory', moduleName: 'Inventory');

  Future<T> _inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);
  static Query _filtered(Query t) => (sql, [params = const {}]) => t(sql, {for (final e in params.entries) if (RegExp('@${e.key}\\b').hasMatch(sql)) e.key: e.value});

  Future<List<TransferWarehouse>> warehouses(SalesScope scope) => SalesAccess.guard(() => requests.warehouses(_access.q, scope));

  // ── Lists ──────────────────────────────────────────────────────────────────

  static const _columns = '''
      d.id::text AS id, d.number, d."docDate" AS date, d."completedAt" AS completed, d.status::text AS status, d.remarks, d."createdBy" AS by, d.meta::text AS meta,
      fw.id::text AS from_id, fw.name AS from_name, fo.id::text AS from_office_id, fo.name AS from_office,
      tw.id::text AS to_id, tw.name AS to_name, o.id::text AS to_office_id, o.name AS to_office,
      r.number AS request, r."docDate" AS request_date, r."createdBy" AS request_by, r.meta->>'requestTo' AS request_to,
      (SELECT json_agg(json_build_object('id', l.id, 'item', l."itemId", 'code', i.code, 'name', i.name, 'uom', i.uom, 'qty', l.qty, 'processed', l."processedQty", 'remarks', l.remarks,
                'category', c.name, 'alt', i."altUom", 'factor', i."altUomFactor",
                'asked', (SELECT sum(q.qty) FROM inventory_document_lines q WHERE q."documentId" = d."requestId" AND q."itemId" = l."itemId")) ORDER BY l."lineNo")
         FROM inventory_document_lines l JOIN items i ON i.id = l."itemId" LEFT JOIN item_categories c ON c.id = i."categoryId" WHERE l."documentId" = d.id)::text AS lines''';
  static const _joins = '''
      FROM inventory_documents d LEFT JOIN warehouses fw ON fw.id = d."warehouseId" LEFT JOIN offices fo ON fo.id = fw."officeId"
      LEFT JOIN warehouses tw ON tw.id = d."toWarehouseId" LEFT JOIN offices o ON o.id = tw."officeId" LEFT JOIN inventory_documents r ON r.id = d."requestId"''';

  static TransferPlace _place(Map<String, dynamic> r, String side) =>
      TransferPlace(id: r['${side}_id'] as String?, warehouse: (r['${side}_name'] as String?) ?? '', officeId: r['${side}_office_id'] as String?, office: (r['${side}_office'] as String?) ?? '');

  static Map<String, String> _meta(Object? v) => {
        for (final e in ((v == null ? null : jsonDecode(v as String)) as Map? ?? const {}).entries)
          if (e.value != null && '${e.value}'.trim().isNotEmpty) '${e.key}': '${e.value}',
      };

  static double _altRequested(Map<String, dynamic> l) {
    final factor = _num(l['factor']);
    return round3(factor > 0 && l['alt'] != null ? _num(l['asked']) / factor : _num(l['asked']));
  }

  static List<TransferLine> _lines(Object? v) => [
        for (final l in (jsonDecode((v as String?) ?? '[]') as List).cast<Map<String, dynamic>>())
          TransferLine(
            id: l['id'] as String,
            itemId: l['item'] as String,
            code: l['code'] as String,
            name: l['name'] as String,
            uom: l['uom'] as String,
            qty: _num(l['qty']),
            processedQty: _num(l['processed']),
            remarks: l['remarks'] as String?,
            category: (l['category'] as String?) ?? '',
            altUom: (_num(l['factor']) > 0 ? l['alt'] as String? : null) ?? l['uom'] as String,
            altRequested: _altRequested(l),
          ),
      ];

  /// Transfers dated in the period, newest first (the ERP shows at most 1,000).
  Future<List<StockTransfer>> transfers(SalesScope scope, {required DateTime from, required DateTime to}) => SalesAccess.guard(() async {
        if (to.isBefore(from)) throw SalesException('From Date must be on or before To Date.');
        return _transfers(scope, 'd."docDate" BETWEEN @from::date AND @to::date', {'from': salesDay(from), 'to': salesDay(to)});
      });

  /// Every transfer that did not arrive in full, whatever its date: its tab has no filter.
  Future<List<StockTransfer>> returns(SalesScope scope) => SalesAccess.guard(() => _transfers(
        scope,
        'd.status::text = \'COMPLETED\' AND EXISTS (SELECT 1 FROM inventory_document_lines s WHERE s."documentId" = d.id AND s."processedQty" < s.qty)',
      ));

  Future<List<StockTransfer>> _transfers(SalesScope scope, String where, [Map<String, Object?> params = const {}]) async {
    final rows = await _access.q(
      '''SELECT $_columns, (SELECT s."createdBy" FROM stock_entries s WHERE s."sourceId" = d.id AND s.source = 'TRANSFER_IN' LIMIT 1) AS received_by $_joins
          WHERE d."businessUnitId" = @unit::uuid AND d.type::text = 'TRANSFER' AND $where
          ORDER BY d."docDate" DESC, d."createdAt" DESC LIMIT 1000''',
      {'unit': scope.unit.id, ...params},
    );
    return [
      for (final r in rows)
        StockTransfer(
          id: r['id'] as String,
          number: r['number'] as String,
          date: r['date'] as DateTime,
          received: r['status'] == 'COMPLETED',
          receivedAt: (r['completed'] as DateTime?)?.toLocal(),
          receivedBy: (r['received_by'] as String?) ?? '',
          requestDate: r['request_date'] as DateTime?,
          from: _place(r, 'from'),
          to: _place(r, 'to'),
          requestNumber: (r['request'] as String?) ?? '',
          requestTo: (r['request_to'] as String?) ?? '',
          requestBy: (r['request_by'] as String?) ?? '',
          createdBy: r['by'] as String,
          remarks: r['remarks'] as String?,
          meta: _meta(r['meta']),
          lines: _lines(r['lines']),
        ),
    ];
  }

  /// Every approved request not yet fully sent, whatever its date (as in the ERP).
  Future<List<OpenTransferRequest>> approved(SalesScope scope) => SalesAccess.guard(() async => [
        for (final r in await _access.q(
          '''SELECT $_columns $_joins
              WHERE d."businessUnitId" = @unit::uuid AND d.type::text = 'TRANSFER_REQUEST' AND d.status::text = 'APPROVED'
              ORDER BY d."docDate" DESC, d."createdAt" DESC LIMIT 1000''',
          {'unit': scope.unit.id},
        ))
          OpenTransferRequest(
            id: r['id'] as String,
            number: r['number'] as String,
            date: r['date'] as DateTime,
            from: _place(r, 'from'),
            to: _place(r, 'to'),
            requestTo: _meta(r['meta'])['requestTo'] ?? '',
            requestBy: r['by'] as String,
            lines: _lines(r['lines']),
            remarks: r['remarks'] as String?,
          ),
      ]);

  // ── Form ───────────────────────────────────────────────────────────────────

  /// The unit's vehicles, and those typed on earlier transfers and gate passes.
  Future<List<TransferVehicle>> vehicles(SalesScope scope) => SalesAccess.guard(() async {
        final unit = {'unit': scope.unit.id};
        final registered = await _access.q(
          'SELECT "vehicleNumber" AS number, "vehicleName" AS name, "driverEmployeeId"::text AS driver, "driverName" AS driver_name, "driverContact" AS contact, "securityCode" AS code FROM vehicles WHERE "businessUnitId" = @unit::uuid AND "isActive" ORDER BY "vehicleNumber"',
          unit,
        );
        final used = await _access.q(
          '''SELECT DISTINCT ON (trim(meta->>'vehicleNo')) trim(meta->>'vehicleNo') AS number, meta->>'vehicleName' AS name FROM inventory_documents
              WHERE "businessUnitId" = @unit::uuid AND type::text IN ('TRANSFER', 'GATE_PASS') AND trim(coalesce(meta->>'vehicleNo', '')) <> '' ORDER BY trim(meta->>'vehicleNo'), "createdAt" DESC''',
          unit,
        );
        String text(Object? v) => (v as String?) ?? '';
        final known = {for (final v in registered) text(v['number']).toLowerCase()};
        return [
          for (final v in registered)
            TransferVehicle(number: text(v['number']), name: text(v['name']), driverId: v['driver'] as String?, driverName: text(v['driver_name']), contact: text(v['contact']), securityCode: text(v['code'])),
          for (final v in used)
            if (!known.contains(text(v['number']).toLowerCase())) TransferVehicle(number: text(v['number']), name: text(v['name'])),
        ];
      });

  /// The latest goods receipts and production entries that came into [warehouseId].
  Future<({List<TransferSource> grns, List<TransferSource> production})> sources(SalesScope scope, String warehouseId) => SalesAccess.guard(() async {
        final p = {'unit': scope.unit.id, 'wh': warehouseId};
        TransferSource row(Map<String, dynamic> r) =>
            (id: r['id'] as String, number: r['number'] as String, date: r['date'] as DateTime, supplierId: r['supplier_id'] as String?, note: (r['note'] as String?) ?? '');
        final grns = await _access.q(
          '''SELECT g.id::text AS id, g.number, g."receiveDate" AS date, s.id::text AS supplier_id, s.name AS note FROM goods_receipts g JOIN suppliers s ON s.id = g."supplierId"
              WHERE g."businessUnitId" = @unit::uuid AND g."warehouseId" = @wh::uuid AND g.status::text IN ('RECEIVED', 'INSPECTED') ORDER BY g."receiveDate" DESC, g."createdAt" DESC LIMIT 200''',
          p,
        );
        final production = await _access.q(
          '''SELECT e.id::text AS id, e.number, e."productionDate" AS date, NULL::text AS supplier_id, i.name AS note FROM production_entries e JOIN items i ON i.id = e."itemId"
              WHERE e."businessUnitId" = @unit::uuid AND e."outputWarehouseId" = @wh::uuid AND e.status::text = 'POSTED' ORDER BY e."productionDate" DESC, e."createdAt" DESC LIMIT 200''',
          p,
        );
        return (grns: [for (final r in grns) row(r)], production: [for (final r in production) row(r)]);
      });

  /// What came in with a goods receipt (accepted) and a production entry (good units), per item.
  Future<Map<String, double>> sourceItems(SalesScope scope, {String? grnId, String? productionId}) => SalesAccess.guard(() async {
        final qty = <String, double>{};
        void add(List<Map<String, dynamic>> rows) {
          for (final r in rows) {
            final q = _num(r['qty']);
            if (q > 0) qty[r['item'] as String] = round3((qty[r['item']] ?? 0) + q);
          }
        }

        if (grnId != null) {
          add(await _access.q(
            'SELECT l."itemId"::text AS item, l."acceptedQty"::float8 AS qty FROM goods_receipt_lines l JOIN goods_receipts g ON g.id = l."receiptId" WHERE g.id = @id::uuid AND g."businessUnitId" = @unit::uuid AND l."itemId" IS NOT NULL ORDER BY l."lineNo"',
            {'id': grnId, 'unit': scope.unit.id},
          ));
        }
        if (productionId != null) {
          add(await _access.q('SELECT "itemId"::text AS item, "netQty"::float8 AS qty FROM production_entries WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': productionId, 'unit': scope.unit.id}));
        }
        return qty;
      });

  /// What is wrong with [input], or null.
  static String? validate(TransferInput input) {
    if (input.fromId == null) return 'Select the warehouse the stock comes from.';
    if (input.toId == null) return 'Select the warehouse the stock goes to.';
    if (input.toId == input.fromId) return 'Select a different warehouse for the stock to go to.';
    if (input.supplierWise && input.supplier == null) return 'Enter Supplier.';
    if (input.driver == null && input.driverName.trim().isEmpty) return "Select the driver, or type the driver's name.";
    if (input.lines.isEmpty) return 'Add at least one item.';
    if (input.lines.length > 200) return 'A transfer can have at most 200 items.';
    if (input.lines.any((l) => !(round3(l.qty) > 0))) return 'Quantities must be greater than 0.';
    return null;
  }

  static Map<String, String> _metaOf(TransferInput i, String office) {
    final meta = <String, String>{
      if (i.directIn) 'directTransferIn': 'Yes',
      if (i.supplierWise) 'supplierWise': 'Yes',
      'grnNo': i.grn,
      'productionEntry': i.productionEntry,
      if (i.supplierWise && i.supplier != null) ...{'supplier': i.supplier!.name, 'supplierId': i.supplier!.id},
      'vehicleNo': i.vehicleNo,
      if (i.vehicleNo.trim().isNotEmpty) 'vehicleName': i.vehicleName,
      if (i.driver != null) ...{'driver': i.driver!.name, 'driverId': i.driver!.id},
      'driverName': i.driverName,
      'driverPhone': i.driverPhone,
      'securityCode': i.securityCode,
      'officeName': office,
    };
    return {for (final e in meta.entries) if (e.value.trim().isNotEmpty) e.key: _cut(e.value.trim(), 200)};
  }

  // ── Saving ─────────────────────────────────────────────────────────────────

  Future<String> _userName(Query t) async => (await t('SELECT name FROM users WHERE id = @id', {'id': userId})).firstOrNull?['name'] as String? ?? userId;

  /// Sends the stock out and gives the transfer's number.
  Future<({String id, String number})> create(SalesScope scope, TransferInput input) => SalesAccess.guard(() async {
        if (!scope.may('create')) throw SalesException('You do not have permission to create transfers. Ask your administrator for it.');
        final invalid = validate(input);
        if (invalid != null) throw SalesException(invalid);
        // Settled first: if the connection drops and the transaction runs again, a transfer that
        // was already saved is found, so the stock never goes out twice.
        final id = (await _access.one('SELECT gen_random_uuid()::text AS id'))!['id'] as String;
        return _inTx((raw) async {
          final t = _filtered(raw);
          final saved = (await t('SELECT number FROM inventory_documents WHERE id = @id::uuid', {'id': id})).firstOrNull;
          if (saved != null) return (id: id, number: saved['number'] as String);

          final places = {for (final w in await requests.warehouses(t, scope)) w.id: w};
          final from = places[input.fromId], to = places[input.toId];
          if (from == null || to == null) throw SalesException('Warehouse not found.');
          await checkInventoryItems(t, scope, [for (final l in input.lines) l.itemId], [from, to]);

          final by = await _userName(t);
          final number = await inventoryNumber(t, scope, type: 'TRANSFER', prefix: 'TR-', officeName: from.officeName, date: input.date);

          // Locks are taken in the ERP's order (number, warehouses, request), so the two never block each other.
          await lockStock(t, [from.id, if (input.directIn) to.id]);
          final asked = qtyByItem([for (final l in input.lines) (l.itemId, l.qty)]);
          final request = input.requestId == null
              ? null
              : await openStockRequest(t, scope, id: input.requestId!, type: 'TRANSFER_REQUEST', notFound: 'Transfer request not found.', fromId: from.id, toId: to.id, asked: asked);

          final remarks = input.remarks.trim();
          await t(
            '''INSERT INTO inventory_documents (id, "businessUnitId", type, number, "docDate", "warehouseId", "toWarehouseId", "requestId", status, reference, meta, remarks, "createdBy", "completedAt", "updatedAt")
               VALUES (@id::uuid, @unit::uuid, 'TRANSFER', @number, @date::date, @from::uuid, @to::uuid, @request::uuid, @status::text::"InventoryDocStatus", @reference, @meta::text::jsonb, @remarks, @by,
                       CASE WHEN @status::text = 'COMPLETED' THEN now() END, now())''',
            {
              'id': id,
              'unit': scope.unit.id,
              'number': number,
              'date': salesDay(input.date),
              'from': from.id,
              'to': to.id,
              'request': input.requestId,
              'status': input.directIn ? 'COMPLETED' : 'IN_TRANSIT',
              'reference': request?.reference,
              'meta': jsonEncode(_metaOf(input, from.officeName)),
              'remarks': remarks.isEmpty ? null : _cut(remarks, 500),
              'by': _cut(by, 150),
            },
          );
          await t(
            '''INSERT INTO inventory_document_lines (id, "documentId", "lineNo", "itemId", qty, "processedQty", remarks)
               SELECT gen_random_uuid(), @id::uuid, (l->>'no')::int, (l->>'item')::uuid, (l->>'qty')::numeric, (l->>'done')::numeric, l->>'remarks' FROM jsonb_array_elements(@lines::text::jsonb) l''',
            {
              'id': id,
              'lines': jsonEncode([
                for (final (i, l) in input.lines.indexed)
                  {'no': i + 1, 'item': l.itemId, 'qty': round3(l.qty), 'done': input.directIn ? round3(l.qty) : 0, if ((l.remarks ?? '').trim().isNotEmpty) 'remarks': _cut(l.remarks!.trim(), 300)},
              ]),
            },
          );
          await postStock(t, scope, id: id, number: number, date: input.date, by: by, moves: [
            for (final l in input.lines) ...[
              (warehouse: from.id, item: l.itemId, qty: -round3(l.qty), source: 'TRANSFER_OUT'),
              if (input.directIn) (warehouse: to.id, item: l.itemId, qty: round3(l.qty), source: 'TRANSFER_IN'),
            ],
          ]);
          if (request != null) await fulfilRequest(t, request, asked);
          return (id: id, number: number);
        });
      });

  /// Receives a transfer on the way: [received] (by line id) goes into the receiving
  /// warehouse and the rest back to the sending one.
  Future<void> receive(SalesScope scope, StockTransfer transfer, {required DateTime date, required Map<String, double> received}) => SalesAccess.guard(() async {
        if (!scope.may('edit')) throw SalesException('You do not have permission to receive transfers. Ask your administrator for it.');
        if (date.isBefore(DateTime(transfer.date.year, transfer.date.month, transfer.date.day))) throw SalesException('The receive date cannot be before the transfer date.');
        var ran = false;
        await _inTx((raw) async {
          final t = _filtered(raw);
          final p = {'id': transfer.id, 'unit': scope.unit.id};
          final lines = await t('SELECT id::text AS id, "itemId"::text AS item, qty::float8 AS qty FROM inventory_document_lines WHERE "documentId" = @id::uuid ORDER BY "lineNo" FOR NO KEY UPDATE', p);
          await lockStock(t, [?transfer.from.id, ?transfer.to.id]);
          final d = (await t(
            '''SELECT number, status::text AS status, "warehouseId"::text AS from_id, "toWarehouseId"::text AS to_id FROM inventory_documents
                WHERE id = @id::uuid AND type::text = 'TRANSFER' AND "businessUnitId" = @unit::uuid FOR NO KEY UPDATE''',
            p,
          ))
              .firstOrNull;
          if (d == null) throw SalesException('Transfer not found.');
          if (d['status'] != 'IN_TRANSIT') {
            // The first try was saved and only its answer was lost.
            if (ran && d['status'] == 'COMPLETED') return;
            throw SalesException('${d['number']} has already been received.');
          }
          final moves = <StockMove>[];
          for (final l in lines) {
            final sent = _num(l['qty']);
            final qty = round3((received[l['id']] ?? sent).clamp(0, sent).toDouble());
            await t('UPDATE inventory_document_lines SET "processedQty" = @qty::text::numeric WHERE id = @id::uuid', {'id': l['id'], 'qty': '$qty'});
            moves.add((warehouse: d['to_id'] as String, item: l['item'] as String, qty: qty, source: 'TRANSFER_IN'));
            if (sent - qty > 1e-9) moves.add((warehouse: d['from_id'] as String, item: l['item'] as String, qty: round3(sent - qty), source: 'TRANSFER_IN'));
          }
          await postStock(t, scope, id: transfer.id, number: d['number'] as String, date: date, by: await _userName(t), moves: moves);
          await t('UPDATE inventory_documents SET status = \'COMPLETED\', "completedAt" = now(), "updatedAt" = now() WHERE id = @id::uuid', p);
          ran = true;
        });
      });
}
