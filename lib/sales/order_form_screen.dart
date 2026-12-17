import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../widgets/animated_logo.dart';
import 'order_api.dart';
import 'order_screen.dart';
import 'quotation_api.dart' show QuotationItem;
import 'quotation_form_screen.dart';
import 'quotation_screen.dart';

/// A line being entered: the item and its figures.
class _Line {
  _Line({required this.item, required this.qty, required this.rate, this.discountPercent = 0, this.vatPercent = 0, this.aitPercent = 0});
  final QuotationItem item;
  double qty, rate, discountPercent, vatPercent, aitPercent;

  OrderLineInput get input => OrderLineInput(itemId: item.id, qty: qty, unitPrice: rate, discountPercent: discountPercent, vatPercent: vatPercent, aitPercent: aitPercent);
}

/// Sales › Create Sales Order in three steps: the customer (with shipping, terms and
/// options), the items at their Sales Config rates, then a review with extra discount,
/// charges and payment method before Place order. Returns the placed order.
class OrderFormScreen extends StatefulWidget {
  const OrderFormScreen({super.key, required this.api, required this.scope});
  final SalesOrderApi api;
  final SalesScope scope;

  static Future<({String id, String number})?> open(BuildContext context, {required SalesOrderApi api, required SalesScope scope}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => OrderFormScreen(api: api, scope: scope)));

  @override
  State<OrderFormScreen> createState() => _OrderFormScreenState();
}

class _OrderFormScreenState extends State<OrderFormScreen> {
  SalesOrderApi get _api => widget.api;
  var _step = 0;
  OrderMasters? _masters;
  String? _error;

  String? _territoryId;
  late String? _officeId = (widget.scope.offices.where((o) => o.name.trim() == 'HO-Sales and Marketing').firstOrNull ?? widget.scope.offices.firstOrNull)?.id;
  OrderCustomer? _customer;
  CustomerCredit? _credit;
  var _creditLoading = false;
  late DateTime _deliveryDate = _api.today.add(const Duration(days: 1));
  var _includesVat = true;
  var _fromQuotation = false;
  ({String id, String number})? _quotation;
  String? _priceListId;

  // Shipping
  String? _shipToId;
  final _shipping = TextEditingController();
  final _contact = TextEditingController();
  final _referredBy = TextEditingController();
  // Terms
  final _termDays = TextEditingController(text: '0');
  final _terms = TextEditingController();
  // Options
  var _orderType = 'SALES';
  String? _salesPersonId;
  final _po = TextEditingController();
  final _invoice = TextEditingController();
  final _project = TextEditingController();
  final _remarks = TextEditingController();

  final _lines = <_Line>[];

  // Review
  PreparedOrder? _preview;
  String? _previewError;
  final _discount = TextEditingController();
  var _discountPercent = false;
  final _delivery = TextEditingController();
  final _unloading = TextEditingController();
  var _paymentMethod = 'CASH';
  var _busy = false;

  List<TextEditingController> get _controllers => [_shipping, _contact, _referredBy, _termDays, _terms, _po, _invoice, _project, _remarks, _discount, _delivery, _unloading];

  @override
  void initState() {
    super.initState();
    _loadMasters();
  }

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadMasters() async {
    setState(() => _error = null);
    try {
      final m = await _api.masters(widget.scope);
      if (!mounted) return;
      setState(() {
        _masters = m;
        _priceListId ??= m.dealerPriceId;
        if (_terms.text.isEmpty) _terms.text = m.terms;
      });
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  static double _n(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;

  List<OrderLineInput> get _inputs => [for (final l in _lines) l.input];

  OrderTotals get _running => orderTotals(_inputs, priceIncludesVat: _includesVat);

  /// The extra discount as an amount: typed, or as a percent of the items total.
  double _extraDiscount(double itemsTotal) => _discountPercent ? round2(itemsTotal * _n(_discount) / 100) : _n(_discount);

  OrderInput _input({double discount = 0, double delivery = 0, double unloading = 0}) => OrderInput(
        officeId: _officeId ?? '',
        customerId: _customer?.id ?? '',
        salesPersonId: _salesPersonId,
        quotationId: _fromQuotation ? _quotation?.id : null,
        priceListId: _priceListId,
        shipToAddressId: _shipToId,
        orderType: _orderType,
        paymentMethod: _paymentMethod,
        orderDate: _api.today,
        expectedDeliveryDate: _deliveryDate,
        priceIncludesVat: _includesVat,
        shippingAddress: _shipping.text,
        contactPerson: _contact.text,
        referredBy: _referredBy.text,
        refCustomerPo: _po.text,
        refInvoice: _invoice.text,
        refProjectOutlet: _project.text,
        paymentTermDays: int.tryParse(_termDays.text.trim()) ?? 0,
        remarks: _remarks.text,
        terms: _terms.text,
        discountAmount: discount,
        deliveryCharge: delivery,
        unloadingCharge: unloading,
        lines: _inputs,
      );

  /// Totals with the review's extra discount and charges (the offer's invoice discount if larger).
  OrderTotals? get _reviewTotals {
    final p = _preview;
    if (p == null) return null;
    final base = orderTotals(p.lines, priceIncludesVat: _includesVat);
    return orderTotals(
      p.lines,
      priceIncludesVat: _includesVat,
      discountAmount: math.max(_extraDiscount(base.itemsTotal), p.invoiceDiscount),
      deliveryCharge: _n(_delivery),
      unloadingCharge: _n(_unloading),
    );
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _next() async {
    FocusScope.of(context).unfocus();
    if (_step == 0) {
      if (_officeId == null) return _toast('Office is required.');
      if (_customer == null) return _toast('Select a customer.');
      if (_fromQuotation && _quotation == null) return _toast('Select the quotation, or untick Order From Quotation.');
      if (int.tryParse(_termDays.text.trim()) == null) return _toast('Payment term days must be a whole number.');
      final head = SalesOrderApi.validate(_input().copyLines(const [OrderLineInput(itemId: '-', qty: 1, unitPrice: 1)]));
      if (head != null) return _toast(head);
      setState(() => _step = 1);
    } else if (_step == 1) {
      if (_lines.isEmpty) return _toast('Add at least one item.');
      setState(() {
        _step = 2;
        _preview = null;
        _previewError = null;
      });
      await _loadPreview();
    } else {
      await _place();
    }
  }

  void _back() {
    if (_step == 0) {
      Navigator.of(context).maybePop();
    } else {
      setState(() => _step -= 1);
    }
  }

  Future<void> _loadPreview() async {
    try {
      final p = await _api.preview(widget.scope, _input());
      if (mounted) setState(() => _preview = p);
    } on SalesException catch (e) {
      if (mounted) setState(() => _previewError = e.message);
    }
  }

  Future<void> _place() async {
    final t = _reviewTotals;
    if (_busy || t == null) return;
    final base = orderTotals(_preview!.lines, priceIncludesVat: _includesVat);
    final discount = _extraDiscount(base.itemsTotal);
    if (discount > base.itemsTotal) return _toast('Extra discount cannot be more than the items total.');
    setState(() => _busy = true);
    try {
      final saved = await _api.create(widget.scope, _input(discount: discount, delivery: _n(_delivery), unloading: _n(_unloading)));
      if (mounted) Navigator.of(context).pop(saved);
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast(e.message);
      }
    }
  }

  Future<bool> _confirmLeave() async {
    if (_customer == null && _lines.isEmpty) return true;
    final leave = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Discard this order?'),
        content: const Text('What you entered is not saved.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep editing')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Discard', style: TextStyle(color: AppColors.danger))),
        ],
      ),
    );
    return leave == true;
  }

