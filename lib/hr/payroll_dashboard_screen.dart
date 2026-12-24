import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../attendance/attendance_calendar_screen.dart';
import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/theme.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'holiday_screen.dart';
import 'leave_api.dart';
import 'leave_screen.dart' show HrProblem, LeaveBalanceSheet;
import 'notice_screen.dart';
import 'payroll_dashboard_api.dart';
import 'hr_style.dart';
import '../widgets/dash_kit.dart';
import '../widgets/menu_list.dart';
import '../widgets/page_style.dart';

const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// "22-09-2025".
String _day(DateTime d) => '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';

/// "135,000.00": an amount without the taka sign.
String _amount(double v) => taka(v).replaceFirst('৳ ', '');

/// "1h 05m", or "45m".
String _minutes(int m) => m < 60 ? '${m}m' : '${m ~/ 60}h ${(m % 60).toString().padLeft(2, '0')}m';

String _percent(int part, int whole) {
  if (whole == 0) return '0%';
  final p = part * 100 / whole;
  return '${p == p.roundToDouble() ? p.toInt() : (p * 100).round() / 100}%';
}

/// HR › Payroll Dashboard: Me (the employee's day and service, and their HR pages) for
/// everyone, and Management (attendance, leave and movement, employee status and what each
/// department is paid) for HR.
class PayrollDashboardScreen extends StatefulWidget {
  const PayrollDashboardScreen({super.key, required this.auth, this.now});
  final AuthService auth;

  /// For tests: the moment taken as "now".
  final DateTime? now;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PayrollDashboardScreen(auth: auth)));

  @override
  State<PayrollDashboardScreen> createState() => _PayrollDashboardScreenState();
}

class _PayrollDashboardScreenState extends State<PayrollDashboardScreen> {
  late final _api = PayrollDashboardApi(widget.auth.db, userId: widget.auth.user!.id, now: widget.now);
  var _tab = 0;
  var _period = 'Today';
  bool _hr = false;
  bool _loadingMe = true, _loadingTeam = false;
  PayrollMe? _me;
  PayrollManagement? _team;
  String? _meError, _teamError;

  @override
  void initState() {
    super.initState();
    _loadMe();
  }

  Future<void> _loadMe() async {
    setState(() {
      _loadingMe = true;
      _meError = null;
    });
    try {
      final (me, hr) = (await _api.me(), await _api.isHr());
      if (mounted) {
        setState(() {
          _me = me;
          _hr = hr;
        });
      }
    } on PayrollDashboardException catch (e) {
      if (mounted) setState(() => _meError = e.message);
    } finally {
      if (mounted) setState(() => _loadingMe = false);
    }
  }

  Future<void> _loadTeam() async {
    setState(() {
      _loadingTeam = true;
      _teamError = null;
    });
    try {
      final team = await _api.management();
      if (mounted) setState(() => _team = team);
    } on PayrollDashboardException catch (e) {
      if (mounted) setState(() => _teamError = e.message);
    } finally {
      if (mounted) setState(() => _loadingTeam = false);
    }
  }

  void _select(int tab) {
    setState(() => _tab = tab);
    if (tab == 1 && _team == null && !_loadingTeam) _loadTeam();
  }

