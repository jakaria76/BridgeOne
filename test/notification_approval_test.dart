import 'package:bridge_one/approvals/approval_api.dart';
import 'package:bridge_one/approvals/approval_engine.dart';
import 'package:bridge_one/approvals/approval_sources.dart';
import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/notifications/notification_api.dart';
import 'package:bridge_one/notifications/notification_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'approval_test.dart' show ApprovalDb, second, names;

/// The approval inbox of approval_test, plus Md. Manik Miah's stored "Phone registration to
/// approve" notification for Md. Abdul Momin's phone (code 50067).
class _InboxDb extends ApprovalDb {
  bool read = false;

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    if (sql.contains('count(*)::int AS n FROM user_notifications')) {
      return [
        {'n': read ? 0 : 1},
      ];
    }
    if (sql.contains('FROM user_notifications')) {
      return [
        {'id': 'n1', 'kind': 'attendance', 'title': 'Phone registration to approve', 'body': 'Md. Abdul Momin (50067): Pixel 8. Approve it in the Bridge One app (HR › Location & Device).', 'readAt': read ? DateTime(2026) : null, 'createdAt': DateTime(2026, 12, 12)},
      ];
    }
    if (sql.contains('UPDATE user_notifications')) {
      read = true;
      return const [];
    }
    // No notices: the Notice Board finds no office for this login.
    if (sql.contains('notices') || sql.contains('SELECT "officeId" FROM employees')) return const [];
    return super.query(sql, params);
  }
}

ApprovalSource source(String id) => approvalSources.firstWhere((s) => s.id == id);

ApprovalItem item(String source_, String id, String reference, DateTime at) =>
    ApprovalItem(source: source(source_), id: id, reference: reference, createdAt: at, stage: const WaitingStage());

AppNotification stored(String title, String body, DateTime at) => AppNotification(id: 'x', tab: 'approvals', kind: 'attendance', title: title, body: body, at: at, read: false);

void main() {
  test('a stored "… to approve" notification finds its waiting document', () {
    final at = DateTime(2026, 12, 12, 10);
    final waiting = [
      item('attendance-device', 'ph1', '50067 — Md. Abdul Momin · Pixel 8', at),
      item('attendance-device', 'ph2', '30243 — SR One · Galaxy', at),
      item('employee-leave', 'lv1', '50067 — Md. Abdul Momin · Casual Leave', at),
      item('employee-leave', 'lv2', '50067 — Md. Abdul Momin · Sick Leave', at.add(const Duration(days: 3))),
    ];
    expect(approvalSourceOf(stored('Phone registration to approve', '', at)), 'attendance-device');
    expect(approvalSourceOf(stored('Attendance location to approve', '', at)), 'attendance-location');
    expect(approvalSourceOf(stored('Leave application to approve: Casual Leave (stage 2)', '', at)), 'employee-leave');
    expect(approvalSourceOf(stored('Movement application to approve: Official', '', at)), 'employee-movement');
    expect(approvalSourceOf(stored('Attendance correction to approve', '', at)), 'employee-attendance');
    expect(approvalSourceOf(stored('Casual Leave approved', '', at)), isNull);

    // The same employee's document of that kind.
    expect(approvalFor(stored('Phone registration to approve', 'SR One (30243): Galaxy.', at), waiting)?.id, 'ph2');
    expect(approvalFor(stored('Phone registration to approve', 'Md. Abdul Momin (50067): Pixel 8.', at), waiting)?.id, 'ph1');
    // Two leaves of one employee: the one nearest the notification.
    expect(approvalFor(stored('Leave application to approve: Sick Leave', 'Md. Abdul Momin (50067): Sick Leave, 1 day(s).', at.add(const Duration(days: 3))), waiting)?.id, 'lv2');
    // Decided already, or someone else's: nothing to open.
    expect(approvalFor(stored('Phone registration to approve', 'Nobody (99999): X.', at), waiting), isNull);
    expect(approvalFor(stored('Attendance location to approve', 'Md. Abdul Momin (50067): Home.', at), waiting), isNull);
  });

  testWidgets('one tap on an approval notification opens the document, and Approve decides it', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final db = _InboxDb()..phoneStatus = 'Pending';
    final auth = AuthService(db, ApiClient())..user = AppUser(id: second, name: names[second]!, phone: '01700000000', role: 'HR', initials: 'MM');
    await tester.pumpWidget(MaterialApp(home: NotificationScreen(auth: auth)));
    await tester.pumpAndSettle();
    expect(find.text('Phone registration to approve'), findsOneWidget);
    expect(find.text('Outlet Setup waiting for your approval'), findsOneWidget);

    // The stored notification: straight to Md. Abdul Momin's phone, with Approve.
    await tester.tap(find.text('Phone registration to approve'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('approval-approve')), findsOneWidget);
    expect(find.textContaining('Pixel 8'), findsWidgets);
    expect(db.read, isTrue);
    await tester.tap(find.byKey(const Key('approval-approve')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('approval-confirm')));
    await tester.pumpAndSettle();
    expect(db.phoneStatus, 'Approved');
    // Back on Notifications, with what happened; the phone is no longer waiting.
    expect(find.text('Notifications'), findsOneWidget);
    expect(find.textContaining('approved'), findsWidgets);
    expect(find.text('Attendance Register Device waiting for your approval'), findsNothing);

    // An inbox line: one tap to the outlet, Approve.
    await tester.tap(find.text('Outlet Setup waiting for your approval'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('approval-approve')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('approval-confirm')));
    await tester.pumpAndSettle();
    expect(db.outletStatus, 'APPROVED');
    expect(find.text('OUT-0001 — Mariner group approved.'), findsOneWidget);
  });

  testWidgets('a tapped push opens its approval as soon as the page loads', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final db = _InboxDb();
    final auth = AuthService(db, ApiClient())..user = AppUser(id: second, name: names[second]!, phone: '01700000000', role: 'HR', initials: 'MM');
    await tester.pumpWidget(MaterialApp(home: NotificationScreen(auth: auth, openKey: 'a:$second:rtm-outlet:out1:1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('approval-approve')), findsOneWidget);
    expect(find.textContaining('OUT-0001'), findsWidgets);
  });
}
