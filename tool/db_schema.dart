// Lists tables, or the columns of the given tables:  dart run tool/db_schema.dart [table ...]
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    if (args.isEmpty) {
      final rows = await db.query("SELECT table_name FROM information_schema.tables WHERE table_schema = 'public' ORDER BY 1");
      stdout.writeln(rows.map((r) => r['table_name']).join(', '));
    } else {
      for (final t in args) {
        final rows = await db.query(
            "SELECT column_name, data_type, is_nullable, column_default FROM information_schema.columns WHERE table_schema = 'public' AND table_name = @t ORDER BY ordinal_position",
            {'t': t});
        stdout.writeln('== $t');
        for (final r in rows) {
          stdout.writeln('  ${r['column_name']}  ${r['data_type']}${r['is_nullable'] == 'NO' ? ' not null' : ''}${r['column_default'] != null ? ' = ${r['column_default']}' : ''}');
        }
      }
    }
  } finally {
    await db.close();
  }
}
