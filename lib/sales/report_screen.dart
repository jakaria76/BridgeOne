import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import 'quotation_screen.dart';
import 'report_api.dart';
import 'target_report_screen.dart';

const _icons = <String, IconData>{
  'Sales Target Report': Icons.track_changes_rounded,
  'Commission Report': Icons.inventory_2_rounded,
  'Sales Report By Customer': Icons.groups_rounded,
  'Sales Report By Item': Icons.category_rounded,
  'Sales Report By Salesforce': Icons.hub_rounded,
  'Sales Report By Territory': Icons.location_on_rounded,
  'Customer Wise Ledger Report': Icons.account_balance_wallet_rounded,
  'Over Due Reports': Icons.schedule_rounded,
  'Month Wise Sales Report': Icons.calendar_month_rounded,
  'Sales Delivery Report': Icons.local_shipping_rounded,
  'Customer Wise Due Report': Icons.face_rounded,
  'Product Wise Sales Report': Icons.shopping_bag_rounded,
  'Territory Wise Sales Report': Icons.map_rounded,
  'Sales And Collection Report': Icons.bar_chart_rounded,
  'Sales Details Report': Icons.show_chart_rounded,
  'Sales Aging Report': Icons.view_week_rounded,
  'Target Vs Achievement Report': Icons.auto_graph_rounded,
  'Field Collection Report': Icons.collections_bookmark_rounded,
  'Transaction Detail Report': Icons.receipt_long_rounded,
  'Sales Analysis Report': Icons.analytics_rounded,
  'Sales Order Status Report': Icons.fact_check_rounded,
  'Customer Credit Limit Utilization Report': Icons.credit_score_rounded,
  'Sales Return Details Report': Icons.assignment_return_rounded,
  'Employee Wise Sales Collection': Icons.badge_rounded,
};

String _fmt(Object? v, ColumnKind kind) {
  if (v == null) return '—';
  if (v is! num) return '$v';
  return switch (kind) {
    ColumnKind.amount => taka(v.toDouble()).replaceFirst('৳ ', ''),
    ColumnKind.percent => '${v.toStringAsFixed(2)}%',
    ColumnKind.qty || ColumnKind.number => v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), ''),
    _ => '$v',
  };
}

/// Sales › Sales Report: the 24 reports, searchable.
class SalesReportListScreen extends StatefulWidget {
  const SalesReportListScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SalesReportListScreen(auth: auth)));

  @override
  State<SalesReportListScreen> createState() => _SalesReportListScreenState();
}

class _SalesReportListScreenState extends State<SalesReportListScreen> {
  var _term = '';

  void _open(ReportDef def) {
    if (def.key == 'target') {
      TargetReportScreen.open(context, widget.auth);
    } else {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReportScreen(auth: widget.auth, def: def)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = _term.toLowerCase();
    final shown = [for (final r in salesReports) if (t.isEmpty || r.label.toLowerCase().contains(t) || (r.erpName ?? '').toLowerCase().contains(t)) r];
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Sales Report'),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: TextField(
                  onChanged: (v) => setState(() => _term = v.trim()),
                  decoration: InputDecoration(
                    hintText: 'Search ${salesReports.length} sales reports',
                    prefixIcon: const Icon(Icons.search_rounded),
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.85),
                    contentPadding: const EdgeInsets.symmetric(vertical: 16),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: Colors.white)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: Colors.white)),
                  ),
                ),
              ),
              Expanded(
                child: ListView.separated(
                  padding: EdgeInsets.fromLTRB(16, 6, 16, 24 + MediaQuery.paddingOf(context).bottom),
                  itemCount: shown.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (_, i) {
                    final r = shown[i];
                    return Material(
                      color: Colors.white.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(20),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => _open(r),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
                          child: Row(children: [
                            Container(
                              width: 50,
                              height: 50,
                              decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFF3B82F6), Color(0xFF2563EB)], begin: Alignment.topLeft, end: Alignment.bottomRight), borderRadius: BorderRadius.circular(16)),
                              child: Icon(_icons[r.label] ?? Icons.description_rounded, color: Colors.white),
                            ),
                            const SizedBox(width: 16),
                            Expanded(child: Text(r.label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500, color: AppColors.ink))),
                            const Icon(Icons.chevron_right_rounded, color: AppColors.inkSoft),
                          ]),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// One report: its filters, View, a total card and a card per row; Share sends it as CSV.
