// Prints the Sales Dashboard for a login, read-only:  dart run tool/sales_dashboard_check.dart <phone> [from] [to]
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/sales/sales_dashboard_api.dart';

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final user = await db.one('SELECT id::text AS id, name FROM users WHERE phone = @p', {'p': args.first});
    if (user == null) throw 'No user with that phone.';
    final now = DateTime.now();
    final from = args.length > 1 ? DateTime.parse(args[1]) : DateTime(now.year, now.month);
    final to = args.length > 2 ? DateTime.parse(args[2]) : DateTime(now.year, now.month, now.day);
    final api = SalesDashboardApi(db, userId: user['id'] as String);
    final watch = Stopwatch()..start();
    final scope = await api.scope();
    stdout.writeln('${user['name']} · unit ${scope.unit.name} · ${scope.offices.length} offices · officeAccess ${scope.officeAccess?.length ?? 'all'} · area ${scope.area == null ? 'all' : 'limited'}  (${watch.elapsedMilliseconds} ms)');
    watch.reset();
    final d = await api.load(scope, from: from, to: to);
    stdout.writeln('load ${watch.elapsedMilliseconds} ms');
    stdout.writeln('sales ${d.sales}  month ${d.monthSales}  collection ${d.collection}  target ${d.target}  achieved ${d.achieved}');
    void list(String title, Iterable<String> rows) {
      stdout.writeln('-- $title');
      for (final r in rows) {
        stdout.writeln('   $r');
      }
    }

    list('targets', d.salesPersons.map((r) => '${r.name}: ${r.achieved} / ${r.target}'));
    list('overdue', d.overdue.map((r) => '${r.name}: ${r.overdue} (due ${r.due})'));
    list('due today', d.dueToday.map((r) => '${r.name}: ${r.amount}'));
    list('items', d.topItems.map((r) => '${r.name}: ${r.amount} / ${r.qty}'));
    list('customers', d.topCustomers.map((r) => '${r.name} [${r.detail}]: ${r.amount} / ${r.qty}'));
    list('sales persons', d.topSalesPersons.map((r) => '${r.name}: ${r.amount} / ${r.qty}'));
  } finally {
    await db.close();
  }
}
