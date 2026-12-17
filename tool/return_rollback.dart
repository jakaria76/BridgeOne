// Checks Sales Return end to end inside a transaction that is always rolled back:
//   dart run tool/return_rollback.dart <phone>
// Makes a sample warehouse with stock and two direct deliveries, then raises partial, full,
// market and without-reference returns, reads them back, tries what must be refused, and
// throws so nothing is kept.
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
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
        final deliveries = SalesDeliveryApi(db, userId: userId, query: q);
        final api = SalesReturnApi(db, userId: userId, query: q);
        final scope = await api.scope();
        stdout.writeln('unit ${scope.unit.name} · may create ${scope.may('create')}');
        stdout.writeln('returnable ${(await api.returnableDeliveries(scope)).length} · returns ${(await api.list(scope)).length}');
        final m = await api.masters(scope);
        stdout.writeln('items ${m.items.length} · reasons ${m.reasons.length} · price lists ${m.priceLists.length} · warehouses ${m.warehouses.length} · sales forces ${m.salesPersons.length}');

        // A sample warehouse with stock, and two direct deliveries of two items.
        final office = scope.offices.first.id;
        final wh = (await q('''INSERT INTO warehouses (id, "officeId", name, "updatedAt") VALUES (gen_random_uuid(), @o::uuid, 'TEST WH', now()) RETURNING id::text AS id''', {'o': office})).single['id'] as String;
        final items = m.items.take(2).toList();
        for (final i in items) {
          await q('''INSERT INTO stock_entries (id, "businessUnitId", "warehouseId", "itemId", qty, source, "postingDate", "createdBy") VALUES (gen_random_uuid(), @u::uuid, @w::uuid, @i::uuid, 1000, 'OPENING', now()::date, @by)''',
              {'u': scope.unit.id, 'w': wh, 'i': i.id, 'by': userId});
        }
        final customer = (await api.customers(scope)).first;
        Future<String> deliver() async => (await deliveries.create(
              scope,
              DeliveryInput(
                officeId: office,
                warehouseId: wh,
                customerId: customer.id,
                deliveryDate: api.today,
                discountAmount: 10,
                lines: [
                  OrderLineInput(itemId: items[0].id, qty: 10, unitPrice: 120, vatPercent: 5, aitPercent: 2),
                  OrderLineInput(itemId: items[1].id, qty: 4, unitPrice: 75.5, vatPercent: 0),
                ],
              ),
            ))
                .id;
        final d1 = await deliver(), d2 = await deliver(), d3 = await deliver();
        final rows = await api.returnableDeliveries(scope);
        stdout.writeln('returnable now ${rows.length}: ${rows.take(3).map((r) => '${r.number} ${SalesReturnApi.deliveryTypeLabels[r.deliveryType]} deli ${r.deliveredQty} ret ${r.returnedQty} total ${r.totalAmount} full ${r.canReturnFull}').join(' | ')}');

        // Partial: 3 of the first line.
        var d = await api.deliveryForReturn(scope, d1);
        final l0 = d.lines[0];
        stdout.writeln('delivery ${d.number} items ${d.itemsTotal} disc ${d.discountAmount} total ${d.totalAmount}; line0 qty ${l0.deliveredQty} base ${l0.baseAmount} vat ${l0.vatAmount} ait ${l0.aitAmount} amount ${l0.amount}');
        final share = 3 / l0.deliveredQty;
        final hand = round2(round2(l0.baseAmount * share) + round2(l0.vatAmount * share) + round2(l0.aitAmount * share));
        final handDisc = round2(d.discountAmount * hand / d.itemsTotal);
        final whId = m.warehouseOf(office, preferred: d.warehouseId) ?? wh;
        ReturnInput partial(String id, List<({String deliveryLineId, double qty, String? reason})> lines, {String kind = 'SALES', String mode = 'PARTIAL'}) =>
            ReturnInput(mode: mode, kind: kind, officeId: office, warehouseId: whId == wh ? wh : wh, returnDate: api.today, deliveryId: id, refLines: lines, refNo: 'T-REF', remarks: 'rollback test');
        final pv = await api.preview(scope, partial(d1, [(deliveryLineId: l0.deliveryLineId, qty: 3, reason: 'Damaged')]));
        stdout.writeln('partial preview items ${pv.totals.itemsTotal} (hand $hand) disc ${pv.totals.discountAmount} (hand $handDisc) total ${pv.totals.totalAmount}');
        final s1 = await api.create(scope, partial(d1, [(deliveryLineId: l0.deliveryLineId, qty: 3, reason: 'Damaged')]));
        stdout.writeln('partial saved ${s1.number}');
        try {
          await api.create(scope, partial(d1, [for (final l in d.lines) (deliveryLineId: l.deliveryLineId, qty: l.deliveredQty, reason: null)], mode: 'FULL'));
        } on SalesException catch (e) {
          stdout.writeln('refused full: ${e.message}');
        }
        try {
          await api.create(scope, partial(d1, [(deliveryLineId: l0.deliveryLineId, qty: 8, reason: null)]));
        } on SalesException catch (e) {
          stdout.writeln('refused over: ${e.message}');
        }
        d = await api.deliveryForReturn(scope, d1);
        stdout.writeln('after partial: ${d.lines.map((l) => '${l.code} ret ${l.returnedQty} left ${l.returnable}').join(', ')}');
        final s2 = await api.create(scope, partial(d1, [for (final l in d.lines) (deliveryLineId: l.deliveryLineId, qty: l.returnable, reason: 'Excess Order')]));
        final r1 = (await api.returnableDeliveries(scope)).firstWhere((r) => r.id == d1);
        stdout.writeln('rest saved ${s2.number}; delivery ret ${r1.returnedQty}/${r1.deliveredQty} canReturn ${r1.canReturn}');

        // Full return of the second delivery; short full refused first.
        final f = await api.deliveryForReturn(scope, d2);
        try {
          await api.create(scope, partial(d2, [(deliveryLineId: f.lines[0].deliveryLineId, qty: f.lines[0].deliveredQty, reason: null)], mode: 'FULL'));
        } on SalesException catch (e) {
          stdout.writeln('refused short full: ${e.message}');
        }
        final s3 = await api.create(scope, partial(d2, [for (final l in f.lines) (deliveryLineId: l.deliveryLineId, qty: l.deliveredQty, reason: 'Wrong Item')], mode: 'FULL'));
        final full = await api.detail(scope, s3.id);
        stdout.writeln('full saved ${s3.number}: qty ${full!.totals.totalQty} items ${full.totals.itemsTotal} disc ${full.totals.discountAmount} total ${full.totals.totalAmount} (delivery total ${f.totalAmount}) status ${full.statusLabel}');

        // Market return, partial of the third delivery.
        final g = await api.deliveryForReturn(scope, d3);
        final s4 = await api.create(scope, partial(d3, [(deliveryLineId: g.lines[1].deliveryLineId, qty: 1, reason: null)], kind: 'MARKET'));
        stdout.writeln('market saved ${s4.number}');

        // Without reference: including VAT, then without invoice.
        ReturnInput wor({required bool incl, required bool noInvoice}) => ReturnInput(
              mode: 'WITHOUT_REFERENCE',
              officeId: office,
              warehouseId: wh,
              returnDate: api.today,
              customerId: customer.id,
              priceIncludesVat: incl,
              withoutInvoice: noInvoice,
              shippingAddress: 'Test address',
              reason: 'Shop closed',
              lines: [ReturnLineInput(itemId: items[0].id, qty: 2, rate: 105, vatPercent: 5, reason: 'Expired')],
            );
        for (final (incl, noInv) in [(true, false), (false, false), (true, true)]) {
          final p = await api.preview(scope, wor(incl: incl, noInvoice: noInv));
          stdout.writeln('w/o ref incl $incl noInvoice $noInv: base ${p.totals.itemsBase} vat ${p.totals.vatAmount} total ${p.totals.totalAmount}');
        }
        final s5 = await api.create(scope, wor(incl: true, noInvoice: false));
        final w = await api.detail(scope, s5.id);
        stdout.writeln('w/o ref saved ${s5.number}: delivery ${w!.deliveryNumber} customer ${w.customerCode} ship ${w.shippingAddress} reason ${w.reason} line reason ${w.lines.first.reason}');
        try {
          await api.create(scope, ReturnInput(mode: 'WITHOUT_REFERENCE', officeId: office, warehouseId: wh, returnDate: api.today, customerId: customer.id));
        } on SalesException catch (e) {
          stdout.writeln('refused empty: ${e.message}');
        }
        final otherWh = m.warehouses.where((x) => x.officeId != office).firstOrNull;
        if (otherWh != null) {
          try {
            await api.create(scope, ReturnInput(mode: 'WITHOUT_REFERENCE', officeId: office, warehouseId: otherWh.id, returnDate: api.today, customerId: customer.id, lines: [ReturnLineInput(itemId: items[0].id, qty: 1, rate: 1)]));
          } on SalesException catch (e) {
            stdout.writeln('refused warehouse: ${e.message}');
          }
        }

        // Lists, reasons, rates.
        final all = await api.list(scope);
        stdout.writeln('returns ${all.length}: ${all.map((r) => '${r.number} ${r.kind}/${r.mode}/${r.status} ${r.totalAmount}').join(' | ')}');
        stdout.writeln('market ${(await api.list(scope, kind: 'MARKET')).map((r) => '${r.number} ${SalesReturnApi.marketStageLabels[r.marketStage]}').join(', ')}');
        stdout.writeln('search T-REF ${(await api.list(scope, search: 'T-REF')).length} · mode FULL ${(await api.list(scope, mode: 'FULL')).length}');
        stdout.writeln('lines ${(await q('SELECT count(*)::int AS n FROM sales_return_lines l JOIN sales_returns r ON r.id = l."returnId" WHERE r.remarks = @r OR r.reason = @s', {'r': 'rollback test', 's': 'Shop closed'})).single['n']}');
        await api.addReason(scope, 'Test Reason X');
        try {
          await api.addReason(scope, 'test reason x');
        } on SalesException catch (e) {
          stdout.writeln('refused reason: ${e.message}');
        }
        stdout.writeln('reasons now ${(await api.reasons(scope)).length}');
        stdout.writeln('return rate ${await api.returnRate(scope, itemId: items[0].id, date: api.today, reason: 'Damaged')}');
        stdout.writeln('rate for: damaged ${returnRateFor((damage: 1, expire: 2, both: 3, sound: 4), 'Packet Torn')} expired ${returnRateFor((damage: 1, expire: 2, both: 3, sound: 4), 'Short Expiry')} sound ${returnRateFor((damage: 1, expire: 2, both: 3, sound: 4), 'Wrong Item')}');
        throw _Rollback();
      });
    } on _Rollback {
      stdout.writeln('rolled back');
    }
    final left = await db.one("SELECT (SELECT count(*)::int FROM sales_returns) AS returns, (SELECT count(*)::int FROM sales_deliveries) AS deliveries, (SELECT count(*)::int FROM warehouses WHERE name = 'TEST WH') AS wh, (SELECT count(*)::int FROM sales_return_reasons) AS reasons");
    stdout.writeln('after rollback: $left');
  } finally {
    await db.close();
  }
}
