import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../attendance/attendance_calendar_screen.dart';
import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/quotation_screen.dart' show QuotationHeader;
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'holiday_screen.dart';
import 'leave_api.dart';
import 'leave_screen.dart' show HrProblem, LeaveBalanceSheet;
import 'notice_screen.dart';
import 'payroll_dashboard_api.dart';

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
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Payroll Dashboard'),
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
      if (me != null)
        _Card(children: [
          Text(me.name, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: AppColors.ink)),
          const SizedBox(height: 2),
          Text('${me.today.day} ${_months[me.today.month - 1]}, ${_weekdays[me.today.weekday - 1]}', style: const TextStyle(color: AppColors.inkSoft)),
          const SizedBox(height: 12),
          _Facts(rows: [
            [('Today Working Period', me.workMin == null ? 'N/A' : _minutes(me.workMin!)), (me.shiftLabel, me.shiftValue)],
            [('Length of Service', serviceLength(me.joiningDate, me.today)), ('Joining Date', _day(me.joiningDate))],
            [('Confirmation Date', me.confirmationDate == null ? 'N/A' : _day(me.confirmationDate!)), ('Supervisor', me.supervisor ?? 'N/A')],
            [('Line Manager', me.lineManager ?? 'N/A')],
          ]),
        ]),
      const SizedBox(height: 14),
      _Menu(items: [
        (Icons.calendar_month_rounded, 'Attendance Calendar', () => AttendanceCalendarScreen.open(context, auth)),
        (Icons.event_available_rounded, 'Leave Balance', _leaveBalance),
        (Icons.campaign_rounded, 'Notice Board', () => NoticeBoardScreen.open(context, auth)),
        (Icons.policy_rounded, 'Holidays & Company Policy', () => HolidayPolicyScreen.open(context, auth)),
      ]),
    ];
  }

  List<Widget> _teamTab() {
    final t = _team;
    if (t == null) return [if (_teamError != null) HrProblem(text: _teamError!, onRetry: _loadTeam)];
    final a = t.attendance[_period]!;
    return [
      if (_teamError != null) HrProblem(text: _teamError!, onRetry: _loadTeam),
      _Card(children: [
        const _Title('Attendance'),
        Text('Total employee ${t.total}', style: const TextStyle(color: AppColors.inkSoft)),
        const SizedBox(height: 12),
        _Toggle(labels: t.attendance.keys.toList(), selected: t.attendance.keys.toList().indexOf(_period), onSelect: (i) => setState(() => _period = t.attendance.keys.elementAt(i)), small: true),
        const SizedBox(height: 10),
        Text('${_percent(a.present, a.total)} Present · ${_percent(a.late, a.total)} Late · ${_percent(a.absent, a.total)} Absent', style: const TextStyle(color: AppColors.inkSoft, fontSize: 13.5)),
        if (_period == 'Last 7 Days') const Text('Counted in days: each employee on each of the 7 days.', style: TextStyle(color: AppColors.inkMuted, fontSize: 12.5)),
        const SizedBox(height: 8),
        _Bar('Present', a.present, a.total, AppColors.success),
        _Bar('Late', a.late, a.total, const Color(0xFFF59E0B)),
        _Bar('Absent', a.absent, a.total, const Color(0xFFF87171)),
      ]),
      const SizedBox(height: 14),
      _Card(children: [
        const _Title('Leave & Movement'),
        for (final (i, d) in t.leaveMovement.indexed) ...[
          Divider(height: i == 0 ? 16 : 24, color: AppColors.line),
          Text(d.label, style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.ink)),
          const SizedBox(height: 4),
          _Dot(const Color(0xFFA78BFA), 'Leave ${d.leave} (${_percent(d.leave, t.total)})'),
          _Dot(const Color(0xFF38BDF8), 'Movement ${d.movement} (${_percent(d.movement, t.total)})'),
        ],
      ]),
      const SizedBox(height: 14),
      _Card(children: [
        const _Title('Employee Status'),
        Text('Total employee ${t.total} · ${t.today.year} calendar', style: const TextStyle(color: AppColors.inkSoft)),
        const SizedBox(height: 8),
        for (final (i, (type, n)) in t.statuses.indexed) _Bar(type, n, t.total, _palette[i % _palette.length]),
      ]),
      const SizedBox(height: 14),
      _Card(children: [
        const _Title('Department Details'),
        Text('${_months[t.today.month - 1]} ${t.today.year}', style: const TextStyle(color: AppColors.inkSoft)),
        for (final d in t.departments) ...[
          const Divider(height: 18, color: AppColors.line),
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(d.name, style: const TextStyle(fontSize: 15.5, color: AppColors.ink)),
                Text('${d.employees} employee${d.employees == 1 ? '' : 's'}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
              ]),
            ),
            Text(_amount(d.salary), style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
          ]),
        ],
        if (t.departments.isNotEmpty) ...[
          const Divider(height: 18, color: AppColors.line),
          Row(children: [
            const Expanded(child: Text('Total', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink))),
            Text(_amount(t.departments.fold(0.0, (s, d) => s + d.salary)), style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: AppColors.accentStrong)),
          ]),
        ],
      ]),
    ];
  }
}

