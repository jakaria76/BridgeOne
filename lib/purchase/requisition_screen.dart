import 'dart:async';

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
import 'requisition_api.dart';
import 'requisition_form_screen.dart';

String _n(double v) => taka(v).replaceFirst('৳ ', '');
String _iso(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

Color requisitionStatusColor(String label) => switch (label) {
      'Approved' => const Color(0xFF15803D),
      'Ordered' => const Color(0xFF0F766E),
      'Rejected' => AppColors.danger,
      'Closed' => AppColors.inkMuted,
      _ => const Color(0xFFB45309),
    };

typedef _Filter = ({String? officeId, String? warehouseId, String? target, String? section, DateTime? from, DateTime? to, String? status});

/// Purchase › Purchase Requisition: the requisitions (with View, Edit, Close, Reverse and New PR)
/// and the Requisition Summary (items of approved requisitions still to buy, with stock).
class RequisitionListScreen extends StatefulWidget {
  const RequisitionListScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => RequisitionListScreen(auth: auth)));

  @override
  State<RequisitionListScreen> createState() => _RequisitionListScreenState();
}

class _RequisitionListScreenState extends State<RequisitionListScreen> {
  late final _api = RequisitionApi(widget.auth.db, userId: widget.auth.user!.id);
  final _search = TextEditingController();
  Timer? _debounce;
  var _tab = 0;
  SalesScope? _scope;
  List<({String id, String name, String officeId})> _warehouses = const [];
  List<Requisition>? _rows;
  List<({String? itemId, String code, String name, String uom, String category, double qty, int requisitions, double stock})>? _summary;
  late _Filter _filter = (officeId: null, warehouseId: null, target: null, section: null, from: _api.today.subtract(const Duration(days: 31)), to: _api.today, status: null);
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final scope = _scope ?? await _api.scope();
      if (_warehouses.isEmpty) {
        final o = await _api.options(scope);
        _warehouses = o.warehouses;
      }
      final f = _filter;
      if (_tab == 0) {
        final rows = await _api.list(scope, search: _search.text, officeId: f.officeId, warehouseId: f.warehouseId, target: f.target, section: f.section, from: f.from, to: f.to, status: f.status);
        if (mounted) {
          setState(() {
            _scope = scope;
            _rows = rows;
          });
        }
      } else {
        final rows = await _api.summary(scope, search: _search.text, officeId: f.officeId, from: f.from, to: f.to);
        if (mounted) {
          setState(() {
            _scope = scope;
            _summary = rows;
          });
        }
      }
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _openForm({Requisition? edit, Requisition? copy}) async {
    final scope = _scope;
    if (scope == null) return;
    final saved = await RequisitionFormScreen.open(context, api: _api, scope: scope, edit: edit, copy: copy);
    if (saved == null || !mounted) return;
    _toast(edit != null ? 'Requisition ${edit.number} updated.' : 'Requisition $saved created.');
    setState(() => _rows = null);
    await _load();
  }

