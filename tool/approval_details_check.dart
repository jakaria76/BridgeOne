// Runs every Multi Layer Approval details query on the live database; it only reads:
//   dart run tool/approval_details_check.dart
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/approvals/approval_details.dart';
import 'package:bridge_one/approvals/approval_sources.dart';
import 'package:bridge_one/core/database.dart';

Future<void> main() async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  var failed = 0;
  try {
    for (final s in approvalSources) {
      final spec = approvalSpecs[s.id];
      if (spec == null) {
        stdout.writeln('${s.id}: NO DETAILS');
        failed++;
        continue;
      }
      try {
        // The newest document when there is one, so the values are real.
        final id = (await db.query('SELECT id::text AS id FROM ${spec.table} ORDER BY "createdAt" DESC LIMIT 1')).firstOrNull?['id'] ?? '00000000-0000-0000-0000-000000000000';
        final r = await Future.wait([
          db.query(creatorsSql(spec), {
            'ids': [id],
          }),
          db.query(detailsSql(spec), {'id': id}),
          if (spec.lines != null) db.query(spec.lines!, {'id': id}),
          if (spec.files != null) db.query(spec.files!, {'id': id}),
        ]);
        final lines = spec.lines == null ? null : r[2];
        stdout.writeln('${s.id}: ok, ${r[1].length} document, ${r[1].firstOrNull?.values.where((v) => v != null).length ?? 0} values, ${lines?.length ?? '-'} lines${lines == null || lines.isEmpty ? '' : ' ${lines.first}'}');
      } catch (e) {
        failed++;
        stdout.writeln('${s.id}: FAILED $e');
      }
    }
    stdout.writeln(failed == 0 ? 'all ok' : '$failed failed');
  } finally {
    await db.close();
  }
}
