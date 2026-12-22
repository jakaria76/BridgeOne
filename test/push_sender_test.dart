import 'package:bridge_one/approvals/approval_api.dart';
import 'package:bridge_one/approvals/approval_engine.dart';
import 'package:bridge_one/approvals/approval_sources.dart';
import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/hr/notice_api.dart';
import 'package:bridge_one/notifications/push_sender.dart';
import 'package:flutter_test/flutter_test.dart';

/// The push tables and user_notifications, in memory, answering the sender's statements.
class PushDb extends Database {
  PushDb() : super(url: 'postgres://test');

  final phones = <Map<String, Object?>>[];
  final pushUsers = <String, Map<String, Object?>>{};
  final notifications = <Map<String, Object?>>[];
  final log = <String, String>{};

  void phone(String token, String user, {List<String> muted = const [], DateTime? since}) {
    phones.add({'token': token, 'userId': user, 'muted': muted});
    pushUsers.putIfAbsent(user, () => {'since': since ?? DateTime.utc(2026, 12, 22, 4), 'seeded': false});
  }

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> p = const {}]) async {
    final s = sql.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (s.startsWith('CREATE')) return [];
    if (s.startsWith('SELECT t.token')) {
      return [
        for (final ph in phones) {...ph, ...pushUsers[ph['userId']]!},
      ];
    }
    if (s.contains('FROM user_notifications')) {
      return [
        for (final n in notifications)
          if (n['userId'] == p['user'] && n['readAt'] == null && (n['createdAt'] as DateTime).isAfter(p['from'] as DateTime) && !log.containsKey('n:${n['id']}')) n,
      ];
    }
    if (s.startsWith('INSERT INTO app_push_log')) {
      if (log.containsKey(p['key'])) return [];
      log[p['key'] as String] = s.contains("'seeded'") ? 'seeded' : 'sending';
      return [
        {'key': p['key']},
      ];
    }
    if (s.startsWith('UPDATE app_push_users SET seeded')) {
      pushUsers[p['user']]!['seeded'] = true;
      return [];
    }
    if (s.startsWith('SELECT key FROM app_push_log')) {
      return [
        for (final k in p['keys'] as List)
          if (log.containsKey(k)) {'key': k},
      ];
    }
    if (s.startsWith('UPDATE app_push_log SET status')) {
      log[p['key'] as String] = p['status'] as String;
      return [];
    }
    if (s.startsWith('DELETE FROM app_push_log')) {
      log.remove(p['key']);
      return [];
    }
    if (s.startsWith('DELETE FROM app_device_tokens')) {
      phones.removeWhere((ph) => ph['token'] == p['token']);
      return [];
    }
    // ApprovalApi.approves() and the like: not part of these tests.
    throw DbException('unexpected: $s');
  }
}

ApprovalItem waiting(String source, String id, {int stageNo = 1, bool myTurn = true}) => ApprovalItem(
  source: approvalSources.firstWhere((s) => s.id == source),
  id: id,
  reference: 'REF-$id',
  createdAt: DateTime.utc(2026, 12, 22),
  amount: 50000,
  stage: WaitingStage(approverIds: const ['u1'], stageName: 'Manager', stageNo: stageNo, stages: 2),
  myTurn: myTurn,
);

Notice notice(String id) => Notice(id: id, title: 'Office closed', priority: 'Urgent', message: 'The office is closed on Friday.', current: true);

