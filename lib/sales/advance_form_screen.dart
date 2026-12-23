import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/money.dart';
import '../core/theme.dart';
import '../widgets/animated_logo.dart';
import 'advance_api.dart';
import 'order_form_screen.dart' show OrderCustomerPicker;
import 'quotation_form_screen.dart';
import 'quotation_screen.dart';
import '../widgets/page_style.dart';

String _plain(double v) => taka(v).replaceFirst('৳ ', '');

/// A row of the voucher: one partner's advance.
class _Row {
  _Row({String adjustment = '', String amount = '', String remarks = ''})
      : adjustment = TextEditingController(text: adjustment),
        amount = TextEditingController(text: amount),
        remarks = TextEditingController(text: remarks);
  String? customerId, customerLabel, salesOrderId;
  List<AdvanceOrder>? orders;
  final TextEditingController adjustment, amount, remarks;

  void dispose() {
    adjustment.dispose();
    amount.dispose();
    remarks.dispose();
  }
}

/// Sales › Advance Collection voucher, as the ERP's AdvanceCollectionForm: Employee, Office,
/// Voucher Type, Project, Date, Cash Account, Narration, Adjustment GL, Control Amount, and per
/// row the partner, SO No, Adjustment Amount and Amount (Accounts Receivable). With [editId] it
/// edits that advance (one row; its office stays) until the first approval. Pops what was saved.
class AdvanceFormScreen extends StatefulWidget {
  const AdvanceFormScreen({super.key, required this.api, required this.scope, this.editId});
  final AdvanceCollectionApi api;
  final SalesScope scope;
  final String? editId;

  static Future<List<({String id, String number, String status})>?> open(BuildContext context, {required AdvanceCollectionApi api, required SalesScope scope, String? editId}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => AdvanceFormScreen(api: api, scope: scope, editId: editId)));

  @override
  State<AdvanceFormScreen> createState() => _AdvanceFormScreenState();
}

class _AdvanceFormScreenState extends State<AdvanceFormScreen> {
  AdvanceCollectionApi get _api => widget.api;
  AdvanceMasters? _masters;
  AdvanceDetail? _editing;
  String? _error;
  var _busy = false;

