import '../core/database.dart';
import '../core/money.dart';
import '../hr/approvals.dart' show notifyUsers;
import '../sales/sales_access.dart' show SalesAccess, SalesException;
import 'approval_details.dart';
import 'approval_engine.dart';
import 'approval_sources.dart';

part 'approval_decisions.dart';

/// Private: documents that have come to this login for its decision (a super approver, such as
/// the CEO, gets one at their own stage, after the earlier approvers). Public: everything pending in the
/// categories this login approves, whoever's turn it is.
enum ApprovalView { private, public }

/// A pending document on Multi Layer Approval.
class ApprovalItem {
  const ApprovalItem({
    required this.source,
    required this.id,
    required this.reference,
    required this.createdAt,
    required this.stage,
    this.createdBy,
    this.amount,
    this.unit,
    this.stageFeature,
    this.stageDoc,
    this.stageUnit,
    this.stageAmount,
    this.waitingNames = const [],
    this.myTurn = false,
    this.canDecide = false,
  });
  final ApprovalSource source;
  final String id;
  final String reference;
  final DateTime createdAt;

  /// Who made it, when the ERP keeps a name.
  final String? createdBy;
  final double? amount;
  final String? unit;
  final WaitingStage stage;

  /// Approved through another pipeline (an advance's journal voucher: "Sales Collection").
  final String? stageFeature, stageDoc, stageUnit;
  final double? stageAmount;

  /// Who it waits for now (empty: whoever holds the page's Approve permission).
  final List<String> waitingNames;

  /// It is this login's turn.
  final bool myTurn;

  /// The app can approve or reject it now (else it is decided in the ERP).
  final bool canDecide;

  ApprovalTarget target([String? comment]) => ApprovalTarget(feature: stageFeature ?? source.feature ?? '', documentId: stageDoc ?? id, businessUnitId: stageFeature != null ? stageUnit : unit, amount: stageFeature != null ? stageAmount : amount, comment: comment);

  /// "Stage 1 of 2: Employee Movement Approval", or null for single-layer approval.
  String? get stageText => stage.stageName == null ? null : 'Stage ${stage.stageNo} of ${stage.stages}: ${stage.stageName}';
}

/// The login's permissions from its permission groups and overrides (the ERP's resolveGrants).
class Grants {
  const Grants({this.all = false, this.keys = const {}});
  final bool all;
  final Set<String> keys;

  static String key(String page, String action) => '${page.replaceFirst(RegExp(r'^/+'), '').replaceAll('/', '.')}.$action';
  bool allows(String page, String action) => all || keys.contains(key(page, action));
}

/// Approvals › Multi-layer approvals, ported from the ERP's Multilayer Approval (summary and
/// inbox services) and its engine. Every category is listed; journal vouchers,
/// purchase requisitions and orders, sales orders, transfer requests, store requisitions, Employee Leave, Employee Movement,
/// Employee Attendance, attendance phones and places, and Outlet Setup can be approved or rejected here, the rest in the ERP.
class ApprovalApi {
  ApprovalApi(this.db, {required this.userId, required this.userName});
  final Database db;
  final String userId;
  final String userName;

