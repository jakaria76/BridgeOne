// Runs read-only queries, one per line of a file:  dart run tool/db_peek.dart queries.sql
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final queries = File(args.single).readAsLinesSync().where((l) => l.trim().isNotEmpty);
    for (final sql in queries) {
      final rows = await db.transaction((tx) async {
        await tx.execute('SET TRANSACTION READ ONLY');
        final r = await tx.execute(sql);
        return [for (final row in r) row.toColumnMap()];
      });
      stdout.writeln('== $sql');
      for (final r in rows) {
        stdout.writeln('  $r');
      }
    }
  } finally {
    await db.close();
  }
}
