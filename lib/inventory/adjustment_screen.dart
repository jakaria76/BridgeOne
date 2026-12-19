import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField;
import '../sales/quotation_screen.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'adjustment_api.dart';
import 'adjustment_form_screen.dart';
import 'inventory_widgets.dart';
import 'purchase_form_screen.dart' show ItemCodeScanner, scanItemCode;
import 'transfer_request_api.dart' show SalesException, SalesScope;

/// [office] is a name; null = all.
typedef _Filter = ({String? office, String? type, DateTime from, DateTime to, String? status});

Color _statusColor(String status) => switch (status) {
      'Approved' => const Color(0xFF166534),
      'Rejected' => AppColors.danger,
      'Closed' => AppColors.inkMuted,
      _ => const Color(0xFFB45309),
    };

String signedQty(double v) => '${v > 0 ? '+' : ''}${inventoryFigure(v)}';

/// A sheet's title with its close button.
class _SheetTitle extends StatelessWidget {
  const _SheetTitle(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(child: Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink))),
        IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded, color: AppColors.inkSoft)),
      ]);
}

/// Inventory › Stock Adjustment: the adjustments and disposals of a period. "+ Create" writes one.
class AdjustmentScreen extends StatefulWidget {
  const AdjustmentScreen({super.key, required this.auth, this.now, this.scanner = scanItemCode});
  final AuthService auth;
  final DateTime? now;
  final ItemCodeScanner scanner;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => AdjustmentScreen(auth: auth)));

  @override
  State<AdjustmentScreen> createState() => _AdjustmentScreenState();
}

class _AdjustmentScreenState extends State<AdjustmentScreen> {
  late final _api = AdjustmentApi(widget.auth.db, userId: widget.auth.user!.id, now: widget.now);
  final _search = TextEditingController();
  SalesScope? _scope;
  List<StockAdjustment>? _rows;
  String? _error;

