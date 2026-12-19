// Reads the Inventory Dashboard (read only) and compares it with the raw stock entries, added up
// one by one as the ERP does: dart run tool/inventory_dashboard_check.dart [from] [to]
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/inventory/inventory_dashboard_api.dart';

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final user = await db.one('SELECT id::text AS id FROM users WHERE "isMaster" AND "isActive" LIMIT 1');
    final api = InventoryDashboardApi(db, userId: user!['id'] as String);
    final scope = await api.scope();
    final from = args.isEmpty ? DateTime(api.today.year, api.today.month) : DateTime.parse(args[0]);
    final to = args.length < 2 ? api.today : DateTime.parse(args[1]);
    final d = await api.load(scope, from: from, to: to);
    stdout.writeln('${scope.unit.name} $from .. $to');
    stdout.writeln('  total ${d.closing} opening ${d.opening} out ${d.outflow} in ${d.inflow}');
    stdout.writeln('  valuation ${d.totalValuation} ${d.valuation}');
    stdout.writeln('  transactions ${d.transactions}');
    stdout.writeln('  ${d.categories.length} categories; coverage ${{for (final c in d.categories) if (d.coverage(c).isNotEmpty) c: d.coverage(c).last.days}}');

    final raw = await db.query(
      '''SELECT s.qty::float8 AS qty, s."postingDate" AS day, i."purchasePrice"::float8 AS p, i."salesRate"::float8 AS r FROM stock_entries s JOIN items i ON i.id = s."itemId" WHERE s."businessUnitId" = @u::uuid''',
      {'u': scope.unit.id},
    );
    var opening = 0.0, inflow = 0.0, outflow = 0.0;
    final start = DateTime.utc(from.year, from.month, from.day), end = DateTime.utc(to.year, to.month, to.day);
    for (final e in raw) {
      final day = e['day'] as DateTime, v = (e['qty'] as double) * ((e['p'] ?? e['r'] ?? 0.0) as double);
      if (day.isAfter(end)) continue;
      if (day.isBefore(start)) {
        opening += v;
      } else if (v >= 0) {
        inflow += v;
      } else {
        outflow -= v;
      }
    }
    bool same(double a, double b) => (a - b).abs() < 0.011;
    final ok = same(opening, d.opening) && same(inflow, d.inflow) && same(outflow, d.outflow) && same(opening + inflow - outflow, d.closing);
    stdout.writeln(ok ? '  OK: same as ${raw.length} raw entries' : '  DIFFERENT: opening $opening in $inflow out $outflow');
    if (!ok) exitCode = 1;
  } finally {
    await db.close();
  }
}
