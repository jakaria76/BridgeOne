// Purchase Order inside a transaction that is always rolled back:
//   dart run tool/purchase_order_rollback.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/purchase/po_api.dart';
import 'package:bridge_one/purchase/requisition_api.dart' show RequisitionApi, RequisitionInput, RequisitionLine;

class _Rollback implements Exception {}

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final user = await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first});
    final userId = user!['id'] as String;
    try {
      await db.inTransaction((q) async {
        final api = PurchaseOrderApi(db, userId: userId, query: q);
        final reqApi = RequisitionApi(db, userId: userId, query: q);
        final scope = await api.scope();
        final o = await api.options(scope);
        stdout.writeln('offices ${o.offices.length} · warehouses ${o.warehouses.length} · suppliers ${o.suppliers.length} · items ${o.items.length} · categories ${o.categories.length} · projects ${o.projects.length} · approved reqs ${o.requisitions.length} · terms ${o.terms.length}');
        final live = await api.list(scope, from: DateTime(2020));
        stdout.writeln('existing ${live.length}:');
        for (final p in live) {
          final sum = p.lines.fold(0.0, (s, l) => s + priceLine(l.qty, l.rate, p.subtotal > 0 ? p.discount / p.subtotal * 100 : 0, l.vatPercent).total) + p.shipping;
          stdout.writeln('  ${p.number} ${p.status}→"${p.statusLabel}" ${p.supplier} qty ${p.qty} rec ${p.received} total ${p.total} (lines+ship ${sum.toStringAsFixed(2)}) edit ${p.editable} del ${p.cancellable} close ${p.closable} rev ${p.reversible} by ${p.createdBy}');
        }
        stdout.writeln('search "${live.first.supplier.split(' ').first}": ${(await api.list(scope, search: live.first.supplier.split(' ').first, from: DateTime(2020))).length} · status Completed: ${(await api.list(scope, status: 'Completed', from: DateTime(2020))).length}');

        final office = o.defaultOfficeId!, wh = o.warehouseOf(office)!;
        final supplier = o.suppliers.first;
        final items = o.items.take(2).toList();
        PoInput input({List<PoLine>? lines, String? req, DateTime? expected, String warehouse = '', double disc = 10, double ship = 100, List<String> notes = const ['Rollback test', 'Urgency: High']}) => PoInput(
              officeId: office,
              warehouseId: warehouse.isEmpty ? wh : warehouse,
              supplierId: supplier.id,
              requisitionId: req,
              date: api.today,
              expected: expected ?? api.today.add(const Duration(days: 7)),
              reference: 'REF-1',
              paymentDays: 30,
              notes: notes,
              discountPercent: disc,
              shipping: ship,
              lines: lines ?? [for (final i in items) PoLine(itemId: i.id, code: i.code, name: i.name, uom: i.uom, qty: 10, rate: 12.5, vatPercent: 5, remarks: 'Brand: X')],
            );
        for (final (label, i) in [
          ('no lines', input(lines: const [])),
          ('expected before order', input(expected: api.today.subtract(const Duration(days: 1)))),
          ('zero qty', input(lines: [PoLine(itemId: items[0].id, code: '', name: '', uom: '', qty: 0, rate: 1)])),
          ('foreign warehouse', input(warehouse: o.warehouses.firstWhere((w) => w.officeId != office, orElse: () => (id: wh, name: '', officeId: office)).id)),
        ]) {
          try {
            await api.create(scope, i);
            stdout.writeln('NOT refused: $label');
          } on SalesException catch (e) {
            stdout.writeln('refused $label: ${e.message}');
          }
        }

        // Plain order: 2 × (10 × 12.5) = 250, less 10% = 225, +5% VAT = 236.26 (rounded per line) + 100 charges.
        final a = await api.create(scope, input());
        var rows = await api.list(scope);
        var pa = rows.firstWhere((r) => r.id == a.id);
        stdout.writeln('created ${a.number} ${a.status}: subtotal ${pa.subtotal} disc ${pa.discount} vat ${pa.tax} ship ${pa.shipping} total ${pa.total} terms ${pa.paymentTerms} / ${pa.deliveryTerms} notes "${pa.notes}" history ${pa.history.map((h) => '${h.action} by ${h.by}').join(',')} lines ${pa.lines.map((l) => '${l.qty}×${l.rate} vat ${l.vatPercent} ${l.remarks}').join(' ; ')}');
        final v = vatLine(qty: 10, rate: 105, amount: 0, vatPercent: 5, includesVat: true, amountDriven: false);
        final w = vatLine(qty: 4, rate: 0, amount: 420, vatPercent: 5, includesVat: false, amountDriven: true);
        stdout.writeln('vatLine incl 105@5% → base ${v.baseRate} total ${v.total}; amount 420 for 4 → base ${w.baseRate} total ${w.total}');

        if (pa.editable) {
          await api.update(scope, a.id, input(lines: [PoLine(itemId: items[0].id, code: '', name: '', uom: '', qty: 3, rate: 100)], disc: 0, ship: 0, notes: const ['Edited remark']));
          rows = await api.list(scope);
          pa = rows.firstWhere((r) => r.id == a.id);
          stdout.writeln('edited: ${pa.status} lines ${pa.lines.length} total ${pa.total} notes "${pa.notes}" history ${pa.history.map((h) => h.action).join(',')}');
        } else {
          stdout.writeln('${a.number} is ${pa.status}; edit is not offered (ERP canEdit = Draft/Pending only)');
        }

        // From a requisition: refused while pending, then ORDERED; Delete frees it.
        final r = await reqApi.create(await reqApi.scope(), RequisitionInput(
          officeId: office,
          warehouseId: wh,
          date: api.today,
          requiredDate: api.today.add(const Duration(days: 3)),
          target: 'Employee',
          requester: 'Md. Usuf Ali',
          department: 'Operations',
          inventoryType: 'Inventory Item',
          lines: [RequisitionLine(itemId: items[0].id, code: items[0].code, name: items[0].name, uom: items[0].uom, qty: 5, rate: 20)],
        ));
        try {
          await api.create(scope, input(req: r.id));
          stdout.writeln('NOT refused: pending requisition');
        } on SalesException catch (e) {
          stdout.writeln('refused pending requisition: ${e.message}');
        }
        await q('''UPDATE purchase_requisitions SET status = 'APPROVED' WHERE id = @id::uuid''', {'id': r.id});
        await api.setMethod(scope, r.id, 'QUOTATION');
        stdout.writeln('method set: ${(await q('SELECT "purchaseMethod" AS m, notes FROM purchase_requisitions WHERE id = @id::uuid', {'id': r.id})).single}');
        final o2 = await api.options(scope);
        stdout.writeln('approved req offered in form: ${o2.requisitions.any((x) => x.id == r.id)}');
        final b = await api.create(scope, input(req: r.id, lines: [PoLine(itemId: items[0].id, code: '', name: '', uom: '', qty: 5, rate: 20)]));
        Future<String> reqStatus() async => (await q('SELECT status::text AS s FROM purchase_requisitions WHERE id = @id::uuid', {'id': r.id})).single['s'] as String;
        stdout.writeln('created ${b.number} ${b.status} from ${r.number}: requisition ${await reqStatus()}');
        try {
          await api.setMethod(scope, r.id, 'DIRECT');
          stdout.writeln('NOT refused: method on ordered');
        } on SalesException catch (e) {
          stdout.writeln('refused method on ordered: ${e.message}');
        }
        await api.act(scope, b.id, 'CANCEL', comment: 'test delete');
        stdout.writeln('deleted ${b.number}: ${(await api.list(scope)).firstWhere((x) => x.id == b.id).statusLabel}, requisition ${await reqStatus()}');

        // Close / Reverse on an approved order.
        await q('''UPDATE purchase_orders SET status = 'APPROVED' WHERE id = @id::uuid''', {'id': a.id});
        await api.act(scope, a.id, 'CLOSE');
        Future<String> st() async => (await api.list(scope)).firstWhere((x) => x.id == a.id).status;
        stdout.writeln('close → ${await st()}');
        await api.act(scope, a.id, 'REVERSE');
        stdout.writeln('reverse → ${await st()}');
        await api.act(scope, a.id, 'REVERSE');
        stdout.writeln('reverse again → ${await st()}');
        final received = live.where((p) => p.anyReceived).firstOrNull;
        if (received != null) {
          try {
            await api.act(scope, received.id, 'CANCEL');
            stdout.writeln('NOT refused: delete received');
          } on SalesException catch (e) {
            stdout.writeln('refused delete ${received.number}: ${e.message}');
          }
          try {
            await api.update(scope, received.id, input());
            stdout.writeln('NOT refused: edit received');
          } on SalesException catch (e) {
            stdout.writeln('refused edit ${received.number}: ${e.message}');
          }
        }

        final s = await api.addSupplier(scope, officeId: office, name: 'Rollback Test Supplier', phone: '01700000000', address: 'Dhaka');
        stdout.writeln('supplier ${s.code} ${s.name} · items of ${supplier.name}: ${(await api.supplierItems(supplier.id)).length}');
        throw _Rollback();
      });
    } on _Rollback {
      stdout.writeln('rolled back');
    }
    stdout.writeln('after: orders ${(await db.one('SELECT count(*)::int AS n FROM purchase_orders'))!['n']} · suppliers named test ${(await db.one('''SELECT count(*)::int AS n FROM suppliers WHERE name = 'Rollback Test Supplier' '''))!['n']}');
  } finally {
    await db.close();
  }
}
