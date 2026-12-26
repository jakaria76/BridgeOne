// Checks the database link in .env from this PC:  dart run tool/db_check.dart
import 'dart:io';

import 'package:bridge_one/core/database.dart';

import 'env.dart';

Future<void> main() async {
  final url = databaseUrl();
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
