import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/hr/daily_attendance_api.dart';
import 'package:bridge_one/hr/daily_attendance_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

/// 13 Dec 2026 (Sunday), 10:00 in Dhaka.
final now = DateTime.utc(2026, 12, 13, 4);

/// A Dhaka wall-clock time as UTC.
DateTime dhaka(int month, int day, int hour, int minute) => DateTime.utc(2026, month, day, hour, minute).subtract(const Duration(hours: 6));

DateTime d(int month, int day) => DateTime.utc(2026, month, day);

Map<String, dynamic> calendar(String id, String name, String code, String start, String end, String grace, String last) => {
      'id': id,
      'officeId': null,
      'data': {'name': name, 'shortCode': code, 'startTime': start, 'endTime': end, 'graceTime': grace, 'lastStartTime': last},
    };

/// Employee e1 (30243) of office o1:
///  7 Dec FF-G, in 07:50 (HR approved a change to Absent)
///  8 Dec Night, in 22:05, out 05:58 the next morning
///  9 Dec FF-G, no punch, on approved leave
/// 10 Dec FF-G, in 08:29 by the device, out 22:44 by the app
/// 11 Dec OFF
/// 12 Dec FF-G, no punch, a change to Present waiting
/// 13 Dec FF-G (today), no punch yet
class AttendanceDb extends FakeDb {
  AttendanceDb({this.active = true}) : super();
  final bool active;
  final writes = <(String, Map<String, Object?>)>[];
  final adjustments = <Map<String, dynamic>>[
    {'id': 'a1', 'date': d(12, 7), 'originalStatus': 'Present', 'requestedStatus': 'Absent', 'inTime': null, 'outTime': null, 'remarks': 'Left early', 'status': 'Approved', 'createdAt': d(12, 8), 'decidedByName': 'HR Admin'},
    {'id': 'a2', 'date': d(12, 12), 'originalStatus': 'Absent', 'requestedStatus': 'Present', 'inTime': '09:00 AM', 'outTime': null, 'remarks': 'Market visit', 'status': 'Pending', 'createdAt': d(12, 12), 'decidedByName': null},
  ];

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    queries.add(sql);
    if (sql.contains('FROM employees e JOIN offices o')) {
      return [
        {'id': 'e1', 'employeeCode': '30243', 'name': 'Md. Rubel', 'officeId': 'o1', 'isActive': active, 'joiningDate': DateTime.utc(2025, 1, 1), 'terminationDate': null, 'businessUnitId': 'bu1'},
      ];
    }
    if (sql.contains("tab = 'calendar-setup'")) {
      return [calendar('c1', 'Field Forces- G', 'FF-G', '07:45', '18:00', '08:05', '23:00'), calendar('c2', 'Night', 'NT', '22:00', '06:00', '22:10', '23:30')];
    }
    if (sql.contains('FROM employee_calendar_days')) {
      return [
        for (final (day, code) in [(7, 'FF-G'), (8, 'NT'), (9, 'FF-G'), (10, 'FF-G'), (11, 'OFF'), (12, 'FF-G'), (13, 'FF-G'), (14, 'FF-G')])
          if (!d(12, day).isBefore(params['from'] as DateTime) && !d(12, day).isAfter(params['to'] as DateTime)) {'date': d(12, day), 'code': code, 'calendarId': null},
      ];
    }
    if (sql.contains('FROM attendance_punches')) {
      return [
        {'punchTime': dhaka(12, 7, 7, 50), 'device': 'Head Office'},
        {'punchTime': dhaka(12, 8, 22, 5), 'device': 'Head Office'},
        {'punchTime': dhaka(12, 9, 5, 58), 'device': 'Head Office'},
        {'punchTime': dhaka(12, 10, 8, 29), 'device': 'Head Office'},
      ];
    }
    if (sql.contains('FROM rtm_visits')) {
      return [
        {'visitedAt': dhaka(12, 10, 22, 44), 'latitude': 24.85, 'longitude': 89.37},
      ];
    }
    if (sql.contains('FROM attendance_adjustments WHERE "employeeId" = @id AND date BETWEEN')) {
      return [
        for (final a in adjustments)
          if (!(a['date'] as DateTime).isBefore(params['from'] as DateTime) && !(a['date'] as DateTime).isAfter(params['to'] as DateTime)) a,
      ];
    }
    if (sql.contains('FROM leave_applications')) {
      return [
        {'fromDate': d(12, 9), 'toDate': d(12, 9)},
      ];
    }
    if (sql.contains("status = 'Pending' LIMIT 1")) {
      return [
        for (final a in adjustments)
          if (a['status'] == 'Pending' && a['date'] == params['date']) {'id': a['id']},
      ];
    }
    if (sql.contains('DELETE FROM attendance_adjustments')) {
      writes.add((sql, params));
      return params['id'] == 'a2' ? [{'id': 'a2'}] : const [];
    }
    if (sql.contains('INSERT') || sql.contains('UPDATE') || sql.contains('DELETE')) writes.add((sql, params));
    return const [];
  }
}

