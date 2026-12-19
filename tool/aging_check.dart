// Sales Aging Report: live read, then sample deliveries inside a rolled-back transaction.
//   dart run tool/aging_check.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/sales/aging_api.dart';
import 'package:bridge_one/sales/delivery_api.dart';

class _Rollback implements Exception {}

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final user = await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first});
    final userId = user!['id'] as String;
    final live = SalesAgingApi(db, userId: userId);
    final scope = await live.scope();
    stdout.writeln('live: ${(await live.load(scope, from: live.today.subtract(const Duration(days: 31)), to: live.today)).length} rows · customers ${(await live.customers(scope, '')).length}');
    try {
      await db.inTransaction((q) async {
        final api = SalesAgingApi(db, userId: userId, query: q);
        final deliveries = SalesDeliveryApi(db, userId: userId, query: q);
        final office = scope.offices.first.id;
        final wh = (await q('''INSERT INTO warehouses (id, "officeId", name, "updatedAt") VALUES (gen_random_uuid(), @o::uuid, 'TEST WH', now()) RETURNING id::text AS id''', {'o': office})).single['id'] as String;
        final item = (await q('SELECT id::text AS id FROM items WHERE "businessUnitId" = @u::uuid AND "isActive" LIMIT 1', {'u': scope.unit.id})).single['id'] as String;
        await q('''INSERT INTO stock_entries (id, "businessUnitId", "warehouseId", "itemId", qty, source, "postingDate", "createdBy") VALUES (gen_random_uuid(), @u::uuid, @w::uuid, @i::uuid, 1000, 'OPENING', '2026-01-01', @by)''', {'u': scope.unit.id, 'w': wh, 'i': item, 'by': userId});
        final customer = (await deliveries.customers(scope)).first;
        // Due in 7 days (not due), 20 days late, 45 days late, 100 days late.
        for (final (ago, term, qty) in [(0, 7, 1), (27, 7, 2), (52, 7, 3), (107, 7, 4)]) {
          await deliveries.create(scope, DeliveryInput(officeId: office, warehouseId: wh, customerId: customer.id, deliveryDate: api.today.subtract(Duration(days: ago)), paymentTermDays: term, lines: [OrderLineInput(itemId: item, qty: qty.toDouble(), unitPrice: 100)]));
        }
        final rows = await api.load(scope, from: api.today.subtract(const Duration(days: 200)), to: api.today);
        for (final r in rows) {
          stdout.writeln('${r.customer} @ ${r.branch}: total ${r.total} overdue ${r.overdue} oldest ${r.oldestDays}d buckets ${r.buckets}');
          for (final i in r.invoices) {
            stdout.writeln('   ${i.number} ${i.days}d ${i.due}');
          }
        }
        stdout.writeln('expect: notDue 100, d30 200, d60 300, d120 400 → total 1000, overdue 900');
        stdout.writeln('one customer filter: ${(await api.load(scope, customerId: customer.id, from: api.today.subtract(const Duration(days: 30)), to: api.today)).map((r) => r.total).toList()} (last 30 days: 100 + 200)');
        throw _Rollback();
      });
    } on _Rollback {
      stdout.writeln('rolled back');
    }
  } finally {
    await db.close();
  }
}
