import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart';
import '../widgets/animated_logo.dart';
import 'po_form_screen.dart' show PurchasePickSheet, PurchaseStep, PurchaseSupplierSheet;
import 'receive_api.dart';

String _n(double v) => taka(v).replaceFirst('৳ ', '');
String _plain(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);
double _num(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;
double _r2(double v) => (v * 100).roundToDouble() / 100;

typedef ReceiveResult = ({String number, String status, String order});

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

Widget _field(TextEditingController c, String label, {int max = 100, bool number = false, VoidCallback? changed, bool enabled = true}) => TextField(
      controller: c,
      maxLength: max,
      enabled: enabled,
      keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : null,
      inputFormatters: number ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))] : null,
      onChanged: changed == null ? null : (_) => changed(),
      decoration: salesFieldDecoration(label).copyWith(counterText: '', fillColor: enabled ? null : const Color(0xFFE5E9F2)),
    );

Widget _bottomBar(BuildContext context, double net, String label, bool busy, VoidCallback? onPressed) => Container(
      padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + MediaQuery.paddingOf(context).bottom),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), border: const Border(top: BorderSide(color: Colors.white))),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            const Text('Net Amount', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
            FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(_n(net), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
          ]),
        ),
        SizedBox(width: 200, child: SalesPrimaryButton(label: label, busy: busy, onPressed: onPressed)),
      ]),
    );

Widget _check(String label, bool value, ValueChanged<bool> set) => InkWell(
      onTap: () => set(!value),
      child: Row(children: [
        Checkbox(value: value, onChanged: (v) => set(v ?? false)),
        Flexible(child: Text(label, style: const TextStyle(fontSize: 15.5, color: AppColors.ink))),
      ]),
    );

/// Receive against an approved order (the ERP's receive form): each line due, with the
/// quantity received and rejected; the accepted part enters stock at the order's line cost.
class ReceiveFormScreen extends StatefulWidget {
  const ReceiveFormScreen({super.key, required this.api, required this.scope, required this.order});
  final GoodsReceiptApi api;
  final SalesScope scope;
  final PurchaseOrderRow order;

  static Future<ReceiveResult?> open(BuildContext context, {required GoodsReceiptApi api, required SalesScope scope, required PurchaseOrderRow order}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReceiveFormScreen(api: api, scope: scope, order: order)));

  @override
  State<ReceiveFormScreen> createState() => _ReceiveFormScreenState();
}

class _ReceiveFormScreenState extends State<ReceiveFormScreen> {
  late DateTime _date = widget.api.today;
  DateTime? _challanDate;
  final _c = {for (final k in ['challan', 'shipment', 'gate', 'vat', 'invoice', 'remarks']) k: TextEditingController()};
  late final _lines = [for (final l in widget.order.lines) if (l.outstanding > 0) l];
  late final _received = [for (final l in _lines) TextEditingController(text: _plain(l.outstanding))];
  late final _rejected = [for (final _ in _lines) TextEditingController()];
  var _busy = false;

  @override
  void initState() {
    super.initState();
    // The order's document numbers (the ERP's poDocFields).
    final notes = widget.order.notes ?? '';
    String? pick(String label) => RegExp('$label: ([^|\\n(]+)').firstMatch(notes)?.group(1)?.trim();
    _c['shipment']!.text = pick('Shipment Doc') ?? '';
    _c['gate']!.text = pick('Delivery No') ?? '';
    _c['vat']!.text = pick('VAT Challan') ?? '';
    _c['invoice']!.text = pick('Sales Inv') ?? '';
  }

  @override
  void dispose() {
    for (final c in [..._c.values, ..._received, ..._rejected]) {
      c.dispose();
    }
    super.dispose();
  }

