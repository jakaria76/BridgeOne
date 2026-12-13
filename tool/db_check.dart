// Checks the database link in env/db.env.json from this PC:  dart run tool/db_check.dart
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';

Future<void> main() async {
  final file = File('env/db.env.json');
  if (!file.existsSync()) {
    stderr.writeln('env/db.env.json is missing: copy db.env.example.json and fill in DATABASE_URL.');
    exit(1);
  }
  final url = (jsonDecode(file.readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  final watch = Stopwatch()..start();
  try {
    final info = await db.one('SELECT current_database() AS db, current_user AS "user", version() AS version');
    stdout.writeln('Connected to ${db.host} in ${watch.elapsedMilliseconds} ms');
    stdout.writeln('  database: ${info!['db']}, user: ${info['user']}');
    stdout.writeln('  ${(info['version'] as String).split(',').first}');
    final counts = await db.one('''
      SELECT (SELECT count(*) FROM rtm_outlets) AS outlets,
             (SELECT count(*) FROM rtm_orders) AS orders,
             (SELECT count(*) FROM rtm_visits) AS visits,
             (SELECT count(*) FROM employees) AS employees''');
    stdout.writeln('  rows: $counts');
  } on DbException catch (e) {
    stderr.writeln('Failed: $e (${e.cause})');
    exitCode = 1;
  } finally {
    await db.close();
  }
}
