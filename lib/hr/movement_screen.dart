import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/theme.dart';
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton;
import 'leave_api.dart' show LeaveEmployee;
import 'leave_form_screen.dart' show HrEmployeeSheet, HrFormCard, HrLabel, HrPickField;
import 'leave_screen.dart' show HrEmpty, HrProblem, leaveDate, leaveRange, leaveStatusColor;
import 'movement_api.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'hr_style.dart';

/// "14:30" → "2:30 PM".
String clock12(String time) {
  final m = minutesOf(time);
  if (m == null) return time;
  final h = m ~/ 60, min = m % 60;
  return '${h % 12 == 0 ? 12 : h % 12}:${min.toString().padLeft(2, '0')} ${h < 12 ? 'AM' : 'PM'}';
}

String _hhmm(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// HR › Movement Application: the employee's movement applications with their approval
/// status, and "+ Movement" to apply. Read and written in the ERP database with the rules
/// of the ERP's Leave & Movement, so HR approves them there.
class MovementApplicationScreen extends StatefulWidget {
  const MovementApplicationScreen({super.key, required this.auth, this.now});
  final AuthService auth;

  /// For tests: the moment taken as "now".
  final DateTime? now;

  static Future<void> open(BuildContext context, AuthService auth) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => MovementApplicationScreen(auth: auth)));

  @override
  State<MovementApplicationScreen> createState() => _MovementApplicationScreenState();
}

