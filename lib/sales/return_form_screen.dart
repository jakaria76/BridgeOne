import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/money.dart';
import '../core/theme.dart';
import '../widgets/animated_logo.dart';
import 'order_form_screen.dart' show OrderCustomerPicker;
import 'order_screen.dart' show orderDate;
import 'quotation_api.dart' show QuotationItem;
import 'quotation_form_screen.dart';
import 'quotation_screen.dart';
import 'return_api.dart';
import 'return_screen.dart' show ReturnInfo;
import '../widgets/page_style.dart';

/// A line of a return without reference.
class _Line {
  _Line({required this.item, required this.qty, required this.rate, required this.vatPercent, this.reason});
  final ReturnItem item;
  final double qty, rate, vatPercent;
  final String? reason;
}

/// Sales › Full Return / Partial Return of a delivery, or Return Without Reference, as the
/// ERP's ReturnFormView: the invoice, the return info, the items coming back with a reason
/// each, and the summary. Saved Pending; returns the saved return's id and number.
class ReturnFormScreen extends StatefulWidget {
  const ReturnFormScreen({super.key, required this.api, required this.scope, required this.mode, this.deliveryId});
  final SalesReturnApi api;
  final SalesScope scope;

  /// FULL, PARTIAL (with [deliveryId]) or WITHOUT_REFERENCE.
  final String mode;
  final String? deliveryId;

  static Future<({String id, String number})?> open(BuildContext context, {required SalesReturnApi api, required SalesScope scope, required String mode, String? deliveryId}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReturnFormScreen(api: api, scope: scope, mode: mode, deliveryId: deliveryId)));

  @override
  State<ReturnFormScreen> createState() => _ReturnFormScreenState();
}

class _ReturnFormScreenState extends State<ReturnFormScreen> {
  SalesReturnApi get _api => widget.api;
  bool get _referenced => widget.mode != 'WITHOUT_REFERENCE';
  bool get _full => widget.mode == 'FULL';

  ReturnMasters? _masters;
  DeliveryForReturn? _delivery;
  String? _error;
  var _busy = false;

  // Return info
  var _kind = 'SALES';
  late DateTime _date = _api.today;
  late String? _officeId = widget.scope.offices.firstOrNull?.id;
  String? _warehouseId;
  String? _salesPersonId;
  final _reason = TextEditingController();
  final _refNo = TextEditingController();
  DateTime? _refDate;
  final _refAmount = TextEditingController();
  final _requestNo = TextEditingController();
  final _remarks = TextEditingController();
  var _more = false;

  // Full / Partial
  final _qty = <String, TextEditingController>{};
  final _lineReason = <String, String?>{};
  final _removed = <String>{};

