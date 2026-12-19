import 'package:flutter/material.dart';

import '../auth/auth_service.dart';
import '../core/place.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import 'daily_attendance_api.dart';
import 'leave_screen.dart' show HrEmpty, HrProblem;
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// "Nov 12, 2026 Thu".
String attendanceDate(DateTime d) => '${_months[d.month - 1]} ${d.day}, ${d.year} ${_weekdays[d.weekday - 1]}';

/// "Nov 12, 2026".
String _shortDate(DateTime d) => '${_months[d.month - 1]} ${d.day}, ${d.year}';

/// "08:29 AM" → "8:29 AM".
String _time(String? t) => t == null ? '--:--' : (t.startsWith('0') ? t.substring(1) : t);

Color attendanceStatusColor(String status) => switch (status) {
      'Present' => AppColors.success,
      'Late' => AppColors.warning,
      'Absent' => AppColors.danger,
      'Leave' => AppColors.violet,
      'Holiday' => AppColors.teal,
      'Offday' => AppColors.inkMuted,
      _ => AppColors.accent,
    };

/// Turns a position into an address; the phone's geocoder by default, a fake in tests.
typedef PlaceLookup = Future<String?> Function(double lat, double lng);

const _cardRadius = BorderRadius.all(Radius.circular(18));

BoxDecoration _glass() => BoxDecoration(
      borderRadius: _cardRadius,
      gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFF9FAFE), Color(0xFFE9EEFA)]),
      border: Border.all(color: Colors.white.withValues(alpha: 0.9)),
      boxShadow: const [BoxShadow(color: Color(0x1A1E1B4B), blurRadius: 10, offset: Offset(0, 4))],
    );

class _Pill extends StatelessWidget {
  const _Pill(this.text, this.color);
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
        child: Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: color)),
      );
}

class _Header extends StatelessWidget {
  const _Header({required this.title, this.action});
  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
        color: Colors.white.withValues(alpha: 0.5),
        padding: const EdgeInsets.all(8),
        child: Row(children: [
          IconButton(tooltip: 'Back', onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink)),
          const SizedBox(width: 12),
          Expanded(child: Text(title, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w500, color: AppColors.ink))),
          ?action,
        ]),
      );
}

/// The filter of the Daily Attendance list.
class AttendanceFilter {
  const AttendanceFilter({required this.from, required this.to, this.status = 'All'});
  final DateTime from;
  final DateTime to;
  final String status;
}

/// HR › Daily Attendance: the employee's days with the calendar, where they checked in and out,
/// the in / out times and the status the ERP gives them, and "Edit Attendance" to ask HR for a change.
class DailyAttendanceScreen extends StatefulWidget {
  const DailyAttendanceScreen({super.key, required this.auth, this.now, this.place});
  final AuthService auth;
  final DateTime? now;
  final PlaceLookup? place;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => DailyAttendanceScreen(auth: auth)));

  @override
  State<DailyAttendanceScreen> createState() => _DailyAttendanceScreenState();
}

