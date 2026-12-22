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
import 'po_api.dart';
import 'po_form_screen.dart';
import 'requisition_api.dart' show Requisition, RequisitionApi, requestTypes;
import 'requisition_screen.dart' show requisitionStatusColor;

String _n(double v) => taka(v).replaceFirst('৳ ', '');
String _iso(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

Color _statusColor(String label) => switch (label) {
      'Completed' => const Color(0xFF15803D),
      'Approved' => const Color(0xFF1D4ED8),
      'Approved & Partially Received' => const Color(0xFF0F766E),
      'Cancelled' => AppColors.danger,
      _ => const Color(0xFFB45309),
    };

typedef _Filter = ({String? officeId, String? warehouseId, String? supplierId, String? status, String? target, DateTime? from, DateTime? to});

/// Purchase › Purchase Order: Local PO (orders with View, Edit, Delete), Requisition Summary
/// (items of approved requisitions still to buy) and Purchase Method (how each approved
/// requisition will be bought) — the ERP's /purchase/orders page.
class PurchaseOrderListScreen extends StatefulWidget {
  const PurchaseOrderListScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PurchaseOrderListScreen(auth: auth)));

  @override
  State<PurchaseOrderListScreen> createState() => _PurchaseOrderListScreenState();
}

class _PurchaseOrderListScreenState extends State<PurchaseOrderListScreen> {
  late final _api = PurchaseOrderApi(widget.auth.db, userId: widget.auth.user!.id);
  late final _reqApi = RequisitionApi(widget.auth.db, userId: widget.auth.user!.id);
  final _search = TextEditingController();
  Timer? _debounce;
  var _tab = 0;
  SalesScope? _scope, _reqScope;
  PoOptions? _options;
  List<PurchaseOrderRow>? _rows;
  List<({String? itemId, String code, String name, String uom, String category, double qty, int requisitions, double stock})>? _summary;
  List<Requisition>? _methods;
  final _pickedMethod = <String, String>{};
  String? _saving;
  late _Filter _filter = _initial;
  String? _error;

  _Filter get _initial => (officeId: null, warehouseId: null, supplierId: null, status: null, target: null, from: _api.today.subtract(const Duration(days: 31)), to: _api.today);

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
      _options ??= await _api.options(scope);
      final f = _filter;
      switch (_tab) {
        case 0:
          final rows = await _api.list(scope, search: _search.text, officeId: f.officeId, supplierId: f.supplierId, status: f.status, from: f.from, to: f.to);
          if (mounted) setState(() => _rows = rows);
        case 1:
          final rows = await _reqApi.summary(_reqScope ??= await _reqApi.scope(), search: _search.text, officeId: f.officeId, from: f.from, to: f.to);
          if (mounted) setState(() => _summary = rows);
        default:
          final rows = await _reqApi.list(_reqScope ??= await _reqApi.scope(), search: _search.text, officeId: f.officeId, warehouseId: f.warehouseId, target: f.target, from: f.from, to: f.to, status: 'Approved');
          if (mounted) setState(() => _methods = rows);
      }
      if (mounted) setState(() => _scope = scope);
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _openForm({PurchaseOrderRow? edit}) async {
    final scope = _scope;
    if (scope == null) return;
    final saved = await PurchaseOrderFormScreen.open(context, api: _api, scope: scope, edit: edit);
    if (saved == null || !mounted) return;
    _toast(edit != null ? 'Purchase Order ${edit.number} updated.' : 'Purchase Order $saved saved.');
    setState(() {
      _rows = null;
      _options = null;
    });
    await _load();
  }

