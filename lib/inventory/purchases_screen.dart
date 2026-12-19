import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, salesFieldDecoration;
import '../sales/quotation_screen.dart' show QuotationEmpty, QuotationProblem, quotationGradient, quotationQty;
import '../widgets/animated_logo.dart';
import 'inventory_widgets.dart';
import 'purchase_form_screen.dart';
import 'purchases_api.dart';

/// Purchases on one page of the list.
const _pageSize = 10;

/// Inventory › Purchase Receive: "Purchases", with today's receives that still need a retail
/// price under "Un-retailed".
class PurchasesScreen extends StatefulWidget {
  const PurchasesScreen({super.key, required this.api});
  final PurchasesApi api;

  static Future<void> open(BuildContext context, AuthService auth) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => PurchasesScreen(api: PurchasesApi(auth.db, userId: auth.user!.id))));

  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends State<PurchasesScreen> {
  SalesScope? _scope;
  Purchases? _rows;
  String? _error;
  var _tab = 0, _page = 0, _asked = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final asked = ++_asked;
    setState(() => _error = null);
    try {
      final scope = _scope ?? await widget.api.scope();
      final rows = await widget.api.list(scope);
      if (!mounted || asked != _asked) return;
      setState(() {
        _scope = scope;
        _rows = rows;
      });
    } on SalesException catch (e) {
      if (mounted && asked == _asked) setState(() => _error = e.message);
    }
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _add() async {
    final done = await PurchaseFormScreen.open(context, api: widget.api, scope: _scope!);
    if (done == null || !mounted) return;
    _toast([
      if (done.receipt != null) '${done.receipt} ${done.receiptWaits ? 'is waiting for approval' : 'received'}.',
      if (done.returned != null) '${done.returned} ${done.returnWaits ? 'is waiting for approval' : 'returned'}.',
    ].join(' '));
    _page = 0;
    _load();
  }

  Future<void> _details(GoodsReceipt g) async {
    final changed = await PurchaseDetailsScreen.open(context, api: widget.api, scope: _scope!, receipt: g, prices: _rows!.prices);
    if (changed == true && mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final shown = rows == null ? const <GoodsReceipt>[] : (_tab == 0 ? rows.unretailed : rows.all);
    final pages = math.max(1, (shown.length / _pageSize).ceil());
    final page = math.min(_page, pages - 1);
    final list = shown.skip(page * _pageSize).take(_pageSize).toList();
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              _Header(title: 'Purchases', subtitle: _scope?.unit.name),
              _Toggle(
                labels: const ['Un-retailed', 'Purchases'],
                selected: _tab,
                onSelect: (i) => setState(() {
                  _tab = i;
                  _page = 0;
                }),
              ),
              Expanded(
                child: rows == null
                    ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: ListView(
                          key: ValueKey((_tab, page)),
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                          children: [
                            if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
                            if (list.isEmpty)
                              _tab == 0
                                  ? const QuotationEmpty(icon: Icons.inbox_rounded, title: 'Nothing waiting to retail', text: "Today's receives appear here.")
                                  : const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No purchases yet', text: 'Tap "Add new purchases" to receive goods.'),
                            for (final g in list) _PurchaseCard(receipt: g, onTap: () => _details(g)),
                          ],
                        ),
                      ),
              ),
              ColoredBox(
                color: Colors.white.withValues(alpha: 0.75),
                child: Row(children: [
                  IconButton(tooltip: 'Previous Page', color: AppColors.accentStrong, onPressed: page > 0 ? () => setState(() => _page = page - 1) : null, icon: const Icon(Icons.chevron_left_rounded)),
                  Expanded(child: Text('${page + 1}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink))),
                  IconButton(tooltip: 'Next Page', color: AppColors.accentStrong, onPressed: page < pages - 1 ? () => setState(() => _page = page + 1) : null, icon: const Icon(Icons.chevron_right_rounded)),
                ]),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(12, 10, 12, 10 + MediaQuery.paddingOf(context).bottom),
                child: SalesPrimaryButton(label: 'Add new purchases', icon: Icons.add_rounded, onPressed: rows != null && _scope!.may('create') ? _add : null),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.title, this.subtitle});
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Container(
        color: Colors.white.withValues(alpha: 0.5),
        padding: const EdgeInsets.all(8),
        child: Row(children: [
          IconButton(tooltip: 'Back', onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w500, color: AppColors.ink)),
              Text(subtitle ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
            ]),
          ),
        ]),
      );
}