class _DailyAttendanceScreenState extends State<DailyAttendanceScreen> {
  late final _api = DailyAttendanceApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name, now: widget.now);
  late AttendanceFilter _filter = _defaultFilter();
  DailyAttendance? _data;
  String? _error;
  bool _loading = true;
  final _places = <String, Future<String?>>{};

  AttendanceFilter _defaultFilter() => AttendanceFilter(from: _api.today.subtract(const Duration(days: 30)), to: _api.today);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _error = null;
      _loading = true;
    });
    try {
      final data = await _api.load(from: _filter.from, to: _filter.to, status: _filter.status);
      if (mounted) setState(() => _data = data);
    } on DailyAttendanceException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<String?> _placeOf(Punch p) => _places.putIfAbsent('${p.latitude},${p.longitude}', () => (widget.place ?? placeOf)(p.latitude!, p.longitude!));

  Future<void> _openFilter() async {
    final picked = await showModalBottomSheet<AttendanceFilter>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => AttendanceFilterSheet(filter: _filter, initial: _defaultFilter(), today: _api.today),
    );
    if (picked == null || !mounted) return;
    setState(() => _filter = picked);
    await _load();
  }

  Future<void> _edit(AttendanceDayRow row) async {
    final data = _data!;
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => EditAttendanceScreen(api: _api, row: row, employeeName: data.employeeName ?? widget.auth.user!.name)));
    if (changed == true && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final filtered = _filter.status != 'All' || _filter.from != _defaultFilter().from || _filter.to != _defaultFilter().to;
    return Scaffold(
      body: SoftBackground(
        child: SafeArea(
          bottom: false,
          child: Column(children: [
            _Header(
              title: 'Daily Attendance',
              action: IconButton(
                tooltip: 'Filter',
                onPressed: _openFilter,
                icon: Badge(isLabelVisible: filtered, smallSize: 8, child: const Icon(Icons.filter_list_rounded, color: AppColors.ink)),
              ),
            ),
            if (_loading && data != null) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: data == null && _error == null
                  ? const Center(child: LogoLoader())
                  : LogoRefresh(
                      onRefresh: _load,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(16, 14, 16, 32 + MediaQuery.paddingOf(context).bottom),
                        children: [
                          if (_error != null) HrProblem(text: _error!, onRetry: _load),
                          if (data != null && !data.linked)
                            const HrProblem(text: "This login isn't linked to an employee in the ERP. Ask HR to link your login to your employee record.")
                          else if (data != null) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                              child: Text(
                                '${_shortDate(data.from)} – ${_shortDate(data.to)}${_filter.status == 'All' ? '' : ' · ${_filter.status}'} · ${data.rows.length} day${data.rows.length == 1 ? '' : 's'}',
                                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: AppColors.inkMuted),
                              ),
                            ),
                            if (data.rows.isEmpty)
                              const HrEmpty(icon: Icons.event_available_rounded, title: 'No attendance', text: 'There is no attendance for these days. Change the filter to see other days.')
                            else
                              for (final row in data.rows)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: AttendanceDayCard(
                                    row: row,
                                    name: data.employeeName ?? '',
                                    code: data.employeeCode ?? '',
                                    placeOf: _placeOf,
                                    onEdit: row.canEdit ? () => _edit(row) : null,
                                  ),
                                ),
                          ],
                        ],
                      ),
                    ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// One day: who and when, the calendar, where they checked in and out, and In / Out / Actual.
class AttendanceDayCard extends StatelessWidget {
  const AttendanceDayCard({super.key, required this.row, required this.name, required this.code, required this.placeOf, this.onEdit});
  final AttendanceDayRow row;
  final String name;
  final String code;
  final Future<String?> Function(Punch p) placeOf;
  final VoidCallback? onEdit;

  Widget _location(String label, Punch? p) {
    Widget value(String text, {bool muted = false}) => Text(text, style: TextStyle(fontSize: 14, height: 1.35, color: muted ? AppColors.inkMuted : AppColors.inkSoft));
    final Widget place;
    if (p == null) {
      place = value('—', muted: true);
    } else if (!p.fromApp) {
      place = value('${p.device} (device)');
    } else if (p.latitude == null || p.longitude == null) {
      place = value('Checked in from the app', muted: true);
    } else {
      final coords = '${p.latitude!.toStringAsFixed(5)}, ${p.longitude!.toStringAsFixed(5)}';
      place = FutureBuilder<String?>(
        future: placeOf(p),
        builder: (_, s) => value(s.connectionState == ConnectionState.done ? (s.data ?? coords) : coords, muted: s.connectionState != ConnectionState.done),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(label == 'In Location' ? Icons.login_rounded : Icons.logout_rounded, size: 18, color: AppColors.accent),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.inkMuted)),
            const SizedBox(height: 2),
            place,
          ]),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final color = attendanceStatusColor(row.status);
    final pending = row.pending;
    Widget cell(String label, String value, {Color? tint}) => Expanded(
          child: Column(children: [
            Text(label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.inkMuted)),
            const SizedBox(height: 4),
            Text(value, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: tint ?? AppColors.ink)),
          ]),
        );
    return Container(
      decoration: _glass(),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
              const SizedBox(height: 2),
              Text('$code · ${attendanceDate(row.date)}', style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted)),
            ]),
          ),
          _Pill(row.status, color),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          const Icon(Icons.calendar_month_rounded, size: 18, color: AppColors.accent),
          const SizedBox(width: 8),
          const Text('Calendar  ', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.inkMuted)),
          Expanded(child: Text(row.calendar, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.inkSoft))),
        ]),
        _location('In Location', row.inPunch),
        _location('Out Location', row.outPunch),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
          child: Row(children: [
            cell('In', _time(row.inTime)),
            Container(width: 1, height: 32, color: AppColors.line),
            cell('Out', _time(row.outTime)),
            Container(width: 1, height: 32, color: AppColors.line),
            cell('Actual', row.status, tint: color),
          ]),
        ),
        if (row.remarks != null && row.remarks!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(row.remarks!, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
          ),
        if (pending != null)
          Container(
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(color: AppColors.warning.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              const Icon(Icons.hourglass_top_rounded, size: 16, color: AppColors.warning),
              const SizedBox(width: 8),
              Expanded(child: Text('Change to ${pending.requestedStatus} requested · waiting for approval', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.warning))),
            ]),
          ),
        if (onEdit != null)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: onEdit,
              icon: const Icon(Icons.edit_calendar_rounded, size: 18),
              label: const Text('Edit Attendance', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
          )
        else
          const SizedBox(height: 8),
      ]),
    );
  }
}

