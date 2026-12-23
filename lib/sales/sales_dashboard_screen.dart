import 'package:flutter/material.dart';

import '../auth/auth_service.dart';
import '../core/app_icons.dart';
import '../core/theme.dart';
import '../widgets/animated_logo.dart';
import '../widgets/menu_list.dart';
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
  const SalesDashboardScreen({super.key, required this.auth, this.api});
  final AuthService auth;

  /// For tests: where the figures come from.
  final SalesDashboardApi? api;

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
  late final _api = widget.api ?? SalesDashboardApi(widget.auth.db, userId: widget.auth.user!.id);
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
    return MenuPage(
      title: 'Sales Dashboard',
      toggle: false,
      onRefresh: _load,
      trailing: Material(
        color: AppColors.control,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: AppColors.line)),
        child: IconButton(
          tooltip: 'Filter',
          onPressed: _scope == null || _loading ? null : _openFilter,
          icon: Badge(
            isLabelVisible: _filter.officeId != null,
            smallSize: 8,
            backgroundColor: AppColors.accent,
            child: const Icon(Icons.tune_rounded, color: AppColors.ink),
          ),
        ),
      ),
      loading: data == null && _error == null ? const Center(child: LogoLoader()) : null,
      children: [
        if (_error != null) _Problem(text: _error!, onRetry: _load),
        if (data != null) ...[
          _SummaryCard(data: data, unit: _scope!.unit.name, office: _officeName, onFilter: _scope == null || _loading ? null : _openFilter),
          const SizedBox(height: 16),
          _TargetCard(data: data),
          const SizedBox(height: 16),
          _DueCard(
            title: 'Overdue',
            icon: 'Overdue',
            color: AppColors.danger,
            rows: [for (final r in data.overdue) (r.name, r.due > 0 ? 'Not yet due ${_money(r.due)}' : null, r.overdue)],
          ),
          const SizedBox(height: 16),
          _DueCard(
            title: "Today's Overdue",
            icon: "Today's Overdue",
            color: AppColors.orange,
            rows: [for (final r in data.dueToday) (r.name, null, r.amount)],
          ),
          const SizedBox(height: 16),
          _TopCard(title: 'Top 10 Selling Item', icon: 'Top Selling Item', color: AppColors.violet, rows: data.topItems),
          const SizedBox(height: 16),
          _TopCard(title: 'Top 10 Customer', icon: 'Top Customer', color: AppColors.teal, rows: data.topCustomers),
          const SizedBox(height: 16),
          _TopCard(title: 'Top 10 Salesforce', icon: 'Top Salesforce', color: AppColors.accent, rows: data.topSalesPersons),
        ],
      ],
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
        decoration: BoxDecoration(color: AppColors.danger.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.danger.withValues(alpha: 0.18))),
        child: Row(children: [
          const Icon(Icons.error_outline, color: AppColors.danger, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(color: AppColors.danger, height: 1.35))),
          TextButton(onPressed: onRetry, style: TextButton.styleFrom(minimumSize: const Size(44, 44)), child: const Text('Retry')),
        ]),
      );
}

const _cardRadius = BorderRadius.all(Radius.circular(20));
const _line = Color(0xFFEDF1F6);

/// A white card: the app's icon, a title and what sits right of it, then [child].
class _Card extends StatelessWidget {
  const _Card({required this.title, required this.icon, required this.child, this.subtitle, this.trailing});
  final String title;

  /// The app's icon for the card, by title.
  final String icon;
  final String? subtitle;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          borderRadius: _cardRadius,
          color: Colors.white,
          border: Border.all(color: _line),
          boxShadow: const [BoxShadow(color: Color(0x0F0F172A), blurRadius: 14, offset: Offset(0, 4))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
            child: Row(children: [
              AppIcon(icon, fallback: Icons.bar_chart_rounded, size: 38),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink)),
                  if (subtitle != null) Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                ]),
              ),
              ?trailing,
            ]),
          ),
          const Divider(height: 1, thickness: 1, color: Color(0xFFF0F3F7)),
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

