import 'package:flutter/material.dart';

import '../attendance/attendance_calendar_screen.dart';
import '../attendance/attendance_view.dart';
import '../auth/auth_service.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../widgets/logo_refresh.dart';
import 'daily_attendance_screen.dart';
import 'leave_screen.dart';
import 'movement_screen.dart';
import 'notice_screen.dart';
import 'visit_screen.dart';

/// One option of the HR & Payroll page.
class HrOption {
  const HrOption(this.title, this.icon, this.open);
  final String title;
  final IconData icon;
  final Future<void> Function(BuildContext context, AuthService auth) open;
}

/// The options, in order: each opens the page built for it.
final hrPayrollOptions = <HrOption>[
  HrOption('Remote Attendance', Icons.person_pin_circle_rounded, CheckInScreen.open),
  HrOption('Daily Attendance', Icons.fact_check_rounded, DailyAttendanceScreen.open),
  HrOption('Calendar', Icons.calendar_today_rounded, AttendanceCalendarScreen.open),
  HrOption('Leave', Icons.directions_run_rounded, LeaveApplicationScreen.open),
  HrOption('Movement', Icons.directions_car_rounded, MovementApplicationScreen.open),
  HrOption('Visit', Icons.post_add_rounded, VisitTrackerScreen.open),
  HrOption('Notice Board', Icons.notifications_active_rounded, NoticeBoardScreen.open),
];

/// Sidebar › HR › HR & Payroll: the attendance pages in one list.
class HrPayrollScreen extends StatelessWidget {
  const HrPayrollScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => HrPayrollScreen(auth: auth)));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: const Text(
          'Attendance',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w500, color: AppColors.ink),
        ),
        titleSpacing: 8,
        backgroundColor: Colors.white.withValues(alpha: 0.55),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        toolbarHeight: 72,
      ),
      body: SoftBackground(
        child: SafeArea(
          child: LogoRefresh(
            onRefresh: auth.refreshUser,
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              itemCount: hrPayrollOptions.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, i) {
                final o = hrPayrollOptions[i];
                return _OptionCard(option: o, onTap: () => o.open(context, auth));
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _OptionCard extends StatelessWidget {
  const _OptionCard({required this.option, required this.onTap});
  final HrOption option;
  final VoidCallback onTap;

  static const _indigo = Color(0xFF4F46E5);

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(14);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: const [BoxShadow(color: Color(0x1F1E1B4B), blurRadius: 10, offset: Offset(0, 4))],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Material(
          color: Colors.transparent,
          child: Ink(
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [Color(0xFFF7F8FE), Color(0xFFE2E8FA)]),
              border: Border.all(color: Colors.white.withValues(alpha: 0.9)),
            ),
            child: InkWell(
              onTap: onTap,
              child: Row(
                children: [
                  Container(width: 3, height: 64, color: _indigo),
                  const SizedBox(width: 14),
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF7C83F2), Color(0xFF4F46E5)]),
                      borderRadius: BorderRadius.circular(11),
                      boxShadow: const [BoxShadow(color: Color(0x334F46E5), blurRadius: 8, offset: Offset(0, 3))],
                    ),
                    child: Icon(option.icon, color: Colors.white, size: 22),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      option.title,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.ink),
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded, color: AppColors.inkSoft, size: 22),
                  const SizedBox(width: 12),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
