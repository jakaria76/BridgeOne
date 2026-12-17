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
import 'return_api.dart';
import 'return_form_screen.dart';

String _n(double v) => taka(v).replaceFirst('৳ ', '');
String _iso(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
String _day(DateTime d) => '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';

Color _statusColor(String label) => switch (label) {
      'Completed' => const Color(0xFF15803D),
      'Cancelled' => AppColors.danger,
      _ => const Color(0xFFB45309),
    };

typedef _Filter = ({String? officeId, String? supplierId, DateTime? from, DateTime? to, String? status});

/// Purchase › Purchase Return: the Received List (receipts with Full Return, Partial Return and
/// their Returns), the Return List (returns with View and Cancel) and Return w/o Ref.
class PurchaseReturnListScreen extends StatefulWidget {
  const PurchaseReturnListScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PurchaseReturnListScreen(auth: auth)));

  @override
  State<PurchaseReturnListScreen> createState() => _PurchaseReturnListScreenState();
}

class _PurchaseReturnListScreenState extends State<PurchaseReturnListScreen> {
  late final _api = PurchaseReturnApi(widget.auth.db, userId: widget.auth.user!.id);
  final _search = TextEditingController();
  Timer? _debounce;
  var _tab = 0;
  SalesScope? _scope;
  PoOptions? _options;
  List<ReturnableReceipt>? _received;
  List<PurchaseReturn>? _returns;
  late _Filter _filter = _initial;
  String? _error;

  _Filter get _initial => (officeId: null, supplierId: null, from: _api.today.subtract(const Duration(days: 31)), to: _api.today, status: null);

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
      _options ??= await _api.receipts.orders.options(scope);
      final f = _filter;
      if (_tab == 0) {
        final rows = await _api.receivedList(scope, search: _search.text, officeId: f.officeId, supplierId: f.supplierId, from: f.from, to: f.to);
        if (mounted) setState(() => _received = rows);
      } else {
        final rows = await _api.list(scope, search: _search.text, officeId: f.officeId, supplierId: f.supplierId, from: f.from, to: f.to, status: f.status);
        if (mounted) setState(() => _returns = rows);
      }
      if (mounted) setState(() => _scope = scope);
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _reload() async {
    setState(() {
      _received = null;
      _returns = null;
    });
    await _load();
  }

  void _saved(({String number, String status})? r) {
    if (r == null) return;
    _toast(r.status == 'SUBMITTED' ? '${r.number} saved; the goods leave stock once its Purchase Return approval is complete.' : '${r.number} posted. Stock and the supplier balance were updated.');
    _reload();
  }

  Future<void> _return(ReturnableReceipt r, bool full) async => _saved(await ReturnFormScreen.open(context, api: _api, scope: _scope!, source: r, full: full));

  Future<void> _withoutRef() async => _saved(await ReturnWithoutRefScreen.open(context, api: _api, scope: _scope!, options: _options!));

