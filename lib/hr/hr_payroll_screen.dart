import 'package:flutter/material.dart';

import '../attendance/attendance_calendar_screen.dart';
import '../attendance/attendance_view.dart';
import '../auth/auth_service.dart';
import '../widgets/menu_list.dart';
import 'daily_attendance_screen.dart';
import 'leave_screen.dart';
import 'movement_screen.dart';
import 'notice_screen.dart';
import 'visit_screen.dart';

/// One option of the HR & Payroll page: its name, the app icon it shows and a line on what it does.
class HrOption {
  const HrOption(this.title, this.icon, this.fallback, this.caption, this.open);
  final String title;

  /// The app's icon for it, by title.
  final String icon;
  final IconData fallback;
  final String caption;
  final Future<void> Function(BuildContext context, AuthService auth) open;
}

/// The options, in order: each opens the page built for it.
final hrPayrollOptions = <HrOption>[
  HrOption('Remote Attendance', 'Remote Attendance', Icons.person_pin_circle_rounded, 'Day In and Day Out', CheckInScreen.open),
  HrOption('Daily Attendance', 'Daily Attendance', Icons.fact_check_rounded, "Your team's day", DailyAttendanceScreen.open),
  HrOption('Calendar', 'Attendance Calendar', Icons.calendar_today_rounded, 'Your month', AttendanceCalendarScreen.open),
  HrOption('Leave', 'Leave Application', Icons.directions_run_rounded, 'Apply and follow', LeaveApplicationScreen.open),
  HrOption('Movement', 'Movement Application', Icons.directions_car_rounded, 'Out of office', MovementApplicationScreen.open),
  HrOption('Visit', 'Visit Tracker', Icons.post_add_rounded, 'Visits in the field', VisitTrackerScreen.open),
  HrOption('Notice Board', 'Notice Board', Icons.notifications_active_rounded, 'Notices from HR', NoticeBoardScreen.open),
];

/// Sidebar › HR › HR & Payroll: the attendance pages in one card, as a list or a grid.
class HrPayrollScreen extends StatelessWidget {
  const HrPayrollScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => HrPayrollScreen(auth: auth)));

  @override
  Widget build(BuildContext context) => MenuPage(
        title: 'Attendance',
        onRefresh: auth.refreshUser,
        children: [
          MenuGroupCard(entries: [
            for (final o in hrPayrollOptions)
              MenuEntry(title: o.title, icon: o.icon, fallback: o.fallback, caption: o.caption, color: const Color(0xFF6366F1), onTap: () => o.open(context, auth)),
          ]),
        ],
      );
}