  double _rate(PoLine l) => l.qty > 0 ? _r2(l.total / l.qty) : 0;
  double get _net => _r2([for (final (i, l) in _lines.indexed) _r2((_num(_received[i]) - _num(_rejected[i])).clamp(0, double.infinity) * _rate(l))].fold(0.0, (s, v) => s + v));

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    final lines = <ReceiveLine>[];
    for (final (i, l) in _lines.indexed) {
      final rec = _num(_received[i]), rej = _num(_rejected[i]);
      if (rec <= 0) continue;
      if (rej > rec) return _toast('${l.name}: Rejected is more than received.');
      if (rec - rej > l.outstanding + 1e-9) return _toast('${l.name}: Only ${_n(l.outstanding)} is due.');
      lines.add(ReceiveLine(orderLineId: l.id!, received: rec, rejected: rej));
    }
    if (lines.isEmpty) return _toast('Enter a received quantity for at least one item.');
    setState(() => _busy = true);
    try {
      final g = await widget.api.receive(widget.scope, widget.order.id, ReceiveInput(
        date: _date,
        challanNumber: _c['challan']!.text,
        challanDate: _challanDate,
        shipmentDocument: _c['shipment']!.text,
        gatePass: _c['gate']!.text,
        vatChallan: _c['vat']!.text,
        supplierInvoice: _c['invoice']!.text,
        remarks: _c['remarks']!.text,
        lines: lines,
      ));
      if (mounted) Navigator.pop<ReceiveResult>(context, (number: g.number, status: g.status, order: widget.order.number));
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast(e.message);
      }
    }
  }

  Future<void> _pickDate(DateTime? v, String help, ValueChanged<DateTime> set, {DateTime? first, DateTime? last}) async {
    final p = await showDatePicker(context: context, initialDate: v ?? widget.api.today, firstDate: first ?? DateTime(2020), lastDate: last ?? DateTime(widget.api.today.year + 1), helpText: help);
    if (p != null) setState(() => set(p));
  }

  @override
  Widget build(BuildContext context) {
    final po = widget.order;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              QuotationHeader(title: 'Receive ${po.number}'),
              Expanded(
                child: ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
                  _card('Receive Info', [
                    Text('${po.supplier}\n${[po.office, ?po.warehouse].join(' · ')}', style: const TextStyle(fontSize: 15, color: AppColors.inkSoft)),
                    SalesTapField(label: 'Receive Date', value: orderDate(_date), icon: Icons.calendar_month_rounded, onTap: () => _pickDate(_date, 'Receive Date', (v) => _date = v, first: po.date, last: widget.api.today)),
                    _field(_c['challan']!, 'Challan No'),
                    SalesTapField(label: 'Challan Date', value: _challanDate == null ? null : orderDate(_challanDate!), placeholder: 'Select date', icon: Icons.calendar_month_rounded, onTap: () => _pickDate(_challanDate, 'Challan Date', (v) => _challanDate = v)),
                    _field(_c['shipment']!, 'Shipment Document Number'),
                    _field(_c['gate']!, 'Delivery Number'),
                    _field(_c['vat']!, 'VAT Challan Number'),
                    _field(_c['invoice']!, 'Sales Invoice Number'),
                    _field(_c['remarks']!, 'Remarks', max: 600),
                  ]),
                  const SizedBox(height: 16),
                  _card('Items (${_lines.length})', [
                    for (final (i, l) in _lines.indexed)
                      Container(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(16)),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Text(l.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                          Text('${l.code} · ordered ${_n(l.qty)} · received ${_n(l.received)} · due ${_n(l.outstanding)} ${l.uom} · rate ${_n(_rate(l))}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                          const SizedBox(height: 8),
                          Row(children: [
                            Expanded(child: _field(_received[i], 'Received', max: 12, number: true, changed: () => setState(() {}))),
                            const SizedBox(width: 10),
                            Expanded(child: _field(_rejected[i], 'Rejected', max: 12, number: true, changed: () => setState(() {}))),
                          ]),
                        ]),
                      ),
                  ]),
                ]),
              ),
              _bottomBar(context, _net, 'Receive', _busy, _busy ? null : _save),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Line {
  _Line({this.itemId, required this.code, required this.name, required this.uom, required this.qty, required this.rate, this.vat = 0, this.note = ''});
  final String? itemId;
  final String code, name, uom;
  double qty, rate, vat;
  String note;
}

const _itemTypes = ['Inventory Item', 'Non-Inventory Item', 'Asset', 'Service'];

/// Direct Receive (the ERP's DirectReceiveView): goods that came without an order. An order is
/// made for them, approved at once, and received in the same step.
class DirectReceiveScreen extends StatefulWidget {
  const DirectReceiveScreen({super.key, required this.api, required this.scope});
  final GoodsReceiptApi api;
  final SalesScope scope;

  static Future<ReceiveResult?> open(BuildContext context, {required GoodsReceiptApi api, required SalesScope scope}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => DirectReceiveScreen(api: api, scope: scope)));

  @override
  State<DirectReceiveScreen> createState() => _DirectReceiveScreenState();
}

class _DirectReceiveScreenState extends State<DirectReceiveScreen> {
  PoOptions? _o;
  List<({String id, String number, String customer, String officeId, List<({String? itemId, String code, String name, String uom, double qty, double rate, double vat})> lines})>? _salesOrders;
  String? _error;
  var _busy = false;

  var _fromReq = false, _fromSo = false, _includesVat = true, _amountDriven = false, _vatAmount = false, _bySupplier = false, _all = false;
  String? _requisitionId, _salesOrderId, _officeId, _warehouseId, _supplierId, _cat1, _cat2, _cat3;
  var _itemType = 'Inventory Item';
  late DateTime _date = widget.api.today;
  DateTime? _challanDate;
  Set<String>? _supplierItems;
  PoItem? _item;
  final _lines = <_Line>[];
  final _c = {
    for (final k in ['challan', 'remarks', 'payDays', 'ship', 'shipment', 'invoice', 'vatChallan', 'delivery', 'qty', 'rate', 'amount', 'vat', 'brand', 'spec', 'desc', 'labour', 'deliveryCharge', 'other'])
      k: TextEditingController(),
  };