  Future<void> _cancel(PurchaseReturn r) async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Confirmation', textAlign: TextAlign.center),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Are you sure you want to cancel ${r.number}?${r.status == 'COMPLETED' ? ' The goods come back into stock.' : ''}', textAlign: TextAlign.center),
          const SizedBox(height: 12),
          TextField(controller: c, maxLength: 200, decoration: salesFieldDecoration('Comment').copyWith(counterText: '')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: AppColors.danger), onPressed: () => Navigator.pop(d, true), child: const Text('Yes')),
        ],
      ),
    );
    final comment = c.text;
    c.dispose();
    if (ok != true || !mounted) return;
    try {
      await _api.cancel(_scope!, r.id, comment: comment);
      _toast('${r.number} cancelled.');
      await _reload();
    } on SalesException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _openFilter() async {
    final scope = _scope, o = _options;
    if (scope == null || o == null) return;
    final picked = await showModalBottomSheet<_Filter>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _FilterSheet(scope: scope, options: o, initial: _filter, reset: _initial, today: _api.today, returns: _tab == 1),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _filter = picked;
      _received = null;
      _returns = null;
    });
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final scope = _scope;
    final loading = (_tab == 0 ? _received == null : _returns == null) && _error == null;
    return Scaffold(
      floatingActionButton: scope != null && scope.may('create') && _options != null ? SalesGradientFab(label: 'Return w/o Ref.', onPressed: _withoutRef) : null,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Purchase Return'),
              Container(
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.5), border: const Border(bottom: BorderSide(color: Colors.white))),
                child: Row(children: [
                  for (final (i, label) in const ['Received List', 'Return List'].indexed)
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
                        hintText: _tab == 0 ? 'Search GRN' : 'Search return',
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
                            if (_tab == 0 && _received != null) ..._receivedCards(_received!),
                            if (_tab == 1 && _returns != null) ..._returnCards(_returns!),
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

  List<Widget> _receivedCards(List<ReturnableReceipt> rows) {
    final canCreate = _scope!.may('create');
    return [
      if (rows.isEmpty) const QuotationEmpty(icon: Icons.inventory_rounded, title: 'No receipts', text: 'Goods receipts in this range appear here. Change the filter to see others.'),
      for (final r in rows) ...[
        _Frame(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(r.receipt.number, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink))),
              if (!r.untouched) Text(r.anyLeft ? '• Partly Returned' : '• Fully Returned', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: Color(0xFFB45309))),
            ]),
            Text('${_iso(r.receipt.date)} · ${r.receipt.direct ? 'Direct' : r.receipt.orderNumber}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            const SizedBox(height: 8),
            Text(r.receipt.supplier, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
            Text([r.receipt.office, ?r.receipt.warehouse].join(' · '), style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            const SizedBox(height: 10),
            _Figures(cells: [('Quantity', _n(r.receipt.qty)), ('Net Amount', _n(r.receipt.total)), if (r.returnedValue > 0) ('Returned', _n(r.returnedValue))]),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                _Action(icon: Icons.keyboard_return_rounded, label: 'Full Return', color: AppColors.danger, onTap: canCreate && r.anyLeft ? () => _return(r, true) : null),
                _Action(icon: Icons.checklist_rounded, label: 'Partial Return', color: AppColors.accent, onTap: canCreate && r.anyLeft ? () => _return(r, false) : null),
                _Action(icon: Icons.visibility_rounded, label: 'Returns', color: AppColors.accent, onTap: () => ReceiptReturnsScreen.open(context, _api, _scope!, r)),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 12),
      ],
    ];
  }

  List<Widget> _returnCards(List<PurchaseReturn> rows) {
    final canDelete = _scope!.may('delete');
    return [
      if (rows.isEmpty) const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No returns yet', text: 'Returns you send back to a supplier appear here.'),
      for (final r in rows) ...[
        _Frame(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(r.number, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink))),
              Text('• ${r.statusLabel}', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: _statusColor(r.statusLabel))),
            ]),
            Text('${_iso(r.date)} · ${r.receiptNumber ?? 'Without Ref.'}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            const SizedBox(height: 8),
            Text(r.supplier, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
            Text([r.office, ?r.warehouse].join(' · '), style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            Text('By: ${r.createdBy}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            const SizedBox(height: 10),
            _Figures(cells: [('Quantity', _n(r.qty)), ('Return Amount', _n(r.amount))]),
            Row(children: [
              _Action(icon: Icons.visibility_rounded, label: 'View', color: AppColors.accent, onTap: () => ReturnViewScreen.open(context, r)),
              _Action(icon: Icons.close_rounded, label: 'Cancel', color: AppColors.danger, onTap: r.cancellable && canDelete ? () => _cancel(r) : null),
            ]),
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
        child: Column(children: [
          for (var i = 0; i < cells.length; i += 3)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
              child: Row(children: [
                for (var j = i; j < i + 3 && (cells.length > 2 || j < cells.length); j++)
                  Expanded(
                    child: j >= cells.length
                        ? const SizedBox.shrink()
                        : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(cells[j].$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
                            FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(cells[j].$2, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
                          ]),
                  ),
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

Widget _row(String label, String? value, {bool bold = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontSize: 15, color: AppColors.inkSoft)),
        const SizedBox(width: 16),
        Expanded(
          child: Text(
            value == null || value.trim().isEmpty ? 'N/A' : value,
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: bold ? 17 : 15, fontWeight: bold ? FontWeight.w700 : FontWeight.w500, color: AppColors.ink),
          ),
        ),
      ]),
    );

Widget _card(String title, List<Widget> children) => _Frame(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
        const Divider(height: 18, color: Color(0xFFD5DEF2)),
        ...children,
        const SizedBox(height: 6),
      ]),
    );

Widget _page(BuildContext context, String title, List<Widget> children) => Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              QuotationHeader(title: title),
              Expanded(child: ListView(padding: EdgeInsets.fromLTRB(16, 14, 16, 24 + MediaQuery.paddingOf(context).bottom), children: children)),
            ]),
          ),
        ),
      ),
    );

/// Return Details of a receipt ("Returns"): the receipt and every line sent back from it.
class ReceiptReturnsScreen extends StatefulWidget {
  const ReceiptReturnsScreen({super.key, required this.api, required this.scope, required this.source});
  final PurchaseReturnApi api;
  final SalesScope scope;
  final ReturnableReceipt source;

  static Future<void> open(BuildContext context, PurchaseReturnApi api, SalesScope scope, ReturnableReceipt r) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReceiptReturnsScreen(api: api, scope: scope, source: r)));

  @override
  State<ReceiptReturnsScreen> createState() => _ReceiptReturnsScreenState();
}

