import 'package:bridge_one/approvals/approval_api.dart';
import 'package:bridge_one/approvals/approval_engine.dart';
import 'package:bridge_one/approvals/approval_screen.dart';
import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/database.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const applicant = '00000000-0000-0000-0000-000000000001';
const first = '00000000-0000-0000-0000-000000000002';
const second = '00000000-0000-0000-0000-000000000003';
const names = {applicant: 'Md. Abdul Momin', first: 'Sabbir Sharon', second: 'Md. Manik Miah'};

/// A two-stage Employee Leave pipeline (Sabbir Sharon, then Md. Manik Miah) and three pending
/// documents in business unit bu1: leave lv1 by Md. Abdul Momin, sales order so1 and outlet out1
/// (neither has a pipeline). Both approvers may view and approve leave, sales orders and outlets.
class ApprovalDb extends Database {
  ApprovalDb({this.units = const ['bu1']}) : super(url: 'postgresql://t:t@t/t');
  final List<String> units;
  final stages = <Map<String, dynamic>>[];
  final notes = <Map<String, Object?>>[];
  final writes = <String>[];
  String leaveStatus = 'Pending';
  String outletStatus = 'PENDING';
  int _ids = 0;

  @override
  Future<T> inTransaction<T>(Future<T> Function(Query q) fn) => fn(query);

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    final me = params['id'];
    if (sql.contains('"isMaster", "allBusinessUnits"')) {
      return [
        {'isMaster': false, 'allBusinessUnits': false, 'allOffices': false, 'allWarehouses': false},
      ];
    }
    if (sql.contains('FROM user_permission_groups')) {
      return [
        for (final page in ['/hrm/self-service/leave-movement', '/rtm/outlet-setup', '/sales/orders']) {'fullAccess': false, 'activityKey': page, 'canView': true, 'canApprove': true},
      ];
    }
    if (sql.contains('FROM user_permission_overrides')) return [];
    if (sql.contains('user_business_unit_access')) {
      return [
        {'units': units, 'offices': 0, 'warehouses': 0},
      ];
    }
    if (sql.contains('FROM employees WHERE "userId" = @id')) {
      return me == applicant
          ? [
              {'id': 'e1'},
            ]
          : [];
    }
    if (sql.contains('AS mine')) {
      return [
        {'feature': 'Employee Leave', 'mine': params['user'] == first || params['user'] == second},
      ];
    }
    if (sql.contains(' AS source')) {
      return [
        if (sql.contains("'employee-leave' AS source") && leaveStatus == 'Pending')
          {'source': 'employee-leave', 'id': 'lv1', 'reference': '50067 — Md. Abdul Momin · Casual Leave', 'createdAt': DateTime(2026, 12, 10), 'unit': 'bu1', 'amount': null, 'stageFeature': null, 'stageDoc': null, 'stageUnit': null, 'stageAmount': null},
        if (sql.contains("'sales-order' AS source")) {'source': 'sales-order', 'id': 'so1', 'reference': 'SO-1104261200007', 'createdAt': DateTime(2026, 12, 9), 'unit': 'bu1', 'amount': 1500.0, 'stageFeature': null, 'stageDoc': null, 'stageUnit': null, 'stageAmount': null},
        if (sql.contains("'rtm-outlet' AS source") && outletStatus == 'PENDING')
          {'source': 'rtm-outlet', 'id': 'out1', 'reference': 'OUT-0001 — Mariner group', 'createdAt': DateTime(2026, 12, 11), 'unit': 'bu1', 'amount': null, 'stageFeature': null, 'stageDoc': null, 'stageUnit': null, 'stageAmount': null},
      ];
    }
    if (sql.contains('FROM approval_pipelines p WHERE p.feature')) {
      return [
        if ((params['names'] as List).contains('Employee Leave')) {'id': 'p1', 'feature': 'Employee Leave', 'superUser': null, 'superEmployee': null, 'updatedAt': DateTime(2026)},
      ];
    }
    if (sql.contains('FROM approval_stages WHERE')) {
      return [
        for (final (i, id) in ['s1', 's2'].indexed) {'id': id, 'pipelineId': 'p1', 'stageNo': i + 1, 'name': i == 0 ? 'Line Manager' : 'HR Head', 'approvalOrder': 'ANY', 'requiredCount': 1, 'allowThreshold': false, 'min': null, 'max': null},
      ];
    }
    if (sql.contains('FROM approval_stage_approvers a')) {
      return [
        {'stageId': 's1', 'userType': 'USER', 'userId': first, 'unit': null},
        {'stageId': 's2', 'userType': 'USER', 'userId': second, 'unit': null},
      ];
    }
    if (sql.contains('FROM users WHERE id::text = ANY')) {
      return [
        for (final id in params['ids'] as List)
          if (names[id] != null) {'id': id, 'name': names[id]},
      ];
    }
    if (sql.startsWith('SELECT') && sql.contains('FROM document_approvals')) {
      final docs = (params['ids'] as List?) ?? [params['doc']];
      return [
        for (final s in stages)
          if (docs.contains(s['documentId'])) s,
      ];
    }
    if (sql.contains('DELETE FROM document_approvals')) {
      stages.removeWhere((s) => s['documentId'] == params['doc']);
      return [];
    }
    if (sql.contains('INSERT INTO document_approvals')) {
      writes.add('stage ${params['no']}');
      stages.add({
        'id': 'da${++_ids}',
        'feature': params['feature'],
        'documentId': params['doc'],
        'stageNo': params['no'],
        'stageName': params['name'],
        'approvalOrder': params['order'],
        'requiredCount': params['required'],
        'approvers': params['approvers'],
        'approved': <String>[],
        'super': params['super'],
        'status': 'PENDING',
        'actedBy': null,
        'actedAt': null,
        'comment': null,
      });
      return [];
    }
    if (sql.contains('UPDATE document_approvals SET "approvedUserIds"')) {
      final s = stages.firstWhere((s) => s['id'] == params['id']);
      s['approved'] = params['approved'];
      s['status'] = params['status'];
      s['comment'] = params['comment'];
      return [
        {'id': s['id']},
      ];
    }
    if (sql.contains("SET status = 'REJECTED'")) {
      stages.firstWhere((s) => s['id'] == params['id'])['status'] = 'REJECTED';
      return [];
    }
    if (sql.contains("SET status = 'SKIPPED'")) {
      for (final s in stages) {
        if (s['documentId'] == params['doc'] && (s['stageNo'] as int) > (params['no'] as int) && s['status'] == 'PENDING') s['status'] = 'SKIPPED';
      }
      return [];
    }
    if (sql.contains('FROM leave_applications t JOIN employees')) {
      return [
        {'id': 'lv1', 'status': leaveStatus, 'employeeId': 'e1', 'userId': applicant, 'name': 'Md. Abdul Momin', 'employeeCode': '50067', 'unit': 'bu1', 'what': 'Casual Leave', 'days': 2, 'fromDate': DateTime(2026, 12, 20), 'toDate': DateTime(2026, 12, 21)},
      ];
    }
    if (sql.contains('UPDATE leave_applications')) {
      if (leaveStatus != 'Pending') return [];
      leaveStatus = params['status'] as String;
      writes.add('leave $leaveStatus by ${params['by']}');
      return [
        {'id': 'lv1'},
      ];
    }
    if (sql.contains('FROM rtm_outlets WHERE')) {
      return [
        {'id': 'out1', 'code': 'OUT-0001', 'unit': 'bu1', 'status': outletStatus},
      ];
    }
    if (sql.contains('UPDATE rtm_outlets')) {
      outletStatus = params['status'] as String;
      writes.add('outlet $outletStatus by ${params['by']}');
      return [];
    }
    if (sql.contains('INSERT INTO user_notifications')) {
      notes.add(params);
      return [];
    }
    throw StateError('Unexpected SQL: $sql');
  }
}

