// Approves an attendance phone and rejects a place through Multi Layer Approval inside a
// transaction that is always rolled back:
//   dart run tool/registration_approval_rollback.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/approvals/approval_api.dart';
import 'package:bridge_one/core/database.dart';

class _Rollback implements Exception {}

/// Everything goes through the one transaction being rolled back.
class _InTransaction extends Database {
  _InTransaction(this.q) : super(url: 'postgresql://unused:unused@unused/unused');
  final Query q;
  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) => q(sql, params);
  @override
  Future<T> inTransaction<T>(Future<T> Function(Query q) fn) => fn(q);
}

const _count = '''SELECT (SELECT count(*) FROM employee_devices)::int AS phones, (SELECT count(*) FROM employee_attendance_locations)::int AS places,
  (SELECT count(*) FROM document_approvals)::int AS stages, (SELECT count(*) FROM user_notifications)::int AS notes''';

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    stdout.writeln('before: ${await db.one(_count)}');
    try {
      await db.inTransaction((q) async {
        final employee = (await q('SELECT e.id::text AS id FROM employees e JOIN users u ON u.id = e."userId" WHERE e."isActive" AND u.phone <> @p LIMIT 1', {'p': args.first})).single['id'];
        await q('INSERT INTO employee_devices (id, "employeeId", "deviceId", "deviceName", platform, "updatedAt") VALUES (gen_random_uuid(), @e, \'rollback-test\', \'Rollback phone\', \'android\', now())', {'e': employee});
        await q('INSERT INTO employee_attendance_locations (id, "employeeId", name, latitude, longitude, "updatedAt") VALUES (gen_random_uuid(), @e, \'Rollback place\', 23.8, 90.4, now())', {'e': employee});
        // Acts as an approver each pipeline names.
        for (final feature in ['Attendance Register Device', 'Attendance Register Location']) {
          final who = (await q(
            '''SELECT u.id::text AS id, u.name FROM approval_pipelines p JOIN approval_stages s ON s."pipelineId" = p.id JOIN approval_stage_approvers a ON a."stageId" = s.id
                 LEFT JOIN employees e ON e.id = a."employeeId" JOIN users u ON u.id = coalesce(a."userId", e."userId") WHERE p.feature = @f ORDER BY s."stageNo", a."sortOrder" LIMIT 1''',
            {'f': feature},
          )).single;
          final api = ApprovalApi(_InTransaction(q), userId: who['id'] as String, userName: who['name'] as String);
          for (final view in ApprovalView.values) {
            stdout.writeln('$feature ${view.name}: ${[for (final i in await api.list(view)) if (i.source.label == feature) '${i.stageText}, can decide ${i.canDecide}']}');
          }
          final item = (await api.list(ApprovalView.private)).firstWhere((i) => i.source.label == feature);
          final approve = feature.endsWith('Device');
          if (!approve) stdout.writeln('map: ${await api.place(item)}');
          final done = await api.decide(item, approve: approve, comment: 'Rollback test');
          stdout.writeln('decided: ${done.substring(done.lastIndexOf('·'))}');
        }
        stdout.writeln('status: ${await q('SELECT status FROM employee_devices WHERE "deviceId" = \'rollback-test\' UNION ALL SELECT status FROM employee_attendance_locations WHERE name = \'Rollback place\'')}');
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
