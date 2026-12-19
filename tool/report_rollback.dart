// Runs every Sales Report on sample data inside a transaction that is always rolled back:
//   dart run tool/report_rollback.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/sales/customer_sales_api.dart';
import 'package:bridge_one/sales/delivery_api.dart';
import 'package:bridge_one/sales/report_api.dart';
import 'package:bridge_one/sales/return_api.dart';

class _Rollback implements Exception {}

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final user = await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first});
    final userId = user!['id'] as String;
    // Read-only first: every report on the live data.
    if (!args.contains('analytics')) {
      final api = SalesReportApi(db, userId: userId);
      final scope = await api.scope();
      for (final def in salesReports.where((d) => d.key != 'target')) {
        try {
          final r = await api.run(scope, def, ReportQuery(from: api.today.subtract(const Duration(days: 30)), to: api.today));
          stdout.writeln('live ${def.label}: ${r.rows.length} rows');
        } on SalesException catch (e) {
          stdout.writeln('live ${def.label}: ${e.message}');
        }
      }
    }
    try {
      await db.inTransaction((q) async {
        final api = SalesReportApi(db, userId: userId, query: q);
        final deliveries = SalesDeliveryApi(db, userId: userId, query: q);
        final returns = SalesReturnApi(db, userId: userId, query: q);
        final scope = await api.scope();
        final office = scope.offices.first.id;
        final wh = (await q('''INSERT INTO warehouses (id, "officeId", name, "updatedAt") VALUES (gen_random_uuid(), @o::uuid, 'TEST WH', now()) RETURNING id::text AS id''', {'o': office})).single['id'] as String;
        final item = (await q('SELECT id::text AS id FROM items WHERE "businessUnitId" = @u::uuid AND "isActive" AND "categoryId" IS NOT NULL LIMIT 1', {'u': scope.unit.id})).single['id'] as String;
        await q('''INSERT INTO stock_entries (id, "businessUnitId", "warehouseId", "itemId", qty, source, "postingDate", "createdBy") VALUES (gen_random_uuid(), @u::uuid, @w::uuid, @i::uuid, 1000, 'OPENING', now()::date, @by)''',
            {'u': scope.unit.id, 'w': wh, 'i': item, 'by': userId});
        final customer = (await deliveries.customers(scope)).first;
        final person = (await q('SELECT id::text AS id FROM sales_persons WHERE "businessUnitId" = @u::uuid AND "isActive" LIMIT 1', {'u': scope.unit.id})).single['id'] as String;
        await q('UPDATE customers SET "creditLimit" = 5000 WHERE id = @id::uuid', {'id': customer.id});
        // 10 x 100 forty days ago due in 30 days (overdue), paid 300; 5 x 100 today, unpaid.
        final d1 = await deliveries.create(scope, DeliveryInput(officeId: office, warehouseId: wh, customerId: customer.id, salesPersonId: person, deliveryDate: api.today.subtract(const Duration(days: 40)), paymentTermDays: 30, paidAmount: 300, lines: [OrderLineInput(itemId: item, qty: 10, unitPrice: 100)]));
        await deliveries.create(scope, DeliveryInput(officeId: office, warehouseId: wh, customerId: customer.id, salesPersonId: person, deliveryDate: api.today, lines: [OrderLineInput(itemId: item, qty: 5, unitPrice: 100)]));
        final rd = await returns.deliveryForReturn(scope, d1.id);
        final ret = await returns.create(scope, ReturnInput(mode: 'PARTIAL', officeId: office, warehouseId: wh, returnDate: api.today, deliveryId: d1.id, refLines: [(deliveryLineId: rd.lines.first.deliveryLineId, qty: 2, reason: null)]));
        await q('''UPDATE sales_returns SET status = 'SUBMITTED' WHERE id = @id::uuid''', {'id': ret.id});
        stdout.writeln('sample: 1000 (40 days ago, paid 300) + 500 today, return 200 today; customer ${customer.code}');
        final query = ReportQuery(from: api.today.subtract(const Duration(days: 60)), to: api.today, customerId: customer.id);
        for (final def in {...salesReports.where((d) => d.key != 'target' && !args.contains('analytics')), ...analyticsReports.where((d) => d.key != customerSalesKey)}) {
          try {
            final r = await api.run(scope, def, def.key == 'commission' ? ReportQuery(from: query.from, to: query.to) : (def.filters.contains(ReportFilter.customer) ? query : ReportQuery(from: query.from, to: query.to)));
            final totals = {for (final c in r.columns.where((c) => c.total)) c.label: r.rows.fold<double>(0, (s, row) => s + ((row[c.key] as num?)?.toDouble() ?? 0))};
            stdout.writeln('${def.label}: ${r.rows.length} rows ${totals.isEmpty ? '' : totals.map((k, v) => MapEntry(k, (v * 100).round() / 100))}');
            if (def.key == 'customer-ledger') {
              for (final row in r.rows) {
                stdout.writeln('   ${row['date']} ${row['type']} ${row['debit'] ?? ''}/${row['credit'] ?? ''} = ${row['balance']}');
              }
            }
          } on SalesException catch (e) {
            stdout.writeln('${def.label}: ERROR ${e.message}');
          }
        }
        final sales = CustomerSalesApi(db, userId: userId, query: q);
        for (final from in [query.from!, api.today.subtract(const Duration(days: 5))]) {
          final groups = await sales.report(scope, await sales.tree(scope), CustomerSalesQuery(from: from, to: api.today, customerId: customer.id, netWeight: true));
          final ledger = await sales.ledger(scope, customerId: customer.id, from: from, to: api.today);
          stdout.writeln('Customer Sales (Details) from $from: ${groups.single.path} ${groups.single.rows.single.figures}');
          for (final e in ledger.entries) {
            stdout.writeln('   ${e.date} ${e.number} | ${e.contra} | ${e.narration} ${e.debit}/${e.credit} = ${e.balance}');
          }
          stdout.writeln('   opening ${ledger.opening}, closing ${ledger.closing}');
        }
        try {
          await api.run(scope, salesReports.firstWhere((d) => d.key == 'customer-ledger'), const ReportQuery());
        } on SalesException catch (e) {
          stdout.writeln('refused: ${e.message}');
        }
        throw _Rollback();
      });
    } on _Rollback {
      stdout.writeln('rolled back');
    }
  } finally {
    await db.close();
  }
}