/// Filter: From Date, To Date, Status; Reset and View.
class AttendanceFilterSheet extends StatefulWidget {
  const AttendanceFilterSheet({super.key, required this.filter, required this.initial, required this.today});
  final AttendanceFilter filter;
  final AttendanceFilter initial;
  final DateTime today;

  @override
  State<AttendanceFilterSheet> createState() => _AttendanceFilterSheetState();
}

class _AttendanceFilterSheetState extends State<AttendanceFilterSheet> {
  late DateTime _from = widget.filter.from;
  late DateTime _to = widget.filter.to;
  late String _status = widget.filter.status;

  String? get _problem {
    if (_from.isAfter(_to)) return 'The From Date must be on or before the To Date.';
    if (_to.difference(_from).inDays + 1 > maxRangeDays) return 'Choose at most $maxRangeDays days at a time.';
    return null;
  }

  Future<void> _pick(bool from) async {
    final current = from ? _from : _to;
    final picked = await showDatePicker(
      context: context,
      initialDate: current.isAfter(widget.today) ? widget.today : current,
      firstDate: DateTime.utc(2020),
      lastDate: widget.today,
    );
    if (picked == null) return;
    final day = DateTime.utc(picked.year, picked.month, picked.day);
    setState(() => from ? _from = day : _to = day);
  }

