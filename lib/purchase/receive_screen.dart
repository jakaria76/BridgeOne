import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'receive_api.dart';
import 'receive_form_screen.dart';

String _n(double v) => taka(v).replaceFirst('৳ ', '');
String _iso(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

Color _statusColor(String label) => switch (label) {
      'Received' || 'Completed' => const Color(0xFF15803D),
      'Approved' => const Color(0xFF1D4ED8),
      'Approved & Partially Received' => const Color(0xFF1D4ED8),
      'Cancelled' => AppColors.danger,
      _ => const Color(0xFFB45309),
    };

typedef _Filter = ({String? officeId, String? supplierId, DateTime? from, DateTime? to, String? type, String? itemType});

/// Purchase › Purchase Receive: Approved PO (orders still to receive, with Receive and Close
/// Order), Received PO (goods receipts with View, Edit, Date and Reverse) and Direct Receive.
class ReceiveListScreen extends StatefulWidget {
  const ReceiveListScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReceiveListScreen(auth: auth)));

  @override
  State<ReceiveListScreen> createState() => _ReceiveListScreenState();
}

class _ReceiveListScreenState extends State<ReceiveListScreen> {
  late final _api = GoodsReceiptApi(widget.auth.db, userId: widget.auth.user!.id);
  final _search = TextEditingController();
  Timer? _debounce;
  var _tab = 0;
  SalesScope? _scope;
  PoOptions? _options;
  List<String> _itemTypes = const [];
  List<PurchaseOrderRow>? _orders;
  List<GoodsReceipt>? _receipts;
  String? _error;

  /// Only the newest search, filter or tab may fill the list.
  var _asked = 0;

  /// Each tab has its own filter. Every order still due shows, however old it is; receipts show the last month.
  late final _filters = [_initialOf(0), _initialOf(1)];
  _Filter get _filter => _filters[_tab];
  _Filter _initialOf(int tab) =>
      (officeId: null, supplierId: null, from: tab == 0 ? null : _api.today.subtract(const Duration(days: 31)), to: tab == 0 ? null : _api.today, type: null, itemType: null);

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
    final asked = ++_asked;
    bool current() => mounted && asked == _asked;
    setState(() => _error = null);
    try {
      final scope = _scope ?? await _api.scope();
      _options ??= await _api.orders.options(scope);
      if (_itemTypes.isEmpty) _itemTypes = await _api.itemTypes(scope);
      final f = _filter;
      if (_tab == 0) {
        final rows = await _api.approvedOrders(scope, search: _search.text, officeId: f.officeId, supplierId: f.supplierId, from: f.from, to: f.to);
        if (current()) setState(() => _orders = rows);
      } else {
        final rows = await _api.list(scope, search: _search.text, officeId: f.officeId, supplierId: f.supplierId, from: f.from, to: f.to, type: f.type, itemType: f.itemType);
        if (current()) setState(() => _receipts = rows);
      }
      if (mounted) setState(() => _scope = scope);
    } on SalesException catch (e) {
      if (current()) setState(() => _error = e.message);
    }
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _reload() async {
    setState(() {
      _orders = null;
      _receipts = null;
      _options = null;
    });
    await _load();
  }

  Future<void> _receive(PurchaseOrderRow po) async {
    final saved = await ReceiveFormScreen.open(context, api: _api, scope: _scope!, order: po);
    if (saved == null || !mounted) return;
    _toast(saved.status == 'DRAFT' ? '${saved.number} saved; stock is booked once its Goods Receipt approval is complete.' : '${saved.number} posted: the goods are in stock.');
    await _reload();
  }

  Future<void> _direct() async {
    final saved = await DirectReceiveScreen.open(context, api: _api, scope: _scope!);
    if (saved == null || !mounted) return;
    _toast(saved.status == 'DRAFT' ? 'Direct Receive ${saved.number} saved; stock is booked once its approval is complete.' : 'Direct Receive ${saved.number} posted to stock (order ${saved.order}).');
    setState(() => _tab = 1);
    await _reload();
  }

