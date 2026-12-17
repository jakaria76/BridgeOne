import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart';
import 'po_form_screen.dart' show PurchasePickSheet;
import 'return_api.dart';

String _n(double v) => taka(v).replaceFirst('৳ ', '');
String _plain(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '');
double _num(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;
double _r2(double v) => (v * 100).roundToDouble() / 100;

typedef ReturnResult = ({String number, String status});

Widget _card(String title, List<Widget> children) => Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24), boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))]),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), gradient: const LinearGradient(colors: [Colors.white, Color(0xFFE4EBFB)], begin: Alignment.topCenter, end: Alignment.bottomCenter)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
          const Divider(height: 18, color: Color(0xFFE6EAF4)),
          for (final c in children) Padding(padding: const EdgeInsets.only(bottom: 12), child: c),
        ]),
      ),
    );

Widget _box(String label, Widget child) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
      const SizedBox(height: 4),
      child,
    ]);

Widget _readOnly(String value) => Container(
      height: 52,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(color: const Color(0xFFE5E9F2), borderRadius: BorderRadius.circular(16)),
      child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, color: AppColors.inkSoft)),
    );

Widget _qtyField(TextEditingController c, VoidCallback changed) => SizedBox(
      height: 52,
      child: TextField(
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
        onChanged: (_) => changed(),
        decoration: salesFieldDecoration('').copyWith(labelText: null, contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14)),
      ),
    );

Widget _sumRow(String label, String value, {bool bold = false}) => Row(children: [
      Expanded(child: Text(label, style: TextStyle(fontSize: 15, color: bold ? AppColors.ink : AppColors.inkSoft, fontWeight: bold ? FontWeight.w600 : FontWeight.w400))),
      Text(value, style: TextStyle(fontSize: bold ? 17 : 15, fontWeight: bold ? FontWeight.w700 : FontWeight.w600, color: AppColors.ink)),
    ]);

Widget _bottomBar(BuildContext context, double amount, bool busy, VoidCallback? onPressed) => Container(
      padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + MediaQuery.paddingOf(context).bottom),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), border: const Border(top: BorderSide(color: Colors.white))),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            const Text('Return Amount', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
            FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(_n(amount), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
          ]),
        ),
        SizedBox(width: 200, child: SalesPrimaryButton(label: 'Return', busy: busy, onPressed: onPressed)),
      ]),
    );

Scaffold _scaffold(String title, Widget body, Widget bottom) => Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [QuotationHeader(title: title), Expanded(child: body), bottom]),
          ),
        ),
      ),
    );

/// Full Return / Partial Return of a receipt: each line goes back at the receipt's cost. A return
/// that empties the receipt takes back its whole remaining net amount (charges included).
class ReturnFormScreen extends StatefulWidget {
  const ReturnFormScreen({super.key, required this.api, required this.scope, required this.source, required this.full});
  final PurchaseReturnApi api;
  final SalesScope scope;
  final ReturnableReceipt source;
  final bool full;

  static Future<ReturnResult?> open(BuildContext context, {required PurchaseReturnApi api, required SalesScope scope, required ReturnableReceipt source, required bool full}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReturnFormScreen(api: api, scope: scope, source: source, full: full)));

  @override
  State<ReturnFormScreen> createState() => _ReturnFormScreenState();
}

class _ReturnFormScreenState extends State<ReturnFormScreen> {
  late DateTime _date = widget.api.today;
  final _remarks = TextEditingController();
  late final _lines = [for (final l in widget.source.lines) if (l.left > 0) l];
  late final _qty = [for (final l in _lines) TextEditingController(text: widget.full ? _plain(l.left) : '')];
  var _busy = false;

  @override
  void dispose() {
    for (final c in [_remarks, ..._qty]) {
      c.dispose();
    }
    super.dispose();
  }

  ({double gross, double vat, double net}) _priced(ReturnableLine l, double qty) {
    final net = _r2(qty * l.line.rate);
    final v = l.line.vatPercent;
    final vat = v > 0 ? _r2(net * v / (100 + v)) : 0.0;
    return (gross: _r2(net - vat), vat: vat, net: net);
  }