class ReportScreen extends StatefulWidget {
  const ReportScreen({super.key, required this.auth, required this.def});
  final AuthService auth;
  final ReportDef def;

  @override
  State<ReportScreen> createState() => _ReportScreenState();
}

class _ReportScreenState extends State<ReportScreen> {
  late final _api = SalesReportApi(widget.auth.db, userId: widget.auth.user!.id);
  SalesScope? _scope;
  ReportOptions? _options;
  String? _officeId, _groupId, _personId, _territoryId, _categoryId;
  ({String id, String label})? _customer;
  late DateTime? _from = _api.today.subtract(const Duration(days: 30)), _to = _api.today;
  var _summary = false;
  var _viewBy = 'EMPLOYEE';
  final _utilization = TextEditingController();
  ReportResult? _result;
  var _loading = false;
  String? _error;

  bool has(ReportFilter f) => widget.def.filters.contains(f);

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _utilization.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    try {
      final scope = await _api.scope();
      final options = await _api.options(scope);
      if (!mounted) return;
      setState(() {
        _scope = scope;
        _options = options;
      });
      // Reports that need a customer wait for one; the rest show at once.
      if (!widget.def.required.contains(ReportFilter.customer)) await _view();
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _view() async {
    final scope = _scope;
    if (scope == null) return _start();
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await _api.run(
        scope,
        widget.def,
        ReportQuery(
          officeId: has(ReportFilter.office) ? _officeId : null,
          customerGroupId: has(ReportFilter.customerGroup) ? _groupId : null,
          customerId: has(ReportFilter.customer) ? _customer?.id : null,
          salesPersonId: has(ReportFilter.salesPerson) ? _personId : null,
          territoryId: has(ReportFilter.territory) ? _territoryId : null,
          categoryId: has(ReportFilter.category) ? _categoryId : null,
          from: has(ReportFilter.from) ? _from : null,
          to: has(ReportFilter.to) ? _to : null,
          summary: _summary,
          utilization: double.tryParse(_utilization.text.trim()),
          viewBy: _viewBy,
        ),
      );
      if (mounted) {
        setState(() {
          _result = r;
          _loading = false;
        });
      }
    } on SalesException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    }
  }

  Future<String?> _pick(String title, List<({String id, String name})> options, String all) => showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        builder: (_) => SalesPickSheet(title: title, options: [(id: '', name: all), ...options]),
      );

  Future<void> _pickCustomer() async {
    final scope = _scope;
    if (scope == null) return;
    final picked = await showModalBottomSheet<({String id, String label})?>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => SalesCustomerSheet(load: (s) => _api.customers(scope, s), required: widget.def.required.contains(ReportFilter.customer)),
    );
    if (picked != null && mounted) setState(() => _customer = picked.id.isEmpty ? null : picked);
  }

  Future<void> _share() async {
    final r = _result;
    if (r != null) await shareReportCsv(r);
  }

  @override
  Widget build(BuildContext context) {
    final o = _options;
    final r = _result;
    String? name(List<({String id, String name})>? list, String? id) => list?.where((e) => e.id == id).firstOrNull?.name;
    Widget pickField(String label, String? value, List<({String id, String name})>? list, String all, ValueChanged<String?> set) => SalesTapField(
          label: label,
          value: value,
          placeholder: all,
          icon: Icons.keyboard_arrow_down_rounded,
          onTap: list == null
              ? null
              : () async {
                  final v = await _pick(label, list, all);
                  if (v != null) setState(() => set(v.isEmpty ? null : v));
                },
        );
    Widget date(String label, DateTime? v, ValueChanged<DateTime> set) => SalesTapField(
          label: label,
          required: widget.def.required.contains(label == 'From Date' ? ReportFilter.from : ReportFilter.to),
          value: v == null ? null : quotationDate(v),
          placeholder: label,
          icon: Icons.calendar_month_rounded,
          onTap: () async {
            final p = await showDatePicker(context: context, initialDate: v ?? _api.today, firstDate: DateTime(2020), lastDate: DateTime(_api.today.year + 2), helpText: label);
            if (p != null) setState(() => set(p));
          },
        );
    final fields = <Widget>[
      if (has(ReportFilter.viewBy))
        DropdownButtonFormField<String>(
          initialValue: _viewBy,
          decoration: salesFieldDecoration('View By'),
          items: const [DropdownMenuItem(value: 'EMPLOYEE', child: Text('Employee')), DropdownMenuItem(value: 'ITEM', child: Text('Item'))],
          onChanged: (v) => setState(() => _viewBy = v ?? 'EMPLOYEE'),
        ),
      if (has(ReportFilter.office) && (_scope?.offices.length ?? 0) > 1) pickField('Office', name(o?.offices, _officeId), o?.offices, 'All offices', (v) => _officeId = v),
      if (has(ReportFilter.customerGroup)) pickField('Customer Group', name(o?.groups, _groupId), o?.groups, 'All groups', (v) => _groupId = v),
      if (has(ReportFilter.customer))
        SalesTapField(label: 'Customer', required: widget.def.required.contains(ReportFilter.customer), value: _customer?.label, placeholder: 'All customers', icon: Icons.keyboard_arrow_down_rounded, onTap: _pickCustomer),
      if (has(ReportFilter.salesPerson)) pickField('Sales Force', name(o?.salesPersons, _personId), o?.salesPersons, 'All sales forces', (v) => _personId = v),
      if (has(ReportFilter.territory)) pickField('Base', name(o?.territories, _territoryId), o?.territories, 'All bases', (v) => _territoryId = v),
      if (has(ReportFilter.category)) pickField('Item Category', name(o?.categories, _categoryId), o?.categories, 'All categories', (v) => _categoryId = v),
      if (has(ReportFilter.utilization))
        TextField(
          controller: _utilization,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
          decoration: salesFieldDecoration('Utilization at least (%)'),
        ),
    ];
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              QuotationHeader(
                title: widget.def.label,
                trailing: r == null || r.rows.isEmpty ? null : IconButton(tooltip: 'Share as CSV', onPressed: _share, icon: const Icon(Icons.ios_share_rounded, color: AppColors.ink)),
              ),
              Expanded(
                child: LogoRefresh(
                  onRefresh: _view,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(16, 14, 16, 32 + MediaQuery.paddingOf(context).bottom),
                    children: [
                      for (var i = 0; i < fields.length; i += 2)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Expanded(child: fields[i]),
                            const SizedBox(width: 10),
                            Expanded(child: i + 1 < fields.length ? fields[i + 1] : const SizedBox.shrink()),
                          ]),
                        ),
                      if (has(ReportFilter.from))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(children: [
                            Expanded(child: date('From Date', _from, (v) => _from = v)),
                            const SizedBox(width: 10),
                            Expanded(child: date('To Date', _to, (v) => _to = v)),
                          ]),
                        ),
                      if (has(ReportFilter.summary))
                        CheckboxListTile(
                          value: _summary,
                          onChanged: (v) => setState(() => _summary = v ?? false),
                          controlAffinity: ListTileControlAffinity.leading,
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Summary', style: TextStyle(fontSize: 16, color: AppColors.inkSoft)),
                        ),
                      const SizedBox(height: 6),
                      SalesPrimaryButton(label: 'View', busy: _loading && _scope != null, onPressed: _loading && _scope != null ? null : _view),
                      const SizedBox(height: 18),
                      if (_error != null) QuotationProblem(text: _error!, onRetry: _view),
                      if (_loading && r == null && _error == null)
                        const Padding(padding: EdgeInsets.only(top: 40), child: Center(child: LogoLoader()))
                      else if (r != null && r.rows.isEmpty && _error == null)
                        const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No Data Found', text: 'Change the filters above and search again.')
                      else if (r != null && _error == null) ..._results(r),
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

  List<Widget> _results(ReportResult r) => reportResultViews(r);
}