void main() {
  late PushDb db;
  late List<(String, PushMessage)> sent;
  late Map<String, Delivery> answer;
  var inbox = <String, List<ApprovalItem>>{};
  var notices = <String, List<Notice>>{};

  PushSender sender() => PushSender(
    db,
    deliver: (token, m) async {
      final d = answer[token] ?? Delivery.sent;
      if (d == Delivery.sent) sent.add((token, m));
      return d;
    },
    inbox: (u) async => inbox[u] ?? const [],
    notices: (u) async => notices[u] ?? const [],
  );

  setUp(() {
    db = PushDb();
    sent = [];
    answer = {};
    inbox = {};
    notices = {};
  });

  test('first run: what already waited is not news; a notification since the phone signed in is sent', () async {
    db.phone('phone-a', 'u1');
    db.notifications.addAll([
      {'id': 'old', 'userId': 'u1', 'kind': 'payslip', 'title': 'Payslip', 'body': 'November', 'createdAt': DateTime.utc(2026, 12, 22, 3), 'readAt': null},
      {'id': 'new', 'userId': 'u1', 'kind': 'leave', 'title': 'Casual leave approved', 'body': 'Your 2 day(s) are approved.', 'createdAt': DateTime.now().toUtc(), 'readAt': null},
      {'id': 'other', 'userId': 'u2', 'kind': 'leave', 'title': 'Not mine', 'body': '', 'createdAt': DateTime.now().toUtc(), 'readAt': null},
    ]);
    inbox['u1'] = [waiting('purchase-order', 'po1')];
    notices['u1'] = [notice('n1')];

    final run = await sender().run();
    expect(run.seeded, 2);
    expect(sent.map((s) => (s.$1, s.$2.title)), [('phone-a', 'Casual leave approved')]);
    expect(sent.single.$2.data, {'key': 'n:new', 'kind': 'leave', 'tab': 'approvals'});
    expect(db.log['n:new'], 'sent');
    expect(db.log['a:u1:purchase-order:po1:1'], 'seeded');

    // Nothing again on the next run.
    sent.clear();
    await sender().run();
    expect(sent, isEmpty);
  });

  test('a document that comes to the approver later is sent to that approver only, once per stage', () async {
    db.phone('phone-a', 'u1');
    db.phone('phone-b', 'u2');
    final s = sender();
    await s.run(); // seeds both

    inbox['u1'] = [
      waiting('purchase-order', 'po2'),
      waiting('employee-leave', 'lv1'), // its approvers get a leave notification already
      waiting('sales-order', 'so1', myTurn: false), // public, not this login's turn
    ];
    notices['u2'] = [notice('n2')];
    await s.run();
    expect([for (final (t, m) in sent) (t, m.title, m.body)], [
      ('phone-a', 'Purchase Order waiting for your approval', 'REF-po2 · ৳ 50,000.00\nStage 1 of 2: Manager'),
      ('phone-b', 'Urgent notice: Office closed', 'The office is closed on Friday.'),
    ]);
    expect(sent.first.$2.kind, 'approval');

    // The next stage comes to the same login: a new push; the same stage again: none.
    sent.clear();
    inbox['u1'] = [waiting('purchase-order', 'po2'), waiting('purchase-order', 'po2', stageNo: 2)];
    await s.run();
    expect(sent.map((x) => x.$2.key), ['a:u1:purchase-order:po2:2']);
  });

  test('a kind switched off on a phone does not go to that phone', () async {
    db.phone('phone-a', 'u1', muted: ['approval']);
    db.phone('phone-b', 'u1');
    final s = sender();
    await s.run();
    inbox['u1'] = [waiting('purchase-order', 'po3')];
    await s.run();
    expect(sent.map((x) => x.$1), ['phone-b']);
  });

  test('every phone muted: marked, not sent', () async {
    db.phone('phone-a', 'u1', muted: ['notice']);
    final s = sender();
    await s.run();
    notices['u1'] = [notice('n3')];
    await s.run();
    expect(sent, isEmpty);
    expect(db.log['notice:u1:n3'], 'muted');
  });

  test('a dead token is forgotten; a failed send is tried again on the next run', () async {
    db.phone('dead', 'u1');
    db.phone('flaky', 'u1');
    final s = sender();
    await s.run();
    answer = {'dead': Delivery.gone, 'flaky': Delivery.failed};
    inbox['u1'] = [waiting('purchase-order', 'po4')];

    final run = await s.run();
    expect(run.goneTokens, 1);
    expect(db.phones.map((p) => p['token']), ['flaky']);
    expect(db.log.containsKey('a:u1:purchase-order:po4:1'), isFalse);

    answer = {};
    await s.run();
    expect(sent.map((x) => (x.$1, x.$2.key)), [('flaky', 'a:u1:purchase-order:po4:1')]);
    expect(db.log['a:u1:purchase-order:po4:1'], 'sent');
  });
}
