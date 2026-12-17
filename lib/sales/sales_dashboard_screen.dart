import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'sales_dashboard_api.dart';

String _two(int n) => n.toString().padLeft(2, '0');

/// 17-12-2026, as the ERP's dashboard shows dates.
String _date(DateTime d) => '${_two(d.day)}-${_two(d.month)}-${d.year}';

/// 1,25,000.50 with Bangladeshi (lakh) grouping.
String _money(double v) {
  final negative = v < 0;
  final fixed = v.abs().toStringAsFixed(2);
  final whole = fixed.substring(0, fixed.length - 3);
  final cents = fixed.substring(fixed.length - 3);
  var grouped = whole;
  if (whole.length > 3) {
    final head = whole.substring(0, whole.length - 3);
    final parts = <String>[];
    for (var i = head.length; i > 0; i -= 2) {
      parts.insert(0, head.substring(i - 2 < 0 ? 0 : i - 2, i));
    }
    grouped = '${parts.join(',')},${whole.substring(whole.length - 3)}';
  }
  return '${negative ? '-' : ''}$grouped$cents';
}

String _qty(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');

/// Sales › Sales Dashboard: sales, collection, target, dues and the top 10 lists for an
/// office and date range, read live from the ERP with the same rules as the website.
class SalesDashboardScreen extends StatefulWidget {
  const SalesDashboardScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SalesDashboardScreen(auth: auth)));

  @override
  State<SalesDashboardScreen> createState() => _SalesDashboardScreenState();
}

class _Filter {
  const _Filter({required this.from, required this.to, this.officeId});
  final DateTime from, to;
  final String? officeId;

  /// The ERP's default: the first of this month to today.
  factory _Filter.thisMonth() {
    final now = DateTime.now();
    return _Filter(from: DateTime(now.year, now.month), to: DateTime(now.year, now.month, now.day));
  }
}

class _SalesDashboardScreenState extends State<SalesDashboardScreen> {
  late final _api = SalesDashboardApi(widget.auth.db, userId: widget.auth.user!.id);
  SalesScope? _scope;
  SalesDashboard? _data;
  String? _error;
  var _filter = _Filter.thisMonth();
  var _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _error = null;
      _loading = true;
    });
    try {
      final scope = _scope ?? await _api.scope();
      final data = await _api.load(scope, from: _filter.from, to: _filter.to, officeId: _filter.officeId);
      if (mounted) {
        setState(() {
          _scope = scope;
          _data = data;
        });
      }
    } on SalesDashboardException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openFilter() async {
    final scope = _scope;
    if (scope == null) return;
    final picked = await showModalBottomSheet<_Filter>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (_) => _FilterSheet(scope: scope, filter: _filter),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _filter = picked;
      _data = null;
    });
    await _load();
  }

  String? get _officeName {
    final id = _filter.officeId;
    if (id == null) return null;
    for (final o in _scope?.offices ?? const <({String id, String name})>[]) {
      if (o.id == id) return o.name;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              Container(
                color: Colors.white.withValues(alpha: 0.5),
                padding: const EdgeInsets.all(8),
                child: Row(children: [
                  IconButton(tooltip: 'Back', onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink)),
                  const SizedBox(width: 12),
                  const Expanded(child: Text('Sales Dashboard', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w500, color: AppColors.ink))),
                  IconButton(
                    tooltip: 'Filter',
                    onPressed: _scope == null || _loading ? null : _openFilter,
                    icon: Badge(
                      isLabelVisible: _filter.officeId != null,
                      smallSize: 8,
                      backgroundColor: AppColors.accent,
                      child: const Icon(Icons.filter_alt_outlined, color: AppColors.ink),
                    ),
                  ),
                ]),
              ),
              Expanded(
                child: data == null && _error == null
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _load,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(16, 14, 16, 32 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) _Problem(text: _error!, onRetry: _load),
                            if (data != null) ...[
                              _ScopeLine(unit: _scope!.unit.name, office: _officeName),
                              const SizedBox(height: 12),
                              _SummaryCard(data: data),
                              const SizedBox(height: 12),
                              _TargetCard(data: data),
                              const SizedBox(height: 12),
                              _DueCard(
                                title: 'Overdue',
                                icon: Icons.warning_amber_rounded,
                                color: AppColors.danger,
                                rows: [for (final r in data.overdue) (r.name, r.due > 0 ? 'Not yet due ${_money(r.due)}' : null, r.overdue)],
                              ),
                              const SizedBox(height: 12),
                              _DueCard(
                                title: "Today's Overdue",
                                icon: Icons.event_busy_rounded,
                                color: AppColors.orange,
                                rows: [for (final r in data.dueToday) (r.name, null, r.amount)],
                              ),
                              const SizedBox(height: 12),
                              _TopCard(title: 'Top 10 Selling Item', icon: Icons.inventory_2_rounded, color: AppColors.violet, rows: data.topItems),
                              const SizedBox(height: 12),
                              _TopCard(title: 'Top 10 Customer', icon: Icons.storefront_rounded, color: AppColors.teal, rows: data.topCustomers),
                              const SizedBox(height: 12),
                              _TopCard(title: 'Top 10 Salesforce', icon: Icons.groups_rounded, color: AppColors.accent, rows: data.topSalesPersons),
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

class _Problem extends StatelessWidget {
  const _Problem({required this.text, required this.onRetry});
  final String text;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        decoration: BoxDecoration(color: AppColors.danger.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.danger.withValues(alpha: 0.18))),
        child: Row(children: [
          const Icon(Icons.error_outline, color: AppColors.danger, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(color: AppColors.danger, height: 1.35))),
          TextButton(onPressed: onRetry, style: TextButton.styleFrom(minimumSize: const Size(44, 44)), child: const Text('Retry')),
        ]),
      );
}

