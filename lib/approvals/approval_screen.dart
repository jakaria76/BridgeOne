import 'package:flutter/material.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../hr/leave_screen.dart' show HrProblem;
import 'approval_api.dart';
import 'approval_details_screen.dart';
import 'approval_engine.dart';
import 'approval_sources.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';

const _gradient = LinearGradient(colors: [Color(0xFF3B4FD8), Color(0xFF6D3FE0)]);

const _blue = Color(0xFF2F80ED);
const _paleBlue = Color(0xFFE3F0FD);

/// A category's name, module and icon on the cards.
String approvalTitle(ApprovalSource s) => s.id == 'purchase-order' ? 'Purchase Order Local' : s.label;

String approvalModule(ApprovalSource s) => switch (s.module) {
  'HR & Payroll' => 'HR',
  'Accounts' => 'Account',
  final m => m,
};

IconData approvalIcon(ApprovalSource s) => switch (s.id) {
  'purchase-order' || 'asset-purchase-order' => Icons.fact_check_outlined,
  'purchase-requisition' || 'asset-requisition' || 'store-requisition' => Icons.request_quote_outlined,
  'goods-receipt' => Icons.inventory_outlined,
  'purchase-return' || 'sales-return' => Icons.assignment_return_outlined,
  'supplier-bill' || 'supplier-payment' || 'salary-sheet' || 'expense' => Icons.payments_outlined,
  'sales-order' => Icons.shopping_cart_outlined,
  'stock-adjustment' || 'rtm-stock-adjustment' => Icons.tune_rounded,
  'transfer-request' || 'asset-transfer' || 'rtm-stock-transfer' || 'rtm-layer-transfer' || 'fund-transfer' => Icons.swap_horiz_rounded,
  'item-conversion' => Icons.cached_rounded,
  'production-order' => Icons.factory_outlined,
  'journal-voucher' => Icons.receipt_outlined,
  'budget' => Icons.account_balance_wallet_outlined,
  'attendance-location' => Icons.my_location_rounded,
  'attendance-device' => Icons.important_devices_rounded,
  'employee-leave' => Icons.directions_walk_rounded,
  'employee-movement' => Icons.directions_run_rounded,
  'employee-attendance' => Icons.event_available_outlined,
  'overtime' => Icons.more_time_rounded,
  'bonus' => Icons.card_giftcard_rounded,
  'salary-increment' => Icons.trending_up_rounded,
  'rtm-outlet' => Icons.storefront_outlined,
  'rtm-tour-plan' => Icons.map_outlined,
  _ => s.module == 'Asset Management' ? Icons.domain_outlined : Icons.description_outlined,
};

/// Approvals › Multi-layer approvals: every category this login approves in and how many
/// documents are pending in it (0 when none).
/// Private counts what waits for this login's decision; Public counts everything the login's
/// approval layers hold. A category opens its documents.
class MultiLayerApprovalScreen extends StatefulWidget {
  const MultiLayerApprovalScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => MultiLayerApprovalScreen(auth: auth)));

  @override
  State<MultiLayerApprovalScreen> createState() => _MultiLayerApprovalScreenState();
}

