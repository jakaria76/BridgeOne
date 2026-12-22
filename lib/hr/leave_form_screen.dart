import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton;
import '../sales/quotation_screen.dart' show QuotationHeader;
import '../widgets/animated_logo.dart';
import 'leave_api.dart';
import 'leave_screen.dart';

/// Leave Application: the employee, leave type, dates, location and reason. Once a type and
/// dates are chosen it shows what the ERP would charge (weekly offs and holidays are not
/// counted) and anything that stops the application. HR (Approve on Leave & Movement) may
/// apply for any employee; everyone else applies for themselves. (i) shows the balances of
/// the employee chosen. Pops with the new reference when applied.
class LeaveFormScreen extends StatefulWidget {
  const LeaveFormScreen({super.key, required this.api, required this.overview, this.now});
  final LeaveApi api;
  final LeaveOverview overview;
  final DateTime? now;

  @override
  State<LeaveFormScreen> createState() => _LeaveFormScreenState();
}

class _LeaveFormScreenState extends State<LeaveFormScreen> {
  final _location = TextEditingController();
  final _reason = TextEditingController();
  late LeaveEmployee? _employee = widget.overview.self;
  late List<LeaveType> _types = widget.overview.types;
  late List<LeaveBalance> _balances = widget.overview.balances;
  String? _type;
  DateTime? _from;
  DateTime? _to;
  LeavePreview? _preview;
  String? _previewError;
  bool _checking = false;
  bool _loadingTypes = false;
  bool _sending = false;
  bool _tried = false;

