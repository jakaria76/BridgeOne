import 'package:bridge_one/attendance/attendance_month.dart';
import 'package:flutter_test/flutter_test.dart';

/// A Dhaka clock time on 10 Dec 2026, as the moment stored in the database.
DateTime at(String hhmm) => DateTime.utc(2026, 12, 10, int.parse(hhmm.substring(0, 2)), int.parse(hhmm.substring(3))).subtract(const Duration(hours: 6));

DayEvents events({String? checkIn, String? checkOut, bool outOfArea = false}) => DayEvents()
  ..checkIn = checkIn == null ? null : at(checkIn)
  ..checkOut = checkOut == null ? null : at(checkOut)
  ..lastActivity = checkOut == null ? (checkIn == null ? null : at(checkIn)) : at(checkOut)
  ..outOfArea = outOfArea;

final day = DateTime.utc(2026, 12, 10);
final nextDay = DateTime.utc(2026, 12, 11);

const config = {
  'inTime': '09:00',
  'outTime': '18:00',
  'lateGraceMin': 10,
  'earlyLeaveGraceMin': 0,
  'halfDayAfter': '11:00',
  'absentAfter': '13:00',
  'minWorkHours': 8.0,
  'firstVisitWithinMin': null,
  'autoCheckOut': 'OFF',
};

AttendanceDay judge({Map<String, dynamic>? c = config, DayEvents? e, OffReason? off, bool movement = false, DateTime? today, String nowTime = '20:00', ManualEntry? manual}) => judgeDay(
      date: day,
      today: today ?? nextDay,
      nowTime: nowTime,
      config: c,
      workStartTime: '09:00',
      off: off,
      movement: movement,
      events: e ?? DayEvents(),
      manual: manual,
    );

void main() {
  test('on time, inside the grace, is Present', () {
    final d = judge(e: events(checkIn: '09:08', checkOut: '18:05'));
    expect(d.status, DayStatus.present);
    expect(d.checkIn, '09:08');
    expect(d.lateMin, isNull);
    expect(d.workMin, 8 * 60 + 57);
    expect(d.flags, isEmpty);
  });

  test('after the grace is Late, counted from In Time', () {
    final d = judge(e: events(checkIn: '09:25', checkOut: '18:00'));
    expect(d.status, DayStatus.late);
    expect(d.lateMin, 25);
  });

  test('after Half Day After is a Half day; after Absent After is Absent', () {
    expect(judge(e: events(checkIn: '11:30', checkOut: '18:00')).status, DayStatus.halfDay);
    expect(judge(e: events(checkIn: '13:30', checkOut: '18:00')).status, DayStatus.absent);
  });

  test('without a config, the RTM work start time decides Late', () {
    expect(judge(c: null, e: events(checkIn: '09:00')).status, DayStatus.present);
    final late = judge(c: null, e: events(checkIn: '09:01'));
    expect(late.status, DayStatus.late);
    expect(late.lateMin, 1);
  });

  test('no check-in: Absent once the day is over, Not in yet before the cut-off today', () {
    expect(judge().status, DayStatus.absent);
    expect(judge(today: day, nowTime: '12:00').status, DayStatus.notInYet);
    expect(judge(today: day, nowTime: '13:30').status, DayStatus.absent);
  });

  test('off day, leave and movement without a check-in', () {
    expect(judge(off: OffReason.offDay).status, DayStatus.offDay);
    expect(judge(off: OffReason.holiday).status, DayStatus.holiday);
    expect(judge(off: OffReason.leave).status, DayStatus.leave);
    expect(judge(movement: true).status, DayStatus.movement);
  });

  test('working on an off day still counts, with a mark', () {
    final d = judge(off: OffReason.offDay, e: events(checkIn: '09:00', checkOut: '18:00'));
    expect(d.status, DayStatus.present);
    expect(d.flags, contains('Worked on off day'));
  });

  test('marks: out of area, no check-out, early leave, short hours', () {
    expect(judge(e: events(checkIn: '09:00', outOfArea: true)).flags, containsAll(['Out of area', 'No check-out']));
    expect(judge(e: events(checkIn: '09:00', checkOut: '16:00')).flags, containsAll(['Early leave', 'Short hours']));
  });

  test('auto check-out at Out Time once the day is over', () {
    final d = judge(c: {...config, 'autoCheckOut': 'OUT_TIME'}, e: events(checkIn: '09:00'));
    expect(d.checkOut, '18:00');
    expect(d.flags, contains('Auto check-out'));
    expect(d.workMin, 9 * 60);
  });

  test('an approved manual entry fills a day the phone missed', () {
    final d = judge(manual: ManualEntry(status: 'APPROVED', checkIn: '09:05', checkOut: '18:00'));
    expect(d.status, DayStatus.present);
    expect(d.checkIn, '09:05');
    expect(d.flags, contains('Manual entry'));
    expect(judge(manual: ManualEntry(status: 'PENDING', checkIn: '09:05')).status, DayStatus.absent);
  });

  test('Dhaka day and time of a stored moment', () {
    // 20:30 UTC on 9 Dec is 02:30 on 10 Dec in Dhaka.
    final late = DateTime.utc(2026, 12, 9, 20, 30);
    expect(dhakaToday(late), DateTime.utc(2026, 12, 10));
    expect(dhakaTime(late), '02:30');
  });
}
