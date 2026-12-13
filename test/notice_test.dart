import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/hr/notice_api.dart';
import 'package:bridge_one/hr/notice_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

/// 13 Dec 2026, 10:00 in Dhaka.
final now = DateTime.utc(2026, 12, 13, 4);

Map<String, dynamic> notice(String id, String title, String priority, DateTime from, DateTime? to, {String? office}) => {
      'id': id,
      'data': {'name': title, 'priority': priority, 'message': '$title.\nOffice will remain closed.'},
      'effectiveFrom': from,
      'effectiveTo': to,
      'office': office,
      'createdByName': 'HR Admin',
      'createdAt': from,
    };

/// The database answers with the rows the query asked for, newest first.
FakeDb noticeDb() => FakeDb((sql, params) {
      if (sql.contains('SELECT "officeId" FROM employees')) return [{'officeId': 'o1'}];
      if (sql.contains("r.tab = 'notice-board'")) {
        expect(params['today'], DateTime.utc(2026, 12, 13));
        expect(params['yearAgo'], DateTime.utc(2025, 12, 13));
        return [
          notice('n1', 'Victory Day Holiday', 'Normal', DateTime.utc(2026, 12, 10), DateTime.utc(2026, 12, 17)),
          notice('n2', 'Office timing change', 'Urgent', DateTime.utc(2026, 12, 1), null, office: 'HO-Sales and Marketing'),
          notice('n3', 'Winter uniform', 'Important', DateTime.utc(2026, 11, 20), DateTime.utc(2026, 12, 31)),
          notice('n4', 'Eid-ul-Adha Holiday', 'Normal', DateTime.utc(2026, 5, 20), DateTime.utc(2026, 6, 5)),
        ];
      }
      return const [];
    });

void main() {
  test('notices in force come first by priority; expired ones are earlier', () async {
    final board = await NoticeApi(noticeDb(), userId: 'u1', now: now).load();
    expect(board.current.map((n) => n.title), ['Office timing change', 'Winter uniform', 'Victory Day Holiday']);
    expect(board.earlier.map((n) => n.title), ['Eid-ul-Adha Holiday']);
    expect(board.current.first.office, 'HO-Sales and Marketing');
  });

  testWidgets('Notice Board: list by priority, a notice in full', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final auth = AuthService(noticeDb(), ApiClient())
      ..user = AppUser(id: 'u1', name: 'Md. Rubel', phone: '01700000000', role: 'USER', initials: 'MR')
      ..expiresAt = DateTime.now().add(const Duration(hours: 12));
    await tester.pumpWidget(MaterialApp(home: NoticeBoardScreen(auth: auth, now: now)));
    await tester.pumpAndSettle();
    expect(find.text('Notice Board'), findsOneWidget);
    expect(find.text('Dec 10'), findsOneWidget);
    expect(find.text('Urgent'), findsOneWidget);
    expect(find.text('EARLIER'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Office timing change')).dy, lessThan(tester.getTopLeft(find.text('Victory Day Holiday')).dy));

    await tester.tap(find.text('Victory Day Holiday'));
    await tester.pumpAndSettle();
    expect(find.text('Notice'), findsOneWidget);
    expect(find.text('All offices'), findsOneWidget);
    expect(find.text('17 Dec 2026'), findsOneWidget);
    expect(find.text('Victory Day Holiday.\nOffice will remain closed.'), findsOneWidget);
  });

  testWidgets('no notices', (tester) async {
    final auth = AuthService(FakeDb((sql, _) => sql.contains('SELECT "officeId"') ? [{'officeId': 'o1'}] : const []), ApiClient())
      ..user = AppUser(id: 'u1', name: 'Md. Rubel', phone: '01700000000', role: 'USER', initials: 'MR')
      ..expiresAt = DateTime.now().add(const Duration(hours: 12));
    await tester.pumpWidget(MaterialApp(home: NoticeBoardScreen(auth: auth, now: now)));
    await tester.pumpAndSettle();
    expect(find.text('No notices'), findsOneWidget);
  });
}
