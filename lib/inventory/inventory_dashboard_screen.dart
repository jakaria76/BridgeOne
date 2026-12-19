import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../accounts/accounts_dashboard_screen.dart' show AccountsKpi;
import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField;
import '../sales/quotation_screen.dart';
import '../sales/sales_access.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'inventory_dashboard_api.dart';

String _m(double v) => taka(v).replaceFirst('৳ ', '');

typedef InventoryPeriod = ({DateTime from, DateTime to});

const _typeColors = [Color(0xFF0F2A5F), Color(0xFF6D35E8), Color(0xFF2563EB), Color(0xFF0E7490), Color(0xFFD97706), Color(0xFF059669)];

/// Inventory › Inventory Dashboard: Inventory Balance, Valuation by item type, the top five
/// Transaction Values and the Coverage Days of an item category; a filter by dates.
class InventoryDashboardScreen extends StatefulWidget {
  const InventoryDashboardScreen({super.key, required this.auth, this.now});
  final AuthService auth;
  final DateTime? now;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => InventoryDashboardScreen(auth: auth)));

  @override
  State<InventoryDashboardScreen> createState() => _InventoryDashboardScreenState();
}

class _InventoryDashboardScreenState extends State<InventoryDashboardScreen> {
  late final _api = InventoryDashboardApi(widget.auth.db, userId: widget.auth.user!.id, now: widget.now);
  SalesScope? _scope;
  InventoryDashboard? _data;
  late InventoryPeriod _period = _thisMonth;
  String? _category;
  String? _error;

  InventoryPeriod get _thisMonth => (from: DateTime(_api.today.year, _api.today.month, 1), to: _api.today);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final period = _period;
    setState(() => _error = null);
    try {
      final scope = _scope ?? await _api.scope();
      final data = await _api.load(scope, from: period.from, to: period.to);
      // The filter changed meanwhile: that load shows its own figures.
      if (!mounted || period != _period) return;
      setState(() {
        _scope = scope;
        _data = data;
        if (!data.categories.contains(_category)) _category = null;
      });
    } on SalesException catch (e) {
      if (mounted && period == _period) setState(() => _error = e.message);
    }
  }

  Future<void> _openFilter() async {
    final picked = await showModalBottomSheet<InventoryPeriod>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      showDragHandle: true,
      builder: (_) => _FilterSheet(initial: _period, reset: _thisMonth),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _period = picked;
      _data = null;
    });
    await _load();
  }

  Future<void> _pickCategory(List<String> categories) async {
    final picked = await showDialog<String>(context: context, builder: (_) => _CategoryDialog(categories: categories));
    if (picked != null && mounted) setState(() => _category = picked);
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
                title: 'Inventory Dashboard',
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

  List<Widget> _body(InventoryDashboard d) {
    final period = '${quotationDate(d.from)} to ${quotationDate(d.to)}';
    final most = d.transactions.isEmpty ? 0.0 : d.transactions.first.amount.abs();
    final category = _category;
    return [
      AccountsKpi(title: 'Inventory Balance', subtitle: period, cells: [('Total Balance', d.closing), ('Opening Balance', d.opening), ('Inventory Out', d.outflow), ('Inventory In', d.inflow)]),
      _Card(
        title: 'Valuation',
        subtitle: period,
        child: Column(children: [
          Row(children: [
            const Expanded(child: Text('Total Valuation', style: TextStyle(fontSize: 14, color: AppColors.inkSoft))),
            Text(_m(d.totalValuation), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink)),
          ]),
          if (d.valuation.isEmpty) const _Nothing('No stock value in this period'),
          for (final (i, v) in d.valuation.indexed)
            _BarRow(
              leading: Container(width: 12, height: 12, decoration: BoxDecoration(color: _typeColors[i % _typeColors.length], shape: BoxShape.circle)),
              leadingWidth: 22,
              name: v.name,
              value: _m(v.value),
              share: d.totalValuation > 0 ? v.value / d.totalValuation : 0,
              color: _typeColors[i % _typeColors.length],
            ),
        ]),
      ),
      _Card(
        title: 'Transaction Value',
        subtitle: 'Top 05 · $period',
        child: Column(children: [
          if (d.transactions.isEmpty) const _Nothing('No stock moved in this period'),
          for (final (i, t) in d.transactions.indexed)
            _BarRow(
              leading: Text('${i + 1}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
              leadingWidth: 30,
              name: t.name,
              value: _m(t.amount),
              share: most > 0 ? t.amount.abs() / most : 0,
              color: const Color(0xFF3B6FF0),
            ),
        ]),
      ),
      _Card(
        title: 'Coverage Days',
        subtitle: 'Daily · $period',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SalesTapField(label: 'Item Category', value: category, icon: Icons.keyboard_arrow_down_rounded, onTap: d.categories.isEmpty ? null : () => _pickCategory(d.categories)),
          if (category == null) const _Nothing('Select an item category to see coverage') else _Coverage(key: ValueKey((category, d.from, d.to)), rows: d.coverage(category)),
        ]),
      ),
    ];
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.subtitle, required this.child});
  final String title, subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: const LinearGradient(colors: [Colors.white, Color(0xFFDFE8FC)], begin: Alignment.topLeft, end: Alignment.bottomRight),
          boxShadow: const [BoxShadow(color: Color(0x1F1E1B4B), blurRadius: 10, offset: Offset(0, 4))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink)),
          Text(subtitle, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
          const SizedBox(height: 10),
          child,
        ]),
      );
}