  // ── Customer ───────────────────────────────────────────────────────────────

  Future<void> _pickCustomer() async {
    final picked = await showDialog<OrderCustomer>(context: context, builder: (_) => OrderCustomerPicker(load: (search) => _api.customers(widget.scope, search: search, territoryId: _territoryId)));
    if (picked == null || !mounted) return;
    final address = picked.addresses.where((a) => a.isDefault).firstOrNull ?? picked.addresses.firstOrNull;
    setState(() {
      if (_customer?.id != picked.id) {
        _quotation = null;
      }
      _customer = picked;
      _credit = null;
      _salesPersonId = picked.salesPersonId;
      _shipToId = address?.id;
      _shipping.text = address?.address ?? picked.address ?? '';
      _contact.text = [picked.billingContactNo, picked.phone, picked.contactPerson].firstWhere((v) => v != null && v.trim().isNotEmpty, orElse: () => '')!;
      _termDays.text = '${picked.creditDays}';
      _paymentMethod = picked.creditDays > 0 ? 'CREDIT' : 'CASH';
    });
    _loadCredit(picked.id);
    await _rerate();
  }

  Future<void> _loadCredit(String customerId) async {
    setState(() => _creditLoading = true);
    try {
      final c = await _api.credit(widget.scope, customerId);
      if (mounted && _customer?.id == customerId) setState(() => _credit = c);
    } on SalesException {
      // The chips show "-".
    } finally {
      if (mounted) setState(() => _creditLoading = false);
    }
  }

