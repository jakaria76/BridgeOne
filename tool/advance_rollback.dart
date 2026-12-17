// Checks Advance Collection inside a transaction that is always rolled back:
//   dart run tool/advance_rollback.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/sales/advance_api.dart';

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
        final api = AdvanceCollectionApi(db, userId: userId, query: q);
        final scope = await api.scope();
        stdout.writeln('unit ${scope.unit.name} · may create ${scope.may('create')} · master ${scope.actions == null} · advances ${(await api.list(scope)).length}');
        final m = await api.masters(scope);
        stdout.writeln('offices ${m.offices.length} (default ${m.offices.where((o) => o.id == m.defaultOfficeId).firstOrNull?.name}) · employees ${m.employees.length} · accounts ${m.accounts.length} · receivable ${m.receivable}');
        final customers = await api.customers(scope);
        final cash = m.accounts.firstWhere((a) => a.name.toLowerCase().contains('cash'), orElse: () => m.accounts.first);
        final employee = m.myEmployeeId ?? m.employees.first.id;
        AdvanceHeader header(String type, {String narration = ''}) =>
            AdvanceHeader(officeId: m.defaultOfficeId!, date: api.today, employeeId: employee, voucherType: type, project: 'Test project', narration: narration, cashAccountId: cash.id);
        try {
          await api.create(scope, header('CASH_RECEIVE'), [AdvanceLine(customerId: customers[0].id, amount: 100)], controlAmount: 150);
        } on SalesException catch (e) {
          stdout.writeln('refused control: ${e.message}');
        }
        try {
          await api.create(scope, header('CASH_RECEIVE'), [AdvanceLine(customerId: customers[0].id, amount: 100, adjustmentAmount: 200)]);
        } on SalesException catch (e) {
          stdout.writeln('refused adjustment: ${e.message}');
        }
        final saved = await api.create(scope, header('BANK_RECEIVE', narration: 'TXN-ROLLBACK-1'), [
          AdvanceLine(customerId: customers[0].id, amount: 30000, remarks: 'row 1'),
          AdvanceLine(customerId: customers[1].id, amount: 40000, adjustmentAmount: 500),
        ], controlAmount: 70000);
        stdout.writeln('saved ${saved.map((s) => '${s.number}/${s.status}').join(', ')}');
        for (final s in saved) {
          final v = await q('''SELECT v."voucherNumber", v.status, v."totalDebit"::float8 AS dr, v.narration, v."fiscalYear", v."referenceNumber",
                                      (SELECT string_agg(l."accountCode" || ' ' || l.debit::text || '/' || l.credit::text || coalesce(' ' || l."partnerName", ''), ' | ' ORDER BY l."lineNo") FROM journal_voucher_lines l WHERE l."voucherId" = v.id) AS lines
                                 FROM journal_vouchers v WHERE v."sourceType" = 'SALES_COLLECTION' AND v."sourceId" = @id::uuid''', {'id': s.id});
          stdout.writeln('  voucher $v');
        }
        try {
          await api.create(scope, header('BANK_RECEIVE', narration: 'txn-rollback-1'), [AdvanceLine(customerId: customers[2].id, amount: 10)]);
        } on SalesException catch (e) {
          stdout.writeln('refused txn: ${e.message}');
        }
        var rows = await api.list(scope);
        stdout.writeln('list: ${rows.take(2).map((r) => '${r.voucherNumber ?? r.number} ${r.statusLabel} at ${r.waitingStage} amount ${r.amount} adjust ${r.allocated} remaining ${r.remaining} canModify ${r.canModify}').join(' | ')}');
        stdout.writeln('search TXN ${(await api.list(scope, search: 'TXN-ROLLBACK')).length}');

        // Pencil: change the first one's amount; its voucher is made again.
        final cashOne = await api.create(scope, header('CASH_RECEIVE'), [AdvanceLine(customerId: customers[2].id, amount: 30000)]);
        final first = cashOne.single.id;
        await api.updateAmount(scope, first, 35000);
        final after = (await api.list(scope)).firstWhere((r) => r.id == first);
        final vs = await q('''SELECT "voucherNumber", "totalDebit"::float8 AS dr, status FROM journal_vouchers WHERE "sourceType" = 'SALES_COLLECTION' AND "sourceId" = @id::uuid''', {'id': first});
        stdout.writeln('updated: amount ${after.amount} ${after.statusLabel} · vouchers $vs');

        // A stage approved: it is In Progress and can no longer change.
        await q('''INSERT INTO document_approvals (id, feature, "documentId", "businessUnitId", "stageNo", "stageName", "approvalOrder", "requiredCount", "approverUserIds", "approvedUserIds", status, "actedBy", "createdAt", "updatedAt")
                   VALUES (gen_random_uuid(), 'Sales Collection', @doc, @u::uuid, 1, 'Test stage', 'ANY', 1, ARRAY[]::uuid[], ARRAY[@by]::varchar[], 'APPROVED', @by, now(), now())''', {'doc': first, 'u': scope.unit.id, 'by': userId});
        rows = await api.list(scope);
        final started = rows.firstWhere((r) => r.id == first);
        stdout.writeln('after a stage: ${started.statusLabel} canModify ${started.canModify}');
        try {
          await api.updateAmount(scope, first, 1);
        } on SalesException catch (e) {
          stdout.writeln('refused edit: ${e.message}');
        }
        final orders = await api.orders(scope, customers[0].id);
        stdout.writeln('orders of ${customers[0].code}: ${orders.length}');
        throw _Rollback();
      });
    } on _Rollback {
      stdout.writeln('rolled back');
    }
    stdout.writeln('after rollback: ${await db.one("SELECT (SELECT count(*)::int FROM sales_collections) AS collections, (SELECT count(*)::int FROM journal_vouchers WHERE \"sourceType\" = 'SALES_COLLECTION') AS vouchers, (SELECT count(*)::int FROM document_approvals WHERE feature = 'Sales Collection') AS approvals")}');
  } finally {
    await db.close();
  }
}
