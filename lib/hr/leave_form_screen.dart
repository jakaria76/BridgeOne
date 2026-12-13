import 'package:flutter/material.dart';

import '../core/theme.dart';
import 'leave_api.dart';
import 'leave_screen.dart';

/// "+ Leave": the leave type, dates, location and reason. Once a type and dates are chosen
/// it shows what the ERP would charge (weekly offs and holidays are not counted) and
/// anything that stops the application. Pops with the new reference when applied.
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
  String? _type;
  DateTime? _from;
  DateTime? _to;
  LeavePreview? _preview;
  String? _previewError;
  bool _checking = false;
  bool _sending = false;
  bool _tried = false;

  /// Which preview is current; an older answer arriving late is dropped.
  int _ask = 0;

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

  Future<void> _check() async {
    final type = _type, from = _from, to = _to;
    final ask = ++_ask;
    if (type == null || from == null || to == null) {
      setState(() => _preview = null);
      return;
    }
    setState(() {
      _checking = true;
      _previewError = null;
    });
    try {
      final p = await widget.api.preview(type, from, to);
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

  Future<void> _chooseType() async {
    final balances = {for (final b in widget.overview.balances) b.leaveType: b};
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
                child: Text('Leave Type', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
              ),
              if (widget.overview.types.isEmpty)
                const Padding(padding: EdgeInsets.all(16), child: Text('No leave types are set for you yet. Ask HR.', style: TextStyle(color: AppColors.inkMuted))),
              for (final t in widget.overview.types)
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
    final picked = await showDatePicker(
      context: context,
      initialDate: current.isBefore(first) ? first : current,
      firstDate: first,
      lastDate: last,
      helpText: from ? 'From date' : 'To date',
    );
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

  Future<void> _submit() async {
    setState(() => _tried = true);
    final type = _type, from = _from, to = _to;
    if (type == null || from == null || to == null || _reason.text.trim().isEmpty) return;
    if (_preview?.problems.isNotEmpty ?? false) return;
    FocusScope.of(context).unfocus();
    setState(() => _sending = true);
    try {
      final reference = await widget.api.apply(leaveType: type, from: from, to: to, location: _location.text, reason: _reason.text);
      if (mounted) Navigator.of(context).pop(reference);
    } on LeaveException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(e.message), backgroundColor: AppColors.danger));
      _check();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final blocked = _preview?.problems.isNotEmpty ?? false;
    return Scaffold(
      appBar: AppBar(title: const Text('Leave application')),
      body: SafeArea(
        top: false,
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            const HrLabel('Leave Type'),
            HrPickField(
              key: const ValueKey('leave-type'),
              text: _type,
              hint: 'Choose',
              icon: Icons.expand_more_rounded,
              error: _tried && _type == null ? 'Choose a leave type' : null,
              onTap: _sending ? null : _chooseType,
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const HrLabel('From Date'),
                    HrPickField(
                      key: const ValueKey('leave-from'),
                      text: _from == null ? null : leaveDate(_from!),
                      hint: 'Select',
                      icon: Icons.calendar_month_rounded,
                      error: _tried && _from == null ? 'Choose a date' : null,
                      onTap: _sending ? null : () => _pickDate(from: true),
                    ),
                  ]),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const HrLabel('To Date'),
                    HrPickField(
                      key: const ValueKey('leave-to'),
                      text: _to == null ? null : leaveDate(_to!),
                      hint: 'Select',
                      icon: Icons.calendar_month_rounded,
                      error: _tried && _to == null ? 'Choose a date' : null,
                      onTap: _sending ? null : () => _pickDate(from: false),
                    ),
                  ]),
                ),
              ],
            ),
            if (_checking || _preview != null || _previewError != null) ...[
              const SizedBox(height: 14),
              _PreviewCard(preview: _preview, error: _previewError, checking: _checking),
            ],
            const SizedBox(height: 16),
            const HrLabel('Location'),
            TextField(
              key: const ValueKey('leave-location'),
              controller: _location,
              enabled: !_sending,
              maxLength: 150,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(hintText: 'Enter Location', counterText: '', prefixIcon: Icon(Icons.place_outlined)),
            ),
            const SizedBox(height: 16),
            const HrLabel('Reason'),
            TextField(
              key: const ValueKey('leave-reason'),
              controller: _reason,
              enabled: !_sending,
              minLines: 4,
              maxLines: 6,
              maxLength: 500,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) {
                if (_tried) setState(() {});
              },
              decoration: InputDecoration(
                hintText: 'Reason for leave',
                alignLabelWithHint: true,
                errorText: _tried && _reason.text.trim().isEmpty ? 'Enter a reason' : null,
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            key: const ValueKey('leave-apply'),
            onPressed: _sending || _checking || blocked ? null : _submit,
            child: _sending ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white)) : const Text('Apply'),
          ),
        ),
      ),
    );
  }
}

/// The name above a form field.
class HrLabel extends StatelessWidget {
  const HrLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 2, bottom: 8),
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.inkSoft)),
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
        decoration: InputDecoration(hintText: hint, errorText: error, suffixIcon: Icon(icon, color: AppColors.inkMuted)),
        child: Text(text ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5, color: AppColors.ink)),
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
        decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
        child: checking
            ? const Row(children: [
                SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                SizedBox(width: 12),
                Text('Checking the days…', style: TextStyle(color: AppColors.inkMuted)),
              ])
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
            Row(children: [
              const Icon(Icons.event_available_rounded, color: AppColors.accent, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${plural(p.days, 'day')} of leave${p.days != p.calendarDays ? ' (of ${plural(p.calendarDays, 'day')})' : ''}',
                  style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.accentStrong),
                ),
              ),
            ]),
            for (final (date, why) in p.excluded)
              Padding(
                padding: const EdgeInsets.only(top: 4, left: 28),
                child: Text('${leaveDate(date)}: $why, not counted', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
              ),
            if (p.remaining != null)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 28),
                child: Text(
                  'Balance: ${p.remaining! < 0 ? 0 : p.remaining} remaining${after != null && after >= 0 ? ', $after after this' : ''}',
                  style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
                ),
              ),
            for (final problem in p.problems)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.error_outline, color: AppColors.danger, size: 18),
                  const SizedBox(width: 8),
                  Expanded(child: Text(problem, style: const TextStyle(color: AppColors.danger, fontSize: 13.5, height: 1.35))),
                ]),
              ),
          ],
        ),
      ),
    );
  }
}