class _MultiLayerApprovalScreenState extends State<MultiLayerApprovalScreen> {
  late final _api = ApprovalApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name);
  ApprovalView _view = ApprovalView.private;
  List<ApprovalSource> _categories = const [];
  List<ApprovalItem>? _items;
  String? _error;
  int _ticket = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ticket = ++_ticket;
    setState(() => _error = null);
    try {
      final list = _api.list(_view), cards = _api.categories();
      await Future.wait([list, cards]);
      final items = await list, categories = await cards;
      if (!mounted || ticket != _ticket) return;
      setState(() {
        _items = items;
        _categories = categories;
      });
    } on ApprovalException catch (e) {
      if (mounted && ticket == _ticket) setState(() => _error = e.message);
    } catch (_) {
      if (mounted && ticket == _ticket) setState(() => _error = 'Could not load approvals. Check your connection.');
    }
  }

  void _switch(bool public) {
    setState(() {
      _view = public ? ApprovalView.public : ApprovalView.private;
      _items = null;
    });
    _load();
  }

  Future<void> _open(ApprovalSource source, List<ApprovalItem> items) async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ApprovalCategoryScreen(api: _api, view: _view, source: source, items: items)));
    if (changed != true || !mounted) return;
    setState(() => _items = null);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final groups = {
      for (final s in approvalSources) s: [for (final i in items ?? const <ApprovalItem>[]) if (i.source.id == s.id) i],
    }..removeWhere((s, v) => items == null || (v.isEmpty && !_categories.contains(s)));
    return _ApprovalPage(
      title: 'Multi Layer Approval',
      trailing: _ViewSwitch(public: _view == ApprovalView.public, onChanged: _switch),
      loading: items == null && _error == null,
      onRefresh: _load,
      children: [
        if (_error != null) HrProblem(text: _error!, onRetry: _load),
        if (items != null && groups.isEmpty) _Empty(view: _view),
        // Those with pending documents on top, the empty ones below.
        for (final g in [...groups.entries.where((g) => g.value.isNotEmpty), ...groups.entries.where((g) => g.value.isEmpty)])
          _CategoryCard(source: g.key, count: g.value.length, onTap: () => _open(g.key, g.value)),
      ],
    );
  }
}

/// One category's pending documents; pops true when something was decided.
class ApprovalCategoryScreen extends StatefulWidget {
  const ApprovalCategoryScreen({super.key, required this.api, required this.view, required this.source, required this.items});
  final ApprovalApi api;
  final ApprovalView view;
  final ApprovalSource source;
  final List<ApprovalItem> items;

  @override
  State<ApprovalCategoryScreen> createState() => _ApprovalCategoryScreenState();
}

class _ApprovalCategoryScreenState extends State<ApprovalCategoryScreen> {
  late List<ApprovalItem>? _items = widget.items;
  String? _error;
  bool _changed = false;

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final items = await widget.api.list(widget.view, only: widget.source);
      if (mounted) setState(() => _items = items);
    } on ApprovalException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load approvals. Check your connection.');
    }
  }

  Future<void> _openItem(ApprovalItem item) async {
    final done = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => ApprovalDetailsScreen(api: widget.api, item: item, title: approvalTitle(widget.source))));
    if (done == null || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(done)));
    setState(() {
      _changed = true;
      _items = null;
    });
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return PopScope<bool>(
      canPop: !_changed,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) Navigator.of(context).pop(true);
      },
      child: _ApprovalPage(
        title: '${approvalTitle(widget.source)} Approval',
        loading: items == null && _error == null,
        onRefresh: _load,
        children: [
          if (_error != null) HrProblem(text: _error!, onRetry: _load),
          if (items != null && items.isEmpty) _Empty(view: widget.view),
          if (items != null && items.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10, left: 4),
              child: Text('${items.length} ${items.length == 1 ? 'document' : 'documents'} ${widget.view == ApprovalView.private ? 'waiting for you' : 'pending in your layers'}', style: const TextStyle(color: AppColors.inkMuted, fontSize: 13.5)),
            ),
          for (final i in items ?? const <ApprovalItem>[])
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: ApprovalCard(item: i, public: widget.view == ApprovalView.public, onTap: () => _openItem(i)),
            ),
        ],
      ),
    );
  }
}

