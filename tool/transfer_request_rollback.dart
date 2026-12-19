// Transfer Request inside a transaction that is always rolled back:
//   dart run tool/transfer_request_rollback.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/inventory/transfer_request_api.dart';

class _Rollback implements Exception {}

const _count = '''SELECT (SELECT count(*) FROM inventory_documents)::int AS docs, (SELECT count(*) FROM inventory_document_lines)::int AS lines,
  (SELECT count(*) FROM document_sequences WHERE "docType" LIKE 'INVENTORY%')::int AS sequences, (SELECT count(*) FROM stock_entries)::int AS stock''';

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final userId = (await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first}))!['id'] as String;
    stdout.writeln('before: ${await db.one(_count)}');
    try {
      await db.inTransaction((q) async {
        final api = TransferRequestApi(db, userId: userId, query: q);
        final scope = await api.scope();
        final o = await api.options(scope);
        stdout.writeln('${scope.unit.name}: offices ${o.offices.map((x) => x.name).join(', ')} · warehouses ${o.warehouses.length} · items ${o.items.length} (batch ${o.items.where((i) => i.batch).length}) · employees ${o.employees.length} · orders ${o.salesOrders.length} · suppliers ${o.suppliers.length}');
        final wh = o.warehouses.firstWhere((w) => o.items.where((i) => i.allowedIn(w.id)).length >= 2);
        stdout.writeln('people ${(await api.people(scope)).length}');
        final stock = await api.stock(scope, wh.id);
        final items = o.items.where((i) => i.allowedIn(wh.id)).take(2).toList();
        stdout.writeln('warehouse ${wh.name}: ${stock.length} items moved, ${o.items.where((i) => i.allowedIn(wh.id)).length} allowed; first ${items.map((i) => '${i.code} ${i.category}/${i.subCategory}/${i.minorCategory} stock ${stock[i.id] ?? 0}').join(' | ')}');
        TransferRequestLine line(TransferItem i, double qty, {String? remarks}) => TransferRequestLine(itemId: i.id, code: i.code, name: i.name, uom: i.uom, qty: qty, remarks: remarks);
        TransferRequestInput input({List<TransferRequestLine>? lines, bool noWarehouse = false, bool full = true}) => TransferRequestInput(
              date: api.today,
              expectedDate: api.today,
              warehouseId: noWarehouse ? null : wh.id,
              itemType: 'Inventory Item',
              requestTo: full && o.employees.isNotEmpty ? (id: o.employees.first.id, name: o.employees.first.name) : null,
              salesOrder: full ? o.salesOrders.firstOrNull : null,
              remarks: full ? 'Rollback "test"' : '',
              lines: lines ?? [line(items[0], 12.345, remarks: 'Batch: X'), line(items[1], 3)],
            );
        final barred = o.items.where((i) => !i.allowedIn(wh.id)).firstOrNull;
        for (final (label, i) in [
          ('no warehouse', input(noWarehouse: true)),
          ('no lines', input(lines: const [])),
          ('zero qty', input(lines: [line(items[0], 0)])),
          if (barred != null) ('barred item', input(lines: [line(barred, 1)])),
        ]) {
          try {
            await api.create(scope, i);
            stdout.writeln('NOT refused: $label');
          } on SalesException catch (e) {
            stdout.writeln('refused $label: ${e.message}');
          }
        }
        final a = await api.create(scope, input());
        final b = await api.create(scope, input(full: false));
        stdout.writeln('created ${a.number}, ${b.number}');
        stdout.writeln('row: ${(await q('SELECT type::text, status::text, "docDate"::text, "expectedDate"::text, "warehouseId"::text, reference, jsonb_typeof(meta::jsonb) AS kind, meta::text AS meta, remarks, "createdBy" FROM inventory_documents WHERE id = @id::uuid', {'id': a.id})).single}');
        Future<TransferRequest> row() async => (await api.list(scope, from: api.today, to: api.today)).firstWhere((r) => r.id == a.id);
        void show(String label, TransferRequest r) => stdout.writeln('$label: ${r.status} qty ${r.qty} out ${r.outQty} in ${r.inQty} left ${r.remaining} · ${r.office}/${r.warehouse} to "${r.requestTo}" SO ${r.salesOrder} by ${r.createdBy} · lines ${r.lines.map((l) => '${l.code} ${l.qty} ${l.remarks}').join(', ')}');
        show('new', await row());
        Future<void> set(String sql) => q(sql, {'id': a.id});
        await set('UPDATE inventory_documents SET "reviewComment" = \'Stage 1\' WHERE id = @id::uuid');
        show('stage signed', await row());
        await set('UPDATE inventory_documents SET status = \'APPROVED\' WHERE id = @id::uuid');
        show('approved', await row());
        await set('UPDATE inventory_document_lines SET "processedQty" = 5 WHERE "documentId" = @id::uuid AND "lineNo" = 1');
        show('partly sent', await row());
        await set('UPDATE inventory_documents SET status = \'COMPLETED\' WHERE id = @id::uuid');
        show('completed', await row());
        throw _Rollback();
      });
    } on _Rollback {
      stdout.writeln('rolled back');
    }
    stdout.writeln('after:  ${await db.one(_count)}');
  } finally {
    await db.close();
  }
}