  /// The last month.
  _Filter get _month => (office: null, type: null, from: DateTime(_api.today.year, _api.today.month, _api.today.day - 31), to: _api.today, status: null);
  late _Filter _filter = _month;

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
    super.dispose();
  }

  Future<void> _load() async {
    final round = ++_round;
    setState(() => _error = null);
    try {
      final scope = _scope ?? await _api.scope();
      if (!mounted) return;
      if (_scope == null) setState(() => _scope = scope);
      final rows = await _api.list(scope, from: _filter.from, to: _filter.to);
      if (mounted && round == _round) setState(() => _rows = rows);
    } on SalesException catch (e) {
      if (mounted && round == _round) setState(() => _error = e.message);
    }
  }

  Future<T?> _sheet<T>(Widget child) {
    FocusScope.of(context).unfocus();
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => SafeArea(child: child),
    );
  }

  Future<void> _create() async {
    final dispose = await _sheet<bool>(Builder(
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const _SheetTitle('Create'),
          const SizedBox(height: 8),
          InventoryLightButton(label: 'Stock Adjustment', icon: Icons.tune_rounded, onPressed: () => Navigator.pop(context, false)),
          const SizedBox(height: 10),
          InventoryLightButton(label: 'Dispose', icon: Icons.delete_sweep_rounded, onPressed: () => Navigator.pop(context, true)),
        ]),
      ),
    ));
    if (dispose == null || !mounted) return;
    final number = await AdjustmentFormScreen.open(context, api: _api, scope: _scope!, dispose: dispose, scanner: widget.scanner);
    if (number == null || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('$number saved. The stock changes when it is approved.')));
    await _load();
  }

  Future<void> _openFilter() async {
    final scope = _scope;
    if (scope == null) return;
    final picked = await _sheet<_Filter>(_FilterSheet(initial: _filter, reset: _month, offices: [for (final o in scope.offices) o.name]));
    if (picked == null || !mounted) return;
    final dates = picked.from != _filter.from || picked.to != _filter.to;
    setState(() {
      _filter = picked;
      if (dates) _rows = null;
    });
    if (dates) await _load();
  }

  Widget _card(StockAdjustment a) => InventoryDocumentCard(
        number: a.number,
        pill: InventoryPill(a.status, _statusColor(a.status)),
        subtitle: '${orderDate(a.date)} · ${a.typeName}',
        party: [a.warehouse, a.office].where((v) => v.isNotEmpty).join(' · '),
        notes: ['${a.lines.length} ${a.lines.length == 1 ? 'item' : 'items'} · Net ${signedQty(a.net)}', a.remarks],
        links: [InventoryLink('View', Icons.visibility_rounded, () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AdjustmentDetailsScreen(row: a))))],
      );

  @override
  Widget build(BuildContext context) {
    final rows = _rows, f = _filter;
    final shown = [
      for (final a in rows ?? const <StockAdjustment>[])
        if ((f.office == null || a.office == f.office) && (f.type == null || a.type == f.type) && (f.status == null || a.status == f.status) && a.matches(_search.text)) a,
    ];
    return Scaffold(
      floatingActionButton: (_scope?.may('create') ?? false) ? SalesGradientFab(label: 'Create', onPressed: _create) : null,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Stock Adjustment'),
              InventorySearchBar(controller: _search, hint: 'Search…', onChanged: (_) => setState(() {}), onFilter: _openFilter, filtered: f != _month),
              Expanded(
                child: rows == null && _error == null
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _load,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(12, 8, 12, 100 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
                            if (rows != null && shown.isEmpty) const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No adjustments', text: 'Stock adjustments and disposals in the selected dates appear here.'),
                            for (final a in shown) Padding(padding: const EdgeInsets.only(bottom: 12), child: _card(a)),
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

class AdjustmentDetailsScreen extends StatelessWidget {
  const AdjustmentDetailsScreen({super.key, required this.row});
  final StockAdjustment row;

  @override
  Widget build(BuildContext context) {
    final a = row;
    String or(String v) => v.isEmpty ? 'N/A' : v;
    const soft = TextStyle(fontSize: 13.5, color: AppColors.inkSoft);
    return InventoryDetailsPage(title: 'View Adjustment', children: [
      InventoryCard(title: a.number, trailing: InventoryPill(a.status, _statusColor(a.status)), children: [
        InventoryInfo('Type', or(a.typeName)),
        InventoryInfo('Office', or(a.office)),
        InventoryInfo('Warehouse', or(a.warehouse)),
        InventoryInfo('Date', orderDate(a.date)),
        InventoryInfo('Entry Date', orderDate(a.createdAt)),
        if (a.disposeGl.isNotEmpty) InventoryInfo('Dispose GL', a.disposeGl),
        InventoryInfo('Created By', or(a.createdBy)),
        if (a.actionBy.isNotEmpty) InventoryInfo(a.status == 'Rejected' ? 'Rejected By' : 'Approved By', a.actionBy),
        InventoryInfo('Remarks', or(a.remarks)),
        if (a.reviewComment.isNotEmpty) InventoryInfo('Review Comment', a.reviewComment),
      ]),
      Text('Items (${a.lines.length}) · Net ${signedQty(a.net)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.ink)),
      for (final (i, l) in a.lines.indexed)
        InventorySurface(
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 28, child: Text('${i + 1}', style: const TextStyle(fontSize: 14, height: 1.5, color: AppColors.inkSoft))),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l.name, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                Text(l.code, style: soft),
                if ((l.remarks ?? '').isNotEmpty) Text(l.remarks!.replaceAll(' | ', ' · '), style: soft),
              ]),
            ),
            const SizedBox(width: 10),
            Text('${signedQty(l.qty)} ${l.uom}', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: l.qty < 0 ? AppColors.danger : const Color(0xFF166534))),
          ]),
        ),
    ]);
  }
}

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.initial, required this.reset, required this.offices});
  final _Filter initial, reset;
  final List<String> offices;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late String? _office = widget.initial.office, _type = widget.initial.type, _status = widget.initial.status;
  late DateTime _from = widget.initial.from, _to = widget.initial.to;

  /// [options]: stored value → its name.
  Widget _choice(String label, String? value, Map<String, String> options, ValueChanged<String?> set) => SalesTapField(
        label: label,
        value: value == null ? 'All' : options[value],
        icon: Icons.keyboard_arrow_down_rounded,
        onTap: () async {
          final p = await pickInventory<String>(context, label, [for (final e in {'': 'All', ...options}.entries) (value: e.key, title: e.value, subtitle: null, search: '')]);
          if (p?.value != null && mounted) setState(() => set(p!.value!.isEmpty ? null : p.value));
        },
      );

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
    const gap = SizedBox(height: 12);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const _SheetTitle('Filter'),
        gap,
        _choice('Office', _office, {for (final o in widget.offices) o: o}, (v) => _office = v),
        gap,
        _choice('Type', _type, adjustmentTypes, (v) => _type = v),
        gap,
        _date('From Date', _from, (v) => _from = v),
        gap,
        _date('To Date', _to, (v) => _to = v),
        if (wrong) const Padding(padding: EdgeInsets.only(top: 8), child: Text('From Date must be on or before To Date.', style: TextStyle(fontSize: 13, color: AppColors.danger))),
        gap,
        _choice('Status', _status, {for (final s in adjustmentStatuses) s: s}, (v) => _status = v),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: InventoryResetButton(onPressed: () => Navigator.pop(context, widget.reset))),
          const SizedBox(width: 10),
          Expanded(child: SalesPrimaryButton(label: 'View', onPressed: wrong ? null : () => Navigator.pop<_Filter>(context, (office: _office, type: _type, from: _from, to: _to, status: _status)))),
        ]),
      ]),
    );
  }
}