/// "Mariners Group · All offices".
class _ScopeLine extends StatelessWidget {
  const _ScopeLine({required this.unit, this.office});
  final String unit;
  final String? office;

  @override
  Widget build(BuildContext context) => Row(children: [
        const Icon(Icons.apartment_rounded, size: 16, color: AppColors.inkMuted),
        const SizedBox(width: 6),
        Expanded(
          child: Text('$unit · ${office ?? 'All offices'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: AppColors.inkMuted)),
        ),
      ]);
}

const _cardRadius = BorderRadius.all(Radius.circular(18));

/// A white card with an icon and a title.
class _Card extends StatelessWidget {
  const _Card({required this.title, required this.icon, required this.color, required this.child, this.trailing});
  final String title;
  final IconData icon;
  final Color color;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          borderRadius: _cardRadius,
          color: Colors.white.withValues(alpha: 0.92),
          border: Border.all(color: Colors.white),
          boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
            child: Row(children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                child: Icon(icon, size: 18, color: color),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(title, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600, color: AppColors.ink))),
              ?trailing,
            ]),
          ),
          const Divider(height: 1, color: AppColors.line),
          child,
        ]),
      );
}

class _NoData extends StatelessWidget {
  const _NoData();

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.fromLTRB(16, 22, 16, 24),
        child: Column(children: [
          Icon(Icons.inbox_outlined, size: 30, color: Color(0xFFB6C0D0)),
          SizedBox(height: 6),
          Text('No Data Found', textAlign: TextAlign.center, style: TextStyle(fontSize: 14.5, color: AppColors.inkMuted)),
        ]),
      );
}

/// Total Sales, Total Sales (To Month) and Total Collection for the range.
class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.data});
  final SalesDashboard data;

  @override
  Widget build(BuildContext context) => _Card(
        title: 'Sales Summary',
        icon: Icons.bar_chart_rounded,
        color: AppColors.accent,
        trailing: Text('${_date(data.from)} to ${_date(data.to)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppColors.inkMuted)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
          child: Column(children: [
            _Figure(label: 'Total Sales', value: data.sales, color: AppColors.accent, icon: Icons.trending_up_rounded),
            const SizedBox(height: 8),
            _Figure(label: 'Total Sales (To Month)', value: data.monthSales, color: AppColors.violet, icon: Icons.calendar_month_rounded),
            const SizedBox(height: 8),
            _Figure(label: 'Total Collection', value: data.collection, color: AppColors.success, icon: Icons.payments_rounded),
          ]),
        ),
      );
}

