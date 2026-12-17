// Purchase Receive inside a transaction that is always rolled back:
//   dart run tool/receive_rollback.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/purchase/receive_api.dart';

class _Rollback implements Exception {}

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final user = await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first});
    final userId = user!['id'] as String;
    try {
      await db.inTransaction((q) async {
        final api = GoodsReceiptApi(db, userId: userId, query: q);
        final scope = await api.scope();
        final from = DateTime(2020);
        final grns = await api.list(scope, from: from);
        stdout.writeln('receipts ${grns.length}:');
        for (final g in grns) {
          stdout.writeln('  ${g.number} ${g.statusLabel} ${g.direct ? 'Direct' : g.orderNumber} ${g.supplier} · ${g.office}/${g.warehouse} qty ${g.qty} vat ${g.vat} total ${g.total} pending ${g.pending} by ${g.receivedBy}');
        }
        stdout.writeln('type PO ${(await api.list(scope, from: from, type: 'PO')).length} · Direct ${(await api.list(scope, from: from, type: 'Direct')).length} · item types ${await api.itemTypes(scope)} · Raw Material ${(await api.list(scope, from: from, itemType: 'Raw Material')).length}');
        final open = await api.approvedOrders(scope, from: from);
        stdout.writeln('approved to receive ${open.length}: ${open.map((p) => '${p.number} ${p.statusLabel} ord ${p.qty} rec ${p.received}').join(' | ')}');

        final po = open.first;
        final line = po.lines.firstWhere((l) => l.outstanding > 0);
        Future<Map<String, dynamic>> snap() async => (await q(
              '''SELECT (SELECT "receivedQuantity"::float8 FROM purchase_order_lines WHERE id = @l::uuid) AS rec, (SELECT status::text FROM purchase_orders WHERE id = @o::uuid) AS po,
                        (SELECT balance::float8 FROM suppliers WHERE id = @s::uuid) AS bal, (SELECT "purchasePrice"::float8 FROM items WHERE id = @i::uuid) AS cost,
                        (SELECT COALESCE(SUM(qty), 0)::float8 FROM stock_entries WHERE "itemId" = @i::uuid AND "warehouseId" = @w::uuid) AS stock''',
              {'l': line.id, 'o': po.id, 's': po.supplierId, 'i': line.itemId, 'w': po.warehouseId},
            ))
                .single;
        final before = await snap();
        stdout.writeln('before: $before (due ${line.outstanding} ${line.uom} of ${line.name})');
        for (final (label, lines) in [
          ('nothing', [ReceiveLine(orderLineId: line.id!, received: 0)]),
          ('over due', [ReceiveLine(orderLineId: line.id!, received: line.outstanding + 1)]),
          ('rejected > received', [ReceiveLine(orderLineId: line.id!, received: 2, rejected: 3)]),
        ]) {
          try {
            await api.receive(scope, po.id, ReceiveInput(date: api.today, lines: lines));
            stdout.writeln('NOT refused: $label');
          } on SalesException catch (e) {
            stdout.writeln('refused $label: ${e.message}');
          }
        }
        final take = line.outstanding >= 3 ? 3.0 : line.outstanding;
        final g = await api.receive(scope, po.id, ReceiveInput(date: api.today, challanNumber: 'CH-1', shipmentDocument: 'LC-9', gatePass: 'DN-2', vatChallan: 'VC-3', supplierInvoice: 'INV-4', remarks: 'Rollback test', lines: [ReceiveLine(orderLineId: line.id!, received: take + 1, rejected: 1)]));
        final after = await snap();
        var row = (await api.list(scope)).firstWhere((x) => x.id == g.id);
        stdout.writeln('received ${g.number} ${g.status}: qty ${row.qty} accepted ${row.accepted} total ${row.total} vat ${row.vat} pending ${row.pending} remarks "${row.remarks}" → $after');

        // Edit Receipt: 4 received (1 rejected) becomes 6 received (1 rejected).
        final edit = await api.editData(scope, row);
        final mine = edit.lines.firstWhere((l) => l.line.id == line.id);
        stdout.writeln('edit data: line received ${mine.received} rejected ${mine.rejected} can take ${mine.due}');
        // The app runs each edit in its own transaction; here a savepoint stands in for that.
        await q('SAVEPOINT before_bad_edit');
        try {
          await api.edit(scope, g.id, ReceiveInput(date: api.today, lines: [ReceiveLine(orderLineId: line.id!, received: mine.due + 5)]));
          stdout.writeln('NOT refused: edit over due');
        } on SalesException catch (e) {
          await q('ROLLBACK TO SAVEPOINT before_bad_edit');
          stdout.writeln('refused edit over due: ${e.message} → ${await snap()}');
        }
        await api.edit(scope, g.id, ReceiveInput(date: api.today, challanNumber: 'CH-1B', vatChallan: 'VC-3B', remarks: 'Edited', labour: 100, other: 50, lines: [ReceiveLine(orderLineId: line.id!, received: 6, rejected: 1)]));
        row = (await api.list(scope)).firstWhere((x) => x.id == g.id);
        stdout.writeln('edited qty: ${row.number} received ${row.qty} accepted ${row.accepted} total ${row.total} (others ${row.othersCost}, note "${row.note}", payment ${row.paymentType}, item type ${row.itemType}, item total ${row.lines.first.priced.gross}, rate ${row.lines.first.unitPrice}) → ${await snap()}');

        // An existing receipt with a posted journal voucher: its JV and GL balances follow the edit.
        final posted0 = grns.firstWhere((x) => x.status == 'RECEIVED');
        Future<String> jv() async {
          final v = (await q('''SELECT j.amount::float8 AS a, j."transactionDate"::text AS d, j."fiscalYear" AS fy, (SELECT string_agg(l.debit::text || '/' || l.credit::text || ' bal ' || a."currentBalance"::text, ', ' ORDER BY l."lineNo")
                                   FROM journal_voucher_lines l JOIN accounts a ON a.id = l."accountId" WHERE l."voucherId" = j.id) AS lines
                                  FROM journal_vouchers j WHERE j."sourceType" = 'PURCHASE_RECEIPT' AND j."sourceId" = @id::uuid''', {'id': posted0.id})).firstOrNull;
          return '$v';
        }
        stdout.writeln('${posted0.number} before: total ${posted0.total} JV ${await jv()}');
        final pe = await api.editData(scope, posted0);
        final first = pe.lines.firstWhere((l) => l.received > 0);
        try {
          await api.edit(scope, posted0.id, ReceiveInput(date: posted0.date, challanNumber: posted0.challanNumber ?? '', lines: [
            for (final l in pe.lines)
              if (l.received > 0) ReceiveLine(orderLineId: l.line.id!, received: l == first ? l.received - 1 : l.received, rejected: l.rejected),
          ]));
          final pr = (await api.list(scope, from: from)).firstWhere((x) => x.id == posted0.id);
          stdout.writeln('${posted0.number} after -1 ${first.line.uom}: total ${pr.total} history ${pr.history.map((h) => h.action).join(',')} JV ${await jv()}');
        } on SalesException catch (e) {
          stdout.writeln('refused edit ${posted0.number}: ${e.message}');
        }
        await api.changeDate(scope, g.id, api.today.subtract(const Duration(days: 1)).isBefore(po.date) ? po.date : api.today.subtract(const Duration(days: 1)));
        row = (await api.list(scope, from: from)).firstWhere((x) => x.id == g.id);
        final posting = (await q('''SELECT DISTINCT "postingDate"::text AS d FROM stock_entries WHERE "sourceId" = @id::uuid''', {'id': g.id})).map((r) => r['d']).toList();
        stdout.writeln('edited: challan ${row.challanNumber} vat ${row.vatChallan} remarks "${row.remarks}" date ${row.date} stock dates $posting history ${row.history.map((h) => h.action).join(',')}');
        try {
          await api.changeDate(scope, g.id, api.today.add(const Duration(days: 1)));
          stdout.writeln('NOT refused: future date');
        } on SalesException catch (e) {
          stdout.writeln('refused future date: ${e.message}');
        }

        await api.reverse(scope, g.id, comment: 'test');
        stdout.writeln('reversed: ${(await api.list(scope, from: from)).firstWhere((x) => x.id == g.id).statusLabel} → ${await snap()}');
        try {
          await api.reverse(scope, g.id);
          stdout.writeln('NOT refused: reverse twice');
        } on SalesException catch (e) {
          stdout.writeln('refused reverse twice: ${e.message}');
        }

        // Direct receive.
        final o = await api.orders.options(scope);
        final office = o.defaultOfficeId!, wh = o.warehouseOf(office)!;
        final item = o.items.first;
        final d = await api.directReceive(
          scope,
          PoInput(officeId: office, warehouseId: wh, supplierId: o.suppliers.first.id, date: api.today, expected: api.today, paymentDays: 0, notes: const ['Direct rollback'], lines: [PoLine(itemId: item.id, code: item.code, name: item.name, uom: item.uom, qty: 4, rate: 50, vatPercent: 5)]),
          ReceiveInput(date: api.today, challanNumber: 'DCH-1', lines: const []),
        );
        final dr = (await api.list(scope)).firstWhere((x) => x.id == d.id);
        final dpo = (await q('SELECT status::text AS s, "paymentTerms", "deliveryTerms" FROM purchase_orders WHERE number = @n', {'n': d.order})).single;
        stdout.writeln('direct ${d.number} ${d.status} order ${d.order} $dpo: direct ${dr.direct} qty ${dr.qty} rate ${dr.lines.first.rate} total ${dr.total} vat ${dr.vat}');
        stdout.writeln('direct type filter: ${(await api.list(scope, type: 'Direct')).map((x) => x.number).toList()}');
        final posted = grns.where((x) => x.status == 'RECEIVED').firstOrNull;
        if (posted != null) {
          try {
            await api.reverse(scope, posted.id);
            stdout.writeln('reversed existing ${posted.number} (allowed by the ERP rules)');
          } on SalesException catch (e) {
            stdout.writeln('refused reverse ${posted.number}: ${e.message}');
          }
        }
        throw _Rollback();
      });
    } on _Rollback {
      stdout.writeln('rolled back');
    }
    stdout.writeln('after: receipts ${(await db.one('SELECT count(*)::int AS n FROM goods_receipts'))!['n']} · orders ${(await db.one('SELECT count(*)::int AS n FROM purchase_orders'))!['n']}');
  } finally {
    await db.close();
  }
}