  ({double qty, double gross, double vat, double amount}) get _totals {
    var qty = 0.0, gross = 0.0, vat = 0.0, net = 0.0;
    var all = true;
    for (final (i, l) in _lines.indexed) {
      final q = _num(_qty[i]).clamp(0, l.left).toDouble();
      final p = _priced(l, q);
      qty += q;
      gross += p.gross;
      vat += p.vat;
      net += p.net;
      if (l.left - q > 1e-9) all = false;
    }
    // Emptying the receipt returns the rest of its net amount, as the server books it.
    final rest = widget.source.receipt.total - widget.source.returnedValue;
    final amount = all && _lines.isNotEmpty ? math.max(net, rest) : net;
    return (qty: _r2(qty), gross: _r2(gross), vat: _r2(vat), amount: _r2(amount));
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    final lines = <ReturnInputLine>[];
    for (final (i, l) in _lines.indexed) {
      final q = _num(_qty[i]);
      if (q <= 0) continue;
      if (q > l.left + 1e-9) return _toast('${l.line.name}: only ${_n(l.left)} can still be returned.');
      lines.add(ReturnInputLine(itemId: l.line.itemId, code: l.line.code, qty: q, reason: _remarks.text.trim()));
    }
    if (lines.isEmpty) return _toast('Enter a return quantity for at least one item.');
    setState(() => _busy = true);
    try {
      final r = await widget.api.create(widget.scope, receiptId: widget.source.receipt.id, date: _date, remarks: _remarks.text, lines: lines);
      if (mounted) Navigator.pop<ReturnResult>(context, (number: r.number, status: r.status));
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast(e.message);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.source.receipt;
    final t = _totals;
    return _scaffold(
      widget.full ? 'Full Return' : 'Partial Return',
      ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
        _card(g.number, [
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(g.supplier, style: const TextStyle(fontSize: 15, color: AppColors.inkSoft)),
            Text([g.office, ?g.warehouse].join(' · '), style: const TextStyle(fontSize: 15, color: AppColors.inkSoft)),
            Text('Receive Net: ${_n(g.total)}', style: const TextStyle(fontSize: 15, color: AppColors.inkSoft)),
            if (widget.source.returnedValue > 0) Text('Already returned: ${_n(widget.source.returnedValue)}', style: const TextStyle(fontSize: 15, color: AppColors.inkSoft)),
            if (widget.full)
              Text(
                widget.source.untouched ? "The whole receive comes back, at the receive's own net amount." : 'Everything still returnable comes back, with the rest of the receive\'s net amount.',
                style: const TextStyle(fontSize: 15, color: Color(0xFFB45309)),
              ),
          ]),
        ]),
        const SizedBox(height: 16),
        _card('Return Info', [
          SalesTapField(
            label: 'Return Date',
            value: orderDate(_date),
            icon: Icons.calendar_month_rounded,
            onTap: () async {
              final p = await showDatePicker(context: context, initialDate: _date, firstDate: g.date, lastDate: widget.api.today, helpText: 'Return Date');
              if (p != null) setState(() => _date = p);
            },
          ),
          TextField(controller: _remarks, maxLength: 300, decoration: salesFieldDecoration('Remarks').copyWith(counterText: '')),
        ]),
        const SizedBox(height: 16),
        _card('Items (${_lines.length})', [
          for (final (i, l) in _lines.indexed)
            Builder(builder: (_) {
              final p = _priced(l, _num(_qty[i]).clamp(0, l.left).toDouble());
              return Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22), boxShadow: const [BoxShadow(color: Color(0x101E1B4B), blurRadius: 10, offset: Offset(0, 3))]),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), gradient: const LinearGradient(colors: [Color(0xFFF4F7FE), Color(0xFFDDE6FA)], begin: Alignment.topLeft, end: Alignment.bottomRight)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text(l.line.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
                    Text('${l.line.code} · ${l.line.uom}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
                    const SizedBox(height: 6),
                    Row(children: [
                      Expanded(child: _box('Return Qty', widget.full ? _readOnly(_plain(l.left)) : _qtyField(_qty[i], () => setState(() {})))),
                      const SizedBox(width: 10),
                      Expanded(child: _box('Rate', _readOnly(_plain(l.line.rate)))),
                      const SizedBox(width: 10),
                      Expanded(child: _box('VAT %', _readOnly(_plain(l.line.vatPercent)))),
                    ]),
                    const SizedBox(height: 8),
                    Text('Item Total: ${_n(p.gross)} · VAT: ${_n(p.vat)} · Net: ${_n(p.net)}', style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(12)),
                      child: Row(children: [
                        for (final (label, value) in [('Received', l.line.accepted), ('Already Returned', l.returned), ('Returnable', l.left)])
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
                              FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(_n(value), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink))),
                            ]),
                          ),
                      ]),
                    ),
                  ]),
                ),
              );
            }),
        ]),
        const SizedBox(height: 16),
        _card('Summary', [
          _sumRow('Total Quantity', _n(t.qty)),
          _sumRow('Item Total', _n(t.gross)),
          _sumRow('Total VAT', _n(t.vat)),
          _sumRow('Return Amount', _n(t.amount), bold: true),
        ]),
      ]),
      _bottomBar(context, t.amount, _busy, _busy ? null : _save),
    );
  }
}