  Future<void> _act(Requisition r, String action) async {
    final close = action == 'CANCEL';
    final comment = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(close ? 'Close ${r.number}?' : 'Reverse ${r.number}?'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(close ? 'The requisition is closed and will not be bought.' : 'It goes back to Pending and its approval starts over.'),
          const SizedBox(height: 12),
          TextField(controller: comment, maxLength: 300, decoration: salesFieldDecoration('Comment').copyWith(counterText: '')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(
            style: close ? FilledButton.styleFrom(backgroundColor: AppColors.danger) : null,
            onPressed: () => Navigator.pop(d, true),
            child: Text(close ? 'Close' : 'Reverse'),
          ),
        ],
      ),
    );
    final text = comment.text;
    comment.dispose();
    if (ok != true || !mounted) return;
    try {
      await _api.act(_scope!, r.id, action, comment: text);
      _toast('${r.number} ${close ? 'closed' : 'reversed to Pending'}.');
      await _load();
    } on SalesException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _openFilter() async {
    final scope = _scope;
    if (scope == null) return;
    final picked = await showModalBottomSheet<_Filter>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _FilterSheet(scope: scope, warehouses: _warehouses, initial: _filter, today: _api.today, summary: _tab == 1),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _filter = picked;
      _rows = null;
      _summary = null;
    });
    await _load();
  }

  void _view(Requisition r) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        builder: (_) => _ViewSheet(req: r),
      );

  @override
  Widget build(BuildContext context) {
    final canCreate = _scope?.may('create') ?? false;
    final loading = (_tab == 0 ? _rows == null : _summary == null) && _error == null;
    return Scaffold(
      floatingActionButton: canCreate && _tab == 0 ? SalesGradientFab(label: 'Requisition', onPressed: () => _openForm()) : null,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Purchase Requisition'),
              Container(
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.5), border: const Border(bottom: BorderSide(color: Colors.white))),
                child: Row(children: [
                  for (final (i, label) in const ['Purchase Requisition', 'Requisition Summary'].indexed)
                    InkWell(
                      onTap: () {
                        if (_tab == i) return;
                        setState(() {
                          _tab = i;
                          _error = null;
                          _search.clear();
                        });
                        _load();
                      },
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: _tab == i ? AppColors.accent : Colors.transparent, width: 3))),
                        child: Text(label, style: TextStyle(fontSize: 15.5, fontWeight: _tab == i ? FontWeight.w600 : FontWeight.w500, color: _tab == i ? AppColors.accent : AppColors.inkSoft)),
                      ),
                    ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _search,
                      onChanged: (_) {
                        _debounce?.cancel();
                        _debounce = Timer(const Duration(milliseconds: 350), _load);
                      },
                      decoration: InputDecoration(
                        hintText: _tab == 0 ? 'Search code / barcode' : 'Search item / barcode',
                        prefixIcon: const Icon(Icons.search_rounded),
                        filled: true,
                        fillColor: Colors.white.withValues(alpha: 0.85),
                        contentPadding: const EdgeInsets.symmetric(vertical: 16),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: const BorderSide(color: Colors.white)),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: const BorderSide(color: Colors.white)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Material(
                    color: Colors.white.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(20),
                    child: InkWell(
                      onTap: _openFilter,
                      borderRadius: BorderRadius.circular(20),
                      child: const SizedBox(width: 58, height: 58, child: Tooltip(message: 'Filter', child: Icon(Icons.tune_rounded, color: AppColors.accent))),
                    ),
                  ),
                ]),
              ),
              Expanded(
                child: loading
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _load,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(16, 8, 16, 100 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
                            if (_tab == 0 && _rows != null) ..._cards(_rows!),
                            if (_tab == 1 && _summary != null) ..._summaryCards(_summary!),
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

  List<Widget> _cards(List<Requisition> rows) {
    final scope = _scope!;
    return [
      if (rows.isEmpty) const QuotationEmpty(icon: Icons.assignment_rounded, title: 'No requisitions', text: 'Requisitions in this range appear here. Change the filter to see others.'),
      for (final r in rows) ...[
        _Frame(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(r.number, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink))),
              Text('• ${r.statusLabel}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: requisitionStatusColor(r.statusLabel))),
            ]),
            Text('${_iso(r.date)} · Due ${_iso(r.requiredDate)}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            const SizedBox(height: 8),
            Text([r.office, ?r.warehouse].join(' · '), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
            Text(r.target == 'Department' ? 'department: ${r.department}' : 'Employee: ${r.requestedBy}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            Text('Method: ${r.methodLabel}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            Text('By: ${r.history.firstOrNull?.by ?? r.requestedBy}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            if (r.orders.isNotEmpty) Text('PO: ${r.orders}', style: const TextStyle(fontSize: 13.5, color: Color(0xFF0F766E))),
            const SizedBox(height: 10),
            _Figures(cells: [('Quantity', _n(r.qty)), ('Budget', _n(r.budget)), ('PO Qty', _n(r.poQty)), ('Remaining', _n(r.remaining))]),
            const SizedBox(height: 6),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                _Action(icon: Icons.visibility_rounded, label: 'View', color: AppColors.accent, onTap: () => _view(r)),
                _Action(icon: Icons.edit_rounded, label: 'Edit', color: AppColors.accent, onTap: r.editable && scope.may('edit') ? () => _openForm(edit: r) : null),
                _Action(icon: Icons.close_rounded, label: 'Close', color: AppColors.danger, onTap: r.closable && scope.may('delete') ? () => _act(r, 'CANCEL') : null),
                if (r.reversible) _Action(icon: Icons.history_rounded, label: 'Reverse', color: const Color(0xFFB45309), onTap: scope.may('edit') ? () => _act(r, 'REVERSE') : null),
                _Action(icon: Icons.copy_rounded, label: 'New PR', color: AppColors.accent, onTap: scope.may('create') ? () => _openForm(copy: r) : null),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 12),
      ],
    ];
  }

  List<Widget> _summaryCards(List<({String? itemId, String code, String name, String uom, String category, double qty, int requisitions, double stock})> rows) => [
        if (rows.isEmpty) const QuotationEmpty(icon: Icons.inventory_2_rounded, title: 'Nothing to buy', text: 'Items of approved requisitions without a purchase order appear here.'),
        for (final r in rows) ...[
          _Frame(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(r.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
              Text('${r.code} · ${r.uom}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
              Text(r.category, style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
              const SizedBox(height: 10),
              _Figures(
                cells: [('Quantity', _n(r.qty)), ('Current Stock', _n(r.stock))],
                highlightFirst: true,
                onFirst: () => _toast('${r.requisitions} approved requisition${r.requisitions == 1 ? '' : 's'} ask for ${_n(r.qty)} ${r.uom}.'),
              ),
            ]),
          ),
          const SizedBox(height: 12),
        ],
      ];
}

class _Frame extends StatelessWidget {
  const _Frame({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24), boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))]),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), gradient: const LinearGradient(colors: [Color(0xFFF4F7FE), Color(0xFFDDE6FA)], begin: Alignment.topLeft, end: Alignment.bottomRight)),
          child: child,
        ),
      );
}