  Widget _field(String label, String value, IconData icon, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.inkSoft)),
          const SizedBox(height: 6),
          Material(
            color: AppColors.control,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                child: Row(children: [
                  Expanded(child: Text(value, style: const TextStyle(fontSize: 15.5, color: AppColors.ink))),
                  Icon(icon, size: 20, color: AppColors.inkMuted),
                ]),
              ),
            ),
          ),
        ]),
      );

  Future<void> _pickStatus() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          for (final s in ['All', ...dayStatuses])
            ListTile(
              title: Text(s),
              trailing: s == _status ? const Icon(Icons.check_rounded, color: AppColors.accent) : null,
              onTap: () => Navigator.of(context).pop(s),
            ),
        ]),
      ),
    );
    if (picked != null) setState(() => _status = picked);
  }

  @override
  Widget build(BuildContext context) {
    final problem = _problem;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.paddingOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Filter', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: AppColors.ink)),
        const SizedBox(height: 16),
        _field('From Date', _shortDate(_from), Icons.calendar_today_rounded, () => _pick(true)),
        _field('To Date', _shortDate(_to), Icons.calendar_today_rounded, () => _pick(false)),
        _field('Status', _status, Icons.expand_more_rounded, _pickStatus),
        if (problem != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(problem, style: const TextStyle(fontSize: 13.5, color: AppColors.danger))),
        Row(children: [
          Expanded(
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
              onPressed: () => setState(() {
                _from = widget.initial.from;
                _to = widget.initial.to;
                _status = 'All';
              }),
              child: const Text('Reset'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
              onPressed: problem == null ? () => Navigator.of(context).pop(AttendanceFilter(from: _from, to: _to, status: _status)) : null,
              child: const Text('View'),
            ),
          ),
        ]),
      ]),
    );
  }
}

/// Edit Attendance: the day as it stands, and a request to HR to change its status
/// (with In / Out times where no punch recorded them) and the reason.
class EditAttendanceScreen extends StatefulWidget {
  const EditAttendanceScreen({super.key, required this.api, required this.row, required this.employeeName});
  final DailyAttendanceApi api;
  final AttendanceDayRow row;
  final String employeeName;

  @override
  State<EditAttendanceScreen> createState() => _EditAttendanceScreenState();
}