class _Line {
  _Line({required this.item, required this.qty, required this.rate, required this.vat});
  final PoItem item;
  double qty, rate, vat;
  double get gross => _r2(qty * rate);
  double get vatAmount => _r2(gross * vat / 100);
  double get net => _r2(gross + vatAmount);
}

const _itemTypes = ['Inventory Item', 'Non-Inventory Item', 'Asset', 'Service'];

/// Return Without Reference: goods sent back to a supplier without a receipt, from the chosen
/// warehouse's stock, at the rate and VAT entered (the return line stores the rate with VAT).
class ReturnWithoutRefScreen extends StatefulWidget {
  const ReturnWithoutRefScreen({super.key, required this.api, required this.scope, required this.options});
  final PurchaseReturnApi api;
  final SalesScope scope;
  final PoOptions options;

  static Future<ReturnResult?> open(BuildContext context, {required PurchaseReturnApi api, required SalesScope scope, required PoOptions options}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReturnWithoutRefScreen(api: api, scope: scope, options: options)));

  @override
  State<ReturnWithoutRefScreen> createState() => _ReturnWithoutRefScreenState();
}

class _ReturnWithoutRefScreenState extends State<ReturnWithoutRefScreen> {
  late DateTime _date = widget.api.today;
  late String? _officeId = widget.options.defaultOfficeId;
  late String? _warehouseId = widget.options.warehouseOf(_officeId);
  String? _supplierId;
  var _itemType = 'Inventory Item';
  PoItem? _item;
  Map<String, double>? _stock;
  final _remarks = TextEditingController(), _qty = TextEditingController(), _rate = TextEditingController(), _vat = TextEditingController();
  final _lines = <_Line>[];
  var _busy = false;

  @override
  void initState() {
    super.initState();
    _loadStock();
  }

