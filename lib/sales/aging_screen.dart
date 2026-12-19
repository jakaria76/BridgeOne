import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'aging_api.dart';
import 'order_screen.dart' show orderDate;
import 'quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import 'quotation_screen.dart';

String _d(DateTime d) => '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}-${d.year}';

/// Comma groups the Indian way (5,93,500.00).
String _bdt(double v) {
  final parts = v.abs().toStringAsFixed(2).split('.');
  var whole = parts[0];
  if (whole.length > 3) {
    final last3 = whole.substring(whole.length - 3);
    var rest = whole.substring(0, whole.length - 3);
    final groups = <String>[];
    while (rest.length > 2) {
      groups.insert(0, rest.substring(rest.length - 2));
      rest = rest.substring(0, rest.length - 2);
    }
    if (rest.isNotEmpty) groups.insert(0, rest);
    whole = '${groups.join(',')},$last3';
  }
  return '${v < 0 ? '-' : ''}$whole.${parts[1]}';
}

/// Bucket colours: green while not due, then warmer the older it is.
const _bucketColors = {
  'notDue': Color(0xFF16A34A),
  'd30': Color(0xFF3B82F6),
  'd60': Color(0xFFF59E0B),
  'd90': Color(0xFFF97316),
  'd120': Color(0xFFEF4444),
  'over': Color(0xFF991B1B),
};

/// Sales Report › Sales Aging Report: Customer, Branch, From and To, Generate Report; the total
/// due split by age, a bucket filter, a search by customer, and a card per customer and branch
/// that opens its invoices.
class SalesAgingScreen extends StatefulWidget {
  const SalesAgingScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SalesAgingScreen(auth: auth)));

  @override
  State<SalesAgingScreen> createState() => _SalesAgingScreenState();
}

