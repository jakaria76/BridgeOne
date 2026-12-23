import 'package:bridge_one/approvals/approval_api.dart';
import 'package:bridge_one/approvals/approval_engine.dart';
import 'package:bridge_one/approvals/approval_sources.dart';
import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/hr/pending_approval_api.dart';
import 'package:bridge_one/hr/pending_approval_screen.dart';
import 'package:bridge_one/screens/erp_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

ApprovalItem item(String source, String id) => ApprovalItem(
      source: approvalSources.firstWhere((s) => s.id == source),
      id: id,
      reference: id,
      createdAt: DateTime.utc(2026, 11, 24),
      stage: const WaitingStage(),
      waitingNames: const ['Md. Usuf Ali', 'Md. Alauddin'],
    );

/// Leave has one application; every other tab is empty.
class FakePending extends PendingApprovalApi {
  FakePending() : super(FakeDb(), userId: 'u1', userName: 'HR');
  final asked = <int>[];

  @override
  Future<List<PendingCard>> load(int tab) async {
    asked.add(tab);
    if (tab != 1) return const [];
    return [
      PendingCard(
        item: item('employee-leave', 'l1'),
        title: 'DSM-Barishal-Md. Jamil Hossain',
        code: '30582',
        role: 'DSM · Sales and Marketing',
        facts: [('Leave Type', 'Sick'), ('From', pendingDate(DateTime.utc(2026, 11, 15))), ('To', pendingDate(DateTime.utc(2026, 11, 15))), ('Applied', pendingDate(DateTime.utc(2026, 11, 24))), ('Waiting On', 'Md. Usuf Ali // Md. Alauddin')],
      ),
    ];
  }
}

void main() {
  test('the tabs, the dates and the menu page', () {
    expect([for (final (t, _) in pendingTabs) t], ['Attendance Register', 'Leave', 'Movement', 'Attendance', 'Overtime', 'Salary Sheet']);
    for (final (_, sources) in pendingTabs) {
      for (final s in sources) {
        expect(approvalSources.any((a) => a.id == s), isTrue, reason: s);
      }
    }
    expect(pendingDate(DateTime.utc(2026, 7, 2)), 'Jul 02, 2026');
    expect(erpHr.pages.firstWhere((p) => p.title == 'Pending Approval').access, ['/hrm/governance/pending-approval']);
  });

  testWidgets('a tab loads when opened; an empty one says nothing is pending', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final api = FakePending();
    final auth = AuthService(FakeDb(), ApiClient())
      ..user = AppUser(id: 'u1', name: 'HR', phone: '01700000000', role: 'USER', initials: 'HR')
      ..expiresAt = DateTime.now().add(const Duration(hours: 12));
    await tester.pumpWidget(MaterialApp(home: PendingApprovalScreen(auth: auth, api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Pending Approval'), findsOneWidget);
    expect(find.text('Nothing pending'), findsOneWidget);
    expect(find.text('Requests of this type waiting for approval appear here.'), findsOneWidget);

    await tester.ensureVisible(find.text('Leave'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leave'));
    await tester.pumpAndSettle();
    expect(api.asked, [0, 1], reason: 'only the tabs opened are read');
    expect(find.text('DSM-Barishal-Md. Jamil Hossain'), findsOneWidget);
    expect(find.text('DSM · Sales and Marketing'), findsOneWidget);
    expect(find.text('Nov 15, 2026'), findsNWidgets(2));
    expect(find.text('Md. Usuf Ali // Md. Alauddin'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