class _Nothing extends StatelessWidget {
  const _Nothing(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
      );
}

/// A name and its value over a bar of its [share].
class _BarRow extends StatelessWidget {
  const _BarRow({required this.leading, required this.leadingWidth, required this.name, required this.value, required this.share, required this.color});
  final Widget leading;
  final double leadingWidth, share;
  final String name, value;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 6),
        child: Column(children: [
          Row(children: [
            SizedBox(width: leadingWidth, child: Align(alignment: Alignment.centerLeft, child: leading)),
            Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, color: AppColors.ink))),
            const SizedBox(width: 8),
            Text(value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink)),
          ]),
          const SizedBox(height: 8),
          Container(
            height: 8,
            width: double.infinity,
            decoration: BoxDecoration(color: const Color(0xFFE8EDF7), borderRadius: BorderRadius.circular(4)),
            alignment: Alignment.centerLeft,
            child: share <= 0
                ? null
                : FractionallySizedBox(
                    widthFactor: share.clamp(0.02, 1).toDouble(),
                    child: DecoratedBox(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(4)), child: const SizedBox.expand()),
                  ),
          ),
        ]),
      );
}

/// A bar per day: how many days the stock lasts. Scrolls sideways, opened at the last day.
class _Coverage extends StatelessWidget {
  const _Coverage({super.key, required this.rows});
  final List<({DateTime day, int days})> rows;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const _Nothing('No stock of this category went out in this period');
    final most = rows.fold(1, (m, r) => r.days > m ? r.days : m);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${rows.last.days} days on ${quotationDate(rows.last.day)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink)),
        const SizedBox(height: 10),
        SizedBox(
          height: 170,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            reverse: true,
            itemExtent: 44,
            itemCount: rows.length,
            itemBuilder: (_, i) {
              final r = rows[rows.length - 1 - i];
              return Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                FittedBox(child: Text('${r.days}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.ink))),
                const SizedBox(height: 4),
                Container(
                  width: 20,
                  height: 2 + 104 * r.days / most,
                  decoration: const BoxDecoration(color: Color(0xFF3B6FF0), borderRadius: BorderRadius.vertical(top: Radius.circular(4))),
                ),
                const SizedBox(height: 6),
                Text('${r.day.day}/${r.day.month}', style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
              ]);
            },
          ),
        ),
      ]),
    );
  }
}

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.initial, required this.reset});
  final InventoryPeriod initial, reset;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late DateTime _from = widget.initial.from, _to = widget.initial.to;

  Widget _date(String label, DateTime value, ValueChanged<DateTime> set) => SalesTapField(
        label: label,
        value: orderDate(value),
        icon: Icons.calendar_month_rounded,
        onTap: () async {
          final p = await showDatePicker(context: context, initialDate: value, firstDate: DateTime(2020), lastDate: DateTime(widget.reset.to.year + 2), helpText: label);
          if (p != null && mounted) setState(() => set(p));
        },
      );

  @override
  Widget build(BuildContext context) {
    final wrong = _to.isBefore(_from);
    return Padding(
      padding: EdgeInsets.fromLTRB(18, 0, 18, 18 + MediaQuery.paddingOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Expanded(child: Text('Filter', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink))),
          IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
        ]),
        const SizedBox(height: 6),
        _date('From Date', _from, (v) => _from = v),
        const SizedBox(height: 16),
        _date('To Date', _to, (v) => _to = v),
        if (wrong) const Padding(padding: EdgeInsets.only(top: 8), child: Text('From Date must be on or before To Date.', style: TextStyle(fontSize: 13, color: AppColors.danger))),
        const SizedBox(height: 22),
        Row(children: [
          Expanded(
            child: OutlinedButton(
              onPressed: () => Navigator.pop(context, widget.reset),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52), foregroundColor: AppColors.inkSoft, side: const BorderSide(color: AppColors.line), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
              child: const Text('Reset'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: SalesPrimaryButton(label: 'View', onPressed: wrong ? null : () => Navigator.pop<InventoryPeriod>(context, (from: _from, to: _to)))),
        ]),
      ]),
    );
  }
}

/// Item categories in stock, A–Z; from 3 letters only those that match.
class _CategoryDialog extends StatefulWidget {
  const _CategoryDialog({required this.categories});
  final List<String> categories;

  @override
  State<_CategoryDialog> createState() => _CategoryDialogState();
}

class _CategoryDialogState extends State<_CategoryDialog> {
  final _scroll = ScrollController();
  var _term = '';

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shown = _term.length < 3 ? widget.categories : widget.categories.where((c) => c.toLowerCase().contains(_term)).toList();
    return Dialog(
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(children: [
          TextField(
            onChanged: (v) => setState(() => _term = v.trim().toLowerCase()),
            decoration: InputDecoration(
              hintText: 'Type minimum 3 characters',
              prefixIcon: const Icon(Icons.search_rounded),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: AppColors.line)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: AppColors.accent)),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: shown.isEmpty
                ? const Center(child: _Nothing('No category found'))
                : Scrollbar(
                    controller: _scroll,
                    thumbVisibility: true,
                    child: ListView.separated(
                      controller: _scroll,
                      itemCount: shown.length,
                      separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.line),
                      itemBuilder: (_, i) => InkWell(
                        onTap: () => Navigator.pop(context, shown[i]),
                        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 15), child: Text(shown[i], style: const TextStyle(fontSize: 15.5, color: AppColors.ink))),
                      ),
                    ),
                  ),
          ),
        ]),
      ),
    );
  }
}
