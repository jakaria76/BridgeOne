// Checks Sales Delivery end to end inside a transaction that is always rolled back:
//   dart run tool/delivery_rollback.dart <phone>
// Approves a sample order, gives a sample warehouse some stock, saves a direct delivery
// (paid in full) and a delivery against the order, reads them back, then throws so
// nothing is kept.
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/sales/delivery_api.dart';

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
        final api = SalesDeliveryApi(db, userId: userId, query: q);
        final scope = await api.scope();
        stdout.writeln('unit ${scope.unit.name} · may create ${scope.may('create')} · hide stock ${scope.hideStock}');
        stdout.writeln('deliveries ${(await api.list(scope)).length} · approved orders ${(await api.approvedOrders(scope)).length}');
        final m = await api.masters(scope);
        stdout.writeln('items ${m.items.length} · price lists ${m.priceLists.length} (default ${m.priceLists.firstWhere((p) => p.isDefault).name}) · warehouses ${m.warehouses.length} · terms ${m.terms.length}');

        // A sample order to approve, and a sample warehouse with stock at its office.
        final order = (await q('''SELECT id::text AS id, "officeId"::text AS office, number FROM sales_orders WHERE status = 'PENDING_APPROVAL' AND "businessUnitId" = @u::uuid ORDER BY number DESC LIMIT 1''', {'u': scope.unit.id})).single;
        await q('''UPDATE sales_orders SET status = 'APPROVED', "holdReason" = NULL WHERE id = @id::uuid''', {'id': order['id']});
        final office = order['office'] as String;
        final wh = (await q('''INSERT INTO warehouses (id, "officeId", name, "updatedAt") VALUES (gen_random_uuid(), @o::uuid, 'TEST WH', now()) RETURNING id::text AS id''', {'o': office})).single['id'] as String;
        final orderLines = await q('SELECT "itemId"::text AS item, qty::float8 AS qty FROM sales_order_lines WHERE "orderId" = @id::uuid', {'id': order['id']});
        for (final l in orderLines) {
          await q('''INSERT INTO stock_entries (id, "businessUnitId", "warehouseId", "itemId", qty, source, "postingDate", "createdBy") VALUES (gen_random_uuid(), @u::uuid, @w::uuid, @i::uuid, 100000, 'OPENING', now()::date, @by)''',
              {'u': scope.unit.id, 'w': wh, 'i': l['item'], 'by': userId});
        }
        final approved = await api.approvedOrders(scope);
        stdout.writeln('approved now ${approved.length}: ${approved.map((a) => '${a.number} qty ${a.qty} delivered ${a.delivered} ${a.status}').join(', ')}');

        // Direct delivery, paid in full, to a distributor.
        final customers = await api.customers(scope);
        final customer = customers.first;
        final item = orderLines.first['item'] as String;
        final rates = await api.rates(scope, officeId: office, customerId: customer.id, priceListId: m.defaultPriceListId, itemIds: [item]);
        final rate = rates[item]?.rate ?? 10;
        stdout.writeln('stock before ${await api.stock(scope, wh, item)} · rate $rate');
        DeliveryInput direct(double paid) => DeliveryInput(
              officeId: office,
              warehouseId: wh,
              customerId: customer.id,
              deliveryDate: api.today,
              salesPersonId: customer.salesPersonId,
              shipToAddressId: customer.addresses.firstOrNull?.id,
              contactPerson: 'Test person, 01700000000',
              discountAmount: 5,
              deliveryCharge: 20,
              paidAmount: paid,
              lines: [OrderLineInput(itemId: item, qty: 4, unitPrice: rate, vatPercent: 5)],
            );
        final p = await api.preview(scope, direct(0));
        stdout.writeln('direct totals items ${p.totals.itemsTotal} vat ${p.totals.vatAmount} disc ${p.totals.discountAmount} total ${p.totals.salesTotal}');
        final saved = await api.create(scope, direct(p.totals.salesTotal));
        stdout.writeln('direct saved ${saved.number} challan ${saved.challanNo}');
        final d = await api.detail(scope, saved.id);
        stdout.writeln('detail ${d!.type}/${d.confirmation} lines ${d.lines.length} total ${d.totals.salesTotal} paid ${d.paid} pending ${d.pending} wh ${d.warehouse}');
        stdout.writeln('stock after ${await api.stock(scope, wh, item)}');
        final col = await q('SELECT c.number, c.amount::float8 AS amount, (SELECT count(*)::int FROM sales_collection_allocations a WHERE a."collectionId" = c.id) AS alloc FROM sales_collections c WHERE c."deliveryId" = @d::uuid', {'d': saved.id});
        stdout.writeln('collection $col');
        final rtm = await q('SELECT count(*)::int AS n FROM rtm_stock_entries WHERE "sourceId" = @d::uuid', {'d': saved.id});
        stdout.writeln('rtm postings ${rtm.single['n']} (distributor: ${(await q('SELECT "isDistributor" FROM customers WHERE id = @id::uuid', {'id': customer.id})).single['isDistributor']})');
        try {
          await api.preview(scope, direct(999999));
        } on SalesException catch (e) {
          stdout.writeln('refused: ${e.message}');
        }

        // Delivery against the order: part of the first line, all of the rest.
        final o = await api.orderForDelivery(scope, order['id'] as String);
        stdout.writeln('order ${o.number} lines ${o.lines.length} charges ${o.deliveryCharge}/${o.unloadingCharge} discount ${o.discountAmount}');
        final part = await api.create(
          scope,
          DeliveryInput(officeId: office, warehouseId: wh, salesOrderId: o.id, deliveryDate: api.today, paymentMethod: o.paymentMethod, orderLines: [(orderLineId: o.lines.first.orderLineId, qty: 1)]),
        );
        stdout.writeln('partial saved ${part.number}; order status ${(await q('SELECT status::text FROM sales_orders WHERE id = @id::uuid', {'id': o.id})).single['status']}');
        final o2 = await api.orderForDelivery(scope, o.id);
        final rest = await api.create(
          scope,
          DeliveryInput(
            officeId: office,
            warehouseId: wh,
            salesOrderId: o.id,
            deliveryDate: api.today,
            paymentMethod: o.paymentMethod,
            orderLines: [for (final l in o2.lines) if (l.remaining > 0) (orderLineId: l.orderLineId, qty: l.remaining)],
          ),
        );
        final rd = await api.detail(scope, rest.id);
        stdout.writeln('rest saved ${rest.number} lines ${rd!.lines.length} total ${rd.totals.salesTotal} disc ${rd.totals.discountAmount}; order status ${(await q('SELECT status::text FROM sales_orders WHERE id = @id::uuid', {'id': o.id})).single['status']}');
        stdout.writeln('events ${(await q('SELECT action FROM sales_order_events WHERE "orderId" = @id::uuid ORDER BY "createdAt"', {'id': o.id})).map((e) => e['action']).join(', ')}');
        try {
          await api.orderForDelivery(scope, o.id);
        } on SalesException catch (e) {
          stdout.writeln('refused: ${e.message}');
        }
        final list = await api.list(scope);
        stdout.writeln('deliveries now ${list.length}: ${list.map((r) => '${r.challanNo} ${r.type} ${r.confirmation} ${r.total}').join(' | ')}');

        // Not enough stock.
        try {
          await api.create(scope, DeliveryInput(officeId: office, warehouseId: wh, customerId: customer.id, deliveryDate: api.today, lines: [OrderLineInput(itemId: item, qty: 9999999, unitPrice: 1)]));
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
