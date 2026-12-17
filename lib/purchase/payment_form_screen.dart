import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart';
import '../widgets/animated_logo.dart';
import 'payment_api.dart';
import 'po_form_screen.dart' show PurchasePickSheet;

String _n(double v) => taka(v).replaceFirst('৳ ', '');
String _plain(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);
double _num(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;
double _r2(double v) => (v * 100).roundToDouble() / 100;

/// What the forms return: how many payments were saved and how many wait for approval.
typedef PaymentResult = ({List<String> numbers, int pending});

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

Widget _field(TextEditingController c, String label, {int max = 100, bool number = false, VoidCallback? changed, String? suffix}) => TextField(
      controller: c,
      maxLength: max,
      keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : null,
      inputFormatters: number ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))] : null,
      onChanged: changed == null ? null : (_) => changed(),
      decoration: salesFieldDecoration(label).copyWith(counterText: '', suffixText: suffix),
    );

Widget _sumRow(String label, String value, {bool bold = false}) => Row(children: [
      Expanded(child: Text(label, style: TextStyle(fontSize: 15, color: bold ? AppColors.ink : AppColors.inkSoft, fontWeight: bold ? FontWeight.w600 : FontWeight.w400))),
      Text(value, style: TextStyle(fontSize: bold ? 17 : 15, fontWeight: bold ? FontWeight.w700 : FontWeight.w600, color: AppColors.ink)),
    ]);

Widget _bottomBar(BuildContext context, String label, double amount, String button, bool busy, VoidCallback? onPressed) => Container(
      padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + MediaQuery.paddingOf(context).bottom),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), border: const Border(top: BorderSide(color: Colors.white))),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(label, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
            FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(_n(amount), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
          ]),
        ),
        SizedBox(width: 190, child: SalesPrimaryButton(label: button, busy: busy, onPressed: onPressed)),
      ]),
    );

Scaffold _scaffold(String title, Widget body, Widget bottom) => Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(bottom: false, child: Column(children: [QuotationHeader(title: title), Expanded(child: body), bottom])),
        ),
      ),
    );

Future<T?> _pickFrom<T>(BuildContext context, String title, List<(T, String, String?)> options) => showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => PurchasePickSheet<T>(title: title, options: options),
    );

void _toast(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));

enum PaymentMode { grn, advance, invoice }

/// Payment by GRN (several receipts of a supplier at once), Advance Payment, and the payment of one
/// receipt or bill (Pay on the Due List / Pending Bill) — the ERP's PaymentByGrnView, advance and
/// quick-pay forms. Each line is one supplier payment.
class PaymentFormScreen extends StatefulWidget {
  const PaymentFormScreen({super.key, required this.api, required this.scope, required this.options, required this.mode, this.invoice});
  final SupplierPaymentApi api;
  final SalesScope scope;
  final PaymentOptions options;
  final PaymentMode mode;
  final SupplierInvoice? invoice;

  static Future<PaymentResult?> open(BuildContext context, {required SupplierPaymentApi api, required SalesScope scope, required PaymentOptions options, required PaymentMode mode, SupplierInvoice? invoice}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => PaymentFormScreen(api: api, scope: scope, options: options, mode: mode, invoice: invoice)));

  @override
  State<PaymentFormScreen> createState() => _PaymentFormScreenState();
}

class _PaymentFormScreenState extends State<PaymentFormScreen> {
  late DateTime _date = widget.api.today;
  late String? _officeId = widget.invoice?.officeId ?? widget.options.offices.firstOrNull?.id;
  var _method = 'CASH';
  late String? _cashId = widget.options.cashAccounts.firstOrNull?.id;
  String? _bankId;
  late String? _supplierId = widget.invoice?.supplierId;
  final _reference = TextEditingController(), _remarks = TextEditingController(), _amount = TextEditingController();
  var _busy = false;

  // Payment by GRN.
  List<SupplierInvoice>? _open;
  SupplierInvoice? _grn;
  var _all = false;
  final _queue = <({SupplierInvoice grn, double amount})>[];

  @override
  void initState() {
    super.initState();
    final i = widget.invoice;
    if (i != null) _amount.text = _plain(i.due);
    if (widget.mode == PaymentMode.grn && _supplierId != null) _loadOpen();
  }

  @override
  void dispose() {
    for (final c in [_reference, _remarks, _amount]) {
      c.dispose();
    }
    super.dispose();
  }

  String get _title => switch (widget.mode) { PaymentMode.grn => 'Payment by GRN', PaymentMode.advance => 'Advance Payment', PaymentMode.invoice => 'Pay ${widget.invoice!.billNumber ?? widget.invoice!.grnNumber ?? widget.invoice!.number}' };

  double get _total => widget.mode == PaymentMode.grn ? _r2(_queue.fold(0.0, (s, l) => s + l.amount)) : _r2(_num(_amount));

  Future<void> _loadOpen() async {
    setState(() => _open = null);
    try {
      final inv = await widget.api.invoices(widget.scope, supplierId: _supplierId);
      if (mounted) setState(() => _open = [for (final i in inv.invoices) if (i.receiptId != null && i.payable) i]);
    } on SalesException catch (e) {
      if (mounted) _toast(context, e.message);
    }
  }