  @override
  void initState() {
    super.initState();
    _c['payDays']!.text = '0';
    _c['qty']!.text = '1';
    _load();
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final o = await widget.api.orders.options(widget.scope);
      if (!mounted) return;
      setState(() {
        _o = o;
        _officeId = o.defaultOfficeId;
        _warehouseId = o.warehouseOf(_officeId);
      });
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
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

  double get _charges => _r2(_num(_c['labour']!) + _num(_c['deliveryCharge']!) + _num(_c['other']!));
  ({double qty, double vat, double net}) get _totals {
    var qty = 0.0, vat = 0.0, total = 0.0;
    for (final l in _lines) {
      final p = priceLine(l.qty, l.rate, 0, l.vat);
      qty += l.qty;
      vat += p.tax;
      total += p.total;
    }
    return (qty: _r2(qty), vat: _r2(vat), net: _r2(total + _charges));
  }

  // VAT % of the line being added; with "Amount Wise VAT" the VAT field is a taka amount.
  double get _vatPercent {
    final v = _num(_c['vat']!);
    if (!_vatAmount) return v;
    final qty = _num(_c['qty']!), rate = _num(_c['rate']!);
    final base = _includesVat ? qty * rate - v : qty * rate;
    return base > 0 ? _r2(v / base * 100) : 0;
  }

  ({double baseRate, double vatPercent, double vat, double total}) get _live =>
      vatLine(qty: _num(_c['qty']!), rate: _num(_c['rate']!), amount: _num(_c['amount']!), vatPercent: _vatPercent, includesVat: _includesVat, amountDriven: _amountDriven);

  Future<void> _pickRequisition() async {
    final o = _o!;
    final id = await _pickFrom<String>('Approved Requisition', [for (final r in o.requisitions) (r.id, r.number, '${r.lines.length} item(s)')]);
    if (id == null) return;
    final r = o.requisitions.firstWhere((r) => r.id == id);
    setState(() {
      _requisitionId = id;
      if (o.offices.any((x) => x.id == r.officeId)) {
        _officeId = r.officeId;
        _warehouseId = r.warehouseId ?? o.warehouseOf(r.officeId);
      }
      _lines
        ..clear()
        ..addAll([for (final l in r.lines) _Line(itemId: l.itemId, code: l.code, name: l.name, uom: l.uom, qty: l.qty, rate: l.rate, note: l.remarks ?? '')]);
    });
    _toast('Loaded ${r.lines.length} item(s) from ${r.number}.');
  }

  Future<void> _pickSalesOrder() async {
    try {
      _salesOrders ??= await widget.api.salesOrders(widget.scope);
    } on SalesException catch (e) {
      return _toast(e.message);
    }
    final orders = _salesOrders!;
    if (orders.isEmpty) return _toast('No sales order to load.');
    final id = await _pickFrom<String>('Sales Order', [for (final s in orders) (s.id, '${s.number} — ${s.customer}', '${s.lines.length} line(s)')]);
    if (id == null) return;
    final s = orders.firstWhere((s) => s.id == id);
    setState(() {
      _salesOrderId = id;
      if (_o!.offices.any((x) => x.id == s.officeId)) {
        _officeId = s.officeId;
        _warehouseId = _o!.warehouseOf(s.officeId);
      }
      _lines
        ..clear()
        ..addAll([
          for (final l in s.lines)
            () {
              final p = vatLine(qty: l.qty, rate: l.rate, amount: 0, vatPercent: l.vat, includesVat: _includesVat, amountDriven: false);
              return _Line(itemId: l.itemId, code: l.code, name: l.name, uom: l.uom, qty: l.qty, rate: p.baseRate, vat: p.vatPercent, note: 'SO ${s.number}');
            }(),
        ]);
    });
    _toast('Loaded ${s.lines.length} item(s) from Sales Order ${s.number}.');
  }

  Future<void> _pickSupplier() async {
    final o = _o!;
    final id = await _pickFrom<String>('Supplier', [for (final s in o.suppliers) (s.id, s.name, [s.code, ?s.phone].where((x) => x.isNotEmpty).join(' · '))]);
    if (id == null) return;
    setState(() {
      _supplierId = id;
      _supplierItems = null;
    });
    if (_bySupplier) await _loadSupplierItems();
  }

  Future<void> _loadSupplierItems() async {
    if (_supplierId == null) return;
    try {
      final ids = await widget.api.orders.supplierItems(_supplierId!);
      if (mounted) setState(() => _supplierItems = ids);
    } on SalesException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _addSupplier() async {
    final officeId = _officeId;
    if (officeId == null) return _toast('Select an office first.');
    final made = await showModalBottomSheet<({String id, String code, String name, String? phone, String? address})>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => PurchaseSupplierSheet(api: widget.api.orders, scope: widget.scope, officeId: officeId),
    );
    if (made == null || !mounted) return;
    final o = _o!;
    setState(() {
      _o = PoOptions(offices: o.offices, warehouses: o.warehouses, suppliers: [...o.suppliers, made], items: o.items, categories: o.categories, projects: o.projects, requisitions: o.requisitions, terms: o.terms);
      _supplierId = made.id;
    });
    _toast('Supplier "${made.name}" created and selected.');
  }

  List<PoItem> get _visibleItems {
    final o = _o!;
    final chosen = _cat3 ?? _cat2 ?? _cat1;
    Set<String>? allowed;
    if (chosen != null) {
      allowed = {chosen};
      for (var grew = true; grew;) {
        grew = false;
        for (final c in o.categories) {
          if (c.parentId != null && allowed.contains(c.parentId) && allowed.add(c.id)) grew = true;
        }
      }
    }
    final bySupplier = _bySupplier ? _supplierItems : null;
    return [for (final i in o.items) if ((allowed == null || (i.categoryId != null && allowed.contains(i.categoryId))) && (bySupplier == null || bySupplier.contains(i.id))) i];
  }

  Future<void> _pickItem() async {
    final items = _visibleItems;
    if (items.isEmpty) return _toast('No items match the current filter.');
    final id = await _pickFrom<String>('Item', [for (final i in items) (i.id, '${i.code} - ${i.name}', '${i.uom} · rate ${_n(i.cost)}')]);
    if (id == null) return;
    final i = items.firstWhere((i) => i.id == id);
    setState(() {
      _item = i;
      if (_num(_c['qty']!) <= 0) _c['qty']!.text = '1';
      _c['rate']!.text = _plain(i.cost);
      _c['vat']!.text = _vatAmount ? '' : _plain(i.vatPercent);
      _c['brand']!.text = i.brand ?? '';
      _c['desc']!.text = i.name;
      final q = _num(_c['qty']!);
      _c['amount']!.text = _plain(_includesVat ? _r2(q * i.cost) : _r2(q * i.cost * (1 + i.vatPercent / 100)));
    });
  }

  void _addItem() {
    FocusScope.of(context).unfocus();
    if (_all) {
      final items = _visibleItems;
      if (items.isEmpty) return _toast('No items match the current category filter.');
      setState(() {
        for (final i in items) {
          final p = vatLine(qty: 1, rate: i.cost, amount: i.cost, vatPercent: i.vatPercent, includesVat: _includesVat, amountDriven: false);
          _lines.add(_Line(itemId: i.id, code: i.code, name: i.name, uom: i.uom, qty: 1, rate: p.baseRate, vat: p.vatPercent, note: (i.brand ?? '').isEmpty ? '' : 'Brand: ${i.brand}'));
        }
        _all = false;
      });
      return _toast('Added ${items.length} filtered item(s).');
    }
    final i = _item;
    if (i == null) return _toast('Select an item first.');
    final qty = _num(_c['qty']!);
    if (!(qty > 0)) return _toast('Enter Quantity greater than 0.');
    final p = _live;
    if (p.baseRate < 0) return _toast('Rate cannot be negative.');
    final desc = _c['desc']!.text.trim();
    setState(() {
      _lines.add(_Line(
        itemId: i.id,
        code: i.code,
        name: i.name,
        uom: i.uom,
        qty: qty,
        rate: p.baseRate,
        vat: p.vatPercent,
        note: [
          if (_c['brand']!.text.trim().isNotEmpty) 'Brand: ${_c['brand']!.text.trim()}',
          if (_c['spec']!.text.trim().isNotEmpty) _c['spec']!.text.trim(),
          if (desc.isNotEmpty && desc != i.name) desc,
        ].join(' | '),
      ));
      _item = null;
      _c['qty']!.text = '1';
      for (final k in ['rate', 'amount', 'vat', 'brand', 'spec', 'desc']) {
        _c[k]!.clear();
      }
    });
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (_busy) return;
    if (_officeId == null) return _toast('Office is required.');
    if (_warehouseId == null) return _toast('Warehouse is required.');
    if (_supplierId == null) return _toast('Select a supplier.');
    if (_lines.isEmpty) return _toast('Add at least one item to receive.');
    if (_fromReq && _requisitionId == null) return _toast('Select the approved requisition.');
    String t(String k) => _c[k]!.text.trim();
    setState(() => _busy = true);
    try {
      final g = await widget.api.directReceive(
        widget.scope,
        PoInput(
          officeId: _officeId!,
          warehouseId: _warehouseId!,
          supplierId: _supplierId!,
          requisitionId: _fromReq ? _requisitionId : null,
          date: _date,
          expected: _date,
          reference: t('challan').isNotEmpty ? t('challan') : t('shipment'),
          paymentDays: int.tryParse(t('payDays')),
          shippingAddress: t('ship'),
          shipping: _charges,
          notes: [t('remarks').isEmpty ? 'Direct receive without a purchase order' : t('remarks')],
          lines: [for (final l in _lines) PoLine(itemId: l.itemId, code: l.code, name: l.name, uom: l.uom, qty: l.qty, rate: l.rate, vatPercent: l.vat, remarks: l.note.isEmpty ? null : l.note)],
        ),
        ReceiveInput(
          date: _date,
          challanNumber: t('challan'),
          challanDate: _challanDate,
          shipmentDocument: t('shipment'),
          gatePass: t('delivery'),
          vatChallan: t('vatChallan'),
          supplierInvoice: t('invoice'),
          remarks: t('remarks'),
          labour: _num(_c['labour']!),
          delivery: _num(_c['deliveryCharge']!),
          other: _num(_c['other']!),
          lines: const [],
        ),
      );
      if (mounted) Navigator.pop<ReceiveResult>(context, (number: g.number, status: g.status, order: g.order));
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast(e.message);
      }
    }
  }