class _Figure extends StatelessWidget {
  const _Figure({required this.label, required this.value, required this.color, required this.icon});
  final String label;
  final double value;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(12), border: Border(left: BorderSide(color: color, width: 3))),
        child: Row(children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(label, style: const TextStyle(fontSize: 14.5, color: AppColors.inkSoft))),
          const SizedBox(width: 8),
          Text(_money(value), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: color, fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
      );
}

/// Achieved against target for the months in the range, and each sales person's share.
class _TargetCard extends StatelessWidget {
  const _TargetCard({required this.data});
  final SalesDashboard data;

  @override
  Widget build(BuildContext context) {
    final ratio = data.target <= 0 ? 0.0 : data.achieved / data.target;
    return _Card(
      title: 'Sales Target / Achieved',
      icon: Icons.track_changes_rounded,
      color: AppColors.teal,
      trailing: data.target <= 0 ? null : _Percent(ratio),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: _Stat(label: 'Achieved', value: data.achieved, color: AppColors.success)),
            Container(width: 1, height: 38, color: AppColors.line),
            Expanded(child: _Stat(label: 'Target', value: data.target, color: AppColors.accent)),
          ]),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(value: ratio.clamp(0, 1), minHeight: 8, backgroundColor: AppColors.control, color: ratio >= 1 ? AppColors.success : AppColors.teal),
          ),
          if (data.salesPersons.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final p in data.salesPersons) _PersonTarget(row: p),
          ] else if (data.target <= 0) ...[
            const SizedBox(height: 8),
            const Text('No target set for these months.', style: TextStyle(fontSize: 13, color: AppColors.inkMuted)),
          ],
        ]),
      ),
    );
  }
}

class _Percent extends StatelessWidget {
  const _Percent(this.ratio);
  final double ratio;

  @override
  Widget build(BuildContext context) {
    final color = ratio >= 1 ? AppColors.success : AppColors.teal;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20)),
      child: Text('${(ratio * 100).toStringAsFixed(ratio < 0.1 ? 1 : 0)}%', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color)),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value, required this.color});
  final String label;
  final double value;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(children: [
        Text(label, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(_money(value), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: color, fontFeatures: const [FontFeature.tabularFigures()])),
        ),
      ]);
}

class _PersonTarget extends StatelessWidget {
  const _PersonTarget({required this.row});
  final TargetRow row;

  @override
  Widget build(BuildContext context) {
    final ratio = row.target <= 0 ? 0.0 : row.achieved / row.target;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Text(row.designation == null ? row.name : '${row.name} · ${row.designation}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
          ),
          Text('${_money(row.achieved)} / ${_money(row.target)}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted, fontFeatures: [FontFeature.tabularFigures()])),
        ]),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(value: ratio.clamp(0, 1), minHeight: 4, backgroundColor: AppColors.control, color: ratio >= 1 ? AppColors.success : AppColors.teal),
        ),
      ]),
    );
  }
}

/// Customers with dues: name, an optional note and the amount.
class _DueCard extends StatelessWidget {
  const _DueCard({required this.title, required this.icon, required this.color, required this.rows});
  final String title;
  final IconData icon;
  final Color color;
  final List<(String name, String? note, double amount)> rows;

  @override
  Widget build(BuildContext context) => _Card(
        title: title,
        icon: icon,
        color: color,
        trailing: rows.isEmpty ? null : Text(_money(rows.fold(0.0, (s, r) => s + r.$3)), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: color)),
        child: rows.isEmpty
            ? const _NoData()
            : Column(children: [
                for (final (i, r) in rows.indexed)
                  _Row(rank: i + 1, color: color, name: r.$1, detail: r.$2, amount: r.$3, last: i == rows.length - 1),
              ]),
      );
}

/// A top 10 list: name, detail, quantity and amount.
class _TopCard extends StatelessWidget {
  const _TopCard({required this.title, required this.icon, required this.color, required this.rows});
  final String title;
  final IconData icon;
  final Color color;
  final List<RankedEntry> rows;