/// Shares [r] as CSV.
Future<void> shareReportCsv(ReportResult r) async {
  String cell(Object? v) {
    final s = v == null ? '' : '$v';
    return s.contains(RegExp('[,"\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
  }

  final csv = [
    r.columns.map((c) => cell(c.label)).join(','),
    for (final row in r.rows) r.columns.map((c) => cell(row[c.key])).join(','),
  ].join('\n');
  await SharePlus.instance.share(ShareParams(text: csv, subject: r.title));
}

/// A report's note, its total card and a card per row.
List<Widget> reportResultViews(ReportResult r) {
    final title = r.columns.firstWhere((c) => c.kind == ColumnKind.text, orElse: () => r.columns.first);
    final totals = [for (final c in r.columns) if (c.total) c];
    double sum(String key) => r.rows.fold(0.0, (s, row) => s + ((row[key] as num?)?.toDouble() ?? 0));
    return [
      if (r.note != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(r.note!, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted))),
      if (totals.isNotEmpty)
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(gradient: quotationGradient, borderRadius: BorderRadius.circular(20)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Total · ${r.rows.length} row${r.rows.length == 1 ? '' : 's'}', style: const TextStyle(fontSize: 13, color: Colors.white70)),
            const SizedBox(height: 6),
            Wrap(spacing: 18, runSpacing: 8, children: [
              for (final c in totals)
                Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(c.label, style: const TextStyle(fontSize: 12, color: Colors.white70)),
                  Text(_fmt(c.kind == ColumnKind.qty ? (sum(c.key) * 1000).round() / 1000 : sum(c.key), c.kind), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.white)),
                ]),
            ]),
          ]),
        )
      else
        Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('${r.rows.length} row${r.rows.length == 1 ? '' : 's'}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft))),
      for (final row in r.rows) ...[
        Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.94), borderRadius: BorderRadius.circular(18)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(_fmt(row[title.key], title.kind), style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(height: 6),
            for (final c in r.columns)
              if (c != title && row[c.key] != null && '${row[c.key]}'.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(flex: 5, child: Text(c.label, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted))),
                    Expanded(
                      flex: 6,
                      child: Text(
                        _fmt(row[c.key], c.kind),
                        textAlign: c.kind == ColumnKind.text || c.kind == ColumnKind.date ? TextAlign.left : TextAlign.right,
                        style: TextStyle(fontSize: 13.5, fontWeight: c.total ? FontWeight.w600 : FontWeight.w400, color: AppColors.ink),
                      ),
                    ),
                  ]),
                ),
          ]),
        ),
        const SizedBox(height: 10),
      ],
    ];
}

