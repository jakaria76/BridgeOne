import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/money.dart';
import '../core/theme.dart';
import '../customers/add_customer_dialog.dart';
import '../customers/customer_api.dart';
import '../widgets/animated_logo.dart';
import 'quotation_api.dart';
import 'quotation_dialogs.dart';
import 'quotation_screen.dart';
import '../widgets/page_style.dart';

/// A line being entered: the item, and the figures as typed.
class _Line {
  _Line({required this.item, required this.qty, required this.rate, this.discountPercent = 0, this.vatPercent = 0, this.aitPercent = 0, this.warranty = ''});
  final QuotationItem item;
  double qty, rate, discountPercent, vatPercent, aitPercent;
  String warranty;

  QuotationLineInput get input => QuotationLineInput(itemId: item.id, qty: qty, rate: rate, discountPercent: discountPercent, vatPercent: vatPercent, aitPercent: aitPercent, warranty: warranty);
}

/// Sales › Create Sales Quotation in three steps: the customer, the items, then a review of
/// what will be saved (offers applied) before Save. Returns the saved quotation.
class QuotationFormScreen extends StatefulWidget {
  const QuotationFormScreen({super.key, required this.api, required this.scope, this.customers});
  final QuotationApi api;
  final SalesScope scope;

  /// Saves a customer added from the form (the same login's, unless a test gives its own).
  final CustomerApi? customers;

  static Future<({String id, String number})?> open(BuildContext context, {required QuotationApi api, required SalesScope scope}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => QuotationFormScreen(api: api, scope: scope)));

  @override
  State<QuotationFormScreen> createState() => _QuotationFormScreenState();
}

class _QuotationFormScreenState extends State<QuotationFormScreen> {
  QuotationApi get _api => widget.api;
  var _step = 0;
  QuotationMasters? _masters;
  String? _error;

  late String? _officeId = widget.scope.offices.firstOrNull?.id;
  QuotationCustomer? _customer;
  late DateTime _validTill = _api.today.add(const Duration(days: QuotationApi.validityDays));
  var _includingVat = false;
  final _mobile = TextEditingController();
  final _address = TextEditingController();
  final _person = TextEditingController();
  final _contactNo = TextEditingController();
  final _remarksBody = TextEditingController();
  final _remarksFooter = TextEditingController();
  var _type = QuotationApi.types.first;
  var _terms = const <QuotationTerm>[];

  /// Set when this login may create customers: the add-customer icon shows.
  late final _customers = widget.customers ?? CustomerApi(_api.db, userId: _api.userId);
  SalesScope? _customerScope;
  final _subject = TextEditingController();
  final _reference = TextEditingController();
  final _lines = <_Line>[];

  PreparedQuotation? _preview;
  String? _previewError;
  var _busy = false;

  @override
  void initState() {
    super.initState();
    _loadMasters();
    _loadCustomerAccess();
  }