  /// The Sales Config rate, VAT and AIT of every line not from a quotation, for this customer and price type.
  Future<void> _rerate() async {
    final office = _officeId, customer = _customer?.id;
    if (_lines.isEmpty || office == null || customer == null || (_fromQuotation && _quotation != null)) return;
    try {
      final rates = await _api.rates(widget.scope, officeId: office, customerId: customer, priceListId: _priceListId, qtyOf: {for (final l in _lines) l.item.id: 0});
      if (!mounted || _customer?.id != customer) return;
      setState(() {
        for (final l in _lines) {
          final r = rates[l.item.id];
          if (r?.rate != null) {
            l.rate = r!.rate!;
            l.vatPercent = r.vatPercent;
            l.aitPercent = r.aitPercent;
          }
        }
      });
    } on SalesException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _pickDeliveryDate() async {
    final picked = await showDatePicker(context: context, initialDate: _deliveryDate, firstDate: _api.today, lastDate: DateTime(_api.today.year + 2), helpText: 'Exp. Delivery Date');
    if (picked != null) setState(() => _deliveryDate = picked);
  }

  Future<void> _pickQuotation() async {
    final office = _officeId, customer = _customer;
    if (office == null || customer == null) return _toast('Select the customer first.');
    final picked = await showDialog<({String id, String number, String customerId, String customer, double total})>(
      context: context,
      builder: (_) => _QuotationPicker(load: () => _api.openQuotations(widget.scope, officeId: office, customerId: customer.id)),
    );
    if (picked == null || !mounted) return;
    try {
      final q = await _api.quotationLines(picked.id);
      final items = {for (final i in _masters!.items) i.id: i};
      final missing = q.lines.where((l) => !items.containsKey(l.itemId)).length;
      if (!mounted) return;
      setState(() {
        _quotation = (id: picked.id, number: picked.number);
        _includesVat = q.includingVat;
        _lines
          ..clear()
          ..addAll([
            for (final l in q.lines)
              if (items[l.itemId] case final item?) _Line(item: item, qty: l.qty, rate: l.rate, discountPercent: l.discountPercent, vatPercent: l.vatPercent, aitPercent: l.aitPercent),
          ]);
      });
      _toast('${_lines.length} item${_lines.length == 1 ? '' : 's'} taken from ${picked.number}.${missing > 0 ? ' $missing item(s) cannot be sold any more and were left out.' : ''}');
    } on SalesException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _openSheet(String which) async {
    final m = _masters;
    if (m == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) {
          void set(VoidCallback fn) {
            setState(fn);
            setSheet(() {});
          }

          final c = _customer;
          final fields = switch (which) {
            'Shipping' => [
                if (c != null && c.addresses.isNotEmpty) ...[
                  DropdownButtonFormField<String?>(
                    initialValue: _shipToId,
                    isExpanded: true,
                    decoration: salesFieldDecoration('Ship-to Address'),
                    items: [
                      const DropdownMenuItem<String?>(value: null, child: Text('Other (type below)')),
                      for (final a in c.addresses) DropdownMenuItem<String?>(value: a.id, child: Text('${a.label}: ${a.address}', overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (v) => set(() {
                      _shipToId = v;
                      final a = c.addresses.where((a) => a.id == v).firstOrNull;
                      if (a != null) _shipping.text = a.address;
                    }),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(controller: _shipping, enabled: _shipToId == null, maxLength: 500, minLines: 1, maxLines: 3, decoration: salesFieldDecoration('Ship To').copyWith(counterText: '')),
                const SizedBox(height: 12),
                TextField(controller: _contact, maxLength: 150, decoration: salesFieldDecoration('Contact To').copyWith(counterText: '')),
                const SizedBox(height: 12),
                TextField(controller: _referredBy, maxLength: 150, decoration: salesFieldDecoration('Referred By').copyWith(counterText: '')),
              ],
            'Terms' => [
                TextField(
                  controller: _termDays,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
                  decoration: salesFieldDecoration('Payment Term (days)'),
                ),
                const SizedBox(height: 12),
                TextField(controller: _terms, maxLength: 4000, minLines: 4, maxLines: 10, decoration: salesFieldDecoration('Terms & Conditions').copyWith(alignLabelWithHint: true)),
              ],
            _ => [
                DropdownButtonFormField<String>(
                  initialValue: _orderType,
                  isExpanded: true,
                  decoration: salesFieldDecoration('Order Type', required: true),
                  items: [for (final t in SalesOrderApi.orderTypes) DropdownMenuItem(value: t, child: Text(SalesOrderApi.orderTypeLabels[t]!))],
                  onChanged: (v) => set(() => _orderType = v ?? 'SALES'),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  initialValue: m.salesPersons.any((p) => p.id == _salesPersonId) ? _salesPersonId : null,
                  isExpanded: true,
                  decoration: salesFieldDecoration('Sales Force'),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('None')),
                    for (final p in m.salesPersons) DropdownMenuItem<String?>(value: p.id, child: Text(p.name, overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) => set(() => _salesPersonId = v),
                ),
                const SizedBox(height: 12),
                TextField(controller: _po, maxLength: 60, decoration: salesFieldDecoration('Ref Customer PO').copyWith(counterText: '')),
                const SizedBox(height: 12),
                TextField(controller: _invoice, maxLength: 60, decoration: salesFieldDecoration('Ref Invoice').copyWith(counterText: '')),
                const SizedBox(height: 12),
                TextField(controller: _project, maxLength: 150, decoration: salesFieldDecoration('Ref Project/Outlet').copyWith(counterText: '')),
                const SizedBox(height: 12),
                TextField(controller: _remarks, maxLength: 500, minLines: 2, maxLines: 4, decoration: salesFieldDecoration('Remarks').copyWith(counterText: '')),
              ],
          };
          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(18, 10, 18, 18 + MediaQuery.paddingOf(sheet).bottom),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(4)))),
                const SizedBox(height: 14),
                Text(which, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
                const SizedBox(height: 14),
                ...fields,
                const SizedBox(height: 16),
                SalesPrimaryButton(label: 'Done', onPressed: () => Navigator.of(sheet).pop()),
              ]),
            ),
          );
        },
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _editLine([int? index]) async {
    final masters = _masters;
    if (masters == null) return;
    if (_customer == null || _officeId == null) return _toast('Select the customer first.');
    final result = await showDialog<({_Line line, String? priceListId})>(
      context: context,
      builder: (_) => _ItemDialog(
        api: _api,
        scope: widget.scope,
        masters: masters,
        officeId: _officeId!,
        customerId: _customer!.id,
        priceListId: _priceListId,
        priceLocked: _lines.length > (index == null ? 0 : 1) || (_fromQuotation && _quotation != null),
        includesVat: _includesVat,
        line: index == null ? null : _lines[index],
        taken: {for (final (i, l) in _lines.indexed) if (i != index) l.item.id},
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _priceListId = result.priceListId;
      index == null ? _lines.add(result.line) : _lines[index] = result.line;
    });
  }

  // ── Layout ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final running = _step == 2 ? _reviewTotals?.salesTotal : _running.salesTotal;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_step > 0) return _back();
        if (await _confirmLeave() && context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.dark,
          child: SoftBackground(
            child: SafeArea(
              bottom: false,
              child: Column(children: [
                QuotationHeader(title: 'Create Sales Order', onBack: () => Navigator.of(context).maybePop()),
                SalesSteps(step: _step),
                Expanded(
                  child: _masters == null
                      ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _loadMasters)))
                      : switch (_step) {
                          0 => _customerStep(),
                          1 => _itemsStep(),
                          _ => _reviewStep(),
                        },
                ),
                Container(
                  padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + bottom),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), border: const Border(top: BorderSide(color: Colors.white))),
                  child: Row(children: [
                    Expanded(
                      child: _step == 0
                          ? Text(_customer?.name ?? 'Customer', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, color: AppColors.inkSoft))
                          : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                              Text(_step == 2 ? 'Sales total' : 'Running net total', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(running == null ? '…' : taka(running), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
                              ),
                            ]),
                    ),
                    if (_step > 0) ...[
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: _busy ? null : _back,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(84, 52),
                          backgroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                        ),
                        child: const Text('Back', style: TextStyle(fontSize: 16, color: AppColors.inkSoft)),
                      ),
                    ],
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: SalesPrimaryButton(
                        label: switch (_step) {
                          0 => 'Next',
                          1 => 'Review order',
                          _ => 'Place order',
                        },
                        busy: _busy,
                        onPressed: _masters == null || (_step == 1 && _lines.isEmpty) || (_step == 2 && _preview == null) ? null : _next,
                      ),
                    ),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _customerStep() {
    final m = _masters!;
    final offices = widget.scope.offices;
    final credit = _credit;
    String money(double? v) => v == null ? 'No limit' : taka(v);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
      children: [
        if (offices.isEmpty) const QuotationProblem(text: 'You may not use any office of this business unit. Ask your administrator.'),
        if (m.territories.isNotEmpty) ...[
          DropdownButtonFormField<String?>(
            initialValue: _territoryId,
            isExpanded: true,
            decoration: salesFieldDecoration('Select Territory'),
            items: [
              const DropdownMenuItem<String?>(value: null, child: Text('All territories')),
              for (final t in m.territories) DropdownMenuItem<String?>(value: t.id, child: Text(t.name, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => setState(() {
              _territoryId = v;
              final name = m.territories.where((t) => t.id == v).firstOrNull?.name;
              if (v != null && _customer != null && _customer!.territory != name) {
                _customer = null;
                _credit = null;
                _quotation = null;
              }
            }),
          ),
          const SizedBox(height: 12),
        ],
        SalesTapField(label: 'Select Customer', required: true, value: _customer?.label, placeholder: 'Select Customer', icon: Icons.keyboard_arrow_down_rounded, onTap: _pickCustomer),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: SalesTapField(label: 'Exp. Delivery Date', required: true, value: quotationDate(_deliveryDate), icon: Icons.calendar_month_rounded, onTap: _pickDeliveryDate)),
          const SizedBox(width: 10),
          Expanded(
            child: DropdownButtonFormField<String>(
              initialValue: _officeId,
              isExpanded: true,
              decoration: salesFieldDecoration('Select Office', required: true),
              items: [for (final o in offices) DropdownMenuItem(value: o.id, child: Text(o.name, overflow: TextOverflow.ellipsis))],
              onChanged: (v) => setState(() {
                if (v != _officeId) _quotation = null;
                _officeId = v;
              }),
            ),
          ),
        ]),
        if (_customer != null) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            _Chip(label: 'Cr Lmt', value: _creditLoading ? '…' : credit == null ? '-' : money(credit.creditLimit), color: AppColors.accent),
            _Chip(
              label: 'CL',
              value: _creditLoading ? '…' : credit == null ? '-' : money(credit.available),
              color: credit?.available != null && credit!.available! < 0 ? AppColors.danger : AppColors.success,
            ),
            if (credit != null && credit.outstanding > 0) _Chip(label: 'Due', value: taka(credit.outstanding), color: AppColors.warning),
            if (credit != null && credit.overdue > 0) _Chip(label: 'Overdue', value: taka(credit.overdue), color: AppColors.danger),
          ]),
        ],
        const SizedBox(height: 14),
        Row(children: [
          for (final (i, (name, icon)) in const [('Shipping', Icons.local_shipping_outlined), ('Terms', Icons.description_outlined), ('Options', Icons.tune_rounded)].indexed) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _openSheet(name),
                icon: Icon(icon, size: 19),
                label: Text(name, overflow: TextOverflow.ellipsis),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  backgroundColor: Colors.white.withValues(alpha: 0.85),
                  side: const BorderSide(color: Color(0xFFDDE6F5)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
              ),
            ),
          ],
        ]),
        const SizedBox(height: 6),
        CheckboxListTile(
          value: _includesVat,
          onChanged: _fromQuotation && _quotation != null ? null : (v) => setState(() => _includesVat = v ?? true),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          title: const Text('Price Including VAT', style: TextStyle(fontSize: 16, color: AppColors.inkSoft)),
        ),
        CheckboxListTile(
          value: _fromQuotation,
          onChanged: (v) => setState(() {
            _fromQuotation = v ?? false;
            if (!_fromQuotation && _quotation != null) {
              _quotation = null;
              _lines.clear();
            }
          }),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          title: const Text('Order From Quotation', style: TextStyle(fontSize: 16, color: AppColors.inkSoft)),
        ),
        if (_fromQuotation)
          SalesTapField(label: 'Quotation', required: true, value: _quotation?.number, placeholder: 'Select approved quotation', icon: Icons.keyboard_arrow_down_rounded, onTap: _pickQuotation),
      ],
    );
  }

  Widget _itemsStep() {
    final totals = _running;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Container(
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24), boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))]),
        child: Stack(children: [
          if (_lines.isEmpty)
            const QuotationEmpty(icon: Icons.inventory_2_rounded, title: 'No Items Added Yet', text: 'Tap the + button below to add items to your order')
          else
            ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 96),
              children: [
                for (final (i, l) in _lines.indexed)
                  QuotationLineTile(
                    name: l.item.name,
                    code: l.item.code,
                    qty: l.qty,
                    uom: l.item.uom,
                    rate: l.rate,
                    discountPercent: l.discountPercent,
                    vatPercent: l.vatPercent,
                    aitPercent: l.aitPercent,
                    amount: totals.lines[i].lineTotal,
                    last: i == _lines.length - 1,
                    onTap: () => _editLine(i),
                    onDelete: () => setState(() => _lines.removeAt(i)),
                  ),
              ],
            ),
          Positioned(
            right: 16,
            bottom: 16,
            child: DecoratedBox(
              decoration: BoxDecoration(gradient: quotationGradient, borderRadius: BorderRadius.circular(20), boxShadow: const [BoxShadow(color: Color(0x553B4FE0), blurRadius: 14, offset: Offset(0, 6))]),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: _lines.length >= SalesOrderApi.maxLines ? null : () => _editLine(),
                  child: const SizedBox(width: 64, height: 64, child: Tooltip(message: 'Add item', child: Icon(Icons.add_rounded, color: Colors.white, size: 28))),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _reviewStep() {
    final p = _preview;
    if (_previewError != null) {
      return ListView(padding: const EdgeInsets.all(16), children: [
        QuotationProblem(
          text: _previewError!,
          onRetry: () {
            setState(() => _previewError = null);
            _loadPreview();
          },
        ),
      ]);
    }
    if (p == null) return const Center(child: LogoLoader());
    final t = _reviewTotals!;
    final gross = round2(t.lines.fold(0.0, (s, a) => s + a.grossAmount));
    final names = {for (final l in p.lines) l.itemId: l.name};
    final credit = _credit;
    String? hold;
    if (_paymentMethod != 'CASH' && credit != null) {
      final exposure = round2(credit.outstanding + credit.openOrders + t.salesTotal);
      if (credit.creditLimit != null && exposure > credit.creditLimit!) {
        hold = 'Credit limit exceeded: exposure ${taka(exposure)} is over the limit ${taka(credit.creditLimit!)}. The order will be held.';
      } else if (credit.overdue > 0) {
        hold = 'Customer has ${taka(credit.overdue)} overdue. The order will be held.';
      }
    }
    Widget amountRow(String label, String value, {bool strong = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Expanded(child: Text(label, style: TextStyle(fontSize: strong ? 15.5 : 14.5, fontWeight: strong ? FontWeight.w700 : FontWeight.w400, color: strong ? AppColors.ink : AppColors.inkSoft))),
            Text(value, style: TextStyle(fontSize: strong ? 16 : 14.5, fontWeight: FontWeight.w700, color: AppColors.ink, fontFeatures: const [FontFeature.tabularFigures()])),
          ]),
        );
    String plain(double v) => taka(v).replaceFirst('৳ ', '');
    Widget numberField(TextEditingController c, String label, {Widget? suffix}) => TextField(
          controller: c,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
          decoration: salesFieldDecoration(label).copyWith(isDense: true, suffixIcon: suffix),
          onChanged: (_) => setState(() {}),
        );
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24), boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))]),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            QuotationValueCard(total: t.salesTotal, label: 'Sales Total'),
            const SizedBox(height: 14),
            amountRow('Total:', plain(gross)),
            amountRow('Item Total (after discount):', plain(t.itemsTotal)),
            amountRow('Total AIT:', plain(t.aitAmount)),
            amountRow('Total VAT:', plain(t.vatAmount)),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: numberField(
                  _discount,
                  _discountPercent ? 'Extra Discount (%)' : 'Extra Discount',
                  suffix: Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Checkbox(value: _discountPercent, visualDensity: VisualDensity.compact, onChanged: (v) => setState(() => _discountPercent = v ?? false)),
                      const Text('%', style: TextStyle(fontWeight: FontWeight.w700)),
                    ]),
                  ),
                ),
              ),
            ]),
            if (p.invoiceDiscount > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 4),
                child: Text('Offer discount ${taka(p.invoiceDiscount)} (${p.invoiceOfferName ?? 'offer'}) applies when it is larger.', style: const TextStyle(fontSize: 12.5, color: AppColors.success)),
              ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: numberField(_delivery, 'Delivery Charge')),
              const SizedBox(width: 10),
              Expanded(child: numberField(_unloading, 'Unloading Charge')),
            ]),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _paymentMethod,
              isExpanded: true,
              decoration: salesFieldDecoration('Payment Method', required: true).copyWith(isDense: true),
              items: [for (final mth in SalesOrderApi.paymentMethods) DropdownMenuItem(value: mth, child: Text(SalesOrderApi.paymentMethodLabels[mth]!))],
              onChanged: (v) => setState(() => _paymentMethod = v ?? 'CASH'),
            ),
            const Divider(height: 26, color: AppColors.line),
            if (t.discountAmount > 0) amountRow('Extra Discount:', '-${plain(t.discountAmount)}'),
            if (t.deliveryCharge + t.unloadingCharge > 0) amountRow('Charges:', plain(t.deliveryCharge + t.unloadingCharge)),
            amountRow('Sales Total:', plain(t.salesTotal), strong: true),
          ]),
        ),
        if (hold != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: AppColors.warning.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.warning.withValues(alpha: 0.3))),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.pan_tool_rounded, size: 18, color: AppColors.warning),
              const SizedBox(width: 10),
              Expanded(child: Text(hold, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft))),
            ]),
          ),
        ],
        if (p.offerDiscounts.isNotEmpty || p.lines.any((l) => l.freeOffer != null)) ...[
          const SizedBox(height: 12),
          QuotationCard(
            title: 'Offers applied',
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final d in p.offerDiscounts) SalesOfferNote(icon: Icons.local_offer_rounded, text: '${names[d.itemId] ?? 'Item'}: ${quotationQty(d.percent)}% off (${d.offerName})'),
              for (final l in p.lines.where((l) => l.freeOffer != null)) SalesOfferNote(icon: Icons.card_giftcard_rounded, text: '${l.name}: ${quotationQty(l.qty)} ${l.uom} free (${l.freeOffer})'),
            ]),
          ),
        ],
        const SizedBox(height: 12),
        QuotationCard(
          title: 'Items · ${p.lines.length}',
          child: Column(children: [
            for (final (i, l) in p.lines.indexed)
              QuotationLineTile(
                name: l.name,
                code: l.code,
                qty: l.qty,
                uom: l.uom,
                rate: l.unitPrice,
                discountPercent: l.discountPercent,
                vatPercent: l.vatPercent,
                aitPercent: l.aitPercent,
                amount: t.lines[i].lineTotal,
                free: l.freeOffer != null,
                note: l.altUom != null && l.altUomFactor != null && l.altUomFactor! > 0 ? '${quotationQty(round2(l.qty / l.altUomFactor!))} ${l.altUom}' : null,
                last: i == p.lines.length - 1,
              ),
          ]),
        ),
        const SizedBox(height: 12),
        QuotationCard(
          title: 'Customer',
          child: Text(
            [
              _customer!.label,
              'Exp. delivery ${orderDate(_deliveryDate)}',
              if (_quotation != null) 'From quotation ${_quotation!.number}',
              if ((p.shippingAddress ?? '').isNotEmpty) 'Ship to: ${p.shippingAddress}',
              SalesOrderApi.orderTypeLabels[_orderType]!,
              _includesVat ? 'Prices include VAT' : 'Prices exclude VAT',
            ].join('\n'),
            style: const TextStyle(fontSize: 14, height: 1.5, color: AppColors.inkSoft),
          ),
        ),
        const SizedBox(height: 12),
        const Text('Placed as Pending: it goes to Multilayer Approval in the ERP before delivery.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
      ],
    );
  }
}