class _Figures extends StatelessWidget {
  const _Figures({required this.cells, this.highlightFirst = false, this.onFirst});
  final List<(String, String)> cells;
  final bool highlightFirst;
  final VoidCallback? onFirst;

  @override
  Widget build(BuildContext context) {
    final perRow = cells.length == 2 ? 2 : 3;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(14)),
      child: Column(children: [
        for (var i = 0; i < cells.length; i += perRow)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
            child: Row(children: [
              for (var j = i; j < i + perRow; j++)
                Expanded(
                  child: j >= cells.length
                      ? const SizedBox.shrink()
                      : GestureDetector(
                          onTap: j == 0 ? onFirst : null,
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(cells[j].$1, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                cells[j].$2,
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: highlightFirst && j == 0 ? AppColors.accent : AppColors.ink,
                                  decoration: highlightFirst && j == 0 ? TextDecoration.underline : null,
                                ),
                              ),
                            ),
                          ]),
                        ),
                ),
            ]),
          ),
      ]),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.icon, required this.label, required this.color, required this.onTap});
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = onTap == null ? AppColors.inkMuted : color;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 14, 8),
        child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 20, color: c), const SizedBox(width: 6), Text(label, style: TextStyle(fontSize: 15, color: c))]),
      ),
    );
  }
}

class _ViewSheet extends StatelessWidget {
  const _ViewSheet({required this.req});
  final Requisition req;