  // Without reference
  var _includesVat = true;
  var _withoutInvoice = false;
  String? _territoryId;
  OrderCustomer? _customer;
  final _shipping = TextEditingController();
  String? _priceListId;
  final _lines = <_Line>[];
  ReturnItem? _item;
  final _itemQty = TextEditingController();
  final _itemRate = TextEditingController();
  final _itemVat = TextEditingController();
  String? _itemReason;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_reason, _refNo, _refAmount, _requestNo, _remarks, _shipping, _itemQty, _itemRate, _itemVat, ..._qty.values]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final m = await _api.masters(widget.scope);
      final d = widget.deliveryId == null ? null : await _api.deliveryForReturn(widget.scope, widget.deliveryId!);
      if (!mounted) return;
      setState(() {
        _masters = m;
        _priceListId ??= m.defaultPriceListId;
        if (d != null) {
          _delivery = d;
          _officeId = d.officeId;
          _salesPersonId = d.salesPersonId;
          if (_date.isBefore(d.date)) _date = d.date;
          for (final l in d.lines) {
            _qty[l.deliveryLineId] ??= TextEditingController(text: _full ? quotationQty(l.returnable) : '');
          }
        }
        _warehouseId ??= m.warehouseOf(_officeId, preferred: d?.warehouseId);
      });
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  static double _n(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  // ── Figures ────────────────────────────────────────────────────────────────

  /// Delivery lines coming back now (blank, 0 or removed lines are left out).
  List<({String deliveryLineId, double qty, String? reason})> get _picks => [
        for (final l in _delivery?.lines ?? const <DeliveryLineForReturn>[])
          if (!_removed.contains(l.deliveryLineId) && _n(_qty[l.deliveryLineId]!) > 0) (deliveryLineId: l.deliveryLineId, qty: _n(_qty[l.deliveryLineId]!), reason: _lineReason[l.deliveryLineId]),
      ];

  ReturnTotals get _totals {
    final d = _delivery;
    if (d != null) {
      try {
        final lines = referencedReturnLines(d, _picks);
        final items = round2(lines.fold(0.0, (s, l) => s + l.amount));
        return returnTotals(lines, discountShare(d.discountAmount, d.itemsTotal, items));
      } on SalesException {
        return returnTotals(const [], 0);
      }
    }
    return returnTotals([for (final l in _lines) _prepared(l)], 0);
  }

  PreparedReturnLine _prepared(_Line l) {
    final vat = _withoutInvoice ? 0.0 : l.vatPercent;
    final a = returnLineAmounts(l.qty, l.rate, vat, _includesVat);
    return PreparedReturnLine(itemId: l.item.id, qty: l.qty, rate: l.rate, vatPercent: vat, baseAmount: a.baseAmount, vatAmount: a.vatAmount, aitAmount: 0, amount: a.amount, reason: l.reason);
  }

  bool get _nothingLeft => _delivery != null && _delivery!.lines.every((l) => l.returnable <= 0);
  bool get _fullBlocked => _full && (_delivery?.anyReturned ?? false);

  ReturnInput _input() => ReturnInput(
        mode: widget.mode,
        kind: _kind,
        officeId: _officeId ?? '',
        warehouseId: _warehouseId ?? '',
        returnDate: _date,
        salesPersonId: _salesPersonId,
        reason: _reason.text,
        refNo: _refNo.text,
        refDate: _refDate,
        refAmount: _refAmount.text.trim().isEmpty ? null : _n(_refAmount),
        requestNo: _requestNo.text,
        remarks: _remarks.text,
        deliveryId: widget.deliveryId,
        refLines: _picks,
        customerId: _customer?.id,
        priceIncludesVat: _includesVat,
        withoutInvoice: _withoutInvoice,
        shippingAddress: _shipping.text,
        lines: [for (final l in _lines) ReturnLineInput(itemId: l.item.id, qty: l.qty, rate: l.rate, vatPercent: _withoutInvoice ? 0 : l.vatPercent, reason: l.reason)],
      );

  // ── Actions ────────────────────────────────────────────────────────────────

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (_busy) return;
    if (_warehouseId == null) return _toast(_masters!.warehouseOf(_officeId) == null ? 'This office has no warehouse. Add one in Configuration.' : 'Select a warehouse.');
    final d = _delivery;
    if (d != null) {
      for (final l in d.lines) {
        if (_removed.contains(l.deliveryLineId)) continue;
        final text = _qty[l.deliveryLineId]!.text.trim();
        if (text.isEmpty) continue;
        final q = double.tryParse(text);
        if (q == null || q < 0) return _toast('${l.name}: quantity must be a number.');
        if (q > l.returnable + 1e-9) return _toast('${l.name}: only ${quotationQty(l.returnable)} can be returned.');
      }
    }
    if (_refAmount.text.trim().isNotEmpty && double.tryParse(_refAmount.text.trim()) == null) return _toast('Return ref. amount must be a number.');
    final input = _input();
    final invalid = SalesReturnApi.validate(input);
    if (invalid != null) return _toast(invalid);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(widget.mode == 'FULL' ? 'Return the whole invoice?' : 'Save this return?'),
        content: Text('Return amount ${taka(_totals.totalAmount)}. It is saved as Pending and waits for approval.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Return')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final saved = await _api.create(widget.scope, input);
      if (mounted) Navigator.of(context).pop(saved);
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast(e.message);
      }
    }
  }

  bool get _dirty => _customer != null || _lines.isNotEmpty || (!_full && _picks.isNotEmpty);

  Future<bool> _confirmLeave() async {
    if (!_dirty) return true;
    final leave = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Discard this return?'),
        content: const Text('What you entered is not saved.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep editing')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Discard', style: TextStyle(color: AppColors.danger))),
        ],
      ),
    );
    return leave == true;
  }

  Future<DateTime?> _pickDay(DateTime? initial, String help) => showDatePicker(
        context: context,
        initialDate: initial ?? _api.today,
        firstDate: DateTime(_api.today.year - 2),
        lastDate: _api.today.add(const Duration(days: 365)),
        helpText: help,
      );

  Future<void> _pickCustomer() async {
    final picked = await showDialog<OrderCustomer>(
      context: context,
      builder: (_) => OrderCustomerPicker(load: (search) => _api.customers(widget.scope, search: search, territoryId: _territoryId)),
    );
    if (picked == null || !mounted) return;
    final address = picked.addresses.where((a) => a.isDefault).firstOrNull;
    setState(() {
      _customer = picked;
      _salesPersonId = picked.salesPersonId ?? _salesPersonId;
      _shipping.text = address?.address ?? picked.address ?? '';
    });
  }

  Future<void> _manageReasons() async {
    bool mayAdd;
    try {
      mayAdd = await _api.mayAddReason();
    } on SalesException {
      mayAdd = false;
    }
    if (!mounted) return;
    final added = await showDialog<bool>(context: context, builder: (_) => _ReasonsDialog(api: _api, scope: widget.scope, reasons: _masters!.reasons, mayAdd: mayAdd));
    if (added != true || !mounted) return;
    try {
      final reasons = await _api.reasons(widget.scope);
      final m = _masters!;
      if (mounted) {
        setState(() => _masters = ReturnMasters(warehouses: m.warehouses, reasons: reasons, priceLists: m.priceLists, salesPersons: m.salesPersons, territories: m.territories, items: m.items));
      }
    } on SalesException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _pickItem() async {
    final m = _masters!;
    final picked = await showDialog<QuotationItem>(
      context: context,
      builder: (_) => SalesItemPicker(
        items: [for (final i in m.items) QuotationItem(id: i.id, code: i.code, name: i.name, uom: i.uom, itemType: i.itemType, salesRate: i.rateFor(_priceListId), vatPercent: i.vatPercent)],
        taken: const {},
      ),
    );
    if (picked == null || !mounted) return;
    final item = m.items.firstWhere((i) => i.id == picked.id);
    final fallback = quotationQty(item.rateFor(_priceListId));
    setState(() {
      _item = item;
      if (_itemQty.text.trim().isEmpty) _itemQty.text = '1';
      _itemRate.text = fallback;
      _itemVat.text = quotationQty(item.vatPercent);
    });
    _applyReturnRate(item, _itemReason ?? '', fallback);
  }

  /// Puts the Return Price Setup rate for the reason on the entry, unless a price was typed meanwhile.
  Future<void> _applyReturnRate(ReturnItem item, String reason, String shown) async {
    try {
      final rate = await _api.returnRate(widget.scope, itemId: item.id, date: _date, reason: reason);
      if (rate == null || !mounted || _item?.id != item.id || _itemRate.text != shown) return;
      setState(() => _itemRate.text = quotationQty(rate));
    } on SalesException {
      // The price list rate stays.
    }
  }

  void _addItem() {
    FocusScope.of(context).unfocus();
    final item = _item;
    if (_customer == null || _warehouseId == null) return _toast('Pick a warehouse and a customer first.');
    if (item == null) return _toast('Select an item from the list.');
    final qty = double.tryParse(_itemQty.text.trim());
    if (qty == null || qty <= 0) return _toast('Quantity must be more than 0.');
    final rate = double.tryParse(_itemRate.text.trim());
    if (_itemRate.text.trim().isEmpty || rate == null || rate < 0) return _toast('Enter the return price.');
    final vat = _withoutInvoice ? 0.0 : (double.tryParse(_itemVat.text.trim()) ?? 0);
    if (vat < 0 || vat > 100) return _toast('VAT % must be between 0 and 100.');
    if (_lines.length >= SalesReturnApi.maxLines) return _toast('At most ${SalesReturnApi.maxLines} items.');
    setState(() {
      _lines.add(_Line(item: item, qty: qty, rate: rate, vatPercent: vat, reason: _itemReason));
      _item = null;
      _itemQty.clear();
      _itemRate.clear();
      _itemVat.clear();
    });
  }

  // ── Layout ─────────────────────────────────────────────────────────────────

  String get _title => switch (widget.mode) {
        'FULL' => 'Full Return',
        'PARTIAL' => 'Partial Return',
        _ => 'Return Without Reference',
      };

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final ready = _masters != null && (!_referenced || _delivery != null);
    final blocked = _nothingLeft || _fullBlocked;
    final canSave = ready && !blocked && (_referenced ? _picks.isNotEmpty : _lines.isNotEmpty);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmLeave() && context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.dark,
          child: PageCanvas(
            child: SafeArea(
              top: false,
              bottom: false,
              child: Column(children: [
                PageHeader(title: _title, onBack: () => Navigator.of(context).maybePop()),
                Expanded(
                  child: !ready
                      ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                          children: _referenced ? _referencedBody() : _withoutReferenceBody(),
                        ),
                ),
                Container(
                  padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + bottom),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), border: const Border(top: BorderSide(color: Colors.white))),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                        const Text('Return Amount', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(taka(_totals.totalAmount), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
                      ]),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: SalesPrimaryButton(label: 'Return', busy: _busy, onPressed: canSave ? _save : null)),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _card({required String title, Widget? action, required List<Widget> children}) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22), boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))]),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(title, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: AppColors.ink))),
            ?action,
          ]),
          const SizedBox(height: 10),
          ...children,
        ]),
      );

  Widget _gap([double h = 12]) => SizedBox(height: h);

  Widget _kindField() => DropdownButtonFormField<String>(
        initialValue: _kind,
        isExpanded: true,
        decoration: salesFieldDecoration('Return Type', required: true),
        items: [for (final k in SalesReturnApi.kinds) DropdownMenuItem(value: k, child: Text(SalesReturnApi.kindLabels[k]!))],
        onChanged: (v) => setState(() => _kind = v ?? 'SALES'),
      );

  Widget _dateField() => SalesTapField(
        label: 'Return Date',
        required: true,
        value: quotationDate(_date),
        icon: Icons.calendar_month_rounded,
        onTap: () async {
          final picked = await _pickDay(_date, 'Return Date');
          if (picked != null) setState(() => _date = picked);
        },
      );

  Widget _officeField({required bool fixed}) {
    final m = _masters!;
    final d = _delivery;
    return DropdownButtonFormField<String>(
      initialValue: _officeId,
      isExpanded: true,
      decoration: salesFieldDecoration('Office', required: true),
      items: fixed && d != null
          ? [DropdownMenuItem(value: d.officeId, child: Text(d.office, overflow: TextOverflow.ellipsis))]
          : [for (final o in widget.scope.offices) DropdownMenuItem(value: o.id, child: Text(o.name, overflow: TextOverflow.ellipsis))],
      onChanged: fixed
          ? null
          : (v) => setState(() {
                _officeId = v;
                _warehouseId = m.warehouseOf(v);
              }),
    );
  }

  Widget _warehouseField() {
    final warehouses = [for (final w in _masters!.warehouses) if (w.officeId == _officeId) w];
    return DropdownButtonFormField<String?>(
      key: ValueKey(_officeId),
      initialValue: _warehouseId,
      isExpanded: true,
      decoration: salesFieldDecoration('Warehouse', required: true),
      hint: Text(warehouses.isEmpty ? 'No warehouse' : 'Warehouse'),
      items: [for (final w in warehouses) DropdownMenuItem<String?>(value: w.id, child: Text(w.name, overflow: TextOverflow.ellipsis))],
      onChanged: (v) => setState(() => _warehouseId = v),
    );
  }

  Widget _salesForceField() => DropdownButtonFormField<String?>(
        initialValue: _masters!.salesPersons.any((p) => p.id == _salesPersonId) ? _salesPersonId : null,
        isExpanded: true,
        decoration: salesFieldDecoration('Sales Force'),
        items: [
          const DropdownMenuItem<String?>(value: null, child: Text('—')),
          for (final p in _masters!.salesPersons) DropdownMenuItem<String?>(value: p.id, child: Text(p.designation == null ? p.name : '${p.name} (${p.designation})', overflow: TextOverflow.ellipsis)),
        ],
        onChanged: (v) => setState(() => _salesPersonId = v),
      );

  Widget _text(TextEditingController c, String label, {int max = 60, IconData? icon, bool number = false, int lines = 1}) => TextField(
        controller: c,
        maxLength: max,
        minLines: 1,
        maxLines: lines,
        keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : null,
        inputFormatters: number ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))] : null,
        decoration: salesFieldDecoration(label, icon: icon).copyWith(counterText: ''),
      );

  Widget _refDateField() => SalesTapField(
        label: 'Return Ref. Date',
        value: _refDate == null ? null : quotationDate(_refDate!),
        placeholder: 'Select date',
        icon: Icons.calendar_month_rounded,
        onTap: () async {
          final picked = await _pickDay(_refDate, 'Return Ref. Date');
          if (picked != null) setState(() => _refDate = picked);
        },
      );

  List<Widget> _referenceFields() => [
        _text(_reason, 'Return Reason', max: 500, icon: Icons.notes_rounded),
        _gap(),
        Row(children: [Expanded(child: _text(_refNo, 'Return Ref. No')), const SizedBox(width: 10), Expanded(child: _refDateField())]),
        _gap(),
        Row(children: [Expanded(child: _text(_refAmount, 'Return Ref. Amount', number: true, max: 15)), const SizedBox(width: 10), Expanded(child: _text(_requestNo, 'Return Req. No'))]),
        _gap(),
        _text(_remarks, 'Remarks', max: 500, lines: 3),
      ];

  Widget _reasonDropdown({required String? value, required ValueChanged<String?> onChanged, String label = 'Return Reason', String empty = '—', bool dense = false}) {
    final names = {..._masters!.reasons, ?value}.toList();
    return DropdownButtonFormField<String?>(
      key: dense ? null : ValueKey('reason-$value-${names.length}'),
      initialValue: value,
      isExpanded: true,
      decoration: salesFieldDecoration(label).copyWith(isDense: dense),
      items: [DropdownMenuItem<String?>(value: null, child: Text(empty, overflow: TextOverflow.ellipsis)), for (final n in names) DropdownMenuItem<String?>(value: n, child: Text(n, overflow: TextOverflow.ellipsis))],
      onChanged: onChanged,
    );
  }

  Widget _summary(List<(String, String, bool)> rows) => _card(
        title: 'Summary',
        children: [
          for (final (label, value, strong) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Expanded(child: Text(label, style: TextStyle(fontSize: strong ? 15.5 : 14.5, fontWeight: strong ? FontWeight.w700 : FontWeight.w400, color: strong ? AppColors.ink : AppColors.inkSoft))),
                Text(value, style: TextStyle(fontSize: strong ? 16 : 14.5, fontWeight: FontWeight.w700, color: AppColors.ink, fontFeatures: const [FontFeature.tabularFigures()])),
              ]),
            ),
        ],
      );

  static String _plain(double v) => taka(v).replaceFirst('৳ ', '');

  // ── Full / Partial ─────────────────────────────────────────────────────────

  List<Widget> _referencedBody() {
    final d = _delivery!;
    String? t(String? v) => v == null || v.trim().isEmpty ? null : v.trim();
    final t0 = _totals;
    return [
      if (_nothingLeft || _fullBlocked)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: QuotationProblem(
            text: d.lines.isEmpty
                ? 'This delivery has no item lines, so there is nothing to return.'
                : _nothingLeft
                    ? 'Everything on this delivery is already returned (pending or approved).'
                    : 'Part of this delivery was already returned. Use a partial return.',
          ),
        ),
      _card(
        title: d.number,
        action: Text(taka(d.totalAmount), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.accent)),
        children: [
          ReturnInfo('Customer', d.customer),
          ReturnInfo('Customer Code', d.customerCode),
          if (t(d.customerPhone) case final v?) ReturnInfo('Mobile', v),
          if (t(d.salesPerson) case final v?) ReturnInfo('Sales Force', v),
          if (t(d.territory) case final v?) ReturnInfo('Territory', v),
          if (t(d.customerGroup) case final v?) ReturnInfo('Customer Group', v),
          ReturnInfo('Date', orderDate(d.date)),
          if (t(d.challanNo) case final v?) ReturnInfo('Challan Number', v),
          if (t(d.remarks) case final v?) ReturnInfo('Remarks', v),
          ReturnInfo('Invoice Net', _plain(d.totalAmount)),
          if (_full) ...[
            _gap(6),
            const Text('The whole invoice comes back, at its delivered quantities.', style: TextStyle(fontSize: 13, color: AppColors.inkMuted)),
          ],
        ],
      ),
      _card(
        title: 'Return Info',
        children: [
          _kindField(),
          if (_kind == 'MARKET') const Padding(padding: EdgeInsets.fromLTRB(4, 6, 4, 0), child: Text('Stock comes in after the factory receives it and QC passes it.', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted))),
          _gap(),
          _dateField(),
          _gap(),
          Row(children: [Expanded(child: _officeField(fixed: true)), const SizedBox(width: 10), Expanded(child: _warehouseField())]),
          _gap(),
          _salesForceField(),
          _gap(6),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _more = !_more),
              icon: Icon(_more ? Icons.expand_less_rounded : Icons.expand_more_rounded),
              label: Text(_more ? 'Fewer details' : 'Reason, references and remarks'),
            ),
          ),
          if (_more) ..._referenceFields(),
        ],
      ),
      _card(
        title: 'Items · ${d.lines.length - _removed.length}',
        children: [
          Row(children: [
            Expanded(
              child: _reasonDropdown(
                value: null,
                label: 'Return Reason',
                empty: 'Apply a reason to every item…',
                onChanged: (v) {
                  if (v == null) return;
                  setState(() {
                    for (final l in d.lines) {
                      _lineReason[l.deliveryLineId] = v;
                    }
                  });
                },
              ),
            ),
          ]),
          Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: _manageReasons, icon: const Icon(Icons.tune_rounded, size: 18), label: const Text('Manage Return Reasons'))),
          for (final l in d.lines)
            if (!_removed.contains(l.deliveryLineId)) _referencedLine(l),
          if (_removed.isNotEmpty)
            TextButton(onPressed: () => setState(_removed.clear), child: Text('Bring back ${_removed.length} removed item${_removed.length == 1 ? '' : 's'}')),
        ],
      ),
      _summary([
        ('Total Quantity', quotationQty(t0.totalQty), false),
        ('Item Total', _plain(t0.itemsTotal), false),
        ('Special Discount', _plain(t0.discountAmount), false),
        ('Return Amount', _plain(t0.totalAmount), true),
      ]),
      const Text('Prices, discounts and VAT come from the delivery. The return is saved as Pending; on approval the goods go back into the warehouse and the customer is credited.',
          textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
    ];
  }

  Widget _referencedLine(DeliveryLineForReturn l) {
    final c = _qty[l.deliveryLineId]!;
    final q = _n(c);
    final share = l.deliveredQty > 0 ? q / l.deliveredQty : 0.0;
    final net = round2(round2(l.baseAmount * share) + round2(l.vatAmount * share) + round2(l.aitAmount * share));
    final over = q > l.returnable + 1e-9;
    final actual = l.deliveredQty > 0 ? round2(l.amount / l.deliveredQty) : l.rate;
    Widget figure(String label, String value) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(fontSize: 11.5, color: AppColors.inkMuted)),
            Text(value, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.ink)),
          ]),
        );
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(color: AppColors.canvas, borderRadius: BorderRadius.circular(16), border: Border.all(color: over ? AppColors.danger : AppColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
              Text('${l.code}${l.uom == null ? '' : ' · ${l.uom}'}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
            ]),
          ),
          if (!_full)
            TextButton(
              onPressed: () => setState(() {
                _removed.add(l.deliveryLineId);
                c.clear();
              }),
              style: TextButton.styleFrom(foregroundColor: AppColors.danger, visualDensity: VisualDensity.compact),
              child: const Text('Remove'),
            ),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          figure('QTY', quotationQty(l.deliveredQty)),
          figure('Returned QTY', quotationQty(l.returnedQty)),
          figure('Remaining', quotationQty(l.returnable)),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: _full
                ? InputDecorator(decoration: salesFieldDecoration('Return QTY').copyWith(isDense: true), child: Text(c.text, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)))
                : TextField(
                    controller: c,
                    enabled: l.returnable > 0,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                    decoration: salesFieldDecoration('Return QTY').copyWith(isDense: true, errorText: over ? 'At most ${quotationQty(l.returnable)}' : null),
                    onChanged: (_) => setState(() {}),
                  ),
          ),
          const SizedBox(width: 10),
          Expanded(child: InputDecorator(decoration: salesFieldDecoration('Actual Price').copyWith(isDense: true), child: Text(_plain(actual), style: const TextStyle(fontSize: 15)))),
          const SizedBox(width: 10),
          Expanded(child: InputDecorator(decoration: salesFieldDecoration('Return Price').copyWith(isDense: true), child: Text(_plain(l.rate), style: const TextStyle(fontSize: 15)))),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            flex: 3,
            child: _reasonDropdown(
              value: _lineReason[l.deliveryLineId],
              dense: true,
              onChanged: (v) => setState(() => _lineReason[l.deliveryLineId] = v),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              const Text('Net Total', style: TextStyle(fontSize: 11.5, color: AppColors.inkMuted)),
              Text(_plain(net), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink)),
              if (l.vatPercent > 0) Text('VAT ${quotationQty(l.vatPercent)}%', style: const TextStyle(fontSize: 11.5, color: AppColors.inkMuted)),
            ]),
          ),
        ]),
      ]),
    );
  }

  // ── Without reference ──────────────────────────────────────────────────────

  List<Widget> _withoutReferenceBody() {
    final m = _masters!;
    final t0 = _totals;
    final item = _item;
    return [
      _card(
        title: 'Return Info',
        children: [
          CheckboxListTile(
            value: _includesVat,
            onChanged: (v) => setState(() => _includesVat = v ?? true),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('Price Including VAT', style: TextStyle(fontSize: 15, color: AppColors.inkSoft)),
          ),
          Row(children: [Expanded(child: _dateField()), const SizedBox(width: 10), Expanded(child: _kindField())]),
          _gap(),
          Row(children: [Expanded(child: _officeField(fixed: false)), const SizedBox(width: 10), Expanded(child: _warehouseField())]),
          if (_officeId != null && _masters!.warehouseOf(_officeId) == null)
            const Padding(padding: EdgeInsets.fromLTRB(4, 8, 4, 0), child: Text('This office has no warehouse. Add one in Configuration.', style: TextStyle(fontSize: 13, color: AppColors.danger))),
          _gap(),
          if (m.territories.isNotEmpty) ...[
            DropdownButtonFormField<String?>(
              initialValue: _territoryId,
              isExpanded: true,
              decoration: salesFieldDecoration('Territory'),
              items: [const DropdownMenuItem<String?>(value: null, child: Text('All territories')), for (final t in m.territories) DropdownMenuItem<String?>(value: t.id, child: Text(t.name, overflow: TextOverflow.ellipsis))],
              onChanged: (v) => setState(() {
                _territoryId = v;
                final name = m.territories.where((t) => t.id == v).firstOrNull?.name;
                if (v != null && _customer != null && _customer!.territory != name) _customer = null;
              }),
            ),
            _gap(),
          ],
          SalesTapField(label: 'Customer', required: true, value: _customer?.label, placeholder: 'Select Partner', icon: Icons.keyboard_arrow_down_rounded, onTap: _pickCustomer),
          _gap(),
          _text(_shipping, 'Shipping Address', max: 500, icon: Icons.place_rounded, lines: 3),
          _gap(),
          _salesForceField(),
          _gap(),
          DropdownButtonFormField<String?>(
            initialValue: _priceListId,
            isExpanded: true,
            decoration: salesFieldDecoration('Price Type'),
            items: [const DropdownMenuItem<String?>(value: null, child: Text('Default sales rate')), for (final p in m.priceLists) DropdownMenuItem<String?>(value: p.id, child: Text(p.name, overflow: TextOverflow.ellipsis))],
            onChanged: (v) => setState(() => _priceListId = v),
          ),
          _gap(),
          ..._referenceFields(),
          CheckboxListTile(
            value: _withoutInvoice,
            onChanged: (v) => setState(() => _withoutInvoice = v ?? false),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('Without Invoice', style: TextStyle(fontSize: 15, color: AppColors.inkSoft)),
            subtitle: const Text('No invoice, no VAT to give back.', style: TextStyle(fontSize: 12.5)),
          ),
        ],
      ),
      _card(
        title: 'Add Item',
        action: TextButton.icon(onPressed: _manageReasons, icon: const Icon(Icons.tune_rounded, size: 18), label: const Text('Reasons')),
        children: [
          SalesTapField(label: 'Item', required: true, value: item == null ? null : '${item.code} — ${item.name}', placeholder: 'Select/Search Item', icon: Icons.search_rounded, onTap: _customer == null || _warehouseId == null ? () => _toast('Pick a warehouse and a customer first.') : _pickItem),
          _gap(),
          Row(children: [
            Expanded(child: _text(_itemQty, 'Quantity', number: true, max: 15)),
            const SizedBox(width: 10),
            Expanded(child: InputDecorator(decoration: salesFieldDecoration('Cost Price'), child: Text(item?.costPrice == null ? '—' : _plain(item!.costPrice!), style: const TextStyle(fontSize: 15)))),
          ]),
          _gap(),
          Row(children: [
            Expanded(child: _text(_itemRate, 'Return Price', number: true, max: 15)),
            const SizedBox(width: 10),
            Expanded(
              child: _withoutInvoice
                  ? InputDecorator(decoration: salesFieldDecoration('VAT %'), child: const Text('0', style: TextStyle(fontSize: 15)))
                  : _text(_itemVat, 'VAT %', number: true, max: 6),
            ),
          ]),
          if (item != null) ...[
            _gap(6),
            Text(
              ['MRP ${item.mrp == null ? '—' : _plain(item.mrp!)}', 'TP ${_plain(item.rateFor(_priceListId))}'].join(' · '),
              style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted),
            ),
          ],
          _gap(),
          _reasonDropdown(
            value: _itemReason,
            onChanged: (v) {
              setState(() => _itemReason = v);
              if (_item case final i?) _applyReturnRate(i, v ?? '', _itemRate.text);
            },
          ),
          _gap(),
          FilledButton.icon(
            onPressed: _addItem,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add Item'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
          ),
        ],
      ),
      _card(
        title: 'Items (${_lines.length})',
        children: [
          if (_lines.isEmpty)
            const QuotationEmpty(icon: Icons.inventory_2_rounded, title: 'No item added yet', text: 'Pick a warehouse and a customer above, then add the items coming back.')
          else
            for (final (i, l) in _lines.indexed)
              () {
                final p = _prepared(l);
                return Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(border: i == _lines.length - 1 ? null : const Border(bottom: BorderSide(color: AppColors.line))),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(l.item.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                        Text(
                          [l.item.code, '${quotationQty(l.qty)} ${l.item.uom} × ${_plain(l.rate)}', if (p.vatPercent > 0) 'VAT ${quotationQty(p.vatPercent)}% (${_plain(p.vatAmount)})'].join(' · '),
                          style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft),
                        ),
                        if (l.reason != null) Text('Reason: ${l.reason}', style: const TextStyle(fontSize: 12.5, color: AppColors.warning)),
                      ]),
                    ),
                    Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text(_plain(p.amount), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink)),
                      IconButton(
                        tooltip: 'Remove',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => setState(() => _lines.removeAt(i)),
                        icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger),
                      ),
                    ]),
                  ]),
                );
              }(),
        ],
      ),
      _summary([
        ('Total Quantity', quotationQty(t0.totalQty), false),
        ('Total VAT', _plain(t0.vatAmount), false),
        ('Total (incl. VAT)', _plain(t0.itemsTotal), false),
        ('Return Amount', _plain(t0.totalAmount), true),
      ]),
    ];
  }
}