  @override
  void dispose() {
    for (final c in [_mobile, _address, _person, _contactNo, _subject, _reference, _remarksBody, _remarksFooter]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadMasters() async {
    setState(() => _error = null);
    try {
      final m = await _api.masters(widget.scope);
      if (mounted) {
        setState(() {
          _masters = m;
          _terms = m.terms;
        });
      }
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _loadCustomerAccess() async {
    try {
      final scope = await _customers.scope();
      if (mounted && scope.may('create') && scope.unit.id == widget.scope.unit.id) setState(() => _customerScope = scope);
    } on SalesException {
      // No Customer Profile access: the form works without adding customers.
    }
  }

  QuotationInput get _input => _inputWith([for (final l in _lines) l.input]);

  QuotationInput _inputWith(List<QuotationLineInput> lines) => QuotationInput(
        officeId: _officeId ?? '',
        customerId: _customer?.id ?? '',
        quotationDate: _api.today,
        validTill: _validTill,
        contactMobile: _mobile.text,
        billingAddress: _address.text,
        billingContactNo: _contactNo.text,
        billingContactPerson: _person.text,
        subject: _subject.text,
        reference: _reference.text,
        quotationType: _type,
        remarksBody: _remarksBody.text,
        remarksFooter: _remarksFooter.text,
        includingVat: _includingVat,
        terms: _terms,
        lines: lines,
      );

  QuotationTotals get _running => quotationTotals([for (final l in _lines) l.input], includingVat: _includingVat);

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _next() async {
    FocusScope.of(context).unfocus();
    if (_step == 0) {
      if (_officeId == null) return _toast('Office is required.');
      if (_customer == null) return _toast('Select a customer.');
      if (_validTill.isBefore(_api.today)) return _toast('Valid Till Date cannot be before the Create Date.');
      final head = QuotationApi.validate(_inputWith(const [QuotationLineInput(itemId: '-', qty: 1, rate: 1)]));
      if (head != null) return _toast(head);
      setState(() => _step = 1);
    } else if (_step == 1) {
      if (_lines.isEmpty) return _toast('At least one item is required in the quotation.');
      setState(() {
        _step = 2;
        _preview = null;
        _previewError = null;
      });
      await _loadPreview();
    } else {
      await _save();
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
      final p = await _api.preview(widget.scope, _input);
      if (mounted) setState(() => _preview = p);
    } on SalesException catch (e) {
      if (mounted) setState(() => _previewError = e.message);
    }
  }

  Future<void> _save() async {
    if (_busy || _preview == null) return;
    setState(() => _busy = true);
    try {
      final saved = await _api.create(widget.scope, _input);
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
        title: const Text('Discard this quotation?'),
        content: const Text('What you entered is not saved.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep editing')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Discard', style: TextStyle(color: AppColors.danger))),
        ],
      ),
    );
    return leave == true;
  }

  Future<void> _pickCustomer() async {
    final picked = await showDialog<QuotationCustomer>(context: context, builder: (_) => _CustomerPicker(api: _api, scope: widget.scope));
    if (picked != null && mounted) await _select(picked);
  }

  Future<void> _addCustomer() async {
    final office = _officeId, scope = _customerScope;
    if (scope == null) return;
    if (office == null) return _toast('Office is required.');
    final saved = await AddCustomerDialog.open(context, api: _customers, scope: scope, officeId: office);
    if (saved == null || !mounted) return;
    try {
      final customer = await _api.customer(widget.scope, saved.id);
      if (!mounted) return;
      if (customer == null) return _toast('Customer ${saved.code} is saved, but it is outside your sales area.');
      _toast('Customer ${customer.name} added and selected.');
      await _select(customer);
    } on SalesException {
      if (mounted) _toast('Customer ${saved.code} is saved. Pick it from Select Customer.');
    }
  }

  /// Puts [picked] on the quotation with its own mobile, address and billing contact.
  Future<void> _select(QuotationCustomer picked) async {
    if (picked.id == _customer?.id) return;
    setState(() {
      _customer = picked;
      _mobile.text = picked.phone ?? '';
      _address.text = picked.address ?? '';
      _person.text = picked.contactPerson ?? '';
      _contactNo.text = picked.contactNo ?? '';
    });
    // This customer's rates on the lines entered so far, as the ERP form does.
    if (_lines.isNotEmpty && _officeId != null) {
      try {
        final rates = await _api.rates(widget.scope, officeId: _officeId!, customerId: picked.id, qtyOf: {for (final l in _lines) l.item.id: l.qty});
        if (!mounted || _customer?.id != picked.id) return;
        setState(() {
          for (final l in _lines) {
            final r = rates[l.item.id]?.rate;
            if (r != null && l.discountPercent < 100) l.rate = r;
          }
        });
      } on SalesException {
        // Keep the rates typed.
      }
    }
  }

  void _shippingDetails() {
    showDialog<void>(
      context: context,
      builder: (_) => QuotationShippingDialog(api: _api, scope: widget.scope, customerId: _customer!.id, address: _address, person: _person, contactNo: _contactNo, mobile: _mobile),
    );
  }

  void _otherOptions() {
    showDialog<void>(
      context: context,
      builder: (_) => QuotationOptionsDialog(
        subject: _subject,
        reference: _reference,
        remarksBody: _remarksBody,
        remarksFooter: _remarksFooter,
        type: _type,
        terms: _terms,
        onType: (v) => _type = v,
        onTerms: (v) => _terms = v,
      ),
    );
  }

  Future<void> _pickValidTill() async {
    final picked = await showDatePicker(context: context, initialDate: _validTill, firstDate: _api.today, lastDate: DateTime(_api.today.year + 5), helpText: 'Valid Till Date');
    if (picked != null) setState(() => _validTill = picked);
  }

  Future<void> _editLine([int? index]) async {
    final masters = _masters;
    if (masters == null) return;
    final result = await showDialog<_Line>(
      context: context,
      builder: (_) => _ItemDialog(
        api: _api,
        scope: widget.scope,
        masters: masters,
        officeId: _officeId,
        customerId: _customer?.id,
        includingVat: _includingVat,
        line: index == null ? null : _lines[index],
        taken: {for (final (i, l) in _lines.indexed) if (i != index) l.item.id},
      ),
    );
    if (result == null || !mounted) return;
    setState(() => index == null ? _lines.add(result) : _lines[index] = result);
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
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
          child: PageCanvas(
            child: SafeArea(
              top: false,
              bottom: false,
              child: Column(children: [
                PageHeader(title: 'Create Sales Quotation', onBack: () => Navigator.of(context).maybePop()),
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
                              const Text('Running net total', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(taka(_step == 2 && _preview != null ? _preview!.totals.grandTotal : _running.grandTotal), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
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
                          1 => 'Review quotation',
                          _ => 'Save quotation',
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
    final offices = widget.scope.offices;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
      children: [
        if (offices.isEmpty) const QuotationProblem(text: 'You may not use any office of this business unit. Ask your administrator.'),
        if (offices.length > 1) ...[
          DropdownButtonFormField<String>(
            initialValue: _officeId,
            isExpanded: true,
            decoration: salesFieldDecoration('Office', required: true),
            items: [for (final o in offices) DropdownMenuItem(value: o.id, child: Text(o.name, overflow: TextOverflow.ellipsis))],
            onChanged: (v) => setState(() => _officeId = v),
          ),
          const SizedBox(height: 12),
        ],
        Row(children: [
          Expanded(
            child: SalesTapField(
              label: 'Select Customer',
              required: true,
              compact: true,
              value: _customer?.label,
              placeholder: 'Select Customer',
              icon: Icons.keyboard_arrow_down_rounded,
              onTap: _pickCustomer,
            ),
          ),
          if (_customerScope != null)
            IconButton(
              tooltip: 'Add Customer',
              onPressed: _addCustomer,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: const Icon(Icons.group_add_rounded, color: AppColors.accent, size: 28),
            )
          else
            const SizedBox(width: 10),
          Expanded(
            child: SalesTapField(label: 'Valid Till Date', required: true, compact: true, value: quotationDate(_validTill), icon: Icons.calendar_month_rounded, onTap: _pickValidTill),
          ),
        ]),
        if (_customer != null) ...[
          const SizedBox(height: 12),
          Material(
            color: AppColors.accentSoft,
            borderRadius: BorderRadius.circular(12),
            child: Row(children: [
              for (final (label, onTap) in [('Shipping Details', _shippingDetails), ('Other Options', _otherOptions)])
                Expanded(
                  child: TextButton(
                    onPressed: onTap,
                    style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
                    child: Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.accentStrong)),
                  ),
                ),
            ]),
          ),
        ],
        const SizedBox(height: 6),
        CheckboxListTile(
          value: _includingVat,
          onChanged: (v) => setState(() => _includingVat = v ?? false),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          title: const Text('Including VAT', style: TextStyle(fontSize: 16, color: AppColors.inkSoft)),
          subtitle: const Text('Unit prices already include VAT.', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
        ),
        const Divider(color: AppColors.line),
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
            const QuotationEmpty(icon: Icons.inventory_2_rounded, title: '', text: 'No item entry yet. Please press the add button to add items.')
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
                    amount: totals.lines[i].amount,
                    note: l.warranty.isEmpty ? null : 'Warranty: ${l.warranty}',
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
                  onTap: _lines.length >= QuotationApi.maxLines ? null : () => _editLine(),
                  child: const SizedBox(width: 64, height: 64, child: Icon(Icons.add_rounded, color: Colors.white, size: 28)),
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
    final t = p.totals;
    final names = {for (final l in p.lines) l.itemId: l.name};
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24), boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))]),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            QuotationValueCard(total: t.grandTotal),
            const SizedBox(height: 14),
            QuotationTotalsTable(subTotal: t.subTotal, discount: t.discountAmount, ait: t.aitAmount, vat: t.vatAmount, total: t.grandTotal),
          ]),
        ),
        if (p.offerDiscounts.isNotEmpty || p.lines.any((l) => l.free)) ...[
          const SizedBox(height: 12),
          QuotationCard(
            title: 'Offers applied',
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final d in p.offerDiscounts)
                SalesOfferNote(icon: Icons.local_offer_rounded, text: '${names[d.itemId] ?? 'Item'}: ${quotationQty(d.percent)}% off (${d.offerName})'),
              for (final l in p.lines.where((l) => l.free)) SalesOfferNote(icon: Icons.card_giftcard_rounded, text: '${l.name}: ${quotationQty(l.qty)} ${l.uom} free · ${l.description ?? ''}'),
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
                rate: l.rate,
                discountPercent: l.discountPercent,
                vatPercent: l.vatPercent,
                aitPercent: l.aitPercent,
                amount: t.lines[i].amount,
                free: l.free,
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
              'Valid till ${quotationDate(_validTill)}',
              for (final (label, c) in [
                ('Billing Address', _address), ('Billing Contact Person', _person), ('Billing Contact No', _contactNo), ('Mobile', _mobile), ('Subject', _subject), ('Reference', _reference),
                ('Remarks above the items', _remarksBody), ('Remarks below the items', _remarksFooter),
              ])
                if (c.text.trim().isNotEmpty) '$label: ${c.text.trim()}',
              'Type: $_type',
              _includingVat ? 'Prices include VAT' : 'Prices exclude VAT',
            ].join('\n'),
            style: const TextStyle(fontSize: 14, height: 1.5, color: AppColors.inkSoft),
          ),
        ),
        if (_terms.isNotEmpty) ...[const SizedBox(height: 12), QuotationCard(title: 'Terms & Conditions', child: QuotationTermsList(terms: _terms))],
        const SizedBox(height: 12),
        const Text('Saved as Pending: it waits for approval in the ERP before it can become a sales order.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
      ],
    );
  }
}

