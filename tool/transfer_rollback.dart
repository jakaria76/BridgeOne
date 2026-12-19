// Transfer (out, against a request, direct in, receive) inside a transaction that is always
// rolled back:
//   dart run tool/transfer_rollback.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/inventory/transfer_api.dart';
import 'package:bridge_one/inventory/transfer_request_api.dart';

class _Rollback implements Exception {}

const _count = '''SELECT (SELECT count(*) FROM inventory_documents)::int AS docs, (SELECT count(*) FROM inventory_document_lines)::int AS lines,
  (SELECT count(*) FROM document_sequences WHERE "docType" LIKE 'INVENTORY%')::int AS sequences, (SELECT count(*) FROM stock_entries)::int AS stock,
  (SELECT sum(qty) FROM stock_entries)::float8 AS qty''';

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final userId = (await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first}))!['id'] as String;
    stdout.writeln('before: ${await db.one(_count)}');
    try {
      await db.inTransaction((q) async {
        final api = TransferApi(db, userId: userId, query: q);
        final scope = await api.scope();
        final o = await api.requests.options(scope);
        final from = o.warehouses.firstWhere((w) => w.name == 'Material WH');
        final to = o.warehouses.firstWhere((w) => w.name == 'PD_Store_Unit-2');
        final stock = await api.requests.stock(scope, from.id);
        final src = await api.sources(scope, from.id);
        stdout.writeln('vehicles ${(await api.vehicles(scope)).map((v) => v.number).join(', ')} · GRNs ${src.grns.length} · production ${src.production.length}');
        final grnItems = await api.sourceItems(scope, grnId: src.grns.first.id);
        stdout.writeln('${src.grns.first.number} (${src.grns.first.note}): $grnItems');
        final items = o.items.where((i) => i.allowedIn(from.id) && i.allowedIn(to.id) && (stock[i.id] ?? 0) >= 20).take(2).toList();
        TransferRequestLine line(TransferItem i, double qty) => TransferRequestLine(itemId: i.id, code: i.code, name: i.name, uom: i.uom, qty: qty);
        Future<void> show(String label) async {
          final a = await api.requests.stock(scope, from.id), b = await api.requests.stock(scope, to.id);
          stdout.writeln('$label: ${[for (final i in items) '${i.code} ${from.name} ${a[i.id]} / ${to.name} ${b[i.id] ?? 0}'].join(' | ')}');
        }

        TransferInput input(List<TransferRequestLine> lines, {bool direct = false, String? request, String? toId, bool driver = true}) => TransferInput(
              date: api.today,
              fromId: from.id,
              toId: toId ?? to.id,
              directIn: direct,
              requestId: request,
              grn: src.grns.first.number,
              vehicleNo: 'DHAKA-1',
              vehicleName: 'Truck',
              driver: driver ? (id: o.employees.first.id, name: o.employees.first.name) : null,
              driverPhone: '01',
              remarks: 'Rollback test',
              lines: lines,
            );
        Future<void> refused(String label, TransferInput i) async {
          try {
            await api.create(scope, i);
            stdout.writeln('NOT refused: $label');
          } on SalesException catch (e) {
            stdout.writeln('refused $label: ${e.message}');
          }
        }

        await show('start');
        await refused('same warehouse', input([line(items[0], 1)], toId: from.id));
        await refused('no driver', input([line(items[0], 1)], driver: false));
        await refused('no lines', input(const []));
        await q('SAVEPOINT s');
        await refused('too much', input([line(items[0], stock[items[0].id]! + 1)]));
        await q('ROLLBACK TO SAVEPOINT s');
        final barred = o.items.where((i) => !i.allowedIn(o.warehouses.firstWhere((w) => w.name == 'Recycle WH').id)).first;
        await refused('barred item', input([line(barred, 1)], toId: o.warehouses.firstWhere((w) => w.name == 'Recycle WH').id));

        // 1. Out, then part received.
        final a = await api.create(scope, input([line(items[0], 10.5), line(items[1], 4)]));
        await show('sent ${a.number}');
        Future<StockTransfer> row(String id) async => (await api.transfers(scope, from: api.today, to: api.today)).firstWhere((t) => t.id == id);
        var t = await row(a.id);
        stdout.writeln('row: received ${t.received} total ${t.total} transit ${t.inTransitQty} ${t.from.label} → ${t.to.label} meta ${t.meta}');
        await api.receive(scope, t, date: api.today, received: {t.lines[0].id: 8.25, t.lines[1].id: 4});
        await show('received');
        t = await row(a.id);
        stdout.writeln('row: received ${t.received} got ${t.receivedQty} back ${t.returnQty}');
        try {
          await api.receive(scope, t, date: api.today, received: const {});
          stdout.writeln('NOT refused: second receive');
        } on SalesException catch (e) {
          stdout.writeln('refused second receive: ${e.message}');
        }

        final back = (await api.returns(scope)).single;
        stdout.writeln('return: ${back.returnNumber} ${back.returnQty} by ${back.receivedBy}; category ${back.lines.first.category}');

        // 2. Direct in.
        final b = await api.create(scope, input([line(items[0], 2)], direct: true));
        await show('direct in ${b.number}');
        stdout.writeln('row: received ${(await row(b.id)).received} got ${(await row(b.id)).receivedQty}');

        // 3. Against a request, in two parts.
        final r = await api.requests.create(
            await api.requests.scope(), TransferRequestInput(date: api.today, expectedDate: api.today, warehouseId: to.id, itemType: 'Inventory Item', requestTo: (id: o.employees.first.id, name: o.employees.first.name), lines: [line(items[0], 5), line(items[1], 3)]));
        await q('SAVEPOINT s');
        await refused('not approved', input([line(items[0], 1)], request: r.id));
        await q('ROLLBACK TO SAVEPOINT s');
        await q('''UPDATE inventory_documents SET status = 'APPROVED', reference = 'SO-X' WHERE id = @id::uuid''', {'id': r.id});
        await q('SAVEPOINT s');
        await refused('over request', input([line(items[0], 6)], request: r.id));
        await q('ROLLBACK TO SAVEPOINT s');
        final c = await api.create(scope, input([line(items[0], 2)], request: r.id));
        final open = (await api.approved(scope)).firstWhere((x) => x.id == r.id);
        stdout.writeln('request ${open.number}: asked ${open.total} sent ${open.processed} open ${open.open} by ${open.requestBy} to ${open.requestTo}');
        await api.create(scope, input([line(items[0], 3), line(items[1], 3)], request: r.id));
        stdout.writeln('request done: still open ${(await api.approved(scope)).any((x) => x.id == r.id)}, ${await q('SELECT status::text AS status FROM inventory_documents WHERE id = @id::uuid', {'id': r.id})}');
        final rc = await row(c.id);
        stdout.writeln('asked: ${rc.lines.first.altRequested} ${rc.lines.first.altUom} on ${rc.requestDate}');
        stdout.writeln('row: request ${rc.requestNumber} by ${rc.requestBy} to ${rc.requestTo}');
        stdout.writeln('ledger: ${(await q('SELECT source::text AS s, qty::float8 AS q, remarks AS r, "postingDate"::text AS d, "createdBy" AS by FROM stock_entries WHERE "sourceId" = @id::uuid ORDER BY qty', {'id': a.id})).join(' ')}');
        stdout.writeln('document: ${(await q('SELECT status::text AS s, reference, "completedAt" IS NOT NULL AS done, jsonb_typeof(meta) AS kind FROM inventory_documents WHERE id = @id::uuid', {'id': c.id})).single}');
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
