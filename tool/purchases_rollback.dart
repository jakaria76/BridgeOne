// Purchases (Inventory › Purchase Receive) inside a transaction that is always rolled back:
//   dart run tool/purchases_rollback.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/inventory/purchases_api.dart';

class _Rollback implements Exception {}

const _counts = '''SELECT (SELECT count(*)::int FROM goods_receipts) AS receipts, (SELECT count(*)::int FROM goods_receipt_lines) AS lines, (SELECT count(*)::int FROM purchase_orders) AS orders,
  (SELECT count(*)::int FROM purchase_returns) AS returns, (SELECT count(*)::int FROM stock_entries) AS stock, (SELECT SUM(qty)::float8 FROM stock_entries) AS qty,
  (SELECT SUM("lastNumber")::int FROM document_sequences) AS numbers, (SELECT SUM(balance)::float8 FROM suppliers) AS owed, (SELECT SUM(mrp)::float8 FROM items) AS mrp, (SELECT SUM("purchasePrice")::float8 FROM items) AS cost''';

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final before = '${await db.one(_counts)}';
    final userId = (await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first}))!['id'] as String;
    try {
      await db.inTransaction((q) async {
        final api = PurchasesApi(db, userId: userId, query: q);
        final scope = await api.scope();
        final rows = await api.list(scope);
        stdout.writeln('${scope.unit.name}: ${rows.all.length} purchases, ${rows.unretailed.length} un-retailed today');
        final o = await api.options(scope);
        stdout.writeln(
          '${o.suppliers.length} suppliers · ${o.items.length} items · ${o.categories.length} departments · types ${o.types} · last warehouse ${o.warehouses.where((w) => w.id == o.warehouseId).firstOrNull?.name} · may return ${o.mayReturn} price ${o.mayPrice}',
        );

        final raw = o.byCode('rm 00563')!, sold = o.items.firstWhere((i) => i.sellable && i.retail == 0);
        Future<void> snap(String label) async => stdout.writeln(
              '$label: ${(await q(
                '''SELECT (SELECT SUM(qty)::float8 FROM stock_entries WHERE "itemId" = @i::uuid AND "warehouseId" = @w::uuid) AS stock, (SELECT "purchasePrice"::float8 FROM items WHERE id = @i::uuid) AS cost,
                      (SELECT mrp::float8 FROM items WHERE id = @s::uuid) AS mrp, (SELECT balance::float8 FROM suppliers WHERE id = @p::uuid) AS owed''',
                {'i': raw.id, 'w': o.warehouseId, 's': sold.id, 'p': o.suppliers.first.id},
              )).single}',
            );
        await snap('before');
        PurchaseInput input({List<PurchaseLine> lines = const [], List<PurchaseLine> returns = const []}) =>
            PurchaseInput(supplierId: o.suppliers.first.id, warehouseId: o.warehouseId, date: api.today, invoice: 'INV-1', challan: 'CH-1', lines: lines, returns: returns);
        final made = input(
          lines: [PurchaseLine(item: raw, cases: 2, unitsPerCase: 12, caseCost: 100, caseDiscount: 4), PurchaseLine(item: sold, cases: 10, caseCost: 5)],
          returns: [PurchaseLine(item: raw, cases: 1, caseCost: 8)],
        );
        final saved = await api.save(scope, made);
        stdout.writeln('saved $saved · total ${made.total} return ${made.returnTotal}');
        await snap('after');
        var now = await api.list(scope);
        final g = now.all.firstWhere((x) => x.number == saved.receipt);
        stdout.writeln('${g.number} ${g.statusLabel} direct ${g.direct} qty ${g.accepted} total ${g.total} invoice ${g.supplierInvoice} lines ${[for (final l in g.lines) '${l.code} ${l.accepted} × ${l.rate} = ${l.total} (${l.remarks})']}');
        stdout.writeln('un-retailed now ${[for (final r in now.unretailed) r.number]}');
        await api.setRetail(scope, sold.id, 7.5);
        now = await api.list(scope);
        stdout.writeln('after the price ${now.prices[sold.id]}: un-retailed ${now.unretailed.length}');

        await q('SAVEPOINT s');
        try {
          await api.save(scope, input(returns: [PurchaseLine(item: sold, cases: 99999999, caseCost: 1)]));
          stdout.writeln('NOT refused: return over stock');
        } on SalesException catch (e) {
          stdout.writeln('refused: ${e.message}');
        }
        await q('ROLLBACK TO SAVEPOINT s');
        await api.cancel(scope, g);
        await snap('cancelled');
        throw _Rollback();
      });
    } on _Rollback {
      stdout.writeln('rolled back');
    }
    final after = '${await db.one(_counts)}';
    stdout.writeln(before == after ? 'unchanged: $after' : 'CHANGED\n$before\n$after');
  } finally {
    await db.close();
  }
}
