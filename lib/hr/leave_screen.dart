import 'package:flutter/material.dart';

import '../auth/auth_service.dart';
import '../core/theme.dart';
import 'leave_api.dart';
import 'leave_form_screen.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'hr_style.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "14 Dec 2026".
String leaveDate(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

/// "14 Dec – 19 Dec 2026", or one date.
String leaveRange(DateTime from, DateTime to) {
  if (from == to) return leaveDate(from);
  final head = from.year == to.year ? '${from.day} ${_months[from.month - 1]}' : leaveDate(from);
  return '$head – ${leaveDate(to)}';
}

String plural(int n, String one) => '$n $one${n == 1 ? '' : 's'}';

Color leaveStatusColor(String status) => switch (status) {
      'Approved' => AppColors.success,
      'Rejected' => AppColors.danger,
      'Cancelled' => AppColors.inkMuted,
      _ => AppColors.warning,
    };

/// HR › Leave Application: the employee's applications with their approval status,
/// the year's balance (i), and "+ Leave" to apply. Read and written in the ERP database
/// with the ERP's Self Service leave rules, so HR sees the same applications.
class LeaveApplicationScreen extends StatefulWidget {
  const LeaveApplicationScreen({super.key, required this.auth, this.now});
  final AuthService auth;

  /// For tests: the moment taken as "now".
  final DateTime? now;

  static Future<void> open(BuildContext context, AuthService auth) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => LeaveApplicationScreen(auth: auth)));

  @override
  State<LeaveApplicationScreen> createState() => _LeaveApplicationScreenState();
}

class _LeaveApplicationScreenState extends State<LeaveApplicationScreen> {
  late final _api = LeaveApi(widget.auth.db, userId: widget.auth.user!.id, now: widget.now);
  LeaveOverview? _data;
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
    } on LeaveException catch (e) {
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
    // HR apply for anyone, even without an employee of their own.
    if (!data.linked && !data.manages) return _toast("This login isn't linked to an employee in the ERP. Ask HR.", error: true);
    if (data.linked && !data.canApply && !data.manages) return _toast('Your employment record is inactive, so new requests cannot be submitted. Contact HR.', error: true);
    final reference = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => LeaveFormScreen(api: _api, overview: data, now: widget.now)),
    );
    if (reference == null || !mounted) return;
    _toast('Leave applied ($reference). It is waiting for approval.');
    _load();
  }

  Future<void> _cancel(LeaveApplication a) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cancel this application?'),
        content: Text('${a.leaveType}, ${leaveRange(a.fromDate, a.toDate)} (${plural(a.days, 'day')}). It is kept as Cancelled and its days go back to your balance.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.pop(context, true), style: TextButton.styleFrom(foregroundColor: AppColors.danger), child: const Text('Cancel application')),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() => _busy.add(a.id));
    try {
      await _api.cancel(a.id);
      if (!mounted) return;
      _toast('Application ${a.reference} cancelled.');
      await _load();
    } on LeaveException catch (e) {
      if (mounted) _toast(e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(a.id));
    }
  }

  void _showBalance() {
    final data = _data;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => LeaveBalanceSheet(year: data?.year ?? DateTime.now().year, balances: data?.balances ?? const []),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return Scaffold(
      backgroundColor: hrCanvas,
      appBar: AppBar(
        backgroundColor: Colors.white, surfaceTintColor: Colors.transparent, toolbarHeight: 66, titleSpacing: 2, shape: const Border(bottom: BorderSide(color: hrLine)), titleTextStyle: hrTitleStyle,
        title: const Text('Leave application'),
        actions: [
          IconButton(tooltip: 'Leave balance', onPressed: data == null ? null : _showBalance, icon: const Icon(Icons.info_rounded, color: AppColors.accent, size: 26)),
          const SizedBox(width: 4),
        ],
      ),
      floatingActionButton: data != null && (data.linked || data.manages)
          ? FloatingActionButton.extended(
              onPressed: _apply,
              backgroundColor: AppColors.accent,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Leave', style: TextStyle(fontWeight: FontWeight.w600)),
            )
          : null,
      body: SafeArea(
        top: false,
        child: LogoRefresh(
          onRefresh: _load,
          child: _body(data),
        ),
      ),
    );
  }

  Widget _body(LeaveOverview? data) {
    if (data == null && _loading) return const Center(child: LogoLoader());
    final children = <Widget>[
      if (_error != null) HrProblem(text: _error!, onRetry: _load),
      if (data != null && !data.linked) const HrProblem(text: "This login isn't linked to an employee in the ERP, so there is no leave to show. Ask HR to link it."),
      if (data != null && data.linked && data.applications.isEmpty)
        const HrEmpty(icon: Icons.event_busy_rounded, title: 'No leave applications', text: 'Leave you apply for appears here with its approval status'),
      if (data != null)
        for (final (i, a) in data.applications.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: FadeIn(
              delay: Duration(milliseconds: 40 * (i < 6 ? i : 6)),
              child: LeaveCard(application: a, busy: _busy.contains(a.id), onCancel: () => _cancel(a)),
            ),
          ),
    ];
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
      children: children,
    );
  }
}

/// An empty list: an icon, what is missing, and where it will come from.
class HrEmpty extends StatelessWidget {
  const HrEmpty({super.key, required this.icon, required this.title, required this.text});
  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 90),
      child: FadeIn(
        child: Column(children: [
          Container(
            width: 88,
            height: 88,
            decoration: const BoxDecoration(color: AppColors.accentSoft, shape: BoxShape.circle),
            child: Icon(icon, size: 40, color: AppColors.accent),
          ),
          const SizedBox(height: 18),
          Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink)),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(text, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.inkMuted, height: 1.4)),
          ),
        ]),
      ),
    );
  }
}