/// Total Sales on a blue card, with the range and office, and the month's sales and the
/// collection beside it.
class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.data, required this.unit, this.office, this.onFilter});
  final SalesDashboard data;
  final String unit;
  final String? office;
  final VoidCallback? onFilter;

  @override
  Widget build(BuildContext context) {
    final rate = data.sales <= 0 ? null : data.collection / data.sales;
    Widget chip(IconData icon, String text) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(20), border: Border.all(color: Colors.white.withValues(alpha: 0.35))),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 13, color: Colors.white),
            const SizedBox(width: 5),
            Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: Colors.white))),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF60A5FA), Color(0xFF2563EB), Color(0xFF1E40AF)]),
          boxShadow: [BoxShadow(color: const Color(0xFF2563EB).withValues(alpha: 0.28), blurRadius: 22, offset: const Offset(0, 10))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 50,
              height: 50,
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(15)),
              child: const AppIcon('Sales Summary', fallback: Icons.bar_chart_rounded, size: 36),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Sales Summary', style: TextStyle(fontSize: 13.5, color: Colors.white.withValues(alpha: 0.85))),
                const Text('Total Sales', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white)),
              ]),
            ),
          ]),
          const SizedBox(height: 14),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text('৳ ${_money(data.sales)}', style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800, color: Colors.white, height: 1.1, fontFeatures: [FontFeature.tabularFigures()])),
          ),
          const SizedBox(height: 12),
          InkWell(
            onTap: onFilter,
            borderRadius: BorderRadius.circular(20),
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              chip(Icons.calendar_month_rounded, '${_date(data.from)} to ${_date(data.to)}'),
              chip(Icons.apartment_rounded, '$unit · ${office ?? 'All offices'}'),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 12),
      IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: _Figure(label: 'Total Sales (To Month)', icon: 'Month Sales', value: data.monthSales, color: AppColors.violet)),
        const SizedBox(width: 12),
        Expanded(child: _Figure(label: 'Total Collection', icon: 'Total Collection', value: data.collection, color: AppColors.success, note: rate == null ? null : '${(rate * 100).toStringAsFixed(rate < 0.1 ? 1 : 0)}% of sales')),
        ]),
      ),
    ]);
  }
}

/// One figure on a small white card: its icon, label and amount.
class _Figure extends StatelessWidget {
  const _Figure({required this.label, required this.icon, required this.value, required this.color, this.note});
  final String label, icon;
  final double value;
  final Color color;
  final String? note;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: Colors.white,
          border: Border.all(color: _line),
          boxShadow: const [BoxShadow(color: Color(0x0F0F172A), blurRadius: 14, offset: Offset(0, 4))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          AppIcon(icon, fallback: Icons.payments_rounded, size: 36),
          const SizedBox(height: 10),
          Text(label, maxLines: 2, style: const TextStyle(fontSize: 13, height: 1.25, color: AppColors.inkSoft)),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(_money(value), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: color, fontFeatures: const [FontFeature.tabularFigures()])),
          ),
          if (note != null) ...[
            const SizedBox(height: 2),
            Text(note!, style: const TextStyle(fontSize: 12, color: AppColors.inkMuted)),
          ],
        ]),
      );
}

/// Achieved against target for the months in the range: a ring with the share, the two
/// amounts and what is left, then each sales person's bar.
class _TargetCard extends StatelessWidget {
  const _TargetCard({required this.data});
  final SalesDashboard data;

  @override
  Widget build(BuildContext context) {
    final ratio = data.target <= 0 ? 0.0 : data.achieved / data.target;
    final color = ratio >= 1 ? AppColors.success : AppColors.teal;
    final left = data.target - data.achieved;
    return _Card(
      title: 'Sales Target / Achieved',
      icon: 'Sales Target Achieved',
      subtitle: data.target <= 0 ? 'No target set' : (left > 0 ? '${_money(left)} to go' : 'Target reached'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            SizedBox(
              width: 92,
              height: 92,
              child: Stack(alignment: Alignment.center, children: [
                SizedBox.expand(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: ratio.clamp(0, 1).toDouble()),
                    duration: const Duration(milliseconds: 600),
                    curve: Curves.easeOutCubic,
                    builder: (_, v, _) => CircularProgressIndicator(value: v, strokeWidth: 9, strokeCap: StrokeCap.round, backgroundColor: AppColors.control, color: color),
                  ),
                ),
                Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(data.target <= 0 ? '—' : '${(ratio * 100).toStringAsFixed(ratio < 0.1 ? 1 : 0)}%', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: color)),
                  const Text('achieved', style: TextStyle(fontSize: 11, color: AppColors.inkMuted)),
                ]),
              ]),
            ),
            const SizedBox(width: 18),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _Stat(label: 'Achieved', value: data.achieved, color: AppColors.success),
                const Divider(height: 18, thickness: 1, color: Color(0xFFF0F3F7)),
                _Stat(label: 'Target', value: data.target, color: AppColors.accent),
              ]),
            ),
          ]),
          if (data.salesPersons.isNotEmpty) ...[
            const SizedBox(height: 14),
            const Text('By sales person', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.inkSoft)),
            for (final p in data.salesPersons) _PersonTarget(row: p),
          ] else if (data.target <= 0) ...[
            const SizedBox(height: 12),
            const Text('No target set for these months.', style: TextStyle(fontSize: 13, color: AppColors.inkMuted)),
          ],
        ]),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value, required this.color});
  final String label;
  final double value;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(children: [
        Container(width: 9, height: 9, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 8),
        Text(label, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
        const SizedBox(width: 8),
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(_money(value), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: color, fontFeatures: const [FontFeature.tabularFigures()])),
          ),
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
      padding: const EdgeInsets.only(top: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Text(row.designation == null ? row.name : '${row.name} · ${row.designation}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: AppColors.ink)),
          ),
          Text('${_money(row.achieved)} / ${_money(row.target)}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted, fontFeatures: [FontFeature.tabularFigures()])),
        ]),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(value: ratio.clamp(0, 1), minHeight: 6, backgroundColor: AppColors.control, color: ratio >= 1 ? AppColors.success : AppColors.teal),
        ),
      ]),
    );
  }
}

