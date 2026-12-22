import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart';
import '../widgets/animated_logo.dart';
import 'po_api.dart';

String _n(double v) => taka(v).replaceFirst('৳ ', '');
String _plain(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);
double _num(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;
double _r2(double v) => (v * 100).roundToDouble() / 100;

const _urgencies = ['Low', 'Medium', 'High', 'Critical'];
const _inventoryTypes = ['Inventory Item', 'Non-Inventory Item', 'Asset', 'Service'];
const _sources = ['None', 'Requisition', 'Project / Cost Center'];

class _Line {
  _Line({this.itemId, required this.code, required this.name, required this.uom, required this.qty, required this.rate, this.vat = 0, this.note = ''});
  final String? itemId;
  final String code, name, uom;
  double qty, rate, vat;
  String note;
}

/// Create Purchase Order (and Edit), as the ERP's CreatePurchaseOrderView: order info, source
/// (requisition or project), Add Item with the category cascade and VAT options, the items and
/// the summary with discount and charges, then Save or Save & New. Pops the saved number.
class PurchaseOrderFormScreen extends StatefulWidget {
  const PurchaseOrderFormScreen({super.key, required this.api, required this.scope, this.edit});
  final PurchaseOrderApi api;
  final SalesScope scope;
  final PurchaseOrderRow? edit;

  static Future<String?> open(BuildContext context, {required PurchaseOrderApi api, required SalesScope scope, PurchaseOrderRow? edit}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => PurchaseOrderFormScreen(api: api, scope: scope, edit: edit)));

  @override
  State<PurchaseOrderFormScreen> createState() => _PurchaseOrderFormScreenState();
}

class _PurchaseOrderFormScreenState extends State<PurchaseOrderFormScreen> {
  PoOptions? _o;
  String? _error, _busy;

  late DateTime _date = widget.api.today, _expected = widget.api.today.add(const Duration(days: 7));
  DateTime? _challanDate, _refDate;
  String? _officeId, _warehouseId, _supplierId, _requisitionId, _project;
  var _inventoryType = 'Inventory Item', _urgency = 'Medium', _source = 'None';
  var _includesVat = false, _amountWise = false, _bySupplier = false, _all = false;
  Set<String>? _supplierItems;
  final _terms = <String>[];
  final _lines = <_Line>[];

  final _c = {
    for (final k in ['ship', 'payDays', 'shipDoc', 'salesInv', 'vatChallan', 'delivery', 'remarks', 'ref', 'disc', 'discTk', 'labour', 'deliveryCharge', 'other', 'advance', 'vds', 'qty', 'rate', 'amount', 'vat', 'brand', 'spec', 'desc'])
      k: TextEditingController(),
  };

  // Add Item
  String? _cat1, _cat2, _cat3;
  PoItem? _item;