  Future<void> _pickSupplier() async {
    final id = await _pickFrom<String>(context, 'Supplier', [for (final s in widget.options.suppliers) (s.id, s.name, [s.code, ?s.phone].where((x) => x.isNotEmpty).join(' · '))]);
    if (id == null || id == _supplierId || !mounted) return;
    if (_queue.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Change supplier?'),
          content: const Text('The GRN lines added so far are removed.'),
          actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Change'))],
        ),
      );
      if (ok != true) return;
    }
    setState(() {
      _supplierId = id;
      _grn = null;
      _queue.clear();
      _amount.clear();
    });
    if (widget.mode == PaymentMode.grn) await _loadOpen();
  }

  Future<void> _pickGrn() async {
    if (_supplierId == null) return _toast(context, 'Select the supplier first.');
    final queued = {for (final q in _queue) q.grn.key};
    final open = [for (final i in _open ?? const <SupplierInvoice>[]) if (!queued.contains(i.key)) i];
    if (_open == null) return _toast(context, 'Loading the GRNs…');
    if (open.isEmpty) return _toast(context, 'No GRN of this supplier has anything due.');
    final key = await _pickFrom<String>(context, 'GRN', [for (final i in open) (i.key, '${i.grnNumber} · due ${_n(i.due)}', '${orderDate(i.date)}${i.poNumber == null ? '' : ' · ${i.poNumber}'} · total ${_n(i.total)}')]);
    if (key == null) return;
    final g = open.firstWhere((i) => i.key == key);
    setState(() {
      _grn = g;
      if (_all || _amount.text.trim().isEmpty) _amount.text = _plain(g.due);
    });
  }

  void _addLine() {
    FocusScope.of(context).unfocus();
    final g = _grn;
    if (g == null) return _toast(context, 'Select a GRN first.');
    final a = _r2(_num(_amount));
    if (!(a > 0)) return _toast(context, 'Enter a payment amount greater than 0.');
    if (a > g.due + 0.01) return _toast(context, 'Payment (${_n(a)}) cannot exceed GRN due (${_n(g.due)}).');
    setState(() {
      _queue.add((grn: g, amount: a));
      _grn = null;
      _all = false;
      _amount.clear();
    });
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (_busy) return;
    final office = _officeId;
    if (office == null) return _toast(context, 'Office is required.');
    if (_method == 'CASH' && _cashId == null && widget.options.cashAccounts.isNotEmpty) return _toast(context, 'Select Cash Type.');
    if (_method != 'CASH' && _bankId == null && widget.options.bankAccounts.isNotEmpty) return _toast(context, 'Select a Bank Account.');
    if (_method == 'CHEQUE' && _reference.text.trim().isEmpty) return _toast(context, 'Enter the cheque number.');
    if (_supplierId == null) return _toast(context, 'Select the supplier being paid.');
    final lines = switch (widget.mode) {
      PaymentMode.grn => [for (final q in _queue) (receipt: q.grn.receiptId, bill: null as String?, amount: q.amount, label: q.grn.grnNumber!)],
      PaymentMode.advance => [(receipt: null as String?, bill: null as String?, amount: _r2(_num(_amount)), label: 'Advance')],
      PaymentMode.invoice => [
          (
            receipt: widget.invoice!.receiptId,
            bill: widget.invoice!.receiptId == null ? widget.invoice!.billId : null,
            amount: _r2(_num(_amount)),
            label: widget.invoice!.number,
          ),
        ],
    };
    if (lines.isEmpty) return _toast(context, 'Add at least one GRN line before saving.');
    if (lines.any((l) => !(l.amount > 0))) return _toast(context, 'Enter a payment amount greater than 0.');
    if (widget.mode == PaymentMode.invoice && lines.first.amount > widget.invoice!.due + 0.005) return _toast(context, 'Only ${_n(widget.invoice!.due)} is due on ${widget.invoice!.number}.');
    final officeName = widget.options.offices.firstWhere((o) => o.id == office).name;
    final account = _method == 'CASH'
        ? widget.options.cashAccounts.where((a) => a.id == _cashId).map((a) => 'Cash: ${a.name}').firstOrNull
        : widget.options.bankAccounts.where((b) => b.id == _bankId).map((b) => 'Bank: ${b.bank} (${b.number})').firstOrNull;
    setState(() => _busy = true);
    final numbers = <String>[];
    var pending = 0;
    try {
      for (final l in lines) {
        final narration = ['Office: $officeName', ?account, _remarks.text.trim()].where((s) => s.isNotEmpty).join(' | ');
        final r = await widget.api.pay(
          widget.scope,
          supplierId: _supplierId!,
          receiptId: l.receipt,
          billId: l.bill,
          officeId: office,
          method: _method,
          cashAccountId: _method == 'CASH' ? _cashId : null,
          bankAccountId: _method == 'CASH' ? null : _bankId,
          amount: l.amount,
          date: _date,
          reference: _reference.text,
          narration: narration.isEmpty ? 'Payment for ${l.label}' : narration,
          advance: widget.mode == PaymentMode.advance,
        );
        numbers.add(r.number);
        if (r.status == 'DRAFT') pending++;
      }
      if (mounted) Navigator.pop<PaymentResult>(context, (numbers: numbers, pending: pending));
    } on SalesException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      // Lines saved before the failure stay saved; say which.
      _toast(context, numbers.isEmpty ? e.message : '${numbers.join(', ')} saved. Then: ${e.message}');
      if (numbers.isNotEmpty) {
        setState(() => _queue.removeRange(0, numbers.length));
      }
    }
  }

  Widget _drop(String label, String? value, List<(String, String)> items, ValueChanged<String?> onChanged, {String? hint}) => DropdownButtonFormField<String>(
        initialValue: items.any((i) => i.$1 == value) ? value : null,
        isExpanded: true,
        decoration: salesFieldDecoration(label),
        hint: hint == null ? null : Text(hint),
        items: [for (final (v, t) in items) DropdownMenuItem(value: v, child: Text(t, overflow: TextOverflow.ellipsis))],
        onChanged: onChanged,
      );

  @override
  Widget build(BuildContext context) {
    final o = widget.options;
    final inv = widget.invoice;
    final supplier = o.suppliers.where((s) => s.id == _supplierId).firstOrNull?.name ?? inv?.supplier;
    return _scaffold(
      _title,
      ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
        if (inv != null) ...[
          _card(inv.billNumber ?? inv.grnNumber ?? inv.number, [
            Text(
              [
                inv.supplier,
                if (inv.grnNumber != null) '${inv.grnNumber}${inv.poNumber == null ? '' : ' · ${inv.poNumber}'}' else 'Ad-hoc bill',
                'Date ${orderDate(inv.date)} · Due ${orderDate(inv.dueDate)}',
                'Total ${_n(inv.total)} · Paid ${_n(inv.paid)} · Due ${_n(inv.due)}',
              ].join('\n'),
              style: const TextStyle(fontSize: 15, height: 1.45, color: AppColors.inkSoft),
            ),
          ]),
          const SizedBox(height: 16),
        ],
        _card('Payment Info', [
          SalesTapField(
            label: 'Payment Date',
            value: orderDate(_date),
            icon: Icons.calendar_month_rounded,
            onTap: () async {
              final p = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(widget.api.today.year - 1), lastDate: widget.api.today, helpText: 'Payment Date');
              if (p != null) setState(() => _date = p);
            },
          ),
          _drop('Office', _officeId, [for (final x in o.offices) (x.id, x.name)], (v) => setState(() => _officeId = v), hint: 'Select Office'),
          if (inv == null) SalesTapField(label: 'Supplier', value: supplier, placeholder: 'Select Supplier', icon: Icons.keyboard_arrow_down_rounded, required: true, onTap: _pickSupplier),
          _drop('Payment Mode', _method, const [('CASH', 'Cash'), ('BANK', 'Bank'), ('CHEQUE', 'Cheque'), ('ONLINE', 'Online')], (v) => setState(() => _method = v ?? 'CASH')),
          if (_method == 'CASH')
            _drop('Cash Type', _cashId, [for (final a in o.cashAccounts) (a.id, '${a.code} - ${a.name}')], (v) => setState(() => _cashId = v), hint: 'Select Cash Account')
          else
            _drop('Bank Account', _bankId, [for (final b in o.bankAccounts) (b.id, '${b.bank} (${b.number})')], (v) => setState(() => _bankId = v), hint: o.bankAccounts.isEmpty ? 'No bank account' : 'Select Bank Account'),
          if (_method != 'CASH' && _bankId != null)
            Text('Balance: ${_n(o.bankAccounts.firstWhere((b) => b.id == _bankId).balance)}', style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
          _field(_reference, _method == 'CHEQUE' ? 'Cheque Number' : 'Money Receipt No'),
          _field(_remarks, 'Remarks', max: 300),
        ]),
        const SizedBox(height: 16),
        if (widget.mode == PaymentMode.grn) ...[
          _card('Add GRN', [
            SalesTapField(
              label: 'GRN',
              value: _grn == null ? null : '${_grn!.grnNumber} · due ${_n(_grn!.due)}',
              placeholder: _supplierId == null ? 'Select the supplier first' : (_open == null ? 'Loading…' : 'Select GRN'),
              icon: Icons.keyboard_arrow_down_rounded,
              onTap: _pickGrn,
            ),
            if (_supplierId != null && _open == null) const Center(child: SizedBox(width: 32, height: 32, child: LogoLoader(size: 32, wait: false))),
            InkWell(
              onTap: () => setState(() {
                _all = !_all;
                if (_all && _grn != null) _amount.text = _plain(_grn!.due);
              }),
              child: Row(children: [
                Checkbox(
                  value: _all,
                  onChanged: (v) => setState(() {
                    _all = v ?? false;
                    if (_all && _grn != null) _amount.text = _plain(_grn!.due);
                  }),
                ),
                const Text('Pay full due', style: TextStyle(fontSize: 15.5, color: AppColors.ink)),
              ]),
            ),
            _field(_amount, 'Payment Amount', max: 14, number: true, changed: () => setState(() {})),
            Material(
              color: Colors.white.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(18),
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: _addLine,
                child: const SizedBox(height: 56, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(Icons.add_rounded, color: AppColors.ink), SizedBox(width: 10), Text('Add GRN', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w500, color: AppColors.ink))])),
              ),
            ),
          ]),
          const SizedBox(height: 16),
          _card('GRN Lines (${_queue.length})', [
            if (_queue.isEmpty) const QuotationEmpty(icon: Icons.local_shipping_rounded, title: 'No GRN yet', text: 'Pick a GRN above and add the amount to pay.'),
            for (final (k, l) in _queue.indexed)
              Container(
                padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(16)),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${k + 1}  ${l.grn.grnNumber}', style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                      Text('${orderDate(l.grn.date)} · due ${_n(l.grn.due)}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                    ]),
                  ),
                  Text(_n(l.amount), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                  IconButton(tooltip: 'Remove', onPressed: () => setState(() => _queue.removeAt(k)), icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger)),
                ]),
              ),
          ]),
        ] else
          _card('Amount', [
            _field(_amount, widget.mode == PaymentMode.advance ? 'Advance Amount' : 'Payment Amount', max: 14, number: true, changed: () => setState(() {})),
            if (inv != null)
              Row(children: [
                Expanded(child: Text('Due ${_n(inv.due)}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft))),
                TextButton(onPressed: () => setState(() => _amount.text = _plain(inv.due)), child: const Text('Pay full due')),
              ]),
            if (widget.mode == PaymentMode.advance)
              const Text('An advance is paid before goods or bills; it settles the supplier\'s oldest dues as they come.', style: TextStyle(fontSize: 13, color: AppColors.inkMuted)),
          ]),
        const SizedBox(height: 16),
        _card('Summary', [
          if (widget.mode == PaymentMode.grn) _sumRow('GRN Lines', '${_queue.length}'),
          _sumRow('Payment Amount', _n(_total), bold: true),
        ]),
      ]),
      _bottomBar(context, 'Payment Amount', _total, widget.mode == PaymentMode.advance ? 'Pay Advance' : 'Pay', _busy, _busy ? null : _save),
    );
  }
}