/// Two choices in one pill; the chosen one is filled.
class _Toggle extends StatelessWidget {
  const _Toggle({required this.labels, required this.selected, required this.onSelect});
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.75), borderRadius: BorderRadius.circular(18)),
        child: Row(children: [
          for (final (i, label) in labels.indexed)
            Expanded(
              child: Semantics(
                button: true,
                selected: i == selected,
                child: Material(
                  type: MaterialType.transparency,
                  child: Ink(
                    decoration: BoxDecoration(gradient: i == selected ? quotationGradient : null, borderRadius: BorderRadius.circular(14)),
                    child: InkWell(
                      onTap: () => onSelect(i),
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        child: Text(label, textAlign: TextAlign.center, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500, color: i == selected ? Colors.white : AppColors.inkSoft)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      );
}

class _PurchaseCard extends StatelessWidget {
  const _PurchaseCard({required this.receipt, required this.onTap});
  final GoodsReceipt receipt;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final g = receipt;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [Colors.white, Color(0xFFDFE9FE)], stops: [0.05, 0.5]),
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [BoxShadow(color: Color(0x261E1B4B), blurRadius: 5, offset: Offset(0, 2))],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 11, 10, 11),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(g.supplier, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w500, color: AppColors.ink)),
                  const SizedBox(height: 3),
                  Text('${g.number} · ${orderDate(g.date)} · ${taka(g.total)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                  if (g.statusLabel != 'Received') Text(g.statusLabel, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: g.status == 'CANCELLED' ? AppColors.danger : AppColors.warning)),
                ]),
              ),
              const Icon(Icons.chevron_right_rounded, color: AppColors.inkMuted),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A purchase in full; a retail price can be set for what is sold. Pops true when it changed.
class PurchaseDetailsScreen extends StatefulWidget {
  const PurchaseDetailsScreen({super.key, required this.api, required this.scope, required this.receipt, required this.prices});
  final PurchasesApi api;
  final SalesScope scope;
  final GoodsReceipt receipt;
  final Map<String, RetailPrice> prices;

  static Future<bool?> open(BuildContext context, {required PurchasesApi api, required SalesScope scope, required GoodsReceipt receipt, required Map<String, RetailPrice> prices}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => PurchaseDetailsScreen(api: api, scope: scope, receipt: receipt, prices: prices)));

  @override
  State<PurchaseDetailsScreen> createState() => _PurchaseDetailsScreenState();
}

class _PurchaseDetailsScreenState extends State<PurchaseDetailsScreen> {
  late final _prices = {...widget.prices};
  var _changed = false, _cancelling = false;

  /// The item whose price is being saved.
  String? _pricing;
  bool get _busy => _cancelling || _pricing != null;

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _price(ReceiptLine l) async {
    final id = l.itemId!, now = _prices[id]!;
    final price = await showDialog<double>(context: context, builder: (_) => _RetailDialog(line: l, price: now.price));
    if (price == null || !mounted || _busy) return;
    setState(() => _pricing = id);
    try {
      await widget.api.setRetail(widget.scope, id, price);
      if (!mounted) return;
      setState(() {
        _prices[id] = (price: price, sellable: now.sellable);
        _changed = true;
      });
      _toast('Retail price of ${l.name} is ${taka(price)}.');
    } on SalesException catch (e) {
      if (mounted) _toast(e.message);
    } finally {
      if (mounted) setState(() => _pricing = null);
    }
  }