  @override
  Widget build(BuildContext context) => _Card(
        title: title,
        icon: icon,
        color: color,
        child: rows.isEmpty
            ? const _NoData()
            : Column(children: [
                for (final (i, r) in rows.indexed)
                  _Row(rank: i + 1, color: color, name: r.name, detail: r.detail, qty: r.qty, amount: r.amount, last: i == rows.length - 1),
              ]),
      );
}

class _Row extends StatelessWidget {
  const _Row({required this.rank, required this.color, required this.name, this.detail, this.qty, required this.amount, required this.last});
  final int rank;
  final Color color;
  final String name;
  final String? detail;
  final double? qty;
  final double amount;
  final bool last;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: rank <= 3 ? color : color.withValues(alpha: 0.1), shape: BoxShape.circle),
            child: Text('$rank', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: rank <= 3 ? Colors.white : color)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500, color: AppColors.ink)),
              if (detail != null && detail!.isNotEmpty) ...[
                const SizedBox(height: 1),
                Text(detail!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
              ],
            ]),
          ),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(_money(amount), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink, fontFeatures: [FontFeature.tabularFigures()])),
            if (qty != null) Text('${_qty(qty!)} Qty', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
          ]),
        ]),
      );
}

/// Office, From Date and To Date, with Reset and View.
class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.scope, required this.filter});
  final SalesScope scope;
  final _Filter filter;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late String? _office = widget.filter.officeId;
  late DateTime _from = widget.filter.from;
  late DateTime _to = widget.filter.to;

  String? get _problem {
    if (_to.isBefore(_from)) return 'From Date must be on or before To Date.';
    if (_to.difference(_from).inDays >= SalesDashboardApi.maxRangeDays) return 'The date range can be at most ${SalesDashboardApi.maxRangeDays} days.';
    return null;
  }

  Future<void> _pick(bool from) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: from ? _from : _to,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 1, 12, 31),
      helpText: from ? 'From Date' : 'To Date',
    );
    if (picked == null) return;
    setState(() => from ? _from = picked : _to = picked);
  }

  void _reset() {
    final d = _Filter.thisMonth();
    setState(() {
      _office = null;
      _from = d.from;
      _to = d.to;
    });
  }

  @override
  Widget build(BuildContext context) {
    final problem = _problem;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.paddingOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Filter', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink)),
        const SizedBox(height: 16),
        DropdownButtonFormField<String?>(
          initialValue: _office,
          isExpanded: true,
          decoration: _field('Office', Icons.apartment_rounded),
          items: [
            const DropdownMenuItem<String?>(value: null, child: Text('All')),
            for (final o in widget.scope.offices) DropdownMenuItem<String?>(value: o.id, child: Text(o.name, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (v) => setState(() => _office = v),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: _DateField(label: 'From Date', date: _from, onTap: () => _pick(true))),
          const SizedBox(width: 12),
          Expanded(child: _DateField(label: 'To Date', date: _to, onTap: () => _pick(false))),
        ]),
        if (problem != null) ...[
          const SizedBox(height: 8),
          Text(problem, style: const TextStyle(fontSize: 13, color: AppColors.danger)),
        ],
        const SizedBox(height: 20),
        Row(children: [
          Expanded(
            child: OutlinedButton(
              onPressed: _reset,
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
              child: const Text('Reset'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton(
              onPressed: problem != null ? null : () => Navigator.of(context).pop(_Filter(from: _from, to: _to, officeId: _office)),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48), backgroundColor: AppColors.accent, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
              child: const Text('View'),
            ),
          ),
        ]),
      ]),
    );
  }
}

InputDecoration _field(String label, IconData icon) => InputDecoration(
      labelText: label,
      prefixIcon: Icon(icon, size: 20),
      filled: true,
      fillColor: AppColors.control,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
    );

class _DateField extends StatelessWidget {
  const _DateField({required this.label, required this.date, required this.onTap});
  final String label;
  final DateTime date;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: InputDecorator(
          decoration: _field(label, Icons.calendar_today_rounded),
          child: Text(_date(date), style: const TextStyle(fontSize: 15, color: AppColors.ink)),
        ),
      );
}
