// Checks Sales Collection (Due List, due invoices, Bill Create) inside a transaction that is
// always rolled back:
//   dart run tool/collection_rollback.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/sales/collection_api.dart';
import 'package:bridge_one/sales/delivery_api.dart';
import 'package:bridge_one/sales/return_api.dart';

class _Rollback implements Exception {}

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final user = await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first});
    if (user == null) throw 'No user with that phone.';
    final userId = user['id'] as String;
    try {
      await db.inTransaction((q) async {
        final api = SalesCollectionApi(db, userId: userId, query: q);
        final deliveries = SalesDeliveryApi(db, userId: userId, query: q);
        final returns = SalesReturnApi(db, userId: userId, query: q);
        final scope = await api.scope();
        stdout.writeln('unit ${scope.unit.name} · may create ${scope.may('create')} · due customers ${(await api.dueList(scope)).length}');

        final office = scope.offices.first.id;
        final wh = (await q('''INSERT INTO warehouses (id, "officeId", name, "updatedAt") VALUES (gen_random_uuid(), @o::uuid, 'TEST WH', now()) RETURNING id::text AS id''', {'o': office})).single['id'] as String;
        final item = (await q('SELECT id::text AS id FROM items WHERE "businessUnitId" = @u::uuid AND "isActive" LIMIT 1', {'u': scope.unit.id})).single['id'] as String;
        await q('''INSERT INTO stock_entries (id, "businessUnitId", "warehouseId", "itemId", qty, source, "postingDate", "createdBy") VALUES (gen_random_uuid(), @u::uuid, @w::uuid, @i::uuid, 1000, 'OPENING', now()::date, @by)''',
            {'u': scope.unit.id, 'w': wh, 'i': item, 'by': userId});
        final customer = (await api.customers(scope)).first;
        Future<String> deliver(double qty, double paid, {int termDays = 0}) async => (await deliveries.create(
              scope,
              DeliveryInput(
                officeId: office,
                warehouseId: wh,
                customerId: customer.id,
                deliveryDate: api.today.subtract(Duration(days: termDays == 0 ? 0 : 40)),
                paymentTermDays: termDays,
                paidAmount: paid,
                lines: [OrderLineInput(itemId: item, qty: qty, unitPrice: 100)],
              ),
            ))
                .id;
        final a = await deliver(10, 300, termDays: 30), b = await deliver(5, 0), c = await deliver(2, 200);
        // An approved return on b.
        final rb = await returns.deliveryForReturn(scope, b);
        final ret = await returns.create(scope, ReturnInput(mode: 'PARTIAL', officeId: office, warehouseId: wh, returnDate: api.today, deliveryId: b, refLines: [(deliveryLineId: rb.lines.first.deliveryLineId, qty: 1, reason: null)]));
        await q('''UPDATE sales_returns SET status = 'SUBMITTED' WHERE id = @id::uuid''', {'id': ret.id});

        final due = (await api.dueList(scope)).firstWhere((r) => r.customerId == customer.id);
        stdout.writeln('due list ${customer.code}: invoices ${due.invoices} total ${due.total} returned ${due.returned} collected ${due.collected} due ${due.due} overdue ${due.overdue} (expect 1000+500-100-300 = 1100, overdue 700)');
        stdout.writeln('search by code ${(await api.dueList(scope, search: customer.code)).length} · nonsense ${(await api.dueList(scope, search: 'zzqq-none')).length}');
        final inv = await api.dueInvoices(scope, customerId: customer.id, notSubmitted: true);
        stdout.writeln('invoices: ${inv.map((i) => '${i.number} total ${i.totalAmount} received ${i.received} due ${i.due} late ${i.overdueDays}d').join(' | ')} (c is paid: ${inv.every((i) => i.deliveryId != c)})');

        final bill = await api.createBill(
          scope,
          BillInput(officeId: office, customerId: customer.id, billDate: api.today, terms: '1. Pay in 7 days', deliveryIds: [a], details: {a: BillLineDetail(challanManual: 'CH-77', grnNumber: 'GRN-1', submissionDate: api.today)}),
        );
        stdout.writeln('bill ${bill.number} total ${bill.total}');
        final line = (await q('SELECT amount::float8 AS amount, "challanManual", "grnNumber", "submissionDate"::text AS sub FROM sales_bill_lines WHERE "billId" = @b::uuid', {'b': bill.id})).single;
        stdout.writeln('bill line $line');
        stdout.writeln('unbilled now ${(await api.dueInvoices(scope, customerId: customer.id, notSubmitted: true)).map((i) => i.number).join(', ')} · all due ${(await api.dueInvoices(scope, customerId: customer.id)).map((i) => '${i.number}${i.billNumber == null ? '' : '@${i.billNumber}'}').join(', ')}');
        for (final (label, input) in [
          ('again', BillInput(officeId: office, customerId: customer.id, billDate: api.today, deliveryIds: [a])),
          ('paid', BillInput(officeId: office, customerId: customer.id, billDate: api.today, deliveryIds: [c])),
          ('empty', BillInput(officeId: office, customerId: customer.id, billDate: api.today, deliveryIds: const [])),
          ('twice', BillInput(officeId: office, customerId: customer.id, billDate: api.today, deliveryIds: [b, b])),
        ]) {
          try {
            await api.createBill(scope, input);
            stdout.writeln('NOT refused: $label');
          } on SalesException catch (e) {
            stdout.writeln('refused $label: ${e.message}');
          }
        }
        final f = await api.createBill(scope, BillInput(officeId: office, customerId: customer.id, billDate: api.today, billType: 'FACTORING', deliveryIds: [b]));
        stdout.writeln('factoring ${f.number} total ${f.total} (expect 400)');
        stdout.writeln('bills: ${(await api.bills(scope, customerId: customer.id)).map((x) => '${x.number} ${x.billType} amount ${x.billAmount} due ${x.due} collected ${x.collected} inv ${x.invoices}').join(' | ')}');
        throw _Rollback();
      });
    } on _Rollback {
      stdout.writeln('rolled back');
    }
    stdout.writeln('after rollback: ${await db.one("SELECT (SELECT count(*)::int FROM sales_bills) AS bills, (SELECT count(*)::int FROM sales_deliveries) AS deliveries, (SELECT count(*)::int FROM sales_returns) AS returns, (SELECT count(*)::int FROM warehouses WHERE name = 'TEST WH') AS wh")}');
  } finally {
    await db.close();
  }
}