/// A searchable list of choices; pops the picked id (an empty one for "All").
class SalesPickSheet extends StatefulWidget {
  const SalesPickSheet({super.key, required this.title, required this.options});
  final String title;
  final List<({String id, String name})> options;

  @override
  State<SalesPickSheet> createState() => _PickSheetState();
}

class _PickSheetState extends State<SalesPickSheet> {
  var _term = '';

  @override
  Widget build(BuildContext context) {
    final t = _term.toLowerCase();
    final found = [for (final o in widget.options) if (t.isEmpty || o.name.toLowerCase().contains(t)) o];
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + MediaQuery.viewInsetsOf(context).bottom),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.6,
          child: Column(children: [
            Text(widget.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
            if (widget.options.length > 8) ...[
              const SizedBox(height: 8),
              TextField(onChanged: (v) => setState(() => _term = v.trim()), decoration: InputDecoration(hintText: 'Search', prefixIcon: const Icon(Icons.search_rounded), border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)))),
            ],
            const SizedBox(height: 6),
            Expanded(
              child: ListView.separated(
                itemCount: found.length,
                separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.line),
                itemBuilder: (_, i) => ListTile(title: Text(found[i].name), onTap: () => Navigator.pop(context, found[i].id)),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Picks a customer (an empty id = all) for a report.
class SalesCustomerSheet extends StatefulWidget {
  const SalesCustomerSheet({super.key, required this.load, required this.required});
  final Future<List<({String id, String label})>> Function(String search) load;
  final bool required;

  @override
  State<SalesCustomerSheet> createState() => _CustomerSheetState();
}

class _CustomerSheetState extends State<SalesCustomerSheet> {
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
                        if (!widget.required) ListTile(title: const Text('All customers'), onTap: () => Navigator.pop(context, (id: '', label: ''))),
                        for (final c in _rows!) ListTile(title: Text(c.label), onTap: () => Navigator.pop(context, c)),
                      ]),
              ),
            ]),
          ),
        ),
      );
}