  Future<String?> _comment(String title, String text, String button, {bool danger = true, bool ask = true}) async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title, textAlign: TextAlign.center),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(text, textAlign: TextAlign.center),
          if (ask) ...[const SizedBox(height: 12), TextField(controller: c, maxLength: 300, decoration: salesFieldDecoration('Comment').copyWith(counterText: ''))],
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(style: danger ? FilledButton.styleFrom(backgroundColor: AppColors.danger) : null, onPressed: () => Navigator.pop(d, true), child: Text(button)),
        ],
      ),
    );
    final text0 = c.text;
    c.dispose();
    return ok == true ? text0 : null;
  }

  Future<void> _close(PurchaseOrderRow po) async {
    final comment = await _comment('Close ${po.number}?', 'The order is short-closed: nothing more will be received against it.', 'Close Order');
    if (comment == null || !mounted) return;
    try {
      await _api.orders.act(_scope!, po.id, 'CLOSE', comment: comment);
      _toast('${po.number} closed; no more goods will be received against it.');
      await _reload();
    } on SalesException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _reverse(GoodsReceipt g) async {
    final comment = await _comment('Confirmation', 'Are you sure you want to reverse ${g.number}?', 'Yes');
    if (comment == null || !mounted) return;
    try {
      await _api.reverse(_scope!, g.id, comment: comment);
      _toast('${g.number} cancelled. Stock and the supplier balance were reversed.');
      await _reload();
    } on SalesException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _changeDate(GoodsReceipt g) async {
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _DateSheet(api: _api, scope: _scope!, receipt: g),
    );
    if (ok == true && mounted) {
      _toast('${g.number}: receive date changed.');
      await _reload();
    }
  }

  Future<void> _edit(GoodsReceipt g) async {
    final ok = await EditReceiptScreen.open(context, api: _api, scope: _scope!, receipt: g);
    if (ok == true && mounted) {
      _toast('${g.number} updated.');
      await _reload();
    }
  }

  void _view(GoodsReceipt g) => ReceiveDetailsScreen.open(context, g);

  Future<void> _openFilter() async {
    final scope = _scope, o = _options;
    if (scope == null || o == null) return;
    final picked = await showModalBottomSheet<_Filter>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _FilterSheet(scope: scope, options: o, itemTypes: _itemTypes, initial: _filter, reset: _initialOf(_tab), today: _api.today, receipts: _tab == 1),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _filters[_tab] = picked;
      _orders = null;
      _receipts = null;
    });
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final scope = _scope;
    final loading = (_tab == 0 ? _orders == null : _receipts == null) && _error == null;
    return Scaffold(
      floatingActionButton: scope != null && scope.may('create') ? SalesGradientFab(label: 'Direct Receive', onPressed: _direct) : null,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Purchase Receive'),
              Container(
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.5), border: const Border(bottom: BorderSide(color: Colors.white))),
                child: Row(children: [
                  for (final (i, label) in const ['Approved PO', 'Received PO'].indexed)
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
                        hintText: _tab == 0 ? 'Search PO' : 'Search GRN',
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
                            if (_tab == 0 && _orders != null) ..._orderCards(_orders!),
                            if (_tab == 1 && _receipts != null) ..._receiptCards(_receipts!),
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
      if (rows.isEmpty) const QuotationEmpty(icon: Icons.local_shipping_rounded, title: 'Nothing to receive', text: 'Approved purchase orders with goods still due appear here.'),
      for (final po in rows) ...[
        _Frame(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(po.number, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink))),
              const SizedBox(width: 8),
              Flexible(child: Text('• ${po.statusLabel}', maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: _statusColor(po.statusLabel)))),
            ]),
            Text('${_iso(po.date)}${po.expected == null ? '' : ' · Exp. ${_iso(po.expected!)}'}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            const SizedBox(height: 8),
            Text(po.supplier, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
            Text(po.office, style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            const SizedBox(height: 10),
            _Figures(cells: [('Ordered', _n(po.qty)), ('Received', _n(po.received)), ('Net Amount', _n(po.total))]),
            Row(children: [
              _Action(icon: Icons.local_shipping_rounded, label: 'Receive', color: AppColors.accent, onTap: scope.may('create') ? () => _receive(po) : null),
              _Action(icon: Icons.close_rounded, label: 'Close Order', color: AppColors.danger, onTap: po.closable && scope.may('edit') ? () => _close(po) : null),
            ]),
          ]),
        ),
        const SizedBox(height: 12),
      ],
    ];
  }

  List<Widget> _receiptCards(List<GoodsReceipt> rows) {
    final scope = _scope!;
    return [
      if (rows.isEmpty) const QuotationEmpty(icon: Icons.inventory_rounded, title: 'No receipts', text: 'Goods receipts in this range appear here. Change the filter to see others.'),
      for (final g in rows) ...[
        _Frame(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(g.number, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink))),
              if (g.statusLabel != 'Received') Text('• ${g.statusLabel}', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: _statusColor(g.statusLabel))),
            ]),
            Text('${_iso(g.date)} · ${g.direct ? 'Direct (${g.orderNumber})' : g.orderNumber}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            const SizedBox(height: 8),
            Text(g.supplier, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
            Text([g.office, ?g.warehouse].join(' · '), style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            Text('By: ${g.receivedBy}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            const SizedBox(height: 10),
            _Figures(cells: [('Quantity', _n(g.qty)), ('Total VAT', _n(g.vat)), ('Net Amount', _n(g.total)), ('Pending', _n(g.pending))]),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                _Action(icon: Icons.visibility_rounded, label: 'View', color: AppColors.accent, onTap: () => _view(g)),
                _Action(icon: Icons.edit_rounded, label: 'Edit', color: AppColors.accent, onTap: g.live && scope.may('edit') ? () => _edit(g) : null),
                _Action(icon: Icons.edit_calendar_rounded, label: 'Date', color: AppColors.accent, onTap: g.live && scope.may('edit') ? () => _changeDate(g) : null),
                _Action(icon: Icons.settings_backup_restore_rounded, label: 'Reverse', color: const Color(0xFFB45309), onTap: g.live && scope.may('delete') ? () => _reverse(g) : null),
              ]),
            ),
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
                for (var j = i; j < i + 3; j++)
                  Expanded(
                    child: j >= cells.length
                        ? const SizedBox.shrink()
                        : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(cells[j].$1, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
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

Widget _sheetTitle(BuildContext context, String title, [String? subtitle]) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(4)))),
      Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink)),
            if (subtitle != null) Text(subtitle, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
          ]),
        ),
        IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
      ]),
      const SizedBox(height: 8),
    ]);

