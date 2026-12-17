// Purchase Payment inside a transaction that is always rolled back:
//   dart run tool/supplier_payment_rollback.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/purchase/payment_api.dart';

class _Rollback implements Exception {}

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final user = await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first});
    final userId = user!['id'] as String;
    try {
      await db.inTransaction((q) async {
        final api = SupplierPaymentApi(db, userId: userId, query: q);
        final scope = await api.scope();
        final o = await api.options(scope);
        stdout.writeln('offices ${o.offices.length} · suppliers ${o.suppliers.length} · cash ${o.cashAccounts.map((a) => a.name).join(', ')} · banks ${o.bankAccounts.length}');
        final all = await api.invoices(scope);
        final grns = [for (final i in all.invoices) if (i.receiptId != null && i.due > 0) i];
        stdout.writeln('invoices ${all.invoices.length} (GRN open ${grns.length}, bills ${all.invoices.where((i) => i.billId != null && i.receiptId == null).length}) · total due ${all.invoices.fold(0.0, (s, i) => s + i.due).toStringAsFixed(2)}');
        stdout.writeln('pending bills tab ${(await api.bills(scope)).length} · paid tab ${(await api.payments(scope)).length}');
        final grn = grns.first;
        Future<String> snap(String supplier, [String? bank]) async =>
            '${(await q('SELECT balance::float8 AS b FROM suppliers WHERE id = @s::uuid', {'s': supplier})).single['b']}${bank == null ? '' : ' bank ${(await q('SELECT "currentBalance"::float8 AS b FROM bank_accounts WHERE id = @id::uuid', {'id': bank})).single['b']}'}';
        Future<double> dueOf(String key) async => (await api.invoices(scope, supplierId: grn.supplierId)).invoices.firstWhere((i) => i.key == key).due;
        stdout.writeln('GRN ${grn.grnNumber} ${grn.supplier}: total ${grn.total} paid ${grn.paid} due ${grn.due} · balance ${await snap(grn.supplierId)}');
        final office = grn.officeId!;
        final cash = o.cashAccounts.first.id;

        final a = await api.pay(scope, supplierId: grn.supplierId, receiptId: grn.receiptId, officeId: office, method: 'CASH', cashAccountId: cash, amount: 1000, date: api.today);
        stdout.writeln('with Payment Approval: ${a.number} ${a.status} · due ${await dueOf(grn.key)} · balance ${await snap(grn.supplierId)}');
        await api.cancelPayment(scope, a.id, comment: 'test');

        await q('''UPDATE approval_pipelines SET feature = 'Payment Approval (test off)' WHERE feature = 'Payment Approval' ''');
        for (final (label, fn) in [
          ('over due', () => api.pay(scope, supplierId: grn.supplierId, receiptId: grn.receiptId, officeId: office, method: 'CASH', cashAccountId: cash, amount: grn.due + 1, date: api.today)),
          ('cheque without number', () => api.pay(scope, supplierId: grn.supplierId, receiptId: grn.receiptId, officeId: office, method: 'CHEQUE', amount: 10, date: api.today)),
          ('advance with receipt', () => api.pay(scope, supplierId: grn.supplierId, receiptId: grn.receiptId, officeId: office, method: 'CASH', amount: 10, date: api.today, advance: true)),
        ]) {
          try {
            await fn();
            stdout.writeln('NOT refused: $label');
          } on SalesException catch (e) {
            stdout.writeln('refused $label: ${e.message}');
          }
        }
        final b = await api.pay(scope, supplierId: grn.supplierId, receiptId: grn.receiptId, officeId: office, method: 'CASH', cashAccountId: cash, amount: 1000, date: api.today, reference: 'MR-1', narration: 'Test');
        stdout.writeln('paid ${b.number} ${b.status} · due ${await dueOf(grn.key)} · balance ${await snap(grn.supplierId)}');
        final row = (await api.payments(scope)).firstWhere((p) => p.id == b.id);
        stdout.writeln('paid tab: ${row.number} ${row.statusLabel} settles ${row.settles} ${row.methodLabel} ${row.account} ${row.amount}');
        if (o.bankAccounts.isNotEmpty) {
          final bank = o.bankAccounts.first.id;
          final c = await api.pay(scope, supplierId: grn.supplierId, receiptId: grn.receiptId, officeId: office, method: 'BANK', bankAccountId: bank, amount: 500, date: api.today);
          stdout.writeln('bank ${c.number}: ${await snap(grn.supplierId, bank)}');
          await api.cancelPayment(scope, c.id);
          stdout.writeln('cancelled bank payment: ${await snap(grn.supplierId, bank)}');
        }
        final adv = await api.pay(scope, supplierId: grn.supplierId, officeId: office, method: 'CASH', cashAccountId: cash, amount: 300, date: api.today, advance: true);
        final after = await api.invoices(scope, supplierId: grn.supplierId);
        stdout.writeln('advance ${adv.number} ${adv.status}: unapplied ${after.unapplied[grn.supplierId]} · balance ${await snap(grn.supplierId)}');
        // Advance against an open order.
        final orderRow = (await q('''SELECT id::text AS id, "supplierId"::text AS s FROM purchase_orders WHERE status::text = 'APPROVED' LIMIT 1''')).single;
        final orders = await api.supplierOrders(scope, orderRow['s'] as String);
        stdout.writeln('open orders of supplier: ${orders.map((x) => '${x.number} ${x.status} ${x.total} advanced ${x.advanced}').join(' | ')}');
        final adv2 = await api.pay(scope, supplierId: orderRow['s'] as String, orderId: orderRow['id'] as String, officeId: office, method: 'CASH', cashAccountId: cash, amount: 2500, date: api.today, advance: true, narration: 'Payee: Test');
        stdout.writeln('advance on order ${adv2.number} ${adv2.status} · order advanced now ${(await api.supplierOrders(scope, orderRow['s'] as String)).firstWhere((x) => x.id == orderRow['id']).advanced}');
        try {
          await api.pay(scope, supplierId: grn.supplierId, orderId: orderRow['id'] as String, officeId: office, method: 'CASH', cashAccountId: cash, amount: 10, date: api.today, advance: true);
          stdout.writeln('NOT refused: order of another supplier');
        } on SalesException catch (e) {
          stdout.writeln('refused other supplier order: ${e.message}');
        }

        // Payment by GRN: several receives of one supplier, all or none.
        final bySupplier = <String, List<SupplierInvoice>>{};
        for (final i in (await api.invoices(scope)).invoices) {
          if (i.receiptId != null && i.due > 1000) (bySupplier[i.supplierId] ??= []).add(i);
        }
        final many = bySupplier.values.firstWhere((l) => l.length >= 2);
        await q('SAVEPOINT before_bad_batch');
        try {
          await api.payReceipts(scope, supplierId: many[0].supplierId, lines: [(receiptId: many[0].receiptId!, amount: 100), (receiptId: many[1].receiptId!, amount: many[1].due + 1)], officeId: office, method: 'CASH', cashAccountId: cash, date: api.today);
          stdout.writeln('NOT refused: batch over due');
        } on SalesException catch (e) {
          await q('ROLLBACK TO SAVEPOINT before_bad_batch');
          final saved = (await q('SELECT count(*)::int AS n FROM supplier_payments WHERE "supplierId" = @s::uuid', {'s': many[0].supplierId})).single['n'];
          stdout.writeln('refused batch: ${e.message} · payments kept $saved');
        }
        final batch = await api.payReceipts(scope, supplierId: many[0].supplierId, lines: [(receiptId: many[0].receiptId!, amount: 500), (receiptId: many[1].receiptId!, amount: many[1].due)], officeId: office, method: 'CASH', cashAccountId: cash, date: api.today, narration: 'Payee: Test');
        final after2 = {for (final i in (await api.invoices(scope, supplierId: many[0].supplierId)).invoices) i.key: i.due};
        stdout.writeln('batch ${batch.map((b) => '${b.number} ${b.status}').join(', ')}: ${many[0].grnNumber} ${many[0].due} → ${after2[many[0].key]}, ${many[1].grnNumber} ${many[1].due} → ${after2[many[1].key]}');
        await q('''UPDATE approval_pipelines SET feature = 'Payment Approval' WHERE feature = 'Payment Approval (test off)' ''');

        // An approved (opening) bill is paid at once even with the approval stage on.
        final bill = all.invoices.firstWhere((i) => i.billId != null && i.receiptId == null && i.due > 0);
        final d = await api.pay(scope, supplierId: bill.supplierId, billId: bill.billId, officeId: office, method: 'CASH', cashAccountId: cash, amount: 100, date: api.today);
        stdout.writeln('bill ${bill.number} (${bill.billStatus}) paid ${d.number} ${d.status} · due ${bill.due} → ${(await api.invoices(scope, supplierId: bill.supplierId)).invoices.firstWhere((i) => i.key == bill.key).due}');

        // Create Bill on the GRN: pending until approved, so not payable.
        final grn2 = grns.firstWhere((i) => i.billId == null, orElse: () => grn);
        final no = await api.createBill(scope, supplierId: grn2.supplierId, receiptId: grn2.receiptId, number: 'INV-TEST-1', billDate: api.today, dueDate: api.today.add(const Duration(days: 30)));
        final inv = (await api.invoices(scope, supplierId: grn2.supplierId)).invoices.firstWhere((i) => i.receiptId == grn2.receiptId);
        stdout.writeln('bill $no on ${grn2.grnNumber}: number ${inv.number} status ${inv.billStatus} credit days ${inv.creditDays} payable ${inv.payable}');
        try {
          await api.pay(scope, supplierId: grn2.supplierId, receiptId: grn2.receiptId, officeId: office, method: 'CASH', cashAccountId: cash, amount: 10, date: api.today);
          stdout.writeln('NOT refused: pending bill');
        } on SalesException catch (e) {
          stdout.writeln('refused pending bill: ${e.message}');
        }
        for (final (label, fn) in [
          ('same number', () => api.createBill(scope, supplierId: grn2.supplierId, number: 'INV-TEST-1', amount: 50, billDate: api.today)),
          ('second bill on GRN', () => api.createBill(scope, supplierId: grn2.supplierId, receiptId: grn2.receiptId, number: 'INV-TEST-2', billDate: api.today)),
          ('due before bill', () => api.createBill(scope, supplierId: grn2.supplierId, number: 'INV-TEST-3', amount: 50, billDate: api.today, dueDate: api.today.subtract(const Duration(days: 1)))),
        ]) {
          try {
            await fn();
            stdout.writeln('NOT refused: $label');
          } on SalesException catch (e) {
            stdout.writeln('refused $label: ${e.message}');
          }
        }
        // One bill per goods receive when several are ticked; all or none.
        final unbilled = <String, List<SupplierInvoice>>{};
        for (final i in (await api.invoices(scope)).invoices) {
          if (i.receiptId != null && i.billId == null) (unbilled[i.supplierId] ??= []).add(i);
        }
        final several = unbilled.values.firstWhere((l) => l.length >= 2);
        await q('SAVEPOINT before_bad_bills');
        try {
          await api.createReceiptBills(scope, supplierId: several[0].supplierId, receiptIds: [several[0].receiptId!, grn2.receiptId!], number: 'MULTI-BAD', billDate: api.today);
          stdout.writeln('NOT refused: receive of another supplier / already billed');
        } on SalesException catch (e) {
          await q('ROLLBACK TO SAVEPOINT before_bad_bills');
          stdout.writeln('refused bad batch: ${e.message} · bills kept ${(await q('''SELECT count(*)::int AS n FROM supplier_bills WHERE number LIKE 'MULTI-BAD%' ''')).single['n']}');
        }
        final multi = await api.createReceiptBills(scope, supplierId: several[0].supplierId, receiptIds: [several[0].receiptId!, several[1].receiptId!], number: 'MULTI-1', billDate: api.today, dueDate: api.today.add(const Duration(days: 15)), remarks: 'VAT Challan: VC-9 | Deductions: VDS 100');
        final mb = (await api.bills(scope, supplierId: several[0].supplierId)).where((x) => x.number.startsWith('MULTI-1')).toList();
        stdout.writeln('multi bills $multi: ${mb.map((b) => '${b.number} ${b.grnNumber} ${b.amount} ${b.statusLabel} "${b.remarks}"').join(' | ')}');
        final pending = (await api.bills(scope)).firstWhere((x) => x.number == 'INV-TEST-1');
        await api.cancelBill(scope, pending.id, 'test');
        stdout.writeln('cancelled bill ${pending.number} (${pending.statusLabel})');
        final before = await snap(grn2.supplierId);
        await api.createBill(scope, supplierId: grn2.supplierId, number: 'ADHOC-TEST', amount: 750, billDate: api.today, remarks: 'Service');
        final adhoc = (await api.bills(scope)).firstWhere((x) => x.number == 'ADHOC-TEST');
        stdout.writeln('ad-hoc bill: balance $before → ${await snap(grn2.supplierId)} · due ${adhoc.due} ${adhoc.statusLabel}');
        await api.cancelBill(scope, adhoc.id, 'test');
        stdout.writeln('cancelled ad-hoc: ${await snap(grn2.supplierId)}');
        throw _Rollback();
      });
    } on _Rollback {
      stdout.writeln('rolled back');
    }
    stdout.writeln('after: payments ${(await db.one('SELECT count(*)::int AS n FROM supplier_payments'))!['n']} · bills ${(await db.one('SELECT count(*)::int AS n FROM supplier_bills'))!['n']} · pipeline ${(await db.one('''SELECT count(*)::int AS n FROM approval_pipelines WHERE feature = 'Payment Approval' '''))!['n']}');
  } finally {
    await db.close();
  }
}
