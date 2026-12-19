import 'dart:developer' show log;

import '../core/database.dart';

/// The ERP's approval pipelines (Configuration › Security › Approval) and personal
/// notifications, as Self Service uses them (src/lib/approval/engine.ts).

/// Where each pending document of [feature] waits: "Stage 1 of 2: Employee Movement Approval".
/// Before anyone has acted the ERP has stored no stages yet, so the pipeline's first stage
/// is shown. Documents of a feature without a pipeline are left out.
Future<Map<String, String>> waitingStages(Query q, String feature, List<String> ids) async {
  if (ids.isEmpty) return const {};
  final stored = await q('''
    SELECT "documentId", "stageNo", "stageName", status::text AS status FROM document_approvals
     WHERE feature = @feature AND "documentId" = ANY(@ids) ORDER BY "stageNo"''', {'feature': feature, 'ids': ids});
  final pipeline = await q('''
    SELECT st."stageNo", st.name FROM approval_stages st
      JOIN (SELECT id FROM approval_pipelines WHERE feature = @feature ORDER BY "updatedAt" DESC LIMIT 1) p ON st."pipelineId" = p.id
     ORDER BY st."stageNo"''', {'feature': feature});
  final out = <String, String>{};
  for (final id in ids) {
    final own = stored.where((r) => r['documentId'] == id).toList();
    // A rejected round starts again from the pipeline.
    final live = own.any((r) => r['status'] == 'REJECTED') ? const <Map<String, dynamic>>[] : own;
    if (live.isNotEmpty) {
      final current = live.where((r) => r['status'] == 'PENDING').firstOrNull;
      if (current != null) out[id] = 'Stage ${current['stageNo']} of ${live.length}: ${current['stageName']}';
    } else if (pipeline.isNotEmpty) {
      out[id] = 'Stage 1 of ${pipeline.length}: ${pipeline.first['name']}';
    }
  }
  return out;
}

/// Logins who decide a new document of [feature] (`currentApproverIds` before anyone has
/// acted): the first stage's approvers for the business unit (users, or employees with a
/// login), only the first in turn when the stage is sequential, and the super approver.
/// Without [withSuper] the super approver (the CEO) is left out until their own stage, unless
/// the applicant is the only approver.
/// The applicant is never asked to decide their own application. Empty when the stage
/// names no one: in the ERP whoever holds the Approve permission decides then.
Future<List<String>> firstApprovers(Query q, String feature, {required Object? businessUnitId, required String applicantUserId, bool withSuper = true}) async {
  try {
    final rows = await q('''
      WITH p AS (SELECT * FROM approval_pipelines WHERE feature = @feature ORDER BY "updatedAt" DESC LIMIT 1),
           s AS (SELECT st.* FROM approval_stages st JOIN p ON st."pipelineId" = p.id ORDER BY st."stageNo" LIMIT 1)
      SELECT 'approver' AS role, s."approvalOrder" AS "order", a."sortOrder" AS sort,
             CASE WHEN a."userType"::text = 'USER' THEN a."userId" ELSE e."userId" END AS "userId"
        FROM approval_stage_approvers a JOIN s ON a."stageId" = s.id LEFT JOIN employees e ON e.id = a."employeeId"
       WHERE a."businessUnitId" IS NULL OR a."businessUnitId" = @unit
      UNION ALL
      SELECT 'super', NULL, 0, COALESCE(p."superApproverUserId", se."userId") FROM p LEFT JOIN employees se ON se.id = p."superApproverEmployeeId"''',
        {'feature': feature, 'unit': businessUnitId});
    final approvers = rows.where((r) => r['role'] == 'approver' && r['userId'] != null).toList()
      ..sort((a, b) => ((a['sort'] as int?) ?? 0).compareTo((b['sort'] as int?) ?? 0));
    if (approvers.isEmpty) return const [];
    final waiting = approvers.first['order'] == 'SEQUENTIAL' ? [approvers.first] : approvers;
    final supers = rows.where((r) => (withSuper || waiting.every((w) => w['userId'] == applicantUserId)) && r['role'] == 'super' && r['userId'] != null);
    return {for (final r in [...waiting, ...supers]) r['userId'] as String}.where((id) => id != applicantUserId).toList();
  } catch (e) {
    log('Could not find the $feature approvers: $e');
    return const [];
  }
}

/// Personal notifications (the ERP's bell). Never fails the request it reports.
Future<void> notifyUsers(Query q, List<String> userIds, {required String kind, required String title, required String body, required String link}) async {
  try {
    for (final id in userIds.toSet()) {
      await q('''INSERT INTO user_notifications (id, "userId", kind, title, body, link) VALUES (gen_random_uuid(), @user, @kind, @title, @body, @link)''', {
        'user': id,
        'kind': kind,
        'title': title.length > 200 ? title.substring(0, 200) : title,
        'body': body.length > 500 ? body.substring(0, 500) : body,
        'link': link,
      });
    }
  } catch (e) {
    log('Could not save the notification: $e');
  }
}
