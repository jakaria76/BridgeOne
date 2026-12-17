// Checks Sales Order end to end inside a transaction that is always rolled back:
//   dart run tool/order_rollback.dart <phone>
// Lists orders, prices and places one (cash, then credit for the hold rule), reads it back,
// then throws so nothing is kept.
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/sales/order_api.dart';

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
        final api = SalesOrderApi(db, userId: userId, query: q);
        final scope = await api.scope();
        stdout.writeln('unit ${scope.unit.name} · offices ${scope.offices.length} · may create ${scope.may('create')} · hide stock ${scope.hideStock}');
        final rows = await api.list(scope);
        stdout.writeln('orders ${rows.length}');
        for (final r in rows.take(12)) {
          stdout.writeln('  ${r.number} ${r.date.toIso8601String().substring(0, 10)} ${r.customer} · ${r.salesPerson} ${r.total} ${r.status}/${r.viewStatus} ${r.holdReason}');
        }
        if (rows.isNotEmpty) {
          final d = await api.detail(scope, rows.first.id);
          stdout.writeln('detail ${d?.number} lines ${d?.lines.length} events ${d?.events.length} total ${d?.totals.salesTotal} ${d?.viewStatus}');
        }
        final m = await api.masters(scope);
        stdout.writeln('items ${m.items.length} · price types ${m.priceTypes.map((p) => p.name).join(', ')} (default ${m.dealerPriceId}) · territories ${m.territories.length} · persons ${m.salesPersons.length} · terms "${m.terms}"');
        final customers = await api.customers(scope);
        stdout.writeln('customers ${customers.length}; with sales person ${customers.where((c) => c.salesPersonId != null).length}; with addresses ${customers.where((c) => c.addresses.isNotEmpty).length}');
        if (m.territories.isNotEmpty) {
          stdout.writeln('in ${m.territories.first.name}: ${(await api.customers(scope, territoryId: m.territories.first.id)).length}');
        }
        final customer = customers.firstWhere((c) => c.addresses.isNotEmpty, orElse: () => customers.first);
        final credit = await api.credit(scope, customer.id);
        stdout.writeln('credit ${customer.name}: limit ${credit.creditLimit} outstanding ${credit.outstanding} overdue ${credit.overdue} open ${credit.openOrders} available ${credit.available}');

        final office = scope.offices.firstWhere((o) => o.name == 'HO-Sales and Marketing', orElse: () => scope.offices.first).id;
        final priced = await q('''SELECT DISTINCT i.id::text AS id, i.code, i.name FROM items i JOIN standard_prices s ON s."itemId" = i.id
            WHERE i."businessUnitId" = @u::uuid AND i."isActive" AND i."canBeSold" ORDER BY i.code LIMIT 2''', {'u': scope.unit.id});
        final a = priced[0]['id'] as String, b = priced[1]['id'] as String;
        final rates = await api.rates(scope, officeId: office, customerId: customer.id, priceListId: m.dealerPriceId, qtyOf: {a: 0, b: 0});
        final pos = await api.itemPosition(scope, office, a);
        stdout.writeln('rate A ${rates[a]?.rate} (${rates[a]?.source}) vat ${rates[a]?.vatPercent} ait ${rates[a]?.aitPercent} · B ${rates[b]?.rate} · stock ${pos.stock} pending ${pos.pending}');
        final quotes = await api.openQuotations(scope, officeId: office);
        stdout.writeln('open quotations ${quotes.length}');

        OrderInput input(String method) => OrderInput(
              officeId: office,
              customerId: customer.id,
              salesPersonId: customer.salesPersonId,
              priceListId: m.dealerPriceId,
              shipToAddressId: customer.addresses.where((x) => x.isDefault).firstOrNull?.id ?? customer.addresses.firstOrNull?.id,
              paymentMethod: method,
              orderDate: api.today,
              expectedDeliveryDate: api.today.add(const Duration(days: 1)),
              terms: m.terms,
              discountAmount: 10,
              deliveryCharge: 50,
              lines: [
                OrderLineInput(itemId: a, qty: 10, unitPrice: rates[a]?.rate ?? 100, discountPercent: 5, vatPercent: 5),
                OrderLineInput(itemId: b, qty: 3, unitPrice: rates[b]?.rate ?? 50),
              ],
            );
        final p = await api.preview(scope, input('CASH'));
        for (final l in p.lines) {
          stdout.writeln('line ${l.code} ${l.qty} ${l.uom} (${l.altUom} ${l.altUomFactor}) x ${l.unitPrice} disc ${l.discountPercent}% vat ${l.vatPercent}% mrp ${l.mrp}');
        }
        final t = p.totals;
        stdout.writeln('totals qty ${t.totalQty} items ${t.itemsTotal} base ${t.itemsBase} vat ${t.vatAmount} ait ${t.aitAmount} disc ${t.discountAmount} delivery ${t.deliveryCharge} sales ${t.salesTotal} · hold ${p.holdReason} · ship "${p.shippingAddress}"');
        final saved = await api.create(scope, input('CASH'));
        stdout.writeln('saved ${saved.number}');
        final d = await api.detail(scope, saved.id);
        stdout.writeln('detail ${d!.status}/${d.viewStatus} ${d.holdReason} lines ${d.lines.length} total ${d.totals.salesTotal} events ${d.events.map((e) => '${e.action}: ${e.remarks}').join(' | ')}');
        stdout.writeln('in list: ${(await api.list(scope, search: saved.number)).length}');
        final credit2 = await api.credit(scope, customer.id);
        stdout.writeln('open orders now ${credit2.openOrders}');

        // Credit order against a 1 Taka limit is held.
        await q('UPDATE customers SET "creditLimit" = 1 WHERE id = @id::uuid', {'id': customer.id});
        final held = await api.preview(scope, input('CREDIT'));
        stdout.writeln('credit hold: ${held.holdReason} — ${held.holdMessage}');

        for (final bad in [
          OrderInput(officeId: office, customerId: customer.id, orderDate: api.today, expectedDeliveryDate: api.today.subtract(const Duration(days: 1)), lines: [OrderLineInput(itemId: a, qty: 1, unitPrice: 1)]),
          OrderInput(officeId: office, customerId: customer.id, orderDate: api.today, expectedDeliveryDate: api.today, lines: [OrderLineInput(itemId: a, qty: 1, unitPrice: 1), OrderLineInput(itemId: a, qty: 2, unitPrice: 1)]),
          OrderInput(officeId: office, customerId: customer.id, orderDate: api.today, expectedDeliveryDate: api.today, discountAmount: 999, lines: [OrderLineInput(itemId: a, qty: 1, unitPrice: 1)]),
        ]) {
          try {
            await api.preview(scope, bad);
            stdout.writeln('bad input passed!');
          } on SalesException catch (e) {
            stdout.writeln('refused: ${e.message}');
          }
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