/// "Manage Return Reasons": the unit's reasons, and a field to add one for who may. Pops true when one was added.
class _ReasonsDialog extends StatefulWidget {
  const _ReasonsDialog({required this.api, required this.scope, required this.reasons, required this.mayAdd});
  final bool mayAdd;
  final SalesReturnApi api;
  final SalesScope scope;
  final List<String> reasons;

  @override
  State<_ReasonsDialog> createState() => _ReasonsDialogState();
}

class _ReasonsDialogState extends State<_ReasonsDialog> {
  final _name = TextEditingController();
  late final _reasons = [...widget.reasons];
  var _added = false, _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.addReason(widget.scope, _name.text);
      if (!mounted) return;
      setState(() {
        _reasons
          ..add(_name.text.trim())
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
        _name.clear();
        _added = true;
        _busy = false;
      });
    } on SalesException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 40),
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 14, 10, 4),
              child: Row(children: [
                const Expanded(child: Text('Return Reasons', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink))),
                IconButton(tooltip: 'Close', onPressed: () => Navigator.of(context).pop(_added), icon: const Icon(Icons.close_rounded, color: AppColors.accent, size: 28)),
              ]),
            ),
            if (widget.mayAdd) Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 8),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _name,
                    maxLength: 100,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _add(),
                    decoration: salesFieldDecoration('New reason').copyWith(counterText: '', errorText: _error),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(onPressed: _busy ? null : _add, style: FilledButton.styleFrom(minimumSize: const Size(64, 52)), child: _busy ? const SizedBox(width: 22, height: 22, child: LogoLoader(size: 22)) : const Text('Add')),
              ]),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
                children: [
                  if (_reasons.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('No reasons yet.', style: TextStyle(color: AppColors.inkMuted))),
                  for (final r in _reasons)
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                      child: Text(r, style: const TextStyle(fontSize: 15, color: AppColors.ink)),
                    ),
                ],
              ),
            ),
          ]),
        ),
      );
}