const _deductions = ['Deduction', 'Adjustment', 'VDS', 'TDS', 'VAT', 'SD'];

/// Create Bill (the ERP's createSupplierBill): the supplier's invoice for its goods receives, or an
/// ad-hoc bill (service, utility). A GRN bill's amount is the GRN's, which already made it payable,
/// so deductions are written on the bill; an ad-hoc bill is booked at its net payable. Bills wait
/// for approval before they are paid.
class BillFormScreen extends StatefulWidget {
  const BillFormScreen({super.key, required this.api, required this.scope, required this.options, this.supplierId});
  final SupplierPaymentApi api;
  final SalesScope scope;
  final PaymentOptions options;
  final String? supplierId;

  static Future<String?> open(BuildContext context, {required SupplierPaymentApi api, required SalesScope scope, required PaymentOptions options, String? supplierId}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => BillFormScreen(api: api, scope: scope, options: options, supplierId: supplierId)));

  @override
  State<BillFormScreen> createState() => _BillFormScreenState();
}

class _BillFormScreenState extends State<BillFormScreen> {
  late String? _supplierId = widget.supplierId;
  late DateTime _billDate = widget.api.today;
  late DateTime _payDate = widget.api.today;
  final _number = TextEditingController(), _vatChallan = TextEditingController(), _remarks = TextEditingController(), _amount = TextEditingController();
  final _cuts = {for (final d in _deductions) d: TextEditingController()};
  var _adhoc = false;
  List<SupplierInvoice>? _grns;
  String? _error;
  final _picked = <String>{};
  var _busy = false;

  @override
  void initState() {
    super.initState();
    if (_supplierId != null) _load();
  }