  @override
  void dispose() {
    for (final c in [_remarks, _qty, _rate, _vat]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadStock() async {
    final wh = _warehouseId;
    setState(() => _stock = null);
    if (wh == null) return;
    try {
      final s = await widget.api.warehouseStock(widget.scope, wh);
      if (mounted && wh == _warehouseId) setState(() => _stock = s);
    } on SalesException catch (e) {
      _toast(e.message);
    }
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<T?> _pickFrom<T>(String title, List<(T, String, String?)> options) => showModalBottomSheet<T>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        builder: (_) => PurchasePickSheet<T>(title: title, options: options),
      );

  double _inStock(String itemId) => _stock?[itemId] ?? 0;

  /// What is still free to return of an item: its stock less what the list already takes.
  double _free(String itemId, {_Line? except}) => _inStock(itemId) - _lines.where((l) => l.item.id == itemId && l != except).fold(0.0, (s, l) => s + l.qty);

  ({double qty, double vat, double amount}) get _totals => (
        qty: _r2(_lines.fold(0.0, (s, l) => s + l.qty)),
        vat: _r2(_lines.fold(0.0, (s, l) => s + l.vatAmount)),
        amount: _r2(_lines.fold(0.0, (s, l) => s + l.net)),
      );

  Future<void> _pickItem() async {
    if (_warehouseId == null) return _toast('Select the warehouse first.');
    final stock = _stock;
    if (stock == null) return _toast('Loading the warehouse stock…');
    final items = [...widget.options.items]..sort((a, b) {
        final sa = _inStock(a.id) > 0, sb = _inStock(b.id) > 0;
        return sa == sb ? a.name.toLowerCase().compareTo(b.name.toLowerCase()) : (sa ? -1 : 1);
      });
    final id = await _pickFrom<String>('Item', [for (final x in items) (x.id, '${x.code} - ${x.name}', 'Stock ${_n(_inStock(x.id))} ${x.uom} · rate ${_n(x.cost)}${x.vatPercent > 0 ? ' · VAT ${_plain(x.vatPercent)}%' : ''}')]);
    if (id == null) return;
    final x = widget.options.items.firstWhere((x) => x.id == id);
    setState(() {
      _item = x;
      if (_num(_qty) <= 0) _qty.text = '1';
      _rate.text = _plain(x.cost);
      _vat.text = _plain(x.vatPercent);
    });
  }

  void _add() {
    FocusScope.of(context).unfocus();
    final i = _item;
    if (i == null) return _toast('Select the item being returned.');
    final q = _num(_qty), r = _num(_rate), v = _num(_vat);
    if (!(q > 0)) return _toast('Enter a return quantity greater than 0.');
    if (r < 0) return _toast('The rate cannot be negative.');
    if (v < 0 || v > 100) return _toast('VAT % must be between 0 and 100.');
    final free = _free(i.id);
    if (q > free + 1e-9) return _toast('${i.name}: only ${_n(free < 0 ? 0 : free)} ${i.uom} in ${_warehouseName ?? 'the warehouse'}.');
    setState(() {
      final same = _lines.where((l) => l.item.id == i.id && l.rate == _r2(r) && l.vat == v).firstOrNull;
      if (same != null) {
        same.qty += q;
      } else {
        _lines.add(_Line(item: i, qty: q, rate: _r2(r), vat: v));
      }
      _item = null;
      _qty.clear();
      _rate.clear();
      _vat.clear();
    });
  }

  String? get _warehouseName => widget.options.warehouses.where((w) => w.id == _warehouseId).firstOrNull?.name;

  Future<void> _changeWarehouse(String? v) async {
    if (v == _warehouseId) return;
    if (_lines.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Change warehouse?'),
          content: const Text('The items added so far are removed; they were checked against this warehouse\'s stock.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Change')),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() {
      _warehouseId = v;
      _lines.clear();
      _item = null;
    });
    await _loadStock();
  }

  Future<void> _editLine(_Line l) async {
    final qty = TextEditingController(text: _plain(l.qty)), rate = TextEditingController(text: _plain(l.rate)), vat = TextEditingController(text: _plain(l.vat));
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(l.item.name),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('In stock: ${_n(_inStock(l.item.id))} ${l.item.uom}', style: const TextStyle(color: AppColors.inkSoft)),
          const SizedBox(height: 10),
          TextField(controller: qty, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: salesFieldDecoration('Return Quantity')),
          const SizedBox(height: 10),
          TextField(controller: rate, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: salesFieldDecoration('Rate')),
          const SizedBox(height: 10),
          TextField(controller: vat, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: salesFieldDecoration('VAT %')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Set')),
        ],
      ),
    );
    final q = double.tryParse(qty.text.trim()) ?? 0, r = double.tryParse(rate.text.trim()) ?? -1, v = double.tryParse(vat.text.trim()) ?? -1;
    for (final c in [qty, rate, vat]) {
      c.dispose();
    }
    if (ok != true || !mounted) return;
    if (!(q > 0)) return _toast('Enter a return quantity greater than 0.');
    if (r < 0) return _toast('The rate cannot be negative.');
    if (v < 0 || v > 100) return _toast('VAT % must be between 0 and 100.');
    final free = _free(l.item.id, except: l);
    if (q > free + 1e-9) return _toast('${l.item.name}: only ${_n(free < 0 ? 0 : free)} ${l.item.uom} in stock.');
    setState(() {
      l.qty = q;
      l.rate = _r2(r);
      l.vat = v;
    });
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (_officeId == null) return _toast('Select the office.');
    if (_warehouseId == null) return _toast('Select the warehouse the goods are returned from.');
    if (_supplierId == null) return _toast('Select the supplier the goods are returned to.');
    if (_lines.isEmpty) return _toast('Add at least one item to return.');
    setState(() => _busy = true);
    try {
      final remarks = [_remarks.text.trim(), if (_itemType != 'Inventory Item') 'Item Type: $_itemType'].where((s) => s.isNotEmpty).join(' | ');
      final r = await widget.api.create(
        widget.scope,
        warehouseId: _warehouseId,
        supplierId: _supplierId,
        date: _date,
        remarks: remarks,
        // The return line keeps one rate: the rate with its VAT.
        lines: [for (final l in _lines) ReturnInputLine(itemId: l.item.id, qty: l.qty, rate: l.qty > 0 ? l.net / l.qty : l.rate, reason: _remarks.text.trim())],
      );
      if (mounted) Navigator.pop<ReturnResult>(context, (number: r.number, status: r.status));
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast(e.message);
      }
    }
  }

  Widget _drop(String label, String? value, List<(String, String)> items, ValueChanged<String?> onChanged, {Key? key, String? hint}) => DropdownButtonFormField<String>(
        key: key,
        initialValue: items.any((i) => i.$1 == value) ? value : null,
        isExpanded: true,
        decoration: salesFieldDecoration(label),
        hint: hint == null ? null : Text(hint),
        items: [for (final (v, t) in items) DropdownMenuItem(value: v, child: Text(t, overflow: TextOverflow.ellipsis))],
        onChanged: onChanged,
      );

  Widget _number(TextEditingController c, String label, {String? suffix}) => TextField(
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
        onChanged: (_) => setState(() {}),
        decoration: salesFieldDecoration(label).copyWith(suffixText: suffix),
      );

  @override
  Widget build(BuildContext context) {
    final o = widget.options;
    final warehouses = [for (final w in o.warehouses) if (w.officeId == _officeId) w];
    final i = _item;
    final t = _totals;
    final preview = i == null ? null : _Line(item: i, qty: _num(_qty), rate: _num(_rate), vat: _num(_vat));
    return _scaffold(
      'Return Without Reference',
      ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
        _card('Return Info', [
          SalesTapField(
            label: 'Return Date',
            value: orderDate(_date),
            icon: Icons.calendar_month_rounded,
            onTap: () async {
              final p = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(widget.api.today.year - 1), lastDate: widget.api.today, helpText: 'Return Date');
              if (p != null) setState(() => _date = p);
            },
          ),
          _drop('Office', _officeId, [for (final x in o.offices) (x.id, x.name)], (v) {
            if (v == _officeId) return;
            setState(() => _officeId = v);
            _changeWarehouse(o.warehouseOf(v));
          }, hint: 'Select Office'),
          _drop('Warehouse', _warehouseId, [for (final w in warehouses) (w.id, w.name)], _changeWarehouse, key: ValueKey('wh-$_officeId-$_warehouseId'), hint: warehouses.isEmpty ? 'No warehouse for this office' : 'Select Warehouse'),
          SalesTapField(
            label: 'Supplier',
            value: o.suppliers.where((s) => s.id == _supplierId).firstOrNull?.name,
            placeholder: 'Select Supplier',
            icon: Icons.keyboard_arrow_down_rounded,
            required: true,
            onTap: () async {
              final id = await _pickFrom<String>('Supplier', [for (final s in o.suppliers) (s.id, s.name, [s.code, ?s.phone].where((x) => x.isNotEmpty).join(' · '))]);
              if (id != null) setState(() => _supplierId = id);
            },
          ),
          _drop('Item Type', _itemType, [for (final x in _itemTypes) (x, x)], (v) => setState(() => _itemType = v ?? 'Inventory Item')),
          TextField(controller: _remarks, maxLength: 300, decoration: salesFieldDecoration('Remarks').copyWith(counterText: '')),
        ]),
        const SizedBox(height: 16),
        _card('Add Item', [
          SalesTapField(label: 'Item', value: i == null ? null : '${i.code} - ${i.name}', placeholder: 'Select / Search Item', icon: Icons.keyboard_arrow_down_rounded, onTap: _pickItem),
          if (i != null) Text('In stock: ${_n(_inStock(i.id))} ${i.uom}${_warehouseName == null ? '' : ' in $_warehouseName'}', style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
          _number(_qty, 'Return Quantity', suffix: i?.uom),
          _number(_rate, 'Rate'),
          _number(_vat, 'VAT %'),
          if (preview != null && preview.qty > 0) Text('Item Total: ${_n(preview.gross)} · VAT: ${_n(preview.vatAmount)} · Net: ${_n(preview.net)}', style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
          Material(
            color: Colors.white.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: _add,
              child: const SizedBox(height: 56, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(Icons.add_rounded, color: AppColors.ink), SizedBox(width: 10), Text('Add Item', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w500, color: AppColors.ink))])),
            ),
          ),
        ]),
        const SizedBox(height: 16),
        _card('Items (${_lines.length})', [
          if (_lines.isEmpty) const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No items yet', text: 'Pick an item above and add it to build the return.'),
          for (final (k, l) in _lines.indexed)
            Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(16)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${k + 1}  ${l.item.name}', style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                    Text('${l.item.code} · ${_n(l.qty)} ${l.item.uom} × ${_n(l.rate)}${l.vat > 0 ? ' · VAT ${_plain(l.vat)}%' : ''}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                    Text('Item Total ${_n(l.gross)} · VAT ${_n(l.vatAmount)}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                    TextButton(onPressed: () => _editLine(l), style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 32)), child: const Text('Edit')),
                  ]),
                ),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(_n(l.net), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                  IconButton(tooltip: 'Remove', onPressed: () => setState(() => _lines.removeAt(k)), icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger)),
                ]),
              ]),
            ),
        ]),
        const SizedBox(height: 16),
        _card('Summary', [
          _sumRow('Total Quantity', _n(t.qty)),
          _sumRow('Total VAT', _n(t.vat)),
          _sumRow('Return Amount', _n(t.amount), bold: true),
        ]),
      ]),
      _bottomBar(context, t.amount, _busy, _busy ? null : _save),
    );
  }
}