class SalesOfferNote extends StatelessWidget {
  const SalesOfferNote({super.key, required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 17, color: AppColors.success),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft))),
        ]),
      );
}

/// The three steps as bars with their names.
class SalesSteps extends StatelessWidget {
  const SalesSteps({super.key, required this.step, this.names = const ['Customer', 'Items', 'Review']});
  final int step;
  final List<String> names;

  @override
  Widget build(BuildContext context) => Container(
        color: Colors.white.withValues(alpha: 0.5),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
        child: Row(children: [
          for (final (i, name) in names.indexed) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  height: 6,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    color: i == step ? null : const Color(0xFFE3EAFA),
                    gradient: i == step ? const LinearGradient(colors: [Color(0xFF3B4FE0), Color(0xFF7C3AED), Color(0xFFDB2777)]) : null,
                  ),
                ),
                const SizedBox(height: 6),
                Text('${i + 1} · $name', style: TextStyle(fontSize: 13.5, fontWeight: i == step ? FontWeight.w600 : FontWeight.w400, color: i == step ? AppColors.accentStrong : AppColors.inkMuted)),
              ]),
            ),
          ],
        ]),
      );
}

class SalesPrimaryButton extends StatelessWidget {
  const SalesPrimaryButton({super.key, required this.label, required this.onPressed, this.busy = false, this.icon});
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) => Opacity(
        opacity: onPressed == null && !busy ? 0.55 : 1,
        child: DecoratedBox(
          decoration: BoxDecoration(gradient: quotationGradient, borderRadius: BorderRadius.circular(18)),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: busy ? null : onPressed,
              borderRadius: BorderRadius.circular(18),
              child: SizedBox(
                height: 52,
                child: Center(
                  child: busy
                      ? const SizedBox(width: 26, height: 26, child: LogoLoader(color: Colors.white))
                      : Row(mainAxisSize: MainAxisSize.min, children: [
                          if (icon != null) ...[Icon(icon, size: 20, color: Colors.white), const SizedBox(width: 8)],
                          Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Colors.white))),
                        ]),
                ),
              ),
            ),
          ),
        ),
      );
}