/// Receive Details: the receipt's information, its summary (priced as the order lines) and its items.
class ReceiveDetailsScreen extends StatelessWidget {
  const ReceiveDetailsScreen({super.key, required this.receipt});
  final GoodsReceipt receipt;

  static Future<void> open(BuildContext context, GoodsReceipt g) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReceiveDetailsScreen(receipt: g)));

  static String _day(DateTime d) => '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';

  @override
  Widget build(BuildContext context) {
    final g = receipt;
    var gross = 0.0, discount = 0.0, vat = 0.0;
    for (final l in g.lines) {
      final p = l.priced;
      gross += p.gross;
      discount += p.discount;
      vat += p.tax;
    }
    final discountPct = gross > 0 ? discount / gross * 100 : 0.0;
    Widget row(String label, String? value, {bool bold = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(fontSize: 15, color: bold ? AppColors.ink : AppColors.inkSoft, fontWeight: bold ? FontWeight.w600 : FontWeight.w400)),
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
    Widget card(String? title, List<Widget> children) => _Frame(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (title != null) ...[
              Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
              const Divider(height: 18, color: Color(0xFFD5DEF2)),
            ],
            ...children,
            const SizedBox(height: 6),
          ]),
        );
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Receive Details'),
              Expanded(
                child: ListView(padding: EdgeInsets.fromLTRB(16, 14, 16, 24 + MediaQuery.paddingOf(context).bottom), children: [
                  card(g.number, [
                    if (g.statusLabel != 'Received') row('Status', g.statusLabel),
                    row('Receive Date', _day(g.date)),
                    row('Purchase Order', g.direct ? 'N/A (Direct)' : g.orderNumber),
                    row('Supplier', g.supplier),
                    row('Office', g.office),
                    row('Warehouse', g.warehouse),
                    row('Item Type', g.itemType),
                    row('Payment Type', g.paymentType),
                    row('Challan No', g.challanNumber),
                    row('VAT Challan No', g.vatChallan),
                    row('Supplier Invoice No', g.supplierInvoice),
                    row('Delivery No', g.gatePass),
                    row('Created By', g.receivedBy),
                    row('Remarks', g.note),
                  ]),
                  const SizedBox(height: 16),
                  card('Summary', [
                    row('Price Including VAT', 'No'),
                    row('Total Quantity', _n(g.qty)),
                    row('Item Total', _n(gross)),
                    row('Total VAT', _n(vat)),
                    row('Discount (${discountPct.toStringAsFixed(2)}%)', _n(discount)),
                    row('Others Cost', _n(g.othersCost)),
                    if (g.vds > 0) row('VDS', _n(g.vds)),
                    if (g.returned > 0) row('Returned', _n(g.returned)),
                    row('Pending', _n(g.pending)),
                    row('Net Amount', _n(g.total), bold: true),
                  ]),
                  const SizedBox(height: 16),
                  Padding(
                    padding: const EdgeInsets.only(left: 2, bottom: 10),
                    child: Text('Items (${g.lines.length})', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
                  ),
                  for (final (i, l) in g.lines.indexed) ...[
                    _Frame(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          SizedBox(width: 26, child: Text('${i + 1}', style: const TextStyle(fontSize: 15, color: AppColors.ink))),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(l.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
                              Text('${l.code} · ${l.uom}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
                            ]),
                          ),
                        ]),
                        if ((l.remarks ?? '').isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(l.remarks!, style: const TextStyle(fontSize: 14, color: AppColors.inkSoft))),
                        const SizedBox(height: 10),
                        _Figures(cells: [
                          ('Quantity', _n(l.received)),
                          ('Loss', _n(l.rejected)),
                          ('Rate', _n(l.unitPrice)),
                          ('Item Total', _n(l.priced.gross)),
                          ('VAT', _n(l.priced.tax)),
                          ('Net', _n(l.total)),
                        ]),
                      ]),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (g.history.isNotEmpty)
                    card('History', [
                      for (final h in g.history)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text('${orderDate(h.at)} · ${h.action.replaceAll('_', ' ').toLowerCase()} by ${h.by}${h.comment == null ? '' : ' — ${h.comment}'}', style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
                        ),
                    ]),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _DateSheet extends StatefulWidget {
  const _DateSheet({required this.api, required this.scope, required this.receipt});
  final GoodsReceiptApi api;
  final SalesScope scope;
  final GoodsReceipt receipt;

  @override
  State<_DateSheet> createState() => _DateSheetState();
}

class _DateSheetState extends State<_DateSheet> {
  late DateTime _date = widget.api.today;
  var _busy = false;

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await widget.api.changeDate(widget.scope, widget.receipt.id, _date);
      if (mounted) Navigator.pop(context, true);
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _sheetTitle(context, 'Change Receive Date', widget.receipt.number),
            SalesTapField(
              label: 'New Receive Date',
              value: orderDate(_date),
              icon: Icons.calendar_month_rounded,
              onTap: () async {
                final p = await showDatePicker(context: context, initialDate: _date, firstDate: widget.receipt.orderDate, lastDate: widget.api.today, helpText: 'Receive Date');
                if (p != null) setState(() => _date = p);
              },
            ),
            const SizedBox(height: 18),
            SalesPrimaryButton(label: 'Change Date', busy: _busy, onPressed: _busy ? null : _save),
          ]),
        ),
      );
}

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.scope, required this.options, required this.itemTypes, required this.initial, required this.reset, required this.today, required this.receipts});
  final SalesScope scope;
  final PoOptions options;
  final List<String> itemTypes;
  final _Filter initial, reset;
  final DateTime today;
  final bool receipts;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late String? _office = widget.initial.officeId, _supplier = widget.initial.supplierId, _type = widget.initial.type, _itemType = widget.initial.itemType;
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
            _sheetTitle(context, 'Filter'),
            Flexible(
              child: SingleChildScrollView(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _drop('Office', _office, [(null, 'All'), for (final x in widget.scope.offices) (x.id, x.name)], (v) => _office = v),
                  _drop('Supplier', _supplier, [(null, 'All'), for (final s in widget.options.suppliers) (s.id, s.name)], (v) => _supplier = v),
                  _date('From Date', _from, (v) => _from = v),
                  _date('To Date', _to, (v) => _to = v),
                  if (widget.receipts) ...[
                    _drop('GRN Type', _type, const [(null, 'All'), ('PO', 'Against PO'), ('Direct', 'Direct Receive')], (v) => _type = v),
                    _drop('Item Type', _itemType, [(null, 'All'), for (final t in widget.itemTypes) (t, t)], (v) => _itemType = v),
                  ],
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
                    Navigator.pop<_Filter>(context, (officeId: _office, supplierId: _supplier, from: _from, to: _to, type: _type, itemType: _itemType));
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