  @override
  void initState() {
    super.initState();
    _c['payDays']!.text = '30';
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
      final o = await widget.api.options(widget.scope);
      final maySupplier = await widget.api.mayAddSupplier();
      if (!mounted) return;
      setState(() {
        _o = o;
        _maySupplier = maySupplier;
        final e = widget.edit;
        if (e == null) {
          _officeId = o.defaultOfficeId;
          _warehouseId = o.warehouseOf(_officeId);
          if (o.terms.isNotEmpty) _terms.add(o.terms.first);
          return;
        }
        _date = e.date;
        _expected = e.expected ?? e.date;
        _officeId = e.officeId;
        _warehouseId = e.warehouseId;
        _supplierId = e.supplierId;
        _requisitionId = e.requisitionId;
        _project = e.project;
        _source = e.requisitionId != null ? 'Requisition' : (e.project != null ? 'Project / Cost Center' : 'None');
        _c['ref']!.text = e.reference ?? '';
        _c['payDays']!.text = RegExp(r'Net (\d+) Days').firstMatch(e.paymentTerms ?? '')?.group(1) ?? '0';
        final officeAddress = o.offices.where((x) => x.id == e.officeId).firstOrNull?.address;
        if (e.deliveryTerms != null && e.deliveryTerms != officeAddress && e.deliveryTerms != 'FOB Warehouse') _c['ship']!.text = e.deliveryTerms!;
        _c['remarks']!.text = e.notes ?? '';
        if (e.shipping > 0) _c['other']!.text = _plain(e.shipping);
        if (e.discount > 0 && e.subtotal > 0) {
          _c['disc']!.text = _plain(_r2(e.discount / e.subtotal * 100));
          _c['discTk']!.text = _plain(e.discount);
        }
        _lines.addAll([for (final l in e.lines) _Line(itemId: l.itemId, code: l.code, name: l.name, uom: l.uom, qty: l.qty, rate: l.rate, vat: l.vatPercent, note: l.remarks ?? '')]);
      });
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  // ── Totals (priced as the ERP stores them) ─────────────────────────────────

  double get _discPct => _num(_c['disc']!).clamp(0, 100).toDouble();
  double get _charges => _r2(_num(_c['labour']!) + _num(_c['deliveryCharge']!) + _num(_c['other']!));
  ({double qty, double gross, double discount, double vat, double net}) get _totals {
    var qty = 0.0, gross = 0.0, discount = 0.0, vat = 0.0, total = 0.0;
    for (final l in _lines) {
      final p = priceLine(l.qty, l.rate, _discPct, l.vat);
      qty += l.qty;
      gross += p.gross;
      discount += p.discount;
      vat += p.tax;
      total += p.total;
    }
    return (qty: _r2(qty), gross: _r2(gross), discount: _r2(discount), vat: _r2(vat), net: _r2(total + _charges));
  }

  // ── Pickers ────────────────────────────────────────────────────────────────

  Future<DateTime?> _pickDay(DateTime? v, String help) => showDatePicker(context: context, initialDate: v ?? widget.api.today, firstDate: DateTime(widget.api.today.year - 1), lastDate: DateTime(widget.api.today.year + 2), helpText: help);

  Future<T?> _pickFrom<T>(String title, List<(T, String, String?)> options) => showModalBottomSheet<T>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        builder: (_) => PurchasePickSheet<T>(title: title, options: options),
      );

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
    final s = _supplierId;
    if (s == null) return;
    try {
      final ids = await widget.api.supplierItems(s);
      if (mounted) setState(() => _supplierItems = ids);
    } on SalesException catch (e) {
      _toast(e.message);
    }
  }

  var _maySupplier = false;

  Future<void> _addSupplier() async {
    final officeId = _officeId;
    if (officeId == null) return _toast('Select an office first.');
    final made = await showModalBottomSheet<({String id, String code, String name, String? phone, String? address})>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => PurchaseSupplierSheet(api: widget.api, scope: widget.scope, officeId: officeId),
    );
    if (made == null || !mounted) return;
    setState(() {
      _o = PoOptions(
        offices: _o!.offices,
        warehouses: _o!.warehouses,
        suppliers: [..._o!.suppliers, made]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
        items: _o!.items,
        categories: _o!.categories,
        projects: _o!.projects,
        requisitions: _o!.requisitions,
        terms: _o!.terms,
      );
      _supplierId = made.id;
      _supplierItems = null;
    });
    _toast('Supplier "${made.name}" created and selected.');
  }

  Future<void> _pickRequisition() async {
    final o = _o!;
    final id = await _pickFrom<String>('Approved Requisition', [
      for (final r in o.requisitions) (r.id, r.number, '${o.offices.where((x) => x.id == r.officeId).firstOrNull?.name ?? ''} · ${r.lines.length} item(s)'),
    ]);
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

  Future<void> _pickTerms() async {
    final o = _o!;
    if (o.terms.isEmpty) return _toast('No purchase terms and conditions are set up in the ERP.');
    final picked = await showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _TermsSheet(terms: o.terms, initial: _terms),
    );
    if (picked != null && mounted) {
      setState(() => _terms
        ..clear()
        ..addAll(picked));
    }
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
    return [
      for (final i in o.items)
        if ((allowed == null || (i.categoryId != null && allowed.contains(i.categoryId))) && (bySupplier == null || bySupplier.contains(i.id))) i,
    ];
  }

  Future<void> _pickItem() async {
    final items = _visibleItems;
    if (items.isEmpty) return _toast(_bySupplier ? 'This supplier has no items ordered before. Untick Item Filter By Supplier.' : 'No items match the current category filter.');
    final id = await _pickFrom<String>('Item', [for (final i in items) (i.id, '${i.code} - ${i.name}', [i.uom, 'rate ${_n(i.cost)}', if (i.vatPercent > 0) 'VAT ${_plain(i.vatPercent)}%', ?i.brand].join(' · '))]);
    if (id == null) return;
    final i = items.firstWhere((i) => i.id == id);
    setState(() {
      _item = i;
      if (_num(_c['qty']!) <= 0) _c['qty']!.text = '1';
      _c['rate']!.text = _plain(i.cost);
      _c['vat']!.text = _plain(i.vatPercent);
      _c['brand']!.text = i.brand ?? '';
      _c['desc']!.text = i.name;
      final q = _num(_c['qty']!);
      _c['amount']!.text = _plain(_includesVat ? _r2(q * i.cost) : _r2(q * i.cost * (1 + i.vatPercent / 100)));
    });
  }

  ({double baseRate, double vatPercent, double vat, double total}) get _live => vatLine(
        qty: _num(_c['qty']!),
        rate: _num(_c['rate']!),
        amount: _num(_c['amount']!),
        vatPercent: _num(_c['vat']!),
        includesVat: _includesVat,
        amountDriven: _amountWise,
      );

  void _addItem() {
    FocusScope.of(context).unfocus();
    if (_all) {
      final items = _visibleItems;
      if (items.isEmpty) return _toast('No items match the current category filter.');
      setState(() {
        for (final i in items) {
          final p = vatLine(qty: 1, rate: i.cost, amount: i.cost, vatPercent: i.vatPercent, includesVat: _includesVat, amountDriven: false);
          _lines.add(_Line(itemId: i.id, code: i.code, name: i.name, uom: i.uom, qty: 1, rate: p.baseRate, vat: p.vatPercent, note: [if ((i.brand ?? '').isNotEmpty) 'Brand: ${i.brand}', if (_c['spec']!.text.trim().isNotEmpty) _c['spec']!.text.trim()].join(' | ')));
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

  // ── Save ───────────────────────────────────────────────────────────────────

  PoInput _input() {
    String t(String k) => _c[k]!.text.trim();
    final days = int.tryParse(t('payDays'));
    final discTk = _totals.discount;
    return PoInput(
      officeId: _officeId ?? '',
      warehouseId: _warehouseId ?? '',
      supplierId: _supplierId ?? '',
      requisitionId: _source == 'Requisition' ? _requisitionId : null,
      project: _source == 'Project / Cost Center' ? _project : null,
      date: _date,
      expected: _expected,
      reference: t('ref').isNotEmpty ? t('ref') : t('delivery'),
      paymentDays: days,
      shippingAddress: t('ship'),
      discountPercent: _discPct,
      shipping: _charges,
      notes: [
        t('remarks'),
        if (_urgency != 'Medium') 'Urgency: $_urgency',
        if (t('ship').isNotEmpty) 'Ship To: ${t('ship')}',
        if (t('shipDoc').isNotEmpty) 'Shipment Doc: ${t('shipDoc')}',
        if (t('salesInv').isNotEmpty) 'Sales Inv: ${t('salesInv')}',
        if (t('vatChallan').isNotEmpty) 'VAT Challan: ${t('vatChallan')}${_challanDate == null ? '' : ' (${orderDate(_challanDate!)})'}',
        if (t('delivery').isNotEmpty) 'Delivery No: ${t('delivery')}',
        if (discTk > 0) 'Discount: ${_plain(discTk)} BDT',
        if (_num(_c['advance']!) > 0) 'Advance: ${_plain(_num(_c['advance']!))} BDT',
        if (_num(_c['vds']!) > 0) 'VDS: ${_plain(_num(_c['vds']!))} BDT',
        if (_terms.isNotEmpty) 'Terms: ${_terms.join('; ')}',
      ],
      lines: [for (final l in _lines) PoLine(itemId: l.itemId, code: l.code, name: l.name, uom: l.uom, qty: l.qty, rate: l.rate, vatPercent: l.vat, remarks: l.note.isEmpty ? null : l.note)],
    );
  }

  Future<void> _save(bool andNew) async {
    FocusScope.of(context).unfocus();
    if (_busy != null) return;
    if (_source == 'Requisition' && _requisitionId == null) return _toast('Select the approved requisition.');
    if (_source == 'Project / Cost Center' && _project == null) return _toast('Select the project / cost center.');
    final input = _input();
    final invalid = PurchaseOrderApi.validate(input);
    if (invalid != null) return _toast(invalid);
    setState(() => _busy = andNew ? 'new' : 'save');
    try {
      if (widget.edit != null) {
        await widget.api.update(widget.scope, widget.edit!.id, input);
        if (mounted) Navigator.of(context).pop(widget.edit!.number);
        return;
      }
      final saved = await widget.api.create(widget.scope, input);
      if (!mounted) return;
      if (andNew) {
        _toast('Purchase Order ${saved.number} saved. Ready for a new entry.');
        setState(() {
          _busy = null;
          _lines.clear();
          _c['remarks']!.clear();
          _c['ref']!.clear();
          _item = null;
          if (_requisitionId != null) {
            _o = PoOptions(
              offices: _o!.offices,
              warehouses: _o!.warehouses,
              suppliers: _o!.suppliers,
              items: _o!.items,
              categories: _o!.categories,
              projects: _o!.projects,
              requisitions: [for (final r in _o!.requisitions) if (r.id != _requisitionId) r],
              terms: _o!.terms,
            );
            _requisitionId = null;
          }
        });
      } else {
        Navigator.of(context).pop(saved.number);
      }
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = null);
        _toast(e.message);
      }
    }
  }

  // ── UI ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final o = _o;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              QuotationHeader(title: widget.edit != null ? 'Edit ${widget.edit!.number}' : 'Create Purchase Order'),
              Expanded(
                child: o == null
                    ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                    : ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
                        _info(o),
                        const SizedBox(height: 16),
                        _sourceCard(o),
                        const SizedBox(height: 16),
                        _addCard(o),
                        const SizedBox(height: 16),
                        _itemsCard(),
                        const SizedBox(height: 16),
                        _summaryCard(),
                      ]),
              ),
              Container(
                padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + bottom),
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), border: const Border(top: BorderSide(color: Colors.white))),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      const Text('Net Amount', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                      FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(_n(_totals.net), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
                    ]),
                  ),
                  if (widget.edit == null) ...[
                    OutlinedButton(
                      onPressed: o == null || _busy != null ? null : () => _save(true),
                      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52), padding: const EdgeInsets.symmetric(horizontal: 16), backgroundColor: Colors.white, side: const BorderSide(color: Colors.white), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                      child: _busy == 'new' ? const SizedBox(width: 24, height: 24, child: LogoLoader(size: 24, wait: false)) : const Text('Save & New', style: TextStyle(fontSize: 15.5, color: AppColors.inkSoft)),
                    ),
                    const SizedBox(width: 8),
                  ],
                  SizedBox(width: 120, child: SalesPrimaryButton(label: 'Save', busy: _busy == 'save', onPressed: o == null || _busy != null ? null : () => _save(false))),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _card(String title, List<Widget> children, {Widget? trailing}) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24), boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))]),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), gradient: const LinearGradient(colors: [Colors.white, Color(0xFFE4EBFB)], begin: Alignment.topCenter, end: Alignment.bottomCenter)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [Expanded(child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink))), ?trailing]),
            const Divider(height: 18, color: Color(0xFFE6EAF4)),
            for (final c in children) Padding(padding: const EdgeInsets.only(bottom: 12), child: c),
          ]),
        ),
      );

  Widget _drop<T>(String label, T? value, List<(T?, String)> items, ValueChanged<T?>? onChanged, {Key? key, String? hint}) => DropdownButtonFormField<T?>(
        key: key,
        initialValue: items.any((i) => i.$1 == value) ? value : null,
        isExpanded: true,
        decoration: salesFieldDecoration(label),
        hint: hint == null ? null : Text(hint),
        items: [for (final (v, t) in items) DropdownMenuItem<T?>(value: v, child: Text(t, overflow: TextOverflow.ellipsis))],
        onChanged: onChanged,
      );

  Widget _text(String key, String label, {int max = 100, bool number = false, ValueChanged<String>? onChanged, String? suffix}) => TextField(
        controller: _c[key],
        maxLength: max,
        keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : null,
        inputFormatters: number ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))] : null,
        onChanged: onChanged ?? (number ? (_) => setState(() {}) : null),
        decoration: salesFieldDecoration(label).copyWith(counterText: '', suffixText: suffix),
      );

  Widget _dateField(String label, DateTime? v, ValueChanged<DateTime> set) => SalesTapField(
        label: label,
        value: v == null ? null : orderDate(v),
        placeholder: 'Select date',
        icon: Icons.calendar_month_rounded,
        onTap: () async {
          final p = await _pickDay(v, label);
          if (p != null) setState(() => set(p));
        },
      );

  Widget _check(String label, bool value, ValueChanged<bool> set) => InkWell(
        onTap: () => set(!value),
        child: Row(children: [
          Checkbox(value: value, onChanged: (v) => set(v ?? false)),
          Flexible(child: Text(label, style: const TextStyle(fontSize: 15.5, color: AppColors.ink))),
        ]),
      );

  Widget _info(PoOptions o) {
    final warehouses = [for (final w in o.warehouses) if (w.officeId == _officeId) w];
    final supplier = o.suppliers.where((s) => s.id == _supplierId).firstOrNull;
    final weekday = const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][_expected.weekday - 1];
    return _card('Purchase Order Info', [
      _dateField('Order Date', _date, (v) => _date = v),
      _dateField('Expected Receive Date', _expected, (v) => _expected = v),
      _drop<String>('Office', _officeId, [for (final x in o.offices) (x.id, x.name)], (v) => setState(() {
            _officeId = v;
            _warehouseId = o.warehouseOf(v);
          }), hint: 'Select Office'),
      _drop<String>('Warehouse', _warehouseId, [for (final w in warehouses) (w.id, w.name)], (v) => setState(() => _warehouseId = v), key: ValueKey('wh-$_officeId'), hint: warehouses.isEmpty ? 'No warehouse for this office' : 'Select Warehouse'),
      _drop<String>('Inventory Type', _inventoryType, [for (final t in _inventoryTypes) (t, t)], (v) => setState(() => _inventoryType = v ?? 'Inventory Item')),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(onPressed: _maySupplier ? _addSupplier : null, icon: const Icon(Icons.add_rounded), label: const Text('Add New Supplier')),
      ),
      SalesTapField(label: 'Supplier', value: supplier?.name, placeholder: 'Select Supplier', icon: Icons.keyboard_arrow_down_rounded, onTap: _pickSupplier, required: true),
      _text('ship', 'Shipping Address', max: 100),
      _drop<String>('Urgency', _urgency, [for (final u in _urgencies) (u, u)], (v) => setState(() => _urgency = v ?? 'Medium')),
      InputDecorator(
        decoration: salesFieldDecoration('Estimated Time of Arrival').copyWith(fillColor: const Color(0xFFE5E9F2)),
        child: Text('00.00h ($weekday, ${orderDate(_expected)})', style: const TextStyle(fontSize: 15, color: AppColors.inkSoft)),
      ),
      _text('payDays', 'Payment Days After Receive', max: 4, number: true),
      _text('shipDoc', 'Shipment Document Number', max: 60),
      _text('salesInv', 'Sales Invoice Number', max: 60),
      _text('vatChallan', 'VAT Challan Number', max: 60),
      _dateField('Challan Date', _challanDate, (v) => _challanDate = v),
      _text('delivery', 'Delivery Number', max: 60),
      _text('remarks', 'Remarks', max: 300),
      _text('ref', 'Reference No', max: 100),
      _dateField('Reference Date', _refDate, (v) => _refDate = v),
      SalesTapField(label: 'Terms And Conditions (${_terms.length})', value: _terms.isEmpty ? null : _terms.join('; '), placeholder: 'Select terms', icon: Icons.description_outlined, onTap: _pickTerms),
      _check('Price Including VAT', _includesVat, (v) => setState(() => _includesVat = v)),
    ]);
  }

  Widget _sourceCard(PoOptions o) => _card('Create From', [
        _drop<String>('Source', _source, [for (final s in _sources) (s, s)], widget.edit != null && widget.edit!.requisitionId != null ? null : (v) => setState(() {
              _source = v ?? 'None';
              if (_source != 'Requisition') _requisitionId = null;
              if (_source != 'Project / Cost Center') _project = null;
            })),
        if (_source == 'Requisition')
          SalesTapField(
            label: 'Approved Requisition',
            value: _requisitionId == null ? null : (o.requisitions.where((r) => r.id == _requisitionId).firstOrNull?.number ?? widget.edit?.requisition),
            placeholder: o.requisitions.isEmpty ? 'No approved requisition' : 'Select Requisition',
            icon: Icons.keyboard_arrow_down_rounded,
            onTap: widget.edit != null || o.requisitions.isEmpty ? null : _pickRequisition,
          ),
        if (_source == 'Project / Cost Center')
          _drop<String>('Project / Cost Center', _project, [for (final p in o.projects) (p.id, p.label), if (_project != null && !o.projects.any((p) => p.id == _project)) (_project, _project!)], (v) => setState(() => _project = v), hint: 'Select Project / Cost Center'),
      ]);

  Widget _addCard(PoOptions o) {
    List<(String?, String)> cats(int level, String? parent) => [(null, 'All'), for (final c in o.categories) if (c.level == level && (level == 1 || c.parentId == parent)) (c.id, c.name)];
    final i = _item;
    final live = _live;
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
      _text('qty', 'Quantity', max: 12, number: true, suffix: i?.uom),
      _check('Amount Wise VAT', _amountWise, (v) => setState(() => _amountWise = v)),
      if (_amountWise) _text('amount', 'Amount', max: 14, number: true) else _text('rate', 'Rate', max: 14, number: true),
      _text('vat', 'VAT %', max: 6, number: true),
      if (i != null)
        Text(
          'Base rate ${_n(live.baseRate)} · VAT ${_n(live.vat)} · Line total ${_n(live.total)}',
          style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
        ),
      _text('brand', 'Brand', max: 60),
      _text('spec', 'Specification', max: 200),
      _text('desc', 'Description', max: 200),
      _check('All (add every item of the filter)', _all, (v) => setState(() => _all = v)),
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
          const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No items yet', text: 'Pick an item above and press Add Item.')
        else
          for (final (i, l) in _lines.indexed)
            Builder(builder: (_) {
              final p = priceLine(l.qty, l.rate, _discPct, l.vat);
              return Container(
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
                        TextButton(onPressed: () => _editLine(l), child: const Text('Edit')),
                      ]),
                    ]),
                  ),
                  Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(_n(p.total), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                    IconButton(tooltip: 'Remove', onPressed: () => setState(() => _lines.removeAt(i)), icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger)),
                  ]),
                ]),
              );
            }),
      ]);

  Future<void> _editLine(_Line l) async {
    final qty = TextEditingController(text: _plain(l.qty)), rate = TextEditingController(text: _plain(l.rate)), vat = TextEditingController(text: _plain(l.vat)), note = TextEditingController(text: l.note);
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(l.name),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: qty, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: salesFieldDecoration('Quantity')),
            const SizedBox(height: 10),
            TextField(controller: rate, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: salesFieldDecoration('Rate (without VAT)')),
            const SizedBox(height: 10),
            TextField(controller: vat, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: salesFieldDecoration('VAT %')),
            const SizedBox(height: 10),
            TextField(controller: note, maxLength: 500, decoration: salesFieldDecoration('Brand / Specification').copyWith(counterText: '')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Set')),
        ],
      ),
    );
    if (ok == true && mounted) {
      final q = double.tryParse(qty.text.trim()) ?? 0, r = double.tryParse(rate.text.trim()) ?? -1, v = double.tryParse(vat.text.trim()) ?? 0;
      if (q <= 0) {
        _toast('Enter Quantity greater than 0.');
      } else if (r < 0) {
        _toast('Rate cannot be negative.');
      } else {
        setState(() {
          l.qty = q;
          l.rate = _r2(r);
          l.vat = v.clamp(0, 100).toDouble();
          l.note = note.text.trim();
        });
      }
    }
    for (final c in [qty, rate, vat, note]) {
      c.dispose();
    }
  }

  Widget _summaryCard() {
    final t = _totals;
    Widget row(String label, String value, {bool bold = false}) => Row(children: [
          Expanded(child: Text(label, style: TextStyle(fontSize: 15, color: bold ? AppColors.ink : AppColors.inkSoft, fontWeight: bold ? FontWeight.w700 : FontWeight.w400))),
          Text(value, style: TextStyle(fontSize: bold ? 17 : 15, fontWeight: bold ? FontWeight.w700 : FontWeight.w600, color: AppColors.ink)),
        ]);
    return _card('Summary', [
      row('Item Total', _n(t.gross)),
      Row(children: [
        Expanded(
          child: _text('disc', 'Discount %', max: 6, number: true, onChanged: (v) {
            final pct = (double.tryParse(v) ?? 0).clamp(0, 100).toDouble();
            _c['discTk']!.text = pct > 0 ? _plain(_r2(t.gross * pct / 100)) : '';
            setState(() {});
          }),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _text('discTk', 'Discount Amount', max: 14, number: true, onChanged: (v) {
            final tk = double.tryParse(v) ?? 0;
            _c['disc']!.text = t.gross > 0 && tk > 0 ? _plain(_r2(tk / t.gross * 100)) : '';
            setState(() {});
          }),
        ),
      ]),
      _text('labour', 'Labour Charge', max: 14, number: true),
      _text('deliveryCharge', 'Delivery Charge', max: 14, number: true),
      _text('other', 'Other Charge', max: 14, number: true),
      _text('advance', 'Advance Amount', max: 14, number: true),
      _text('vds', 'VDS Amount', max: 14, number: true),
      const Divider(height: 6, color: Color(0xFFE6EAF4)),
      row('Total Quantity', _n(t.qty)),
      row('Discount', _n(t.discount)),
      row('Total VAT', _n(t.vat)),
      row('Others Cost', _n(_charges)),
      row('Net Amount', _n(t.net), bold: true),
    ]);
  }
}