InputDecoration salesFieldDecoration(String label, {bool required = false, IconData? icon}) => InputDecoration(
      label: Text.rich(TextSpan(text: label, children: [if (required) const TextSpan(text: ' *', style: TextStyle(color: AppColors.danger))])),
      prefixIcon: icon == null ? null : Icon(icon, size: 22),
      filled: true,
      fillColor: Colors.white.withValues(alpha: 0.85),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Color(0xFFDDE6F5))),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Color(0xFFDDE6F5))),
    );

/// A field that opens a picker.
class SalesTapField extends StatelessWidget {
  const SalesTapField({super.key, required this.label, this.value, this.placeholder, required this.icon, required this.onTap, this.required = false, this.greyed = false, this.showPlaceholder = false, this.compact = false});
  final String label;
  final String? value, placeholder;
  final IconData icon;
  final VoidCallback? onTap;
  final bool required;

  /// Drawn on grey: it cannot be used yet.
  final bool greyed;

  /// The placeholder shows under the label while empty, not only the label.
  final bool showPlaceholder;

  /// Two in a row inside a card: less space at the sides, and a label of one line.
  final bool compact;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: InputDecorator(
          isEmpty: value == null,
          decoration: salesFieldDecoration(label, required: required).copyWith(suffixIcon: Icon(icon, color: onTap == null ? AppColors.inkMuted : AppColors.inkSoft), hintText: placeholder, floatingLabelBehavior: showPlaceholder ? FloatingLabelBehavior.always : null, fillColor: greyed ? const Color(0xFFE2E7F1) : null,
            label: compact ? FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text.rich(TextSpan(text: label, children: [if (required) const TextSpan(text: ' *', style: TextStyle(color: AppColors.danger))]))) : null,
            contentPadding: compact ? const EdgeInsets.fromLTRB(12, 16, 0, 16) : null,
            suffixIconConstraints: compact ? const BoxConstraints(minWidth: 38, minHeight: 48) : null,
          ),
          child: Text(value ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5, color: AppColors.ink)),
        ),
      );
}