extension on OrderInput {
  OrderInput copyLines(List<OrderLineInput> lines) => OrderInput(
        officeId: officeId,
        customerId: customerId,
        salesPersonId: salesPersonId,
        quotationId: quotationId,
        priceListId: priceListId,
        shipToAddressId: shipToAddressId,
        orderType: orderType,
        paymentMethod: paymentMethod,
        orderDate: this.orderDate,
        expectedDeliveryDate: expectedDeliveryDate,
        priceIncludesVat: priceIncludesVat,
        shippingAddress: shippingAddress,
        contactPerson: contactPerson,
        referredBy: referredBy,
        refCustomerPo: refCustomerPo,
        refInvoice: refInvoice,
        refProjectOutlet: refProjectOutlet,
        paymentTermDays: paymentTermDays,
        remarks: remarks,
        terms: terms,
        lines: lines,
      );
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.value, required this.color});
  final String label, value;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20), border: Border.all(color: color.withValues(alpha: 0.25))),
        child: Text.rich(TextSpan(children: [
          TextSpan(text: '$label: ', style: TextStyle(fontSize: 13, color: color)),
          TextSpan(text: value, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color)),
        ])),
      );
}

/// Picks a customer of the territory: the first ones A–Z, or (from 3 letters) those whose name, code or phone matches.
class OrderCustomerPicker extends StatefulWidget {
  const OrderCustomerPicker({super.key, required this.load});