DailyAttendanceApi api(AttendanceDb db) => DailyAttendanceApi(db, userId: 'u1', userName: 'Md. Rubel', now: now);

void main() {
  test('days are rated against their calendars, newest first', () async {
    final data = await api(AttendanceDb()).load();
    expect(data.linked, isTrue);
    expect(data.from, d(11, 13));
    expect(data.to, d(12, 13));
    String show(AttendanceDayRow r) => '${r.date.day} ${r.status} ${r.inTime ?? '-'} ${r.outTime ?? '-'}';
    expect(data.rows.map(show), [
      '13 Pending - -',
      '12 Absent - -',
      '11 Offday - -',
      '10 Late 08:29 AM 10:44 PM',
      '9 Leave - -',
      '8 Present 10:05 PM 05:58 AM',
      '7 Absent 07:50 AM -',
    ]);
    final tenth = data.rows[3];
    expect(tenth.calendar, 'Field Forces- G (FF-G)');
    expect(tenth.inPunch!.device, 'Head Office');
    expect(tenth.outPunch!.fromApp, isTrue);
    expect(tenth.inLocked && tenth.outLocked, isTrue);
    expect(data.rows[2].calendar, 'Weekly Off');
    expect(data.rows[1].pending!.requestedStatus, 'Present');
    expect(data.rows[6].approved!.decidedBy, 'HR Admin');
    expect(data.rows.every((r) => r.canEdit), isTrue);
  });

  test('the status filter and the range checks', () async {
    final late = await api(AttendanceDb()).load(status: 'Late');
    expect(late.rows.single.date, d(12, 10));
    await expectLater(api(AttendanceDb()).load(from: d(12, 10), to: d(12, 1)), throwsA(isA<DailyAttendanceException>()));
    await expectLater(api(AttendanceDb()).load(from: d(6, 1), to: d(12, 1)), throwsA(isA<DailyAttendanceException>().having((e) => e.message, 'message', contains('93'))));
  });

  test('times are written as the ERP writes them', () {
    expect(DailyAttendanceApi.to12h('09:05'), '09:05 AM');
    expect(DailyAttendanceApi.to12h('00:10'), '12:10 AM');
    expect(DailyAttendanceApi.to12h('13:30'), '01:30 PM');
    expect(DailyAttendanceApi.to12h('9:05 pm'), '09:05 PM');
    expect(DailyAttendanceApi.to12h(' '), isNull);
    expect(() => DailyAttendanceApi.to12h('25:00'), throwsA(isA<DailyAttendanceException>()));
  });

  test('asking for a change: a new request, with the current status as the original', () async {
    final db = AttendanceDb();
    await api(db).requestChange(date: d(12, 10), requestedStatus: 'Present', remarks: '  Traffic jam  ');
    final insert = db.writes.singleWhere((w) => w.$1.contains('INSERT INTO attendance_adjustments'));
    expect(insert.$2['original'], 'Late');
    expect(insert.$2['requested'], 'Present');
    expect(insert.$2['remarks'], 'Traffic jam');
    expect(insert.$2['in'], isNull);
    expect(db.queries.any((q) => q.contains('pg_advisory_xact_lock')), isTrue);
  });

  test('a pending request for the day is replaced and its approval starts over', () async {
    final db = AttendanceDb();
    await api(db).requestChange(date: d(12, 12), requestedStatus: 'Late', remarks: 'Came at 9', inTime: '09:10');
    expect(db.writes.any((w) => w.$1.contains('DELETE FROM document_approvals') && w.$2['id'] == 'a2'), isTrue);
    final update = db.writes.singleWhere((w) => w.$1.contains('UPDATE attendance_adjustments'));
    expect(update.$2['in'], '09:10 AM');
    expect(update.$2['original'], 'Absent');
    expect(db.writes.any((w) => w.$1.contains('INSERT')), isFalse);
  });

  test('the ERP rules for a change', () async {
    Future<void> fails(Future<void> Function(DailyAttendanceApi a) fn, String message, {AttendanceDb? db}) =>
        expectLater(fn(api(db ?? AttendanceDb())), throwsA(isA<DailyAttendanceException>().having((e) => e.message, 'message', contains(message))));
    await fails((a) => a.requestChange(date: d(12, 14), requestedStatus: 'Present', remarks: 'x'), 'today or an earlier day');
    await fails((a) => a.requestChange(date: d(10, 1), requestedStatus: 'Present', remarks: 'x'), 'last 60 days');
    await fails((a) => a.requestChange(date: d(12, 10), requestedStatus: 'Early Out', remarks: 'x'), 'Choose the status');
    await fails((a) => a.requestChange(date: d(12, 10), requestedStatus: 'Present', remarks: ' '), 'reason');
    await fails((a) => a.requestChange(date: d(12, 10), requestedStatus: 'Late', remarks: 'x'), 'already Late');
    await fails((a) => a.requestChange(date: d(12, 10), requestedStatus: 'Present', remarks: 'x', inTime: '08:00'), 'recorded by a punch');
    await fails((a) => a.requestChange(date: d(12, 10), requestedStatus: 'Present', remarks: 'x'), 'inactive', db: AttendanceDb(active: false));
  });

  test('withdrawing a pending request', () async {
    final db = AttendanceDb();
    await api(db).withdraw('a2');
    expect(db.writes.any((w) => w.$1.contains('DELETE FROM document_approvals') && w.$2['id'] == 'a2'), isTrue);
    await expectLater(api(AttendanceDb()).withdraw('a1'), throwsA(isA<DailyAttendanceException>()));
  });

  testWidgets('the list, the filter and Edit Attendance', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final db = AttendanceDb();
    final auth = AuthService(db, ApiClient())..user = AppUser(id: 'u1', name: 'Md. Rubel', phone: '01700000000', role: 'STAFF', initials: 'MR');
    await tester.pumpWidget(MaterialApp(home: DailyAttendanceScreen(auth: auth, now: now, place: (_, _) async => 'Sherpur Road, Bogura')));
    await tester.pumpAndSettle();

    expect(find.text('Daily Attendance'), findsOneWidget);
    expect(find.text('30243 · Dec 13, 2026 Sun'), findsOneWidget);
    expect(find.text('Field Forces- G (FF-G)'), findsWidgets);
    await tester.scrollUntilVisible(find.text('8:29 AM'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('10:44 PM'), findsOneWidget);
    expect(find.text('Sherpur Road, Bogura'), findsOneWidget);
    expect(find.text('Head Office (device)'), findsOneWidget);

    // Filter: Late only.
    await tester.tap(find.byTooltip('Filter'));
    await tester.pumpAndSettle();
    expect(find.text('From Date'), findsOneWidget);
    expect(find.text('Nov 13, 2026'), findsOneWidget);
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Late').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(find.text('30243 · Dec 10, 2026 Thu'), findsOneWidget);
    expect(find.text('30243 · Dec 13, 2026 Sun'), findsNothing);

    // Edit Attendance: Present, with a reason.
    await tester.tap(find.text('Edit Attendance'));
    await tester.pumpAndSettle();
    expect(find.text('Md. Rubel · Dec 10, 2026 Thu'), findsOneWidget);
    expect(find.text('8:29 AM (punched)'), findsOneWidget);
    final save = find.widgetWithText(FilledButton, 'Save');
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await tester.tap(find.text('Select status'));
    await tester.pumpAndSettle();
    expect(find.text('Current status'), findsOneWidget);
    await tester.tap(find.text('Present'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Traffic jam');
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(db.writes.any((w) => w.$1.contains('INSERT INTO attendance_adjustments') && w.$2['requested'] == 'Present'), isTrue);
    expect(find.text('Your request was sent for approval.'), findsOneWidget);
    expect(find.text('Daily Attendance'), findsOneWidget);
  });
}