class _ReceiptReturnsScreenState extends State<ReceiptReturnsScreen> {
  List<PurchaseReturn>? _returns;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final rows = await widget.api.list(widget.scope, receiptId: widget.source.receipt.id);
      if (mounted) setState(() => _returns = rows);
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.source.receipt;
    final live = [for (final r in _returns ?? const <PurchaseReturn>[]) if (r.status != 'CANCELLED') r];
    final lines = [for (final r in live) for (final l in r.lines) (ret: r, line: l)];
    return _page(context, 'Return Details', [
      _card(g.number, [
        _row('Receive Date', _day(g.date)),
        _row('Supplier', g.supplier),
        _row('Office', g.office),
        _row('Warehouse', g.warehouse),
        _row('Receive Net', _n(g.total)),
        _row('Returned Value', _n(widget.source.returnedValue), bold: true),
      ]),
      const SizedBox(height: 16),
      Padding(
        padding: const EdgeInsets.only(left: 2, bottom: 10),
        child: Text('Returned Items (${lines.length})', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
      ),
      if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
      if (_returns == null && _error == null) const Padding(padding: EdgeInsets.all(30), child: Center(child: LogoLoader())),
      if (_returns != null && lines.isEmpty) const QuotationEmpty(icon: Icons.inbox_rounded, title: 'Nothing returned', text: 'No line on this receive has been sent back to the supplier.'),
      for (final x in lines) ...[
        _Frame(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(x.line.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
            Text('${x.line.code} · ${x.line.uom}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            Text('${x.ret.number} · ${_iso(x.ret.date)} · ${x.ret.statusLabel}${(x.line.reason ?? '').isEmpty ? '' : ' · ${x.line.reason}'}', style: TextStyle(fontSize: 13.5, color: _statusColor(x.ret.statusLabel))),
            const SizedBox(height: 10),
            _Figures(cells: [('Quantity', _n(x.line.qty)), ('Rate', _n(x.line.rate)), ('Amount', _n(x.line.amount))]),
          ]),
        ),
        const SizedBox(height: 12),
      ],
    ]);
  }
}

/// A return's own details (Return List › View).
class ReturnViewScreen extends StatelessWidget {
  const ReturnViewScreen({super.key, required this.ret});
  final PurchaseReturn ret;

  static Future<void> open(BuildContext context, PurchaseReturn r) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReturnViewScreen(ret: r)));

  @override
  Widget build(BuildContext context) {
    final r = ret;
    return _page(context, 'Return Details', [
      _card(r.number, [
        _row('Status', r.statusLabel),
        _row('Return Date', _day(r.date)),
        _row('Goods Receipt', r.receiptNumber ?? 'Without Ref.'),
        _row('Purchase Order', r.orderNumber),
        _row('Supplier', r.supplier),
        _row('Office', r.office),
        _row('Warehouse', r.warehouse),
        _row('Created By', r.createdBy),
        _row('Remarks', r.note),
        _row('Total Quantity', _n(r.qty)),
        _row('Return Amount', _n(r.amount), bold: true),
      ]),
      const SizedBox(height: 16),
      Padding(
        padding: const EdgeInsets.only(left: 2, bottom: 10),
        child: Text('Items (${r.lines.length})', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
      ),
      for (final (i, l) in r.lines.indexed) ...[
        _Frame(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${i + 1}  ${l.name}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
            Text('${l.code} · ${l.uom}${(l.reason ?? '').isEmpty ? '' : ' · ${l.reason}'}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            const SizedBox(height: 10),
            _Figures(cells: [('Quantity', _n(l.qty)), ('Rate', _n(l.rate)), ('Amount', _n(l.amount))]),
          ]),
        ),
        const SizedBox(height: 12),
      ],
      if (r.history.isNotEmpty)
        _card('History', [
          for (final h in r.history)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text('${orderDate(h.at)} · ${h.action.replaceAll('_', ' ').toLowerCase()} by ${h.by}${h.comment == null ? '' : ' — ${h.comment}'}', style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
            ),
        ]),
    ]);
  }
}

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.scope, required this.options, required this.initial, required this.reset, required this.today, required this.returns});
  final SalesScope scope;
  final PoOptions options;
  final _Filter initial, reset;
  final DateTime today;
  final bool returns;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late String? _office = widget.initial.officeId, _supplier = widget.initial.supplierId, _status = widget.initial.status;
  late DateTime? _from = widget.initial.from, _to = widget.initial.to;

  Widget _drop(String label, String? value, List<(String?, String)> items, ValueChanged<String?> set) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: DropdownButtonFormField<String?>(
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
                  _drop('Office', _office, [(null, 'All'), for (final x in widget.scope.offices) (x.id, x.name)], (v) => _office = v),
                  _drop('Supplier', _supplier, [(null, 'All'), for (final s in widget.options.suppliers) (s.id, s.name)], (v) => _supplier = v),
                  _date('From Date', _from, (v) => _from = v),
                  _date('To Date', _to, (v) => _to = v),
                  if (widget.returns) _drop('Status', _status, [(null, 'All'), for (final s in const ['Pending Approval', 'Completed', 'Cancelled']) (s, s)], (v) => _status = v),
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
                    Navigator.pop<_Filter>(context, (officeId: _office, supplierId: _supplier, from: _from, to: _to, status: _status));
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
