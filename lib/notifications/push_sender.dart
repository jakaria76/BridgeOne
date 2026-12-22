import 'dart:developer' show log;

import '../approvals/approval_api.dart';
import '../core/database.dart';
import '../core/money.dart';
import '../hr/notice_api.dart';
import 'notification_tabs.dart';
import 'push_store.dart';

/// One push for one login.
class PushMessage {
  const PushMessage({required this.key, required this.userId, required this.kind, required this.tab, required this.title, required this.body});

  /// Unique per login and event (app_push_log): the same push never goes twice.
  final String key;
  final String userId;

  /// A kind of Settings › Notifications (approval, leave, … notice, general): a phone that
  /// switched it off does not get it.
  final String kind;

  /// The Notifications tab it opens (approvals, stock, system).
  final String tab;
  final String title;
  final String body;

  Map<String, String> get data => {'key': key, 'kind': kind, 'tab': tab};
}

/// What a phone made of a push.
enum Delivery {
  sent,

  /// The token is no longer valid (app removed, data cleared): forget it.
  gone,

  /// Not now (network, Firebase): try again on the next run.
  failed,
}

/// What one run did, for the log.
class PushRun {
  int users = 0, sent = 0, seeded = 0, skipped = 0, failed = 0, goneTokens = 0;

  @override
  String toString() => 'users $users, sent $sent, seeded $seeded, skipped $skipped, failed $failed, removed tokens $goneTokens';
}

/// The push sender (runs on a server, see bin/push_sender.dart): for every login with the app
/// on a phone, what is new for that login alone:
///
/// - its own notifications (user_notifications: leave, movement, attendance, payslip,
///   calendar, general), as the ERP and the app write them;
/// - documents that have come to it for approval: exactly the Private list of its Approvals
///   page ([ApprovalApi.list]), so only the approver whose turn it is gets one; leave and
///   movement are left out here, as their approvers already get a notification of their own;
/// - Notice Board notices in force for its office ([NoticeApi]).
///
/// Nothing from before the login first had push on a phone is sent, nor a kind the phone
/// switched off in Settings › Notifications.
class PushSender {
  PushSender(this.db, {required this.deliver, Future<List<ApprovalItem>> Function(String userId)? inbox, Future<List<Notice>> Function(String userId)? notices})
    : _inbox = inbox ?? ((u) => ApprovalApi(db, userId: u, userName: '').list(ApprovalView.private)),
      _notices = notices ?? ((u) async => (await NoticeApi(db, userId: u).load()).current),
      store = PushStore(db);

  final Database db;
  final PushStore store;

  /// Sends [message] to the phone with [token].
  final Future<Delivery> Function(String token, PushMessage message) deliver;
  final Future<List<ApprovalItem>> Function(String userId) _inbox;
  final Future<List<Notice>> Function(String userId) _notices;

  /// Approval sources whose approvers get a user_notifications row already.
  static const notifiedSources = {'employee-leave', 'employee-movement'};

  /// At most this many pushes per login and run (the rest go on the next runs).
  static const perUser = 10;

  /// user_notifications older than this are not pushed (a sender that was down for a while).
  static const maxAge = Duration(days: 1);

  /// Whether a login approves anything, checked again after [_approverCheck].
  final _approver = <String, (bool, DateTime)>{};
  static const _approverCheck = Duration(minutes: 15);

  Future<PushRun> run() async {
    final out = PushRun();
    await store.ensureTables();
    final rows = await db.query('''
      SELECT t.token, t."userId"::text AS "userId", t.muted, p.since, p.seeded
        FROM app_device_tokens t JOIN app_push_users p ON p."userId" = t."userId" JOIN users u ON u.id = t."userId"
       WHERE u."isActive"
       ORDER BY t."userId", t."updatedAt" DESC''');
    final byUser = <String, List<Map<String, dynamic>>>{};
    for (final r in rows) {
      (byUser[r['userId'] as String] ??= []).add(r);
    }
    for (final MapEntry(key: userId, value: phones) in byUser.entries) {
      out.users++;
      try {
        await _forUser(userId, phones, out);
      } catch (e) {
        // One login's trouble does not stop the others.
        log('push: $userId: $e');
        out.failed++;
      }
    }
    return out;
  }

