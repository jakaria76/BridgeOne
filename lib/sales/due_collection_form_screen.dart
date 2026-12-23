import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/money.dart';
import '../core/theme.dart';
import '../inventory/inventory_widgets.dart' show pickInventory;
import '../widgets/animated_logo.dart';
import 'collection_api.dart';
import 'order_form_screen.dart' show OrderCustomerPicker;
import 'quotation_form_screen.dart';
import 'quotation_screen.dart';
import '../widgets/page_style.dart';

String _plain(double v) => taka(v).replaceFirst('৳ ', '');

/// An invoice in the collection table: whose it is and how much is taken on it now.
class _Row {
  _Row({required this.customerId, required this.customerName, required this.invoice, required double amount}) : amount = TextEditingController(text: _num(amount));
  final String customerId, customerName;
  final DueInvoice invoice;
  final TextEditingController amount;

  double get value => double.tryParse(amount.text.trim()) ?? 0;
  static String _num(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
}

/// Sales › Due Collection, as the ERP's Due Collection: how the money came (type, wallet,
/// cash type or bank and cheque / transaction no), who collected it, then a customer's due
/// invoices to tick with the amount taken (spread over the oldest first). Invoices of more
/// customers can be added; each customer gets its own money receipt. Bank deductions (kept
/// by the bank) go on the first receipt. With [bill] its invoices start in the table.
class DueCollectionFormScreen extends StatefulWidget {
  const DueCollectionFormScreen({super.key, required this.api, required this.scope, this.customer, this.bill});
  final SalesCollectionApi api;
  final SalesScope scope;
  final ({String id, String label})? customer;
  final BillRow? bill;

  static Future<List<({String id, String number})>?> open(BuildContext context, {required SalesCollectionApi api, required SalesScope scope, ({String id, String label})? customer, BillRow? bill}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => DueCollectionFormScreen(api: api, scope: scope, customer: customer, bill: bill)));

  @override
  State<DueCollectionFormScreen> createState() => _DueCollectionFormScreenState();
}

class _DueCollectionFormScreenState extends State<DueCollectionFormScreen> {
  SalesCollectionApi get _api => widget.api;
  CollectionMasters? _masters;
  String? _error;

  var _method = 'CASH';
  String? _walletId;
  late DateTime _date = _api.today;
  late String? _officeId = widget.scope.offices.firstOrNull?.id;
  String? _cashType;
  String? _salesPersonId;
  String? _adjustAccountId;
  final _bankName = TextEditingController();
  final _reference = TextEditingController();
  final _receipt = TextEditingController();
  final _remarks = TextEditingController();
  final _deductions = <BankDeduction>[];

