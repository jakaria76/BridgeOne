import 'package:flutter/foundation.dart';

import '../approvals/approval_api.dart';
import '../core/app_settings.dart';
import '../core/database.dart';
import '../hr/notice_api.dart';
import 'notification_tabs.dart';

/// The approval source a stored "… to approve" notification is about (the ERP and the app write
/// these to approvers), or null for any other notification.
String? approvalSourceOf(AppNotification n) {
  if (!n.stored) return null;
  final t = n.title.toLowerCase();
  if (!t.contains('to approve')) return null;
  if (t.contains('leave')) return 'employee-leave';
  if (t.contains('movement')) return 'employee-movement';
  if (t.contains('phone') || t.contains('device')) return 'attendance-device';
  if (t.contains('location')) return 'attendance-location';
  if (t.contains('attendance') || t.contains('correction')) return 'employee-attendance';
  return null;
}

/// The document [n] asks this login to decide, among [waiting] (its Multi Layer Approval inbox):
/// the inbox line itself, or for a stored "… to approve" notification the waiting document of the
/// same kind for the same employee (code in the body as "Name (code):"), nearest in time. Null when
/// it is no longer waiting.
ApprovalItem? approvalFor(AppNotification n, List<ApprovalItem> waiting) {
  if (n.approval != null) return n.approval;
  final source = approvalSourceOf(n);
  if (source == null) return null;
  final same = waiting.where((a) => a.source.id == source).toList();
  final code = RegExp(r'\(([^()]+)\):').firstMatch(n.body ?? '')?.group(1)?.trim();
  final mine = code == null ? same : same.where((a) => a.reference.startsWith('$code ')).toList();
  final pool = mine.isNotEmpty ? mine : (same.length == 1 && code == null ? same : const <ApprovalItem>[]);
  if (pool.isEmpty) return null;
  int gap(ApprovalItem a) => a.createdAt.difference(n.at).inSeconds.abs();
  return pool.reduce((a, b) => gap(a) <= gap(b) ? a : b);
}

/// One line on the Notifications page.
class AppNotification {
  const AppNotification({required this.id, required this.tab, required this.kind, required this.title, this.body, required this.at, this.read = true, this.approval, this.notice});
  final String id;

  /// approvals, stock or system.
  final String tab;

  /// leave, movement, attendance, payslip, calendar, general, approval, notice.
  final String kind;
  final String title;
  final String? body;
  final DateTime at;
  final bool read;

  /// A document waiting for this login's decision.
  final ApprovalItem? approval;
  final Notice? notice;

  bool get stored => approval == null && notice == null;
}

class NotificationFeed {
  const NotificationFeed({required this.items, required this.unread});
  final List<AppNotification> items;
  final int unread;
}

/// Notifications, ported from the ERP's Employee Self Service myNotifications: the login's own
/// notifications (user_notifications: leave, movement, attendance, payslip, calendar, general),
/// the documents waiting for its decision (Multilayer Approval inbox), and the Notice Board
/// notices in force for its office. Tabs: Approvals (decisions and approval outcomes), Stock
/// (stock documents waiting for it: adjustments, transfers, requisitions, conversions) and
/// System (calendar, payslip, general and notices).
class NotificationApi {
  NotificationApi(this.db, {required this.userId, required this.userName});
  final Database db;
  final String userId;
  final String userName;

  static const limit = 100;

  /// Bumped when the unread count may have changed (read here, a push came): the bell's badge
  /// counts again.
  static final changed = ValueNotifier<int>(0);

  /// The kinds switched off in Settings › Notifications are left out everywhere here.
  Set<String> get _muted => AppSettings.instance.muted;
  String get _shown => _muted.isEmpty ? '' : 'AND NOT (kind = ANY(@muted::text[]))';
  Map<String, Object?> get _params => {'u': userId, if (_muted.isNotEmpty) 'muted': _muted.toList()};

  /// How many of the login's notifications are unread.
  Future<int> unread() async {
    try {
      final r = await db.one('SELECT count(*)::int AS n FROM user_notifications WHERE "userId" = @u::uuid AND "readAt" IS NULL $_shown', _params);
      return r?['n'] as int? ?? 0;
    } on DbException {
      return 0;
    }
  }

  Future<NotificationFeed> load() async {
    final rows = await db.query(
      'SELECT id::text AS id, kind, title, body, "readAt", "createdAt" FROM user_notifications WHERE "userId" = @u::uuid $_shown ORDER BY "createdAt" DESC LIMIT $limit',
      _params,
    );
    final unread = await this.unread();
    final items = <AppNotification>[
      for (final r in rows)
        AppNotification(
          id: r['id'] as String,
          tab: tabOfKind(r['kind'] as String),
          kind: r['kind'] as String,
          title: r['title'] as String,
          body: r['body'] as String?,
          at: (r['createdAt'] as DateTime).toLocal(),
          read: r['readAt'] != null,
        ),
    ];
    // Documents waiting for this login's decision; the page still works when the inbox cannot be read.
    try {
      final waiting = _muted.contains('approval') ? const <ApprovalItem>[] : await ApprovalApi(db, userId: userId, userName: userName).list(ApprovalView.private);
      for (final a in waiting) {
        items.add(AppNotification(
          id: 'approval:${a.source.id}:${a.id}',
          tab: tabOfSource(a.source.id),
          kind: 'approval',
          title: '${a.source.label} waiting for your approval',
          body: [a.reference, ?a.stageText].join(' · '),
          at: a.createdAt.toLocal(),
          read: false,
          approval: a,
        ));
      }
    } catch (_) {}
    try {
      final board = await NoticeApi(db, userId: userId).load();
      for (final n in _muted.contains('notice') ? const <Notice>[] : board.current) {
        items.add(AppNotification(
          id: 'notice:${n.id}',
          tab: 'system',
          kind: 'notice',
          title: n.priority == 'Normal' ? n.title : '${n.priority}: ${n.title}',
          body: n.message,
          at: n.publishedOn ?? DateTime.now(),
          notice: n,
        ));
      }
    } on NoticeException {
      // No notices.
    }
    items.sort((a, b) => b.at.compareTo(a.at));
    return NotificationFeed(items: items, unread: unread);
  }

  /// Marks one notification (or, without [id], all of them) read. Only the login's own rows.
  Future<void> markRead([String? id]) async {
    await db.query(
      'UPDATE user_notifications SET "readAt" = now() WHERE "userId" = @u::uuid AND "readAt" IS NULL ${id == null ? _shown : 'AND id = @id::uuid'}',
      id == null ? _params : {'u': userId, 'id': id},
    );
    changed.value++;
  }
}