  Widget _drop<T>(String label, T? value, List<(T?, String)> items, ValueChanged<T?>? onChanged, {Key? key, String? hint}) => DropdownButtonFormField<T?>(
        key: key,
        initialValue: items.any((i) => i.$1 == value) ? value : null,
        isExpanded: true,
        decoration: salesFieldDecoration(label),
        hint: hint == null ? null : Text(hint),
        items: [for (final (v, t) in items) DropdownMenuItem<T?>(value: v, child: Text(t, overflow: TextOverflow.ellipsis))],
        onChanged: onChanged,
      );

  Widget _dateField(String label, DateTime? v, ValueChanged<DateTime> set, {DateTime? last}) => SalesTapField(
        label: label,
        value: v == null ? null : orderDate(v),
        placeholder: 'Select date',
        icon: Icons.calendar_month_rounded,
        onTap: () async {
          final p = await showDatePicker(context: context, initialDate: v ?? widget.api.today, firstDate: DateTime(widget.api.today.year - 1), lastDate: last ?? DateTime(widget.api.today.year + 1), helpText: label);
          if (p != null) setState(() => set(p));
        },
      );

  @override
  Widget build(BuildContext context) {
    final o = _o;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Direct Receive'),
              Expanded(
                child: o == null
                    ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                    : ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
                        _info(o),
                        const SizedBox(height: 16),
                        _addCard(o),
                        const SizedBox(height: 16),
                        _itemsCard(),
                        const SizedBox(height: 16),
                        _summary(),
                      ]),
              ),
              _bottomBar(context, _totals.net, 'Receive', _busy, o == null || _busy ? null : _save),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _info(PoOptions o) {
    final warehouses = [for (final w in o.warehouses) if (w.officeId == _officeId) w];
    return _card('Receive Info', [
      _check('Create From Requisition', _fromReq, (v) => setState(() {
            _fromReq = v;
            if (v) _fromSo = false;
            if (!v) _requisitionId = null;
          })),
      if (_fromReq)
        SalesTapField(
          label: 'Approved Requisition',
          value: o.requisitions.where((r) => r.id == _requisitionId).firstOrNull?.number,
          placeholder: o.requisitions.isEmpty ? 'No approved requisition' : 'Select Requisition',
          icon: Icons.keyboard_arrow_down_rounded,
          onTap: o.requisitions.isEmpty ? null : _pickRequisition,
        ),
      _check('Create From Sales Order', _fromSo, (v) => setState(() {
            _fromSo = v;
            if (v) _fromReq = false;
            if (!v) _salesOrderId = null;
          })),
      if (_fromSo)
        SalesTapField(label: 'Sales Order', value: _salesOrders?.where((s) => s.id == _salesOrderId).firstOrNull?.number, placeholder: 'Select Sales Order', icon: Icons.keyboard_arrow_down_rounded, onTap: _pickSalesOrder),
      _check('Price Including VAT', _includesVat, (v) => setState(() => _includesVat = v)),
      _check('Amount Driven', _amountDriven, (v) => setState(() => _amountDriven = v)),
      _dateField('Receive Date', _date, (v) => _date = v, last: widget.api.today),
      _drop<String>('Office', _officeId, [for (final x in o.offices) (x.id, x.name)], (v) => setState(() {
            _officeId = v;
            _warehouseId = o.warehouseOf(v);
          }), hint: 'Select Office'),
      _drop<String>('Warehouse', _warehouseId, [for (final w in warehouses) (w.id, w.name)], (v) => setState(() => _warehouseId = v), key: ValueKey('wh-$_officeId'), hint: warehouses.isEmpty ? 'No warehouse for this office' : 'Select Warehouse'),
      _drop<String>('Item Type', _itemType, [for (final t in _itemTypes) (t, t)], (v) => setState(() => _itemType = v ?? 'Inventory Item')),
      Center(child: TextButton.icon(onPressed: widget.scope.may('create') ? _addSupplier : null, icon: const Icon(Icons.add_rounded), label: const Text('Add New Supplier'))),
      SalesTapField(label: 'Supplier', value: o.suppliers.where((s) => s.id == _supplierId).firstOrNull?.name, placeholder: 'Select Supplier', icon: Icons.keyboard_arrow_down_rounded, onTap: _pickSupplier, required: true),
      _field(_c['challan']!, 'Challan No'),
      _field(_c['remarks']!, 'Remarks', max: 500),
      _field(_c['payDays']!, 'Payment Days after Receive', max: 4, number: true),
      _field(_c['ship']!, 'Shipping Address'),
      _field(_c['shipment']!, 'Shipment Document Number'),
      _field(_c['invoice']!, 'Sales Invoice Number'),
      _field(_c['vatChallan']!, 'VAT Challan Number'),
      _dateField('Challan Date', _challanDate, (v) => _challanDate = v),
      _field(_c['delivery']!, 'Delivery Number'),
    ]);
  }

  Widget _addCard(PoOptions o) {
    List<(String?, String)> cats(int level, String? parent) => [(null, 'All'), for (final c in o.categories) if (c.level == level && (level == 1 || c.parentId == parent)) (c.id, c.name)];
    final i = _item;
    final live = _live;
    void refresh() => setState(() {});
    return _card('Add Item', [
      _drop<String>('Category', _cat1, cats(1, null), (v) => setState(() {
            _cat1 = v;
            _cat2 = null;
            _cat3 = null;
          })),
      _drop<String>('Sub Category', _cat2, cats(2, _cat1), _cat1 == null ? null : (v) => setState(() {
            _cat2 = v;
            _cat3 = null;
          }), key: ValueKey('c2-$_cat1')),
      _drop<String>('Minor Category', _cat3, cats(3, _cat2), _cat2 == null ? null : (v) => setState(() => _cat3 = v), key: ValueKey('c3-$_cat2')),
      _check('Item Filter By Supplier', _bySupplier, (v) {
        if (v && _supplierId == null) return _toast('Select a supplier first.');
        setState(() => _bySupplier = v);
        if (v && _supplierItems == null) _loadSupplierItems();
      }),
      SalesTapField(label: 'Item', value: i == null ? null : '${i.code} - ${i.name}', placeholder: 'Select / Search Item', icon: Icons.keyboard_arrow_down_rounded, onTap: _pickItem),
      _field(_c['qty']!, 'Quantity', max: 12, number: true, changed: refresh),
      _field(_c['rate']!, 'Rate', max: 14, number: true, changed: refresh, enabled: !_amountDriven),
      _field(_c['amount']!, 'Total Amount', max: 14, number: true, changed: refresh, enabled: _amountDriven),
      _field(_c['vat']!, _vatAmount ? 'VAT Amount' : 'VAT %', max: 12, number: true, changed: refresh),
      _check('Amount Wise VAT', _vatAmount, (v) => setState(() {
            _vatAmount = v;
            _c['vat']!.clear();
          })),
      if (i != null) Text('Base rate ${_n(live.baseRate)} · VAT ${_n(live.vat)} · Line total ${_n(live.total)}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
      _field(_c['brand']!, 'Brand', max: 60),
      _field(_c['spec']!, 'Specification', max: 200),
      _field(_c['desc']!, 'Description', max: 200),
      _check('All', _all, (v) => setState(() => _all = v)),
      Material(
        color: Colors.white.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: _addItem,
          child: const SizedBox(height: 56, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(Icons.add_rounded, color: AppColors.ink), SizedBox(width: 10), Text('Add Item', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w500, color: AppColors.ink))])),
        ),
      ),
    ]);
  }

  Widget _itemsCard() => _card('Items (${_lines.length})', [
        if (_lines.isEmpty)
          const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No items yet', text: 'Pick an item above and add it to build the receive.')
        else
          for (final (i, l) in _lines.indexed)
            Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(16)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                    Text('${l.code} · ${_n(l.qty)} ${l.uom} × ${_n(l.rate)}${l.vat > 0 ? ' · VAT ${_plain(l.vat)}%' : ''}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                    if (l.note.isNotEmpty) Text(l.note, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                    const SizedBox(height: 6),
                    Row(children: [
                      PurchaseStep(icon: Icons.remove_rounded, onTap: l.qty > 1 ? () => setState(() => l.qty -= 1) : null),
                      Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Text(_n(l.qty), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
                      PurchaseStep(icon: Icons.add_rounded, onTap: () => setState(() => l.qty += 1)),
                      const SizedBox(width: 8),
                      TextButton(onPressed: () => _editRate(l), child: Text(l.rate == 0 ? 'Set rate' : 'Rate ${_n(l.rate)}')),
                    ]),
                  ]),
                ),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(_n(priceLine(l.qty, l.rate, 0, l.vat).total), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                  IconButton(tooltip: 'Remove', onPressed: () => setState(() => _lines.removeAt(i)), icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger)),
                ]),
              ]),
            ),
      ]);

  Future<void> _editRate(_Line l) async {
    final c = TextEditingController(text: l.rate == 0 ? '' : _plain(l.rate));
    final v = await showDialog<double>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(l.name),
        content: TextField(controller: c, autofocus: true, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: salesFieldDecoration('Rate (without VAT)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, double.tryParse(c.text.trim()) ?? -1), child: const Text('Set')),
        ],
      ),
    );
    c.dispose();
    if (v != null && v >= 0 && mounted) setState(() => l.rate = _r2(v));
  }

  Widget _summary() {
    final t = _totals;
    Widget row(String label, String value, {bool bold = false}) => Row(children: [
          Expanded(child: Text(label, style: TextStyle(fontSize: 15, color: bold ? AppColors.ink : AppColors.inkSoft, fontWeight: bold ? FontWeight.w700 : FontWeight.w400))),
          Text(value, style: TextStyle(fontSize: bold ? 17 : 15, fontWeight: bold ? FontWeight.w700 : FontWeight.w600, color: AppColors.ink)),
        ]);
    void refresh() => setState(() {});
    return _card('Summary', [
      _field(_c['labour']!, 'Labour Charge', max: 14, number: true, changed: refresh),
      _field(_c['deliveryCharge']!, 'Delivery Charge', max: 14, number: true, changed: refresh),
      _field(_c['other']!, 'Other Charges', max: 14, number: true, changed: refresh),
      row('Total Quantity', _n(t.qty)),
      row('Total VAT', _n(t.vat)),
      row('Net Amount', _n(t.net), bold: true),
    ]);
  }
}

