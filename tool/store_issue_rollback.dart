// Store Issue (against a requisition, direct, production order, delete) inside a transaction that is
// always rolled back:
//   dart run tool/store_issue_rollback.dart <phone>
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/inventory/store_issue_api.dart';
import 'package:bridge_one/inventory/store_requisition_api.dart';
import 'package:bridge_one/inventory/transfer_request_api.dart';

class _Rollback implements Exception {}

const _count = '''SELECT (SELECT count(*) FROM inventory_documents)::int AS docs, (SELECT count(*) FROM inventory_document_lines)::int AS lines,
  (SELECT count(*) FROM document_sequences WHERE "docType" LIKE 'INVENTORY%')::int AS sequences, (SELECT count(*) FROM stock_entries)::int AS stock, (SELECT count(*) FROM accounts_attachments)::int AS files,
  (SELECT sum(qty) FROM stock_entries)::float8 AS qty, (SELECT coalesce(sum("issueQty"), 0) FROM production_order_materials)::float8 AS issued''';

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final userId = (await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first}))!['id'] as String;
    stdout.writeln('before: ${await db.one(_count)}');
    try {
      await db.inTransaction((q) async {
        final api = StoreIssueApi(db, userId: userId, query: q);
        final scope = await api.scope();
        final o = await api.options(scope);
        stdout.writeln('expense heads ${o.expenseHeads.length} · costs ${o.costs.length} · approved ${(await api.approved(scope)).length} · issued ${(await api.issued(scope)).length}');
        final base = o.base.base;
        final wh = base.warehouses.firstWhere((w) => w.name == 'Material WH');
        final stock = await api.stock(scope, wh.id);
        final items = base.items.where((i) => i.allowedIn(wh.id) && (stock[i.id] ?? 0) > 20).take(2).toList();
        TransferRequestLine line(TransferItem i, double qty) => TransferRequestLine(itemId: i.id, code: i.code, name: i.name, uom: i.uom, qty: qty);
        final e = base.employees.first;
        Future<void> refused(String label, Future<Object?> Function() run) async {
          try {
            await run();
            stdout.writeln('NOT refused: $label');
          } on SalesException catch (x) {
            stdout.writeln('refused $label: ${x.message}');
          }
        }

        final number = await api.requisitions.create(
          scope,
          StoreRequisitionInput(date: api.today, expectedDate: api.today, forType: 'Employee', party: (id: e.id, name: e.name), warehouseId: wh.id, remarks: 'Rollback test', lines: [line(items[0], 10), line(items[1], 5)]),
        );
        final asked = (await api.requisitions.list(scope)).firstWhere((r) => r.number == number);
        StoreIssueInput against(StoreRequisition r, List<TransferRequestLine> lines) => StoreIssueInput.against(r, date: api.today, issueType: 'Production', receiveBy: (id: e.id, name: e.name), lines: lines);
        await refused('not approved', () => api.create(scope, against(asked, [line(items[0], 1)])));

        // A production order for the requisition's reference, if there is one with materials.
        final order = (await q('SELECT o.id::text AS id, o.number FROM production_orders o WHERE o."businessUnitId" = @u::uuid AND EXISTS (SELECT 1 FROM production_order_materials m WHERE m."orderId" = o.id) LIMIT 1', {'u': scope.unit.id})).firstOrNull;
        if (order != null) {
          await q('UPDATE production_order_materials SET "itemId" = @i::uuid WHERE id = (SELECT id FROM production_order_materials WHERE "orderId" = @o::uuid ORDER BY "lineNo" DESC LIMIT 1)', {'i': items[0].id, 'o': order['id']});
        }
        await q('''UPDATE inventory_documents SET status = 'APPROVED', reference = @r WHERE id = @id::uuid''', {'id': asked.id, 'r': order?['number'] ?? 'PRO-NONE'});

        Future<StoreRequisition?> open() async => (await api.approved(scope)).where((r) => r.number == number).firstOrNull;
        Future<double> have(TransferItem i) async => (await api.stock(scope, wh.id))[i.id] ?? 0;
        final was = await have(items[0]);
        await refused('too many', () => api.create(scope, against(asked, [line(items[0], 10.5)])));
        final first = await api.create(scope, against((await open())!, [line(items[0], 4.125)]));
        stdout.writeln('$first: stock $was -> ${await have(items[0])}; open ${(await open())!.lines.map((l) => l.openQty).join(', ')}');
        stdout.writeln(order == null ? 'no production order to check' : 'order materials issued ${(await q('SELECT sum("issueQty")::float8 AS q FROM production_order_materials WHERE "orderId" = @o::uuid', {'o': order['id']})).single['q']}');
        final second = await api.create(scope, against((await open())!, [line(items[0], 5.875), line(items[1], 5)]));
        stdout.writeln('$second: still open ${await open() != null} · requisition ${(await api.requisitions.list(scope)).firstWhere((r) => r.number == number).status}');
        await refused('completed', () => api.create(scope, against(asked, [line(items[0], 1)])));

        StoreIssueInput direct(double qty) => StoreIssueInput.direct(
              date: api.today,
              createDate: api.today,
              forType: 'Department',
              party: (id: o.base.departments.first, name: o.base.departments.first),
              warehouseId: wh.id,
              issueFor: o.expenseHeads.firstOrNull ?? (id: 'none', name: 'none'),
              remarks: 'Direct',
              lines: [line(items[1], qty)],
            );
        await refused('more than in stock', () => api.create(scope, direct(99999999)));
        await api.create(scope, direct(2));
        final known = (await q('SELECT r."warehouseId"::text AS wh, l."itemId"::text AS item FROM goods_receipt_lines l JOIN goods_receipts r ON r.id = l."receiptId" WHERE r."businessUnitId" = @u::uuid AND l.remarks LIKE \'%Batch: %\' LIMIT 3', {'u': scope.unit.id}));
        for (final k in known) {
          stdout.writeln('batches: ${await api.batches(scope, k['wh'] as String, k['item'] as String)}');
        }
        // The attachment row, as if the file had been uploaded.
        final file = IssueFile.of('slip.png', Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, ...List.filled(20, 0)]))..uploadedAs = '00000000-0000-4000-8000-000000000001';
        final third = await api.create(scope, StoreIssueInput.direct(date: api.today, createDate: api.today, forType: 'Employee', party: (id: e.id, name: e.name), warehouseId: wh.id, issueFor: (id: 'none', name: 'none'), file: file, lines: [TransferRequestLine(itemId: items[1].id, code: '', name: '', uom: '', qty: 1, remarks: batchRemark([(code: 'A', qty: 0.5), (code: 'B', qty: 0.5)]))]));
        stdout.writeln('$third: ${await q('SELECT "storageKey", "originalName", size FROM accounts_attachments WHERE id = @id::uuid', {'id': file.uploadedAs})}');

        final all = await api.issued(scope);
        StoreIssue of(String n) => all.firstWhere((i) => i.number == n);
        final viewer = SalesScope(unit: scope.unit, offices: scope.offices, officeAccess: scope.officeAccess, area: scope.area, actions: const {'view'});
        await refused('delete without permission', () => api.delete(viewer, of(second)));
        if (!scope.may('delete')) stdout.writeln('this login may not delete: checked with the permission added');
        final remover = SalesScope(unit: scope.unit, offices: scope.offices, officeAccess: scope.officeAccess, area: scope.area, actions: const {'view', 'create', 'delete'});
        await api.delete(remover, of(second));
        stdout.writeln('$second deleted: stock ${await have(items[0])}; open ${(await open())!.lines.map((l) => l.openQty).join(', ')}');
        await refused('delete twice', () => api.delete(remover, of(second)));
        await api.delete(remover, of(first));
        stdout.writeln('$first deleted: stock ${await have(items[0])} (was $was); open ${(await open())!.lines.map((l) => l.openQty).join(', ')}');
        for (final i in await api.issued(scope)) {
          stdout.writeln('${i.number} req ${i.requisition.isEmpty ? 'Direct' : i.requisition} ref ${i.reference} ${i.forType} ${i.office}/${i.warehouse} qty ${i.qty}${i.cancelled ? ' CANCELLED' : ''} remarks ${i.remarks} batches ${batchesOf(i.lines.first.remarks, i.lines.first.qty)} meta ${i.meta.keys.toList()}');
        }
        stdout.writeln('ledger: ${await q('SELECT qty::float8 AS qty, remarks FROM stock_entries WHERE source::text = \'STORE_ISSUE\' ORDER BY remarks')}');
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
