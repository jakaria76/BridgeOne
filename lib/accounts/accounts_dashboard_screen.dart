import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart';
import '../widgets/animated_logo.dart';
import '../widgets/dash_kit.dart';
import '../widgets/page_style.dart';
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
      backgroundColor: pageCanvas,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: Column(children: [
          PageHeader(
            title: 'Accounts Dashboard',
            trailing: IconButton(
              tooltip: 'Filter',
              onPressed: _openFilter,
              style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
              icon: const Icon(Icons.tune_rounded, color: AppColors.accent, size: 24),
            ),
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
    );
  }

  List<Widget> _body(AccountsDashboard d) {
    final asOn = 'As on ${quotationDate(d.to)}';
    final period = '${quotationDate(d.from)} to ${quotationDate(d.to)}';
    final office = _scope?.offices.where((o) => o.id == _filter.officeId).firstOrNull?.name;
    final net = d.income - d.expense;
    return [
      DashFilterChip(text: office == null ? period : '$office · $period', onTap: _openFilter),
      DashHero(
        label: 'Cash & Equivalent',
        caption: asOn,
        value: _m(d.cashInHand + d.cashAtBank),
        icon: Icons.account_balance_wallet_rounded,
        stats: [('Cash In Hand', _m(d.cashInHand)), ('Cash At Bank', _m(d.cashAtBank))],
      ),
      DashHeading('Account Balance', caption: asOn),
      DashGrid(children: [
        DashStat(label: 'Accounts Receivable', value: _m(d.receivable), icon: Icons.call_received_rounded, color: dashGreen, note: 'Customers owe'),
        DashStat(label: 'Accounts Payable', value: _m(d.payable), icon: Icons.call_made_rounded, color: dashRed, note: 'We owe'),
      ]),
      DashHeading('Income & Expense', caption: period),
      DashGrid(children: [
        DashStat(label: 'Income', value: _m(d.income), icon: Icons.trending_up_rounded, color: dashGreen),
        DashStat(label: 'Total Expense', value: _m(-d.expense), icon: Icons.trending_down_rounded, color: dashRed),
        DashStat(label: 'Cash In Hand', value: _m(d.periodCashInHand), icon: Icons.payments_rounded, color: dashAmber, note: 'Moved this period'),
        DashStat(label: 'Cash At Bank', value: _m(d.periodCashAtBank), icon: Icons.account_balance_rounded, color: dashBlue, note: 'Moved this period'),
      ]),
      DashSection(
        title: 'Cashflow',
        subtitle: period,
        icon: Icons.swap_vert_rounded,
        color: dashTeal,
        child: Column(children: [
          _FlowRow(label: 'Opening', value: d.opening, icon: Icons.flag_outlined, color: dashMuted),
          _FlowRow(label: 'Receive', value: d.receive, icon: Icons.add_rounded, color: dashGreen),
          _FlowRow(label: 'Payments', value: d.payments, icon: Icons.remove_rounded, color: dashRed),
          const Divider(height: 14, color: pageLine),
          _FlowRow(label: 'Closing', value: d.closing, icon: Icons.drag_handle_rounded, color: dashBlue, bold: true),
        ]),
      ),
      DashSection(
        title: 'Net Result',
        subtitle: 'Income less total expense',
        icon: net >= 0 ? Icons.thumb_up_alt_outlined : Icons.warning_amber_rounded,
        color: net >= 0 ? dashGreen : dashRed,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(_m(net), style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: net >= 0 ? dashGreen : dashRed)),
          const SizedBox(height: 10),
          DashStackBar(parts: [(d.income, dashGreen), (d.expense, dashRed)]),
          const SizedBox(height: 8),
          const Wrap(spacing: 16, children: [DashDot(dashGreen, 'Income'), DashDot(dashRed, 'Expense')]),
        ]),
      ),
      DashSection(
        title: 'Financial Ratio Analysis',
        subtitle: period,
        icon: Icons.analytics_outlined,
        color: dashViolet,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, r) in d.ratios.indexed)
            if (r.header)
              Container(
                margin: EdgeInsets.only(top: i == 0 ? 0 : 12, bottom: 4),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(color: const Color(0xFFF4F6FB), borderRadius: BorderRadius.circular(10)),
                child: Text('${r.sl}  ${r.name}', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(children: [
                  SizedBox(width: 38, child: Text(r.sl, style: const TextStyle(fontSize: 12.5, color: dashMuted))),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(r.name, style: const TextStyle(fontSize: 14.5, color: AppColors.ink)),
                      Text('Std ${r.std} · ${r.metric}', style: const TextStyle(fontSize: 12, color: dashMuted)),
                    ]),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    constraints: const BoxConstraints(minWidth: 56),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(color: dashViolet.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(10)),
                    child: Text(_ratio(r.value), textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink)),
                  ),
                ]),
              ),
          const SizedBox(height: 8),
          const Text('1.01–3.01 as the ERP works them out; 3.02–4.06 use the usual formulas on the same balances (days = days in the period).', style: TextStyle(fontSize: 11.5, color: AppColors.inkMuted)),
        ]),
      ),
      DashSection(
        title: 'Monthly Statistics',
        subtitle: 'Income and expense by month',
        icon: Icons.bar_chart_rounded,
        trailing: PopupMenuButton<int>(
          tooltip: 'Year',
          initialValue: _year ?? d.year,
          onSelected: (v) {
            setState(() => _year = v);
            _load();
          },
          itemBuilder: (_) => [for (final y in {..._years, d.year}.toList()..sort((a, b) => b.compareTo(a))) PopupMenuItem(value: y, child: Text('$y'))],
          child: Container(
            constraints: const BoxConstraints(minHeight: 36),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), border: Border.all(color: pageLine)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text('${_year ?? d.year}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.ink)),
              const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: dashMuted),
            ]),
          ),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Wrap(spacing: 16, children: [DashDot(dashBlue, 'Income'), DashDot(dashViolet, 'Expense')]),
          const SizedBox(height: 12),
          _MonthChart(rows: d.monthly),
          const SizedBox(height: 10),
          ..._monthly(d),
        ]),
      ),
    ];
  }

  /// The months with any figure, as rows: month, income and expense.
  List<Widget> _monthly(AccountsDashboard d) {
    final rows = [for (final r in d.monthly) if (r.income != 0 || r.expense != 0) r];
    if (rows.isEmpty) return const [DashEmpty('No income or expense in this year')];
    return [
      const Padding(
        padding: EdgeInsets.only(bottom: 4),
        child: Row(children: [
          Expanded(child: Text('Month', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: dashMuted))),
          Expanded(child: Text('Income', textAlign: TextAlign.end, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: dashMuted))),
          Expanded(child: Text('Expense', textAlign: TextAlign.end, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: dashMuted))),
        ]),
      ),
      for (final r in rows)
        Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: pageLine))),
          child: Row(children: [
            Expanded(child: Text(r.month, style: const TextStyle(fontSize: 14, color: AppColors.ink))),
            Expanded(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: Text(_m(r.income), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.ink)))),
            Expanded(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: Text(_m(r.expense > 0 ? -r.expense : 0), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.ink)))),
          ]),
        ),
    ];
  }
}