/// The total of a list, in its colour, right of a card's title.
class _Total extends StatelessWidget {
  const _Total(this.amount, this.color);
  final double amount;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20)),
        child: Text(_money(amount), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: color, fontFeatures: const [FontFeature.tabularFigures()])),
      );
}

/// Customers with dues: name, an optional note and the amount.
class _DueCard extends StatelessWidget {
  const _DueCard({required this.title, required this.icon, required this.color, required this.rows});
  final String title, icon;
  final Color color;
  final List<(String name, String? note, double amount)> rows;

  @override
  Widget build(BuildContext context) {
    final top = rows.fold(0.0, (m, r) => r.$3 > m ? r.$3 : m);
    return _Card(
      title: title,
      icon: icon,
      subtitle: rows.isEmpty ? null : '${rows.length} customer${rows.length == 1 ? '' : 's'}',
      trailing: rows.isEmpty ? null : _Total(rows.fold(0.0, (s, r) => s + r.$3), color),
      child: rows.isEmpty
          ? const _NoData()
          : Column(children: [
              for (final (i, r) in rows.indexed)
                _Row(rank: i + 1, color: color, name: r.$1, detail: r.$2, amount: r.$3, share: top <= 0 ? 0 : r.$3 / top, last: i == rows.length - 1),
            ]),
    );
  }
}

/// A top 10 list: name, detail, quantity and amount.
class _TopCard extends StatelessWidget {
  const _TopCard({required this.title, required this.icon, required this.color, required this.rows});
  final String title, icon;
  final Color color;
  final List<RankedEntry> rows;

  @override
  Widget build(BuildContext context) {
    final top = rows.fold(0.0, (m, r) => r.amount > m ? r.amount : m);
    return _Card(
      title: title,
      icon: icon,
      trailing: rows.isEmpty ? null : _Total(rows.fold(0.0, (s, r) => s + r.amount), color),
      child: rows.isEmpty
          ? const _NoData()
          : Column(children: [
              for (final (i, r) in rows.indexed)
                _Row(rank: i + 1, color: color, name: r.name, detail: r.detail, qty: r.qty, amount: r.amount, share: top <= 0 ? 0 : r.amount / top, last: i == rows.length - 1),
            ]),
    );
  }
}

/// One ranked line: the rank (gold, silver and bronze for the first three), the name, the
/// amount, and a thin bar for its size against the first.
class _Row extends StatelessWidget {
  const _Row({required this.rank, required this.color, required this.name, this.detail, this.qty, required this.amount, required this.share, required this.last});
  final int rank;
  final Color color;
  final String name;
  final String? detail;
  final double? qty;
  final double amount;
  final double share;
  final bool last;

  static const _medals = [Color(0xFFF59E0B), Color(0xFF94A3B8), Color(0xFFC2410C)];

  @override
  Widget build(BuildContext context) {
    final medal = rank <= 3 ? _medals[rank - 1] : null;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
      decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: Color(0xFFF0F3F7)))),
      child: Row(children: [
        Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: medal ?? AppColors.control, shape: BoxShape.circle),
          child: Text('$rank', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: medal == null ? AppColors.inkSoft : Colors.white)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                  if (detail != null && detail!.isNotEmpty) Text(detail!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                ]),
              ),
              const SizedBox(width: 8),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(_money(amount), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: AppColors.ink, fontFeatures: [FontFeature.tabularFigures()])),
                if (qty != null) Text('${_qty(qty!)} Qty', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
              ]),
            ]),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(value: share.clamp(0, 1).toDouble(), minHeight: 4, backgroundColor: AppColors.control, color: color.withValues(alpha: 0.75)),
            ),
          ]),
        ),
      ]),
    );
  }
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
