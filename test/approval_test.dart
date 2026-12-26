import 'package:bridge_one/approvals/approval_api.dart';
import 'package:bridge_one/approvals/approval_engine.dart';
import 'package:bridge_one/approvals/approval_screen.dart';
import 'package:bridge_one/approvals/approval_sources.dart';
import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/database.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const applicant = '00000000-0000-0000-0000-000000000001';
const first = '00000000-0000-0000-0000-000000000002';
const second = '00000000-0000-0000-0000-000000000003';
const ceo = '00000000-0000-0000-0000-000000000004';
const names = {applicant: 'Md. Abdul Momin', first: 'Sabbir Sharon', second: 'Md. Manik Miah', ceo: 'Md. Usuf Ali'};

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
  String? phoneStatus;
  String orderStatus = 'PENDING_APPROVAL';

  /// A journal voucher whose pipeline is [first], then the super approver [ceo].
  String? voucherStatus;
  bool master = false;
  bool othersApproveOutlets = false;
  bool ceoStage = true;

  /// Who holds the voucher's second stage.
  String ceoStageUser = ceo;
  String leaveApplicant = applicant;
  String? leaveSuper;
  final events = <String>[];
  bool phoneTaken = false;
  int _ids = 0;

  @override
  Future<T> inTransaction<T>(Future<T> Function(Query q) fn) => fn(query);

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    final me = params['id'];
    if (sql.contains('"isMaster", "allBusinessUnits"')) {
      return [
        {'isMaster': master, 'allBusinessUnits': false, 'allOffices': false, 'allWarehouses': false},
      ];
    }
    if (sql.contains("'GROUP' AS effect")) {
      return [
        if (othersApproveOutlets) {'id': first, 'effect': 'GROUP', 'full': false, 'page': '/rtm/outlet-setup'},
      ];
    }
    if (sql.contains('FROM user_permission_groups')) {
      return [
        for (final page in ['/hrm/self-service/leave-movement', '/rtm/outlet-setup', '/sales/orders', '/accounts/journal']) {'fullAccess': false, 'activityKey': page, 'canView': true, 'canApprove': true},
      ];
    }
    if (sql.contains('FROM user_permission_overrides')) return [];
    if (sql.contains('user_business_unit_access')) {
      return [
        {'units': units, 'offices': 0, 'warehouses': 0},
      ];
    }
    if (sql == 'SELECT id::text AS id FROM business_units') {
      return [
        {'id': 'bu1'},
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
        if (phoneStatus != null) {'feature': 'Attendance Register Device', 'mine': params['user'] == second},
      ];
    }
    if (sql.contains(' AS source')) {
      return [
        if (sql.contains("'employee-leave' AS source") && leaveStatus == 'Pending')
          {'source': 'employee-leave', 'id': 'lv1', 'reference': '50067 — Md. Abdul Momin · Casual Leave', 'createdAt': DateTime(2026, 12, 10), 'unit': 'bu1', 'amount': null, 'stageFeature': null, 'stageDoc': null, 'stageUnit': null, 'stageAmount': null},
        if (sql.contains("'attendance-device' AS source") && phoneStatus == 'Pending')
          {'source': 'attendance-device', 'id': 'ph1', 'reference': '50067 — Md. Abdul Momin · Pixel 8', 'createdAt': DateTime(2026, 12, 12), 'unit': 'bu1', 'amount': null, 'stageFeature': null, 'stageDoc': null, 'stageUnit': null, 'stageAmount': null},
        if (sql.contains("'journal-voucher' AS source") && voucherStatus == 'PENDING')
          {'source': 'journal-voucher', 'id': 'jv1', 'reference': 'BR-MG261200005', 'createdAt': DateTime(2026, 12, 8), 'unit': 'bu1', 'amount': 40000.0, 'stageFeature': null, 'stageDoc': null, 'stageUnit': null, 'stageAmount': null},
        if (sql.contains("'sales-order' AS source") && orderStatus == 'PENDING_APPROVAL') {'source': 'sales-order', 'id': 'so1', 'reference': 'SO-1104261200007', 'createdAt': DateTime(2026, 12, 9), 'unit': 'bu1', 'amount': 1500.0, 'stageFeature': null, 'stageDoc': null, 'stageUnit': null, 'stageAmount': null},
        if (sql.contains("'rtm-outlet' AS source") && outletStatus == 'PENDING')
          {'source': 'rtm-outlet', 'id': 'out1', 'reference': 'OUT-0001 — Mariner group', 'createdAt': DateTime(2026, 12, 11), 'unit': 'bu1', 'amount': null, 'stageFeature': null, 'stageDoc': null, 'stageUnit': null, 'stageAmount': null},
      ];
    }
    if (sql.contains('FROM approval_pipelines p WHERE p.feature')) {
      return [
        if (voucherStatus != null && (params['names'] as List).contains('Journal Voucher')) {'id': 'p3', 'feature': 'Journal Voucher', 'superUser': ceo, 'superEmployee': null, 'updatedAt': DateTime(2026)},
        if ((params['names'] as List).contains('Employee Leave')) {'id': 'p1', 'feature': 'Employee Leave', 'superUser': leaveSuper, 'superEmployee': null, 'updatedAt': DateTime(2026)},
        if (phoneStatus != null && (params['names'] as List).contains('Attendance Register Device')) {'id': 'p2', 'feature': 'Attendance Register Device', 'superUser': null, 'superEmployee': null, 'updatedAt': DateTime(2026)},
      ];
    }
    if (sql.contains('FROM approval_stages WHERE')) {
      return [
        for (final (i, id) in ['s1', 's2'].indexed) {'id': id, 'pipelineId': 'p1', 'stageNo': i + 1, 'name': i == 0 ? 'Line Manager' : 'HR Head', 'approvalOrder': 'ANY', 'requiredCount': 1, 'allowThreshold': false, 'min': null, 'max': null},
        if (voucherStatus != null) {'id': 'j1', 'pipelineId': 'p3', 'stageNo': 1, 'name': 'Journal Approval', 'approvalOrder': 'SEQUENTIAL', 'requiredCount': 1, 'allowThreshold': false, 'min': null, 'max': null},
        if (voucherStatus != null && ceoStage) {'id': 'j2', 'pipelineId': 'p3', 'stageNo': 2, 'name': 'CEO', 'approvalOrder': 'SEQUENTIAL', 'requiredCount': 1, 'allowThreshold': false, 'min': null, 'max': null},
        if (phoneStatus != null) {'id': 's3', 'pipelineId': 'p2', 'stageNo': 1, 'name': 'HR', 'approvalOrder': 'ANY', 'requiredCount': 1, 'allowThreshold': false, 'min': null, 'max': null},
      ];
    }
    if (sql.contains('FROM approval_stage_approvers a')) {
      return [
        {'stageId': 's1', 'userType': 'USER', 'userId': first, 'unit': null},
        {'stageId': 's2', 'userType': 'USER', 'userId': second, 'unit': null},
        {'stageId': 's3', 'userType': 'USER', 'userId': second, 'unit': null},
        {'stageId': 'j1', 'userType': 'USER', 'userId': first, 'unit': null},
        {'stageId': 'j2', 'userType': 'USER', 'userId': ceoStageUser, 'unit': null},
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
    if (sql.contains("UPDATE document_approvals SET status = 'REJECTED'")) {
      stages.firstWhere((s) => s['id'] == params['id'])['status'] = 'REJECTED';
      return [];
    }
    if (sql.contains("SET status = 'SKIPPED'")) {
      for (final s in stages) {
        if (s['documentId'] == params['doc'] && (s['stageNo'] as int) > (params['no'] as int) && s['status'] == 'PENDING') s['status'] = 'SKIPPED';
      }
      return [];
    }
    if (sql.contains('AS applicant')) {
      return [
        for (final id in params['ids'] as List) {'id': id, 'applicant': id == 'lv1' ? leaveApplicant : applicant},
      ];
    }
    if (sql.contains('ANY(@ids::uuid[])')) {
      return [
        for (final id in params['ids'] as List) {'id': id, 'by': id == 'so1' ? '54d0535c-29d0-40e0-bb18-34afe60de971' : 'RSM Md. Anarul Islam'},
      ];
    }
    if (sql.contains('AS created')) {
      return [
        if (sql.contains('FROM journal_vouchers t'))
          {'by': 'RSM Md. Anarul Islam', 'created': DateTime.utc(2026, 12, 8, 4), 'f0': DateTime(2026, 12, 7), 'f1': 'Bank Receive', 'f2': 'Dhaka Head Office', 'f3': null, 'f4': null, 'f5': null, 'f6': 'Bank Receive- BR-MG261200005', 'a0': 40000.0, 'a1': 40000.0}
        else
          {'by': 'Md. Abdul Momin', 'created': DateTime.utc(2026, 12, 10)},
      ];
    }
    if (sql.contains('FROM journal_voucher_lines l WHERE')) {
      return [
        {'title': '30102010 - MGV-Sales', 'sub': null, 'label': 'Debit', 'amount': 40000.0},
        {'title': '10201001 - Accounts receivable', 'sub': 'Saleha Electric-Keraniganj', 'label': 'Credit', 'amount': 40000.0},
      ];
    }
    if (sql.contains('AS key FROM accounts_attachments') || sql.contains('FROM sales_order_lines l')) return [];
    if (sql.contains('FROM journal_vouchers v WHERE')) {
      return [
        {'status': voucherStatus, 'origin': null, 'sourceId': null, 'amount': 40000.0, 'unit': 'bu1'},
      ];
    }
    if (sql.contains('UPDATE journal_vouchers')) {
      voucherStatus = RegExp("status = '([A-Z]+)'").firstMatch(sql)![1];
      writes.add('voucher $voucherStatus');
      return [];
    }
    if (sql.contains('UPDATE accounts a')) {
      writes.add('ledger');
      return [];
    }
    if (sql.contains('JOIN users m ON')) {
      return [
        {'id': applicant, 'name': 'RSM Md. Anarul Islam'},
      ];
    }
    if (sql.contains('FROM leave_applications t JOIN employees')) {
      return [
        {'id': 'lv1', 'status': leaveStatus, 'employeeId': 'e1', 'userId': leaveApplicant, 'name': 'Md. Abdul Momin', 'employeeCode': '50067', 'unit': 'bu1', 'what': 'Casual Leave', 'days': 2, 'fromDate': DateTime(2026, 12, 20), 'toDate': DateTime(2026, 12, 21)},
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
    if (sql.contains('FROM employee_devices t JOIN')) {
      return [
        {'status': phoneStatus, 'employeeId': 'e1', 'title': 'Pixel 8', 'deviceId': 'abc', 'userId': applicant, 'name': 'Md. Abdul Momin', 'employeeCode': '50067', 'unit': 'bu1'},
      ];
    }
    if (sql.contains('pg_advisory_xact_lock')) return [];
    if (sql.contains('FROM employee_devices d JOIN')) {
      return [
        if (phoneTaken) {'name': 'Sabbir Sharon'},
      ];
    }
    if (sql.contains('UPDATE employee_devices')) {
      phoneStatus = params['status'] as String;
      return [
        {'id': 'ph1'},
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
    expect(mine.firstWhere((i) => i.id == 'so1').canDecide, isTrue);
    // A maker kept only as an id no login has is not shown.
    expect(mine.firstWhere((i) => i.id == 'so1').createdBy, isNull);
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
    final budget = ApprovalItem(source: approvalSources.firstWhere((s) => s.id == 'budget'), id: 'b1', reference: 'B-1', createdAt: DateTime(2026), stage: const WaitingStage());
    await expectLater(api(db, first).decide(budget, approve: true), throwsA(isA<ApprovalException>().having((e) => e.message, 'message', 'Open Budget in the ERP to decide this.')));
  });

  test('An attendance phone is decided only by the approver its pipeline names', () async {
    final db = ApprovalDb()..phoneStatus = 'Pending';
    expect((await api(db, first).list(ApprovalView.private)).any((i) => i.id == 'ph1'), isFalse);
    expect((await api(db, first).list(ApprovalView.public)).any((i) => i.id == 'ph1'), isFalse);
    final phone = (await api(db, second).list(ApprovalView.private)).firstWhere((i) => i.id == 'ph1');
    expect(phone.canDecide, isTrue);
    expect((await api(db, second).list(ApprovalView.private, only: phone.source)).map((i) => i.id), ['ph1']);

    Matcher says(String text) => throwsA(isA<ApprovalException>().having((e) => e.message, 'message', contains(text)));
    await expectLater(api(db, applicant).decide(phone, approve: true), says('your own registration'));
    await expectLater(api(db, first).decide(phone, approve: true), says('waiting for Md. Manik Miah'));
    db.phoneTaken = true;
    await expectLater(api(db, second).decide(phone, approve: true), says('already approved for Sabbir Sharon'));
    expect(db.phoneStatus, 'Pending');

    db.phoneTaken = false;
    expect(await api(db, second).decide(phone, approve: true), '${phone.reference} approved.');
    expect(db.phoneStatus, 'Approved');
    expect(db.notes.single['title'], 'Phone registration approved');
  });

  test('An attendance phone without a pipeline is nobody\'s turn but the master\'s', () async {
    final db = ApprovalDb()..phoneStatus = 'Pending';
    final phone = (await api(db, second).list(ApprovalView.private)).firstWhere((i) => i.id == 'ph1');
    final bare = _NoPipeline()..phoneStatus = 'Pending';
    expect((await api(bare, second).list(ApprovalView.private)).any((i) => i.id == 'ph1'), isFalse);
    await expectLater(api(bare, second).decide(phone, approve: true), throwsA(isA<ApprovalException>().having((e) => e.message, 'message', 'You are not an approver of Attendance Register Device.')));
  });

  test('The CEO gets a voucher only after the approvers before, then it posts', () async {
    final db = ApprovalDb()..voucherStatus = 'PENDING';
    Future<bool> sees(String user, ApprovalView view) async => (await api(db, user).list(view)).any((i) => i.id == 'jv1');

    expect(await sees(first, ApprovalView.private), isTrue);
    expect(await sees(ceo, ApprovalView.private), isFalse);
    final voucher = (await api(db, first).list(ApprovalView.private)).firstWhere((i) => i.id == 'jv1');
    expect((voucher.createdBy, voucher.stage.approvalOrder), ('RSM Md. Anarul Islam', 'SEQUENTIAL'));
    expect(voucher.waitingNames, ['Sabbir Sharon']);

    expect(await api(db, first).decide(voucher, approve: true), 'Stage 1 (Journal Approval) approved; now waiting for stage 2 (CEO).');
    expect(db.voucherStatus, 'PENDING');
    expect(db.notes.map((n) => n['user']), [ceo]);
    expect(await sees(first, ApprovalView.private), isFalse);
    expect(await sees(ceo, ApprovalView.private), isTrue);

    expect(await api(db, ceo).decide(voucher, approve: true), 'BR-MG261200005 approved.');
    expect(db.writes.sublist(db.writes.length - 2), ['voucher POSTED', 'ledger']);
    await expectLater(api(db, ceo).decide(voucher, approve: false, comment: 'x'), throwsA(isA<ApprovalException>().having((e) => e.message, 'message', 'BR-MG261200005 has already been decided.')));
  });

  test('Whoever holds the next stage too is not asked twice: one approval clears both', () async {
    final db = ApprovalDb()
      ..voucherStatus = 'PENDING'
      ..ceoStageUser = first;
    final voucher = (await api(db, first).list(ApprovalView.private)).firstWhere((i) => i.id == 'jv1');
    expect(await api(db, first).decide(voucher, approve: true), 'BR-MG261200005 approved.');
    expect(db.stages.map((s) => (s['stageNo'], s['status'])), [(1, 'APPROVED'), (2, 'APPROVED')]);
    expect(db.writes.sublist(db.writes.length - 2), ['voucher POSTED', 'ledger']);
  });

  test('The master account and the super approver cannot act before their stage, even from Public', () async {
    for (final master in [true, false]) {
      final db = ApprovalDb()
        ..voucherStatus = 'PENDING'
        ..master = master;
      Future<ApprovalItem> voucher() async => (await api(db, master ? ceo : first).list(ApprovalView.public)).firstWhere((i) => i.id == 'jv1');
      final early = await voucher();
      if (master) expect((early.myTurn, early.canDecide, early.waitingNames.join()), (false, false, 'Sabbir Sharon'));
      for (final approve in [true, false]) {
        await expectLater(api(db, ceo).decide(early, approve: approve, comment: 'x'), throwsA(isA<ApprovalException>().having((e) => e.message, 'message', contains('waiting for Sabbir Sharon'))));
      }
      expect(db.voucherStatus, 'PENDING');
      db.master = false;
      await api(db, first).decide(early, approve: true);
      db.master = master;
      if (master) expect((await voucher()).canDecide, isTrue);
      expect(await api(db, ceo).decide(early, approve: true), 'BR-MG261200005 approved.');
    }
  });

  test('A document without stages is in the master\'s Private only when nobody else may approve it', () async {
    final db = ApprovalDb()..master = true;
    Future<ApprovalItem?> outlet(ApprovalView view) async => (await api(db, ceo).list(view)).where((i) => i.id == 'out1').firstOrNull;
    expect(await outlet(ApprovalView.private), isNotNull);
    db.othersApproveOutlets = true;
    expect(await outlet(ApprovalView.private), isNull);
    expect((await outlet(ApprovalView.public))?.canDecide, isTrue);
  });

  test('A super approver who is in no stage is not asked; a rejected voucher never reaches the ledger', () async {
    final db = ApprovalDb()
      ..voucherStatus = 'PENDING'
      ..ceoStage = false;
    expect((await api(db, ceo).list(ApprovalView.private)).any((i) => i.id == 'jv1'), isFalse);
    final voucher = (await api(db, first).list(ApprovalView.private)).firstWhere((i) => i.id == 'jv1');
    expect(await api(db, first).decide(voucher, approve: false, comment: 'Wrong account'), 'BR-MG261200005 rejected.');
    expect(db.writes, contains('voucher REJECTED'));
    expect(db.writes, isNot(contains('ledger')));
  });

  test('Review sends a note to the maker and leaves the voucher pending', () async {
    final db = ApprovalDb()..voucherStatus = 'PENDING';
    final voucher = (await api(db, first).list(ApprovalView.private)).firstWhere((i) => i.id == 'jv1');
    expect(await api(db, first).review(voucher, 'Attach the slip'), 'Review note sent to RSM Md. Anarul Islam.');
    expect(db.voucherStatus, 'PENDING');
    expect((db.notes.single['user'], db.notes.single['body']), (applicant, 'Attach the slip — Sabbir Sharon'));
    await expectLater(api(db, first).review(voucher, ' '), throwsA(isA<ApprovalException>()));
  });

  testWidgets('Journal Voucher: the list card, the details and Reject with a reason', (tester) async {
    tester.view.physicalSize = const Size(1080, 4800);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final db = ApprovalDb()..voucherStatus = 'PENDING';
    final auth = AuthService(db, ApiClient())..user = AppUser(id: first, name: names[first]!, phone: '01700000000', role: 'HR', initials: 'SS');
    await tester.pumpWidget(MaterialApp(home: MultiLayerApprovalScreen(auth: auth)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Journal Voucher'));
    await tester.pumpAndSettle();
    expect(find.text('Journal Voucher Approval'), findsOneWidget);
    expect(find.text('RSM Md. Anarul Islam · In Sequence'), findsOneWidget);
    expect(find.text('Dec 08, 2026'), findsOneWidget);
    await tester.tap(find.text('BR-MG261200005'));
    await tester.pumpAndSettle();
    for (final text in ['Journal Voucher Details', 'Created By', '08-12-2026', '07-12-2026', 'Bank Receive', 'Dhaka Head Office', 'Journal Details', 'Saleha Electric-Keraniganj', 'Debit: ৳ 40,000.00', 'Credit: ৳ 40,000.00', 'Approval User List', 'Sabbir Sharon', 'Md. Usuf Ali']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    await tester.tap(find.byKey(const Key('approval-reject')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('approval-confirm')));
    await tester.pump();
    expect(find.text('Give a reason for the rejection.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('approval-remarks')), 'Wrong account');
    await tester.tap(find.byKey(const Key('approval-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('BR-MG261200005 rejected.'), findsOneWidget);
    expect(db.voucherStatus, 'REJECTED');
  });

  test('A leave whose only approver made it goes to the super approver', () async {
    final db = ApprovalDb()..leaveSuper = ceo;
    Future<bool> ceoSees() async => (await api(db, ceo).list(ApprovalView.private)).any((i) => i.id == 'lv1');
    expect(await ceoSees(), isFalse);
    db.leaveApplicant = first;
    expect(await ceoSees(), isTrue);
    // And the super approver can then act on it.
    final leave = (await api(db, ceo).list(ApprovalView.private)).firstWhere((i) => i.id == 'lv1');
    expect(leave.waitingNames, ['Md. Usuf Ali']);
    expect(await api(db, ceo).decide(leave, approve: true), contains('now waiting for stage 2'));
  });

  testWidgets('The master sees every category in Private and Public, 0 when nothing is pending', (tester) async {
    tester.view.physicalSize = const Size(1080, 14000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final db = ApprovalDb()..master = true;
    final auth = AuthService(db, ApiClient())..user = AppUser(id: ceo, name: names[ceo]!, phone: '01700000000', role: 'CEO', initials: 'UA');
    await tester.pumpWidget(MaterialApp(home: MultiLayerApprovalScreen(auth: auth)));
    for (var view = 0; view < 2; view++) {
      await tester.pumpAndSettle();
      for (final s in approvalSources) {
        expect(find.byKey(Key('approval-count-${s.id}')), findsOneWidget, reason: s.id);
      }
      expect(tester.widget<Text>(find.byKey(const Key('approval-count-budget'))).data, '0');
      if (view == 0) await tester.tap(find.byKey(const Key('approval-view')));
    }
    expect(tester.widget<Text>(find.byKey(const Key('approval-count-employee-leave'))).data, '1');
    // The ones with pending documents are above all the empty ones.
    final counts = [
      for (final t in tester.widgetList<Text>(find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('approval-count-')))) int.parse(t.data!),
    ];
    final firstEmpty = counts.indexOf(0);
    expect(firstEmpty, greaterThan(0));
    expect(counts.skip(firstEmpty), everyElement(0));
    // A category with nothing pending opens too.
    await tester.tap(find.text('Budget'));
    await tester.pumpAndSettle();
    expect(find.text('Nothing pending in your layers'), findsOneWidget);
  });

  testWidgets('Multi Layer Approval: category counts, Private/Public, stages and Approve', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final db = ApprovalDb()..phoneStatus = 'Pending';
    final auth = AuthService(db, ApiClient())..user = AppUser(id: second, name: names[second]!, phone: '01700000000', role: 'HR', initials: 'MM');
    String? count(String id) => tester.widgetList<Text>(find.byKey(Key('approval-count-$id'))).firstOrNull?.data;

    await tester.pumpWidget(MaterialApp(home: MultiLayerApprovalScreen(auth: auth)));
    await tester.pumpAndSettle();
    expect(find.text('Multi Layer Approval'), findsOneWidget);
    expect(find.text('Private'), findsOneWidget);
    expect(find.text('Attendance Register Device'), findsOneWidget);
    expect(find.text('HR'), findsWidgets);
    expect([count('sales-order'), count('attendance-device'), count('rtm-outlet'), count('employee-leave')], ['1', '1', '1', '0']);
    // No card for a category this login does not approve in.
    expect(count('budget'), isNull);

    await tester.tap(find.byKey(const Key('approval-view')));
    await tester.pumpAndSettle();
    expect(find.text('Public'), findsOneWidget);
    expect(count('employee-leave'), '1');

    // Open the leave: the trail, and no buttons as it is not this login's turn.
    await tester.tap(find.text('Employee Leave'));
    await tester.pumpAndSettle();
    expect(find.text('Employee Leave Approval'), findsOneWidget);
    expect(find.text('Waiting for Sabbir Sharon'), findsOneWidget);
    await tester.tap(find.textContaining('Casual Leave').first);
    await tester.pumpAndSettle();
    expect(find.text('Stage 1: Line Manager'), findsOneWidget);
    expect(find.text('Stage 2: HR Head'), findsOneWidget);
    expect(find.text('It is waiting for Sabbir Sharon, not you.'), findsOneWidget);
    expect(find.byKey(const Key('approval-approve')), findsNothing);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();

    // The outlet: Approve approves; the category then shows 0.
    await tester.tap(find.text('Outlet Setup'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OUT-0001 — Mariner group'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('approval-approve')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('approval-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('OUT-0001 — Mariner group approved.'), findsOneWidget);
    expect(db.outletStatus, 'APPROVED');
    expect(find.text('OUT-0001 — Mariner group'), findsNothing);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Multi Layer Approval'), findsOneWidget);
    expect(count('rtm-outlet'), '0');
    expect(count('employee-leave'), '1');
  });
}

/// The same documents with no approval pipeline at all.
class _NoPipeline extends ApprovalDb {
  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async => sql.contains('FROM approval_pipelines p WHERE p.feature') || sql.contains('AS mine') ? [] : await super.query(sql, params);
}