  @override
  void dispose() {
    for (final c in [_number, _vatChallan, _remarks, _amount, ..._cuts.values]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _grns = null;
      _error = null;
      _picked.clear();
    });
    try {
      final inv = await widget.api.invoices(widget.scope, supplierId: _supplierId);
      // Goods receives without a bill yet, oldest first.
      if (mounted) setState(() => _grns = [for (final i in inv.invoices) if (i.receiptId != null && i.billId == null) i]..sort((a, b) => a.date.compareTo(b.date)));
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _pickSupplier() async {
    final id = await _pickFrom<String>(context, 'Supplier', [for (final s in widget.options.suppliers) (s.id, s.name, [s.code, ?s.phone].where((x) => x.isNotEmpty).join(' · '))]);
    if (id == null || id == _supplierId) return;
    setState(() => _supplierId = id);
    await _load();
  }

  List<SupplierInvoice> get _selected => [for (final g in _grns ?? const <SupplierInvoice>[]) if (_picked.contains(g.key)) g];
  double get _grnTotal => _r2(_selected.fold(0.0, (s, g) => s + g.total));
  double get _gross => _adhoc ? _r2(_num(_amount)) : _grnTotal;
  double get _deducted => _r2(_cuts.values.fold(0.0, (s, c) => s + _num(c)));
  double get _net => _r2(_gross - _deducted);

  String? _check() {
    if (_supplierId == null) return 'Select the supplier.';
    if (_number.text.trim().isEmpty) return "Enter the supplier's bill / invoice number.";
    if (_payDate.isBefore(_billDate)) return 'The tentative pay date is before the bill date.';
    if (!_adhoc && _selected.isEmpty) return 'Tick at least one goods receive, or make it an ad-hoc bill.';
    if (_adhoc && !(_gross > 0)) return 'Enter the bill amount.';
    if (_deducted > _gross + 0.005) return 'The deductions (${_n(_deducted)}) are more than the bill (${_n(_gross)}).';
    if (_adhoc && !(_net > 0)) return 'The net payable must be greater than 0.';
    return null;
  }

  String get _notes {
    final cuts = [for (final d in _deductions) if (_num(_cuts[d]!) > 0) '$d ${_plain(_num(_cuts[d]!))}'];
    return [
      _remarks.text.trim(),
      if (_vatChallan.text.trim().isNotEmpty) 'VAT Challan: ${_vatChallan.text.trim()}',
      if (cuts.isNotEmpty) 'Deductions: ${cuts.join(', ')}${_adhoc ? '' : ' (net payable ${_plain(_net)})'}',
      if (_adhoc && cuts.isNotEmpty) 'Gross ${_plain(_gross)}',
    ].where((s) => s.isNotEmpty).join(' | ');
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    final error = _check();
    if (error != null) return _toast(context, error);
    setState(() => _busy = true);
    try {
      if (_adhoc) {
        final no = await widget.api.createBill(widget.scope, supplierId: _supplierId!, number: _number.text, amount: _net, billDate: _billDate, dueDate: _payDate, remarks: _notes);
        if (mounted) Navigator.pop(context, no);
      } else {
        final numbers = await widget.api.createReceiptBills(widget.scope, supplierId: _supplierId!, receiptIds: [for (final g in _selected) g.receiptId!], number: _number.text, billDate: _billDate, dueDate: _payDate, remarks: _notes);
        if (mounted) Navigator.pop(context, numbers.join(', '));
      }
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast(context, e.message);
      }
    }
  }

  Widget _date(String label, DateTime v, ValueChanged<DateTime> set) => SalesTapField(
        label: label,
        value: orderDate(v),
        icon: Icons.calendar_month_rounded,
        onTap: () async {
          final p = await showDatePicker(context: context, initialDate: v, firstDate: DateTime(widget.api.today.year - 1), lastDate: DateTime(widget.api.today.year + 2), helpText: label);
          if (p != null) setState(() => set(p));
        },
      );

  @override
  Widget build(BuildContext context) {
    final o = widget.options;
    final grns = _grns;
    final all = grns != null && grns.isNotEmpty && _picked.length == grns.length;
    return _scaffold(
      'Create Bill',
      ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
        _card('Bill Info', [
          SalesTapField(label: 'Supplier', value: o.suppliers.where((s) => s.id == _supplierId).firstOrNull?.name, placeholder: 'Select Supplier', icon: Icons.keyboard_arrow_down_rounded, required: true, onTap: _pickSupplier),
          _field(_number, 'Bill No', max: 94),
          _date('Bill Date', _billDate, (v) {
            _billDate = v;
            if (_payDate.isBefore(v)) _payDate = v;
          }),
          _date('Tentative Pay Date', _payDate, (v) => _payDate = v),
          if (_payDate.isAfter(_billDate)) Text('Credit: ${_payDate.difference(_billDate).inDays} days', style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
          _field(_vatChallan, 'VAT Challan No'),
          _field(_remarks, 'Remarks', max: 300),
        ]),
        const SizedBox(height: 16),
        _card(
          _adhoc ? 'Ad-hoc Bill' : 'Goods Receives (${_picked.length}/${grns?.length ?? 0})',
          trailing: TextButton(onPressed: () => setState(() => _adhoc = !_adhoc), child: Text(_adhoc ? 'Use goods receives' : 'Ad-hoc bill')),
          [
            if (_adhoc) ...[
              _field(_amount, 'Bill Amount', max: 14, number: true, changed: () => setState(() {})),
              const Text('A bill without goods receive (service, utility): its net payable adds to what is owed to the supplier.', style: TextStyle(fontSize: 13, color: AppColors.inkMuted)),
            ] else if (_supplierId == null)
              const QuotationEmpty(icon: Icons.inbox_rounded, title: 'Pick a supplier first', text: 'Choose a supplier to see the receives you can bill.')
            else if (_error != null)
              QuotationProblem(text: _error!, onRetry: _load)
            else if (grns == null)
              const Padding(padding: EdgeInsets.all(20), child: Center(child: LogoLoader()))
            else if (grns.isEmpty)
              const QuotationEmpty(icon: Icons.check_circle_rounded, title: 'Nothing to bill', text: 'Every goods receive of this supplier already has a bill.')
            else ...[
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => setState(() {
                    if (all) {
                      _picked.clear();
                    } else {
                      _picked.addAll([for (final g in grns) g.key]);
                    }
                  }),
                  child: Text(all ? 'Clear' : 'Select all'),
                ),
              ),
              for (final g in grns) _grnTile(g),
              if (_picked.length > 1) Text('Each goods receive gets its own bill: ${_number.text.trim().isEmpty ? 'BillNo' : _number.text.trim()}/1 … /${_picked.length}.', style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
            ],
          ],
        ),
        const SizedBox(height: 16),
        _card('Deductions', [
          for (final d in _deductions) _field(_cuts[d]!, d, max: 14, number: true, changed: () => setState(() {})),
          _sumRow(_adhoc ? 'Bill Amount' : 'Goods Receive Total', _n(_gross)),
          if (_deducted > 0) _sumRow('Deductions', '- ${_n(_deducted)}'),
          _sumRow('Net Payable', _n(_net), bold: true),
          if (!_adhoc && _deducted > 0)
            const Text(
              'The goods receives already made their value payable (the ERP keeps a GRN bill at the GRN amount), so the deductions are written on the bill; settle them when paying.',
              style: TextStyle(fontSize: 12.5, color: Color(0xFFB45309)),
            ),
          const Text('The bill waits for approval before it can be paid.', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
        ]),
      ]),
      _bottomBar(context, 'Net Payable', _net, 'Create Bill', _busy, _busy ? null : _save),
    );
  }

  Widget _grnTile(SupplierInvoice g) {
    final on = _picked.contains(g.key);
    return InkWell(
      onTap: () => setState(() => on ? _picked.remove(g.key) : _picked.add(g.key)),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.fromLTRB(4, 6, 12, 8),
        decoration: BoxDecoration(
          color: on ? const Color(0xFFEFF3FF) : Colors.white.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: on ? AppColors.accent.withValues(alpha: 0.5) : Colors.transparent),
        ),
        child: Row(children: [
          Checkbox(value: on, onChanged: (v) => setState(() => v == true ? _picked.add(g.key) : _picked.remove(g.key))),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(g.grnNumber!, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink)),
              Text([orderDate(g.date), ?g.poNumber].join(' · '), style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
              Text('Due ${_n(g.due)}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
            ]),
          ),
          Text(_n(g.total), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink)),
        ]),
      ),
    );
  }
}

