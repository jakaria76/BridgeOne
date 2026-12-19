// Gate In Out (goods in and out, a visitor and the exit) inside a transaction that is always
// rolled back:
//   dart run tool/gate_rollback.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/inventory/gate_api.dart';
import 'package:bridge_one/inventory/transfer_request_api.dart';

class _Rollback implements Exception {}

const _count = '''SELECT (SELECT count(*) FROM inventory_documents)::int AS docs, (SELECT count(*) FROM inventory_document_lines)::int AS lines,
  (SELECT count(*) FROM document_sequences WHERE "docType" LIKE 'INVENTORY%')::int AS sequences, (SELECT count(*) FROM stock_entries)::int AS stock''';

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final userId = (await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first}))!['id'] as String;
    stdout.writeln('before: ${await db.one(_count)}');
    try {
      await db.inTransaction((q) async {
        final api = GateApi(db, userId: userId, query: q);
        final scope = await api.scope();
        final o = await api.options(scope);
        stdout.writeln('offices ${scope.offices.map((x) => x.name).join(', ')} · employees ${o.base.employees.length} · vehicles ${o.vehicles.length}');
        // Every kind of reference, at every office.
        ({String id, String name})? office;
        for (final kind in gateReferenceTypes.keys) {
          for (final type in gateReferenceTypes[kind]!) {
            for (final f in scope.offices) {
              final refs = await api.references(scope, kind: kind, type: type, officeId: f.id);
              if (refs.isNotEmpty) {
                stdout.writeln('$kind / $type @ ${f.name}: ${refs.map((r) => '${r.number} (${r.lines.length} items, ${r.lines.fold(0.0, (t, l) => t + l.qty)})').join(', ')}');
                office ??= f;
              }
            }
          }
        }
        Future<List<GateReference>> orders() => api.references(scope, kind: gateIn, type: 'Purchase Order', officeId: office!.id);
        final ref = (await orders()).firstWhere((r) => r.lines.length > 1);
        GateInput goods(List<TransferRequestLine> lines) => GateInput(kind: gateIn, office: office, referenceType: 'Purchase Order', reference: ref.number, party: ref.party, vehicleNo: 'TEST-1', vehicleName: 'Truck', driverName: 'Driver', driverPhone: '01', remarks: 'Rollback test', lines: lines);
        stdout.writeln('saved ${await api.create(scope, goods([ref.lines.first]))}');
        stdout.writeln('${ref.number} still to come: ${(await orders()).where((r) => r.number == ref.number).map((r) => r.lines.map((l) => '${l.code} ${l.qty}').join(', ')).join()}');
        stdout.writeln('saved ${await api.create(scope, goods(ref.lines.skip(1).toList()))}');
        stdout.writeln('${ref.number} offered again: ${(await orders()).any((r) => r.number == ref.number)}');
        stdout.writeln('saved ${await api.create(scope, GateInput(kind: gateOut, office: scope.offices.first, referenceType: gateOthers))}');
        stdout.writeln('saved ${await api.create(scope, GateInput(kind: gateVisitor, office: office, party: 'Test Visitor', toVisit: (id: o.base.employees.first.id, name: o.base.employees.first.name)))}');
        Future<List<GateEntry>> rows() => api.list(scope, from: api.today, to: api.today);
        for (final e in await rows()) {
          stdout.writeln('${e.number} ${e.kind} ${e.status} ${e.at} ${e.referenceType} ${e.reference} ${e.party} ${e.vehicle} ${e.total}');
        }
        final visitor = (await rows()).firstWhere((e) => e.visitor);
        await api.markExit(scope, visitor);
        stdout.writeln('after exit: ${(await rows()).firstWhere((e) => e.visitor).status}');
        try {
          await api.markExit(scope, visitor);
          stdout.writeln('NOT refused: second exit');
        } on SalesException catch (e) {
          stdout.writeln('refused: ${e.message}');
        }
        stdout.writeln('inside: ${(await q(_count)).single}');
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
