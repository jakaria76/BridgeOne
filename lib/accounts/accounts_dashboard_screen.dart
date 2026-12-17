import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'accounts_dashboard_api.dart';

String _m(double v) => taka(v).replaceFirst('৳ ', '');

String _ratio(double v) => v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');

typedef AccountsFilter = ({String? officeId, DateTime from, DateTime to});

/// Accounts › Accounts Dashboard: Account Balance, Cash & Equivalent, Income & Expense,
/// Cashflow, Financial Ratio Analysis and Monthly Statistics; a filter by office and dates.
class AccountsDashboardScreen extends StatefulWidget {
  const AccountsDashboardScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => AccountsDashboardScreen(auth: auth)));

  @override
  State<AccountsDashboardScreen> createState() => _AccountsDashboardScreenState();
}

class _AccountsDashboardScreenState extends State<AccountsDashboardScreen> {
  late final _api = AccountsDashboardApi(widget.auth.db, userId: widget.auth.user!.id);
  SalesScope? _scope;
  AccountsDashboard? _data;
  List<int> _years = const [];
  late AccountsFilter _filter = (officeId: null, from: DateTime(_api.today.year, _api.today.month, 1), to: _api.today);
  int? _year;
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
      final years = _years.isEmpty ? await _api.years(scope) : _years;
      final data = await _api.load(scope, officeId: _filter.officeId, from: _filter.from, to: _filter.to, year: _year);
      if (mounted) {
        setState(() {
          _scope = scope;
          _years = years;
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

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              QuotationHeader(
                title: 'Accounts Dashboard',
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
                            if (d != null) ..._body(d),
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

  List<Widget> _body(AccountsDashboard d) {
    final asOn = 'As on ${quotationDate(d.to)}';
    final period = '${quotationDate(d.from)} to ${quotationDate(d.to)}';
    final office = _scope?.offices.where((o) => o.id == _filter.officeId).firstOrNull?.name;
    return [
      if (office != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text('Office: $office', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft))),
      AccountsKpi(title: 'Account Balance', subtitle: asOn, cells: [('Accounts Payable', d.payable), ('Accounts Receivable', d.receivable)]),
      AccountsKpi(title: 'Cash & Equivalent', subtitle: asOn, cells: [('Cash In Hand', d.cashInHand), ('Cash At Bank', d.cashAtBank)]),
      AccountsKpi(title: 'Income & Expense', subtitle: period, cells: [('Income', d.income), ('Total Expense', -d.expense), ('Cash In Hand', d.periodCashInHand), ('Cash At Bank', d.periodCashAtBank)]),
      AccountsKpi(title: 'Cashflow', subtitle: period, cells: [('Opening', d.opening), ('Receive', d.receive), ('Payments', d.payments), ('Closing', d.closing)]),
      _Card(
        title: 'Financial Ratio Analysis',
        subtitle: period,
        child: Column(children: [
          for (final (i, r) in d.ratios.indexed)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(border: i == d.ratios.length - 1 ? null : const Border(bottom: BorderSide(color: Color(0xFFE6EAF4)))),
              child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                SizedBox(width: 40, child: Text(r.sl, style: const TextStyle(fontSize: 13, color: AppColors.inkSoft))),
                Expanded(child: Text(r.name, style: TextStyle(fontSize: 15, fontWeight: r.header ? FontWeight.w600 : FontWeight.w400, color: AppColors.ink))),
                const SizedBox(width: 8),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(_ratio(r.value), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink)),
                  Text(r.header ? 'Std' : 'Std ${r.std} · ${r.metric}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                ]),
              ]),
            ),
          const SizedBox(height: 6),
          const Text('1.01–3.01 as the ERP works them out; 3.02–4.06 use the usual formulas on the same balances (days = days in the period).', style: TextStyle(fontSize: 11.5, color: AppColors.inkMuted)),
        ]),
      ),
      _Card(
        title: 'Monthly Statistics',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          DropdownButtonFormField<int>(
            initialValue: _year ?? d.year,
            decoration: salesFieldDecoration('Year'),
            items: [for (final y in {..._years, d.year}.toList()..sort((a, b) => b.compareTo(a))) DropdownMenuItem(value: y, child: Text('$y'))],
            onChanged: (v) {
              setState(() => _year = v);
              _load();
            },
          ),
          const SizedBox(height: 14),
          const Row(children: [
            _Dot(Color(0xFF2563EB)),
            SizedBox(width: 6),
            Text('Income', style: TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            SizedBox(width: 18),
            _Dot(Color(0xFF7C3AED)),
            SizedBox(width: 6),
            Text('Expense', style: TextStyle(fontSize: 14, color: AppColors.inkSoft)),
          ]),
          const SizedBox(height: 8),
          ..._monthly(d),
        ]),
      ),
    ];
  }

  List<Widget> _monthly(AccountsDashboard d) {
    final maxIncome = d.monthly.fold(0.0, (m, r) => r.income > m ? r.income : m);
    final maxExpense = d.monthly.fold(0.0, (m, r) => r.expense > m ? r.expense : m);
    Widget bar(double v, double max, Color c) => ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(value: max > 0 ? (v / max).clamp(0, 1).toDouble() : 0, minHeight: 9, color: c, backgroundColor: const Color(0xFFE8EDF7)),
        );
    return [
      for (final r in d.monthly)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            SizedBox(width: 40, child: Text(r.month, style: const TextStyle(fontSize: 14, color: AppColors.inkSoft))),
            Expanded(child: Column(children: [bar(r.income, maxIncome, const Color(0xFF2563EB)), const SizedBox(height: 8), bar(r.expense, maxExpense, const Color(0xFF7C3AED))])),
            const SizedBox(width: 12),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(_m(r.income), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
              Text(_m(r.expense > 0 ? -r.expense : 0), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
            ]),
          ]),
        ),
    ];
  }
}