/// One application: type, status, dates, days, reason, where it waits, and Cancel while pending.
class LeaveCard extends StatelessWidget {
  const LeaveCard({super.key, required this.application, this.busy = false, this.onCancel});
  final LeaveApplication application;
  final bool busy;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final a = application;
    final color = leaveStatusColor(a.status);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(18), boxShadow: softShadow),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(child: Text(a.leaveType, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20)),
              child: Text(a.status, style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 12.5)),
            ),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            const Icon(Icons.date_range_rounded, size: 17, color: AppColors.inkMuted),
            const SizedBox(width: 6),
            Expanded(
              child: Text('${leaveRange(a.fromDate, a.toDate)}  ·  ${plural(a.days, 'day')}', style: const TextStyle(color: AppColors.inkSoft, fontWeight: FontWeight.w500)),
            ),
          ]),
          if (a.location.isNotEmpty) ...[
            const SizedBox(height: 4),
            Row(children: [
              const Icon(Icons.place_outlined, size: 17, color: AppColors.inkMuted),
              const SizedBox(width: 6),
              Expanded(child: Text(a.location, style: const TextStyle(color: AppColors.inkSoft))),
            ]),
          ],
          const SizedBox(height: 8),
          Text(a.reason, style: const TextStyle(color: AppColors.inkSoft, height: 1.35)),
          const SizedBox(height: 10),
          const Divider(),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(a.reference, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.inkMuted, letterSpacing: 0.2)),
                const SizedBox(height: 2),
                Text(_footnote(a), style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
              ]),
            ),
            if (a.canCancel && onCancel != null)
              busy
                  ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 20, height: 20, child: LogoLoader()))
                  : TextButton(
                      onPressed: onCancel,
                      style: TextButton.styleFrom(foregroundColor: AppColors.danger, minimumSize: const Size(44, 44)),
                      child: const Text('Cancel'),
                    ),
          ]),
        ],
      ),
    );
  }

  static String _footnote(LeaveApplication a) {
    final applied = 'Applied ${leaveDate(a.appliedAt.toUtc().add(const Duration(hours: 6)))}';
    if (a.status == 'Pending') return '$applied · ${a.stage}';
    final by = a.decidedBy == null || a.decidedBy!.isEmpty ? '' : ' by ${a.decidedBy}';
    return '$applied · ${a.status}$by';
  }
}

/// (i): each leave type's days remaining and taken this year, with the policy's notice and
/// document rules when [types] are given.
class LeaveBalanceSheet extends StatelessWidget {
  const LeaveBalanceSheet({super.key, required this.year, required this.balances, this.types = const [], this.who});
  final int year;
  final List<LeaveBalance> balances;
  final List<LeaveType> types;

  /// Whose balance it is, when not the login's own.
  final String? who;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Leave Balance', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
              const SizedBox(height: 2),
              Text(who == null ? '$year' : '$who · $year', style: const TextStyle(color: AppColors.inkMuted)),
              const SizedBox(height: 14),
              if (balances.isEmpty) Text(who == null ? 'No leave types are set for you yet. Ask HR.' : 'No leave types are set for this employee yet.', style: const TextStyle(color: AppColors.inkMuted)),
              for (final b in balances) ...[
                _BalanceRow(balance: b, rule: types.where((t) => t.name == b.leaveType).firstOrNull),
                const SizedBox(height: 10),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _BalanceRow extends StatelessWidget {
  const _BalanceRow({required this.balance, this.rule});
  final LeaveBalance balance;
  final LeaveType? rule;

  @override
  Widget build(BuildContext context) {
    final b = balance;
    final left = b.remaining;
    final share = b.quota == null || b.quota == 0 ? null : ((left ?? 0) / b.quota!).clamp(0.0, 1.0);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(color: AppColors.canvas, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(child: Text(b.leaveType, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink))),
            Text(left == null ? 'No limit' : '${left < 0 ? 0 : left} Remaining', style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.success)),
          ]),
          const SizedBox(height: 4),
          Row(children: [
            Expanded(
              child: Text(
                [
                  if (b.quota != null) '${b.quota} a year${b.carried > 0 ? ' (${b.carried} carried)' : ''}',
                  if (b.pending > 0) '${b.pending} pending',
                ].join(' · '),
                style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted),
              ),
            ),
            Text('${b.taken} Taken', style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.danger)),
          ]),
          if (_rules(rule) case final rules?) ...[
            const SizedBox(height: 4),
            Text(rules, style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
          ],
          if (share != null) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: share, minHeight: 6, color: AppColors.success, backgroundColor: AppColors.line),
            ),
          ],
        ],
      ),
    );
  }
}

/// "Apply 3 days ahead · Document needed after 2 days", or null without such rules.
String? _rules(LeaveType? t) {
  if (t == null) return null;
  final after = t.attachmentAfterDays;
  final parts = [
    if ((t.noticeDays ?? 0) > 0) 'Apply ${plural(t.noticeDays!, 'day')} ahead',
    if (after != null) after == 0 ? 'Document needed' : 'Document needed after ${plural(after, 'day')}',
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// A message above a list: information, or an error with Retry.
class HrProblem extends StatelessWidget {
  const HrProblem({super.key, required this.text, this.onRetry});
  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final color = onRetry == null ? AppColors.accent : AppColors.danger;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(12), border: Border.all(color: color.withValues(alpha: 0.18))),
      child: Row(children: [
        Icon(onRetry == null ? Icons.info_outline : Icons.error_outline, color: color, size: 20),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: TextStyle(color: color, height: 1.35))),
        if (onRetry != null) TextButton(onPressed: onRetry, style: TextButton.styleFrom(minimumSize: const Size(44, 44)), child: const Text('Retry')),
      ]),
    );
  }
}
