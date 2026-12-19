// Checks the Sales Dashboard SQL on sample rows inside a transaction that is always rolled back:
//   dart run tool/sales_dashboard_rollback.dart <phone>
// Nothing is saved: the transaction throws at the end.
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/sales/sales_dashboard_api.dart';

class _Rollback implements Exception {}

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final user = await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first});
    if (user == null) throw 'No user with that phone.';
    final scope = await SalesDashboardApi(db, userId: user['id'] as String).scope();
    final unit = scope.unit.id;
    try {
      await db.inTransaction((q) async {
        final c = (await q('SELECT id::text AS id, name FROM customers WHERE "businessUnitId" = @u::uuid ORDER BY name LIMIT 2', {'u': unit}));
        final items = await q('SELECT id::text AS id FROM items ORDER BY code LIMIT 2');
        final sp = (await q('SELECT id::text AS id FROM sales_persons WHERE "businessUnitId" = @u::uuid LIMIT 1', {'u': unit}));
        if (c.length < 2 || items.length < 2) throw 'Need 2 customers and 2 items in the unit.';
        final spId = sp.isEmpty ? null : sp.first['id'];
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        String d(DateTime x) => x.toIso8601String().substring(0, 10);
        var n = 0;
        Future<String> delivery(String customer, DateTime date, DateTime due, List<(String, num, num)> lines) async {
          final id = (await q('''INSERT INTO sales_deliveries (id, "businessUnitId", number, "customerId", "salesPersonId", "deliveryDate", "dueDate", status, "updatedAt", "totalAmount", "totalQty")
              VALUES (gen_random_uuid(), @u::uuid, @no, @c::uuid, @sp::uuid, @dd::date, @due::date, 'SUBMITTED', now(), @amt, @qty) RETURNING id::text AS id''', {
            'u': unit, 'no': 'TEST-DLV-${n++}', 'c': customer, 'sp': spId, 'dd': d(date), 'due': d(due),
            'amt': lines.fold<num>(0, (s, l) => s + l.$3), 'qty': lines.fold<num>(0, (s, l) => s + l.$2)
          })).first['id'] as String;
          var i = 1;
          for (final l in lines) {
            await q('''INSERT INTO sales_delivery_lines (id, "deliveryId", "lineNo", "itemId", qty, rate, amount) VALUES (gen_random_uuid(), @d::uuid, @n, @i::uuid, @q, @r, @a)''',
                {'d': id, 'n': i++, 'i': l.$1, 'q': l.$2, 'r': l.$3 / l.$2, 'a': l.$3});
          }
          return id;
        }

        final i1 = items[0]['id'] as String, i2 = items[1]['id'] as String;
        final c1 = c[0]['id'] as String, c2 = c[1]['id'] as String;
        // c1: 1000 overdue (due 10 days ago) + 500 due today; c2: 3000 not yet due.
        await delivery(c1, today.subtract(const Duration(days: 12)), today.subtract(const Duration(days: 10)), [(i1, 10, 1000)]);
        await delivery(c1, today, today, [(i2, 5, 500)]);
        await delivery(c2, today, today.add(const Duration(days: 30)), [(i1, 20, 2000), (i2, 4, 1000)]);
        // c1 returns 2 x i1 = 200, then pays 300 (FIFO: overdue 1000 -> 500).
        final r = (await q('''INSERT INTO sales_returns (id, "businessUnitId", number, "customerId", "returnDate", status, "updatedAt", "totalAmount", "totalQty") VALUES (gen_random_uuid(), @u::uuid, 'TEST-RET', @c::uuid, @d::date, 'SUBMITTED', now(), 200, 2) RETURNING id::text AS id''',
            {'u': unit, 'c': c1, 'd': d(today)})).first['id'];
        await q('''INSERT INTO sales_return_lines (id, "returnId", "lineNo", "itemId", qty, rate, amount) VALUES (gen_random_uuid(), @r::uuid, 1, @i::uuid, 2, 100, 200)''', {'r': r, 'i': i1});
        await q('''INSERT INTO sales_collections (id, "businessUnitId", number, "customerId", "collectionDate", amount, status, "updatedAt") VALUES (gen_random_uuid(), @u::uuid, 'TEST-COL', @c::uuid, @d::date, 300, 'SUBMITTED', now())''',
            {'u': unit, 'c': c1, 'd': d(today)});
        final budget = await q('SELECT id::text AS id FROM sales_target_budgets WHERE "businessUnitId" = @u::uuid LIMIT 1', {'u': unit});
        if (spId != null && budget.isNotEmpty) {
          await q('''INSERT INTO sales_targets (id, "businessUnitId", "salesPersonId", month, amount, "updatedAt", "budgetId") VALUES (gen_random_uuid(), @u::uuid, @sp::uuid, @m::date, 10000, now(), @b::uuid)''',
              {'u': unit, 'sp': spId, 'm': d(DateTime(now.year, now.month)), 'b': budget.first['id']});
        }
        stdout.writeln('customers ${c[0]['name']} / ${c[1]['name']} · sales person ${spId ?? '-'} · target ${budget.isNotEmpty && spId != null}');
        stdout.writeln('expect: sales 4300 (4500-200)  collection 300  overdue ${c[0]['name']} 500  due today ${c[0]['name']} 500');

        final d0 = await SalesDashboardApi(db, userId: user['id'] as String, query: q).load(scope, from: DateTime(now.year, now.month), to: today);
        stdout.writeln('sales ${d0.sales}  month ${d0.monthSales}  collection ${d0.collection}  target ${d0.target}  achieved ${d0.achieved}');
        for (final x in d0.overdue) {
          stdout.writeln('overdue ${x.name}: ${x.overdue} (due ${x.due})');
        }
        for (final x in d0.dueToday) {
          stdout.writeln('today ${x.name}: ${x.amount}');
        }
        for (final x in d0.topItems) {
          stdout.writeln('item ${x.name}: ${x.amount} / ${x.qty}');
        }
        for (final x in d0.topCustomers) {
          stdout.writeln('customer ${x.name} [${x.detail}]: ${x.amount} / ${x.qty}');
        }
        for (final x in d0.topSalesPersons) {
          stdout.writeln('person ${x.name}: ${x.amount} / ${x.qty}');
        }
        for (final x in d0.salesPersons) {
          stdout.writeln('target ${x.name}: ${x.achieved} / ${x.target}');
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