class _Dot extends StatelessWidget {
  const _Dot(this.color);
  final Color color;

  @override
  Widget build(BuildContext context) => Container(width: 12, height: 12, decoration: BoxDecoration(color: color, shape: BoxShape.circle));
}

class _Card extends StatelessWidget {
  const _Card({required this.title, this.subtitle, required this.child});
  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: const LinearGradient(colors: [Colors.white, Color(0xFFE8EEFC)], begin: Alignment.topCenter, end: Alignment.bottomCenter),
          boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink)),
          if (subtitle != null) Text(subtitle!, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
          const SizedBox(height: 10),
          child,
        ]),
      );
}

class AccountsKpi extends StatelessWidget {
  const AccountsKpi({super.key, required this.title, required this.subtitle, required this.cells});
  final String title, subtitle;
  final List<(String, double)> cells;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24), boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))]),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), gradient: const LinearGradient(colors: [Color(0xFFF4F7FE), Color(0xFFDDE6FA)], begin: Alignment.topLeft, end: Alignment.bottomRight)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.ink)),
            Text(subtitle, style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(14)),
              child: Column(children: [
                for (var i = 0; i < cells.length; i += 2)
                  Padding(
                    padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
                    child: Row(children: [
                      for (final c in cells.skip(i).take(2))
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(c.$1, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
                            FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(_m(c.$2), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
                          ]),
                        ),
                    ]),
                  ),
              ]),
            ),
          ]),
        ),
      );
}

class AccountsFilterSheet extends StatefulWidget {
  const AccountsFilterSheet({super.key, required this.scope, required this.initial, required this.today});
  final SalesScope scope;
  final AccountsFilter initial;
  final DateTime today;

  @override
  State<AccountsFilterSheet> createState() => _AccountsFilterSheetState();
}

class _AccountsFilterSheetState extends State<AccountsFilterSheet> {
  late String? _office = widget.initial.officeId;
  late DateTime _from = widget.initial.from, _to = widget.initial.to;

  @override
  Widget build(BuildContext context) {
    Widget date(String label, DateTime v, ValueChanged<DateTime> set) => SalesTapField(
          label: label,
          value: orderDate(v),
          icon: Icons.calendar_month_rounded,
          onTap: () async {
            final p = await showDatePicker(context: context, initialDate: v, firstDate: DateTime(2020), lastDate: DateTime(widget.today.year + 2), helpText: label);
            if (p != null) setState(() => set(p));
          },
        );
    return Padding(
      padding: EdgeInsets.fromLTRB(18, 10, 18, 18 + MediaQuery.paddingOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(4)))),
        Row(children: [
          const Expanded(child: Text('Filter', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink))),
          IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
        ]),
        DropdownButtonFormField<String?>(
          initialValue: _office,
          isExpanded: true,
          decoration: salesFieldDecoration('Office'),
          items: [const DropdownMenuItem<String?>(value: null, child: Text('All')), for (final o in widget.scope.offices) DropdownMenuItem<String?>(value: o.id, child: Text(o.name, overflow: TextOverflow.ellipsis))],
          onChanged: (v) => setState(() => _office = v),
        ),
        const SizedBox(height: 12),
        date('From Date', _from, (v) => _from = v),
        const SizedBox(height: 12),
        date('To Date', _to, (v) => _to = v),
        const SizedBox(height: 18),
        Row(children: [
          Expanded(
            child: OutlinedButton(
              onPressed: () => Navigator.pop<AccountsFilter>(context, (officeId: null, from: DateTime(widget.today.year, widget.today.month, 1), to: widget.today)),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
              child: const Text('Reset'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton(
              onPressed: () {
                if (_to.isBefore(_from)) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('From Date must be on or before To Date.')));
                  return;
                }
                Navigator.pop<AccountsFilter>(context, (officeId: _office, from: _from, to: _to));
              },
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
              child: const Text('View'),
            ),
          ),
        ]),
      ]),
    );
  }
}