class _SalesAgingScreenState extends State<SalesAgingScreen> {
  late final _api = SalesAgingApi(widget.auth.db, userId: widget.auth.user!.id);
  SalesScope? _scope;
  ({String id, String label})? _customer;
  String? _officeId;
  late DateTime _from = _api.today.subtract(const Duration(days: 31)), _to = _api.today;
  List<AgingRow>? _rows;
  String? _bucket;
  var _term = '';
  final _open = <String>{};
  var _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _generate();
    });
  }

  Future<void> _generate() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final scope = _scope ?? await _api.scope();
      final rows = await _api.load(scope, customerId: _customer?.id, officeId: _officeId, from: _from, to: _to);
      if (mounted) {
        setState(() {
          _scope = scope;
          _rows = rows;
          _loading = false;
          _open.clear();
        });
      }
    } on SalesException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'The report could not be made: $e';
          _loading = false;
        });
      }
    }
  }

  Future<void> _pickDate(bool from) async {
    final v = from ? _from : _to;
    final p = await showDatePicker(context: context, initialDate: v, firstDate: DateTime(2020), lastDate: DateTime(_api.today.year + 2), helpText: from ? 'From Date' : 'To Date');
    if (p != null) setState(() => from ? _from = p : _to = p);
  }

  Future<void> _pickCustomer() async {
    final scope = _scope;
    if (scope == null) return;
    final picked = await showModalBottomSheet<({String id, String label})>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _CustomerSheet(load: (s) => _api.customers(scope, s)),
    );
    if (picked != null && mounted) setState(() => _customer = picked.id.isEmpty ? null : picked);
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Sales Aging Report'),
              Expanded(
                child: LogoRefresh(
                  onRefresh: _generate,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(16, 10, 16, 32 + MediaQuery.paddingOf(context).bottom),
                    children: [
                      _filters(),
                      const SizedBox(height: 16),
                      if (_error != null) QuotationProblem(text: _error!, onRetry: _generate),
                      if (rows == null && _error == null)
                        const Padding(padding: EdgeInsets.only(top: 60), child: Center(child: LogoLoader()))
                      else if (rows != null) ..._results(rows),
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

  Widget _filters() {
    final scope = _scope;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Colors.white),
        boxShadow: const [BoxShadow(color: Color(0x121E1B4B), blurRadius: 14, offset: Offset(0, 6))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: SalesTapField(label: 'Customer', value: _customer?.label ?? 'All Customers', icon: Icons.keyboard_arrow_down_rounded, onTap: _pickCustomer)),
          const SizedBox(width: 10),
          Expanded(
            child: DropdownButtonFormField<String?>(
              initialValue: _officeId,
              isExpanded: true,
              decoration: salesFieldDecoration('Branch'),
              items: [
                const DropdownMenuItem<String?>(value: null, child: Text('All Branches')),
                for (final o in scope?.offices ?? const <({String id, String name})>[]) DropdownMenuItem<String?>(value: o.id, child: Text(o.name, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() => _officeId = v),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: SalesTapField(label: 'From Date', value: _d(_from), icon: Icons.calendar_month_rounded, onTap: () => _pickDate(true))),
          const SizedBox(width: 10),
          Expanded(child: SalesTapField(label: 'To Date', value: _d(_to), icon: Icons.calendar_month_rounded, onTap: () => _pickDate(false))),
        ]),
        const SizedBox(height: 14),
        SalesPrimaryButton(label: 'Generate Report', busy: _loading && _rows != null, onPressed: _loading ? null : _generate),
      ]),
    );
  }

  List<Widget> _results(List<AgingRow> all) {
    final totals = {for (final b in agingBuckets) b.key: all.fold(0.0, (s, r) => s + (r.buckets[b.key] ?? 0))};
    final total = totals.values.fold(0.0, (s, v) => s + v);
    final overdue = total - (totals['notDue'] ?? 0);
    final t = _term.toLowerCase();
    final shown = [
      for (final r in all)
        if ((_bucket == null || (r.buckets[_bucket] ?? 0) > 0) && (t.isEmpty || r.customer.toLowerCase().contains(t) || r.code.toLowerCase().contains(t) || r.branch.toLowerCase().contains(t))) r,
    ];
    if (_bucket != null) shown.sort((a, b) => (b.buckets[_bucket] ?? 0).compareTo(a.buckets[_bucket] ?? 0));
    return [
      Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 10),
        child: Text('As of ${_d(_to)} · invoices from ${_d(_from)}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
      ),
      // Total due, how much of it is overdue, and the split by age.
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: quotationGradient,
          borderRadius: BorderRadius.circular(22),
          boxShadow: const [BoxShadow(color: Color(0x553B4FE0), blurRadius: 16, offset: Offset(0, 8))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Total Due', style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.85))),
                FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text('৳ ${_bdt(total)}', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: Colors.white))),
              ]),
            ),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('Overdue', style: TextStyle(fontSize: 12.5, color: Colors.white.withValues(alpha: 0.85))),
              Text('৳ ${_bdt(overdue)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.white)),
              Text('${total > 0 ? (overdue / total * 100).toStringAsFixed(0) : 0}% · ${all.length} customer${all.length == 1 ? '' : 's'}', style: TextStyle(fontSize: 11.5, color: Colors.white.withValues(alpha: 0.8))),
            ]),
          ]),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              height: 12,
              child: total <= 0
                  ? Container(color: Colors.white24)
                  : Row(children: [
                      for (final b in agingBuckets)
                        if ((totals[b.key] ?? 0) > 0) Expanded(flex: ((totals[b.key]! / total) * 1000).round().clamp(1, 1000), child: Container(color: _bucketColors[b.key])),
                    ]),
            ),
          ),
        ]),
      ),
      const SizedBox(height: 12),
      // Buckets: tap one to see only the customers with money in it.
      GridView.count(
        crossAxisCount: 3,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 1.55,
        children: [
          for (final b in agingBuckets)
            _BucketTile(
              label: b.label,
              amount: totals[b.key] ?? 0,
              share: total > 0 ? (totals[b.key] ?? 0) / total : 0,
              color: _bucketColors[b.key]!,
              selected: _bucket == b.key,
              onTap: () => setState(() => _bucket = _bucket == b.key ? null : b.key),
            ),
        ],
      ),
      const SizedBox(height: 12),
      TextField(
        onChanged: (v) => setState(() => _term = v.trim()),
        decoration: InputDecoration(
          hintText: 'Search By Customer Name',
          prefixIcon: const Icon(Icons.search_rounded),
          filled: true,
          fillColor: Colors.white.withValues(alpha: 0.85),
          contentPadding: const EdgeInsets.symmetric(vertical: 14),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Colors.white)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Colors.white)),
        ),
      ),
      const SizedBox(height: 12),
      if (shown.isEmpty)
        QuotationEmpty(
          icon: Icons.inbox_rounded,
          title: all.isEmpty ? 'No due found' : 'Nothing found',
          text: all.isEmpty ? 'No invoice in this range is still owed. Change the dates and generate again.' : 'Try another name or age bucket.',
        )
      else ...[
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Row(children: [
            Expanded(
              child: Text(
                _bucket == null ? '${shown.length} customer${shown.length == 1 ? '' : 's'}' : '${shown.length} with ${agingBuckets.firstWhere((b) => b.key == _bucket).label}',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.inkSoft),
              ),
            ),
            if (_bucket != null) TextButton(onPressed: () => setState(() => _bucket = null), child: const Text('Show all')),
          ]),
        ),
        for (final r in shown) ...[
          _CustomerCard(
            row: r,
            open: _open.contains('${r.customerId}|${r.branch}'),
            onTap: () => setState(() {
              final k = '${r.customerId}|${r.branch}';
              _open.contains(k) ? _open.remove(k) : _open.add(k);
            }),
          ),
          const SizedBox(height: 10),
        ],
      ],
    ];
  }
}