  Future<void> _act(PurchaseOrderRow po, String action) async {
    final (title, text, button) = switch (action) {
      'CANCEL' => ('Delete ${po.number}?', 'The order is cancelled. Its requisition (if any) is freed for another order.', 'Delete'),
      'CLOSE' => ('Close ${po.number}?', 'The order is short-closed: nothing more will be received against it.', 'Close'),
      _ => ('Reverse ${po.number}?', po.status == 'CLOSED' ? 'The order is opened again for receiving.' : 'It goes back to Pending Approval and its approval starts over.', 'Reverse'),
    };
    final comment = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(text),
          const SizedBox(height: 12),
          TextField(controller: comment, maxLength: 300, decoration: salesFieldDecoration('Comment').copyWith(counterText: '')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(style: action == 'REVERSE' ? null : FilledButton.styleFrom(backgroundColor: AppColors.danger), onPressed: () => Navigator.pop(d, true), child: Text(button)),
        ],
      ),
    );
    final note = comment.text;
    comment.dispose();
    if (ok != true || !mounted) return;
    try {
      await _api.act(_scope!, po.id, action, comment: note);
      _toast('${po.number} ${switch (action) { 'CANCEL' => 'deleted', 'CLOSE' => 'closed', _ => 'reversed' }}.');
      _options = null;
      await _load();
    } on SalesException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _setMethod(Requisition r) async {
    final method = _pickedMethod[r.id] ?? _methodKey(r.purchaseMethod);
    setState(() => _saving = r.id);
    try {
      await _api.setMethod(_scope!, r.id, method);
      _toast('${r.number}: ${purchaseMethods[method]}.');
      _pickedMethod.remove(r.id);
      await _load();
    } on SalesException catch (e) {
      _toast(e.message);
    } finally {
      if (mounted) setState(() => _saving = null);
    }
  }

  static String _methodKey(String m) => purchaseMethods.containsKey(m) ? m : 'DIRECT';

  Future<void> _openFilter() async {
    final scope = _scope, o = _options;
    if (scope == null || o == null) return;
    final picked = await showModalBottomSheet<_Filter>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _FilterSheet(scope: scope, options: o, initial: _filter, reset: _initial, today: _api.today, tab: _tab),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _filter = picked;
      _rows = null;
      _summary = null;
      _methods = null;
    });
    await _load();
  }

  void _view(PurchaseOrderRow po) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        builder: (_) => _ViewSheet(
          po: po,
          canEdit: _scope?.may('edit') ?? false,
          onAction: (a) {
            Navigator.pop(context);
            _act(po, a);
          },
        ),
      );

  void _viewRequisition(Requisition r) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        builder: (_) => _RequisitionSheet(req: r),
      );

  @override
  Widget build(BuildContext context) {
    final canCreate = _scope?.may('create') ?? false;
    final loading = switch (_tab) { 0 => _rows == null, 1 => _summary == null, _ => _methods == null } && _error == null;
    return Scaffold(
      floatingActionButton: canCreate && _tab == 0 ? SalesGradientFab(label: 'Order', onPressed: () => _openForm()) : null,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Purchase Order'),
              Container(
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.5), border: const Border(bottom: BorderSide(color: Colors.white))),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    for (final (i, label) in const ['Local PO', 'Requisition Summary', 'Purchase Method'].indexed)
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
                        hintText: switch (_tab) { 0 => 'Search PO / supplier', 1 => 'Search item / code', _ => 'Search requisition' },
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
                            if (_tab == 0 && _rows != null) ..._orderCards(_rows!),
                            if (_tab == 1 && _summary != null) ..._summaryCards(_summary!),
                            if (_tab == 2 && _methods != null) ..._methodCards(_methods!),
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

  List<Widget> _orderCards(List<PurchaseOrderRow> rows) {
    final scope = _scope!;
    return [
      if (rows.isEmpty) const QuotationEmpty(icon: Icons.receipt_long_rounded, title: 'No purchase orders', text: 'Orders in this range appear here. Change the filter to see others.'),
      for (final po in rows) ...[
        _Frame(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(po.number, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink))),
              const SizedBox(width: 8),
              Flexible(child: Text('• ${po.statusLabel}', textAlign: TextAlign.right, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: _statusColor(po.statusLabel)))),
            ]),
            Text('${_iso(po.date)}${po.expected == null ? '' : ' · Rece. ${_iso(po.expected!)}'}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            const SizedBox(height: 8),
            Text(po.supplier, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
            Text([po.office, ?po.warehouse].join(' · '), style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            if (po.requisition != null) Text('PR: ${po.requisition}', style: const TextStyle(fontSize: 13.5, color: Color(0xFF0F766E))),
            Text('By: ${po.createdBy}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            const SizedBox(height: 10),
            _Figures(cells: [('Quantity', _n(po.qty)), ('Received', _n(po.received)), ('Net Amount', _n(po.total))]),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                _Action(icon: Icons.visibility_rounded, label: 'View', color: AppColors.accent, onTap: () => _view(po)),
                _Action(icon: Icons.edit_rounded, label: 'Edit', color: AppColors.accent, onTap: po.editable && scope.may('edit') ? () => _openForm(edit: po) : null),
                _Action(icon: Icons.delete_outline_rounded, label: 'Delete', color: AppColors.danger, onTap: po.cancellable && scope.may('delete') ? () => _act(po, 'CANCEL') : null),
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
              _Figures(cells: [('Quantity', _n(r.qty)), ('Current Stock', _n(r.stock))]),
            ]),
          ),
          const SizedBox(height: 12),
        ],
      ];

  List<Widget> _methodCards(List<Requisition> rows) {
    final canEdit = _reqScope?.may('edit') ?? false;
    return [
      if (rows.isEmpty) const QuotationEmpty(icon: Icons.rule_rounded, title: 'No approved requisitions', text: 'Approved requisitions waiting for a purchase order appear here.'),
      for (final r in rows) ...[
        _Frame(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(r.number, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
                  Text('${_iso(r.date)} · ${r.target == 'Department' ? r.department : r.requestedBy}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
                  Text('Budget: ${_n(r.budget)} · By: ${r.history.firstOrNull?.by ?? r.requestedBy}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
                ]),
              ),
              IconButton(tooltip: 'View', onPressed: () => _viewRequisition(r), icon: const Icon(Icons.visibility_rounded, color: AppColors.accent)),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: ValueKey('m-${r.id}-${r.purchaseMethod}'),
                  initialValue: _pickedMethod[r.id] ?? _methodKey(r.purchaseMethod),
                  isExpanded: true,
                  decoration: salesFieldDecoration('Purchase Method'),
                  items: [for (final e in purchaseMethods.entries) DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis))],
                  onChanged: canEdit ? (v) => setState(() => _pickedMethod[r.id] = v ?? 'DIRECT') : null,
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                height: 52,
                child: FilledButton(
                  onPressed: canEdit && _saving == null ? () => _setMethod(r) : null,
                  style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                  child: _saving == r.id ? const SizedBox(width: 22, height: 22, child: LogoLoader(size: 22, wait: false)) : const Text('Update'),
                ),
              ),
            ]),
            const SizedBox(height: 6),
          ]),
        ),
        const SizedBox(height: 12),
      ],
    ];
  }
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
  const _Figures({required this.cells});
  final List<(String, String)> cells;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          for (final c in cells)
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.$1, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
                FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(c.$2, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
              ]),
            ),
        ]),
      );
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