const _payFrom = [('CASH', 'Cash in Hand'), ('BANK', 'Bank'), ('CHEQUE', 'Cheque'), ('ONLINE', 'Online Transfer')];

/// Payment by GRN (the ERP's PaymentByGrnView): a supplier's open goods receives, ticked and paid
/// together — one supplier payment per receive, all saved at once after Review Payment.
class GrnPaymentScreen extends StatefulWidget {
  const GrnPaymentScreen({super.key, required this.api, required this.scope, required this.options, this.supplierId});
  final SupplierPaymentApi api;
  final SalesScope scope;
  final PaymentOptions options;
  final String? supplierId;

  static Future<PaymentResult?> open(BuildContext context, {required SupplierPaymentApi api, required SalesScope scope, required PaymentOptions options, String? supplierId}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => GrnPaymentScreen(api: api, scope: scope, options: options, supplierId: supplierId)));

  @override
  State<GrnPaymentScreen> createState() => _GrnPaymentScreenState();
}

class _GrnPaymentScreenState extends State<GrnPaymentScreen> {
  late String? _supplierId = widget.supplierId;
  late DateTime _date = widget.api.today;
  late String? _officeId = widget.options.offices.firstOrNull?.id;
  var _method = 'CASH';
  late String? _cashId = widget.options.cashAccounts.firstOrNull?.id;
  String? _bankId;
  final _reference = TextEditingController(), _payee = TextEditingController(), _remarks = TextEditingController();

  /// The supplier's receives with something due, and the bills that are paid from Pending Bill.
  List<SupplierInvoice>? _grns;
  int _bills = 0;
  double _advance = 0;
  String? _error;
  final _picked = <String>{};
  final _amounts = <String, TextEditingController>{};
  var _busy = false;

  @override
  void initState() {
    super.initState();
    if (_supplierId != null) _load();
  }