class _MovementApplicationScreenState extends State<MovementApplicationScreen> {
  late final _api = MovementApi(widget.auth.db, userId: widget.auth.user!.id);
  MovementOverview? _data;
  String? _error;
  bool _loading = true;
  final _busy = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _api.overview();
      if (mounted) setState(() => _data = data);
    } on MovementException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _toast(String text, {bool error = false}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), backgroundColor: error ? AppColors.danger : null));
  }

  Future<void> _apply() async {
    final data = _data;
    if (data == null) return;
    final sent = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => MovementFormScreen(api: _api, overview: data, now: widget.now)));
    if (sent != true || !mounted) return;
    _toast('Movement applied. It is waiting for approval.');
    _load();
  }

  Future<void> _delete(MovementApplication m) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this application?'),
        content: Text('${m.movementType}, ${leaveRange(m.fromDate, m.toDate)}, ${clock12(m.startTime)} – ${clock12(m.endTime)}. A pending application is removed for good.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.pop(context, true), style: TextButton.styleFrom(foregroundColor: AppColors.danger), child: const Text('Delete')),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() => _busy.add(m.id));
    try {
      await _api.delete(m.id);
      if (!mounted) return;
      _toast('Movement application deleted.');
      await _load();
    } on MovementException catch (e) {
      if (mounted) _toast(e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(m.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return Scaffold(
      backgroundColor: hrCanvas,
      appBar: AppBar(
        backgroundColor: Colors.white, surfaceTintColor: Colors.transparent, toolbarHeight: 66, titleSpacing: 2, shape: const Border(bottom: BorderSide(color: hrLine)), titleTextStyle: hrTitleStyle,title: const Text('Movement application')),
      // HR apply for anyone, even without an employee of their own.
      floatingActionButton: data != null && (data.linked || data.manages)
          ? FloatingActionButton.extended(
              onPressed: _apply,
              backgroundColor: AppColors.accent,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Movement', style: TextStyle(fontWeight: FontWeight.w600)),
            )
          : null,
      body: SafeArea(
        top: false,
        child: LogoRefresh(
          onRefresh: _load,
          child: data == null && _loading
              ? const Center(child: LogoLoader())
              : ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                  children: [
                    if (_error != null) HrProblem(text: _error!, onRetry: _load),
                    if (data != null && !data.linked) const HrProblem(text: "This login isn't linked to an employee in the ERP, so there is no movement to show. Ask HR to link it."),
                    if (data != null && data.linked && data.applications.isEmpty)
                      const HrEmpty(icon: Icons.directions_walk_rounded, title: 'No movement applications', text: 'Movement you apply for appears here with its approval status'),
                    if (data != null)
                      for (final (i, m) in data.applications.indexed)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: FadeIn(
                            delay: Duration(milliseconds: 40 * (i < 6 ? i : 6)),
                            child: MovementCard(application: m, busy: _busy.contains(m.id), onDelete: () => _delete(m)),
                          ),
                        ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// One application: a status-coloured edge, type, dates, hours, place, and Delete while pending.
class MovementCard extends StatelessWidget {
  const MovementCard({super.key, required this.application, this.busy = false, this.onDelete});
  final MovementApplication application;
  final bool busy;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final m = application;
    final color = leaveStatusColor(m.status);
    final by = m.decidedBy == null || m.decidedBy!.isEmpty ? '' : ' by ${m.decidedBy}';
    return Container(
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(18), boxShadow: softShadow),
      padding: const EdgeInsets.fromLTRB(12, 14, 16, 12),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 4, decoration: BoxDecoration(color: color.withValues(alpha: 0.75), borderRadius: BorderRadius.circular(4))),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Expanded(child: Text(m.movementType, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink))),
                    Text(m.status, style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 13)),
                  ]),
                  const SizedBox(height: 6),
                  _Line(icon: Icons.date_range_rounded, text: leaveRange(m.fromDate, m.toDate)),
                  _Line(icon: Icons.schedule_rounded, text: '${clock12(m.startTime)} – ${clock12(m.endTime)}'),
                  _Line(icon: Icons.place_outlined, text: m.location),
                  const SizedBox(height: 6),
                  Text(m.reason, style: const TextStyle(color: AppColors.inkSoft, height: 1.35)),
                  const SizedBox(height: 4),
                  Row(children: [
                    Expanded(
                      child: Text(
                        'Applied ${leaveDate(m.appliedAt.toUtc().add(const Duration(hours: 6)))} · ${m.status == 'Pending' ? m.stage : '${m.status}$by'}',
                        style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted),
                      ),
                    ),
                    if (m.canDelete && onDelete != null)
                      busy
                          ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 20, height: 20, child: LogoLoader()))
                          : TextButton(
                              onPressed: onDelete,
                              style: TextButton.styleFrom(foregroundColor: AppColors.danger, minimumSize: const Size(44, 40)),
                              child: const Text('Delete'),
                            ),
                  ]),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 3),
        child: Row(children: [
          Icon(icon, size: 16, color: AppColors.inkMuted),
          const SizedBox(width: 6),
          Expanded(child: Text(text, style: const TextStyle(color: AppColors.inkSoft, fontWeight: FontWeight.w500))),
        ]),
      );
}

/// Movement Application: the employee, type, dates, hours, location and reason. HR (Approve on
/// Leave & Movement) may apply for any employee; everyone else applies for themselves. Pops
/// with true when applied.
class MovementFormScreen extends StatefulWidget {
  const MovementFormScreen({super.key, required this.api, this.overview = const MovementOverview(linked: true, applications: []), this.now});
  final MovementApi api;
  final MovementOverview overview;
  final DateTime? now;

  @override
  State<MovementFormScreen> createState() => _MovementFormScreenState();
}

class _MovementFormScreenState extends State<MovementFormScreen> {
  final _location = TextEditingController();
  final _reason = TextEditingController();
  late LeaveEmployee? _employee = widget.overview.self;
  String? _type;
  DateTime? _from;
  DateTime? _to;
  String? _start;
  String? _end;
  bool _sending = false;
  bool _tried = false;

  bool get _manages => widget.overview.manages;

  /// Another employee than the login's own; null when applying for oneself.
  String? get _for => _employee == null || _employee!.id == widget.overview.self?.id ? null : _employee!.id;

  DateTime get _today {
    final d = (widget.now ?? DateTime.now()).toUtc().add(const Duration(hours: 6));
    return DateTime.utc(d.year, d.month, d.day);
  }