class PurchaseStep extends StatelessWidget {
  const PurchaseStep({super.key, required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: const Color(0xFFE8EDF7),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(borderRadius: BorderRadius.circular(10), onTap: onTap, child: SizedBox(width: 30, height: 30, child: Icon(icon, size: 18, color: onTap == null ? AppColors.inkMuted : AppColors.ink))),
      );
}

class PurchasePickSheet<T> extends StatefulWidget {
  const PurchasePickSheet({super.key, required this.title, required this.options});
  final String title;
  final List<(T, String, String?)> options;

  @override
  State<PurchasePickSheet<T>> createState() => PurchasePickSheetState<T>();
}

class PurchasePickSheetState<T> extends State<PurchasePickSheet<T>> {
  var _term = '';

  @override
  Widget build(BuildContext context) {
    final t = _term.toLowerCase();
    final found = [for (final o in widget.options) if (t.isEmpty || o.$2.toLowerCase().contains(t) || (o.$3 ?? '').toLowerCase().contains(t)) o];
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + MediaQuery.viewInsetsOf(context).bottom),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.7,
          child: Column(children: [
            Text(widget.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(height: 8),
            TextField(autofocus: true, onChanged: (v) => setState(() => _term = v.trim()), decoration: InputDecoration(hintText: 'Search', prefixIcon: const Icon(Icons.search_rounded), border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)))),
            const SizedBox(height: 6),
            Expanded(
              child: found.isEmpty
                  ? const Center(child: Text('Nothing found', style: TextStyle(color: AppColors.inkMuted)))
                  : ListView.separated(
                      itemCount: found.length,
                      separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.line),
                      itemBuilder: (_, i) => ListTile(
                        title: Text(found[i].$2),
                        subtitle: found[i].$3 == null || found[i].$3!.isEmpty ? null : Text(found[i].$3!),
                        onTap: () => Navigator.pop(context, found[i].$1),
                      ),
                    ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _TermsSheet extends StatefulWidget {
  const _TermsSheet({required this.terms, required this.initial});
  final List<String> terms, initial;

  @override
  State<_TermsSheet> createState() => _TermsSheetState();
}

class _TermsSheetState extends State<_TermsSheet> {
  late final _picked = [...widget.initial];

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.6,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Terms And Conditions', textAlign: TextAlign.center, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
              Expanded(
                child: ListView(children: [
                  for (final t in widget.terms)
                    CheckboxListTile(value: _picked.contains(t), onChanged: (v) => setState(() => v == true ? _picked.add(t) : _picked.remove(t)), title: Text(t)),
                ]),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, _picked),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                child: Text('Use ${_picked.length} term${_picked.length == 1 ? '' : 's'}'),
              ),
            ]),
          ),
        ),
      );
}