/// Picks a customer: the first ones A–Z, or (from 3 letters) those whose name, code or phone matches.
class _CustomerPicker extends StatefulWidget {
  const _CustomerPicker({required this.api, required this.scope});
  final QuotationApi api;
  final SalesScope scope;

  @override
  State<_CustomerPicker> createState() => _CustomerPickerState();
}

class _CustomerPickerState extends State<_CustomerPicker> {
  Timer? _debounce;
  List<QuotationCustomer>? _found;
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
      final found = await widget.api.customers(widget.scope, search: term.length >= 3 ? term : '');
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
    final term = v.trim();
    if ((term.length >= 3) == (_term.length >= 3) && term.length < 3) {
      _term = term;
      return;
    }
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
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
                                child: Text(found[i].label, style: const TextStyle(fontSize: 15.5, height: 1.35, color: AppColors.ink)),
                              ),
                            ),
                          ),
          ),
        ]),
      ),
    );
  }
}

/// Add Item / Edit Item: filters, the item, its stock, quantity, rate, discount, VAT, AIT and warranty.
class _ItemDialog extends StatefulWidget {
  const _ItemDialog({required this.api, required this.scope, required this.masters, required this.officeId, required this.customerId, required this.includingVat, this.line, required this.taken});
  final QuotationApi api;
  final SalesScope scope;
  final QuotationMasters masters;
  final String? officeId, customerId;
  final bool includingVat;
  final _Line? line;
  final Set<String> taken;

  @override
  State<_ItemDialog> createState() => _ItemDialogState();
}

