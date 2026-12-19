// Purchase Return inside a transaction that is always rolled back:
//   dart run tool/purchase_return_rollback.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/purchase/return_api.dart';

class _Rollback implements Exception {}

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final user = await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first});
    final userId = user!['id'] as String;
    try {
      await db.inTransaction((q) async {
        final api = PurchaseReturnApi(db, userId: userId, query: q);
        final scope = await api.scope();
        final from = DateTime(2020);
        final received = await api.receivedList(scope, from: from);
        stdout.writeln('received list ${received.length}: ${received.take(3).map((r) => '${r.receipt.number} left ${r.lines.map((l) => l.left).toList()} returned ${r.returnedValue}').join(' | ')}');
        stdout.writeln('returns ${(await api.list(scope, from: from)).length}');

        // A fresh receipt (with charges) to return from.
        final rs = api.receipts;
        final po = (await rs.approvedOrders(await rs.scope(), from: from)).first;
        final line = po.lines.firstWhere((l) => l.outstanding >= 3);
        final g = await rs.receive(await rs.scope(), po.id, ReceiveInput(date: api.today, labour: 100, lines: [ReceiveLine(orderLineId: line.id!, received: 3)]));
        Future<Map<String, dynamic>> snap() async => (await q(
              '''SELECT (SELECT balance::float8 FROM suppliers WHERE id = @s::uuid) AS bal,
                        (SELECT COALESCE(SUM(qty), 0)::float8 FROM stock_entries WHERE "itemId" = @i::uuid AND "warehouseId" = @w::uuid) AS stock''',
              {'s': po.supplierId, 'i': line.itemId, 'w': po.warehouseId},
            ))
                .single;
        ReturnableReceipt src() => throw StateError('');
        Future<ReturnableReceipt> source() async => (await api.receivedList(scope)).firstWhere((r) => r.receipt.id == g.id, orElse: src);
        var s = await source();
        stdout.writeln('received ${g.number}: total ${s.receipt.total} line rate ${s.lines.first.line.rate} left ${s.lines.first.left} → ${await snap()}');

        // With the "Purchase Return" approval stage the return waits.
        final a = await api.create(scope, receiptId: g.id, date: api.today, remarks: 'Damaged', lines: [ReturnInputLine(itemId: line.itemId, code: line.code, qty: 1)]);
        stdout.writeln('return ${a.number} ${a.status} → ${await snap()} · left ${(await source()).lines.first.left}');
        await api.cancel(scope, a.id, comment: 'test');
        stdout.writeln('cancelled pending → ${(await api.list(scope, receiptId: g.id)).first.statusLabel}');

        // Without the stage the goods leave at once.
        await q('''UPDATE approval_pipelines SET feature = 'Purchase Return (test off)' WHERE feature = 'Purchase Return' ''');
        final b = await api.create(scope, receiptId: g.id, date: api.today, lines: [ReturnInputLine(itemId: line.itemId, code: line.code, qty: 1)]);
        s = await source();
        stdout.writeln('partial ${b.number} ${b.status}: returned value ${s.returnedValue} left ${s.lines.first.left} → ${await snap()}');
        for (final (label, fn) in [
          ('over', () => api.create(scope, receiptId: g.id, date: api.today, lines: [ReturnInputLine(itemId: line.itemId, code: line.code, qty: 5)])),
          ('before receipt', () => api.create(scope, receiptId: g.id, date: api.today.subtract(const Duration(days: 400)), lines: [ReturnInputLine(itemId: line.itemId, code: line.code, qty: 1)])),
          ('nothing', () => api.create(scope, receiptId: g.id, date: api.today, lines: const [])),
        ]) {
          try {
            await fn();
            stdout.writeln('NOT refused: $label');
          } on SalesException catch (e) {
            stdout.writeln('refused $label: ${e.message}');
          }
        }
        final c = await api.create(scope, receiptId: g.id, date: api.today, lines: [for (final l in s.lines) ReturnInputLine(itemId: l.line.itemId, code: l.line.code, qty: l.left)]);
        final full = (await api.list(scope, receiptId: g.id)).firstWhere((r) => r.id == c.id);
        s = await source();
        stdout.writeln('full ${c.number}: amount ${full.amount} (lines ${full.lines.map((l) => '${l.qty}×${l.rate}').join(',')}) returned value ${s.returnedValue} of ${s.receipt.total} · pending ${s.receipt.pending} → ${await snap()}');
        try {
          await rs.reverse(await rs.scope(), g.id);
          stdout.writeln('NOT refused: reverse receipt with returns');
        } on SalesException catch (e) {
          stdout.writeln('refused reverse receipt: ${e.message}');
        }
        await api.cancel(scope, c.id);
        stdout.writeln('cancelled full → ${await snap()} left ${(await source()).lines.first.left}');

        // Without a receipt.
        final o = await rs.orders.options(scope);
        final wh = po.warehouseId!;
        final d = await api.create(scope, warehouseId: wh, supplierId: po.supplierId, date: api.today, remarks: 'No ref', lines: [ReturnInputLine(itemId: line.itemId, qty: 1, rate: 99)]);
        final dr = (await api.list(scope)).firstWhere((r) => r.id == d.id);
        stdout.writeln('w/o ref ${d.number} ${d.status}: ${dr.receiptNumber ?? 'Direct Return'} amount ${dr.amount} → ${await snap()}');
        final st = await api.warehouseStock(scope, wh);
        stdout.writeln('warehouse stock: ${st.length} items · this item ${st[line.itemId]}');
        final v = await api.create(scope, warehouseId: wh, supplierId: po.supplierId, date: api.today, lines: [ReturnInputLine(itemId: line.itemId, qty: 2, rate: 105)]);
        stdout.writeln('with VAT (100 + 5%): ${(await api.list(scope)).firstWhere((r) => r.id == v.id).amount}');
        try {
          await api.create(scope, warehouseId: wh, supplierId: po.supplierId, date: api.today, lines: [ReturnInputLine(itemId: o.items.last.id, qty: 99999, rate: 1)]);
          stdout.writeln('NOT refused: no stock');
        } on SalesException catch (e) {
          stdout.writeln('refused no stock: ${e.message}');
        }
        throw _Rollback();
      });
    } on _Rollback {
      stdout.writeln('rolled back');
    }
    stdout.writeln('after: returns ${(await db.one('SELECT count(*)::int AS n FROM purchase_returns'))!['n']} · receipts ${(await db.one('SELECT count(*)::int AS n FROM goods_receipts'))!['n']} · pipeline ${(await db.one('''SELECT count(*)::int AS n FROM approval_pipelines WHERE feature = 'Purchase Return' '''))!['n']}');
  } finally {
    await db.close();
  }
}