  /// Customers matching a search ('' = the first ones A–Z).
  final Future<List<OrderCustomer>> Function(String search) load;

  @override
  State<OrderCustomerPicker> createState() => _OrderCustomerPickerState();
}

class _OrderCustomerPickerState extends State<OrderCustomerPicker> {
  Timer? _debounce;
  List<OrderCustomer>? _found;
  String? _error;
  var _term = '';

  @override
  void initState() {
    super.initState();
    _load('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _load(String term) async {
    try {
      final found = await widget.load(term.length >= 3 ? term : '');
      if (mounted && term == _term) {
        setState(() {
          _found = found;
          _error = null;
        });
      }
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _changed(String v) {
    // Under 3 letters the list is the first customers A–Z.
    final term = v.trim().length >= 3 ? v.trim() : '';
    if (term == _term) return;
    _term = term;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () => _load(term));
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 40),
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
        child: Column(children: [
          TextField(
            autofocus: true,
            onChanged: _changed,
            decoration: InputDecoration(
              hintText: 'Type minimum 3 characters',
              prefixIcon: const Icon(Icons.search_rounded),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Color(0xFFCFE0EA))),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Color(0xFFCFE0EA))),
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: _error != null
                ? Center(child: Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.danger)))
                : found == null
                    ? const Center(child: LogoLoader())
                    : found.isEmpty
                        ? const Center(child: Text('No customer found', style: TextStyle(color: AppColors.inkMuted)))
                        : ListView.separated(
                            itemCount: found.length,
                            separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.line),
                            itemBuilder: (_, i) => InkWell(
                              onTap: () => Navigator.of(context).pop(found[i]),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 11),
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(found[i].label, style: const TextStyle(fontSize: 15.5, height: 1.35, color: AppColors.ink)),
                                  if (found[i].territory != null) Text(found[i].territory!, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                                ]),
                              ),
                            ),
                          ),
          ),
        ]),
      ),
    );
  }
}