class _BucketTile extends StatelessWidget {
  const _BucketTile({required this.label, required this.amount, required this.share, required this.color, required this.selected, required this.onTap});
  final String label;
  final double amount, share;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: selected ? color : Colors.white.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Row(children: [
                Container(width: 8, height: 8, decoration: BoxDecoration(color: selected ? Colors.white : color, shape: BoxShape.circle)),
                const SizedBox(width: 5),
                Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: selected ? Colors.white : AppColors.inkSoft))),
              ]),
              FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(_bdt(amount), style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: selected ? Colors.white : AppColors.ink))),
              Text('${(share * 100).toStringAsFixed(0)}%', style: TextStyle(fontSize: 11, color: selected ? Colors.white70 : AppColors.inkMuted)),
            ]),
          ),
        ),
      );
}

class _CustomerCard extends StatelessWidget {
  const _CustomerCard({required this.row, required this.open, required this.onTap});
  final AgingRow row;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = row;
    final total = r.total;
    final worst = r.oldestDays == 0 ? 'notDue' : agingBucketOf(r.oldestDays);
    final color = _bucketColors[worst]!;
    return Material(
      color: Colors.white.withValues(alpha: 0.93),
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(width: 4, height: 40, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(4))),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(r.customer, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink)),
                  const SizedBox(height: 2),
                  Row(children: [
                    const Icon(Icons.apartment_rounded, size: 14, color: AppColors.inkMuted),
                    const SizedBox(width: 4),
                    Flexible(child: Text(r.branch, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft))),
                    const SizedBox(width: 8),
                    Text(r.code, style: const TextStyle(fontSize: 12, color: AppColors.inkMuted)),
                  ]),
                ]),
              ),
              const SizedBox(width: 8),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text('৳ ${_bdt(total)}', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: AppColors.ink)),
                Text(r.oldestDays > 0 ? '${r.oldestDays} days late' : 'Not due yet', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color)),
              ]),
            ]),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                height: 7,
                child: Row(children: [
                  for (final b in agingBuckets)
                    if ((r.buckets[b.key] ?? 0) > 0) Expanded(flex: ((r.buckets[b.key]! / total) * 1000).round().clamp(1, 1000), child: Container(color: _bucketColors[b.key])),
                ]),
              ),
            ),
            AnimatedCrossFade(
              duration: const Duration(milliseconds: 200),
              crossFadeState: open ? CrossFadeState.showSecond : CrossFadeState.showFirst,
              firstChild: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(children: [
                  Text('${r.invoices.length} invoice${r.invoices.length == 1 ? '' : 's'}', style: const TextStyle(fontSize: 12, color: AppColors.inkMuted)),
                  const Spacer(),
                  const Icon(Icons.expand_more_rounded, size: 18, color: AppColors.inkMuted),
                ]),
              ),
              secondChild: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final b in agingBuckets)
                      if ((r.buckets[b.key] ?? 0) > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(color: _bucketColors[b.key]!.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
                          child: Text('${b.label}: ${_bdt(r.buckets[b.key]!)}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _bucketColors[b.key])),
                        ),
                  ]),
                  const SizedBox(height: 8),
                  for (final i in r.invoices)
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFFEDF1F8)))),
                      child: Row(children: [
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(i.number, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                            Text('${orderDate(i.date)} · due ${orderDate(i.dueDate)}', style: const TextStyle(fontSize: 12, color: AppColors.inkSoft)),
                          ]),
                        ),
                        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                          Text(_bdt(i.due), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                          Text(i.days > 0 ? '${i.days} days' : 'Not due', style: TextStyle(fontSize: 11.5, color: _bucketColors[agingBucketOf(i.days)])),
                        ]),
                      ]),
                    ),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _CustomerSheet extends StatefulWidget {
  const _CustomerSheet({required this.load});
  final Future<List<({String id, String label})>> Function(String search) load;

  @override
  State<_CustomerSheet> createState() => _CustomerSheetState();
}

class _CustomerSheetState extends State<_CustomerSheet> {
  List<({String id, String label})>? _rows;
  var _seq = 0;

  @override
  void initState() {
    super.initState();
    _search('');
  }

  Future<void> _search(String term) async {
    final n = ++_seq;
    try {
      final rows = await widget.load(term);
      if (mounted && n == _seq) setState(() => _rows = rows);
    } on SalesException {
      if (mounted && n == _seq) setState(() => _rows = const []);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.65,
            child: Column(children: [
              const Text('Customer', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
              const SizedBox(height: 8),
              TextField(autofocus: true, onChanged: _search, decoration: InputDecoration(hintText: 'Search name, code or phone', prefixIcon: const Icon(Icons.search_rounded), border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)))),
              const SizedBox(height: 6),
              Expanded(
                child: _rows == null
                    ? const Center(child: LogoLoader(size: 48, wait: false))
                    : ListView(children: [
                        ListTile(title: const Text('All Customers'), onTap: () => Navigator.pop(context, (id: '', label: ''))),
                        for (final c in _rows!) ListTile(title: Text(c.label), onTap: () => Navigator.pop(context, c)),
                      ]),
              ),
            ]),
          ),
        ),
      );
}