  late ({String id, String label})? _customer = widget.customer;
  List<DueInvoice>? _invoices;
  var _loadingInvoices = false;
  final _picked = <String>{};
  final _entry = TextEditingController();
  final _rows = <_Row>[];
  var _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
    if (_customer != null) _loadInvoices();
  }

  @override
  void dispose() {
    for (final c in [_bankName, _reference, _receipt, _remarks, _entry, for (final r in _rows) r.amount]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final m = await _api.collectionMasters(widget.scope);
      if (mounted) setState(() => _masters = m);
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _loadInvoices() async {
    final c = _customer;
    if (c == null) return;
    setState(() => _loadingInvoices = true);
    try {
      // As the ERP: every due invoice of the customer (the receipt is booked on the office picked above).
      final rows = await _api.dueInvoices(widget.scope, customerId: c.id);
      if (!mounted || _customer?.id != c.id) return;
      setState(() {
        _invoices = rows;
        _loadingInvoices = false;
        // A bill being collected starts with its invoices in the table, each at its due.
        if (widget.bill case final bill? when _rows.isEmpty && c.id == widget.customer?.id) {
          for (final i in rows) {
            if (i.due > 0 && i.billId == bill.id) _rows.add(_Row(customerId: c.id, customerName: c.label, invoice: i, amount: i.due));
          }
          final office = _rows.firstOrNull?.invoice.officeId;
          if (office != null && widget.scope.offices.any((o) => o.id == office)) _officeId = office;
        }
      });
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _loadingInvoices = false);
        _toast(e.message);
      }
    }
  }

  /// Due invoices of the customer not yet in the table, oldest first.
  List<DueInvoice> get _available => [
        for (final i in _invoices ?? const <DueInvoice>[])
          if (i.due > 0 && !_rows.any((r) => r.invoice.deliveryId == i.deliveryId)) i,
      ]..sort((a, b) => a.date.compareTo(b.date));

  double get _pickedDue => round2(_available.where((i) => _picked.contains(i.deliveryId)).fold(0.0, (s, i) => s + i.due));

  double get _total => round2(_rows.fold(0.0, (s, r) => s + r.value));

  double get _deductionTotal => round2(_deductions.fold(0.0, (s, d) => s + d.amount));

  CollectionWallet? get _wallet => _masters?.wallets.where((w) => w.id == _walletId).firstOrNull;

  void _setPicked(Set<String> next) {
    _picked
      ..clear()
      ..addAll(next);
    final due = _pickedDue;
    _entry.text = due > 0 ? _Row._num(due) : '';
  }

  Future<void> _pickCustomer() async {
    final picked = await showDialog<OrderCustomer>(context: context, builder: (_) => OrderCustomerPicker(load: (search) => _api.customers(widget.scope, search: search)));
    if (picked == null || !mounted) return;
    setState(() {
      _customer = (id: picked.id, label: picked.label);
      _invoices = null;
      _setPicked({});
      if (_salesPersonId == null && _masters!.salesPersons.any((p) => p.id == picked.salesPersonId)) _salesPersonId = picked.salesPersonId;
    });
    await _loadInvoices();
  }

  /// Adds the picked invoices; a smaller amount is spread over the oldest first.
  void _add() {
    final c = _customer;
    final chosen = [for (final i in _available) if (_picked.contains(i.deliveryId)) i];
    if (c == null || chosen.isEmpty) return _toast('Select a customer and at least one invoice.');
    final due = _pickedDue;
    var left = _entry.text.trim().isEmpty ? due : (double.tryParse(_entry.text.trim()) ?? 0);
    if (!(left > 0)) return _toast('Collection amount must be more than 0.');
    if (left > due + 1e-9) return _toast('At most ${_plain(due)} is due on the selected invoices.');
    setState(() {
      for (final i in chosen) {
        if (left <= 0) break;
        final take = round2(left < i.due ? left : i.due);
        _rows.add(_Row(customerId: c.id, customerName: c.label, invoice: i, amount: take));
        left = round2(left - take);
      }
      _setPicked({});
    });
  }

  void _remove(_Row r) => setState(() {
        _rows.remove(r);
        r.amount.dispose();
      });

  void _pickWallet(String? id) {
    final w = _masters!.wallets.where((w) => w.id == id).firstOrNull;
    setState(() {
      _walletId = w?.id;
      if (w == null) return;
      _method = w.isMfs ? 'MOBILE_BANKING' : w.isCash ? 'CASH' : _method == 'CHEQUE' ? 'CHEQUE' : 'BANK';
      _bankName.text = w.name;
      _adjustAccountId = w.glAccountId ?? _adjustAccountId;
    });
  }

  Future<void> _pickAccount() async {
    final picked = await pickInventory<String>(
      context,
      'Adjust With GL',
      [for (final a in _masters!.accounts) (value: a.id, title: '${a.code} - ${a.name}', subtitle: null, search: '${a.code} ${a.name}')],
      clearable: _adjustAccountId != null,
    );
    if (picked != null && mounted) setState(() => _adjustAccountId = picked.value);
  }

  Future<void> _openDeductions() async {
    await showDialog<void>(context: context, builder: (_) => _DeductionDialog(accounts: _masters!.accounts, rows: _deductions));
    if (mounted) setState(() {});
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(_api.today.year - 2), lastDate: _api.today, helpText: 'Collection Date');
    if (picked != null) setState(() => _date = picked);
  }

  DueCollectionInput _input() {
    final byCustomer = <String, List<DueAllocation>>{};
    for (final r in _rows) {
      (byCustomer[r.customerId] ??= []).add((deliveryId: r.invoice.deliveryId, amount: round2(r.value)));
    }
    final nonCash = _method != 'CASH';
    return DueCollectionInput(
      officeId: _officeId ?? '',
      collectionDate: _date,
      method: _method,
      cashType: _method == 'CASH' ? _cashType : null,
      walletId: _walletId,
      salesPersonId: _salesPersonId,
      adjustAccountId: _adjustAccountId,
      moneyReceiptNo: _receipt.text,
      bankName: nonCash ? _bankName.text : '',
      reference: nonCash ? _reference.text : '',
      remarks: _remarks.text,
      deductions: [..._deductions],
      rows: [for (final e in byCustomer.entries) (customerId: e.key, allocations: e.value)],
    );
  }

  Future<void> _save() async {
    if (_busy) return;
    for (final r in _rows) {
      if (r.value > r.invoice.due + 1e-9) return _toast('${r.invoice.number}: at most ${_plain(r.invoice.due)} is due.');
    }
    final input = _input();
    final invalid = SalesCollectionApi.validateDue(input);
    if (invalid != null) return _toast(invalid);
    if (_wallet case final w? when w.isReferenceRequired && _reference.text.trim().isEmpty) return _toast('Enter the transaction / reference no for ${w.name}.');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Confirmation', textAlign: TextAlign.center),
        content: Text('Do you want to collect ${taka(input.total)} on selected ${_rows.length} invoice${_rows.length == 1 ? '' : 's'}?', textAlign: TextAlign.center),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Yes')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final saved = await _api.createDueCollection(widget.scope, input);
      if (mounted) Navigator.of(context).pop(saved);
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast(e.message);
        _loadInvoices();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final m = _masters;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: PageCanvas(
          child: SafeArea(
            top: false,
            bottom: false,
            child: Column(children: [
              PageHeader(title: widget.bill == null ? 'Due Collection' : 'Collect ${widget.bill!.number}'),
              Expanded(
                child: m == null
                    ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                        children: [_header(m), const SizedBox(height: 12), _invoicePicker(), const SizedBox(height: 12), ..._table()],
                      ),
              ),
              Container(
                padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + bottom),
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), border: const Border(top: BorderSide(color: Colors.white))),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(_deductionTotal > 0 ? 'Net Received' : 'Total Collection', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(_plain(round2(_total - _deductionTotal)), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
                      ),
                    ]),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(width: 150, child: SalesPrimaryButton(label: 'Save', busy: _busy, onPressed: m == null || _rows.isEmpty ? null : _save)),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _card(String title, List<Widget> children) => Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22), boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))]),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
          const SizedBox(height: 10),
          ...children,
        ]),
      );

  Widget _text(TextEditingController c, String label, int max, {bool required = false}) => TextField(
        key: Key('collect-$label'),
        controller: c,
        maxLength: max,
        decoration: salesFieldDecoration(label, required: required).copyWith(counterText: ''),
      );

  Widget _header(CollectionMasters m) {
    final wallets = m.walletsOf(_officeId);
    final wallet = _wallet;
    final account = m.accounts.where((a) => a.id == _adjustAccountId).firstOrNull;
    const gap = SizedBox(height: 12);
    return _card('Collection', [
      Row(children: [
        Expanded(
          child: DropdownButtonFormField<String>(
            key: const Key('collect-type'),
            initialValue: _method,
            isExpanded: true,
            decoration: salesFieldDecoration('Collection Type', required: true),
            items: [for (final v in SalesCollectionApi.methods) DropdownMenuItem(value: v, child: Text(SalesCollectionApi.methodLabels[v]!, overflow: TextOverflow.ellipsis))],
            onChanged: (v) => setState(() {
              _method = v ?? 'CASH';
              _walletId = null;
            }),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(child: SalesTapField(label: 'Date', required: true, value: quotationDate(_date), icon: Icons.calendar_month_rounded, onTap: _pickDate)),
      ]),
      if (wallets.isNotEmpty) ...[
        gap,
        DropdownButtonFormField<String?>(
          key: ValueKey('wallet-$_officeId-$_walletId'),
          initialValue: _walletId,
          isExpanded: true,
          decoration: salesFieldDecoration('Wallet').copyWith(
            helperText: wallet == null
                ? 'Wallet Setup (Sales Config)'
                : '${wallet.commissionPercent}% commission${wallet.commissionPercent > 0 && _total > 0 ? ' ≈ ${_plain(round2(_total * wallet.commissionPercent / 100))}; add it under Bank Deduction' : ''}${wallet.isReferenceRequired ? ' · Ref no required' : ''}',
          ),
          items: [const DropdownMenuItem<String?>(value: null, child: Text('No wallet')), for (final w in wallets) DropdownMenuItem<String?>(value: w.id, child: Text(w.name, overflow: TextOverflow.ellipsis))],
          onChanged: _pickWallet,
        ),
      ],
      gap,
      DropdownButtonFormField<String>(
        initialValue: _officeId,
        isExpanded: true,
        decoration: salesFieldDecoration('Office', required: true).copyWith(helperText: _rows.isNotEmpty ? 'Remove the invoices to change the office.' : null),
        items: [for (final o in widget.scope.offices) DropdownMenuItem(value: o.id, child: Text(o.name, overflow: TextOverflow.ellipsis))],
        onChanged: _rows.isNotEmpty
            ? null
            : (v) {
                setState(() {
                  _officeId = v;
                  _walletId = null;
                });
              },
      ),
      gap,
      if (_method == 'CASH')
        DropdownButtonFormField<String?>(
          key: const Key('collect-cash-type'),
          initialValue: _cashType,
          isExpanded: true,
          decoration: salesFieldDecoration('Cash Type', required: true),
          items: [for (final v in SalesCollectionApi.cashTypes) DropdownMenuItem<String?>(value: v, child: Text(v))],
          onChanged: (v) => setState(() => _cashType = v),
        )
      else ...[
        _text(_bankName, 'Bank Name', 100),
        gap,
        _text(_reference, _method == 'CHEQUE' ? 'Cheque No' : 'Transaction / Ref No', 100, required: wallet?.isReferenceRequired ?? false),
      ],
      gap,
      DropdownButtonFormField<String?>(
        initialValue: _salesPersonId,
        isExpanded: true,
        decoration: salesFieldDecoration('Collect By'),
        items: [const DropdownMenuItem<String?>(value: null, child: Text('None')), for (final p in m.salesPersons) DropdownMenuItem<String?>(value: p.id, child: Text(p.name, overflow: TextOverflow.ellipsis))],
        onChanged: (v) => setState(() => _salesPersonId = v),
      ),
      gap,
      _text(_receipt, 'Money Receipt No', 60),
      gap,
      SalesTapField(
        label: 'Adjust With GL',
        value: account == null ? null : '${account.code} - ${account.name}',
        placeholder: 'Adjust With GL',
        icon: Icons.keyboard_arrow_down_rounded,
        onTap: _pickAccount,
      ),
      gap,
      _text(_remarks, 'Remarks', 500),
      gap,
      Row(children: [
        FilledButton.tonalIcon(
          key: const Key('collect-deduction'),
          onPressed: _openDeductions,
          icon: const Icon(Icons.account_balance_rounded, size: 19),
          label: const Text('Bank Deduction'),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
        ),
        const SizedBox(width: 10),
        if (_deductions.isNotEmpty)
          Expanded(child: Text('${_deductions.length} deduction${_deductions.length == 1 ? '' : 's'} · ${_plain(_deductionTotal)}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft))),
      ]),
    ]);
  }

  Widget _invoicePicker() {
    final available = _available;
    final allPicked = available.isNotEmpty && available.every((i) => _picked.contains(i.deliveryId));
    return _card('Invoices', [
      SalesTapField(label: 'Customer', required: true, value: _customer?.label, placeholder: 'Select/Search Customer', icon: Icons.keyboard_arrow_down_rounded, onTap: _pickCustomer),
      if (_customer != null) ...[
        const SizedBox(height: 8),
        if (_loadingInvoices && _invoices == null)
          const Padding(padding: EdgeInsets.symmetric(vertical: 20), child: Center(child: LogoLoader(size: 44)))
        else if (available.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text(
              (_invoices ?? const []).any((i) => i.due > 0)
                  ? 'All due invoices of this customer are already in the table below.'
                  : 'This customer has no delivered invoice with a due. An order becomes an invoice when it is delivered (Sales Delivery); for money taken before delivery use Advance Collection.',
              style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted),
            ),
          )
        else ...[
          InkWell(
            onTap: () => setState(() => _setPicked(allPicked ? {} : {for (final i in available) i.deliveryId})),
            child: Row(children: [
              Checkbox(value: allPicked, onChanged: (v) => setState(() => _setPicked(v == true ? {for (final i in available) i.deliveryId} : {}))),
              const Expanded(child: Text('Select all', style: TextStyle(fontSize: 15, color: AppColors.ink))),
              Text('${_picked.length} of ${available.length}', style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
            ]),
          ),
          for (final i in available)
            InkWell(
              onTap: () => setState(() => _setPicked(_picked.contains(i.deliveryId) ? ({..._picked}..remove(i.deliveryId)) : {..._picked, i.deliveryId})),
              child: Row(children: [
                Checkbox(
                  value: _picked.contains(i.deliveryId),
                  onChanged: (v) => setState(() => _setPicked(v == true ? {..._picked, i.deliveryId} : ({..._picked}..remove(i.deliveryId)))),
                ),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(i.number, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                    Text('${quotationDate(i.date)}${i.billNumber == null ? '' : ' · ${i.billNumber}'}${i.overdueDays > 0 ? ' · ${i.overdueDays} days late' : ''}',
                        style: TextStyle(fontSize: 12.5, color: i.overdueDays > 0 ? AppColors.danger : AppColors.inkSoft)),
                  ]),
                ),
                Text(_plain(i.due), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: Color(0xFFB45309))),
              ]),
            ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: TextField(
                key: const Key('collect-amount'),
                controller: _entry,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                decoration: salesFieldDecoration('Collection Amount'),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(width: 96, child: SalesPrimaryButton(label: 'Add', onPressed: _picked.isEmpty ? null : _add)),
          ]),
        ],
      ],
    ]);
  }

  List<Widget> _table() {
    if (_rows.isEmpty) {
      return [const QuotationEmpty(icon: Icons.payments_rounded, title: 'No invoice added', text: 'Pick a customer and its invoices, enter the amount and press Add.')];
    }
    return [
      for (final (n, r) in _rows.indexed) ...[
        Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 12),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${n + 1}. ${r.invoice.number}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink)),
                  Text(r.customerName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                  Text('${quotationDate(r.invoice.date)} · due ${quotationDate(r.invoice.dueDate)}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                ]),
              ),
              IconButton(tooltip: 'Remove ${r.invoice.number}', onPressed: () => _remove(r), icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger)),
            ]),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Row(children: [
                Expanded(child: _figure('Invoice', r.invoice.totalAmount)),
                Expanded(child: _figure('Due', r.invoice.due, color: const Color(0xFFB45309))),
                Expanded(
                  child: TextField(
                    key: Key('row-${r.invoice.number}'),
                    controller: r.amount,
                    textAlign: TextAlign.right,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: 'Collect',
                      filled: true,
                      fillColor: r.value > r.invoice.due + 1e-9 ? AppColors.danger.withValues(alpha: 0.08) : AppColors.accentSoft,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    ),
                  ),
                ),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 10),
      ],
      Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(16)),
        child: Column(children: [
          _line('Total Collection', _total, strong: true),
          if (_deductionTotal > 0) ...[_line('Less: Bank Deduction', _deductionTotal), _line('Net Received', round2(_total - _deductionTotal), strong: true)],
          if ({for (final r in _rows) r.customerId}.length > 1)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('${{for (final r in _rows) r.customerId}.length} customers: one money receipt each.', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
            ),
        ]),
      ),
    ];
  }

  Widget _figure(String label, double v, {Color? color}) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontSize: 12, color: AppColors.inkMuted)),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(_plain(v), style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: color ?? AppColors.ink))),
      ]);

  Widget _line(String label, double v, {bool strong = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(child: Text(label, style: TextStyle(fontSize: 14.5, fontWeight: strong ? FontWeight.w700 : FontWeight.w400, color: strong ? AppColors.ink : AppColors.inkSoft))),
          Text(_plain(v), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink, fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
      );
}

/// Bank Deduction Details: expense, account head (GL) and amount the bank kept.
class _DeductionDialog extends StatefulWidget {
  const _DeductionDialog({required this.accounts, required this.rows});
  final List<({String id, String code, String name})> accounts;
  final List<BankDeduction> rows;

  @override
  State<_DeductionDialog> createState() => _DeductionDialogState();
}

class _DeductionDialogState extends State<_DeductionDialog> {
  final _expense = TextEditingController();
  final _amount = TextEditingController();
  String? _accountId;
  String? _error;

  @override
  void dispose() {
    _expense.dispose();
    _amount.dispose();
    super.dispose();
  }

  String _account(String id) => widget.accounts.where((a) => a.id == id).map((a) => '${a.code} - ${a.name}').firstOrNull ?? '';

  void _add() {
    final amount = double.tryParse(_amount.text.trim()) ?? 0;
    final error = _expense.text.trim().isEmpty
        ? 'Expenses is required.'
        : _expense.text.trim().length > 150
            ? 'Expenses must be at most 150 characters.'
            : _accountId == null
                ? 'Select the account head (GL).'
                : !(amount > 0)
                    ? 'Deduction amount must be more than 0.'
                    : widget.rows.length >= 20
                        ? 'At most 20 bank deductions.'
                        : null;
    setState(() {
      _error = error;
      if (error != null) return;
      widget.rows.add((expense: _expense.text.trim(), accountId: _accountId!, amount: round2(amount)));
      _expense.clear();
      _amount.clear();
      _accountId = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 32),
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 14, 10, 4),
          child: Row(children: [
            const Expanded(child: Text('Bank Deduction Details', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink))),
            IconButton(tooltip: 'Close', onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close_rounded, color: AppColors.accent, size: 28)),
          ]),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 6, 22, 22),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TextField(key: const Key('deduction-expense'), controller: _expense, maxLength: 150, decoration: salesFieldDecoration('Expenses', required: true).copyWith(counterText: '')),
              const SizedBox(height: 12),
              SalesTapField(
                label: 'Account Head (GL)',
                required: true,
                value: _accountId == null ? null : _account(_accountId!),
                placeholder: 'Account Head (GL)',
                icon: Icons.keyboard_arrow_down_rounded,
                onTap: () async {
                  final picked = await pickInventory<String>(context, 'Account Head (GL)', [for (final a in widget.accounts) (value: a.id, title: '${a.code} - ${a.name}', subtitle: null, search: '${a.code} ${a.name}')]);
                  if (picked?.value != null && mounted) setState(() => _accountId = picked!.value);
                },
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('deduction-amount'),
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                decoration: salesFieldDecoration('Amount', required: true),
              ),
              if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(fontSize: 13.5, color: AppColors.danger))),
              const SizedBox(height: 12),
              SalesPrimaryButton(label: 'Add Deduction', onPressed: _add),
              if (widget.rows.isNotEmpty) ...[
                const SizedBox(height: 14),
                for (final (i, d) in widget.rows.indexed)
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    decoration: BoxDecoration(border: i == widget.rows.length - 1 ? null : const Border(bottom: BorderSide(color: AppColors.line))),
                    child: Row(children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(d.expense, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                          Text(_account(d.accountId), style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                        ]),
                      ),
                      Text(_plain(d.amount), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                      IconButton(tooltip: 'Remove ${d.expense}', onPressed: () => setState(() => widget.rows.removeAt(i)), icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger)),
                    ]),
                  ),
                const Divider(color: AppColors.line),
                Row(children: [
                  const Expanded(child: Text('Total', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink))),
                  Text(_plain(round2(widget.rows.fold(0.0, (s, d) => s + d.amount))), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink)),
                  const SizedBox(width: 48),
                ]),
              ],
            ]),
          ),
        ),
      ]),
    );
  }
}