  Future<void> _cancel() async {
    final g = widget.receipt;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Cancel ${g.number}?'),
        content: Text(g.status == 'DRAFT' ? 'It is waiting for approval and has not entered the stock yet.' : 'The goods leave ${g.warehouse ?? 'the warehouse'} again and ${taka(g.total)} comes off what is owed to ${g.supplier}.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: AppColors.danger), onPressed: () => Navigator.pop(context, true), child: const Text('Cancel Purchase')),
        ],
      ),
    );
    if (yes != true || !mounted || _busy) return;
    setState(() => _cancelling = true);
    try {
      await widget.api.cancel(widget.scope, g);
      if (!mounted) return;
      _toast('${g.number} cancelled.');
      setState(() => _cancelling = false);
      Navigator.of(context).pop(true);
    } on SalesException catch (e) {
      if (!mounted) return;
      setState(() => _cancelling = false);
      _toast(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.receipt;
    String or(String? v) => (v ?? '').trim().isEmpty ? '-' : v!.trim();
    Widget info(String label, String? value) => InventoryInfo(label, or(value));
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !_busy) Navigator.of(context).pop(_changed);
      },
      child: InventoryDetailsPage(title: 'Purchase Details', children: [
        InventoryCard(title: g.number, trailing: g.statusLabel == 'Received' ? null : InventoryPill(g.statusLabel, g.status == 'CANCELLED' ? AppColors.danger : AppColors.warning), children: [
          info('Payee', g.supplier),
          info('Purchase Date', orderDate(g.date)),
          info('Purchase Order', g.direct ? 'Direct' : g.orderNumber),
          info('Office', g.office),
          info('Warehouse', g.warehouse),
          info('Supplier Invoice No', g.supplierInvoice),
          info('Challan No', g.challanNumber),
          info('Received By', g.receivedBy),
          info('Remarks', g.note),
        ]),
        InventoryFigures([
          ('Total Qty', quotationQty(g.accepted)),
          ('Total Cost', taka(g.total)),
          ('Unpaid', taka(g.pending)),
          if (g.returned > 0) ('Returned', taka(g.returned)),
        ]),
        for (final l in g.lines) _line(l),
        if (widget.scope.may('delete') && g.live)
          _cancelling
              ? const Center(child: SizedBox(width: 40, height: 40, child: LogoLoader()))
              : TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: AppColors.danger, minimumSize: const Size.fromHeight(48)),
                  onPressed: _busy ? null : _cancel,
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('Cancel Purchase'),
                ),
      ]),
    );
  }

  Widget _line(ReceiptLine l) {
    final price = _prices[l.itemId], cost = receiptUnitCost(l);
    return InventorySurface(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(l.name, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
        Text(l.code, style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
        if ((l.remarks ?? '').isNotEmpty) Text(l.remarks!, style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
        const SizedBox(height: 8),
        InventoryFigures([
          ('Qty (${l.uom})', quotationQty(l.accepted)),
          ('Unit Cost', taka(cost)),
          ('Total', taka(l.total)),
          if (price != null && price.sellable) ...[
            ('Retail Price', price.price > 0 ? taka(price.price) : 'Not set'),
            ('Margin', price.price > 0 ? '${quotationQty(PurchaseLine.margin(price.price, cost))}%' : '-'),
          ],
        ], highlight: price != null && !(price.price > 0) ? 'Retail Price' : null),
        if (price != null && price.sellable && widget.receipt.status != 'CANCELLED')
          Align(
            alignment: Alignment.centerRight,
            child: _pricing == l.itemId
                ? const Padding(padding: EdgeInsets.all(10), child: SizedBox(width: 28, height: 28, child: LogoLoader()))
                : InventoryLink(price.price > 0 ? 'Change Retail Price' : 'Set Retail Price', Icons.sell_outlined, _busy ? null : () => _price(l)),
          ),
      ]),
    );
  }
}

class _RetailDialog extends StatefulWidget {
  const _RetailDialog({required this.line, required this.price});
  final ReceiptLine line;
  final double price;

  @override
  State<_RetailDialog> createState() => _RetailDialogState();
}

class _RetailDialogState extends State<_RetailDialog> {
  late final _text = TextEditingController(text: widget.price > 0 ? quotationQty(widget.price) : '');

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  double get _value => double.tryParse(_text.text.trim()) ?? 0;

  void _set() {
    if (_value > 0) Navigator.pop(context, _value);
  }

  @override
  Widget build(BuildContext context) {
    final cost = receiptUnitCost(widget.line);
    return AlertDialog(
      title: Text(widget.line.name, style: const TextStyle(fontSize: 17)),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(
          controller: _text,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [purchaseMoneyInput],
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _set(),
          decoration: salesFieldDecoration('Retail Price').copyWith(prefixText: '৳ ', suffixText: '/ ${widget.line.uom}'),
        ),
        const SizedBox(height: 10),
        Text('Cost ${taka(cost)} · Margin ${quotationQty(PurchaseLine.margin(_value, cost))}%', style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
        const Text('This changes the price on the Item Profile.', style: TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')), FilledButton(onPressed: _value > 0 ? _set : null, child: const Text('Set'))],
    );
  }
}