  String? _officeId, _employeeId, _cashAccountId, _adjustAccountId;
  var _voucherType = 'BANK_RECEIVE';
  late DateTime _date = _api.today;
  final _project = TextEditingController();
  final _narration = TextEditingController();
  final _cashRemarks = TextEditingController();
  final _control = TextEditingController();
  final _rows = <_Row>[_Row()];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_project, _narration, _cashRemarks, _control]) {
      c.dispose();
    }
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final m = await _api.masters(widget.scope);
      final e = widget.editId == null ? null : await _api.detail(widget.scope, widget.editId!);
      if (widget.editId != null && e == null) throw SalesException('This advance was not found, or you may not see it.');
      if (!mounted) return;
      setState(() {
        _masters = m;
        _officeId ??= m.defaultOfficeId;
        _employeeId ??= m.myEmployeeId;
        if (e != null) {
          _editing = e;
          _officeId = e.officeId;
          _employeeId = e.employeeId;
          _voucherType = e.voucherType;
          _date = e.date;
          _project.text = e.project ?? '';
          _narration.text = e.narration ?? '';
          _cashAccountId = e.cashAccountId;
          _cashRemarks.text = e.cashRemarks ?? '';
          _adjustAccountId = e.adjustAccountId;
          final row = _rows.first
            ..customerId = e.customerId
            ..customerLabel = e.customerLabel
            ..salesOrderId = e.salesOrderId;
          row.adjustment.text = e.adjustmentAmount > 0 ? _num(e.adjustmentAmount) : '';
          row.amount.text = _num(e.amount);
          row.remarks.text = e.remarks ?? '';
          _loadOrders(row);
        }
      });
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  static String _num(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();
  static double _n(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  double get _total => round2(_rows.fold(0.0, (s, r) => s + _n(r.amount)));

  Future<void> _loadOrders(_Row row) async {
    final id = row.customerId;
    if (id == null) return;
    try {
      final orders = await _api.orders(widget.scope, id);
      if (mounted && row.customerId == id) setState(() => row.orders = orders);
    } on SalesException {
      // No SO list; the advance can still be saved without one.
    }
  }

  Future<void> _pickCustomer(_Row row) async {
    final picked = await showDialog<OrderCustomer>(context: context, builder: (_) => OrderCustomerPicker(load: (search) => _api.customers(widget.scope, search: search)));
    if (picked == null || !mounted) return;
    setState(() {
      row
        ..customerId = picked.id
        ..customerLabel = picked.label
        ..salesOrderId = null
        ..orders = null;
    });
    _loadOrders(row);
  }

  Future<String?> _pick(String title, List<({String id, String label})> options, {bool clearable = false}) => showDialog<String>(
        context: context,
        builder: (_) => _SearchPicker(title: title, options: options, clearable: clearable),
      );

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (_busy) return;
    for (final r in _rows) {
      for (final c in [r.amount, r.adjustment]) {
        if (c.text.trim().isNotEmpty && double.tryParse(c.text.trim()) == null) return _toast('Amounts must be numbers.');
      }
    }
    if (_control.text.trim().isNotEmpty && double.tryParse(_control.text.trim()) == null) return _toast('Control amount must be a number.');
    final header = AdvanceHeader(
      officeId: _officeId ?? '',
      date: _date,
      employeeId: _employeeId,
      voucherType: _voucherType,
      project: _project.text,
      narration: _narration.text,
      cashAccountId: _cashAccountId,
      cashRemarks: _cashRemarks.text,
      adjustAccountId: _adjustAccountId,
    );
    final filled = [for (final r in _rows) if (r.customerId != null || r.amount.text.trim().isNotEmpty) r];
    final lines = [
      for (final r in filled) AdvanceLine(customerId: r.customerId ?? '', salesOrderId: r.salesOrderId, adjustmentAmount: _n(r.adjustment), amount: _n(r.amount), remarks: r.remarks.text),
    ];
    final control = _control.text.trim().isEmpty ? null : _n(_control);
    final invalid = AdvanceCollectionApi.validate(header, lines, controlAmount: _editing == null ? control : null);
    if (invalid != null) return _toast(invalid);
    setState(() => _busy = true);
    try {
      final e = _editing;
      if (e != null) {
        await _api.update(widget.scope, e.id, version: e.version, h: header, row: lines.single);
        if (mounted) Navigator.of(context).pop([(id: e.id, number: e.number, status: 'DRAFT')]);
      } else {
        final saved = await _api.create(widget.scope, header, lines, controlAmount: control);
        if (mounted) Navigator.of(context).pop(saved);
      }
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast(e.message);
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
              PageHeader(title: _editing == null ? 'Advance Collection' : 'Edit ${_editing!.number}'),
              Expanded(
                child: m == null
                    ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                    : ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [_form(m)]),
              ),
              Container(
                padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + bottom),
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), border: const Border(top: BorderSide(color: Colors.white))),
                child: Row(children: [
                  if (_rows.length > 1 || _total > 0) ...[
                    Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      const Text('Total', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                      Text(_plain(_total), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink)),
                    ]),
                    const SizedBox(width: 14),
                  ],
                  Expanded(child: SalesPrimaryButton(label: 'Save', busy: _busy, onPressed: m == null ? null : _save)),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _form(AdvanceMasters m) {
    String? label(List<({String id, String code, String name})> list, String? id) => list.where((a) => a.id == id).map((a) => '${a.code} - ${a.name}').firstOrNull;
    final accountOptions = [for (final a in m.accounts) (id: a.id, label: '${a.code} - ${a.name}')];
    final employee = m.employees.where((e) => e.id == _employeeId).firstOrNull;
    Widget pair(Widget a, Widget b) => Padding(padding: const EdgeInsets.only(bottom: 12), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: a), const SizedBox(width: 10), Expanded(child: b)]));
    Widget text(TextEditingController c, String l, {int max = 150, bool number = false}) => TextField(
          controller: c,
          maxLength: max,
          keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : null,
          inputFormatters: number ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))] : null,
          onChanged: number ? (_) => setState(() {}) : null,
          decoration: salesFieldDecoration(l).copyWith(counterText: ''),
        );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22), boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsets.only(bottom: 12), child: text(_project, 'Project')),
        pair(
          SalesTapField(
            label: 'Employee',
            required: true,
            value: employee?.name,
            placeholder: 'Select/Search Employee',
            icon: Icons.keyboard_arrow_down_rounded,
            onTap: () async {
              final id = await _pick('Employee', [for (final e in m.employees) (id: e.id, label: e.code == null ? e.name : '${e.name} (${e.code})')]);
              if (id != null) setState(() => _employeeId = id);
            },
          ),
          DropdownButtonFormField<String>(
            initialValue: _officeId,
            isExpanded: true,
            decoration: salesFieldDecoration('Office', required: true),
            items: [for (final o in m.offices) DropdownMenuItem(value: o.id, child: Text(o.name, overflow: TextOverflow.ellipsis))],
            onChanged: _editing != null ? null : (v) => setState(() => _officeId = v),
          ),
        ),
        pair(
          DropdownButtonFormField<String>(
            initialValue: _voucherType,
            isExpanded: true,
            decoration: salesFieldDecoration('Voucher Type'),
            items: [for (final v in AdvanceCollectionApi.voucherTypes) DropdownMenuItem(value: v, child: Text(AdvanceCollectionApi.voucherTypeLabels[v]!))],
            onChanged: (v) => setState(() => _voucherType = v ?? 'BANK_RECEIVE'),
          ),
          SalesTapField(
            label: 'Date',
            required: true,
            value: quotationDate(_date),
            icon: Icons.calendar_month_rounded,
            onTap: () async {
              final p = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(_api.today.year - 1), lastDate: _api.today.add(const Duration(days: 365)), helpText: 'Date');
              if (p != null) setState(() => _date = p);
            },
          ),
        ),
        const Divider(height: 18, color: AppColors.line),
        pair(
          SalesTapField(
            label: 'Cash Account',
            required: true,
            value: label(m.accounts, _cashAccountId),
            placeholder: 'Cash Account',
            icon: Icons.keyboard_arrow_down_rounded,
            onTap: () async {
              final id = await _pick('Cash Account', accountOptions);
              if (id != null) setState(() => _cashAccountId = id);
            },
          ),
          SalesTapField(
            label: 'Adjustment GL',
            value: label(m.accounts, _adjustAccountId),
            placeholder: 'Adjustment GL',
            icon: Icons.keyboard_arrow_down_rounded,
            onTap: () async {
              final id = await _pick('Adjustment GL', accountOptions, clearable: true);
              if (id != null) setState(() => _adjustAccountId = id.isEmpty ? null : id);
            },
          ),
        ),
        pair(
          text(_narration, _voucherType == 'BANK_RECEIVE' ? 'Narration (transaction ID)' : 'Narration', max: 500),
          text(_cashRemarks, 'Cash Remarks', max: 300),
        ),
        if (_editing == null) Padding(padding: const EdgeInsets.only(bottom: 12), child: text(_control, 'Control Amount', max: 15, number: true)),
        InputDecorator(
          decoration: salesFieldDecoration('Accounts Head').copyWith(fillColor: const Color(0xFFE5E9F2)),
          child: Text(_adjustAccountId == null ? (m.receivable ?? 'Accounts receivable') : (label(m.accounts, _adjustAccountId) ?? ''), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, color: AppColors.inkSoft)),
        ),
        const SizedBox(height: 12),
        for (final (i, r) in _rows.indexed) _rowCard(i, r),
        if (_editing == null && _rows.length < 100)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(onPressed: () => setState(() => _rows.add(_Row())), icon: const Icon(Icons.add_rounded), label: const Text('Add row')),
          ),
        if (_control.text.trim().isNotEmpty)
          Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('Rows total ${_plain(_total)} of control ${_plain(_n(_control))}', style: TextStyle(fontSize: 13, color: _total == round2(_n(_control)) ? AppColors.success : AppColors.danger))),
        const Divider(height: 18, color: AppColors.line),
        const Text('Attachment', style: TextStyle(fontSize: 13.5, color: AppColors.inkMuted)),
        const SizedBox(height: 4),
        const Text('Money receipts and bank slips are attached on the website for now (PDF or image, up to 2 MB).', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
        const SizedBox(height: 10),
      ]),
    );
  }

  Widget _rowCard(int i, _Row r) {
    final order = r.orders?.where((o) => o.id == r.salesOrderId).firstOrNull;
    final balance = order == null ? 0.0 : round2(order.total - order.advanced);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      decoration: BoxDecoration(color: AppColors.canvas, borderRadius: BorderRadius.circular(18), border: Border.all(color: AppColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_rows.length > 1)
          Row(children: [
            Expanded(child: Text('Row ${i + 1}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.ink))),
            IconButton(
              tooltip: 'Remove row',
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(() => _rows.removeAt(i).dispose()),
              icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger),
            ),
          ]),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(color: const Color(0xFFDCE6FD), borderRadius: BorderRadius.circular(14)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('SO Balance', style: TextStyle(fontSize: 13, color: Color(0xFF1E3A8A))),
            Text(_plain(balance), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Color(0xFF1E3A8A))),
          ]),
        ),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: SalesTapField(label: 'Customer Name', required: true, value: r.customerLabel, placeholder: 'Customer Name', icon: Icons.keyboard_arrow_down_rounded, onTap: () => _pickCustomer(r))),
          const SizedBox(width: 10),
          Expanded(
            child: DropdownButtonFormField<String?>(
              key: ValueKey('so-${r.customerId}-${r.orders?.length}'),
              initialValue: r.orders?.any((o) => o.id == r.salesOrderId) == true ? r.salesOrderId : null,
              isExpanded: true,
              decoration: salesFieldDecoration('SO No'),
              items: [const DropdownMenuItem<String?>(value: null, child: Text('—')), for (final o in r.orders ?? const <AdvanceOrder>[]) DropdownMenuItem<String?>(value: o.id, child: Text(o.number, overflow: TextOverflow.ellipsis))],
              onChanged: r.customerId == null ? null : (v) => setState(() => r.salesOrderId = v),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: _money(r.adjustment, 'Adjustment Amount')),
          const SizedBox(width: 10),
          Expanded(child: _money(r.amount, 'Amount', required: true)),
        ]),
        const SizedBox(height: 12),
        TextField(controller: r.remarks, maxLength: 500, decoration: salesFieldDecoration('Remarks').copyWith(counterText: '')),
        const SizedBox(height: 12),
      ]),
    );
  }

  Widget _money(TextEditingController c, String label, {bool required = false}) => TextField(
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
        onChanged: (_) => setState(() {}),
        decoration: salesFieldDecoration(label, required: required),
      );
}

