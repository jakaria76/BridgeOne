// Lists Multi Layer Approval's category counts on the live database; it only reads:
//   dart run tool/approval_check.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/approvals/approval_api.dart';
import 'package:bridge_one/core/database.dart';

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final user = (await db.one('SELECT id::text AS id, name FROM users WHERE phone = @p', {'p': args.first}))!;
    final api = ApprovalApi(db, userId: user['id'] as String, userName: user['name'] as String);
    stdout.writeln('cards: ${(await api.categories()).map((s) => s.label).join(', ')}');
    for (final view in ApprovalView.values) {
      final clock = Stopwatch()..start();
      final counts = <String, int>{};
      for (final i in await api.list(view)) {
        counts[i.source.label] = (counts[i.source.label] ?? 0) + 1;
      }
      stdout.writeln('${view.name}: $counts (${clock.elapsedMilliseconds} ms)');
    }
  } finally {
    await db.close();
  }
}