  Future<void> _leaveBalance() async {
    final api = LeaveApi(widget.auth.db, userId: widget.auth.user!.id, now: widget.now);
    try {
      final o = await api.overview();
      if (!mounted) return;
      await showModalBottomSheet<void>(context: context, isScrollControlled: true, builder: (_) => LeaveBalanceSheet(year: o.year, balances: o.balances, types: o.types));
    } on LeaveException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(e.message), backgroundColor: AppColors.danger));
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = _tab == 0 ? _loadingMe && _me == null : _loadingTeam && _team == null;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: HrCanvas(
          child: SafeArea(
            top: false,
            bottom: false,
            child: Column(children: [
              HrHeader(
                title: 'Payroll Dashboard',
                trailing: _tab == 0 ? ValueListenableBuilder<bool>(valueListenable: menuGrid, builder: (_, grid, _) => MenuViewToggle(grid: grid, onChanged: (g) => menuGrid.value = g)) : null,
              ),
              Expanded(
                child: busy
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _tab == 0 ? _loadMe : _loadTeam,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_hr) ...[
                              _Toggle(labels: const ['Me', 'Management'], selected: _tab, onSelect: _select),
                              const SizedBox(height: 14),
                            ],
                            if (_tab == 0) ..._meTab() else ..._teamTab(),
                          ],
                        ),
                      ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  List<Widget> _meTab() {
    final me = _me;
    final auth = widget.auth;
    return [
      if (_meError != null) HrProblem(text: _meError!, onRetry: _loadMe),
      if (_meError == null && me == null) const HrProblem(text: "This login isn't linked to an employee in the ERP. Ask HR to link it."),
      if (me != null) ...[
        _ProfileCard(name: me.name, date: '${me.today.day} ${_months[me.today.month - 1]}, ${_weekdays[me.today.weekday - 1]}', service: serviceLength(me.joiningDate, me.today)),
        DashGrid(children: [
          DashStat(label: 'Today Working Period', value: me.workMin == null ? 'N/A' : _minutes(me.workMin!), icon: Icons.timer_outlined, color: dashGreen),
          DashStat(label: me.shiftLabel, value: me.shiftValue, icon: Icons.schedule_rounded, color: dashBlue),
        ]),
        DashSection(
          title: 'Service',
          icon: Icons.badge_outlined,
          color: dashViolet,
          child: Column(children: [
            _Fact('Joining Date', _day(me.joiningDate)),
            _Fact('Confirmation Date', me.confirmationDate == null ? 'N/A' : _day(me.confirmationDate!)),
            _Fact('Supervisor', me.supervisor ?? 'N/A'),
            _Fact('Line Manager', me.lineManager ?? 'N/A', last: true),
          ]),
        ),
      ],
      ValueListenableBuilder<bool>(
        valueListenable: menuGrid,
        builder: (_, grid, _) => MenuGroupCard(grid: grid, entries: [
          MenuEntry(title: 'Attendance Calendar', fallback: Icons.calendar_month_rounded, gridTitle: 'Calendar', onTap: () => AttendanceCalendarScreen.open(context, auth)),
          MenuEntry(title: 'Leave Balance', fallback: Icons.event_available_rounded, onTap: _leaveBalance),
          MenuEntry(title: 'Notice Board', fallback: Icons.campaign_rounded, onTap: () => NoticeBoardScreen.open(context, auth)),
          MenuEntry(title: 'Holidays & Company Policy', icon: 'Holidays & Policy', fallback: Icons.policy_rounded, gridTitle: 'Holidays & Policy', onTap: () => HolidayPolicyScreen.open(context, auth)),
        ]),
      ),
    ];
  }

  List<Widget> _teamTab() {
    final t = _team;
    if (t == null) return [if (_teamError != null) HrProblem(text: _teamError!, onRetry: _loadTeam)];
    final a = t.attendance[_period]!;
    final payroll = t.departments.fold(0.0, (s, d) => s + d.salary);
    final topPay = t.departments.fold(0.0, (m, d) => d.salary > m ? d.salary : m);
    return [
      if (_teamError != null) HrProblem(text: _teamError!, onRetry: _loadTeam),
      DashSection(
        title: 'Attendance',
        subtitle: 'Total employee ${t.total}',
        icon: Icons.how_to_reg_outlined,
        color: dashGreen,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _Toggle(labels: t.attendance.keys.toList(), selected: t.attendance.keys.toList().indexOf(_period), onSelect: (i) => setState(() => _period = t.attendance.keys.elementAt(i)), small: true),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: _Count('Present', a.present, dashGreen)),
            const SizedBox(width: 8),
            Expanded(child: _Count('Late', a.late, dashAmber)),
            const SizedBox(width: 8),
            Expanded(child: _Count('Absent', a.absent, dashRed)),
          ]),
          const SizedBox(height: 12),
          DashStackBar(parts: [(a.present.toDouble(), dashGreen), (a.late.toDouble(), dashAmber), (a.absent.toDouble(), dashRed)]),
          const SizedBox(height: 8),
          Text('${_percent(a.present, a.total)} Present · ${_percent(a.late, a.total)} Late · ${_percent(a.absent, a.total)} Absent', style: const TextStyle(color: dashMuted, fontSize: 13)),
          if (_period == 'Last 7 Days') const Text('Counted in days: each employee on each of the 7 days.', style: TextStyle(color: AppColors.inkMuted, fontSize: 12.5)),
        ]),
      ),
      DashSection(
        title: 'Leave & Movement',
        icon: Icons.beach_access_outlined,
        color: dashViolet,
        child: Column(children: [
          for (final (i, d) in t.leaveMovement.indexed)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(border: i == 0 ? null : const Border(top: BorderSide(color: pageLine))),
              child: Row(children: [
                SizedBox(width: 92, child: Text(d.label, style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.ink))),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    DashDot(const Color(0xFFA78BFA), 'Leave ${d.leave} (${_percent(d.leave, t.total)})'),
                    const SizedBox(height: 4),
                    DashDot(const Color(0xFF38BDF8), 'Movement ${d.movement} (${_percent(d.movement, t.total)})'),
                  ]),
                ),
              ]),
            ),
        ]),
      ),
      DashSection(
        title: 'Employee Status',
        subtitle: 'Total employee ${t.total} · ${t.today.year} calendar',
        icon: Icons.groups_2_outlined,
        color: dashBlue,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          DashStackBar(parts: [for (final (i, (_, n)) in t.statuses.indexed) (n.toDouble(), _palette[i % _palette.length])]),
          const SizedBox(height: 4),
          for (final (i, (type, n)) in t.statuses.indexed) _Bar(type, n, t.total, _palette[i % _palette.length]),
        ]),
      ),
      DashSection(
        title: 'Department Details',
        subtitle: '${_months[t.today.month - 1]} ${t.today.year}',
        icon: Icons.apartment_rounded,
        color: dashTeal,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (t.departments.isEmpty) const DashEmpty('No department to show'),
          for (final (i, d) in t.departments.indexed)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 12),
              child: Column(children: [
                Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(d.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                      Text('${d.employees} employee${d.employees == 1 ? '' : 's'}', style: const TextStyle(fontSize: 12.5, color: dashMuted)),
                    ]),
                  ),
                  Text(_amount(d.salary), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink)),
                ]),
                const SizedBox(height: 6),
                DashBar(share: topPay > 0 ? d.salary / topPay : 0, color: dashTeal, height: 6),
              ]),
            ),
          if (t.departments.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 14),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(color: const Color(0xFFF4F6FB), borderRadius: BorderRadius.circular(12)),
              child: Row(children: [
                const Expanded(child: Text('Total', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink))),
                Text(_amount(payroll), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: dashNavy)),
              ]),
            ),
        ]),
      ),
    ];
  }
}

