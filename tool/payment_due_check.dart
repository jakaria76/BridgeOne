// Read-only: the Due List per supplier against each supplier's stored balance.
//   dart run tool/payment_due_check.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/purchase/payment_api.dart';

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final user = await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first});
    final api = SupplierPaymentApi(db, userId: user!['id'] as String);
    final scope = await api.scope();
    final d = await api.invoices(scope);
    final due = <String, double>{};
    final open = <String, int>{};
    for (final i in d.invoices) {
      if (i.due <= 0.005) continue;
      due[i.supplierId] = (due[i.supplierId] ?? 0) + i.due;
      open[i.supplierId] = (open[i.supplierId] ?? 0) + 1;
    }
    final ledger = {
      for (final r in await db.query('SELECT id::text AS id, name, balance::float8 AS b FROM suppliers WHERE "businessUnitId" = @u::uuid', {'u': scope.unit.id}))
        r['id'] as String: (name: r['name'] as String, balance: (r['b'] as num).toDouble()),
    };
    var mismatch = 0;
    for (final e in ledger.entries) {
      final app = double.parse((due[e.key] ?? 0).toStringAsFixed(2));
      if ((app - e.value.balance).abs() > 0.01) {
        mismatch++;
        stdout.writeln('DIFF ${e.value.name}: due list $app, supplier balance ${e.value.balance}');
      }
    }
    final top = due.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    for (final e in top.take(6)) {
      stdout.writeln('${ledger[e.key]!.name}: due ${e.value.toStringAsFixed(2)} · open ${open[e.key]} · balance ${ledger[e.key]!.balance}');
    }
    stdout.writeln('suppliers with due ${due.length} · total due ${due.values.fold(0.0, (s, v) => s + v).toStringAsFixed(2)} · total balance ${ledger.values.fold(0.0, (s, v) => s + v.balance).toStringAsFixed(2)} · mismatches $mismatch');
    stdout.writeln('pending bills ${(await api.bills(scope)).length} · payments ${(await api.payments(scope)).length}');
  } finally {
    await db.close();
  }
}
