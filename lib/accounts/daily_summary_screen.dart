import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/quotation_screen.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'accounts_dashboard_screen.dart' show AccountsFilter, AccountsFilterSheet, AccountsKpi;
import 'daily_summary_api.dart';

/// Accounts › Daily Summary Report: Opening Balance, Sales & Purchase, Collection & Payment and
/// Closing Balance for an office and a period (default: the month so far).
class DailySummaryScreen extends StatefulWidget {
  const DailySummaryScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => DailySummaryScreen(auth: auth)));

  @override
  State<DailySummaryScreen> createState() => _DailySummaryScreenState();
}

class _DailySummaryScreenState extends State<DailySummaryScreen> {
  late final _api = DailySummaryApi(widget.auth.db, userId: widget.auth.user!.id);
  SalesScope? _scope;
  DailySummary? _data;
  late AccountsFilter _filter = (officeId: null, from: DateTime(_api.today.year, _api.today.month, 1), to: _api.today);
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final scope = _scope ?? await _api.scope();
      final data = await _api.load(scope, officeId: _filter.officeId, from: _filter.from, to: _filter.to);
      if (mounted) {
        setState(() {
          _scope = scope;
          _data = data;
        });
      }
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _openFilter() async {
    final scope = _scope;
    if (scope == null) return;
    final picked = await showModalBottomSheet<AccountsFilter>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => AccountsFilterSheet(scope: scope, initial: _filter, today: _api.today),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _filter = picked;
      _data = null;
    });
    await _load();
  }

  List<(String, double)> _balances(Balances b) => [('Balance', b.balance), ('Account Receivable', b.receivable), ('Accounts Payable', b.payable), ('Bank Balance', b.bank), ('Total Stock (Qty)', b.stockQty)];

  @override
  Widget build(BuildContext context) {
    final d = _data;
    final office = _scope?.offices.where((o) => o.id == _filter.officeId).firstOrNull?.name;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              QuotationHeader(
                title: 'Daily Summary Report',
                trailing: IconButton(tooltip: 'Filter', onPressed: _openFilter, icon: const Icon(Icons.filter_list_rounded, color: AppColors.accent, size: 28)),
              ),
              Expanded(
                child: d == null && _error == null
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _load,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(16, 14, 16, 32 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
                            if (office != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text('Office: $office', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft))),
                            if (d != null) ...[
                              AccountsKpi(title: 'Opening Balance', subtitle: quotationDate(d.from), cells: _balances(d.opening)),
                              AccountsKpi(
                                title: 'Sales & Purchase',
                                subtitle: '${quotationDate(d.from)} to ${quotationDate(d.to)}',
                                cells: [
                                  ('Purchase in Cash', d.purchaseCash),
                                  ('Purchase in Credit', d.purchaseCredit),
                                  ('Purchase Return', d.purchaseReturn),
                                  ('Sales in Cash', d.salesCash),
                                  ('Sales in Credit', d.salesCredit),
                                  ('Sales Return', d.salesReturn),
                                ],
                              ),
                              AccountsKpi(
                                title: 'Collection & Payment',
                                subtitle: '${quotationDate(d.from)} to ${quotationDate(d.to)}',
                                cells: [('Sales Collection', d.salesCollection), ('Other Collection', d.otherCollection), ('Purchase Payment', d.purchasePayment), ('Other Payment', d.otherPayment)],
                              ),
                              AccountsKpi(title: 'Closing Balance', subtitle: quotationDate(d.to), cells: _balances(d.closing)),
                            ],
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
}
