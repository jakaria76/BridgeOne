import 'dart:convert';

import '../core/database.dart';
import '../sales/sales_access.dart';
import '../sales/sales_pricing.dart' show round3, salesDay;

/// One signed movement of the stock ledger; [source] is a value of the ERP's StockSource.
typedef StockMove = ({String warehouse, String item, double qty, String source});

/// An approved request, locked, with its lines (id, item, qty, done).
typedef OpenRequest = ({String id, String? reference, List<Map<String, dynamic>> lines});

double _num(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;

String _text(double v) {
  final r = round3(v);
  return r == r.roundToDouble() ? r.toStringAsFixed(0) : '$r';
}

/// SQL: every batch known to have come into a warehouse of @unit (goods receipts, production
/// and opening stock) as wh, item, code, qty, expiry, at. The ERP keeps no stock per batch.
const knownBatches = '''
  SELECT r."warehouseId" AS wh, l."itemId" AS item, trim(coalesce(m.p[1], b.txt)) AS code, coalesce(m.p[2]::numeric, l."acceptedQty") AS qty, NULL::timestamptz AS expiry, r."receiveDate"::timestamptz AS at
    FROM goods_receipt_lines l JOIN goods_receipts r ON r.id = l."receiptId"
    CROSS JOIN LATERAL (SELECT trim(substring(l.remarks FROM 'Batch: ([^|]+)')) AS txt) b
    LEFT JOIN LATERAL regexp_matches(b.txt, '([^,]+) \\((\\d+(?:\\.\\d+)?)\\)', 'g') AS m(p) ON b.txt LIKE '%), %'
   WHERE r."businessUnitId" = @unit::uuid AND r.status::text IN ('RECEIVED', 'INSPECTED')
  UNION ALL
  SELECT e."outputWarehouseId", e."itemId", b."batchNo", b.qty, b."expiryDate", b."mfgDate" FROM production_entry_batches b JOIN production_entries e ON e.id = b."entryId"
   WHERE e."businessUnitId" = @unit::uuid AND e.status::text = 'POSTED'
  UNION ALL
  SELECT s."warehouseId", s."itemId", trim(substring(s.remarks FROM 'Batch: ([^|]+)')), s.qty, NULL, s."postingDate"::timestamptz FROM stock_entries s
   WHERE s."businessUnitId" = @unit::uuid AND s.source::text = 'OPENING' ''';

/// One stock change at a time per warehouse, with the ERP's own lock.
Future<void> lockStock(Query t, Iterable<String> warehouseIds) async {
  for (final id in {...warehouseIds}.toList()..sort()) {
    await t('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@k))', {'k': 'stock:$id'});
  }
}

/// Writes ledger entries (the warehouses are locked); what goes out must be in stock.
Future<void> postStock(Query t, SalesScope scope, {required String id, required String number, required DateTime date, required String by, required List<StockMove> moves}) async {
  final out = <String, Map<String, double>>{};
  for (final m in moves) {
    if (m.qty < 0) (out[m.warehouse] ??= {}).update(m.item, (v) => v - m.qty, ifAbsent: () => -m.qty);
  }
  for (final e in out.entries) {
    final rows = await t(
      '''SELECT i.id::text AS item, i.name, coalesce((SELECT sum(s.qty) FROM stock_entries s WHERE s."warehouseId" = @wh::uuid AND s."itemId" = i.id), 0)::float8 AS qty
           FROM items i WHERE i.id::text = ANY(@ids::text[])''',
      {'wh': e.key, 'ids': e.value.keys.toList()},
    );
    final short = [
      for (final r in rows)
        if (round3(_num(r['qty'])) + 1e-9 < e.value[r['item']]!) '${r['name']} (need ${_text(e.value[r['item']]!)}, in stock ${_text(_num(r['qty']))})',
    ];
    if (short.isNotEmpty) throw SalesException('Not enough stock in the warehouse: ${short.join('; ')}.');
  }
  await t(
    '''INSERT INTO stock_entries (id, "businessUnitId", "warehouseId", "itemId", qty, source, "sourceId", "postingDate", remarks, "createdBy")
       SELECT gen_random_uuid(), @unit::uuid, (m->>'wh')::uuid, (m->>'item')::uuid, (m->>'qty')::numeric, (m->>'source')::"StockSource", @id::uuid, @date::date, @number, @by
         FROM jsonb_array_elements(@moves::text::jsonb) m''',
    {
      'unit': scope.unit.id,
      'id': id,
      'date': salesDay(date),
      'number': number,
      'by': by.length > 100 ? by.substring(0, 100) : by,
      'moves': jsonEncode([for (final m in moves) if (m.qty.abs() > 1e-9) {'wh': m.warehouse, 'item': m.item, 'qty': round3(m.qty), 'source': m.source}]),
    },
  );
}

/// The quantity of each item over [lines].
Map<String, double> qtyByItem(Iterable<(String, double)> lines) {
  final qty = <String, double>{};
  for (final (item, q) in lines) {
    qty[item] = round3((qty[item] ?? 0) + q);
  }
  return qty;
}

/// The approved request [id] of [type], locked, after checking that it covers [asked] for the
/// same warehouses. [toId] counts only for a transfer.
Future<OpenRequest> openStockRequest(Query t, SalesScope scope, {required String id, required String type, required String notFound, required String? fromId, String? toId, required Map<String, double> asked}) async {
  final r = (await t(
    '''SELECT number, status::text AS status, reference, "warehouseId"::text AS from_id, "toWarehouseId"::text AS to_id FROM inventory_documents
        WHERE id = @id::uuid AND type::text = @type AND "businessUnitId" = @unit::uuid FOR NO KEY UPDATE''',
    {'id': id, 'type': type, 'unit': scope.unit.id},
  ))
      .firstOrNull;
  if (r == null) throw SalesException(notFound);
  final number = r['number'];
  if (r['status'] != 'APPROVED') throw SalesException('Request $number is not approved or is already completed.');
  // A request without a sending warehouse may be fulfilled from any warehouse.
  if ((r['from_id'] != null && r['from_id'] != fromId) || (type == 'TRANSFER_REQUEST' && r['to_id'] != toId)) throw SalesException('Request $number is for different warehouses.');
  final lines = await t('SELECT id::text AS id, "itemId"::text AS item, qty::float8 AS qty, "processedQty"::float8 AS done FROM inventory_document_lines WHERE "documentId" = @id::uuid ORDER BY "lineNo"', {'id': id});
  final open = qtyByItem([for (final l in lines) (l['item'] as String, _num(l['qty']) - _num(l['done']))]);
  for (final e in asked.entries) {
    if (!open.containsKey(e.key)) throw SalesException('An item is not on request $number.');
    if (e.value > open[e.key]! + 1e-9) throw SalesException('More than requested on $number (open ${_text(open[e.key]!)}).');
  }
  return (id: id, reference: r['reference'] as String?, lines: lines);
}

/// Takes what was issued back off request [id], which opens again when it was completed.
/// Gives its reference.
Future<String?> reopenRequest(Query t, SalesScope scope, String id, Map<String, double> returned) async {
  final r = (await t('SELECT reference FROM inventory_documents WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid FOR NO KEY UPDATE', {'id': id, 'unit': scope.unit.id})).firstOrNull;
  if (r == null) throw SalesException('Requisition not found.');
  final lines = await t('SELECT id::text AS id, "itemId"::text AS item, "processedQty"::float8 AS done FROM inventory_document_lines WHERE "documentId" = @id::uuid ORDER BY "lineNo" DESC', {'id': id});
  final left = {...returned};
  for (final l in lines) {
    final item = l['item'] as String, done = _num(l['done']);
    final back = round3((left[item] ?? 0) < done ? left[item] ?? 0 : done);
    if (back <= 0) continue;
    await t('UPDATE inventory_document_lines SET "processedQty" = "processedQty" - @back::text::numeric WHERE id = @id::uuid', {'id': l['id'], 'back': '$back'});
    left[item] = left[item]! - back;
  }
  await t('''UPDATE inventory_documents SET status = 'APPROVED', "completedAt" = NULL, "updatedAt" = now() WHERE id = @id::uuid AND status::text = 'COMPLETED' ''', {'id': id});
  return r['reference'] as String?;
}

/// Counts what was sent or issued on the request's lines and completes it when nothing is left.
Future<void> fulfilRequest(Query t, OpenRequest request, Map<String, double> asked) async {
  final left = {...asked};
  for (final l in request.lines) {
    final item = l['item'] as String, open = _num(l['qty']) - _num(l['done']);
    final take = round3((left[item] ?? 0) < open ? left[item] ?? 0 : open);
    if (take <= 0) continue;
    await t('UPDATE inventory_document_lines SET "processedQty" = "processedQty" + @take::text::numeric WHERE id = @id::uuid', {'id': l['id'], 'take': '$take'});
    left[item] = left[item]! - take;
  }
  await t(
    '''UPDATE inventory_documents SET status = 'COMPLETED', "completedAt" = now(), "updatedAt" = now()
        WHERE id = @id::uuid AND NOT EXISTS (SELECT 1 FROM inventory_document_lines WHERE "documentId" = @id::uuid AND "processedQty" < qty)''',
    {'id': request.id},
  );
}