const _palette = [Color(0xFF818CF8), Color(0xFF34D399), Color(0xFFFBBF24), Color(0xFFF472B6), Color(0xFF60A5FA), Color(0xFFA78BFA)];

/// Two or three choices side by side, the chosen one filled.
class _Toggle extends StatelessWidget {
  const _Toggle({required this.labels, required this.selected, required this.onSelect, this.small = false});
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelect;
  final bool small;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: small ? 0.6 : 0.8), borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.line)),
        child: Row(children: [
          for (final (i, l) in labels.indexed)
            Expanded(
              child: GestureDetector(
                onTap: () => onSelect(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  height: small ? 42 : 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    gradient: i == selected ? const LinearGradient(colors: [Color(0xFF3B5BDB), Color(0xFF6D4AE6)]) : null,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(l, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: small ? 14.5 : 16, fontWeight: i == selected ? FontWeight.w600 : FontWeight.w500, color: i == selected ? Colors.white : AppColors.inkSoft)),
                ),
              ),
            ),
        ]),
      );
}

class _Card extends StatelessWidget {
  const _Card({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.line),
          boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );
}

class _Title extends StatelessWidget {
  const _Title(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(text, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink));
}

/// Label-and-value cells, two to a row; a row of one spans the width.
class _Facts extends StatelessWidget {
  const _Facts({required this.rows});
  final List<List<(String, String)>> rows;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(color: AppColors.canvas, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          for (final (i, row) in rows.indexed) ...[
            if (i > 0) const Divider(height: 1, color: AppColors.line),
            IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final (j, (label, value)) in row.indexed) ...[
                  if (j > 0) const VerticalDivider(width: 1, color: AppColors.line),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
                        Text(value, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                      ]),
                    ),
                  ),
                ],
              ]),
            ),
          ],
        ]),
      );
}

class _Menu extends StatelessWidget {
  const _Menu({required this.items});
  final List<(IconData, String, VoidCallback)> items;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.94), borderRadius: BorderRadius.circular(18), border: Border.all(color: AppColors.line)),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: Column(children: [
            for (final (i, (icon, title, onTap)) in items.indexed) ...[
              if (i > 0) const Divider(height: 1, color: AppColors.line),
              InkWell(
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
                  child: Row(children: [
                    Icon(icon, color: AppColors.accent, size: 24),
                    const SizedBox(width: 16),
                    Expanded(child: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.ink))),
                    const Icon(Icons.chevron_right_rounded, color: AppColors.inkMuted),
                  ]),
                ),
              ),
            ],
          ]),
        ),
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
          SizedBox(width: 104, child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, color: AppColors.ink))),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(value: whole == 0 ? 0 : value / whole, minHeight: 10, color: color, backgroundColor: AppColors.line),
            ),
          ),
          SizedBox(width: 56, child: Text('$value', textAlign: TextAlign.end, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink))),
        ]),
      );
}

class _Dot extends StatelessWidget {
  const _Dot(this.color, this.text);
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 3),
        child: Row(children: [
          Container(width: 10, height: 10, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Text(text, style: const TextStyle(color: AppColors.inkSoft)),
        ]),
      );
}