/// A step of the cashflow: a sign, its name and the amount.
class _FlowRow extends StatelessWidget {
  const _FlowRow({required this.label, required this.value, required this.icon, required this.color, this.bold = false});
  final String label;
  final double value;
  final IconData icon;
  final Color color;
  final bool bold;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(color: color.withValues(alpha: 0.10), shape: BoxShape.circle),
            child: Icon(icon, size: 16, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(label, style: TextStyle(fontSize: 14.5, fontWeight: bold ? FontWeight.w700 : FontWeight.w500, color: AppColors.ink))),
          Text(_m(value), style: TextStyle(fontSize: bold ? 16 : 15, fontWeight: bold ? FontWeight.w800 : FontWeight.w600, color: AppColors.ink)),
        ]),
      );
}

/// Twelve months side by side: an income and an expense bar each.
class _MonthChart extends StatelessWidget {
  const _MonthChart({required this.rows});
  final List<({String month, double income, double expense})> rows;

  @override
  Widget build(BuildContext context) {
    final most = rows.fold(0.0, (m, r) => [m, r.income.abs(), r.expense.abs()].reduce((a, b) => a > b ? a : b));
    Widget bar(double v, Color c) => Container(
          width: 7,
          height: most > 0 ? 2 + 98 * (v.abs() / most) : 2,
          decoration: BoxDecoration(color: c, borderRadius: const BorderRadius.vertical(top: Radius.circular(3))),
        );
    return SizedBox(
      height: 124,
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (final r in rows)
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
              Row(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [bar(r.income, dashBlue), const SizedBox(width: 2), bar(r.expense, dashViolet)]),
              const SizedBox(height: 6),
              FittedBox(child: Text(r.month.length > 3 ? r.month.substring(0, 3) : r.month, style: const TextStyle(fontSize: 10.5, color: dashMuted))),
            ]),
          ),
      ]),
    );
  }
}

class AccountsKpi extends StatelessWidget {
  const AccountsKpi({super.key, required this.title, required this.subtitle, required this.cells});
  final String title, subtitle;
  final List<(String, double)> cells;

  @override
  Widget build(BuildContext context) => DashSection(
        title: title,
        subtitle: subtitle,
        child: Column(children: [
          for (var i = 0; i < cells.length; i += 2)
            Container(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 10, bottom: i + 2 < cells.length ? 10 : 0),
              decoration: BoxDecoration(border: i + 2 < cells.length ? const Border(bottom: BorderSide(color: pageLine)) : null),
              child: Row(children: [
                for (final c in cells.skip(i).take(2))
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(c.$1, style: const TextStyle(fontSize: 13, color: dashMuted)),
                      const SizedBox(height: 2),
                      FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(_m(c.$2), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink))),
                    ]),
                  ),
              ]),
            ),
        ]),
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
