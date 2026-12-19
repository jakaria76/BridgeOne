// Runs every Sales Analytics report on the live data inside a read-only transaction:
//   dart run tool/sales_analytics_check.dart <phone> [from] [to]
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/sales/customer_sales_api.dart';
import 'package:bridge_one/sales/report_api.dart';

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    await db.inTransaction((q) async {
      await q('SET TRANSACTION READ ONLY');
      final userId = (await q('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first})).single['id'] as String;
      final api = SalesReportApi(db, userId: userId, query: q), sales = CustomerSalesApi(db, userId: userId, query: q);
      final scope = await api.scope();
      final from = args.length > 1 ? DateTime.parse(args[1]) : DateTime(api.today.year, api.today.month), to = args.length > 2 ? DateTime.parse(args[2]) : api.today;
      final o = await api.analyticsOptions(scope);
      stdout.writeln('${scope.unit.name}, ${salesDay(from)} to ${salesDay(to)}; ${o.nationals.length} nationals, ${o.divisions.length} divisions, ${o.bases.length} bases, ${o.basePoints.length} base points');
      String? item;
      for (final def in analyticsReports.where((d) => d.key != customerSalesKey)) {
        final clock = Stopwatch()..start();
        final r = await api.run(scope, def, ReportQuery(from: from, to: to));
        final totals = {for (final c in r.columns.where((c) => c.total)) c.key: (r.rows.fold<double>(0, (s, row) => s + ((row[c.key] as num?)?.toDouble() ?? 0)) * 100).round() / 100};
        stdout.writeln('${def.key}: ${r.rows.length} rows $totals (${clock.elapsedMilliseconds} ms)');
        item ??= r.rows.map((row) => row['itemId'] as String?).nonNulls.firstOrNull;
      }
      if (item != null) stdout.writeln('item: ${(await api.itemDetails(scope, item)).take(16).toList()}');
      final tree = await sales.tree(scope);
      stdout.writeln('layers ${tree.layers.map((l) => l.name).toList()}, ${tree.nodes.length} places');
      final clock = Stopwatch()..start();
      final groups = await sales.report(scope, tree, CustomerSalesQuery(from: from, to: to, netWeight: true));
      final lines = customerSalesLines(groups);
      stdout.writeln('customer sales: ${groups.length} groups, ${groups.expand((g) => g.rows).length} customers (${clock.elapsedMilliseconds} ms) ${(lines.lastOrNull as CustomerSalesTotal?)?.figures}');
      // Every customer's ledger must close where the report does.
      final rows = groups.expand((g) => g.rows).toList()..sort((a, b) => b.figures['sales']!.compareTo(a.figures['sales']!));
      for (final r in rows.take(8)) {
        final l = await sales.ledger(scope, customerId: r.customerId, from: from, to: to);
        stdout.writeln('  ledger ${r.code}: ${l.entries.length} entries, opening ${l.opening}, closing ${l.closing} ${l.closing == r.figures['closing'] ? 'same' : 'DIFFERS from ${r.figures['closing']}'}');
      }
      final voucher = rows.isEmpty ? null : (await sales.ledger(scope, customerId: rows.first.customerId, from: from, to: to)).entries.map((e) => e.voucherId).nonNulls.firstOrNull;
      if (voucher != null) {
        final j = await sales.journal(scope, voucher);
        stdout.writeln('journal ${j.number}: ${j.type}, ${j.lines.length} lines');
      }
    });
  } finally {
    await db.close();
  }
}

String salesDay(DateTime d) => d.toIso8601String().substring(0, 10);
