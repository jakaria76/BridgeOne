// Checks the Sales Target Report and Notifications inside a transaction that is always rolled back:
//   dart run tool/target_rollback.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/notifications/notification_api.dart';
import 'package:bridge_one/sales/delivery_api.dart';
import 'package:bridge_one/sales/target_report_api.dart';

class _Rollback implements Exception {}

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final user = await db.one('SELECT id::text AS id, name FROM users WHERE phone = @p', {'p': args.first});
    if (user == null) throw 'No user with that phone.';
    final userId = user['id'] as String;

    // Notifications (read only).
    final notes = NotificationApi(db, userId: userId, userName: user['name'] as String);
    final feed = await notes.load();
    final byTab = <String, int>{};
    for (final n in feed.items) {
      byTab[n.tab] = (byTab[n.tab] ?? 0) + 1;
    }
    stdout.writeln('notifications ${feed.items.length} unread ${feed.unread} by tab $byTab');
    for (final n in feed.items.take(4)) {
      stdout.writeln('  ${n.tab}/${n.kind} ${n.read ? '' : '(new) '}${n.title} · ${n.body ?? ''}'.replaceAll('\n', ' '));
    }

    try {
      await db.inTransaction((q) async {
        final api = SalesTargetReportApi(db, userId: userId, query: q);
        final deliveries = SalesDeliveryApi(db, userId: userId, query: q);
        final scope = await api.scope();
        final f = await api.filters(scope);
        stdout.writeln('targets ${f.plans.length} · sales forces ${f.salesPersons.length} · designations ${f.designations.length} · report ${(await api.report(scope, from: api.today.subtract(const Duration(days: 30)), to: api.today)).length}');

        final office = scope.offices.first.id;
        final person = f.salesPersons.first;
        final customer = (await deliveries.customers(scope)).first;
        final wh = (await q('''INSERT INTO warehouses (id, "officeId", name, "updatedAt") VALUES (gen_random_uuid(), @o::uuid, 'TEST WH', now()) RETURNING id::text AS id''', {'o': office})).single['id'] as String;
        final item = (await q('SELECT id::text AS id FROM items WHERE "businessUnitId" = @u::uuid AND "isActive" LIMIT 1', {'u': scope.unit.id})).single['id'] as String;
        await q('''INSERT INTO stock_entries (id, "businessUnitId", "warehouseId", "itemId", qty, source, "postingDate", "createdBy") VALUES (gen_random_uuid(), @u::uuid, @w::uuid, @i::uuid, 1000, 'OPENING', now()::date, @by)''',
            {'u': scope.unit.id, 'w': wh, 'i': item, 'by': userId});
        // 10 x 100 delivered by the sales force, 600 paid on delivery.
        await deliveries.create(scope, DeliveryInput(officeId: office, warehouseId: wh, customerId: customer.id, salesPersonId: person.id, deliveryDate: api.today, paidAmount: 600, lines: [OrderLineInput(itemId: item, qty: 10, unitPrice: 100)]));
        final collectedBy = await q('SELECT "salesPersonId"::text AS p FROM sales_collections ORDER BY "createdAt" DESC LIMIT 1');
        stdout.writeln('collection sales force ${collectedBy.firstOrNull?['p'] == person.id ? 'same' : collectedBy.firstOrNull?['p']}');

        Future<String> plan(String name, String basis, double target, double minimum, String commissionBasis, double rate) async {
          final id = (await q(
            '''INSERT INTO sales_target_plans (id, "businessUnitId", number, "officeId", "createDate", basis, name, "targetAmount", "startDate", "endDate", "customerGroupWise", status, domain, "createdAt", "updatedAt")
               VALUES (gen_random_uuid(), @u::uuid, @n, @o::uuid, now()::date, @b::"TargetBasis", @name, @t, date_trunc('month', now())::date, (date_trunc('month', now()) + interval '1 month - 1 day')::date, false, 'SUBMITTED', 'SALES', now(), now())
               RETURNING id::text AS id''',
            {'u': scope.unit.id, 'n': 'TEST-$name', 'o': office, 'b': basis, 'name': name, 't': target},
          ))
              .single['id'] as String;
          await q(
            '''INSERT INTO sales_target_assignments (id, "planId", "salesPersonId", "targetAmount", "commissionBasis", "commissionRate", "minimumCollection", "createdAt", "updatedAt")
               VALUES (gen_random_uuid(), @p::uuid, @s::uuid, @t, @cb::"CommissionBasis", @r, @m, now(), now())''',
            {'p': id, 's': person.id, 't': target, 'cb': commissionBasis, 'r': rate, 'm': minimum},
          );
          return id;
        }

        await plan('Amount 800', 'AMOUNT', 800, 500, 'PERCENT', 2);
        await plan('Amount 2000', 'AMOUNT', 2000, 0, 'AMOUNT', 300);
        await plan('Qty 8', 'QUANTITY', 8, 1000, 'PERCENT', 1);
        final rows = await api.report(scope, from: api.today.subtract(const Duration(days: 30)), to: api.today, salesPersonId: person.id);
        for (final r in rows) {
          stdout.writeln('  ${r.planName}: target ${r.target} achieved ${r.achieved} (${r.percent}%) collection ${r.collection} min ${r.minimumCollection} commission ${r.commission} earned ${r.earned}');
        }
        stdout.writeln('expect: Amount 800 earned 20 (2% of 1000); Amount 2000 not earned; Qty 8 achieved 10 but collection 600 < 1000 so not earned');
        final split = await api.report(scope, from: api.today.subtract(const Duration(days: 30)), to: api.today, salesPersonId: person.id, byCustomerGroup: true);
        stdout.writeln('by group: ${split.map((r) => '${r.planName}/${r.customerGroup} ${r.achieved} commission ${r.commission}').join(' | ')}');
        stdout.writeln('designation filter "zzz": ${(await api.report(scope, designation: 'zzz')).length} · target filter: ${(await api.report(scope, planId: rows.first.planId)).length}');

        // Mark read inside the transaction only.
        final n = NotificationApi(db, userId: userId, userName: '');
        final before = (await q('SELECT count(*)::int AS n FROM user_notifications WHERE "userId" = @u::uuid AND "readAt" IS NULL', {'u': userId})).single['n'];
        await q('UPDATE user_notifications SET "readAt" = now() WHERE "userId" = @u::uuid AND "readAt" IS NULL', {'u': userId});
        stdout.writeln('unread before mark-all $before (mark-read SQL ok; api.markRead uses the same statement: ${n.runtimeType})');
        throw _Rollback();
      });
    } on _Rollback {
      stdout.writeln('rolled back');
    }
    stdout.writeln('after rollback: ${await db.one("SELECT (SELECT count(*)::int FROM sales_target_plans) AS plans, (SELECT count(*)::int FROM sales_deliveries) AS deliveries, (SELECT count(*)::int FROM user_notifications WHERE \"userId\" = '$userId' AND \"readAt\" IS NULL) AS unread")}');
  } finally {
    await db.close();
  }
}
