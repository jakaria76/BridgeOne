// Stock Adjustment and Dispose inside a transaction that is always rolled back:
//   dart run tool/adjustment_rollback.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/inventory/adjustment_api.dart';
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
        final api = AdjustmentApi(db, userId: userId, query: q);
        final scope = await api.scope();
        final o = await api.options(scope);
        final w = o.base.warehouses.firstWhere((w) => w.name == 'Material WH');
        final stock = await api.requests.stock(scope, w.id);
        final items = o.base.items.where((i) => i.allowedIn(w.id) && (stock[i.id] ?? 0) >= 5).take(2).toList();
        stdout.writeln('expense accounts ${o.accounts.length} · reasons ${o.reasons}');
        AdjustmentLine line(TransferItem i, double change, {double off = 0}) => AdjustmentLine(item: i, system: stock[i.id]! + off, physical: stock[i.id]! + off + change, reason: 'Rollback test');
        AdjustmentInput input(bool dispose, List<AdjustmentLine> lines) => AdjustmentInput(dispose: dispose, date: api.today, warehouseId: w.id, gl: dispose ? o.accounts.first : null, lines: lines);
        stdout.writeln('saved ${await api.create(scope, input(false, [line(items[0], 2.5), line(items[1], -3)]))}');
        stdout.writeln('saved ${await api.create(scope, input(true, [line(items[0], -1)]))}');
        try {
          await api.create(scope, input(false, [line(items[0], 1, off: 1)]));
          stdout.writeln('NOT refused: old stock');
        } on SalesException catch (e) {
          stdout.writeln('refused: ${e.message}');
        }
        for (final a in await api.list(scope, from: api.today, to: api.today)) {
          stdout.writeln('${a.number} ${a.typeName} ${a.status} ${a.warehouse} ${a.office} ${a.disposeGl} ${a.lines.map((l) => '${l.code} ${l.qty} (${l.remarks})').join(', ')}');
        }
        stdout.writeln('reasons now ${(await api.options(scope)).reasons}');
        stdout.writeln('inside: ${(await q(_count)).single}');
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
