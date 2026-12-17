// Customer Wise Due Report: live read, then a sample delivery inside a rolled-back transaction.
//   dart run tool/party_due_check.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/sales/delivery_api.dart';
import 'package:bridge_one/sales/party_due_api.dart';

class _Rollback implements Exception {}

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final user = await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first});
    final userId = user!['id'] as String;
    final api = PartyDueApi(db, userId: userId);
    final scope = await api.scope();
    for (final c in [null, 'CUSTOMER', 'SUPPLIER']) {
      final rows = await api.load(scope, category: c, from: api.today.subtract(const Duration(days: 31)), to: api.today);
      stdout.writeln('live ${c ?? 'ALL'}: ${rows.length} parties, sale ${rows.fold(0.0, (s, r) => s + r.sale)}, purchase ${rows.fold(0.0, (s, r) => s + r.purchase)}');
      for (final r in rows.take(3)) {
        stdout.writeln('  ${r.name} sale ${r.sale} purchase ${r.purchase}');
      }
    }
    try {
      await db.inTransaction((q) async {
        final a = PartyDueApi(db, userId: userId, query: q);
        final deliveries = SalesDeliveryApi(db, userId: userId, query: q);
        final office = scope.offices.first.id;
        final wh = (await q('''INSERT INTO warehouses (id, "officeId", name, "updatedAt") VALUES (gen_random_uuid(), @o::uuid, 'TEST WH', now()) RETURNING id::text AS id''', {'o': office})).single['id'] as String;
        final item = (await q('SELECT id::text AS id FROM items WHERE "businessUnitId" = @u::uuid AND "isActive" LIMIT 1', {'u': scope.unit.id})).single['id'] as String;
        await q('''INSERT INTO stock_entries (id, "businessUnitId", "warehouseId", "itemId", qty, source, "postingDate", "createdBy") VALUES (gen_random_uuid(), @u::uuid, @w::uuid, @i::uuid, 1000, 'OPENING', now()::date, @by)''', {'u': scope.unit.id, 'w': wh, 'i': item, 'by': userId});
        final customer = (await deliveries.customers(scope)).first;
        await deliveries.create(scope, DeliveryInput(officeId: office, warehouseId: wh, customerId: customer.id, deliveryDate: a.today, paidAmount: 150, lines: [OrderLineInput(itemId: item, qty: 5, unitPrice: 100)]));
        final rows = await a.load(scope, category: 'CUSTOMER', from: a.today.subtract(const Duration(days: 31)), to: a.today);
        stdout.writeln('sample (500 delivered, 150 paid): ${rows.map((r) => '${r.name} ${r.sale}').join(', ')}');
        throw _Rollback();
      });
    } on _Rollback {
      stdout.writeln('rolled back');
    }
  } finally {
    await db.close();
  }
}