class PurchaseSupplierSheet extends StatefulWidget {
  const PurchaseSupplierSheet({super.key, required this.api, required this.scope, required this.officeId});
  final PurchaseOrderApi api;
  final SalesScope scope;
  final String officeId;

  @override
  State<PurchaseSupplierSheet> createState() => PurchaseSupplierSheetState();
}

class PurchaseSupplierSheetState extends State<PurchaseSupplierSheet> {
  final _name = TextEditingController(), _phone = TextEditingController(), _contact = TextEditingController(), _address = TextEditingController();
  var _foreign = false, _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _phone, _contact, _address]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Supplier name is required.')));
      return;
    }
    setState(() => _busy = true);
    try {
      final made = await widget.api.addSupplier(widget.scope, officeId: widget.officeId, name: _name.text, phone: _phone.text, contactPerson: _contact.text, address: _address.text, foreign: _foreign);
      if (mounted) Navigator.pop(context, made);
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
          padding: EdgeInsets.fromLTRB(18, 12, 18, 18 + MediaQuery.viewInsetsOf(context).bottom),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Add New Supplier', textAlign: TextAlign.center, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
              const SizedBox(height: 12),
              TextField(controller: _name, maxLength: 150, decoration: salesFieldDecoration('Supplier Name *').copyWith(counterText: '')),
              const SizedBox(height: 10),
              TextField(controller: _phone, maxLength: 30, keyboardType: TextInputType.phone, decoration: salesFieldDecoration('Mobile').copyWith(counterText: '')),
              const SizedBox(height: 10),
              TextField(controller: _contact, maxLength: 150, decoration: salesFieldDecoration('Contact Person').copyWith(counterText: '')),
              const SizedBox(height: 10),
              TextField(controller: _address, maxLength: 500, decoration: salesFieldDecoration('Address').copyWith(counterText: '')),
              const SizedBox(height: 4),
              SegmentedButton<bool>(
                segments: const [ButtonSegment(value: false, label: Text('Local')), ButtonSegment(value: true, label: Text('Foreign'))],
                selected: {_foreign},
                onSelectionChanged: (s) => setState(() => _foreign = s.first),
              ),
              const SizedBox(height: 14),
              SalesPrimaryButton(label: 'Create Supplier', busy: _busy, onPressed: _busy ? null : _save),
            ]),
          ),
        ),
      );
}