/// Back, title and [trailing] over a list that pulls to refresh.
class _ApprovalPage extends StatelessWidget {
  const _ApprovalPage({required this.title, required this.loading, required this.onRefresh, required this.children, this.trailing});
  final String title;
  final Widget? trailing;
  final bool loading;
  final Future<void> Function() onRefresh;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SoftBackground(
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 14, 8),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Back',
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        title,
                        style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w500, color: AppColors.ink),
                      ),
                    ),
                  ),
                  if (trailing != null) ...[const SizedBox(width: 8), trailing!],
                ],
              ),
            ),
            Expanded(
              child: loading
                  ? const Center(child: LogoLoader())
                  : LogoRefresh(
                      onRefresh: onRefresh,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(16, 12, 16, 32 + MediaQuery.paddingOf(context).bottom),
                        children: children,
                      ),
                    ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _CategoryCard extends StatelessWidget {
  const _CategoryCard({required this.source, required this.count, required this.onTap});
  final ApprovalSource source;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(20),
      color: _blue,
      boxShadow: const [BoxShadow(color: Color(0x1A1E1B4B), blurRadius: 12, offset: Offset(0, 5))],
    ),
    padding: const EdgeInsets.only(left: 4),
    child: Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: _paleBlue,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [BoxShadow(color: _blue.withValues(alpha: 0.18), blurRadius: 8, offset: const Offset(0, 3))],
                ),
                child: Icon(approvalIcon(source), color: _blue, size: 26),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      approvalTitle(source),
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink),
                    ),
                    const SizedBox(height: 3),
                    Text(approvalModule(source), style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted)),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Container(
                constraints: const BoxConstraints(minWidth: 42, minHeight: 42),
                padding: const EdgeInsets.symmetric(horizontal: 9),
                decoration: BoxDecoration(color: count == 0 ? AppColors.canvas : _paleBlue, borderRadius: BorderRadius.circular(21)),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Text(
                    count >= ApprovalApi.perSource ? '${ApprovalApi.perSource - 1}+' : '$count',
                    key: Key('approval-count-${source.id}'),
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: count == 0 ? AppColors.inkMuted : _blue),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Private (off) or Public (on).
class _ViewSwitch extends StatelessWidget {
  const _ViewSwitch({required this.public, required this.onChanged});
  final bool public;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    elevation: 2,
    shadowColor: const Color(0x331E1B4B),
    borderRadius: BorderRadius.circular(24),
    clipBehavior: Clip.antiAlias,
    child: MergeSemantics(
      child: InkWell(
        onTap: () => onChanged(!public),
        child: Padding(
          padding: const EdgeInsets.only(left: 8, right: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 40,
                height: 44,
                child: FittedBox(
                  child: Switch(key: const Key('approval-view'), value: public, activeThumbColor: Colors.white, activeTrackColor: _blue, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap, onChanged: onChanged),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                public ? 'Public' : 'Private',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: public ? _blue : AppColors.inkMuted),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty({required this.view});
  final ApprovalView view;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 12),
    child: Column(
      children: [
        Container(
          width: 74,
          height: 74,
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(22), gradient: _gradient),
          child: const Icon(Icons.verified_outlined, size: 36, color: Colors.white),
        ),
        const SizedBox(height: 14),
        Text(
          view == ApprovalView.private ? 'No approvals assigned to you' : 'Nothing pending in your layers',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.ink),
        ),
        const SizedBox(height: 6),
        Text(
          view == ApprovalView.private ? 'Documents that reach your approval layer will be listed here. Switch to Public to see what the whole layer is holding.' : 'Documents waiting in the approval layers you belong to will be listed here.',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 14, color: AppColors.inkMuted, height: 1.4),
        ),
      ],
    ),
  );
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "Dec 07, 2026".
String _listDate(DateTime d) => '${_months[d.month - 1]} ${d.day.toString().padLeft(2, '0')}, ${d.year}';

/// A pending document: its number and date, who made it and how it is approved, and its amount.
class ApprovalCard extends StatelessWidget {
  const ApprovalCard({super.key, required this.item, required this.public, this.onTap});
  final ApprovalItem item;
  final bool public;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final i = item;
    final about = [?i.createdBy, ?approvalOrderText(i.stage.approvalOrder)].join(' · ');
    const small = TextStyle(fontSize: 13, color: AppColors.inkMuted);
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 10, offset: Offset(0, 4))],
      ),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 12, 14, 12),
            child: Row(
              children: [
                Container(
                  width: 4,
                  height: 44,
                  decoration: BoxDecoration(color: const Color(0xFFF5B31B), borderRadius: BorderRadius.circular(2)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              i.reference,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(_listDate(dhaka(i.createdAt)), style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
                        ],
                      ),
                      if (about.isNotEmpty) ...[const SizedBox(height: 4), Text(about, style: small)],
                      if (i.stageText != null) ...[const SizedBox(height: 4), Text(i.stageText!, style: small)],
                      if (public && i.waitingNames.isNotEmpty) ...[const SizedBox(height: 4), Text('Waiting for ${i.waitingNames.join(', ')}', style: small)],
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              i.amount == null ? '' : taka(i.amount!),
                              style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink),
                            ),
                          ),
                          const Text(
                            'Pending',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFFB45309)),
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
    );
  }
}