  /// Documents read per category.
  static const perSource = 1000;

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DbException catch (e) {
      throw ApprovalException(e.message);
    } on SalesException catch (e) {
      throw ApprovalException(e.message);
    }
  }

  Future<Map<String, dynamic>> _user(Query q) async {
    final u = (await q('SELECT "isMaster", "allBusinessUnits", "allOffices", "allWarehouses" FROM users WHERE id = @id', {'id': userId})).firstOrNull;
    if (u == null) throw ApprovalException('Your login was not found. Sign in again.');
    return u;
  }

  Future<Grants> _grants(Query q, bool isMaster) async {
    if (isMaster) return const Grants(all: true);
    final keys = <String>{};
    for (final g in await q(
      '''
      SELECT g."fullAccess", e."activityKey", e."canView", e."canCreate", e."canEdit", e."canDelete", e."canApprove", e."canManage"
        FROM user_permission_groups ug JOIN permission_groups g ON g.id = ug."groupId" LEFT JOIN permission_group_entries e ON e."groupId" = g.id
       WHERE ug."userId" = @id AND g.status::text = 'ACTIVE' ''',
      {'id': userId},
    )) {
      if (g['fullAccess'] == true) return const Grants(all: true);
      final page = g['activityKey'] as String?;
      if (page == null) continue;
      for (final (action, column) in const [('view', 'canView'), ('create', 'canCreate'), ('edit', 'canEdit'), ('delete', 'canDelete'), ('approve', 'canApprove'), ('manage', 'canManage')]) {
        if (g[column] == true) keys.add(Grants.key(page, action));
      }
    }
    final overrides = await q('SELECT "activityKey", action, effect::text AS effect FROM user_permission_overrides WHERE "userId" = @id', {'id': userId});
    for (final o in overrides) {
      if (o['effect'] == 'ALLOW') keys.add(Grants.key(o['activityKey'] as String, o['action'] as String));
    }
    // Deny wins over Allow and over every group.
    for (final o in overrides) {
      if (o['effect'] == 'DENY') keys.remove(Grants.key(o['activityKey'] as String, o['action'] as String));
    }
    return Grants(keys: keys);
  }

  /// The approve permissions somebody other than a master account holds (the ERP's usersAllowed).
  Future<Grants> _othersApprove(Query q) async {
    final rows = await q('''
      SELECT u.id::text AS id, 'GROUP' AS effect, g."fullAccess" AS full, e."activityKey" AS page
        FROM users u JOIN user_permission_groups ug ON ug."userId" = u.id JOIN permission_groups g ON g.id = ug."groupId" AND g.status::text = 'ACTIVE'
        LEFT JOIN permission_group_entries e ON e."groupId" = g.id AND e."canApprove"
       WHERE NOT u."isMaster" AND u."isActive" AND u."erpAccess" AND u.status::text NOT IN ('INACTIVE', 'SUSPENDED') AND (g."fullAccess" OR e."activityKey" IS NOT NULL)
      UNION ALL
      SELECT u.id::text, o.effect::text, false, o."activityKey"
        FROM users u JOIN user_permission_overrides o ON o."userId" = u.id AND o.action::text = 'approve'
       WHERE NOT u."isMaster" AND u."isActive" AND u."erpAccess" AND u.status::text NOT IN ('INACTIVE', 'SUSPENDED')''');
    if (rows.any((r) => r['full'] == true)) return const Grants(all: true);
    final denied = {for (final r in rows) if (r['effect'] == 'DENY') (r['id'], Grants.key(r['page'] as String, 'approve'))};
    return Grants(
      keys: {
        for (final r in rows)
          if (r['effect'] != 'DENY' && r['page'] != null)
            if (Grants.key(r['page'] as String, 'approve') case final key when !denied.contains((r['id'], key))) key,
      },
    );
  }

  /// The business units the login may switch to (the ERP's switchableBusinessUnits).
  Future<List<String>> _units(Query q, Map<String, dynamic> user) async {
    if (user['isMaster'] != true) {
      final access = await q(
        '''
        SELECT (SELECT array_agg("businessUnitId"::text) FROM user_business_unit_access WHERE "userId" = @id) AS units,
               (SELECT count(*) FROM user_office_access WHERE "userId" = @id)::int AS offices,
               (SELECT count(*) FROM user_warehouse_access WHERE "userId" = @id)::int AS warehouses''',
        {'id': userId},
      );
      final a = access.single;
      final units = [for (final u in (a['units'] as List?) ?? const []) u as String];
      final configured = user['allBusinessUnits'] == true || user['allOffices'] == true || user['allWarehouses'] == true || units.isNotEmpty || (a['offices'] as int) > 0 || (a['warehouses'] as int) > 0;
      if (configured && user['allBusinessUnits'] != true) return units;
    }
    return [for (final u in await q('SELECT id::text AS id FROM business_units')) u['id'] as String];
  }

  bool _mayApprove(ApprovalSource s, Grants grants) => s.approvePages.any((p) => grants.allows(p, 'approve'));

  /// The categories this login approves in (the ERP's approvableSourceIds): those whose pipeline
  /// names it (stage approver or super approver), or, without a pipeline, those whose page it
  /// may approve on.
  Future<List<ApprovalSource>> _approvable(Query q, bool isMaster, Grants grants) async {
    if (isMaster) return approvalSources;
    final employees = [
      for (final e in await q('SELECT id::text AS id FROM employees WHERE "userId" = @id', {'id': userId})) e['id'] as String,
    ];
    final rows = await q(
      '''
      SELECT p.feature,
             (p."superApproverUserId"::text = @user OR p."superApproverEmployeeId"::text = ANY(@employees::text[])
              OR EXISTS (SELECT 1 FROM approval_stages s JOIN approval_stage_approvers a ON a."stageId" = s.id
                          WHERE s."pipelineId" = p.id AND (a."userId"::text = @user OR a."employeeId"::text = ANY(@employees::text[])))) AS mine
        FROM approval_pipelines p''',
      {'user': userId, 'employees': employees},
    );
    final configured = {for (final r in rows) ...featureAliases(r['feature'] as String)};
    final mine = {
      for (final r in rows)
        if (r['mine'] == true) ...featureAliases(r['feature'] as String),
    };
    return [
      for (final s in approvalSources)
        if (s.feature != null && configured.contains(s.feature) ? mine.contains(s.feature) : !s.pipelineOnly && grants.allows(s.href, 'approve')) s,
    ];
  }

  /// The categories this login approves in, pending or not: the cards of the page, as in the ERP.
  Future<List<ApprovalSource>> categories() => _guard(() async {
    final q = db.query;
    final isMaster = (await _user(q))['isMaster'] == true;
    return _approvable(q, isMaster, await _grants(q, isMaster));
  });

  /// Whether this login approves anything: a category of its own, or a document waiting at a stage
  /// that names it.
  Future<bool> approves() async {
    if ((await categories()).isNotEmpty) return true;
    return _guard(() async => (await db.query(
          '''SELECT 1 AS n FROM document_approvals WHERE status = 'PENDING' AND (@id = ANY("approverUserIds"::text[]) OR "superApproverUserId"::text = @id) LIMIT 1''',
          {'id': userId},
        ))
            .isNotEmpty);
  }

  /// The pending documents of [view] (of one category when [only] is given), oldest first.
  Future<List<ApprovalItem>> list(ApprovalView view, {ApprovalSource? only}) => _guard(() async {
    final q = db.query;
    final user = await _user(q);
    final isMaster = user['isMaster'] == true;
    final grants = await _grants(q, isMaster);
    final all = view == ApprovalView.public
        ? await _approvable(q, isMaster, grants)
        : [
            for (final s in approvalSources)
              if (isMaster || s.pipelineOnly || s.approvePages.any((p) => grants.allows(p, 'view') && grants.allows(p, 'approve'))) s,
          ];
    final sources = [
      for (final s in all)
        if (only == null || s.id == only.id) s,
    ];
    if (sources.isEmpty) return const [];
    final units = await _units(q, user);
    final params = <String, Object?>{'units': units};
    for (final (i, s) in sources.indexed) {
      params['pending$i'] = s.pending;
    }
    final docs = await q(unionSql(sources, perSource), params);
    if (docs.isEmpty) return const [];

    final byId = {for (final s in sources) s.id: s};
    final features = {for (final s in sources) ?s.feature, for (final d in docs) ?(d['stageFeature'] as String?)};
    final pipelines = await loadPipelines(q, features);
    final stored = <String, List<StageRow>>{};
    final storedRows = await q(
      '''SELECT id::text AS id, feature, "documentId", "stageNo", "stageName", "approvalOrder", "requiredCount", "approverUserIds"::text[] AS approvers, "approvedUserIds"::text[] AS approved,
                "superApproverUserId"::text AS super, status, "actedBy", "actedAt", comment
           FROM document_approvals WHERE "documentId" = ANY(@ids::text[]) ORDER BY "stageNo"''',
      {
        'ids': [for (final d in docs) (d['stageDoc'] ?? d['id']) as String],
      },
    );
    for (final r in storedRows) {
      (stored['${r['feature']}|${r['documentId']}'] ??= []).add(StageRow.from(r));
    }
    List<StageRow> storedFor(String feature, String doc) => [for (final a in featureAliases(feature)) ...?stored['$a|$doc']];

    // Production orders keep their own stages.
    final production = <String, WaitingStage>{};
    final productionIds = [
      for (final d in docs)
        if (byId[d['source']]!.production) d['id'] as String,
    ];
    if (productionIds.isNotEmpty) {
      for (final r in await q(
        '''
        SELECT DISTINCT ON (a."orderId") a."orderId"::text AS "orderId", a."stageNo", a."stageName", a."approvalOrder", a."approverUserIds"::text[] AS approvers, a."approvedUserIds"::text[] AS approved,
               o."superApproverUserId"::text AS super, (SELECT count(*) FROM production_order_approvals x WHERE x."orderId" = a."orderId")::int AS stages
          FROM production_order_approvals a JOIN production_orders o ON o.id = a."orderId"
         WHERE a."orderId"::text = ANY(@ids::text[]) AND a.status::text = 'PENDING' ORDER BY a."orderId", a."stageNo"''',
        {'ids': productionIds},
      )) {
        final approvers = [for (final v in (r['approvers'] as List?) ?? const []) v as String];
        production[r['orderId'] as String] = WaitingStage(
          approverIds: approvers.isEmpty ? null : waitingOn(approvalOrder: r['approvalOrder'] as String, approverUserIds: approvers, approvedUserIds: [for (final v in (r['approved'] as List?) ?? const []) v as String], superApproverUserId: r['super'] as String?),
          turnIds: approvers.isEmpty ? null : waitingOn(approvalOrder: r['approvalOrder'] as String, approverUserIds: approvers, approvedUserIds: [for (final v in (r['approved'] as List?) ?? const []) v as String]),
          approvalOrder: r['approvalOrder'] as String,
          stageName: r['stageName'] as String,
          stageNo: r['stageNo'] as int,
          stages: r['stages'] as int,
        );
      }
    }

    // Nobody decides their own application: a stage left with only its applicant is the super approver's turn.
    const ownTables = {'employee-leave': 'leave_applications', 'employee-movement': 'movement_applications', 'attendance-device': 'employee_devices', 'attendance-location': 'employee_attendance_locations'};
    final applicants = <String, String?>{};
    for (final rows in await Future.wait([
      for (final e in ownTables.entries)
        if ([for (final d in docs) if (d['source'] == e.key) d['id'] as String] case final own when own.isNotEmpty)
          q('SELECT t.id::text AS id, e."userId"::text AS applicant FROM ${e.value} t JOIN employees e ON e.id = t."employeeId" WHERE t.id::text = ANY(@ids::text[])', {'ids': own}),
    ])) {
      for (final r in rows) {
        applicants[r['id'] as String] = r['applicant'] as String?;
      }
    }

    final items = <ApprovalItem>[];
    final turns = <ApprovalItem, List<String>>{};
    Grants? others;
    for (final d in docs) {
      final s = byId[d['source']]!;
      final id = d['id'] as String;
      final stageFeature = d['stageFeature'] as String?;
      final feature = stageFeature ?? s.feature;
      final doc = (d['stageDoc'] as String?) ?? id;
      final WaitingStage stage;
      if (s.production) {
        stage = production[id] ?? const WaitingStage(approverIds: []);
      } else if (feature == null) {
        stage = const WaitingStage();
      } else {
        try {
          stage = waitingStage(pipelines[feature], storedFor(feature, doc), amount: stageFeature != null ? d['stageAmount'] as double? : d['amount'] as double?, businessUnitId: stageFeature != null ? d['stageUnit'] as String? : d['unit'] as String?);
        } on ApprovalException {
          continue;
        }
      }
      // Decided already (every stage done, the module not yet updated): not waiting.
      if (stage.approverIds != null && stage.approverIds!.isEmpty && stage.stageName == null && stage.stages > 0) continue;
      // Stage by stage: it is the turn of the current stage's approvers only. The master account and
      // the super approver (the CEO) wait for their own stage, unless nobody else can act.
      var turn = stage.turnIds?.where((u) => u != applicants[id]).toList();
      if (turn != null && turn.isEmpty) turn = stage.approverIds!.where((u) => u != applicants[id]).toList();
      final myTurn = turn == null
          ? isMaster || (!s.pipelineOnly && _mayApprove(s, grants))
          : turn.isEmpty
          ? isMaster && stage.stageName != null
          : turn.contains(userId);
      if (view == ApprovalView.private) {
        if (!myTurn) continue;
        // Open to every holder of Approve: Private of the master account only when nobody else
        // holds it, as in the ERP's inbox. It can still be decided from Public.
        if (turn == null && isMaster && !s.pipelineOnly && _mayApprove(s, others ??= await _othersApprove(q))) continue;
      }
      final item = ApprovalItem(
          source: s,
          id: id,
          reference: d['reference'] as String? ?? id,
          createdAt: d['createdAt'] as DateTime,
          amount: d['amount'] as double?,
          unit: d['unit'] as String?,
          stage: stage,
          stageFeature: stageFeature,
          stageDoc: d['stageDoc'] as String?,
          stageUnit: d['stageUnit'] as String?,
          stageAmount: d['stageAmount'] as double?,
          myTurn: myTurn,
          canDecide: s.decidable && myTurn && (isMaster || s.pipelineOnly || _mayApprove(s, grants)),
      );
      items.add(item);
      turns[item] = turn ?? const [];
    }
    final names = await ApprovalEngine(q).userNames({for (final t in turns.values) ...t});
    final ids = <String, List<String>>{};
    for (final i in items) {
      (ids[i.source.id] ??= []).add(i.id);
    }
    final makers = {
      for (final rows in await Future.wait([
        for (final e in ids.entries) q(creatorsSql(approvalSpecs[e.key]!), {'ids': e.value}),
      ]))
        for (final r in rows) r['id'] as String: ApprovalDecisions.makerName(r['by']),
    };
    items.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return [
      for (final i in items)
        ApprovalItem(
          source: i.source,
          id: i.id,
          reference: i.reference,
          createdAt: i.createdAt,
          createdBy: makers[i.id],
          amount: i.amount,
          unit: i.unit,
          stage: i.stage,
          stageFeature: i.stageFeature,
          stageDoc: i.stageDoc,
          stageUnit: i.stageUnit,
          stageAmount: i.stageAmount,
          myTurn: i.myTurn,
          canDecide: i.canDecide,
          waitingNames: [for (final id in turns[i]!) names[id] ?? 'an approver'],
        ),
    ];
  });

  /// The document's stages with who approves each (the recorded trail, or the plan).
  Future<List<TrailStage>> trail(ApprovalItem item) => _guard(() async {
    if (item.source.feature == null && item.stageFeature == null) return const [];
    return ApprovalEngine(db.query).outlook(item.target());
  });

  // ── Deciding (Employee Leave, Employee Movement, Employee Attendance, Outlet Setup) ──

  /// Approves or rejects the document as the module's own page would: through its pipeline, the
  /// document's status changing only on a rejection or the last stage's approval.
  Future<String> decide(ApprovalItem item, {required bool approve, String comment = ''}) => _guard(() async {
    final s = item.source;
    if (!s.decidable) throw ApprovalException('Open ${s.label} in the ERP to decide this.');
    final q = db.query;
    final user = await _user(q);
    final isMaster = user['isMaster'] == true;
    final grants = await _grants(q, isMaster);
    if (!s.pipelineOnly && !_mayApprove(s, grants)) throw ApprovalException('You do not have Approve on ${s.label} in your ERP access.');
    comment = comment.trim();
    if (!approve && comment.isEmpty) throw ApprovalException('Give a reason for the rejection.');
    final units = await _units(q, user);
    final actor = ApprovalActor(id: userId, isMaster: isMaster);
    return switch (s.id) {
      'journal-voucher' => _decideVoucher(q, actor, units, item, approve, comment),
      'purchase-requisition' || 'purchase-order' => _decidePurchase(q, actor, units, item, approve, comment),
      'sales-order' => _decideOrder(q, actor, units, item, approve, comment),
      'transfer-request' || 'store-requisition' => _decideRequest(q, actor, units, item, approve, comment),
      'employee-leave' => _decideApplication(q, actor, units, item, approve, comment, table: 'leave_applications', feature: 'Employee Leave', kind: 'leave', refuseOwn: true),
      'employee-movement' => _decideApplication(q, actor, units, item, approve, comment, table: 'movement_applications', feature: 'Employee Movement', kind: 'movement', refuseOwn: true),
      'employee-attendance' => _decideApplication(q, actor, units, item, approve, comment, table: 'attendance_adjustments', feature: 'Employee Attendance', kind: 'attendance', refuseOwn: false),
      'attendance-device' => _decideRegistration(q, actor, units, item, approve, comment, table: 'employee_devices'),
      'attendance-location' => _decideRegistration(q, actor, units, item, approve, comment, table: 'employee_attendance_locations'),
      'rtm-outlet' => _decideOutlet(q, actor, units, item, approve, comment),
      _ => throw ApprovalException('Open ${s.label} in the ERP to decide this.'),
    };
  });

  String get _by => userName.length > 150 ? userName.substring(0, 150) : userName;

  static String _iso(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Leave, movement and attendance applications (the ERP's decideLeave, decideMovement and
  /// decideAttendanceAdjustment).
  Future<String> _decideApplication(Query q, ApprovalActor actor, List<String> units, ApprovalItem item, bool approve, String comment, {required String table, required String feature, required String kind, required bool refuseOwn}) async {
    final extra = switch (kind) {
      'leave' => ', t."leaveType" AS what, t.days, t."fromDate", t."toDate"',
      'movement' => ', t."movementType" AS what, t."fromDate", t."toDate", t."startTime", t."endTime", t.location',
      _ => ', t.date',
    };
    final a = (await q(
      '''
      SELECT t.id::text AS id, t.status, t."employeeId"::text AS "employeeId", e."userId"::text AS "userId", e.name, e."employeeCode", o."businessUnitId"::text AS unit $extra
        FROM $table t JOIN employees e ON e.id = t."employeeId" JOIN offices o ON o.id = e."officeId" WHERE t.id::text = @id''',
      {'id': item.id},
    )).firstOrNull;
    final noun = kind == 'attendance' ? 'adjustment' : 'application';
    if (a == null || !units.contains(a['unit'])) throw ApprovalException('${item.source.label} not found.');
    if (a['status'] != 'Pending') throw ApprovalException('This $noun has already been decided.');
    if (refuseOwn && !actor.isMaster) {
      final own = (await q('SELECT id::text AS id FROM employees WHERE "userId" = @id ORDER BY "isActive" DESC LIMIT 1', {'id': userId})).firstOrNull;
      if (own?['id'] == a['employeeId']) throw ApprovalException('You cannot approve or reject your own application.');
    }
    final status = approve ? 'Approved' : 'Rejected';
    final target = ApprovalTarget(feature: feature, documentId: item.id, businessUnitId: a['unit'] as String?, comment: comment, applicantId: refuseOwn ? a['userId'] as String? : null);
    final result = await db.inTransaction((t) async {
      final engine = ApprovalEngine(t);
      ApprovalResult? r;
      if (approve) {
        r = await engine.recordApproval(actor, target);
        if (!r.isFinal) return r;
      } else {
        await engine.recordRejection(actor, target);
      }
      final updated = await t('UPDATE $table SET status = @status, "decidedByName" = @by, "decidedAt" = now(), "updatedAt" = now() WHERE id::text = @id AND status = \'Pending\' RETURNING id', {'id': item.id, 'status': status, 'by': _by});
      if (updated.isEmpty) throw ApprovalException('This $noun has already been decided.');
      return r;
    });

    // The employee hears the outcome; the next stage's approvers hear it is their turn.
    final employeeUser = a['userId'] as String?;
    if (kind == 'leave') {
      final range = '${_iso(a['fromDate'] as DateTime)} to ${_iso(a['toDate'] as DateTime)}';
      final what = a['what'] as String;
      if (employeeUser != null) {
        if (!approve) {
          await notifyUsers(q, [employeeUser], kind: 'leave', title: '$what rejected', body: 'Your application for $range was rejected by $userName.', link: '/employee/leave/history');
        } else if (result?.isFinal ?? true) {
          await notifyUsers(q, [employeeUser], kind: 'leave', title: '$what approved', body: 'Your ${a['days']} day(s) from $range are approved.', link: '/employee/leave/history');
        } else if (result!.nextNo != null) {
          await notifyUsers(q, [employeeUser], kind: 'leave', title: '$what: stage ${result.stageNo} approved', body: 'Now waiting for ${result.nextName} (stage ${result.nextNo} of ${result.stages}).', link: '/employee/leave/history');
        }
      }
      if (result != null && !result.isFinal && result.stageDone) {
        await _notifyNext(q, target, employeeUser, kind: 'leave', title: 'Leave application to approve: $what (stage ${result.nextNo})', body: '${a['name']} (${a['employeeCode']}): $what, ${a['days']} day(s), $range.', link: '/hrm/self-service/leave-movement?leave=${item.id}');
      }
    } else if (kind == 'movement') {
      if (employeeUser != null && (!approve || (result?.isFinal ?? true))) {
        await notifyUsers(q, [employeeUser], kind: 'movement', title: 'Movement application ${status.toLowerCase()}', body: 'Decided by $userName.', link: '/employee/notifications');
      }
      if (result != null && !result.isFinal && result.stageDone) {
        final from = _iso(a['fromDate'] as DateTime), to = _iso(a['toDate'] as DateTime);
        await _notifyNext(
          q,
          target,
          employeeUser,
          kind: 'movement',
          title: 'Movement application to approve (stage ${result.nextNo})',
          body: '${a['name']} (${a['employeeCode']}): ${a['what']}, ${from == to ? from : '$from to $to'}, ${a['startTime']}–${a['endTime']}, ${a['location']}.',
          link: '/hrm/self-service/leave-movement?movement=${item.id}',
        );
      }
    } else if (employeeUser != null && (!approve || (result?.isFinal ?? true))) {
      await notifyUsers(q, [employeeUser], kind: 'attendance', title: 'Attendance correction ${status.toLowerCase()}', body: 'Your attendance for ${_iso(a['date'] as DateTime)} was ${status.toLowerCase()} by $userName.', link: '/employee/attendance-corrections');
    }
    return _outcome(item, approve, result);
  }

  /// Tells the approvers now waiting on the document (not the applicant).
  Future<void> _notifyNext(Query q, ApprovalTarget target, String? applicantUser, {required String kind, required String title, required String body, required String link}) async {
    final stored = await storedStages(q, target.feature, [target.documentId]);
    final current = (stored[target.documentId] ?? const <StageRow>[]).where((s) => s.status == 'PENDING').firstOrNull;
    if (current == null || current.approverUserIds.isEmpty) return;
    final ids = waitingOn(approvalOrder: current.approvalOrder, approverUserIds: current.approverUserIds, approvedUserIds: current.approvedUserIds);
    await notifyUsers(
      q,
      [
        for (final id in ids)
          if (id != applicantUser) id,
      ],
      kind: kind,
      title: title,
      body: body,
      link: link,
    );
  }

  /// Where an Attendance Register Location request is, for its map.
  Future<({double latitude, double longitude, int radiusM})?> place(ApprovalItem item) => _guard(() async {
    final r = (await db.query('SELECT latitude::float8 AS latitude, longitude::float8 AS longitude, "radiusM" FROM employee_attendance_locations WHERE id::text = @id', {'id': item.id})).firstOrNull;
    return r == null ? null : (latitude: r['latitude'] as double, longitude: r['longitude'] as double, radiusM: r['radiusM'] as int);
  });

  /// A phone or place an employee registered for attendance (as HR › Location & Device decides it,
  /// with every stage of its pipeline).
  Future<String> _decideRegistration(Query q, ApprovalActor actor, List<String> units, ApprovalItem item, bool approve, String comment, {required String table}) async {
    final isDevice = table == 'employee_devices';
    final a = (await q(
      '''
      SELECT t.status, t."employeeId"::text AS "employeeId", t.${isDevice ? '"deviceName"' : 'name'} AS title, ${isDevice ? 't."deviceId"' : 'NULL::text AS "deviceId"'}, e."userId"::text AS "userId", e.name, e."employeeCode", o."businessUnitId"::text AS unit
        FROM $table t JOIN employees e ON e.id = t."employeeId" JOIN offices o ON o.id = e."officeId" WHERE t.id::text = @id''',
      {'id': item.id},
    )).firstOrNull;
    if (a == null || !units.contains(a['unit'])) throw ApprovalException('This registration was not found.');
    if (a['status'] != 'Pending') throw ApprovalException('This registration has already been decided.');
    if (a['userId'] == userId) throw ApprovalException('You cannot decide your own registration.');
    final feature = item.source.feature!;
    if (!actor.isMaster && (await loadPipelines(q, [feature])).isEmpty) throw ApprovalException('You are not an approver of $feature.');
    final target = ApprovalTarget(feature: feature, documentId: item.id, businessUnitId: a['unit'] as String?, comment: comment, applicantId: a['userId'] as String?);
    final result = await db.inTransaction((t) async {
      if (approve && isDevice) {
        await t('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@key))', {'key': 'device:${a['deviceId']}'});
        final taken = (await t('''
          SELECT e.name FROM employee_devices d JOIN employees e ON e.id = d."employeeId"
           WHERE d."deviceId" = @device AND d.status = 'Approved' AND d."employeeId"::text <> @employee LIMIT 1''', {'device': a['deviceId'], 'employee': a['employeeId']})).firstOrNull;
        if (taken != null) throw ApprovalException('This phone is already approved for ${taken['name']}. Reject this one, or revoke theirs first.');
      }
      final engine = ApprovalEngine(t);
      ApprovalResult? r;
      if (approve) {
        r = await engine.recordApproval(actor, target);
        if (!r.isFinal) return r;
      } else {
        await engine.recordRejection(actor, target);
      }
      final done = await t('UPDATE $table SET status = @status, "decidedByName" = @by, "decidedAt" = now(), "updatedAt" = now() WHERE id::text = @id AND status = \'Pending\' RETURNING id', {'id': item.id, 'status': approve ? 'Approved' : 'Rejected', 'by': _by});
      if (done.isEmpty) throw ApprovalException('This registration has already been decided.');
      return r;
    });
    final what = isDevice ? 'Phone registration' : 'Attendance location';
    final employeeUser = a['userId'] as String?;
    if (employeeUser != null && (!approve || (result?.isFinal ?? true))) {
      await notifyUsers(q, [employeeUser], kind: 'attendance', title: '$what ${approve ? 'approved' : 'rejected'}', body: '${a['title']}. Decided by $userName.', link: '/employee/notifications');
    }
    if (result != null && !result.isFinal && result.stageDone) {
      await _notifyNext(q, target, employeeUser, kind: 'attendance', title: '$what to approve (stage ${result.nextNo})', body: '${a['name']} (${a['employeeCode']}): ${a['title']}. Approve it in the Bridge One app (Multi Layer Approval).', link: '/employee/notifications');
    }
    return _outcome(item, approve, result);
  }

  /// Outlet Setup approval (the ERP's reviewOutlet).
  Future<String> _decideOutlet(Query q, ApprovalActor actor, List<String> units, ApprovalItem item, bool approve, String comment) async {
    final o = (await q('SELECT id::text AS id, code, "businessUnitId"::text AS unit, "approvalStatus"::text AS status FROM rtm_outlets WHERE id::text = @id', {'id': item.id})).firstOrNull;
    if (o == null || !units.contains(o['unit'])) throw ApprovalException('Outlet not found.');
    if (o['status'] != 'PENDING') throw ApprovalException('${o['code']} is already ${o['status'] == 'APPROVED' ? 'approved' : (o['status'] as String).toLowerCase()}.');
    final target = ApprovalTarget(feature: 'Outlet Setup Approval', documentId: item.id, businessUnitId: o['unit'] as String?, comment: comment);
    final result = await db.inTransaction((t) async {
      final engine = ApprovalEngine(t);
      ApprovalResult? r;
      if (approve) {
        r = await engine.recordApproval(actor, target);
        if (!r.isFinal) return r;
      } else {
        await engine.recordRejection(actor, target);
      }
      await t('''UPDATE rtm_outlets SET "approvalStatus" = @status::"RtmDocStatus", "approvedBy" = @by, "updatedAt" = now() WHERE id::text = @id''', {'id': item.id, 'status': approve ? 'APPROVED' : 'REJECTED', 'by': _by});
      return r;
    });
    return _outcome(item, approve, result);
  }

  static String _outcome(ApprovalItem item, bool approve, ApprovalResult? r) {
    if (!approve) return '${item.reference} rejected.';
    if (r == null || r.isFinal) return '${item.reference} approved.';
    if (!r.stageDone) return 'Stage ${r.stageNo} (${r.stageName}): your approval is recorded; more approvers needed.';
    return 'Stage ${r.stageNo} (${r.stageName}) approved; now waiting for stage ${r.nextNo} (${r.nextName}).';
  }
}