class _ItemDialogState extends State<_ItemDialog> {
  String? _type, _category, _subCategory;
  late QuotationItem? _item = widget.line?.item;
  double? _stock;
  var _stockLoading = false;
  late final _qty = TextEditingController(text: _num(widget.line?.qty));
  late final _rate = TextEditingController(text: _num(widget.line?.rate));
  late final _discount = TextEditingController(text: _num(widget.line?.discountPercent, zeroEmpty: true));
  late final _vat = TextEditingController(text: _num(widget.line?.vatPercent, zeroEmpty: true));
  late final _ait = TextEditingController(text: _num(widget.line?.aitPercent, zeroEmpty: true));
  late final _warranty = TextEditingController(text: widget.line?.warranty ?? '');
  String? _error;

  static String _num(double? v, {bool zeroEmpty = false}) => v == null || (zeroEmpty && v == 0) ? '' : quotationQty(v);

  @override
  void initState() {
    super.initState();
    if (_item != null) _loadStock(_item!);
  }

  @override
  void dispose() {
    for (final c in [_qty, _rate, _discount, _vat, _ait, _warranty]) {
      c.dispose();
    }
    super.dispose();
  }

  List<QuotationItem> get _matching => [
        for (final i in widget.masters.items)
          if ((_type == null || i.itemType == _type) && (_category == null || i.category == _category) && (_subCategory == null || i.subCategory == _subCategory)) i,
      ];

  Future<void> _loadStock(QuotationItem item) async {
    final office = widget.officeId;
    if (office == null || widget.scope.hideStock) return;
    setState(() => _stockLoading = true);
    try {
      final s = await widget.api.stock(widget.scope, office, item.id);
      if (mounted && _item?.id == item.id) setState(() => _stock = s);
    } on SalesException {
      if (mounted) setState(() => _stock = null);
    } finally {
      if (mounted) setState(() => _stockLoading = false);
    }
  }

  Future<void> _pickItem() async {
    final picked = await showDialog<QuotationItem>(context: context, builder: (_) => SalesItemPicker(items: _matching, taken: widget.taken));
    if (picked == null || !mounted) return;
    setState(() {
      _item = picked;
      _stock = null;
      _error = null;
      _rate.text = picked.salesRate > 0 ? quotationQty(picked.salesRate) : '';
      _vat.text = picked.vatPercent > 0 ? quotationQty(picked.vatPercent) : '';
    });
    _loadStock(picked);
    // The customer's Sales Config rate replaces the sales rate unless one was typed.
    final office = widget.officeId, customer = widget.customerId;
    if (office == null || customer == null) return;
    final shown = _rate.text;
    try {
      final rates = await widget.api.rates(widget.scope, officeId: office, customerId: customer, qtyOf: {picked.id: double.tryParse(_qty.text) ?? 0});
      final r = rates[picked.id]?.rate;
      if (mounted && r != null && _item?.id == picked.id && _rate.text == shown) setState(() => _rate.text = quotationQty(r));
    } on SalesException {
      // Keep the item's sales rate.
    }
  }

