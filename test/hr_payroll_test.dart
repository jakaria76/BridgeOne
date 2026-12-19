import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/hr/hr_payroll_screen.dart';
import 'package:bridge_one/hr/notice_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

void main() {
  testWidgets('HR & Payroll lists the attendance pages and opens them', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final auth = AuthService(FakeDb(), ApiClient())
      ..user = AppUser(id: 'u1', name: 'Md. Rubel', phone: '01700000000', role: 'USER', initials: 'MR');
    await tester.pumpWidget(MaterialApp(home: HrPayrollScreen(auth: auth)));

    expect(find.text('Attendance'), findsOneWidget);
    for (final t in ['Remote Attendance', 'Calendar', 'Leave', 'Movement', 'Visit', 'Notice Board']) {
      expect(find.text(t), findsOneWidget);
    }
    await tester.tap(find.text('Notice Board'));
    await tester.pumpAndSettle();
    expect(find.byType(NoticeBoardScreen), findsOneWidget);
  });
}