/// Edit Receipt: the receipt's date, documents and the quantities on each order line. The old
/// quantities come out and the new ones go in; the receipt keeps its number.
class EditReceiptScreen extends StatefulWidget {
  const EditReceiptScreen({super.key, required this.api, required this.scope, required this.receipt});
  final GoodsReceiptApi api;
  final SalesScope scope;
  final GoodsReceipt receipt;

  static Future<bool?> open(BuildContext context, {required GoodsReceiptApi api, required SalesScope scope, required GoodsReceipt receipt}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => EditReceiptScreen(api: api, scope: scope, receipt: receipt)));

  @override
  State<EditReceiptScreen> createState() => _EditReceiptScreenState();
}

class _EditReceiptScreenState extends State<EditReceiptScreen> {
  List<EditReceiptLine>? _lines;
  String? _error;
  var _busy = false;
  late DateTime _date = widget.receipt.date;
  late final DateTime? _challanDate = widget.receipt.challanDate;
  final _c = {for (final k in ['challan', 'gate', 'vat', 'invoice', 'remarks', 'labour', 'deliveryCharge', 'other']) k: TextEditingController()};
  final _received = <TextEditingController>[], _rejected = <TextEditingController>[];

  @override
  void initState() {
    super.initState();
    final g = widget.receipt;
    String money(double v) => v > 0 ? _plain(v) : '';
    _c['challan']!.text = g.challanNumber ?? '';
    _c['gate']!.text = g.gatePass ?? '';
    _c['vat']!.text = g.vatChallan ?? '';
    _c['invoice']!.text = g.supplierInvoice ?? '';
    _c['remarks']!.text = g.note;
    _c['labour']!.text = money(g.charges.labour);
    _c['deliveryCharge']!.text = money(g.charges.delivery);
    _c['other']!.text = money(g.charges.other);
    _load();
  }