Widget _info(String label, String? value) => value == null || value.trim().isEmpty
    ? const SizedBox.shrink()
    : Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 120, child: Text(label, style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted))),
          Expanded(child: Text(value, style: const TextStyle(fontSize: 14, color: AppColors.ink))),
        ]),
      );

Widget _history(List<({String action, String by, DateTime at, String? comment})> history) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Divider(height: 22, color: AppColors.line),
      const Text('History', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
      for (final h in history)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text('${orderDate(h.at)} · ${h.action.replaceAll('_', ' ').toLowerCase()} by ${h.by}${h.comment == null ? '' : ' — ${h.comment}'}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
        ),
    ]);

class _ViewSheet extends StatelessWidget {
  const _ViewSheet({required this.po, required this.canEdit, required this.onAction});
  final PurchaseOrderRow po;
  final bool canEdit;
  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.88),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 12, 20, 20), children: [
            Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(4)))),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: Text(po.number, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink))),
              Flexible(child: Text(po.statusLabel, textAlign: TextAlign.right, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _statusColor(po.statusLabel)))),
            ]),
            const SizedBox(height: 8),
            _info('Order Date', orderDate(po.date)),
            _info('Expected Receive', po.expected == null ? null : orderDate(po.expected!)),
            _info('Supplier', po.supplier),
            _info('Office', po.office),
            _info('Warehouse', po.warehouse),
            _info('Requisition', po.requisition),
            _info('Project', po.project),
            _info('Reference', po.reference),
            _info('Payment Terms', po.paymentTerms),
            _info('Delivery Terms', po.deliveryTerms),
            _info('Created By', po.createdBy),
            _info('Notes', po.notes),
            const Divider(height: 22, color: AppColors.line),
            Text('Items · ${po.lines.length}', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
            for (final l in po.lines)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(l.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                      Text(
                        ['${l.code} · ${_n(l.qty)} ${l.uom} × ${_n(l.rate)}', if (l.vatPercent > 0) 'VAT ${_n(l.vatPercent)}%', 'received ${_n(l.received)}', ?l.remarks].join(' · '),
                        style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft),
                      ),
                    ]),
                  ),
                  Text(_n(priceLine(l.qty, l.rate, po.subtotal > 0 ? po.discount / po.subtotal * 100 : 0, l.vatPercent).total), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.ink)),
                ]),
              ),
            const Divider(height: 22, color: AppColors.line),
            _info('Item Total', taka(po.subtotal)),
            _info('Discount', taka(po.discount)),
            _info('VAT', taka(po.tax)),
            _info('Charges', taka(po.shipping)),
            _info('Net Amount', taka(po.total)),
            if (po.history.isNotEmpty) _history(po.history),
            if (canEdit && (po.closable || po.reversible)) ...[
              const SizedBox(height: 14),
              Row(children: [
                if (po.closable)
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => onAction('CLOSE'),
                      icon: const Icon(Icons.lock_outline_rounded),
                      label: const Text('Close Order'),
                      style: OutlinedButton.styleFrom(foregroundColor: AppColors.danger, minimumSize: const Size.fromHeight(48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                    ),
                  ),
                if (po.closable && po.reversible) const SizedBox(width: 10),
                if (po.reversible)
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => onAction('REVERSE'),
                      icon: const Icon(Icons.history_rounded),
                      label: const Text('Reverse'),
                      style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFB45309), minimumSize: const Size.fromHeight(48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                    ),
                  ),
              ]),
            ],
          ]),
        ),
      );
}