/// A searchable list in a dialog; pops the picked id ('' clears when [clearable]).
class _SearchPicker extends StatefulWidget {
  const _SearchPicker({required this.title, required this.options, this.clearable = false});
  final String title;
  final List<({String id, String label})> options;
  final bool clearable;

  @override
  State<_SearchPicker> createState() => _SearchPickerState();
}

class _SearchPickerState extends State<_SearchPicker> {
  var _term = '';

  @override
  Widget build(BuildContext context) {
    final t = _term.toLowerCase();
    final found = [for (final o in widget.options) if (t.isEmpty || o.label.toLowerCase().contains(t)) o];
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 40),
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
        child: Column(children: [
          Row(children: [
            Expanded(child: Text(widget.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
            if (widget.clearable) TextButton(onPressed: () => Navigator.pop(context, ''), child: const Text('Clear')),
            IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
          ]),
          TextField(
            autofocus: true,
            onChanged: (v) => setState(() => _term = v.trim()),
            decoration: InputDecoration(hintText: 'Search', prefixIcon: const Icon(Icons.search_rounded), border: OutlineInputBorder(borderRadius: BorderRadius.circular(16))),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: found.isEmpty
                ? const Center(child: Text('Nothing found', style: TextStyle(color: AppColors.inkMuted)))
                : ListView.separated(
                    itemCount: found.length,
                    separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.line),
                    itemBuilder: (_, i) => InkWell(
                      onTap: () => Navigator.pop(context, found[i].id),
                      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 13), child: Text(found[i].label, style: const TextStyle(fontSize: 15, color: AppColors.ink))),
                    ),
                  ),
          ),
        ]),
      ),
    );
  }
}