  double get _charges => _r2(_num(_c['labour']!) + _num(_c['deliveryCharge']!) + _num(_c['other']!));

  @override
  void dispose() {
    for (final c in [..._c.values, ..._received, ..._rejected]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final d = await widget.api.editData(widget.scope, widget.receipt);
      if (!mounted) return;
      setState(() {
        _lines = [for (final l in d.lines) if (l.due > 0 || l.received > 0) l];
        for (final l in _lines!) {
          _received.add(TextEditingController(text: l.received > 0 ? _plain(l.received) : ''));
          _rejected.add(TextEditingController(text: l.rejected > 0 ? _plain(l.rejected) : ''));
        }
      });
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  double get _net {
    final lines = _lines;
    if (lines == null) return 0;
    var total = 0.0;
    for (final (i, l) in lines.indexed) {
      total += _r2((_num(_received[i]) - _num(_rejected[i])).clamp(0, double.infinity) * l.rate);
    }
    return _r2(total + _charges);
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    final lines = <ReceiveLine>[];
    for (final (i, l) in _lines!.indexed) {
      final rec = _num(_received[i]), rej = _num(_rejected[i]);
      if (rec <= 0) continue;
      if (rej > rec) return _toast('${l.line.name}: Rejected is more than received.');
      if (rec - rej > l.due + 1e-9) return _toast('${l.line.name}: Only ${_n(l.due)} can be received on this receipt.');
      lines.add(ReceiveLine(orderLineId: l.line.id!, received: rec, rejected: rej));
    }
    if (lines.isEmpty) return _toast('Enter a received quantity for at least one item. To cancel the receipt, use Reverse.');
    setState(() => _busy = true);
    try {
      await widget.api.edit(widget.scope, widget.receipt.id, ReceiveInput(
        date: _date,
        challanNumber: _c['challan']!.text,
        challanDate: _challanDate,
        shipmentDocument: widget.receipt.shipmentDocument ?? '',
        gatePass: _c['gate']!.text,
        vatChallan: _c['vat']!.text,
        supplierInvoice: _c['invoice']!.text,
        remarks: _c['remarks']!.text,
        labour: _num(_c['labour']!),
        delivery: _num(_c['deliveryCharge']!),
        other: _num(_c['other']!),
        lines: lines,
      ));
      if (mounted) Navigator.pop(context, true);
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast(e.message);
      }
    }
  }

  Future<void> _pickDate(DateTime? v, String help, ValueChanged<DateTime> set, {DateTime? first, DateTime? last}) async {
    final p = await showDatePicker(context: context, initialDate: v ?? widget.api.today, firstDate: first ?? DateTime(2020), lastDate: last ?? DateTime(widget.api.today.year + 1), helpText: help);
    if (p != null) setState(() => set(p));
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.receipt;
    final lines = _lines;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Edit Receive'),
              Expanded(
                child: lines == null
                    ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                    : ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
                        _card('Purchase Receive', [
                          Text(
                            '${g.number}\n${g.direct ? 'Direct Receive (${g.orderNumber})' : g.orderNumber}\n${g.supplier}\n${[g.office, ?g.warehouse].join(' · ')}',
                            style: const TextStyle(fontSize: 14.5, height: 1.4, color: AppColors.inkSoft),
                          ),
                        ]),
                        const SizedBox(height: 16),
                        _card('Receive Info', [
                          SalesTapField(label: 'Receive Date', value: orderDate(_date), icon: Icons.calendar_month_rounded, onTap: () => _pickDate(_date, 'Receive Date', (v) => _date = v, first: g.orderDate, last: widget.api.today)),
                          _field(_c['challan']!, 'Challan No'),
                          _field(_c['vat']!, 'VAT Challan No'),
                          _field(_c['invoice']!, 'Supplier Invoice No'),
                          _field(_c['gate']!, 'Delivery No'),
                          _field(_c['remarks']!, 'Remarks', max: 600),
                        ]),
                        const SizedBox(height: 16),
                        _card('Items (${lines.length})', [
                          if (lines.isEmpty) const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No items', text: 'Nothing is left to receive on this order.'),
                          for (final (i, l) in lines.indexed)
                            Container(
                              padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(16)),
                              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                                Text('${i + 1}  ${l.line.name}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink)),
                                Text('${l.line.code} · ${l.line.uom}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
                                Text('Ordered ${_n(l.line.qty)} · can take ${_n(l.due)} · rate ${_n(l.rate)}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                                const SizedBox(height: 8),
                                Row(children: [
                                  Expanded(child: _field(_received[i], 'Quantity', max: 12, number: true, changed: () => setState(() {}))),
                                  const SizedBox(width: 10),
                                  Expanded(child: _field(_rejected[i], 'Loss', max: 12, number: true, changed: () => setState(() {}))),
                                ]),
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Text(
                                    'Net ${_n(_r2((_num(_received[i]) - _num(_rejected[i])).clamp(0, double.infinity) * l.rate))}',
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.ink),
                                  ),
                                ),
                              ]),
                            ),
                        ]),
                        const SizedBox(height: 16),
                        _card('Summary', [
                          _field(_c['labour']!, 'Labour Charge', max: 14, number: true, changed: () => setState(() {})),
                          _field(_c['deliveryCharge']!, 'Delivery Charge', max: 14, number: true, changed: () => setState(() {})),
                          _field(_c['other']!, 'Other Charge', max: 14, number: true, changed: () => setState(() {})),
                          Row(children: [
                            const Expanded(child: Text('Net Amount', style: TextStyle(fontSize: 15, color: AppColors.inkSoft))),
                            Text(_n(_net), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink)),
                          ]),
                          const Text('Stock, the order, the supplier balance and the journal voucher follow the new quantities.', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                        ]),
                      ]),
              ),
              _bottomBar(context, _net, 'Update', _busy, lines == null || _busy ? null : _save),
            ]),
          ),
        ),
      ),
    );
  }
}
