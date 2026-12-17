// Purchase Requisition inside a transaction that is always rolled back:
//   dart run tool/requisition_rollback.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/purchase/requisition_api.dart';

class _Rollback implements Exception {}

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final user = await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first});
    final userId = user!['id'] as String;
    try {
      await db.inTransaction((q) async {
        final api = RequisitionApi(db, userId: userId, query: q);
        final scope = await api.scope();
        final o = await api.options(scope);
        stdout.writeln('offices ${o.offices.length} (default ${o.offices.where((x) => x.id == o.defaultOfficeId).firstOrNull?.name}) · warehouses ${o.warehouses.length} · employees ${o.employees.length} · items ${o.items.length} · categories ${o.categories.length} · sales orders ${o.salesOrders.length} · me ${o.me != null}');
        final live = await api.list(scope, from: DateTime(2020));
        stdout.writeln('existing ${live.length}: ${live.map((r) => '${r.number} ${r.statusLabel} ${r.target}:${r.requestedBy} qty ${r.qty} po ${r.poQty} rem ${r.remaining} orders ${r.orders}').join(' | ')}');
        final office = o.defaultOfficeId!, wh = o.warehouseOf(office)!;
        final items = o.items.take(2).toList();
        RequisitionInput input({String target = 'Employee', List<RequisitionLine>? lines, DateTime? required}) => RequisitionInput(
              officeId: office,
              warehouseId: wh,
              date: api.today,
              requiredDate: required ?? api.today.add(const Duration(days: 3)),
              target: target,
              requester: 'Md. Usuf Ali',
              department: 'Production',
              inventoryType: 'Inventory Item',
              remarks: 'Rollback test',
              lines: lines ?? [for (final i in items) RequisitionLine(itemId: i.id, code: i.code, name: i.name, uom: i.uom, qty: 10, rate: 12.5)],
            );
        for (final (label, i) in [
          ('no lines', input(lines: const [])),
          ('past due', input(required: api.today.subtract(const Duration(days: 1)))),
          ('zero qty', input(lines: [RequisitionLine(itemId: items[0].id, code: '', name: '', uom: '', qty: 0, rate: 1)])),
        ]) {
          try {
            await api.create(scope, i);
            stdout.writeln('NOT refused: $label');
          } on SalesException catch (e) {
            stdout.writeln('refused $label: ${e.message}');
          }
        }
        final a = await api.create(scope, input());
        final b = await api.create(scope, input(target: 'Department'));
        var rows = await api.list(scope);
        final ra = rows.firstWhere((r) => r.id == a.id), rb = rows.firstWhere((r) => r.id == b.id);
        stdout.writeln('created ${a.number}: ${ra.statusLabel} ${ra.target}:${ra.requestedBy} dept ${ra.department} budget ${ra.budget} qty ${ra.qty} remaining ${ra.remaining} history ${ra.history.map((h) => '${h.action} by ${h.by}').join(',')} remarks ${ra.remarks}');
        stdout.writeln('created ${b.number}: ${rb.target}:${rb.requestedBy} · filter Department ${(await api.list(scope, target: 'Department')).length} · search ${(await api.list(scope, search: items[0].code)).length}');
        await api.update(scope, a.id, input(lines: [RequisitionLine(itemId: items[0].id, code: '', name: '', uom: '', qty: 7, rate: 20)]));
        rows = await api.list(scope);
        final ea = rows.firstWhere((r) => r.id == a.id);
        stdout.writeln('edited: lines ${ea.lines.length} budget ${ea.budget} history ${ea.history.map((h) => h.action).join(',')}');
        try {
          await api.act(scope, a.id, 'REVERSE');
        } on SalesException catch (e) {
          stdout.writeln('refused reverse pending: ${e.message}');
        }
        await api.act(scope, a.id, 'CANCEL', comment: 'Not needed');
        stdout.writeln('closed: ${(await api.list(scope)).firstWhere((r) => r.id == a.id).statusLabel}');
        await api.act(scope, a.id, 'REVERSE');
        stdout.writeln('reversed: ${(await api.list(scope)).firstWhere((r) => r.id == a.id).statusLabel}');
        // Approve b by hand: the summary lists approved requisitions.
        await q('''UPDATE purchase_requisitions SET status = 'APPROVED' WHERE id = @id::uuid''', {'id': b.id});
        try {
          await api.update(scope, b.id, input());
        } on SalesException catch (e) {
          stdout.writeln('refused edit approved: ${e.message}');
        }
        final s = await api.summary(scope);
        stdout.writeln('summary: ${s.map((x) => '${x.code} ${x.qty} ${x.uom} stock ${x.stock} (${x.category})').join(' | ')}');
        throw _Rollback();
      });
    } on _Rollback {
      stdout.writeln('rolled back');
    }
    stdout.writeln('after rollback: ${await db.one('SELECT count(*)::int AS n FROM purchase_requisitions')}');
  } finally {
    await db.close();
  }
}