ApprovalApi api(ApprovalDb db, String user) => ApprovalApi(db, userId: user, userName: names[user]!);

void main() {
  test('Private lists what waits for me; Public lists the whole layer', () async {
    final db = ApprovalDb();
    final mine = await api(db, first).list(ApprovalView.private);
    expect([for (final i in mine) i.id], ['so1', 'lv1', 'out1']);
    final leave = mine.firstWhere((i) => i.id == 'lv1');
    expect(leave.stageText, 'Stage 1 of 2: Line Manager');
    expect(leave.waitingNames, ['Sabbir Sharon']);
    expect(leave.canDecide, isTrue);
    // Sales orders are listed but decided in the ERP.
    expect(mine.firstWhere((i) => i.id == 'so1').canDecide, isFalse);
    expect(mine.firstWhere((i) => i.id == 'out1').canDecide, isTrue);

    // Stage 2's approver does not have the leave in Private, but sees it in Public.
    final private = await api(db, second).list(ApprovalView.private);
    expect([for (final i in private) i.id], isNot(contains('lv1')));
    final public = await api(db, second).list(ApprovalView.public);
    final held = public.firstWhere((i) => i.id == 'lv1');
    expect(held.myTurn, isFalse);
    expect(held.canDecide, isFalse);
    expect(held.waitingNames, ['Sabbir Sharon']);
  });

  test('Business unit scope: nothing from other units', () async {
    final db = ApprovalDb(units: const ['bu2']);
    // The SQL filters on @units; the fake ignores it, but deciding checks the unit itself.
    final items = await api(db, first).list(ApprovalView.private);
    final leave = items.firstWhere((i) => i.id == 'lv1');
    await expectLater(api(db, first).decide(leave, approve: true), throwsA(isA<ApprovalException>().having((e) => e.message, 'message', 'Employee Leave not found.')));
  });

  test('Leave goes stage by stage; the last approval approves the application', () async {
    final db = ApprovalDb();
    var leave = (await api(db, first).list(ApprovalView.private)).firstWhere((i) => i.id == 'lv1');

    // Not the second approver's turn yet.
    await expectLater(api(db, second).decide(leave, approve: true), throwsA(isA<ApprovalException>().having((e) => e.message, 'message', contains('waiting for Sabbir Sharon'))));

    final done = await api(db, first).decide(leave, approve: true, comment: 'ok');
    expect(done, 'Stage 1 (Line Manager) approved; now waiting for stage 2 (HR Head).');
    expect(db.leaveStatus, 'Pending');
    expect(db.notes.map((n) => (n['user'], n['title'])), [(applicant, 'Casual Leave: stage 1 approved'), (second, 'Leave application to approve: Casual Leave (stage 2)')]);

    leave = (await api(db, second).list(ApprovalView.private)).firstWhere((i) => i.id == 'lv1');
    expect(leave.stageText, 'Stage 2 of 2: HR Head');
    expect(await api(db, second).decide(leave, approve: true), '${leave.reference} approved.');
    expect(db.leaveStatus, 'Approved');
    expect(db.writes.last, 'leave Approved by Md. Manik Miah');
    expect(db.notes.last['title'], 'Casual Leave approved');
    expect(db.notes.last['body'], 'Your 2 day(s) from 2026-12-20 to 2026-12-21 are approved.');

    // Decided: off the list, and a second decision is refused.
    expect((await api(db, second).list(ApprovalView.public)).any((i) => i.id == 'lv1'), isFalse);
    await expectLater(api(db, second).decide(leave, approve: false, comment: 'late'), throwsA(isA<ApprovalException>().having((e) => e.message, 'message', 'This application has already been decided.')));
  });

  test('Reject needs a reason, skips later stages, and you cannot decide your own', () async {
    final db = ApprovalDb();
    final leave = (await api(db, first).list(ApprovalView.private)).firstWhere((i) => i.id == 'lv1');
    await expectLater(api(db, first).decide(leave, approve: false), throwsA(isA<ApprovalException>().having((e) => e.message, 'message', 'Give a reason for the rejection.')));
    await expectLater(api(db, applicant).decide(leave, approve: true), throwsA(isA<ApprovalException>().having((e) => e.message, 'message', 'You cannot approve or reject your own application.')));

    expect(await api(db, first).decide(leave, approve: false, comment: 'Busy week'), '${leave.reference} rejected.');
    expect(db.leaveStatus, 'Rejected');
    expect([for (final s in db.stages) s['status']], ['REJECTED', 'SKIPPED']);
    expect(db.notes.single['body'], 'Your application for 2026-12-20 to 2026-12-21 was rejected by Sabbir Sharon.');
  });

  test('Outlet setup without a pipeline is approved at once; other categories go to the ERP', () async {
    final db = ApprovalDb();
    final items = await api(db, first).list(ApprovalView.private);
    final outlet = items.firstWhere((i) => i.id == 'out1');
    expect(await api(db, first).decide(outlet, approve: true), 'OUT-0001 — Mariner group approved.');
    expect(db.writes.last, 'outlet APPROVED by Sabbir Sharon');
    await expectLater(api(db, first).decide(outlet, approve: false, comment: 'x'), throwsA(isA<ApprovalException>().having((e) => e.message, 'message', 'OUT-0001 is already approved.')));
    final order = items.firstWhere((i) => i.id == 'so1');
    await expectLater(api(db, first).decide(order, approve: true), throwsA(isA<ApprovalException>().having((e) => e.message, 'message', 'Open Sales Order in the ERP to decide this.')));
  });

  testWidgets('Multi Layer Approval: Private/Public, stages and Approve', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final db = ApprovalDb();
    final auth = AuthService(db, ApiClient())..user = AppUser(id: second, name: names[second]!, phone: '01700000000', role: 'HR', initials: 'MM');
    await tester.pumpWidget(MaterialApp(home: MultiLayerApprovalScreen(auth: auth)));
    await tester.pumpAndSettle();
    expect(find.text('Multi Layer Approval'), findsOneWidget);
    expect(find.text('SO-1104261200007'), findsOneWidget);
    expect(find.textContaining('Casual Leave'), findsNothing);

    await tester.tap(find.text('Public'));
    await tester.pumpAndSettle();
    expect(find.text('Stage 1 of 2: Line Manager'), findsOneWidget);
    expect(find.text('Waiting for Sabbir Sharon'), findsOneWidget);

    // Open the leave: the trail, and no buttons as it is not this login's turn.
    await tester.tap(find.textContaining('Casual Leave').first);
    await tester.pumpAndSettle();
    expect(find.text('Stage 1: Line Manager'), findsOneWidget);
    expect(find.text('Stage 2: HR Head'), findsOneWidget);
    expect(find.text('It is waiting for Sabbir Sharon, not you.'), findsOneWidget);
    expect(find.byKey(const Key('approval-approve')), findsNothing);
    Navigator.of(tester.element(find.text('Stage 2: HR Head'))).pop();
    await tester.pumpAndSettle();

    // The outlet: Reject needs remarks, Approve approves.
    await tester.tap(find.text('OUT-0001 — Mariner group'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('approval-reject')));
    await tester.pump();
    expect(find.text('Give a reason for the rejection.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('approval-approve')));
    await tester.pumpAndSettle();
    expect(find.text('OUT-0001 — Mariner group approved.'), findsOneWidget);
    expect(db.outletStatus, 'APPROVED');
    expect(find.text('OUT-0001 — Mariner group'), findsNothing);
  });
}