class _RequisitionSheet extends StatelessWidget {
  const _RequisitionSheet({required this.req});
  final Requisition req;

  @override
  Widget build(BuildContext context) {
    final r = req;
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
          _info('Date', orderDate(r.date)),
          _info('Expected Date', orderDate(r.requiredDate)),
          _info('Office', r.office),
          _info('Warehouse', r.warehouse),
          _info(r.target == 'Department' ? 'Department' : 'Employee', r.target == 'Department' ? r.department : r.requestedBy),
          _info('Method', r.methodLabel),
          _info('Budget', taka(r.budget)),
          _info('Remarks', r.remarks),
          const Divider(height: 22, color: AppColors.line),
          Text('Items · ${r.lines.length}', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
          for (final l in r.lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                    Text('${l.code} · ${_n(l.qty)} ${l.uom} × ${_n(l.rate)}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                  ]),
                ),
                Text(_n(l.total), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.ink)),
              ]),
            ),
          if (r.history.isNotEmpty) _history(r.history),
        ]),
      ),
    );
  }
}

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.scope, required this.options, required this.initial, required this.reset, required this.today, required this.tab});
  final SalesScope scope;
  final PoOptions options;
  final _Filter initial, reset;
  final DateTime today;
  final int tab;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late String? _office = widget.initial.officeId, _warehouse = widget.initial.warehouseId, _supplier = widget.initial.supplierId, _status = widget.initial.status, _target = widget.initial.target;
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
  Widget build(BuildContext context) {
    final o = widget.options;
    return SafeArea(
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
                _drop('Office', _office, [(null, 'All'), for (final x in widget.scope.offices) (x.id, x.name)], (v) {
                  _office = v;
                  _warehouse = null;
                }),
                if (widget.tab == 0) ...[
                  _drop('Supplier', _supplier, [(null, 'All'), for (final s in o.suppliers) (s.id, s.name)], (v) => _supplier = v),
                  _drop('Status', _status, [(null, 'All'), for (final s in const ['Pending Approval', 'Approved', 'Approved & Partially Received', 'Completed', 'Cancelled']) (s, s)], (v) => _status = v),
                ],
                if (widget.tab == 2) ...[
                  _drop('Warehouse', _warehouse, [(null, 'All'), for (final w in o.warehouses) if (_office == null || w.officeId == _office) (w.id, w.name)], (v) => _warehouse = v, key: ValueKey('wh-$_office')),
                  _drop('Request Type', _target, [(null, 'All'), for (final t in requestTypes) (t, t)], (v) => _target = v),
                ],
                _date('From Date', _from, (v) => _from = v),
                _date('To Date', _to, (v) => _to = v),
              ]),
            ),
          ),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => Navigator.pop<_Filter>(context, widget.reset),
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
                  Navigator.pop<_Filter>(context, (officeId: _office, warehouseId: _warehouse, supplierId: _supplier, status: _status, target: _target, from: _from, to: _to));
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
}