  Future<void> _forUser(String userId, List<Map<String, dynamic>> phones, PushRun out) async {
    final since = phones.first['since'] as DateTime;
    final seeded = phones.first['seeded'] == true;
    final messages = <PushMessage>[];

    // Its own notifications.
    final oldest = DateTime.now().toUtc().subtract(maxAge);
    for (final n in await db.query(
      '''SELECT id::text AS id, kind, title, body FROM user_notifications
          WHERE "userId" = @user::uuid AND "readAt" IS NULL AND "createdAt" > @from
            AND NOT EXISTS (SELECT 1 FROM app_push_log l WHERE l.key = 'n:' || user_notifications.id::text)
          ORDER BY "createdAt" LIMIT $perUser''',
      {'user': userId, 'from': since.isAfter(oldest) ? since : oldest},
    )) {
      final kind = n['kind'] as String;
      messages.add(PushMessage(key: 'n:${n['id']}', userId: userId, kind: kind, tab: tabOfKind(kind), title: n['title'] as String, body: (n['body'] as String?) ?? ''));
    }

    // Documents that have come to it, and notices for its office.
    final waiting = <PushMessage>[
      if (await _approves(userId))
        for (final a in await _inbox(userId))
          if (a.myTurn && !notifiedSources.contains(a.source.id)) _approval(userId, a),
      for (final n in await _notices(userId)) _notice(userId, n),
    ];
    if (!seeded) {
      // First run for this login: what already waited is not news.
      for (final m in waiting) {
        await db.query('INSERT INTO app_push_log (key, "userId", status) VALUES (@key, @user::uuid, \'seeded\') ON CONFLICT DO NOTHING', {'key': m.key, 'user': userId});
        out.seeded++;
      }
      await db.query('UPDATE app_push_users SET seeded = true WHERE "userId" = @user::uuid', {'user': userId});
    } else if (waiting.isNotEmpty) {
      final done = {
        for (final r in await db.query('SELECT key FROM app_push_log WHERE key = ANY(@keys::text[])', {
          'keys': [for (final m in waiting) m.key],
        }))
          r['key'] as String,
      };
      messages.addAll(waiting.where((m) => !done.contains(m.key)));
    }

    for (final m in messages.take(perUser)) {
      await _send(m, phones, out);
    }
  }

  Future<bool> _approves(String userId) async {
    final known = _approver[userId];
    if (known != null && DateTime.now().difference(known.$2) < _approverCheck) return known.$1;
    var approves = true;
    try {
      approves = await ApprovalApi(db, userId: userId, userName: '').approves();
    } catch (_) {
      // Unknown: look at the inbox anyway.
    }
    _approver[userId] = (approves, DateTime.now());
    return approves;
  }

  static PushMessage _approval(String userId, ApprovalItem a) {
    final amount = a.amount == null || a.amount == 0 ? '' : ' · ${taka(a.amount!)}';
    final stage = a.stage.stageName == null ? '' : '\nStage ${a.stage.stageNo} of ${a.stage.stages}: ${a.stage.stageName}';
    return PushMessage(
      key: 'a:$userId:${a.source.id}:${a.id}:${a.stage.stageNo ?? 0}',
      userId: userId,
      kind: 'approval',
      tab: tabOfSource(a.source.id),
      title: '${a.source.label} waiting for your approval',
      body: '${a.reference}$amount$stage',
    );
  }

  static PushMessage _notice(String userId, Notice n) {
    final text = n.message.length > 300 ? '${n.message.substring(0, 300)}…' : n.message;
    return PushMessage(key: 'notice:$userId:${n.id}', userId: userId, kind: 'notice', tab: 'system', title: n.priority == 'Normal' ? 'Notice: ${n.title}' : '${n.priority} notice: ${n.title}', body: text);
  }

  /// Claims [m] (so a second sender running at the same time skips it), then sends it to every
  /// phone of the login that has not switched its kind off.
  Future<void> _send(PushMessage m, List<Map<String, dynamic>> phones, PushRun out) async {
    final claimed = await db.query('INSERT INTO app_push_log (key, "userId", status) VALUES (@key, @user::uuid, \'sending\') ON CONFLICT DO NOTHING RETURNING key', {'key': m.key, 'user': m.userId});
    if (claimed.isEmpty) return;
    final wanted = [
      for (final p in phones)
        if (!((p['muted'] as List?) ?? const []).contains(m.kind)) p['token'] as String,
    ];
    var sent = 0, failed = 0;
    for (final token in wanted) {
      switch (await deliver(token, m)) {
        case Delivery.sent:
          sent++;
        case Delivery.gone:
          await store.removeToken(token);
          out.goneTokens++;
        case Delivery.failed:
          failed++;
      }
    }
    if (sent == 0 && failed > 0) {
      // Nothing reached a phone: let the next run try again.
      await db.query('DELETE FROM app_push_log WHERE key = @key', {'key': m.key});
      out.failed++;
      return;
    }
    final status = sent > 0 ? 'sent' : (wanted.isEmpty ? 'muted' : 'no_device');
    await db.query('UPDATE app_push_log SET status = @status, "sentAt" = now() WHERE key = @key', {'key': m.key, 'status': status});
    if (sent > 0) {
      out.sent++;
    } else {
      out.skipped++;
    }
  }
}