  @override
  void dispose() {
    for (final c in [_reference, _payee, _remarks, ..._amounts.values]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _grns = null;
      _error = null;
      _picked.clear();
    });
    try {
      final d = await widget.api.invoices(widget.scope, supplierId: _supplierId);
      if (!mounted) return;
      final grns = [for (final i in d.invoices) if (i.receiptId != null && i.due > 0.005) i]..sort((a, b) => a.date.compareTo(b.date));
      for (final c in _amounts.values) {
        c.dispose();
      }
      _amounts
        ..clear()
        ..addAll({for (final g in grns) g.key: TextEditingController(text: _plain(g.due))});
      setState(() {
        _grns = grns;
        _bills = d.invoices.where((i) => i.receiptId == null && i.due > 0.005).length;
        _advance = d.unapplied[_supplierId] ?? 0;
        // A receive the office can be taken from: the first open one.
        if (grns.isNotEmpty && grns.first.officeId != null && widget.options.offices.any((o) => o.id == grns.first.officeId)) _officeId = grns.first.officeId;
      });
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _pickSupplier() async {
    final id = await _pickFrom<String>(context, 'Supplier', [for (final s in widget.options.suppliers) (s.id, s.name, [s.code, ?s.phone].where((x) => x.isNotEmpty).join(' · '))]);
    if (id == null || id == _supplierId) return;
    setState(() => _supplierId = id);
    await _load();
  }

  double _amountOf(SupplierInvoice g) => _r2(_num(_amounts[g.key]!));
  List<SupplierInvoice> get _selected => [for (final g in _grns ?? const <SupplierInvoice>[]) if (_picked.contains(g.key)) g];
  double get _selectedDue => _r2(_selected.fold(0.0, (s, g) => s + g.due));
  double get _paying => _r2(_selected.fold(0.0, (s, g) => s + _amountOf(g)));

  void _toggle(SupplierInvoice g, bool on) => setState(() {
        if (on) {
          _picked.add(g.key);
          if (_amountOf(g) <= 0) _amounts[g.key]!.text = _plain(g.due);
        } else {
          _picked.remove(g.key);
        }
      });

  void _toggleAll(bool on) => setState(() {
        for (final g in _grns ?? const <SupplierInvoice>[]) {
          on ? _picked.add(g.key) : _picked.remove(g.key);
        }
      });

  String? get _accountLabel => _method == 'CASH'
      ? widget.options.cashAccounts.where((a) => a.id == _cashId).map((a) => a.name).firstOrNull
      : widget.options.bankAccounts.where((b) => b.id == _bankId).map((b) => '${b.bank} (${b.number})').firstOrNull;

  /// Checks the form; returns the error to show, or null.
  String? _check() {
    if (_supplierId == null) return 'Select the supplier being paid.';
    if (_officeId == null) return 'Office is required.';
    if (_method == 'CASH' && _cashId == null && widget.options.cashAccounts.isNotEmpty) return 'Select the cash account.';
    if (_method != 'CASH' && _bankId == null && widget.options.bankAccounts.isNotEmpty) return 'Select the bank account.';
    if (_method == 'CHEQUE' && _reference.text.trim().isEmpty) return 'Enter the cheque number.';
    final sel = _selected;
    if (sel.isEmpty) return 'Tick at least one goods receive to pay.';
    for (final g in sel) {
      final a = _amountOf(g);
      if (!(a > 0)) return '${g.grnNumber}: enter an amount greater than 0.';
      if (a > g.due + 0.005) return '${g.grnNumber}: only ${_n(g.due)} is due.';
    }
    if (_method != 'CASH' && _bankId != null) {
      final bank = widget.options.bankAccounts.firstWhere((b) => b.id == _bankId);
      if (_paying > bank.balance + 0.005) return 'The bank account has ${_n(bank.balance)}; paying ${_n(_paying)} would overdraw it.';
    }
    return null;
  }

  Future<void> _review() async {
    FocusScope.of(context).unfocus();
    final error = _check();
    if (error != null) return _toast(context, error);
    final sel = _selected;
    final supplier = widget.options.suppliers.firstWhere((s) => s.id == _supplierId).name;
    final office = widget.options.offices.firstWhere((o) => o.id == _officeId).name;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (s) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(s).height * 0.85),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 12, 20, 20), children: [
            Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(4)))),
            const SizedBox(height: 12),
            const Text('Review Payment', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(height: 10),
            for (final (label, value) in [
              ('Supplier', supplier),
              ('Payment Date', orderDate(_date)),
              ('Office', office),
              ('Pay From', _payFrom.firstWhere((m) => m.$1 == _method).$2),
              ('Account', _accountLabel ?? '—'),
              if (_reference.text.trim().isNotEmpty) (_method == 'CHEQUE' ? 'Cheque No' : 'Money Receipt', _reference.text.trim()),
              if (_payee.text.trim().isNotEmpty) ('Payee', _payee.text.trim()),
            ])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 120, child: Text(label, style: const TextStyle(fontSize: 14, color: AppColors.inkMuted))),
                  Expanded(child: Text(value, style: const TextStyle(fontSize: 14.5, color: AppColors.ink))),
                ]),
              ),
            const Divider(height: 22, color: AppColors.line),
            for (final g in sel)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(g.grnNumber!, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                      Text('Due ${_n(g.due)}${_amountOf(g) < g.due - 0.005 ? ' · leaves ${_n(_r2(g.due - _amountOf(g)))}' : ' · settles it'}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                    ]),
                  ),
                  Text(_n(_amountOf(g)), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink)),
                ]),
              ),
            const Divider(height: 22, color: AppColors.line),
            _sumRow('Paying', _n(_paying), bold: true),
            const SizedBox(height: 6),
            const Text('If a Payment Approval stage applies, the payments wait for it before the money leaves.', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(s, false),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                  child: const Text('Back'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: SalesPrimaryButton(label: 'Confirm & Pay', onPressed: () => Navigator.pop(s, true))),
            ]),
          ]),
        ),
      ),
    );
    if (ok == true && mounted) await _save();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final office = widget.options.offices.firstWhere((o) => o.id == _officeId).name;
    final narration = [
      'Office: $office',
      if (_accountLabel != null) '${_method == 'CASH' ? 'Cash' : 'Bank'}: $_accountLabel',
      if (_payee.text.trim().isNotEmpty) 'Payee: ${_payee.text.trim()}',
      _remarks.text.trim(),
    ].where((s) => s.isNotEmpty).join(' | ');
    try {
      final saved = await widget.api.payReceipts(
        widget.scope,
        supplierId: _supplierId!,
        lines: [for (final g in _selected) (receiptId: g.receiptId!, amount: _amountOf(g))],
        officeId: _officeId!,
        method: _method,
        cashAccountId: _method == 'CASH' ? _cashId : null,
        bankAccountId: _method == 'CASH' ? null : _bankId,
        date: _date,
        reference: _reference.text,
        narration: narration,
      );
      if (mounted) Navigator.pop<PaymentResult>(context, (numbers: [for (final s in saved) s.number], pending: saved.where((s) => s.status == 'DRAFT').length));
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast(context, e.message);
      }
    }
  }

  Widget _drop(String label, String? value, List<(String, String)> items, ValueChanged<String?> onChanged, {String? hint}) => DropdownButtonFormField<String>(
        initialValue: items.any((i) => i.$1 == value) ? value : null,
        isExpanded: true,
        decoration: salesFieldDecoration(label),
        hint: hint == null ? null : Text(hint),
        items: [for (final (v, t) in items) DropdownMenuItem(value: v, child: Text(t, overflow: TextOverflow.ellipsis))],
        onChanged: onChanged,
      );

  @override
  Widget build(BuildContext context) {
    final o = widget.options;
    final grns = _grns;
    final all = grns != null && grns.isNotEmpty && _picked.length == grns.length;
    return _scaffold(
      'Payment by GRN',
      ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
        _card('Supplier', [
          SalesTapField(label: 'Supplier', value: o.suppliers.where((s) => s.id == _supplierId).firstOrNull?.name, placeholder: 'Select Supplier', icon: Icons.keyboard_arrow_down_rounded, required: true, onTap: _pickSupplier),
          if (_advance > 0) Text('Unused advance: ${_n(_advance)} (it settles the oldest dues on its own)', style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
        ]),
        const SizedBox(height: 16),
        _card('Payment Method', [
          SalesTapField(
            label: 'Payment Date',
            value: orderDate(_date),
            icon: Icons.calendar_month_rounded,
            onTap: () async {
              final p = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(widget.api.today.year - 1), lastDate: widget.api.today, helpText: 'Payment Date');
              if (p != null) setState(() => _date = p);
            },
          ),
          _drop('Office', _officeId, [for (final x in o.offices) (x.id, x.name)], (v) => setState(() => _officeId = v), hint: 'Select Office'),
          _drop('Pay From', _method, _payFrom, (v) => setState(() => _method = v ?? 'CASH')),
          if (_method == 'CASH')
            _drop('Cash Account', _cashId, [for (final a in o.cashAccounts) (a.id, a.name)], (v) => setState(() => _cashId = v), hint: 'Select Cash Account')
          else ...[
            _drop('Bank Account', _bankId, [for (final b in o.bankAccounts) (b.id, '${b.bank} (${b.number})')], (v) => setState(() => _bankId = v), hint: o.bankAccounts.isEmpty ? 'No bank account' : 'Select Bank Account'),
            if (_bankId != null) Text('Balance: ${_n(o.bankAccounts.firstWhere((b) => b.id == _bankId).balance)}', style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
          ],
          _field(_reference, _method == 'CHEQUE' ? 'Cheque Number' : 'Money Receipt No'),
          _field(_payee, 'Payee Name', max: 100),
          _field(_remarks, 'Remarks', max: 300),
        ]),
        const SizedBox(height: 16),
        _card(
          'Goods Receives (${_picked.length}/${grns?.length ?? 0})',
          trailing: grns != null && grns.isNotEmpty
              ? TextButton(onPressed: () => _toggleAll(!all), child: Text(all ? 'Clear' : 'Select all'))
              : null,
          [
            if (_supplierId == null)
              const QuotationEmpty(icon: Icons.inbox_rounded, title: 'Pick a supplier first', text: 'Choose a supplier to see the receives you can pay.')
            else if (_error != null)
              QuotationProblem(text: _error!, onRetry: _load)
            else if (grns == null)
              const Padding(padding: EdgeInsets.all(20), child: Center(child: LogoLoader()))
            else if (grns.isEmpty)
              QuotationEmpty(
                icon: Icons.check_circle_rounded,
                title: 'No receive is due',
                text: _bills > 0 ? 'This supplier has $_bills open bill${_bills == 1 ? '' : 's'}; pay ${_bills == 1 ? 'it' : 'them'} from Pending Bill.' : 'Every goods receive of this supplier is paid.',
              )
            else
              for (final g in grns) _grnTile(g),
          ],
        ),
        const SizedBox(height: 16),
        _card('Summary', [
          _sumRow('Selected Due', _n(_selectedDue)),
          _sumRow('Paying', _n(_paying), bold: true),
          if (_paying > 0 && _paying < _selectedDue - 0.005) Text('${_n(_r2(_selectedDue - _paying))} stays due after this payment.', style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
        ]),
      ]),
      _bottomBar(context, 'Paying', _paying, 'Review Payment', _busy, _busy ? null : _review),
    );
  }

  Widget _grnTile(SupplierInvoice g) {
    final on = _picked.contains(g.key);
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 8, 12, 10),
      decoration: BoxDecoration(
        color: on ? const Color(0xFFEFF3FF) : Colors.white.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: on ? AppColors.accent.withValues(alpha: 0.5) : Colors.transparent),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Checkbox(value: on, onChanged: (v) => _toggle(g, v ?? false)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            GestureDetector(
              onTap: () => _toggle(g, !on),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const SizedBox(height: 10),
                Text(g.grnNumber!, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink)),
                Text([orderDate(g.date), ?g.poNumber, if (g.billNumber != null) 'Bill ${g.billNumber}'].join(' · '), style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                Text('Total ${_n(g.total)} · Paid ${_n(g.paid)} · Due ${_n(g.due)}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
              ]),
            ),
            if (on) ...[
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: _field(_amounts[g.key]!, 'Pay Amount', max: 14, number: true, changed: () => setState(() {}))),
                TextButton(onPressed: () => setState(() => _amounts[g.key]!.text = _plain(g.due)), child: const Text('Full')),
              ]),
            ],
          ]),
        ),
      ]),
    );
  }
}

