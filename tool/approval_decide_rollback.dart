// Opens, reviews, approves and rejects pending documents through Multi Layer Approval inside a
// transaction that is always rolled back:
//   dart run tool/approval_decide_rollback.dart <phone> [category id ...]
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/approvals/approval_api.dart';
import 'package:bridge_one/approvals/approval_engine.dart' show ApprovalException;
import 'package:bridge_one/core/database.dart';

class _Rollback implements Exception {}

/// Everything goes through the one transaction being rolled back.
class _InTransaction extends Database {
  _InTransaction(this.q) : super(url: 'postgresql://unused:unused@unused/unused');
  final Query q;
  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) => q(sql, params);
  @override
  Future<T> inTransaction<T>(Future<T> Function(Query q) fn) async {
    // A refused decision undoes its own writes, as its transaction would.
    await q('SAVEPOINT decision');
    try {
      return await fn(q);
    } on ApprovalException {
      await q('ROLLBACK TO SAVEPOINT decision');
      rethrow;
    }
  }
}

const _count = '''SELECT (SELECT count(*) FROM journal_vouchers WHERE status = 'PENDING')::int AS vouchers, (SELECT count(*) FROM sales_orders WHERE status::text = 'PENDING_APPROVAL')::int AS orders,
  (SELECT count(*) FROM purchase_requisitions WHERE status::text = 'PENDING')::int AS requisitions, (SELECT count(*) FROM purchase_orders WHERE status::text = 'PENDING')::int AS purchases,
  (SELECT count(*) FROM inventory_documents)::int AS inventory, (SELECT count(*) FROM sales_collections)::int AS advances, (SELECT count(*) FROM document_approvals)::int AS stages, (SELECT count(*) FROM user_notifications)::int AS notes, (SELECT count(*) FROM sales_order_events)::int AS events, (SELECT sum("currentBalance") FROM accounts)::float8 AS balances''';

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    stdout.writeln('before: ${await db.one(_count)}');
    try {
      await db.inTransaction((q) async {
        final me = (await q('SELECT id::text AS id, name FROM users WHERE phone = @p', {'p': args.first})).single;
        final inside = _InTransaction(q);
        final api = ApprovalApi(inside, userId: me['id'] as String, userName: me['name'] as String);
        // Decides a document as whoever its current stage waits for (without a stage: the login given).
        Future<String> step(String id, {required bool approve}) async {
          final item = (await api.list(ApprovalView.public)).firstWhere((i) => i.id == id);
          final turn = item.stage.turnIds ?? const <String>[];
          if (turn.isEmpty || turn.contains(me['id'])) return 'me: ${await api.decide(item, approve: approve, comment: 'Rollback test')}';
          try {
            return 'TOO EARLY BUT ALLOWED: ${await api.decide(item, approve: approve, comment: 'Rollback test')}';
          } on ApprovalException catch (e) {
            stdout.writeln('  me, too early (button ${item.canDecide}): ${e.message}');
          }
          final name = item.waitingNames.first;
          try {
            return '$name: ${await ApprovalApi(inside, userId: turn.first, userName: name).decide(item, approve: approve, comment: 'Rollback test')}';
          } on ApprovalException catch (e) {
            return '$name: REFUSED ${e.message}';
          }
        }

        // Purchase and inventory documents to decide: two of each put back to pending.
        await q('''UPDATE purchase_requisitions SET status = 'PENDING' WHERE id IN (SELECT id FROM purchase_requisitions ORDER BY "createdAt" DESC LIMIT 2)''');
        await q('''UPDATE purchase_orders SET status = 'PENDING' WHERE id IN (SELECT id FROM purchase_orders ORDER BY "createdAt" DESC LIMIT 1)''');
        await q('DELETE FROM document_approvals WHERE feature IN (\'Purchase Requisition\', \'Purchase Order\', \'Purchase Order Local\')');
        await q(
          '''INSERT INTO inventory_documents (id, "businessUnitId", type, number, "docDate", "warehouseId", status, "createdBy", "updatedAt")
             SELECT gen_random_uuid(), o."businessUnitId", k.type::"InventoryDocType", 'ROLLBACK-' || k.type || n, current_date, w.id, 'PENDING', @by, now()
               FROM (SELECT * FROM warehouses LIMIT 1) w JOIN offices o ON o.id = w."officeId", (VALUES ('TRANSFER_REQUEST'), ('STORE_REQUISITION')) k(type), generate_series(1, 2) n''',
          {'by': me['name']},
        );
        // One voucher made an advance collection's, to go through its own stages.
        await q(
          '''WITH v AS (SELECT v.id, v."officeId", o."businessUnitId" FROM journal_vouchers v JOIN offices o ON o.id = v."officeId" WHERE v.status = 'PENDING' ORDER BY v."createdAt" DESC LIMIT 1),
                  c AS (INSERT INTO sales_collections (id, "businessUnitId", number, "customerId", "collectionDate", method, amount, status, kind, "officeId", "createdBy", "updatedAt")
                        SELECT gen_random_uuid(), v."businessUnitId", 'ROLLBACK-ADV', (SELECT id FROM customers LIMIT 1), current_date, 'CASH', 500, 'DRAFT', 'ADVANCE', v."officeId", @by, now() FROM v RETURNING id)
             UPDATE journal_vouchers SET "sourceType" = 'SALES_COLLECTION', "sourceId" = (SELECT id FROM c) WHERE id = (SELECT id FROM v)''',
          {'by': me['id']},
        );
        final advance = (await api.list(ApprovalView.public)).firstWhere((i) => i.stageFeature != null);
        stdout.writeln('advance: ${advance.stageText}, waiting for ${advance.waitingNames}; in Private ${(await api.list(ApprovalView.private)).any((i) => i.id == advance.id)}');
        for (var n = 0; n < 3; n++) {
          stdout.writeln('  ${await step(advance.id, approve: true)} In Private: ${(await api.list(ApprovalView.private)).any((i) => i.id == advance.id)}');
        }
        stdout.writeln('  now ${await q('SELECT v.status, c.status::text AS collection FROM journal_vouchers v JOIN sales_collections c ON c.id = v."sourceId" WHERE v.id = @id::uuid', {'id': advance.id})}');
        for (final view in ApprovalView.values) {
          final counts = <String, int>{};
          for (final i in await api.list(view)) {
            counts[i.source.label] = (counts[i.source.label] ?? 0) + 1;
          }
          stdout.writeln('${view.name}: $counts');
        }
        final public = await api.list(ApprovalView.public);
        for (final id in args.length > 1 ? args.skip(1) : ['journal-voucher', 'sales-order', 'purchase-requisition', 'purchase-order', 'transfer-request', 'store-requisition']) {
          final docs = public.where((i) => i.source.id == id).take(2).toList();
          if (docs.isEmpty) {
            stdout.writeln('$id: nothing to decide');
            continue;
          }
          final d = await api.details(docs.first);
          stdout.writeln('$id ${docs.first.reference}: by ${d.createdBy}, ${d.fields.length} fields, ${d.amounts.map((a) => '${a.label} ${a.value}').join(', ')}, ${d.lines.length} lines, trail ${(await api.trail(docs.first)).map((s) => '${s.name}: ${s.approverNames}').toList()}');
          try {
            stdout.writeln('  review: ${await api.review(docs.first, 'Rollback test')}');
          } on ApprovalException catch (e) {
            stdout.writeln('  review: ${e.message}');
          }
          for (var n = 0; n < 4; n++) {
            final done = await step(docs.first.id, approve: true);
            stdout.writeln('  approve: $done');
            if (done.contains('REFUSED') || (done.endsWith(' approved.') && !done.contains(': Stage'))) break;
          }
          if (docs.length > 1) stdout.writeln('  reject: ${await step(docs[1].id, approve: false)}');
        }
        stdout.writeln('inside: ${(await q(_count)).single}');
        stdout.writeln('voucher: ${await q('''SELECT status, count(*)::int AS n FROM journal_vouchers WHERE "updatedAt" > now() - interval '1 minute' GROUP BY 1''')}');
        stdout.writeln('requisition notes: ${(await q('SELECT notes FROM purchase_requisitions ORDER BY "updatedAt" DESC LIMIT 1')).single['notes']}');
        throw _Rollback();
      });
    } on _Rollback {
      stdout.writeln('rolled back');
    }
    stdout.writeln('after:  ${await db.one(_count)}');
  } finally {
    await db.close();
  }
}
