// Runs every Inventory Report (read only) and compares the Inventory Report with the raw stock
// entries, added up one by one as the ERP does: dart run tool/inventory_report_check.dart [from] [to]
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/inventory/inventory_report_api.dart';

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final user = await db.one('SELECT id::text AS id FROM users WHERE "isMaster" AND "isActive" LIMIT 1');
    final api = InventoryReportApi(db, userId: user!['id'] as String);
    final scope = await api.scope();
    final to = args.length < 2 ? api.today : DateTime.parse(args[1]);
    final from = args.isEmpty ? DateTime(to.year, to.month, to.day - 31) : DateTime.parse(args[0]);
    final raw = await db.query(
      '''SELECT s."itemId"::text AS item, s."warehouseId"::text AS wh, s.qty::float8 AS qty, s."postingDate" AS day, coalesce(i."purchasePrice", i."salesRate", 0)::float8 AS rate
           FROM stock_entries s JOIN items i ON i.id = s."itemId" WHERE s."businessUnitId" = @u::uuid''',
      {'u': scope.unit.id},
    );
    final wh = raw.first['wh'] as String;
    for (final (label, q) in [('all', StockReportQuery(from: from, to: to, netWeight: true, expiry: true, details: true)), ('one warehouse', StockReportQuery(from: from, to: to, warehouseId: wh))]) {
      for (final r in InventoryReport.values) {
        final result = await api.run(scope, r, q);
        stdout.writeln('$label · ${r.label}: ${result.rows.length} rows ${{for (final c in result.columns) if (c.total) c.label: result.total(c.key)}}');
        if (result.rows.isNotEmpty) stdout.writeln('   ${result.rows.first}');
        if (r != InventoryReport.inventory && r != InventoryReport.aging) continue;

        // opening, in, out, value per item
        final want = <String, List<double>>{};
        for (final e in raw) {
          final day = e['day'] as DateTime, qty = e['qty'] as double;
          if (day.isAfter(DateTime.utc(to.year, to.month, to.day)) || (q.warehouseId != null && e['wh'] != q.warehouseId)) continue;
          final w = want[e['item'] as String] ??= [0, 0, 0, 0];
          w[day.isBefore(DateTime.utc(from.year, from.month, from.day)) ? 0 : (qty >= 0 ? 1 : 2)] += qty;
          w[3] += qty * (e['rate'] as double);
        }
        var bad = 0;
        for (final row in result.rows) {
          final w = want.remove(row['itemId']) ?? [0.0, 0.0, 0.0, 0.0];
          bool same(String k, double v) => ((row[k] as double) - v).abs() < 0.011;
          final ages = [for (var i = 0; i < 5; i++) row['age$i'] as double].fold(0.0, (a, b) => a + b);
          if (!same('opening', w[0]) || !same('in', w[1]) || !same('out', -w[2]) || !same('closing', w[0] + w[1] + w[2]) || !same('value', w[3]) || !same('closing', ages)) bad++;
        }
        stdout.writeln(bad == 0 && want.isEmpty ? '   OK: same as the raw entries' : '   DIFFERENT: $bad items, ${want.length} missing');
        if (bad > 0 || want.isNotEmpty) exitCode = 1;
      }
    }
    final item = raw.last['item'] as String;
    final card = await api.card(scope, item, StockReportQuery(from: from, to: to));
    stdout.writeln('card: $card');
    final o = await api.options(scope, InventoryReport.issue), s = await api.options(scope, InventoryReport.aging);
    stdout.writeln('options: ${o.offices.length} offices ${o.warehouses.length} warehouses ${o.items.length} items ${o.itemTypes} ${o.categories(null).length} categories ${o.suppliers.length} suppliers ${o.accounts.length} accounts ${s.salesPersons.length} sales force ${(await api.customers(scope, '')).length} customers');
    // The SQL of the remaining filters.
    const none = '00000000-0000-4000-8000-000000000000';
    final sold = await api.run(scope, InventoryReport.aging, StockReportQuery(from: from, to: to, customerId: none, salesPersonId: none));
    final issued = await api.run(scope, InventoryReport.issue, StockReportQuery(from: from, to: to, itemId: item, accountId: none));
    stdout.writeln('unknown customer ${sold.rows.length} rows, unknown account ${issued.rows.length} rows');
  } finally {
    await db.close();
  }
}