/// Advance Payment: money paid to a supplier before goods or bills (optionally against one of
/// its open orders). As in the ERP, an advance is credit to the supplier: it settles the supplier's
/// oldest dues first, and what is left waits for the next receive or bill.
class AdvancePaymentScreen extends StatefulWidget {
  const AdvancePaymentScreen({super.key, required this.api, required this.scope, required this.options, this.supplierId});
  final SupplierPaymentApi api;
  final SalesScope scope;
  final PaymentOptions options;
  final String? supplierId;

  static Future<PaymentResult?> open(BuildContext context, {required SupplierPaymentApi api, required SalesScope scope, required PaymentOptions options, String? supplierId}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => AdvancePaymentScreen(api: api, scope: scope, options: options, supplierId: supplierId)));

  @override
  State<AdvancePaymentScreen> createState() => _AdvancePaymentScreenState();
}

class _AdvancePaymentScreenState extends State<AdvancePaymentScreen> {
  late String? _supplierId = widget.supplierId;
  late DateTime _date = widget.api.today;
  late String? _officeId = widget.options.offices.firstOrNull?.id;
  var _method = 'CASH';
  late String? _cashId = widget.options.cashAccounts.firstOrNull?.id;
  String? _bankId;
  String? _orderId;
  final _amount = TextEditingController(), _reference = TextEditingController(), _payee = TextEditingController(), _remarks = TextEditingController();

  /// The supplier's position: what is due, the advance not used yet, and its open orders.
  ({double due, double unused, List<({String id, String number, DateTime date, String status, double total, double advanced})> orders})? _info;
  var _loading = false;
  var _busy = false;

  @override
  void initState() {
    super.initState();
    if (_supplierId != null) _load();
  }

  @override
  void dispose() {
    for (final c in [_amount, _reference, _payee, _remarks]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final s = _supplierId;
    if (s == null) return;
    setState(() {
      _loading = true;
      _info = null;
      _orderId = null;
    });
    try {
      final inv = await widget.api.invoices(widget.scope, supplierId: s);
      final orders = await widget.api.supplierOrders(widget.scope, s);
      if (mounted && s == _supplierId) {
        setState(() {
          _info = (due: _r2(inv.invoices.fold(0.0, (t, i) => t + i.due)), unused: inv.unapplied[s] ?? 0, orders: orders);
          _loading = false;
        });
      }
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        _toast(context, e.message);
      }
    }
  }

  Future<void> _pickSupplier() async {
    final id = await _pickFrom<String>(context, 'Supplier', [for (final s in widget.options.suppliers) (s.id, s.name, [s.code, ?s.phone].where((x) => x.isNotEmpty).join(' · '))]);
    if (id == null || id == _supplierId) return;
    setState(() => _supplierId = id);
    await _load();
  }

  Future<void> _pickOrder() async {
    final orders = _info?.orders ?? const [];
    if (orders.isEmpty) return _toast(context, 'This supplier has no open purchase order.');
    final id = await _pickFrom<String>(context, 'Purchase Order', [
      ('', 'None — advance on account', 'Not tied to an order'),
      for (final o in orders) (o.id, '${o.number} · ${_n(o.total)}', '${orderDate(o.date)} · ${o.status.replaceAll('_', ' ').toLowerCase()}${o.advanced > 0 ? ' · advanced ${_n(o.advanced)}' : ''}'),
    ]);
    if (id == null || !mounted) return;
    setState(() => _orderId = id.isEmpty ? null : id);
  }

  double get _value => _r2(_num(_amount));

  String? get _accountLabel => _method == 'CASH'
      ? widget.options.cashAccounts.where((a) => a.id == _cashId).map((a) => a.name).firstOrNull
      : widget.options.bankAccounts.where((b) => b.id == _bankId).map((b) => '${b.bank} (${b.number})').firstOrNull;

  String? _check() {
    if (_supplierId == null) return 'Select the supplier being paid.';
    if (!(_value > 0)) return 'Enter an advance amount greater than 0.';
    if (_officeId == null) return 'Office is required.';
    if (_method == 'CASH' && _cashId == null && widget.options.cashAccounts.isNotEmpty) return 'Select the cash account.';
    if (_method != 'CASH' && _bankId == null && widget.options.bankAccounts.isNotEmpty) return 'Select the bank account.';
    if (_method == 'CHEQUE' && _reference.text.trim().isEmpty) return 'Enter the cheque number.';
    if (_method != 'CASH' && _bankId != null) {
      final bank = widget.options.bankAccounts.firstWhere((b) => b.id == _bankId);
      if (_value > bank.balance + 0.005) return 'The bank account has ${_n(bank.balance)}; an advance of ${_n(_value)} would overdraw it.';
    }
    return null;
  }