  /// Which preview is current; an older answer arriving late is dropped.
  int _ask = 0;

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

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), backgroundColor: AppColors.danger));

  Future<void> _check() async {
    final type = _type, from = _from, to = _to, employee = _employee;
    final ask = ++_ask;
    if (type == null || from == null || to == null || employee == null) {
      setState(() => _preview = null);
      return;
    }
    setState(() {
      _checking = true;
      _previewError = null;
    });
    try {
      final p = await widget.api.preview(type, from, to, employeeId: _for);
      if (mounted && ask == _ask) setState(() => _preview = p);
    } on LeaveException catch (e) {
      if (mounted && ask == _ask) {
        setState(() {
          _preview = null;
          _previewError = e.message;
        });
      }
    } finally {
      if (mounted && ask == _ask) setState(() => _checking = false);
    }
  }

  Future<void> _chooseEmployee() async {
    final picked = await showModalBottomSheet<LeaveEmployee>(
      context: context,
      isScrollControlled: true,
      builder: (_) => HrEmployeeSheet(search: widget.api.employees, self: widget.overview.self, selected: _employee),
    );
    if (picked == null || picked.id == _employee?.id || !mounted) return;
    setState(() {
      _employee = picked;
      _loadingTypes = true;
      _preview = null;
      _previewError = null;
    });
    try {
      final c = await widget.api.choicesFor(picked.id);
      if (!mounted || _employee?.id != picked.id) return;
      setState(() {
        _types = c.types;
        _balances = c.balances;
        // A type this employee does not have is chosen again.
        if (_type != null && !_types.any((t) => t.name == _type)) _type = null;
      });
      _check();
    } on LeaveException catch (e) {
      if (!mounted) return;
      setState(() {
        _types = const [];
        _balances = const [];
        _type = null;
      });
      _toast(e.message);
    } finally {
      if (mounted) setState(() => _loadingTypes = false);
    }
  }

  Future<void> _chooseType() async {
    if (_employee == null) return _toast('Select the employee first.');
    final balances = {for (final b in _balances) b.leaveType: b};
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  'Leave Type',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink),
                ),
              ),
              if (_types.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(_for == null ? 'No leave types are set for you yet. Ask HR.' : 'No leave types are set for this employee yet.', style: const TextStyle(color: AppColors.inkMuted)),
                ),
              for (final t in _types)
                ListTile(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  title: Text(t.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(_left(balances[t.name])),
                  trailing: t.name == _type ? const Icon(Icons.check_circle_rounded, color: AppColors.accent) : null,
                  onTap: () => Navigator.pop(context, t.name),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || picked == _type) return;
    setState(() => _type = picked);
    _check();
  }

  static String _left(LeaveBalance? b) {
    if (b == null || b.remaining == null) return 'No limit';
    final left = b.remaining! < 0 ? 0 : b.remaining!;
    return '${plural(left, 'day')} remaining · ${b.taken} taken';
  }

  Future<void> _pickDate({required bool from}) async {
    final today = _today;
    final first = DateTime.utc(today.year - 1);
    final last = DateTime.utc(today.year + 1, 12, 31);
    final current = (from ? _from : _to) ?? (from ? today : (_from ?? today));
    final picked = await showDatePicker(context: context, initialDate: current.isBefore(first) ? first : current, firstDate: first, lastDate: last, helpText: from ? 'From date' : 'To date');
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
    _check();
  }

  void _showBalance() {
    final who = _employee;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => LeaveBalanceSheet(year: _today.year, balances: _balances, types: _types, who: who == null || _for == null ? null : who.label),
    );
  }

  Future<void> _submit() async {
    setState(() => _tried = true);
    final type = _type, from = _from, to = _to;
    if (_employee == null || type == null || from == null || to == null || _reason.text.trim().isEmpty) return;
    if (_preview?.problems.isNotEmpty ?? false) return;
    FocusScope.of(context).unfocus();
    setState(() => _sending = true);
    try {
      final reference = await widget.api.apply(leaveType: type, from: from, to: to, location: _location.text, reason: _reason.text, employeeId: _for);
      if (mounted) Navigator.of(context).pop(reference);
    } on LeaveException catch (e) {
      if (!mounted) return;
      _toast(e.message);
      _check();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final blocked = _preview?.problems.isNotEmpty ?? false;
    final busy = _sending || _loadingTypes;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(
              children: [
                QuotationHeader(
                  title: 'Leave Application',
                  trailing: IconButton(
                    tooltip: 'Leave balance',
                    onPressed: _employee == null ? null : _showBalance,
                    icon: const Icon(Icons.info_rounded, color: AppColors.accent),
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                    children: [
                      HrFormCard(
                        children: [
                          const HrLabel('Employee'),
                          HrPickField(
                            key: const ValueKey('leave-employee'),
                            text: _employee?.label,
                            hint: 'Select employee',
                            icon: _manages ? Icons.expand_more_rounded : Icons.lock_outline_rounded,
                            error: _tried && _employee == null ? 'Select an employee' : null,
                            // Only HR may apply for someone else.
                            onTap: _manages && !busy ? _chooseEmployee : null,
                          ),
                          const SizedBox(height: 16),
                          const HrLabel('Leave Type'),
                          HrPickField(key: const ValueKey('leave-type'), text: _type, hint: _loadingTypes ? 'Loading…' : 'Choose', icon: Icons.expand_more_rounded, error: _tried && _type == null ? 'Choose a leave type' : null, onTap: busy ? null : _chooseType),
                          const SizedBox(height: 16),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const HrLabel('From Date'),
                                    HrPickField(key: const ValueKey('leave-from'), text: _from == null ? null : leaveDate(_from!), hint: 'Select', icon: Icons.calendar_month_rounded, error: _tried && _from == null ? 'Choose a date' : null, onTap: busy ? null : () => _pickDate(from: true)),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const HrLabel('To Date'),
                                    HrPickField(key: const ValueKey('leave-to'), text: _to == null ? null : leaveDate(_to!), hint: 'Select', icon: Icons.calendar_month_rounded, error: _tried && _to == null ? 'Choose a date' : null, onTap: busy ? null : () => _pickDate(from: false)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          if (_checking || _preview != null || _previewError != null) ...[const SizedBox(height: 14), _PreviewCard(preview: _preview, error: _previewError, checking: _checking)],
                          const SizedBox(height: 16),
                          const HrLabel('Location'),
                          TextField(
                            key: const ValueKey('leave-location'),
                            controller: _location,
                            enabled: !_sending,
                            maxLength: 150,
                            minLines: 1,
                            maxLines: 2,
                            textCapitalization: TextCapitalization.words,
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(hintText: 'Enter Location', counterText: ''),
                          ),
                          const SizedBox(height: 16),
                          const HrLabel('Reason'),
                          TextField(
                            key: const ValueKey('leave-reason'),
                            controller: _reason,
                            enabled: !_sending,
                            minLines: 2,
                            maxLines: 6,
                            maxLength: 500,
                            textCapitalization: TextCapitalization.sentences,
                            onChanged: (_) {
                              if (_tried) setState(() {});
                            },
                            decoration: InputDecoration(hintText: 'Reason for leave', alignLabelWithHint: true, errorText: _tried && _reason.text.trim().isEmpty ? 'Enter a reason' : null),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: SalesPrimaryButton(key: const ValueKey('leave-apply'), label: 'Apply', icon: Icons.send_rounded, busy: _sending, onPressed: busy || _checking || blocked ? null : _submit),
        ),
      ),
    );
  }
}

/// HR's Employee field: active employees found by code or name, the login's own first.
class HrEmployeeSheet extends StatefulWidget {
  const HrEmployeeSheet({super.key, required this.search, required this.self, required this.selected});
  final Future<List<LeaveEmployee>> Function(String search) search;
  final LeaveEmployee? self;
  final LeaveEmployee? selected;

  @override
  State<HrEmployeeSheet> createState() => _HrEmployeeSheetState();
}

class _HrEmployeeSheetState extends State<HrEmployeeSheet> {
  final _search = TextEditingController();
  Timer? _wait;
  List<LeaveEmployee>? _found;
  String? _error;

  /// Which search is current; an older answer arriving late is dropped.
  int _ask = 0;

  @override
  void initState() {
    super.initState();
    _find();
  }

  @override
  void dispose() {
    _wait?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _find() async {
    final ask = ++_ask;
    setState(() => _error = null);
    try {
      final found = await widget.search(_search.text);
      if (mounted && ask == _ask) setState(() => _found = found);
    } on Exception catch (e) {
      if (mounted && ask == _ask) setState(() => _error = e is LeaveException ? e.message : "$e");
    }
  }

  void _typed(String _) {
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 300), _find);
  }

  @override
  Widget build(BuildContext context) {
    final self = widget.self;
    final text = _search.text.trim().toLowerCase();
    final showSelf = self != null && (text.isEmpty || self.code.toLowerCase().contains(text) || self.name.toLowerCase().contains(text));
    final rows = [if (showSelf) self, ...?_found?.where((e) => e.id != self?.id)];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.75,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(24, 0, 24, 10),
                child: Text(
                  'Employee',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: TextField(
                  key: const ValueKey('leave-employee-search'),
                  controller: _search,
                  autofocus: false,
                  inputFormatters: [LengthLimitingTextInputFormatter(100)],
                  onChanged: _typed,
                  decoration: const InputDecoration(hintText: 'Search by code or name', prefixIcon: Icon(Icons.search_rounded)),
                ),
              ),
              Expanded(
                child: _error != null
                    ? Padding(
                        padding: const EdgeInsets.all(16),
                        child: HrProblem(text: _error!, onRetry: _find),
                      )
                    : _found == null
                    ? const Center(child: LogoLoader())
                    : rows.isEmpty
                    ? const Center(
                        child: Text('No employee found', style: TextStyle(color: AppColors.inkMuted)),
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                        children: [
                          for (final e in rows)
                            ListTile(
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              title: Text(e.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                              subtitle: Text(e.id == self?.id ? '${e.code} · You' : e.code),
                              trailing: e.id == widget.selected?.id ? const Icon(Icons.check_circle_rounded, color: AppColors.accent) : null,
                              onTap: () => Navigator.pop(context, e),
                            ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The card that holds an HR application form's fields.
class HrFormCard extends StatelessWidget {
  const HrFormCard({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.94),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: AppColors.line),
      boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))],
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
  );
}

/// The name above a form field.
class HrLabel extends StatelessWidget {
  const HrLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 2, bottom: 8),
    child: Text(
      text,
      style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.inkSoft),
    ),
  );
}

/// A field that opens a picker: the leave type list or a calendar.
class HrPickField extends StatelessWidget {
  const HrPickField({super.key, required this.text, required this.hint, required this.icon, this.error, this.onTap});
  final String? text;
  final String hint;
  final IconData icon;
  final String? error;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: InputDecorator(
        isEmpty: text == null,
        decoration: InputDecoration(
          hintText: hint,
          errorText: error,
          suffixIcon: Icon(icon, color: AppColors.inkMuted),
        ),
        child: Text(
          text ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 15.5, color: AppColors.ink),
        ),
      ),
    );
  }
}

/// Days charged, days not charged, the balance after, and anything that stops the application.
class _PreviewCard extends StatelessWidget {
  const _PreviewCard({required this.preview, required this.error, required this.checking});
  final LeavePreview? preview;
  final String? error;
  final bool checking;

  @override
  Widget build(BuildContext context) {
    final p = preview;
    if (p == null) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.line),
        ),
        child: checking
            ? const Row(
                children: [
                  SizedBox(width: 18, height: 18, child: LogoLoader()),
                  SizedBox(width: 12),
                  Text('Checking the days…', style: TextStyle(color: AppColors.inkMuted)),
                ],
              )
            : Text(error ?? '', style: const TextStyle(color: AppColors.danger, height: 1.35)),
      );
    }
    final after = p.remaining == null ? null : p.remaining! - p.days;
    return AnimatedOpacity(
      opacity: checking ? 0.5 : 1,
      duration: const Duration(milliseconds: 150),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(14)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.event_available_rounded, color: AppColors.accent, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${plural(p.days, 'day')} of leave${p.days != p.calendarDays ? ' (of ${plural(p.calendarDays, 'day')})' : ''}',
                    style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.accentStrong),
                  ),
                ),
              ],
            ),
            for (final (date, why) in p.excluded)
              Padding(
                padding: const EdgeInsets.only(top: 4, left: 28),
                child: Text('${leaveDate(date)}: $why, not counted', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
              ),
            if (p.remaining != null)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 28),
                child: Text('Balance: ${p.remaining! < 0 ? 0 : p.remaining} remaining${after != null && after >= 0 ? ', $after after this' : ''}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
              ),
            for (final problem in p.problems)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.error_outline, color: AppColors.danger, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(problem, style: const TextStyle(color: AppColors.danger, fontSize: 13.5, height: 1.35)),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