/// Picks one of the customer's approved quotations still valid today.
class _QuotationPicker extends StatelessWidget {
  const _QuotationPicker({required this.load});
  final Future<List<({String id, String number, String customerId, String customer, double total})>> Function() load;

  @override
  Widget build(BuildContext context) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 80),
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Approved Quotations', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(height: 8),
            Expanded(
              child: FutureBuilder(
                future: load(),
                builder: (context, snap) {
                  if (snap.hasError) {
                    final e = snap.error;
                    return Center(child: Text(e is SalesException ? e.message : 'Could not load quotations.', textAlign: TextAlign.center, style: const TextStyle(color: AppColors.danger)));
                  }
                  final rows = snap.data;
                  if (rows == null) return const Center(child: LogoLoader());
                  if (rows.isEmpty) {
                    return const Center(child: Text('This customer has no approved quotation that is still valid.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.inkMuted)));
                  }
                  return ListView.separated(
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.line),
                    itemBuilder: (_, i) => ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      title: Text(rows[i].number, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(rows[i].customer),
                      trailing: Text(taka(rows[i].total), style: const TextStyle(fontWeight: FontWeight.w700)),
                      onTap: () => Navigator.of(context).pop(rows[i]),
                    ),
                  );
                },
              ),
            ),
          ]),
        ),
      );
}

