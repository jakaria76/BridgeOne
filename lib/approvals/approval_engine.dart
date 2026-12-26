import '../core/database.dart';

/// The ERP's multilayer approval engine (src/lib/approval/engine.ts), ported for the app.
///
/// A document's stages are copied from its feature's pipeline (Configuration › Approval Setup)
/// the first time someone approves or rejects it. Each approval clears the actor's share of the
/// current stage; the module marks the document approved only when the last stage is done.
/// Without a pipeline (or no stage applying to the amount) a document has a single layer:
/// whoever holds the page's Approve permission decides it.

class ApprovalException implements Exception {
  ApprovalException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Feature names that mean the same pipeline (the ERP's featureAliases).
List<String> featureAliases(String feature) {
  final f = feature.trim();
  const groups = [
    ['Purchase Order', 'Purchase Order Local'],
    ['Expense', 'Expense Approval'],
    ['Journal Voucher', 'Journal Approval'],
    ['Stock Adjustment', 'Stock Adjustment Approval'],
    ['Transfer Request', 'Transfer Request Approval'],
    ['Transfer Return', 'Transfer Return Approval'],
    ['Payment Approval', 'Purchase Payment Approval'],
  ];
  for (final g in groups) {
    if (g.contains(f)) return g;
  }
  return [f];
}

/// Who acts: a login, and whether it is the master account.
class ApprovalActor {
  const ApprovalActor({required this.id, this.isMaster = false});
  final String id;
  final bool isMaster;
}

/// A stage as the pipeline plans it for one document.
class PlannedStage {
  const PlannedStage({required this.stageNo, required this.name, required this.approvalOrder, required this.requiredCount, required this.approverUserIds, this.superApproverUserId});
  final int stageNo;
  final String name;
  final String approvalOrder;
  final int requiredCount;
  final List<String> approverUserIds;
  final String? superApproverUserId;
}

/// A document's stored stage (document_approvals).
class StageRow {
  const StageRow({required this.id, required this.stageNo, required this.stageName, required this.approvalOrder, required this.requiredCount, required this.approverUserIds, required this.approvedUserIds, required this.status, this.superApproverUserId, this.actedBy, this.actedAt, this.comment});
  final String id;
  final int stageNo;
  final String stageName;
  final String approvalOrder;
  final int requiredCount;
  final List<String> approverUserIds;
  final List<String> approvedUserIds;
  final String? superApproverUserId;
  final String status;
  final String? actedBy;
  final DateTime? actedAt;
  final String? comment;

  static StageRow from(Map<String, dynamic> r) => StageRow(
    id: r['id'] as String,
    stageNo: r['stageNo'] as int,
    stageName: r['stageName'] as String,
    approvalOrder: r['approvalOrder'] as String,
    requiredCount: r['requiredCount'] as int,
    approverUserIds: [for (final v in (r['approvers'] as List?) ?? const []) v as String],
    approvedUserIds: [for (final v in (r['approved'] as List?) ?? const []) v as String],
    superApproverUserId: r['super'] as String?,
    status: r['status'] as String,
    actedBy: r['actedBy'] as String?,
    actedAt: r['actedAt'] as DateTime?,
    comment: r['comment'] as String?,
  );
}

/// The stage a pending document waits at and who may act (`approverIds` null: whoever holds the
/// page's Approve permission; empty: nobody, it is no longer waiting).
class WaitingStage {
  const WaitingStage({this.approverIds, List<String>? turnIds, this.approvalOrder, this.stageName, this.stageNo, this.stages = 0}) : turnIds = turnIds ?? approverIds;
  final List<String>? approverIds;

  /// Those the document has come to: its stage's approvers, without a super approver, who may act
  /// at any time but whose own turn (often the CEO's, last) may not have come.
  final List<String>? turnIds;

  /// SEQUENTIAL or ANY; null without a pipeline.
  final String? approvalOrder;
  final String? stageName;
  final int? stageNo;
  final int stages;
}

/// A stage on a document's trail, with names, for the detail view.
class TrailStage {
  const TrailStage({required this.stageNo, required this.name, required this.approvalOrder, required this.requiredCount, required this.status, this.approverNames = const [], this.approvedNames = const [], this.actedBy, this.actedAt, this.comment});
  final int stageNo;
  final String name;
  final String approvalOrder;
  final int requiredCount;
  final String status;
  final List<String> approverNames;
  final List<String> approvedNames;
  final String? actedBy;
  final DateTime? actedAt;
  final String? comment;
}

/// What an approval did.
class ApprovalResult {
  const ApprovalResult({required this.isFinal, this.stageNo, this.stageName, this.stageDone = false, this.nextNo, this.nextName, this.stages = 0});
  static const singleLayer = ApprovalResult(isFinal: true);

  /// Fully approved (or no pipeline): the module may mark the document approved.
  final bool isFinal;
  final int? stageNo;
  final String? stageName;
  final bool stageDone;
  final int? nextNo;
  final String? nextName;
  final int stages;
}

class _PipeApprover {
  const _PipeApprover({required this.userType, this.userId, this.businessUnitId, this.employeeName, this.employeeUserId, this.employeeMobile});
  final String userType;
  final String? userId;
  final String? businessUnitId;
  final String? employeeName;
  final String? employeeUserId;
  final String? employeeMobile;
}

class _PipeStage {
  const _PipeStage({required this.name, required this.approvalOrder, required this.requiredCount, required this.allowThreshold, this.min, this.max, required this.approvers});
  final String name;
  final String approvalOrder;
  final int requiredCount;
  final bool allowThreshold;
  final double? min;
  final double? max;
  final List<_PipeApprover> approvers;
}

/// A feature's pipeline as Approval Setup holds it, with the logins its approvers map to.
class Pipeline {
  Pipeline._(this.feature, this._stages, this._users, {String? superUserId, _PipeApprover? superEmployee}) {
    superApproverUserId = superUserId ?? (superEmployee == null ? null : _userOf(superEmployee));
  }
  final String feature;
  final List<_PipeStage> _stages;
  final List<Map<String, dynamic>> _users;
  late final String? superApproverUserId;

  int get stageCount => _stages.length;

  /// A login for an employee approver: their linked user, else one user (and only one) with
  /// their mobile number or name (the ERP's findUserIdByEmployee).
  String? _userOf(_PipeApprover e) {
    if (e.employeeUserId != null) return e.employeeUserId;
    String? only(Iterable<Map<String, dynamic>> m) => m.length == 1 ? m.first['id'] as String : null;
    final mobile = (e.employeeMobile ?? '').replaceAll(RegExp(r'\D'), '');
    if (mobile.length >= 10) {
      final tail = mobile.substring(mobile.length - 10);
      final byPhone = only(_users.where((u) => ((u['phone'] as String?) ?? '').replaceAll(RegExp(r'\D'), '').endsWith(tail) && ((u['phone'] as String?) ?? '').isNotEmpty));
      if (byPhone != null) return byPhone;
    }
    final name = (e.employeeName ?? '').trim().toLowerCase();
    String bare(String n) => n.trim().toLowerCase().replaceFirst(RegExp(r'^(md|mst|mr|mrs)\.?\s+', caseSensitive: false), '');
    return only(_users.where((u) => (u['name'] as String).trim().toLowerCase() == name)) ?? only(_users.where((u) => bare(u['name'] as String) == bare(e.employeeName ?? '')));
  }

  /// The stages that apply to a document. [strict]: refuse a stage whose approvers none can log
  /// in; [fallbackApprover]: give such a stage to this login instead.
  List<PlannedStage> plan({double? amount, String? businessUnitId, bool strict = false, String? fallbackApprover}) {
    bool applies(_PipeStage s) {
      if (!s.allowThreshold || amount == null) return true;
      return amount >= (s.min ?? 0) && (s.max == null || amount <= s.max!);
    }

    final out = <PlannedStage>[];
    for (final s in _stages.where(applies)) {
      final ids = <String>[];
      final unlinked = <String>[];
      for (final a in s.approvers) {
        if (a.businessUnitId != null && businessUnitId != null && a.businessUnitId != businessUnitId) continue;
        if (a.userType == 'USER' && a.userId != null) {
          ids.add(a.userId!);
        } else if (a.userType == 'EMPLOYEE') {
          final u = _userOf(a);
          if (u != null) {
            ids.add(u);
          } else {
            unlinked.add(a.employeeName ?? 'an employee');
          }
        }
      }
      final approvers = ids.toSet().toList();
      if (fallbackApprover != null && approvers.isEmpty && unlinked.isNotEmpty) approvers.add(fallbackApprover);
      final no = out.length + 1;
      if (strict && approvers.isEmpty && unlinked.isNotEmpty) {
        throw ApprovalException('Approval stage $no (${s.name}) of "$feature" has no approver with a user login (${unlinked.join(', ')}). Link the employee to a user, or change the approvers in Configuration › Approval Setup.');
      }
      out.add(PlannedStage(stageNo: no, name: s.name, approvalOrder: s.approvalOrder == 'SEQUENTIAL' ? 'SEQUENTIAL' : 'ANY', requiredCount: approvers.isEmpty ? 1 : s.requiredCount.clamp(1, approvers.length), approverUserIds: approvers, superApproverUserId: superApproverUserId));
    }
    return out;
  }
}

/// Loads the pipelines of [features] (the latest updated per feature, as the ERP picks) in a few
/// queries. A feature without a pipeline is left out.
Future<Map<String, Pipeline>> loadPipelines(Query q, Iterable<String> features) async {
  final wanted = {for (final f in features) f: featureAliases(f)};
  final names = {for (final a in wanted.values) ...a}.toList();
  if (names.isEmpty) return const {};
  final pipes = await q(
    '''
    SELECT DISTINCT ON (p.feature) p.id, p.feature, p."superApproverUserId"::text AS "superUser", p."superApproverEmployeeId"::text AS "superEmployee", p."updatedAt"
      FROM approval_pipelines p WHERE p.feature = ANY(@names::text[]) ORDER BY p.feature, p."updatedAt" DESC''',
    {'names': names},
  );
  if (pipes.isEmpty) return const {};
  final pipeIds = [for (final p in pipes) p['id'] as String];
  final stages = await q(
    '''
    SELECT id, "pipelineId", "stageNo", name, "approvalOrder", "requiredCount", "allowThreshold", "thresholdMin"::float8 AS min, "thresholdMax"::float8 AS max
      FROM approval_stages WHERE "pipelineId"::text = ANY(@ids::text[]) ORDER BY "stageNo"''',
    {'ids': pipeIds},
  );
  final approvers = stages.isEmpty
      ? const <Map<String, dynamic>>[]
      : await q(
          '''
          SELECT a."stageId", a."userType", a."userId"::text AS "userId", a."businessUnitId"::text AS "unit", e.name AS "empName", e."userId"::text AS "empUser", e.mobile
            FROM approval_stage_approvers a LEFT JOIN employees e ON e.id = a."employeeId"
           WHERE a."stageId"::text = ANY(@ids::text[]) ORDER BY a."sortOrder"''',
          {
            'ids': [for (final s in stages) s['id'] as String],
          },
        );
  final superEmployees = [
    for (final p in pipes)
      if (p['superUser'] == null && p['superEmployee'] != null) p['superEmployee'] as String,
  ];
  final supers = {
    for (final e in superEmployees.isEmpty ? const <Map<String, dynamic>>[] : await q('SELECT id::text AS id, name, "userId"::text AS "userId", mobile FROM employees WHERE id::text = ANY(@ids::text[])', {'ids': superEmployees}))
      e['id'] as String: _PipeApprover(userType: 'EMPLOYEE', employeeName: e['name'] as String?, employeeUserId: e['userId'] as String?, employeeMobile: e['mobile'] as String?),
  };
  final needUsers = approvers.any((a) => a['userType'] == 'EMPLOYEE' && a['empUser'] == null) || supers.values.any((s) => s.employeeUserId == null);
  final users = needUsers ? await q('SELECT id::text AS id, name, phone FROM users') : const <Map<String, dynamic>>[];

  // The latest updated pipeline among a feature's aliases.
  final out = <String, Pipeline>{};
  for (final MapEntry(key: feature, value: aliases) in wanted.entries) {
    final candidates = pipes.where((p) => aliases.contains(p['feature'])).toList()..sort((a, b) => (b['updatedAt'] as DateTime).compareTo(a['updatedAt'] as DateTime));
    final p = candidates.firstOrNull;
    if (p == null) continue;
    final own = [
      for (final s in stages)
        if (s['pipelineId'] == p['id'])
          _PipeStage(
            name: s['name'] as String,
            approvalOrder: s['approvalOrder'] as String,
            requiredCount: s['requiredCount'] as int,
            allowThreshold: s['allowThreshold'] == true,
            min: s['min'] as double?,
            max: s['max'] as double?,
            approvers: [
              for (final a in approvers)
                if (a['stageId'] == s['id']) _PipeApprover(userType: a['userType'] as String, userId: a['userId'] as String?, businessUnitId: a['unit'] as String?, employeeName: a['empName'] as String?, employeeUserId: a['empUser'] as String?, employeeMobile: a['mobile'] as String?),
            ],
          ),
    ];
    out[feature] = Pipeline._(feature, own, users, superUserId: p['superUser'] as String?, superEmployee: supers[p['superEmployee']]);
  }
  return out;
}

const _stageColumns = '''id::text AS id, "documentId", "stageNo", "stageName", "approvalOrder", "requiredCount", "approverUserIds"::text[] AS approvers,
  "approvedUserIds"::text[] AS approved, "superApproverUserId"::text AS super, status, "actedBy", "actedAt", comment''';

/// Stored stages of many documents of [feature], by document.
Future<Map<String, List<StageRow>>> storedStages(Query q, String feature, List<String> documentIds) async {
  if (documentIds.isEmpty) return const {};
  final out = <String, List<StageRow>>{};
  for (final r in await q('SELECT $_stageColumns FROM document_approvals WHERE feature = ANY(@aliases::text[]) AND "documentId" = ANY(@ids::text[]) ORDER BY "stageNo"', {'aliases': featureAliases(feature), 'ids': documentIds})) {
    (out[r['documentId'] as String] ??= []).add(StageRow.from(r));
  }
  return out;
}

/// Who may act on a stage that names its approvers: those whose turn it is, and the super approver.
List<String> waitingOn({required String approvalOrder, required List<String> approverUserIds, required List<String> approvedUserIds, String? superApproverUserId}) {
  final waiting = approvalOrder == 'SEQUENTIAL'
      ? [if (approvedUserIds.length < approverUserIds.length) approverUserIds[approvedUserIds.length]]
      : [
          for (final id in approverUserIds)
            if (!approvedUserIds.contains(id)) id,
        ];
  return {...waiting, ?superApproverUserId}.toList();
}

/// Where a pending document waits (the ERP's waitingStages for one document): its recorded trail
/// once anyone has acted (a rejected round starts again), otherwise the pipeline's first stage.
WaitingStage waitingStage(Pipeline? pipeline, List<StageRow> stored, {double? amount, String? businessUnitId}) {
  final live = stored.any((s) => s.status == 'REJECTED') ? const <StageRow>[] : stored;
  if (live.isNotEmpty) {
    final current = live.where((s) => s.status == 'PENDING').firstOrNull;
    if (current == null) return WaitingStage(approverIds: const [], stages: live.length);
    return WaitingStage(
      approverIds: current.approverUserIds.isEmpty ? null : waitingOn(approvalOrder: current.approvalOrder, approverUserIds: current.approverUserIds, approvedUserIds: current.approvedUserIds, superApproverUserId: current.superApproverUserId),
      turnIds: current.approverUserIds.isEmpty ? null : waitingOn(approvalOrder: current.approvalOrder, approverUserIds: current.approverUserIds, approvedUserIds: current.approvedUserIds),
      approvalOrder: current.approvalOrder,
      stageName: current.stageName,
      stageNo: current.stageNo,
      stages: live.length,
    );
  }
  if (pipeline == null) return const WaitingStage();
  final planned = pipeline.plan(amount: amount, businessUnitId: businessUnitId);
  final first = planned.firstOrNull;
  if (first == null) return const WaitingStage();
  try {
    // The first decision plans every stage strictly, so check them all.
    pipeline.plan(amount: amount, businessUnitId: businessUnitId, strict: true);
    return WaitingStage(
      approverIds: first.approverUserIds.isEmpty ? null : waitingOn(approvalOrder: first.approvalOrder, approverUserIds: first.approverUserIds, approvedUserIds: const [], superApproverUserId: first.superApproverUserId),
      turnIds: first.approverUserIds.isEmpty ? null : waitingOn(approvalOrder: first.approvalOrder, approverUserIds: first.approverUserIds, approvedUserIds: const []),
      approvalOrder: first.approvalOrder,
      stageName: first.name,
      stageNo: 1,
      stages: planned.length,
    );
  } on ApprovalException {
    // Some stage's approvers have no login: only the super approver can act.
    return WaitingStage(approverIds: [?first.superApproverUserId], approvalOrder: first.approvalOrder, stageName: first.name, stageNo: 1, stages: planned.length);
  }
}

/// A document going through approval.
class ApprovalTarget {
  const ApprovalTarget({required this.feature, required this.documentId, this.businessUnitId, this.amount, this.comment, this.applicantId});
  final String feature;
  final String documentId;
  final String? businessUnitId;
  final double? amount;
  final String? comment;

  /// The login that applied, when nobody may decide their own document.
  final String? applicantId;
}

/// The engine, on one transaction (or on plain queries for reads).
class ApprovalEngine {
  ApprovalEngine(this.q);
  final Query q;

  /// Some stage's approvers have no login, so only the super approver can move the document on.
  bool _stuck = false;

  Future<List<StageRow>> _stages(ApprovalTarget t) async => [
    for (final r in await q('SELECT $_stageColumns FROM document_approvals WHERE feature = ANY(@aliases::text[]) AND "documentId" = @doc ORDER BY "stageNo"', {'aliases': featureAliases(t.feature), 'doc': t.documentId})) StageRow.from(r),
  ];

  /// The document's stages, copied from the pipeline on first use (the ERP's ensureStages). A
  /// stage whose approvers cannot log in is refused, except for the master account or the super
  /// approver, to whom such a stage is given.
  Future<List<StageRow>> ensureStages(ApprovalTarget t, ApprovalActor trusted) async {
    var stages = await _stages(t);
    if (stages.any((s) => s.status == 'REJECTED')) {
      await q('DELETE FROM document_approvals WHERE feature = ANY(@aliases::text[]) AND "documentId" = @doc', {'aliases': featureAliases(t.feature), 'doc': t.documentId});
      stages = [];
    }
    if (stages.isNotEmpty) return stages;
    final pipeline = (await loadPipelines(q, [t.feature]))[t.feature];
    if (pipeline == null) return const [];
    final loose = pipeline.plan(amount: t.amount, businessUnitId: t.businessUnitId);
    final superUser = loose.firstOrNull?.superApproverUserId;
    final skip = trusted.isMaster || (superUser != null && trusted.id == superUser);
    final fresh = skip ? pipeline.plan(amount: t.amount, businessUnitId: t.businessUnitId, fallbackApprover: trusted.id) : pipeline.plan(amount: t.amount, businessUnitId: t.businessUnitId, strict: true);
    if (fresh.isEmpty) return const [];
    if (skip) {
      try {
        pipeline.plan(amount: t.amount, businessUnitId: t.businessUnitId, strict: true);
      } on ApprovalException {
        _stuck = true;
      }
    }
    for (final s in fresh) {
      await q(
        '''
        INSERT INTO document_approvals (id, feature, "documentId", "businessUnitId", "stageNo", "stageName", "approvalOrder", "requiredCount", "approverUserIds", "approvedUserIds", "superApproverUserId", status, "createdAt", "updatedAt")
        VALUES (gen_random_uuid(), @feature, @doc, @unit::uuid, @no, @name, @order, @required, @approvers::uuid[], ARRAY[]::varchar[], @super::uuid, 'PENDING', now(), now())''',
        {'feature': t.feature, 'doc': t.documentId, 'unit': t.businessUnitId, 'no': s.stageNo, 'name': s.name, 'order': s.approvalOrder, 'required': s.requiredCount, 'approvers': s.approverUserIds, 'super': s.superApproverUserId},
      );
    }
    return _stages(t);
  }

  /// Names of logins: the employee's, as a login's own name may be a role ("Master" is the CEO's).
  Future<Map<String, String>> userNames(Iterable<String> ids) async {
    final unique = {
      for (final id in ids)
        if (RegExp(r'^[0-9a-f-]{36}$', caseSensitive: false).hasMatch(id)) id,
    }.toList();
    if (unique.isEmpty) return const {};
    return {
      for (final u in await q('SELECT id::text AS id, trim(coalesce((SELECT e.name FROM employees e WHERE e."userId" = users.id ORDER BY e."isActive" DESC LIMIT 1), name)) AS name FROM users WHERE id::text = ANY(@ids::text[])', {'ids': unique})) u['id'] as String: u['name'] as String,
    };
  }

  /// Whether the actor acts as the super approver (true) or as one of the stage's approvers, or why
  /// they may not act yet. Stricter than the ERP, as the company asked: every stage is taken in
  /// turn, so the master account and the super approver (the CEO) wait for their own stage too.
  /// They step in only where nobody else can: no approver left but the applicant, or no login.
  Future<bool> _checkTurn(ApprovalActor actor, StageRow stage, String? applicantId) async {
    final isSuper = actor.isMaster || (stage.superApproverUserId != null && actor.id == stage.superApproverUserId);
    if (stage.approverUserIds.isEmpty) return isSuper;
    if (stage.approvedUserIds.contains(actor.id)) throw ApprovalException('You have already approved stage ${stage.stageNo} (${stage.stageName}); it is waiting for other approvers.');
    final waitingFor = stage.approvalOrder == 'SEQUENTIAL'
        ? [if (stage.approvedUserIds.length < stage.approverUserIds.length) stage.approverUserIds[stage.approvedUserIds.length]]
        : [
            for (final id in stage.approverUserIds)
              if (!stage.approvedUserIds.contains(id)) id,
          ];
    if (waitingFor.contains(actor.id)) return false;
    if (isSuper && (_stuck || waitingFor.every((id) => id == applicantId))) return true;
    final names = await userNames(waitingFor);
    final who = waitingFor.map((id) => names[id] ?? 'an approver').join(', ');
    throw ApprovalException('This document is at stage ${stage.stageNo} (${stage.stageName}), waiting for ${who.isEmpty ? 'its approvers' : who}.');
  }

  /// Records the actor's approval of the current stage (the ERP's recordApproval).
  Future<ApprovalResult> recordApproval(ApprovalActor actor, ApprovalTarget t) async {
    final stages = await ensureStages(t, actor);
    if (stages.isEmpty) return ApprovalResult.singleLayer;
    final current = stages.where((s) => s.status == 'PENDING').firstOrNull;
    if (current == null) return ApprovalResult(isFinal: true, stages: stages.length);
    final isSuper = await _checkTurn(actor, current, t.applicantId);
    final approved = current.approvedUserIds.contains(actor.id) ? current.approvedUserIds : [...current.approvedUserIds, actor.id];
    final done = isSuper || current.approverUserIds.isEmpty || approved.length >= current.requiredCount;
    final updated = await q(
      '''
      UPDATE document_approvals SET "approvedUserIds" = @approved::varchar[], status = @status, "actedBy" = @by, comment = @comment, "actedAt" = now(), "updatedAt" = now()
       WHERE id::text = @id AND status = 'PENDING' AND "approvedUserIds"::text[] = @before::text[] RETURNING id''',
      {'approved': approved, 'status': done ? 'APPROVED' : 'PENDING', 'by': actor.id, 'comment': _comment(t.comment), 'id': current.id, 'before': current.approvedUserIds},
    );
    if (updated.isEmpty) throw ApprovalException('Someone else acted on this approval at the same time. Reload and try again.');
    var cleared = current;
    var later = stages.where((s) => s.stageNo > current.stageNo && s.status == 'PENDING').firstOrNull;
    // Nobody is asked twice: the next stages that wait on this same person alone, and that their
    // one approval completes, are approved with this one.
    while (done && later != null && _alsoTheirs(actor, later)) {
      await q(
        '''
        UPDATE document_approvals SET "approvedUserIds" = @approved::varchar[], status = @status, "actedBy" = @by, comment = @comment, "actedAt" = now(), "updatedAt" = now()
         WHERE id::text = @id AND status = 'PENDING' ''',
        {'approved': [...later.approvedUserIds, actor.id], 'status': 'APPROVED', 'by': actor.id, 'comment': _comment(t.comment), 'id': later.id},
      );
      cleared = later;
      final after = cleared.stageNo;
      later = stages.where((s) => s.stageNo > after && s.status == 'PENDING').firstOrNull;
    }
    final isFinal = done && later == null;
    final next = isFinal ? null : (done ? later : current);
    return ApprovalResult(isFinal: isFinal, stageNo: cleared.stageNo, stageName: cleared.stageName, stageDone: done, nextNo: next?.stageNo, nextName: next?.stageName, stages: stages.length);
  }

  /// Whether [stage] waits on the actor and their approval alone completes it.
  static bool _alsoTheirs(ApprovalActor actor, StageRow stage) {
    if (stage.approverUserIds.isEmpty || stage.approvedUserIds.contains(actor.id)) return false;
    final turn = waitingOn(approvalOrder: stage.approvalOrder, approverUserIds: stage.approverUserIds, approvedUserIds: stage.approvedUserIds);
    return turn.contains(actor.id) && stage.approvedUserIds.length + 1 >= stage.requiredCount;
  }

  /// Records a rejection at the current stage; later stages are skipped (the ERP's recordRejection).
  Future<void> recordRejection(ApprovalActor actor, ApprovalTarget t) async {
    final stages = await ensureStages(t, actor);
    final current = stages.where((s) => s.status == 'PENDING').firstOrNull;
    if (current == null) return;
    await _checkTurn(actor, current, t.applicantId);
    await q('''UPDATE document_approvals SET status = 'REJECTED', "actedBy" = @by, comment = @comment, "actedAt" = now(), "updatedAt" = now() WHERE id::text = @id''', {'by': actor.id, 'comment': _comment(t.comment), 'id': current.id});
    await q('''UPDATE document_approvals SET status = 'SKIPPED', "updatedAt" = now() WHERE feature = ANY(@aliases::text[]) AND "documentId" = @doc AND "stageNo" > @no AND status = 'PENDING' ''', {'aliases': featureAliases(t.feature), 'doc': t.documentId, 'no': current.stageNo});
  }

  static String? _comment(String? c) {
    final t = c?.trim() ?? '';
    return t.isEmpty ? null : t;
  }

  /// The document's stages with names (the ERP's approvalOutlook): the recorded trail once anyone
  /// has acted, otherwise the stages the pipeline will apply, all pending.
  Future<List<TrailStage>> outlook(ApprovalTarget t) async {
    final stored = await _stages(t);
    if (stored.isNotEmpty) {
      final names = await userNames([
        for (final s in stored) ...[...s.approverUserIds, ...s.approvedUserIds, ?s.actedBy],
      ]);
      String name(String id) => names[id] ?? id;
      return [
        for (final s in stored)
          TrailStage(
            stageNo: s.stageNo,
            name: s.stageName,
            approvalOrder: s.approvalOrder,
            requiredCount: s.requiredCount,
            status: s.status,
            approverNames: s.approverUserIds.map(name).toList(),
            approvedNames: s.approvedUserIds.map(name).toList(),
            actedBy: s.actedBy == null ? null : name(s.actedBy!),
            actedAt: s.actedAt,
            comment: s.comment,
          ),
      ];
    }
    final pipeline = (await loadPipelines(q, [t.feature]))[t.feature];
    final planned = pipeline?.plan(amount: t.amount, businessUnitId: t.businessUnitId) ?? const <PlannedStage>[];
    final names = await userNames([for (final s in planned) ...s.approverUserIds]);
    return [
      for (final s in planned) TrailStage(stageNo: s.stageNo, name: s.name, approvalOrder: s.approvalOrder, requiredCount: s.requiredCount, status: 'PENDING', approverNames: [for (final id in s.approverUserIds) names[id] ?? id]),
    ];
  }
}