  Future<void> _review() async {
    FocusScope.of(context).unfocus();
    final error = _check();
    if (error != null) return _toast(context, error);
    final info = _info;
    final supplier = widget.options.suppliers.firstWhere((s) => s.id == _supplierId).name;
    final order = info?.orders.where((o) => o.id == _orderId).firstOrNull;
    final settles = info == null ? 0.0 : (info.due < _value ? info.due : _value);
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (s) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(s).height * 0.85),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 12, 20, 20), children: [
            Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(4)))),
            const SizedBox(height: 12),
            const Text('Review Advance', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(height: 10),
            for (final (label, value) in [
              ('Supplier', supplier),
              if (order != null) ('Purchase Order', order.number),
              ('Payment Date', orderDate(_date)),
              ('Office', widget.options.offices.firstWhere((o) => o.id == _officeId).name),
              ('Pay From', _payFrom.firstWhere((m) => m.$1 == _method).$2),
              ('Account', _accountLabel ?? '—'),
              if (_reference.text.trim().isNotEmpty) (_method == 'CHEQUE' ? 'Cheque No' : 'Money Receipt', _reference.text.trim()),
              if (_payee.text.trim().isNotEmpty) ('Payee', _payee.text.trim()),
              if (_remarks.text.trim().isNotEmpty) ('Remarks', _remarks.text.trim()),
            ])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 120, child: Text(label, style: const TextStyle(fontSize: 14, color: AppColors.inkMuted))),
                  Expanded(child: Text(value, style: const TextStyle(fontSize: 14.5, color: AppColors.ink))),
                ]),
              ),
            const Divider(height: 22, color: AppColors.line),
            _sumRow('Advance', _n(_value), bold: true),
            if (settles > 0) ...[
              const SizedBox(height: 8),
              Text(
                'The supplier has ${_n(info!.due)} due now, so ${_n(settles)} of this advance settles those dues first${_value > settles ? ' and ${_n(_r2(_value - settles))} stays as advance' : ''}.',
                style: const TextStyle(fontSize: 13, color: Color(0xFFB45309)),
              ),
            ],
            const SizedBox(height: 6),
            const Text('If a Payment Approval stage applies, the advance waits for it before the money leaves.', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(s, false),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                  child: const Text('Back'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: SalesPrimaryButton(label: 'Confirm & Pay', onPressed: () => Navigator.pop(s, true))),
            ]),
          ]),
        ),
      ),
    );
    if (ok == true && mounted) await _save();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final office = widget.options.offices.firstWhere((o) => o.id == _officeId).name;
    final narration = [
      'Office: $office',
      if (_accountLabel != null) '${_method == 'CASH' ? 'Cash' : 'Bank'}: $_accountLabel',
      if (_payee.text.trim().isNotEmpty) 'Payee: ${_payee.text.trim()}',
      _remarks.text.trim(),
    ].where((s) => s.isNotEmpty).join(' | ');
    try {
      final r = await widget.api.pay(
        widget.scope,
        supplierId: _supplierId!,
        orderId: _orderId,
        officeId: _officeId!,
        method: _method,
        cashAccountId: _method == 'CASH' ? _cashId : null,
        bankAccountId: _method == 'CASH' ? null : _bankId,
        amount: _value,
        date: _date,
        reference: _reference.text,
        narration: narration,
        advance: true,
      );
      if (mounted) Navigator.pop<PaymentResult>(context, (numbers: [r.number], pending: r.status == 'DRAFT' ? 1 : 0));
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast(context, e.message);
      }
    }
  }

  Widget _drop(String label, String? value, List<(String, String)> items, ValueChanged<String?> onChanged, {String? hint}) => DropdownButtonFormField<String>(
        initialValue: items.any((i) => i.$1 == value) ? value : null,
        isExpanded: true,
        decoration: salesFieldDecoration(label),
        hint: hint == null ? null : Text(hint),
        items: [for (final (v, t) in items) DropdownMenuItem(value: v, child: Text(t, overflow: TextOverflow.ellipsis))],
        onChanged: onChanged,
      );

  @override
  Widget build(BuildContext context) {
    final o = widget.options;
    final info = _info;
    final order = info?.orders.where((x) => x.id == _orderId).firstOrNull;
    return _scaffold(
      'Advance Payment',
      ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
        _card('Supplier', [
          SalesTapField(label: 'Supplier', value: o.suppliers.where((s) => s.id == _supplierId).firstOrNull?.name, placeholder: 'Select Supplier', icon: Icons.keyboard_arrow_down_rounded, required: true, onTap: _pickSupplier),
          if (_loading) const Center(child: SizedBox(width: 32, height: 32, child: LogoLoader(size: 32, wait: false))),
          if (info != null)
            Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.75), borderRadius: BorderRadius.circular(14)),
              child: Row(children: [
                for (final (label, value) in [('Due now', info.due), ('Unused advance', info.unused), ('Open orders', info.orders.length.toDouble())])
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(label == 'Open orders' ? '${value.toInt()}' : _n(value), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink)),
                      ),
                    ]),
                  ),
              ]),
            ),
          if (info != null && info.orders.isNotEmpty)
            SalesTapField(
              label: 'Purchase Order (optional)',
              value: order == null ? null : '${order.number} · ${_n(order.total)}',
              placeholder: 'Advance on account',
              icon: Icons.keyboard_arrow_down_rounded,
              onTap: _pickOrder,
            ),
          _field(_amount, 'Advance Amount', max: 14, number: true, changed: () => setState(() {})),
          if (order != null && order.total > order.advanced)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _amount.text = _plain(_r2(order.total - order.advanced))),
                child: Text('Use the order\'s ${order.advanced > 0 ? 'rest' : 'total'} (${_n(_r2(order.total - order.advanced))})'),
              ),
            ),
          if (info != null && info.due > 0 && _value > 0)
            Text(
              'This supplier has ${_n(info.due)} due; the advance settles the oldest dues first.',
              style: const TextStyle(fontSize: 13, color: Color(0xFFB45309)),
            ),
        ]),
        const SizedBox(height: 16),
        _card('Payment Method', [
          SalesTapField(
            label: 'Payment Date',
            value: orderDate(_date),
            icon: Icons.calendar_month_rounded,
            onTap: () async {
              final p = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(widget.api.today.year - 1), lastDate: widget.api.today, helpText: 'Payment Date');
              if (p != null) setState(() => _date = p);
            },
          ),
          _drop('Office', _officeId, [for (final x in o.offices) (x.id, x.name)], (v) => setState(() => _officeId = v), hint: 'Select Office'),
          _drop('Pay From', _method, _payFrom, (v) => setState(() => _method = v ?? 'CASH')),
          if (_method == 'CASH')
            _drop('Cash Account', _cashId, [for (final a in o.cashAccounts) (a.id, a.name)], (v) => setState(() => _cashId = v), hint: 'Select Cash Account')
          else ...[
            _drop('Bank Account', _bankId, [for (final b in o.bankAccounts) (b.id, '${b.bank} (${b.number})')], (v) => setState(() => _bankId = v), hint: o.bankAccounts.isEmpty ? 'No bank account' : 'Select Bank Account'),
            if (_bankId != null) Text('Balance: ${_n(o.bankAccounts.firstWhere((b) => b.id == _bankId).balance)}', style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
          ],
          _field(_reference, _method == 'CHEQUE' ? 'Cheque Number' : 'Money Receipt No'),
          _field(_payee, 'Payee Name', max: 100),
          _field(_remarks, 'Remarks', max: 300),
        ]),
      ]),
      _bottomBar(context, 'Advance', _value, 'Review Payment', _busy, _busy ? null : _review),
    );
  }
}