/// Add Item / Edit Item: filters, Price Type, the item with its stock, order quantity, the
/// Sales Config rate (read-only), discount as % or amount, and VAT and AIT from Sales Config.
class _ItemDialog extends StatefulWidget {
  const _ItemDialog({
    required this.api,
    required this.scope,
    required this.masters,
    required this.officeId,
    required this.customerId,
    required this.priceListId,
    required this.priceLocked,
    required this.includesVat,
    this.line,
    required this.taken,
  });
  final SalesOrderApi api;
  final SalesScope scope;
  final OrderMasters masters;
  final String officeId, customerId;
  final String? priceListId;

  /// The price type is the order's: it can only change on the first line.
  final bool priceLocked;
  final bool includesVat;
  final _Line? line;
  final Set<String> taken;

  @override
  State<_ItemDialog> createState() => _ItemDialogState();
}

class _ItemDialogState extends State<_ItemDialog> {
  String? _type, _category, _subCategory;
  late String? _priceListId = widget.priceListId;
  late QuotationItem? _item = widget.line?.item;
  ({double? stock, double pending})? _position;
  var _positionLoading = false;
  ResolvedPrice? _price;
  var _priceLoading = false;
  late final _qty = TextEditingController(text: _num(widget.line?.qty));
  late final _discount = TextEditingController(text: _num(widget.line?.discountPercent, zeroEmpty: true));
  var _discountPercent = true;
  late double? _rate = widget.line?.rate;
  late double _vat = widget.line?.vatPercent ?? 0, _ait = widget.line?.aitPercent ?? 0;
  String? _error;

  static String _num(double? v, {bool zeroEmpty = false}) => v == null || (zeroEmpty && v == 0) ? '' : quotationQty(v);

  @override
  void initState() {
    super.initState();
    if (_item != null) _loadPosition(_item!);
  }

  @override
  void dispose() {
    _qty.dispose();
    _discount.dispose();
    super.dispose();
  }

  List<QuotationItem> get _matching => [
        for (final i in widget.masters.items)
          if ((_type == null || i.itemType == _type) && (_category == null || i.category == _category) && (_subCategory == null || i.subCategory == _subCategory)) i,
      ];

  Future<void> _loadPosition(QuotationItem item) async {
    setState(() => _positionLoading = true);
    try {
      final p = await widget.api.itemPosition(widget.scope, widget.officeId, item.id);
      if (mounted && _item?.id == item.id) setState(() => _position = p);
    } on SalesException {
      if (mounted) setState(() => _position = null);
    } finally {
      if (mounted) setState(() => _positionLoading = false);
    }
  }