  @override
  Widget build(BuildContext context) {
    final r = req;
    Widget info(String label, String? value) => value == null || value.trim().isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 120, child: Text(label, style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted))),
              Expanded(child: Text(value, style: const TextStyle(fontSize: 14, color: AppColors.ink))),
            ]),
          );
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 12, 20, 20), children: [
          Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(4)))),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: Text(r.number, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink))),
            Text(r.statusLabel, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: requisitionStatusColor(r.statusLabel))),
          ]),
          const SizedBox(height: 8),
          info('Date', orderDate(r.date)),
          info('Expected Date', orderDate(r.requiredDate)),
          info('Office', r.office),
          info('Warehouse', r.warehouse),
          info('Request Type', r.target),
          info(r.target == 'Department' ? 'Department' : 'Employee', r.target == 'Department' ? r.department : r.requestedBy),
          info('Inventory Type', r.inventoryType),
          info('Method', r.methodLabel),
          info('Budget', taka(r.budget)),
          info('Purchase Order', r.orders),
          info('Remarks', r.remarks),
          const Divider(height: 22, color: AppColors.line),
          Text('Items · ${r.lines.length}', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
          for (final l in r.lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                    Text(['${l.code} · ${_n(l.qty)} ${l.uom} × ${_n(l.rate)}', if (l.poQty > 0) 'PO ${_n(l.poQty)}', if (l.remarks != null) l.remarks!].join(' · '), style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                  ]),
                ),
                Text(_n(l.total), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.ink)),
              ]),
            ),
          if (r.history.isNotEmpty) ...[
            const Divider(height: 22, color: AppColors.line),
            const Text('History', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
            for (final h in r.history)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text('${orderDate(h.at)} · ${h.action.replaceAll('_', ' ').toLowerCase()} by ${h.by}${h.comment == null ? '' : ' — ${h.comment}'}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
              ),
          ],
        ]),
      ),
    );
  }
}

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.scope, required this.warehouses, required this.initial, required this.today, required this.summary});
  final SalesScope scope;
  final List<({String id, String name, String officeId})> warehouses;
  final _Filter initial;
  final DateTime today;
  final bool summary;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late String? _office = widget.initial.officeId, _warehouse = widget.initial.warehouseId, _target = widget.initial.target, _section = widget.initial.section, _status = widget.initial.status;
  late DateTime? _from = widget.initial.from, _to = widget.initial.to;

  Widget _drop(String label, String? value, List<(String?, String)> items, ValueChanged<String?> set, {Key? key}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: DropdownButtonFormField<String?>(
          key: key,
          initialValue: items.any((i) => i.$1 == value) ? value : null,
          isExpanded: true,
          decoration: salesFieldDecoration(label),
          items: [for (final (v, t) in items) DropdownMenuItem<String?>(value: v, child: Text(t, overflow: TextOverflow.ellipsis))],
          onChanged: (v) => setState(() => set(v)),
        ),
      );

  Widget _date(String label, DateTime? v, ValueChanged<DateTime> set) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: SalesTapField(
          label: label,
          value: v == null ? 'Any' : orderDate(v),
          icon: Icons.calendar_month_rounded,
          onTap: () async {
            final p = await showDatePicker(context: context, initialDate: v ?? widget.today, firstDate: DateTime(2020), lastDate: DateTime(widget.today.year + 2), helpText: label);
            if (p != null) setState(() => set(p));
          },
        ),
      );

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(18, 10, 18, 18 + MediaQuery.viewInsetsOf(context).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(4)))),
            Row(children: [
              const Expanded(child: Text('Filter', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink))),
              IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
            ]),
            Flexible(
              child: SingleChildScrollView(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _drop('Office', _office, [(null, 'All'), for (final o in widget.scope.offices) (o.id, o.name)], (v) {
                    _office = v;
                    _warehouse = null;
                  }),
                  if (!widget.summary) ...[
                    _drop('Warehouse', _warehouse, [(null, 'All'), for (final w in widget.warehouses) if (_office == null || w.officeId == _office) (w.id, w.name)], (v) => _warehouse = v, key: ValueKey('wh-$_office')),
                    _drop('Request Type', _target, [(null, 'All'), for (final t in requestTypes) (t, t)], (v) => _target = v),
                    _drop('Section', _section, [(null, 'All'), for (final d in requisitionDepartments) (d, d)], (v) => _section = v),
                  ],
                  _date('From Date', _from, (v) => _from = v),
                  _date('To Date', _to, (v) => _to = v),
                  if (!widget.summary) _drop('Status', _status, [(null, 'All'), for (final s in const ['Pending', 'Approved', 'Ordered', 'Rejected', 'Closed']) (s, s)], (v) => _status = v),
                ]),
              ),
            ),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop<_Filter>(context, (officeId: null, warehouseId: null, target: null, section: null, from: widget.today.subtract(const Duration(days: 31)), to: widget.today, status: null)),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                  child: const Text('Reset'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: () {
                    if (_from != null && _to != null && _to!.isBefore(_from!)) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('From Date must be on or before To Date.')));
                      return;
                    }
                    Navigator.pop<_Filter>(context, (officeId: _office, warehouseId: _warehouse, target: _target, section: _section, from: _from, to: _to, status: _status));
                  },
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                  child: const Text('View'),
                ),
              ),
            ]),
          ]),
        ),
      );
}