const _palette = [Color(0xFF818CF8), Color(0xFF34D399), Color(0xFFFBBF24), Color(0xFFF472B6), Color(0xFF60A5FA), Color(0xFFA78BFA)];

/// The employee at the top: initials, name, today and length of service.
class _ProfileCard extends StatelessWidget {
  const _ProfileCard({required this.name, required this.date, required this.service});
  final String name, date, service;

  @override
  Widget build(BuildContext context) {
    final initials = [for (final w in name.replaceAll(RegExp(r'[^A-Za-z ]'), ' ').split(' ').where((w) => w.length > 1)) w[0]].take(2).join().toUpperCase();
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [dashNavy, Color(0xFF1E3A8A)]),
        boxShadow: const [BoxShadow(color: Color(0x330F2A5F), blurRadius: 18, offset: Offset(0, 8))],
      ),
      child: Row(children: [
        Container(
          width: 54,
          height: 54,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.14), shape: BoxShape.circle, border: Border.all(color: Colors.white.withValues(alpha: 0.3))),
          child: Text(initials.isEmpty ? '?' : initials, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: Colors.white)),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Colors.white)),
            const SizedBox(height: 2),
            Text(date, style: const TextStyle(fontSize: 13, color: Color(0xFFC7D2FE))),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
              child: Text('Service: $service', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white)),
            ),
          ]),
        ),
      ]),
    );
  }
}

/// A label and its value on one line, a fine line under it.
class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value, {this.last = false});
  final String label, value;
  final bool last;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: pageLine))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 4, child: Text(label, style: const TextStyle(fontSize: 13.5, color: dashMuted))),
          const SizedBox(width: 10),
          Expanded(flex: 6, child: Text(value, textAlign: TextAlign.end, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink))),
        ]),
      );
}

/// A count in its colour over its name.
class _Count extends StatelessWidget {
  const _Count(this.label, this.value, this.color);
  final String label;
  final int value;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(14)),
        child: Column(children: [
          FittedBox(child: Text('$value', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: color))),
          Text(label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: dashMuted)),
        ]),
      );
}

/// Two or three choices side by side, the chosen one filled.
class _Toggle extends StatelessWidget {
  const _Toggle({required this.labels, required this.selected, required this.onSelect, this.small = false});
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelect;
  final bool small;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(color: small ? const Color(0xFFF4F6FB) : Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: pageLine)),
        child: Row(children: [
          for (final (i, l) in labels.indexed)
            Expanded(
              child: GestureDetector(
                onTap: () => onSelect(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  height: small ? 40 : 46,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: i == selected ? dashNavy : null,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Text(l, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: small ? 13.5 : 15.5, fontWeight: i == selected ? FontWeight.w700 : FontWeight.w500, color: i == selected ? Colors.white : dashMuted)),
                ),
              ),
            ),
        ]),
      );
}

/// A label, a bar for its share of [whole], and the count.
class _Bar extends StatelessWidget {
  const _Bar(this.label, this.value, this.whole, this.color);
  final String label;
  final int value, whole;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          SizedBox(width: 104, child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, color: AppColors.ink))),
          Expanded(child: DashBar(share: whole == 0 ? 0 : value / whole, color: color)),
          SizedBox(width: 48, child: Text('$value', textAlign: TextAlign.end, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink))),
        ]),
      );
}
