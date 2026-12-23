import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../approvals/approval_details_screen.dart';
import '../approvals/approval_engine.dart' show ApprovalException;
import '../auth/auth_service.dart';
import '../core/theme.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'leave_screen.dart' show HrEmpty, HrProblem;
import 'pending_approval_api.dart';
import 'hr_style.dart';
import '../core/app_icons.dart';

/// HR › Pending Approval: a tab for each kind of HR application (Attendance Register, Leave,
/// Movement, Attendance, Overtime, Salary Sheet) with what waits and on whom. A card opens it to
/// approve or reject.
class PendingApprovalScreen extends StatefulWidget {
  const PendingApprovalScreen({super.key, required this.auth, this.api});
  final AuthService auth;

  /// For tests.
  final PendingApprovalApi? api;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PendingApprovalScreen(auth: auth)));

  @override
  State<PendingApprovalScreen> createState() => _PendingApprovalScreenState();
}

class _PendingApprovalScreenState extends State<PendingApprovalScreen> with SingleTickerProviderStateMixin {
  late final _api = widget.api ?? PendingApprovalApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.employeeName ?? widget.auth.user!.name);
  late final _tabs = TabController(length: pendingTabs.length, vsync: this)..addListener(_changed);
  final _cards = <int, List<PendingCard>>{};
  final _errors = <int, String>{};
  final _loading = <int>{};

  @override
  void initState() {
    super.initState();
    _load(0);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _changed() {
    if (!_tabs.indexIsChanging && !_cards.containsKey(_tabs.index) && !_loading.contains(_tabs.index)) _load(_tabs.index);
    setState(() {});
  }

  Future<void> _load(int tab) async {
    setState(() {
      _loading.add(tab);
      _errors.remove(tab);
    });
    try {
      final cards = await _api.load(tab);
      if (mounted) setState(() => _cards[tab] = cards);
    } on ApprovalException catch (e) {
      if (mounted) setState(() => _errors[tab] = e.message);
    } finally {
      if (mounted) setState(() => _loading.remove(tab));
    }
  }

  Future<void> _open(int tab, PendingCard c) async {
    final done = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => ApprovalDetailsScreen(api: _api.approvals, item: c.item, title: pendingTabs[tab].$1)));
    if (done == null || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(done)));
    _load(tab);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.dark,
          child: HrCanvas(
            child: SafeArea(
              top: false,
              bottom: false,
              child: Column(children: [
                const HrHeader(title: 'Pending Approval'),
                Container(
                  decoration: const BoxDecoration(color: Colors.white, border: Border(bottom: BorderSide(color: hrLine))),
                  child: TabBar(
                    controller: _tabs,
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    labelColor: AppColors.accent,
                    unselectedLabelColor: AppColors.inkSoft,
                    indicatorColor: AppColors.accent,
                    labelStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                    unselectedLabelStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
                    tabs: [
                      for (final (label, _) in pendingTabs)
                        Tab(
                          height: 52,
                          child: Row(mainAxisSize: MainAxisSize.min, children: [AppIcon(_tabIcons[label] ?? label, fallback: Icons.pending_actions_rounded, size: 24), const SizedBox(width: 8), Text(label)]),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: TabBarView(
                    controller: _tabs,
                    children: [for (var i = 0; i < pendingTabs.length; i++) _list(i)],
                  ),
                ),
              ]),
            ),
          ),
        ),
      );

  Widget _list(int tab) {
    final cards = _cards[tab];
    if (cards == null && _errors[tab] == null) return const Center(child: LogoLoader());
    return LogoRefresh(
      onRefresh: () => _load(tab),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          if (_errors[tab] != null) HrProblem(text: _errors[tab]!, onRetry: () => _load(tab)),
          if (cards != null && cards.isEmpty) const HrEmpty(icon: Icons.inbox_rounded, title: 'Nothing pending', text: 'Requests of this type waiting for approval appear here.'),
          for (final c in cards ?? const <PendingCard>[])
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: PendingApprovalCard(card: c, onTap: () => _open(tab, c)),
            ),
        ],
      ),
    );
  }
}

/// The app's icon for each kind of application.
const _tabIcons = {
  'Attendance Register': 'Attendance Register Device',
  'Leave': 'Leave Application',
  'Movement': 'Movement Application',
  'Attendance': 'Employee Attendance',
};

/// One application: who, their role, its details and whom it waits on.
class PendingApprovalCard extends StatelessWidget {
  const PendingApprovalCard({super.key, required this.card, this.onTap});
  final PendingCard card;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), border: Border.all(color: AppColors.line)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Text(card.title, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600, color: AppColors.ink))),
                if (card.item.canDecide) const Icon(Icons.chevron_right_rounded, color: AppColors.inkMuted),
              ]),
              if (card.code != null) Text(card.code!, style: const TextStyle(color: AppColors.inkSoft)),
              if (card.role != null && card.role!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(card.role!, style: const TextStyle(color: AppColors.inkSoft)),
              ],
              const SizedBox(height: 4),
              for (final (label, value) in card.facts)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SizedBox(width: 120, child: Text(label, style: const TextStyle(fontSize: 15, color: AppColors.inkMuted))),
                    Expanded(child: Text(value, textAlign: TextAlign.end, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink))),
                  ]),
                ),
            ]),
          ),
        ),
      );
}
