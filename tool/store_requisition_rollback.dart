// Store Requisition (create, edit, review, summary) inside a transaction that is always
// rolled back:
//   dart run tool/store_requisition_rollback.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/inventory/store_requisition_api.dart';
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
        final api = StoreRequisitionApi(db, userId: userId, query: q);
        final scope = await api.scope();
        final o = await api.options(scope);
        stdout.writeln('departments ${o.departments.length} · projects ${o.projects.length} · me ${o.me != null} · office ${o.myOfficeId != null} · list ${(await api.list(scope)).length}');
        final wh = o.base.warehouses.firstWhere((w) => w.name == 'Material WH');
        final items = o.base.items.where((i) => i.allowedIn(wh.id)).take(3).toList();
        TransferRequestLine line(TransferItem i, double qty) => TransferRequestLine(itemId: i.id, code: i.code, name: i.name, uom: i.uom, qty: qty);
        final e = o.base.employees.first;
        StoreRequisitionInput input({String type = 'Employee', RequisitionParty? party, String? warehouse, List<TransferRequestLine>? lines}) => StoreRequisitionInput(
              date: api.today,
              expectedDate: api.today,
              forType: type,
              party: party ?? (id: e.id, name: e.name),
              warehouseId: warehouse ?? wh.id,
              remarks: 'Rollback "test"',
              lines: lines ?? [line(items[0], 12.345), line(items[1], 3)],
            );
        Future<void> refused(String label, Future<Object?> Function() run) async {
          try {
            await run();
            stdout.writeln('NOT refused: $label');
          } on SalesException catch (x) {
            stdout.writeln('refused $label: ${x.message}');
          }
        }

        final number = await api.create(scope, input());
        Future<StoreRequisition> row() async => (await api.list(scope)).firstWhere((r) => r.number == number);
        var r = await row();
        stdout.writeln('${r.number} ${r.status} ${r.forType}:${r.forId == e.id} ${r.office}/${r.warehouse} lines ${r.lines.map((l) => '${l.code} ${l.qty} ${l.category}').join(', ')} editable ${r.editable}');

        await api.update(scope, r, input(type: 'Department', party: (id: o.departments.first, name: o.departments.first), lines: [line(items[2], 7)]));
        r = await row();
        stdout.writeln('edited: ${r.forType} named ${r.forName == o.departments.first} lines ${r.lines.map((l) => '${l.code} ${l.qty}').join(', ')} meta ${(await q('SELECT meta::text AS m FROM inventory_documents WHERE id = @id::uuid', {'id': r.id})).single}');
        final barred = o.base.items.firstWhere((i) => !i.allowedIn(o.base.warehouses.firstWhere((w) => w.name == 'Recycle WH').id));
        await refused('barred item', () => api.create(scope, input(warehouse: o.base.warehouses.firstWhere((w) => w.name == 'Recycle WH').id, lines: [line(barred, 1)])));

        await q('''UPDATE inventory_documents SET status = 'APPROVED' WHERE id = @id::uuid''', {'id': r.id});
        await refused('edit after approval', () => api.update(scope, r, input()));
        await q('UPDATE inventory_document_lines SET "processedQty" = 2 WHERE "documentId" = @id::uuid', {'id': r.id});
        r = await row();
        stdout.writeln('approved: ${r.status} editable ${r.editable} open ${r.lines.first.openQty}');
        stdout.writeln('summary: ${StoreRequisitionApi.summary(await api.list(scope), from: api.today, to: api.today, officeId: wh.officeId)}');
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
