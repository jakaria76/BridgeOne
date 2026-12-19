import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField;
import '../sales/quotation_screen.dart';
import '../sales/sales_pricing.dart' show salesDay;
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'inventory_widgets.dart';
import 'store_requisition_api.dart';
import 'store_requisition_form_screen.dart';
import 'transfer_request_api.dart' show SalesException, SalesScope;

typedef _Filter = ({DateTime from, DateTime to, ({String id, String name})? office});

Color _statusColor(String status) => switch (status) {
      'Pending' => const Color(0xFFB45309),
      'Rejected' => AppColors.danger,
      _ => const Color(0xFF166534),
    };

String _or(String? v) => (v ?? '').trim().isEmpty ? 'N/A' : v!.trim();
String _day(DateTime? d) => d == null ? 'N/A' : salesDay(d).split('-').reversed.join('-');

/// Inventory › Store Requisition: the unit's requisitions, and per item what was requested
/// and issued in a period. "+ Requisition" raises a new one.
class StoreRequisitionScreen extends StatefulWidget {
  const StoreRequisitionScreen({super.key, required this.auth, this.now});
  final AuthService auth;
  final DateTime? now;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoreRequisitionScreen(auth: auth)));

  @override
  State<StoreRequisitionScreen> createState() => _StoreRequisitionScreenState();
}

class _StoreRequisitionScreenState extends State<StoreRequisitionScreen> {
  late final _api = StoreRequisitionApi(widget.auth.db, userId: widget.auth.user!.id, now: widget.now);
  final _search = TextEditingController(), _itemSearch = TextEditingController();
  var _summary = false;
  SalesScope? _scope;
  List<StoreRequisition>? _rows;
  String? _error;

  /// Of the summary; today only, as in the ERP.
  late _Filter _filter = _today;
  _Filter get _today => (from: _api.today, to: _api.today, office: null);

