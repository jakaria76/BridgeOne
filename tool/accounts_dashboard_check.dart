// Reads the Accounts Dashboard (read only): dart run tool/accounts_dashboard_check.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/accounts/accounts_dashboard_api.dart';
import 'package:bridge_one/core/database.dart';

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final user = await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first});
    final api = AccountsDashboardApi(db, userId: user!['id'] as String);
    final scope = await api.scope();
    final years = await api.years(scope);
    for (final office in [null, ...scope.offices.map((o) => o.id)]) {
      final d = await api.load(scope, officeId: office);
      stdout.writeln('${office == null ? 'ALL' : scope.offices.firstWhere((o) => o.id == office).name}: ${d.from.toIso8601String().substring(0, 10)}..${d.to.toIso8601String().substring(0, 10)}');
      stdout.writeln('  payable ${d.payable} receivable ${d.receivable} cash ${d.cashInHand} bank ${d.cashAtBank}');
      stdout.writeln('  income ${d.income} expense ${d.expense} period cash ${d.periodCashInHand} bank ${d.periodCashAtBank}');
      stdout.writeln('  cashflow opening ${d.opening} receive ${d.receive} payments ${d.payments} closing ${d.closing} (opening+receive-payments = ${(d.opening + d.receive - d.payments).toStringAsFixed(2)})');
      if (office == null) {
        stdout.writeln('  ratios ${d.ratios.where((r) => !r.header).map((r) => '${r.sl}=${r.value}').join(' ')}');
        stdout.writeln('  monthly ${d.monthly.where((m) => m.income != 0 || m.expense != 0).map((m) => '${m.month} ${m.income}/${m.expense}').join(', ')} · years $years');
      }
    }
  } finally {
    await db.close();
  }
}