class _EditAttendanceScreenState extends State<EditAttendanceScreen> {
  late final _pending = widget.row.pending;
  late String? _status = _pending?.requestedStatus;
  late String? _in = widget.row.inLocked ? null : _pending?.inTime;
  late String? _out = widget.row.outLocked ? null : _pending?.outTime;
  late final _remarks = TextEditingController(text: _pending?.remarks ?? '');
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _remarks.dispose();
    super.dispose();
  }

  bool get _ready => _status != null && _remarks.text.trim().isNotEmpty && !_busy;

  Future<void> _pickStatus() async {
    final current = widget.row.status;
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const Padding(padding: EdgeInsets.fromLTRB(20, 0, 20, 8), child: Text('Change Status', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink))),
          for (final s in adjustableStatuses)
            ListTile(
              enabled: s != current,
              leading: Icon(Icons.circle, size: 12, color: attendanceStatusColor(s)),
              title: Text(s),
              subtitle: s == current ? const Text('Current status') : null,
              trailing: s == _status ? const Icon(Icons.check_rounded, color: AppColors.accent) : null,
              onTap: () => Navigator.of(context).pop(s),
            ),
        ]),
      ),
    );
    if (picked != null) setState(() => _status = picked);
  }

  Future<void> _pickTime(bool inTime) async {
    final picked = await showTimePicker(context: context, initialTime: inTime ? const TimeOfDay(hour: 9, minute: 0) : const TimeOfDay(hour: 18, minute: 0));
    if (picked == null) return;
    final value = DailyAttendanceApi.to12h('${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}');
    setState(() => inTime ? _in = value : _out = value);
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.requestChange(date: widget.row.date, requestedStatus: _status!, remarks: _remarks.text, inTime: _in, outTime: _out);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Your request was sent for approval.')));
      Navigator.of(context).pop(true);
    } on DailyAttendanceException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _withdraw() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Withdraw request?'),
        content: const Text('Your pending change for this day will be removed.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Withdraw')),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.withdraw(_pending!.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Your request was withdrawn.')));
      Navigator.of(context).pop(true);
    } on DailyAttendanceException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _card(String title, List<Widget> children) => Container(
        decoration: _glass(),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: AppColors.ink)),
          const SizedBox(height: 12),
          ...children,
        ]),
      );

  Widget _label(String text, {bool required = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text.rich(TextSpan(text: text, children: [if (required) const TextSpan(text: ' *', style: TextStyle(color: AppColors.danger))]),
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.inkSoft)),
      );

  Widget _picker(String value, IconData icon, VoidCallback? onTap, {bool placeholder = false}) => Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
            child: Row(children: [
              Expanded(child: Text(value, style: TextStyle(fontSize: 15.5, color: placeholder ? AppColors.inkMuted : AppColors.ink))),
              Icon(icon, size: 20, color: AppColors.inkMuted),
            ]),
          ),
        ),
      );

  Widget _timeField(String label, bool inTime) {
    final locked = inTime ? widget.row.inLocked : widget.row.outLocked;
    final value = inTime ? _in : _out;
    final recorded = inTime ? widget.row.inTime : widget.row.outTime;
    return Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _label(label),
        locked
            ? _picker('${_time(recorded)} (punched)', Icons.lock_rounded, null)
            : Row(children: [
                Expanded(child: _picker(value == null ? 'Optional' : _time(value), Icons.schedule_rounded, () => _pickTime(inTime), placeholder: value == null)),
                if (value != null) IconButton(tooltip: 'Clear $label', onPressed: () => setState(() => inTime ? _in = null : _out = null), icon: const Icon(Icons.close_rounded, size: 18)),
              ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final pending = _pending;
    final color = attendanceStatusColor(row.status);
    return Scaffold(
      body: SoftBackground(
        child: SafeArea(
          child: Column(children: [
            const _Header(title: 'Edit Attendance'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                children: [
                  _card('Day', [
                    Row(children: [
                      Expanded(
                        child: Text('${widget.employeeName} · ${attendanceDate(row.date)}', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                      ),
                      _Pill(row.status, color),
                    ]),
                    const SizedBox(height: 8),
                    Text('${row.calendar} · In ${_time(row.inTime)} · Out ${_time(row.outTime)}', style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted)),
                    if (row.approved != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text('Changed from ${row.approved!.originalStatus ?? '—'} by HR${row.approved!.decidedBy == null ? '' : ' (${row.approved!.decidedBy})'}', style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                      ),
                  ]),
                  const SizedBox(height: 12),
                  if (pending != null) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: AppColors.warning.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(14)),
                      child: Row(children: [
                        const Icon(Icons.hourglass_top_rounded, size: 18, color: AppColors.warning),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text('Your request to change this day to ${pending.requestedStatus} is waiting for approval. Saving again replaces it.',
                              style: const TextStyle(fontSize: 13.5, color: AppColors.warning, fontWeight: FontWeight.w500)),
                        ),
                      ]),
                    ),
                    const SizedBox(height: 12),
                  ],
                  _card('Request', [
                    _label('Change Status', required: true),
                    _picker(_status ?? 'Select status', Icons.expand_more_rounded, _busy ? null : _pickStatus, placeholder: _status == null),
                    const SizedBox(height: 14),
                    Row(children: [_timeField('In Time', true), const SizedBox(width: 12), _timeField('Out Time', false)]),
                    const SizedBox(height: 14),
                    _label('Remarks', required: true),
                    TextField(
                      controller: _remarks,
                      enabled: !_busy,
                      maxLength: 500,
                      minLines: 3,
                      maxLines: 5,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: 'Why should this day change?',
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.line)),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.line)),
                      ),
                    ),
                  ]),
                  if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: HrProblem(text: _error!)),
                  if (pending != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: TextButton.icon(
                        onPressed: _busy ? null : _withdraw,
                        style: TextButton.styleFrom(foregroundColor: AppColors.danger),
                        icon: const Icon(Icons.undo_rounded, size: 18),
                        label: const Text('Withdraw request'),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                onPressed: _ready ? _save : null,
                child: _busy ? const SizedBox(width: 22, height: 22, child: LogoLoader(color: Colors.white)) : const Text('Save', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600)),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
