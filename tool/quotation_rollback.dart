// Checks Sales Quotation end to end inside a transaction that is always rolled back:
//   dart run tool/quotation_rollback.dart <phone>
// Adds two sample offers, prices and saves a quotation, reads it back, then throws so
// nothing is kept.
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/sales/quotation_api.dart';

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
        final api = QuotationApi(db, userId: userId, query: q);
        final scope = await api.scope();
        stdout.writeln('unit ${scope.unit.name} · offices ${scope.offices.map((o) => o.name).join(', ')} · may create ${scope.may('create')} · hide stock ${scope.hideStock}');
        final masters = await api.masters(scope);
        stdout.writeln('items ${masters.items.length} · categories ${masters.categories.length}/${masters.subCategories.length} · types ${masters.itemTypes.length} · terms ${masters.terms.length}');
        final first = await api.customers(scope);
        final savar = await api.customers(scope, search: 'savar');
        stdout.writeln('customers ${first.length} (first: ${first.first.label}) · "savar" ${savar.length}');

        // Two items with a Standard Price, for a Discount offer (10 % on A) and an Item offer (buy 2 B get 1 B).
        final priced = await q('''SELECT DISTINCT i.id::text AS id, i.code, i.name, i.uom FROM items i JOIN standard_prices s ON s."itemId" = i.id
            WHERE i."businessUnitId" = @u::uuid AND i."isActive" AND i."canBeSold" ORDER BY i.code LIMIT 2''', {'u': scope.unit.id});
        if (priced.length < 2) throw 'Need two priced items.';
        final a = priced[0], b = priced[1];
        Future<String> offer(String kind, String name) async =>
            (await q('''INSERT INTO sales_offers (id, "businessUnitId", kind, name, "isActive", "createdAt", "updatedAt") VALUES (gen_random_uuid(), @u::uuid, @k, @n, true, now(), now()) RETURNING id::text AS id''',
                    {'u': scope.unit.id, 'k': kind, 'n': name}))
                .single['id'] as String;
        final d = await offer('DISCOUNT', 'TEST 10%');
        await q('''INSERT INTO sales_offer_discount_lines (id, "offerId", "sortOrder", "itemId", "discountType", amount) VALUES (gen_random_uuid(), @o::uuid, 1, @i::uuid, 'PERCENT', 10)''', {'o': d, 'i': a['id']});
        final f = await offer('ITEM', 'TEST B2G1');
        await q('''INSERT INTO sales_offer_item_lines (id, "offerId", "sortOrder", "sellingItemId", "sellingUom", "sellingQty", "offerItemId", "offerUom", "offerQty") VALUES (gen_random_uuid(), @o::uuid, 1, @i::uuid, @uom, 2, @i::uuid, @uom, 1)''',
            {'o': f, 'i': b['id'], 'uom': b['uom']});

        final customer = first.first;
        final office = scope.offices.first.id;
        final rates = await api.rates(scope, officeId: office, customerId: customer.id, qtyOf: {a['id'] as String: 10, b['id'] as String: 4});
        for (final e in rates.entries) {
          stdout.writeln('rate ${e.key == a['id'] ? a['code'] : b['code']}: ${e.value.rate} (${e.value.source}) min ${e.value.minSalesPrice} vat ${e.value.vatPercent}');
        }
        final rateA = rates[a['id']]!.rate ?? 100, rateB = rates[b['id']]!.rate ?? 50;
        final input = QuotationInput(
          officeId: office,
          customerId: customer.id,
          quotationDate: api.today,
          validTill: api.today.add(const Duration(days: QuotationApi.validityDays)),
          contactMobile: customer.phone ?? '',
          subject: 'Rollback check',
          terms: masters.terms,
          lines: [
            QuotationLineInput(itemId: a['id'] as String, qty: 10, rate: rateA, vatPercent: 5),
            QuotationLineInput(itemId: b['id'] as String, qty: 4, rate: rateB),
          ],
        );
        final preview = await api.preview(scope, input);
        for (final l in preview.lines) {
          stdout.writeln('line ${l.code} ${l.qty} x ${l.rate} disc ${l.discountPercent}% vat ${l.vatPercent}%${l.free ? ' FREE "${l.description}"' : ''}');
        }
        final t = preview.totals;
        stdout.writeln('totals qty ${t.totalQty} sub ${t.subTotal} disc ${t.discountAmount} vat ${t.vatAmount} ait ${t.aitAmount} grand ${t.grandTotal}');
        stdout.writeln('expect: A 10% offer discount, B 2 free, grand = ${round2(10 * rateA * 0.9 * 1.05) + round2(4 * rateB)} (approx)');

        try {
          await api.preview(scope, QuotationInput(officeId: office, customerId: customer.id, quotationDate: api.today, validTill: api.today, lines: [QuotationLineInput(itemId: a['id'] as String, qty: 1, rate: 0.01)]));
          stdout.writeln('min price: not set for ${a['code']}');
        } on SalesException catch (e) {
          stdout.writeln('min price: ${e.message}');
        }

        final saved = await api.create(scope, input);
        stdout.writeln('saved ${saved.number}');
        final detail = (await api.detail(scope, saved.id))!;
        stdout.writeln('detail ${detail.number} ${quotationStatusLabels[detail.status]} ${detail.customer} lines ${detail.lines.length} total ${detail.total} terms ${detail.terms.length}');
        final listed = await api.list(scope, search: saved.number);
        stdout.writeln('list by number: ${listed.map((r) => '${r.number} ${r.total}').join(', ')}');
        final pending = await api.list(scope, status: 'DRAFT');
        stdout.writeln('pending ${pending.length}');
        throw _Rollback();
      });
    } on _Rollback {
      stdout.writeln('rolled back');
    }
  } finally {
    await db.close();
  }
}
