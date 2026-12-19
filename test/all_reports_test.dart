import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/screens/all_reports_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

void main() {
  testWidgets('All Reports leads to the sales and the inventory reports', (tester) async {
    final auth = AuthService(FakeDb(), ApiClient())..user = AppUser(id: 'u1', name: 'A', phone: '01', role: 'USER', initials: 'A');
    await tester.pumpWidget(MaterialApp(home: AllReportsScreen(auth: auth)));
    await tester.tap(find.text('Sales'));
    await tester.pumpAndSettle();
    expect(find.text('Sales Report'), findsOneWidget);
    expect(find.text('Search 24 sales reports'), findsOneWidget);
    expect(find.text('Sales Target Report'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inventory'));
    await tester.pumpAndSettle();
    expect(find.text('Batch Wise Stock Report'), findsOneWidget);
    expect(find.text('Item Issue Report'), findsOneWidget);
  });
}