  @override
  void dispose() {
    _location.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _chooseEmployee() async {
    final picked = await showModalBottomSheet<LeaveEmployee>(
      context: context,
      isScrollControlled: true,
      builder: (_) => HrEmployeeSheet(search: widget.api.employees, self: widget.overview.self, selected: _employee),
    );
    if (picked != null && mounted) setState(() => _employee = picked);
  }

  Future<void> _chooseType() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Movement Type', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
            ),
            for (final t in movementTypes)
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                title: Text(t, style: const TextStyle(fontWeight: FontWeight.w600)),
                trailing: t == _type ? const Icon(Icons.check_circle_rounded, color: AppColors.accent) : null,
                onTap: () => Navigator.pop(context, t),
              ),
          ],
        ),
      ),
    );
    if (picked != null) setState(() => _type = picked);
  }

  Future<void> _pickDate({required bool from}) async {
    final today = _today;
    final first = DateTime.utc(today.year - 1);
    final last = DateTime.utc(today.year + 1, 12, 31);
    final current = (from ? _from : _to) ?? _from ?? today;
    final picked = await showDatePicker(context: context, initialDate: current, firstDate: first, lastDate: last, helpText: from ? 'From date' : 'To date');
    if (picked == null) return;
    final day = DateTime.utc(picked.year, picked.month, picked.day);
    setState(() {
      if (from) {
        _from = day;
        if (_to == null || _to!.isBefore(day)) _to = day;
      } else {
        _to = day;
        if (_from == null || _from!.isAfter(day)) _from = day;
      }
    });
  }

  Future<void> _pickTime({required bool start}) async {
    final current = start ? _start : _end;
    final m = current == null ? null : minutesOf(current);
    final initial = m != null ? TimeOfDay(hour: m ~/ 60, minute: m % 60) : TimeOfDay(hour: start ? 9 : 17, minute: 0);
    final picked = await showTimePicker(context: context, initialTime: initial, helpText: start ? 'From time' : 'To time');
    if (picked == null) return;
    setState(() => start ? _start = _hhmm(picked) : _end = _hhmm(picked));
  }

  String? get _problem => _employee == null
      ? 'Select the employee.'
      : MovementApi.problemWith(type: _type, from: _from, to: _to, startTime: _start, endTime: _end, location: _location.text, reason: _reason.text);

  /// A time pair in the wrong order is shown under To Time as soon as both are chosen.
  String? get _timeError {
    final s = _start == null ? null : minutesOf(_start!), e = _end == null ? null : minutesOf(_end!);
    if (s != null && e != null && e <= s) return 'Must be after From Time';
    return _tried && _end == null ? 'Choose a time' : null;
  }

  void _toast(String text, {bool error = false}) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), backgroundColor: error ? AppColors.danger : null));

  Future<void> _submit() async {
    setState(() => _tried = true);
    final problem = _problem;
    if (problem != null) return _toast(problem);
    FocusScope.of(context).unfocus();
    setState(() => _sending = true);
    try {
      await widget.api.apply(type: _type!, from: _from!, to: _to!, startTime: _start!, endTime: _end!, location: _location.text, reason: _reason.text, employeeId: _for);
      if (mounted) Navigator.of(context).pop(true);
    } on MovementException catch (e) {
      if (mounted) _toast(e.message, error: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final days = _from != null && _to != null ? _to!.difference(_from!).inDays + 1 : 0;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: HrCanvas(
          child: SafeArea(
            top: false,
            bottom: false,
            child: Column(children: [
              const HrHeader(title: 'Movement Application'),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  children: [
                    HrFormCard(children: [
                      const HrLabel('Employee'),
                      HrPickField(
                        key: const ValueKey('movement-employee'),
                        text: _employee?.label,
                        hint: 'Select employee',
                        icon: _manages ? Icons.expand_more_rounded : Icons.lock_outline_rounded,
                        error: _tried && _employee == null ? 'Select an employee' : null,
                        // Only HR may apply for someone else.
                        onTap: _manages && !_sending ? _chooseEmployee : null,
                      ),
                      const SizedBox(height: 16),
                      const HrLabel('Movement Type'),
                      HrPickField(
                        key: const ValueKey('movement-type'),
                        text: _type,
                        hint: 'Choose',
                        icon: Icons.expand_more_rounded,
                        error: _tried && _type == null ? 'Choose a movement type' : null,
                        onTap: _sending ? null : _chooseType,
                      ),
                      const SizedBox(height: 16),
                      _pair(
                        const HrLabel('From Date'),
                        HrPickField(
                          key: const ValueKey('movement-from'),
                          text: _from == null ? null : leaveDate(_from!),
                          hint: 'Select',
                          icon: Icons.calendar_month_rounded,
                          error: _tried && _from == null ? 'Choose a date' : null,
                          onTap: _sending ? null : () => _pickDate(from: true),
                        ),
                        const HrLabel('To Date'),
                        HrPickField(
                          key: const ValueKey('movement-to'),
                          text: _to == null ? null : leaveDate(_to!),
                          hint: 'Select',
                          icon: Icons.calendar_month_rounded,
                          error: days > maxMovementDays ? 'At most $maxMovementDays days' : (_tried && _to == null ? 'Choose a date' : null),
                          onTap: _sending ? null : () => _pickDate(from: false),
                        ),
                      ),
                      const SizedBox(height: 16),
                      _pair(
                        const HrLabel('From Time'),
                        HrPickField(
                          key: const ValueKey('movement-start'),
                          text: _start == null ? null : clock12(_start!),
                          hint: 'From Time',
                          icon: Icons.schedule_rounded,
                          error: _tried && _start == null ? 'Choose a time' : null,
                          onTap: _sending ? null : () => _pickTime(start: true),
                        ),
                        const HrLabel('To Time'),
                        HrPickField(
                          key: const ValueKey('movement-end'),
                          text: _end == null ? null : clock12(_end!),
                          hint: 'To Time',
                          icon: Icons.schedule_rounded,
                          error: _timeError,
                          onTap: _sending ? null : () => _pickTime(start: false),
                        ),
                      ),
                      if (days > 1 && _start != null && _end != null) ...[
                        const SizedBox(height: 10),
                        Text('${clock12(_start!)} – ${clock12(_end!)} on each of the $days days.', style: const TextStyle(color: AppColors.inkMuted, fontSize: 13)),
                      ],
                      const SizedBox(height: 16),
                      const HrLabel('Location'),
                      TextField(
                        key: const ValueKey('movement-location'),
                        controller: _location,
                        enabled: !_sending,
                        maxLength: 150,
                        minLines: 1,
                        maxLines: 2,
                        textCapitalization: TextCapitalization.words,
                        textInputAction: TextInputAction.next,
                        onChanged: (_) {
                          if (_tried) setState(() {});
                        },
                        decoration: InputDecoration(
                          hintText: 'Enter Location',
                          counterText: '',
                          errorText: _tried && _location.text.trim().isEmpty ? 'Enter a location' : null,
                        ),
                      ),
                      const SizedBox(height: 16),
                      const HrLabel('Reason'),
                      TextField(
                        key: const ValueKey('movement-reason'),
                        controller: _reason,
                        enabled: !_sending,
                        minLines: 2,
                        maxLines: 6,
                        maxLength: 500,
                        textCapitalization: TextCapitalization.sentences,
                        onChanged: (_) {
                          if (_tried) setState(() {});
                        },
                        decoration: InputDecoration(hintText: 'Reason for movement', errorText: _tried && _reason.text.trim().isEmpty ? 'Enter a reason' : null),
                      ),
                    ]),
                  ],
                ),
              ),
            ]),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: SalesPrimaryButton(
            key: const ValueKey('movement-apply'),
            label: 'Apply',
            icon: Icons.send_rounded,
            busy: _sending,
            onPressed: _sending ? null : _submit,
          ),
        ),
      ),
    );
  }

  Widget _pair(Widget label1, Widget field1, Widget label2, Widget field2) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [label1, field1])),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [label2, field2])),
        ],
      );
}
