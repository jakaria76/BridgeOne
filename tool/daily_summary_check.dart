// Reads the Daily Summary Report (read only): dart run tool/daily_summary_check.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/accounts/daily_summary_api.dart';
import 'package:bridge_one/core/database.dart';

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final user = await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first});
    final api = DailySummaryApi(db, userId: user!['id'] as String);
    final scope = await api.scope();
    for (final (label, from) in [('month', null), ('30 days', api.today.subtract(const Duration(days: 31)))]) {
      for (final office in [null, ...scope.offices.map((o) => o.id)]) {
        final d = await api.load(scope, officeId: office, from: from);
        stdout.writeln('$label ${office == null ? 'ALL' : scope.offices.firstWhere((o) => o.id == office).name} ${d.from.toIso8601String().substring(0, 10)}..${d.to.toIso8601String().substring(0, 10)}');
        stdout.writeln('  opening ${d.opening}');
        stdout.writeln('  purchase cash ${d.purchaseCash} credit ${d.purchaseCredit} return ${d.purchaseReturn} · sales cash ${d.salesCash} credit ${d.salesCredit} return ${d.salesReturn}');
        stdout.writeln('  collection ${d.salesCollection} other ${d.otherCollection} · purchase payment ${d.purchasePayment} other ${d.otherPayment}');
        stdout.writeln('  closing ${d.closing}');
        if (office != null && label == 'month') continue;
      }
    }
  } finally {
    await db.close();
  }
}