  /// Counts the loads, so an older answer never replaces a newer one.
  var _round = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    _itemSearch.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final round = ++_round;
    setState(() => _error = null);
    try {
      final scope = _scope ?? await _api.scope();
      if (!mounted) return;
      if (_scope == null) setState(() => _scope = scope);
      final rows = await _api.list(scope);
      if (mounted && round == _round) setState(() => _rows = rows);
    } on SalesException catch (e) {
      if (mounted && round == _round) setState(() => _error = e.message);
    }
  }

  Future<void> _openForm([StoreRequisition? old]) async {
    final saved = await StoreRequisitionFormScreen.open(context, api: _api, scope: _scope!, old: old);
    if (!mounted) return;
    if (saved != null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('$saved saved.')));
    }
    // Also after leaving an edit: it may have been refused because the requisition was reviewed.
    if (saved != null || old != null) await _load();
  }

  Future<void> _openFilter() async {
    FocusScope.of(context).unfocus();
    final scope = _scope;
    if (scope == null) return;
    final picked = await showModalBottomSheet<_Filter>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _FilterSheet(initial: _filter, reset: _today, offices: scope.offices),
    );
    if (picked != null && mounted) setState(() => _filter = picked);
  }

  List<Widget> _cards(List<StoreRequisition> rows) {
    if (!_summary) {
      final scope = _scope!;
      return [
        for (final r in rows)
          if (r.matches(_search.text))
            StoreRequisitionCard(row: r, links: [
              InventoryLink('View', Icons.visibility_rounded, () => StoreRequisitionDetailsScreen.open(context, api: _api, scope: scope, row: r)),
              InventoryLink('Edit', Icons.edit_rounded, r.editable && scope.may('edit') ? () => _openForm(r) : null),
            ]),
      ];
    }
    final term = _itemSearch.text.trim().toLowerCase();
    return [
      for (final s in StoreRequisitionApi.summary(rows, from: _filter.from, to: _filter.to, officeId: _filter.office?.id))
        if ([s.code, s.name, s.category].any((v) => v.toLowerCase().contains(term)))
          InventorySurface(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(s.name, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
              Text('${s.code} · ${s.category} · ${s.uom}', style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
              const SizedBox(height: 10),
              InventoryFigures(
                [('Total Req. Qty', inventoryFigure(s.requested)), ('Issued Qty', inventoryFigure(s.issued)), ('Pending Qty', inventoryFigure(s.pending))],
                highlight: s.pending > 0 ? 'Pending Qty' : null,
              ),
            ]),
          ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final cards = rows == null ? const <Widget>[] : _cards(rows);
    return Scaffold(
      floatingActionButton: !_summary && (_scope?.may('create') ?? false) ? SalesGradientFab(label: 'Requisition', onPressed: _openForm) : null,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Store Requisition'),
              InventoryTabs(labels: const ['Requisition List', 'Store Requisition Summary'], selected: _summary ? 1 : 0, onSelect: (i) => setState(() => _summary = i == 1)),
              InventorySearchBar(
                key: ValueKey(_summary),
                controller: _summary ? _itemSearch : _search,
                hint: _summary ? 'Search item' : 'Search requisition',
                onChanged: (_) => setState(() {}),
                onFilter: _summary ? _openFilter : null,
              ),
              Expanded(
                child: rows == null && _error == null
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _load,
                        child: ListView(
                          key: ValueKey(_summary),
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(12, 8, 12, 100 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
                            if (rows != null && cards.isEmpty)
                              _summary
                                  ? const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No summary yet', text: 'Requisitioned items appear here once a requisition falls inside the selected dates.')
                                  : const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No requisitions', text: 'Requisitions you raise appear here with their status.'),
                            for (final c in cards) Padding(padding: const EdgeInsets.only(bottom: 12), child: c),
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

/// A requisition in a list, with its [links].
class StoreRequisitionCard extends StatelessWidget {
  const StoreRequisitionCard({super.key, required this.row, required this.links});
  final StoreRequisition row;
  final List<Widget> links;

  @override
  Widget build(BuildContext context) => InventoryDocumentCard(
        number: row.number,
        pill: InventoryPill(row.status, _statusColor(row.status)),
        subtitle: salesDay(row.date),
        party: '${_or(row.forType)}: ${_or(row.forName)}',
        notes: [row.remarks ?? ''],
        links: links,
      );
}

/// A requisition in full, with what its warehouse has of each item now.
class StoreRequisitionDetailsScreen extends StatefulWidget {
  const StoreRequisitionDetailsScreen({super.key, required this.api, required this.scope, required this.row});
  final StoreRequisitionApi api;
  final SalesScope scope;
  final StoreRequisition row;

  static Future<void> open(BuildContext context, {required StoreRequisitionApi api, required SalesScope scope, required StoreRequisition row}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoreRequisitionDetailsScreen(api: api, scope: scope, row: row)));

  @override
  State<StoreRequisitionDetailsScreen> createState() => _StoreRequisitionDetailsScreenState();
}

class _StoreRequisitionDetailsScreenState extends State<StoreRequisitionDetailsScreen> {
  Map<String, double>? _stock;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final id = widget.row.warehouseId;
    if (id == null) return;
    setState(() => _error = null);
    try {
      final stock = await widget.api.requests.stock(widget.scope, id);
      if (mounted) setState(() => _stock = stock);
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.row, stock = _stock;
    const soft = TextStyle(fontSize: 13.5, color: AppColors.inkSoft);
    return InventoryDetailsPage(title: 'View Requisition', children: [
      InventoryCard(title: r.number, children: [
        InventoryInfo('Project', r.forType == 'Project' ? _or(r.forName) : 'N/A'),
        if (r.forType != 'Project' && r.forType.isNotEmpty) InventoryInfo(r.forType, _or(r.forName)),
        InventoryInfo('Office Name', _or(r.office)),
        InventoryInfo('Warehouse', _or(r.warehouse)),
        InventoryInfo('Request Date', _day(r.date)),
        InventoryInfo('Expected Date', _day(r.expectedDate)),
        InventoryInfo('Status', r.status),
        InventoryInfo('Created By', _or(r.createdBy)),
        InventoryInfo('Remarks', _or(r.remarks)),
        InventoryInfo('Review Comment', _or(r.reviewComment)),
      ]),
      Text('Items (${r.lines.length}) · Total ${inventoryFigure(r.qty)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.ink)),
      if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
      if (r.warehouseId != null && stock == null && _error == null)
        const Padding(padding: EdgeInsets.all(40), child: Center(child: LogoLoader()))
      else
        for (final (i, l) in r.lines.indexed)
          () {
            // What is still to be issued and is not in stock.
            final have = stock == null ? null : stock[l.itemId] ?? 0;
            final short = have == null || have >= l.openQty ? 0.0 : l.openQty - have;
            return InventorySurface(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 28, child: Text('${i + 1}', style: const TextStyle(fontSize: 14, height: 1.5, color: AppColors.inkSoft))),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(l.name, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                      Text([l.code, l.uom, if (l.batch) 'Batch'].join(' · '), style: soft),
                      if ((l.remarks ?? '').isNotEmpty) Text(l.remarks!, style: soft),
                    ]),
                  ),
                ]),
                const SizedBox(height: 10),
                InventoryFigures(
                  [
                    ('Requested Qty', inventoryFigure(l.qty)),
                    ('Current Stock', have == null ? '—' : inventoryFigure(have)),
                    ('Shortage', have == null ? '—' : inventoryFigure(short)),
                    if (l.issuedQty > 0) ('Issued Qty', inventoryFigure(l.issuedQty)),
                  ],
                  highlight: short > 0 ? 'Shortage' : null,
                ),
              ]),
            );
          }(),
    ]);
  }
}

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.initial, required this.reset, required this.offices});
  final _Filter initial, reset;
  final List<({String id, String name})> offices;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late DateTime _from = widget.initial.from, _to = widget.initial.to;
  late ({String id, String name})? _office = widget.initial.office;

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
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Filter', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
          const SizedBox(height: 16),
          SalesTapField(
            label: 'Office',
            value: _office?.name ?? 'All',
            icon: Icons.keyboard_arrow_down_rounded,
            onTap: () async {
              final p = await pickInventory<({String id, String name})>(context, 'Office', [for (final o in widget.offices) (value: o, title: o.name, subtitle: null, search: '')], clearable: true);
              if (p != null && mounted) setState(() => _office = p.value);
            },
          ),
          const SizedBox(height: 12),
          _date('From Date', _from, (v) => _from = v),
          const SizedBox(height: 12),
          _date('To Date', _to, (v) => _to = v),
          if (wrong) const Padding(padding: EdgeInsets.only(top: 8), child: Text('From Date must be on or before To Date.', style: TextStyle(fontSize: 13, color: AppColors.danger))),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: InventoryResetButton(onPressed: () => Navigator.pop(context, widget.reset))),
            const SizedBox(width: 10),
            Expanded(child: SalesPrimaryButton(label: 'View', onPressed: wrong ? null : () => Navigator.pop<_Filter>(context, (from: _from, to: _to, office: _office)))),
          ]),
        ]),
      ),
    );
  }
}