  void _submit() {
    final item = _item;
    if (item == null) return setState(() => _error = 'Choose the item from the list.');
    if (widget.taken.contains(item.id)) return setState(() => _error = 'This item is already in the quotation; change its quantity there.');
    double n(TextEditingController c) => double.tryParse(c.text.trim()) ?? (c.text.trim().isEmpty ? 0 : double.nan);
    final line = _Line(item: item, qty: n(_qty), rate: n(_rate), discountPercent: n(_discount), vatPercent: n(_vat), aitPercent: n(_ait), warranty: _warranty.text.trim());
    for (final (label, v) in [('Quantity', line.qty), ('Rate', line.rate), ('Discount %', line.discountPercent), ('VAT %', line.vatPercent), ('AIT %', line.aitPercent)]) {
      if (v.isNaN) return setState(() => _error = '$label must be a number.');
    }
    final invalid = QuotationApi.validateLine(line.input);
    if (invalid != null) return setState(() => _error = invalid);
    Navigator.of(context).pop(line);
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.masters;
    final subs = [for (final s in m.subCategories) if (_category == null || s.parent == _category) s];
    InputDecoration deco(String label, {bool required = false, IconData? icon}) => salesFieldDecoration(label, required: required, icon: icon).copyWith(isDense: true);
    Widget numberField(TextEditingController c, String label, IconData icon, {bool required = false}) => TextField(
          controller: c,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
          decoration: deco(label, required: required, icon: icon),
          onChanged: (_) => _error == null ? null : setState(() => _error = null),
        );
    Widget dropdown(String label, String? value, List<(String?, String)> options, ValueChanged<String?> onChanged) => DropdownButtonFormField<String?>(
          initialValue: value,
          isExpanded: true,
          decoration: deco(label),
          items: [for (final (v, t) in options) DropdownMenuItem<String?>(value: v, child: Text(t, overflow: TextOverflow.ellipsis))],
          onChanged: onChanged,
        );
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
              Expanded(
                child: dropdown('Item Type', _type, [(null, 'All'), for (final t in m.itemTypes) (t, t)], (v) => setState(() => _type = v)),
              ),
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
              Expanded(
                child: dropdown('Item Sub Category', _subCategory, [(null, 'All'), for (final s in subs) (s.id, s.name)], (v) => setState(() => _subCategory = v)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SalesTapField(label: 'Select Item', required: true, value: _item == null ? null : '${_item!.code} - ${_item!.name}', icon: Icons.keyboard_arrow_down_rounded, onTap: _pickItem),
              ),
            ]),
          ] else
            SalesTapField(label: 'Item', value: '${_item!.code} - ${_item!.name}', icon: Icons.lock_outline_rounded, onTap: null),
          if (_item != null && !widget.scope.hideStock && widget.officeId != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
              child: Text(
                _stockLoading ? 'Current Stock Quantity : …' : 'Current Stock Quantity : ${_stock == null ? '-' : '${quotationQty(_stock!)} ${_item!.uom}'}',
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.accentStrong),
              ),
            ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: numberField(_qty, 'Quantity', Icons.grid_view_rounded, required: true)),
            const SizedBox(width: 10),
            Expanded(child: numberField(_rate, 'Rate (BDT)', Icons.payments_outlined, required: true)),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: numberField(_discount, 'Discount (%)', Icons.percent_rounded)),
            const SizedBox(width: 10),
            Expanded(child: numberField(_vat, widget.includingVat ? 'VAT (%) incl.' : 'VAT (%)', Icons.receipt_long_rounded)),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: numberField(_ait, 'AIT (%)', Icons.account_balance_outlined)),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(controller: _warranty, maxLength: 100, decoration: deco('Warranty', icon: Icons.verified_user_outlined).copyWith(counterText: '')),
            ),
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

/// Picks an item from those the filters allow; typing narrows by code or name.
class SalesItemPicker extends StatefulWidget {
  const SalesItemPicker({super.key, required this.items, required this.taken});
  final List<QuotationItem> items;
  final Set<String> taken;

  @override
  State<SalesItemPicker> createState() => _SalesItemPickerState();
}

class _SalesItemPickerState extends State<SalesItemPicker> {
  var _term = '';

  @override
  Widget build(BuildContext context) {
    final t = _term.toLowerCase();
    final found = [for (final i in widget.items) if (t.isEmpty || i.code.toLowerCase().contains(t) || i.name.toLowerCase().contains(t)) i];
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 40),
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
        child: Column(children: [
          TextField(
            autofocus: true,
            onChanged: (v) => setState(() => _term = v.trim()),
            decoration: InputDecoration(
              hintText: 'Search item by code or name',
              prefixIcon: const Icon(Icons.search_rounded),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Color(0xFFCFE0EA))),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Color(0xFFCFE0EA))),
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: found.isEmpty
                ? const Center(child: Text('No item found for these filters', style: TextStyle(color: AppColors.inkMuted)))
                : ListView.separated(
                    itemCount: found.length,
                    separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.line),
                    itemBuilder: (_, i) {
                      final item = found[i];
                      final taken = widget.taken.contains(item.id);
                      return InkWell(
                        onTap: taken ? null : () => Navigator.of(context).pop(item),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 11),
                          child: Row(children: [
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(item.name, style: TextStyle(fontSize: 15, color: taken ? AppColors.inkMuted : AppColors.ink)),
                                Text('${item.code} · ${item.uom}${item.salesRate > 0 ? ' · ${taka(item.salesRate)}' : ''}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                              ]),
                            ),
                            if (taken) const Text('Added', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                          ]),
                        ),
                      );
                    },
                  ),
          ),
        ]),
      ),
    );
  }
}