  Future<void> _loadPrice(QuotationItem item) async {
    setState(() {
      _priceLoading = true;
      _price = null;
    });
    try {
      final rates = await widget.api.rates(widget.scope, officeId: widget.officeId, customerId: widget.customerId, priceListId: _priceListId, qtyOf: {item.id: 0});
      final r = rates[item.id];
      if (!mounted || _item?.id != item.id) return;
      setState(() {
        _price = r;
        _rate = r?.rate;
        _vat = r?.vatPercent ?? 0;
        _ait = r?.aitPercent ?? 0;
      });
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _priceLoading = false);
    }
  }

  Future<void> _pickItem() async {
    final picked = await showDialog<QuotationItem>(context: context, builder: (_) => SalesItemPicker(items: _matching, taken: widget.taken));
    if (picked == null || !mounted) return;
    setState(() {
      _item = picked;
      _position = null;
      _rate = null;
      _error = null;
    });
    _loadPosition(picked);
    _loadPrice(picked);
  }

  void _submit() {
    final item = _item;
    if (item == null) return setState(() => _error = 'Choose the item from the list.');
    if (widget.taken.contains(item.id)) return setState(() => _error = 'An item can only be selected once per sales order.');
    if (_priceLoading) return;
    final rate = _rate;
    if (rate == null) return setState(() => _error = 'This item has no rate in Sales Config for this customer and price type.');
    final qty = double.tryParse(_qty.text.trim());
    if (qty == null) return setState(() => _error = 'Order quantity must be a number.');
    final typed = _discount.text.trim().isEmpty ? 0.0 : double.tryParse(_discount.text.trim());
    if (typed == null) return setState(() => _error = 'Discount must be a number.');
    final gross = qty * rate;
    if (!_discountPercent && typed > gross) return setState(() => _error = 'Discount cannot be more than the line amount.');
    final percent = _discountPercent ? typed : (gross > 0 ? (typed / gross * 100) : 0.0);
    final line = _Line(item: item, qty: qty, rate: rate, discountPercent: double.parse(percent.toStringAsFixed(4)), vatPercent: _vat, aitPercent: _ait);
    final invalid = SalesOrderApi.validateLine(line.input);
    if (invalid != null) return setState(() => _error = invalid);
    final min = _price?.minSalesPrice;
    if (min != null && rate + 1e-9 < min) return setState(() => _error = 'Rate is below the minimum sales price ${taka(min)}.');
    Navigator.of(context).pop((line: line, priceListId: _priceListId));
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.masters;
    final subs = [for (final s in m.subCategories) if (_category == null || s.parent == _category) s];
    InputDecoration deco(String label, {bool required = false, IconData? icon}) => salesFieldDecoration(label, required: required, icon: icon).copyWith(isDense: true);
    Widget dropdown(String label, String? value, List<(String?, String)> options, ValueChanged<String?>? onChanged, {bool required = false}) => DropdownButtonFormField<String?>(
          initialValue: value,
          isExpanded: true,
          decoration: deco(label, required: required),
          items: [for (final (v, t) in options) DropdownMenuItem<String?>(value: v, child: Text(t, overflow: TextOverflow.ellipsis))],
          onChanged: onChanged,
        );
    Widget readOnly(String label, String value, IconData icon) => InputDecorator(
          decoration: deco(label, icon: icon).copyWith(fillColor: AppColors.control),
          child: Text(value, style: const TextStyle(fontSize: 15.5, color: AppColors.inkSoft)),
        );
    final pos = _position;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Expanded(child: Text(widget.line == null ? 'Add Item' : 'Edit Item', style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: AppColors.ink))),
            IconButton(tooltip: 'Close', onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close_rounded, color: AppColors.accent, size: 28)),
          ]),
          const SizedBox(height: 8),
          if (widget.line == null) ...[
            Row(children: [
              Expanded(child: dropdown('Item Type', _type, [(null, 'All'), for (final t in m.itemTypes) (t, t)], (v) => setState(() => _type = v))),
              const SizedBox(width: 10),
              Expanded(
                child: dropdown('Item Category', _category, [(null, 'All'), for (final c in m.categories) (c.id, c.name)], (v) => setState(() {
                      _category = v;
                      _subCategory = null;
                    })),
              ),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: dropdown('Item Sub Category', _subCategory, [(null, 'All'), for (final s in subs) (s.id, s.name)], (v) => setState(() => _subCategory = v))),
              const SizedBox(width: 10),
              Expanded(
                child: dropdown(
                  'Price Type',
                  _priceListId,
                  [for (final p in m.priceTypes) (p.id, p.name)],
                  widget.priceLocked
                      ? null
                      : (v) {
                          setState(() => _priceListId = v);
                          if (_item != null) _loadPrice(_item!);
                        },
                  required: true,
                ),
              ),
            ]),
            const SizedBox(height: 10),
            SalesTapField(label: 'Select Item', required: true, value: _item == null ? null : '${_item!.code} - ${_item!.name}', icon: Icons.keyboard_arrow_down_rounded, onTap: _pickItem),
          ] else
            SalesTapField(label: 'Item', value: '${_item!.code} - ${_item!.name}', icon: Icons.lock_outline_rounded, onTap: null),
          if (_item != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
              child: Text(
                [
                  if (!widget.scope.hideStock) 'Current Stock Quantity : ${_positionLoading ? '…' : pos?.stock == null ? '0' : quotationQty(pos!.stock!)}',
                  if (pos != null && pos.pending > 0) 'Pending Order : ${quotationQty(pos.pending)}',
                ].join('    '),
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.accentStrong),
              ),
            ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _qty,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                decoration: deco('Order Quantity', required: true, icon: Icons.grid_view_rounded),
                onChanged: (_) => setState(() => _error = null),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(child: readOnly('Rate (BDT)', _priceLoading ? '…' : _rate == null ? '-' : quotationQty(_rate!), Icons.payments_outlined)),
          ]),
          const SizedBox(height: 12),
          TextField(
            controller: _discount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
            decoration: deco(_discountPercent ? 'Discount (%)' : 'Discount (BDT)', icon: Icons.discount_outlined).copyWith(
              suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                Checkbox(value: _discountPercent, visualDensity: VisualDensity.compact, onChanged: (v) => setState(() => _discountPercent = v ?? true)),
                const Padding(padding: EdgeInsets.only(right: 12), child: Text('%', style: TextStyle(fontWeight: FontWeight.w700))),
              ]),
            ),
            onChanged: (_) => setState(() => _error = null),
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: readOnly(widget.includesVat ? 'VAT (%) incl.' : 'VAT (%)', quotationQty(_vat), Icons.receipt_long_rounded)),
            const SizedBox(width: 10),
            Expanded(child: readOnly('AIT (%)', quotationQty(_ait), Icons.account_balance_outlined)),
          ]),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(fontSize: 13.5, color: AppColors.danger)),
          ],
          const SizedBox(height: 18),
          SizedBox(
            height: 54,
            child: DecoratedBox(
              decoration: BoxDecoration(gradient: quotationGradient, borderRadius: BorderRadius.circular(18)),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: _submit,
                  borderRadius: BorderRadius.circular(18),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(widget.line == null ? Icons.add_circle_rounded : Icons.check_circle_rounded, color: Colors.white),
                    const SizedBox(width: 10),
                    Text(widget.line == null ? 'Add Item' : 'Update Item', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Colors.white)),
                  ]),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
