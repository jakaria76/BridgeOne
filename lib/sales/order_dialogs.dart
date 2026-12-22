import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme.dart';
import '../inventory/inventory_widgets.dart' show pickInventory;
import 'order_api.dart';
import 'quotation_dialogs.dart' show SalesDialog;
import 'quotation_form_screen.dart' show SalesTapField, salesFieldDecoration;
import 'quotation_screen.dart' show quotationDate;

InputDecoration _deco(String label, IconData icon) => salesFieldDecoration(label, icon: icon).copyWith(counterText: '');

/// Shipping Details of an order: the project / outlet, who receives it and their number, where
/// it goes (one of the customer's shipping addresses, or typed) and who referred it.
class OrderShippingDialog extends StatefulWidget {
  const OrderShippingDialog({
    super.key,
    required this.customer,
    required this.shipToId,
    required this.onShipTo,
    required this.address,
    required this.project,
    required this.person,
    required this.phone,
    required this.referredBy,
  });
  final OrderCustomer customer;
  final String? shipToId;
  final ValueChanged<String?> onShipTo;
  final TextEditingController address, project, person, phone, referredBy;

  @override
  State<OrderShippingDialog> createState() => _OrderShippingDialogState();
}

class _OrderShippingDialogState extends State<OrderShippingDialog> {
  late String? _shipTo = widget.shipToId;

  ({String id, String label, String address, bool isDefault})? get _picked => widget.customer.addresses.where((a) => a.id == _shipTo).firstOrNull;

  Future<void> _changeAddress() async {
    final picked = await pickInventory<String>(context, 'Shipping Address', [
      for (final a in widget.customer.addresses) (value: a.id, title: a.address, subtitle: a.label, search: a.label),
      (value: '', title: 'Type another address', subtitle: null, search: ''),
    ]);
    if (picked == null || !mounted) return;
    final id = picked.value == null || picked.value!.isEmpty ? null : picked.value;
    setState(() => _shipTo = id);
    widget.onShipTo(id);
    final a = _picked;
    widget.address.text = a?.address ?? '';
  }

  Widget _field(TextEditingController c, String label, IconData icon, {int max = 150, TextInputType? keyboard, List<TextInputFormatter>? format, int lines = 1}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          key: ValueKey('ship-$label'),
          controller: c,
          maxLength: max,
          minLines: 1,
          maxLines: lines,
          keyboardType: keyboard,
          inputFormatters: format,
          decoration: _deco(label, icon),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final a = _picked;
    return SalesDialog(
      title: 'Shipping Details',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _field(widget.project, 'Ref Project Outlet', Icons.wb_sunny_outlined),
        _field(widget.person, 'Shipping Contact Person', Icons.person_rounded, max: 120),
        _field(widget.phone, 'Shipping Contact Mobile Number', Icons.call_rounded, max: 20, keyboard: TextInputType.phone, format: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+\- ]'))]),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 0, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Padding(padding: EdgeInsets.only(top: 8), child: Icon(Icons.location_on_rounded, color: AppColors.inkSoft)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(a == null ? 'Shipping Address' : 'Shipping Address · ${a.label}', style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
                const SizedBox(height: 2),
                if (a != null)
                  Text(a.address, style: const TextStyle(fontSize: 17, height: 1.35, color: AppColors.ink))
                else
                  TextField(
                    key: const ValueKey('ship-Address'),
                    controller: widget.address,
                    maxLength: 500,
                    minLines: 1,
                    maxLines: 3,
                    decoration: const InputDecoration(hintText: 'Type the shipping address', counterText: '', isDense: true),
                  ),
              ]),
            ),
            if (widget.customer.addresses.isNotEmpty)
              IconButton(tooltip: 'Change shipping address', onPressed: _changeAddress, icon: const Icon(Icons.edit_rounded, color: AppColors.orange)),
          ]),
        ),
        _field(widget.referredBy, 'Referred By', Icons.record_voice_over_rounded),
      ]),
    );
  }
}

/// Select Terms: the unit's Sales Order terms to tick (default ones marked), plus terms of this
/// order not in the setup and any typed here. Gives the numbered text the order keeps.
class OrderTermsDialog extends StatefulWidget {
  const OrderTermsDialog({super.key, required this.choices, required this.text, required this.onChanged});
  final List<({String text, bool isDefault})> choices;
  final String text;
  final ValueChanged<String> onChanged;

  /// "1. a\n2. b" → ["a", "b"].
  static List<String> parse(String text) => [
        for (final l in text.split(RegExp(r'\r?\n')))
          if (l.replaceFirst(RegExp(r'^\s*\d+[.)]\s*'), '').trim() case final t when t.isNotEmpty) t,
      ];

  @override
  State<OrderTermsDialog> createState() => _OrderTermsDialogState();
}

class _OrderTermsDialogState extends State<OrderTermsDialog> {
  late final _all = <({String text, bool isDefault, bool own})>[
    for (final c in widget.choices) (text: c.text, isDefault: c.isDefault, own: false),
    for (final t in OrderTermsDialog.parse(widget.text))
      if (!widget.choices.any((c) => c.text == t)) (text: t, isDefault: false, own: true),
  ];
  late final _on = {...OrderTermsDialog.parse(widget.text)};
  final _new = TextEditingController();

  @override
  void dispose() {
    _new.dispose();
    super.dispose();
  }

  void _changed() {
    final picked = [for (final t in _all) if (_on.contains(t.text)) t.text];
    widget.onChanged([for (final (i, t) in picked.indexed) '${i + 1}. $t'].join('\n'));
  }

  void _add() {
    final t = _new.text.trim();
    if (t.isEmpty) return;
    setState(() {
      if (!_all.any((x) => x.text == t)) _all.add((text: t, isDefault: false, own: true));
      _on.add(t);
      _new.clear();
    });
    _changed();
  }

  @override
  Widget build(BuildContext context) => SalesDialog(
        title: 'Select Terms',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_all.isEmpty) const Padding(padding: EdgeInsets.only(bottom: 12), child: Text('No Sales Order terms in Terms & Conditions setup. Type one below.', style: TextStyle(color: AppColors.inkMuted))),
          for (final (i, t) in _all.indexed)
            InkWell(
              key: ValueKey('term-$i'),
              borderRadius: BorderRadius.circular(12),
              onTap: () {
                setState(() => _on.contains(t.text) ? _on.remove(t.text) : _on.add(t.text));
                _changed();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 24, child: Text('${i + 1}.', style: const TextStyle(fontSize: 15, color: AppColors.inkSoft))),
                  Icon(_on.contains(t.text) ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded, color: _on.contains(t.text) ? AppColors.accent : AppColors.inkSoft),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text.rich(TextSpan(text: t.text, style: const TextStyle(fontSize: 15, height: 1.35, color: AppColors.ink), children: [
                      TextSpan(
                        text: t.isDefault ? '\n(Default)' : t.own ? '\n(This order)' : '\n(Optional)',
                        style: TextStyle(fontSize: 13.5, color: t.isDefault ? AppColors.success : AppColors.orange),
                      ),
                    ])),
                  ),
                ]),
              ),
            ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('term-new'),
            controller: _new,
            maxLength: 1000,
            minLines: 1,
            maxLines: 3,
            onSubmitted: (_) => _add(),
            decoration: salesFieldDecoration('Add your own term').copyWith(counterText: '', suffixIcon: IconButton(tooltip: 'Add term', onPressed: _add, icon: const Icon(Icons.add_circle_rounded, color: AppColors.accent))),
          ),
        ]),
      );
}

/// Other Options of an order: type, sales force, customer PO with its date and amount, invoice
/// reference, remarks, payment term days and attachments.
class OrderOptionsDialog extends StatefulWidget {
  const OrderOptionsDialog({
    super.key,
    required this.type,
    required this.onType,
    required this.salesPersons,
    required this.salesPersonId,
    required this.onSalesPerson,
    required this.po,
    required this.poDate,
    required this.onPoDate,
    required this.poAmount,
    required this.invoice,
    required this.remarks,
    required this.termDays,
    required this.attachments,
    required this.files,
    required this.onAttach,
    required this.onRemoveSaved,
    required this.onRemoveFile,
    required this.today,
  });
  final String type;
  final ValueChanged<String> onType;
  final List<({String id, String name, String? designation})> salesPersons;
  final String? salesPersonId;
  final ValueChanged<String?> onSalesPerson;
  final TextEditingController po, poAmount, invoice, remarks, termDays;
  final DateTime? poDate;
  final ValueChanged<DateTime?> onPoDate;
  final List<OrderAttachment> attachments;
  final List<OrderFile> files;

  /// Picks a file; gives an error to show, or null.
  final Future<String?> Function() onAttach;
  final ValueChanged<String> onRemoveSaved;
  final ValueChanged<OrderFile> onRemoveFile;
  final DateTime today;

  @override
  State<OrderOptionsDialog> createState() => _OrderOptionsDialogState();
}

class _OrderOptionsDialogState extends State<OrderOptionsDialog> {
  late String _type = widget.type;
  late String? _person = widget.salesPersonId;
  late DateTime? _poDate = widget.poDate;
  String? _error;

  Widget _field(TextEditingController c, String label, IconData icon, {int max = 60, TextInputType? keyboard, List<TextInputFormatter>? format, int lines = 1}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          key: ValueKey('option-$label'),
          controller: c,
          maxLength: max,
          minLines: 1,
          maxLines: lines,
          keyboardType: keyboard,
          inputFormatters: format,
          decoration: _deco(label, icon),
        ),
      );

  Future<void> _pickPoDate() async {
    final d = await showDatePicker(context: context, initialDate: _poDate ?? widget.today, firstDate: DateTime(2000), lastDate: DateTime(widget.today.year + 2), helpText: 'Customer PO/Ref. Date');
    if (d == null || !mounted) return;
    setState(() => _poDate = d);
    widget.onPoDate(d);
  }

  Future<void> _attach() async {
    final e = await widget.onAttach();
    if (mounted) setState(() => _error = e);
  }

  Widget _fileRow(String name, String note, VoidCallback onRemove) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(children: [
          Icon(name.toLowerCase().endsWith('.pdf') ? Icons.picture_as_pdf_rounded : Icons.insert_drive_file_rounded, size: 20, color: AppColors.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, color: AppColors.ink)),
              Text(note, style: const TextStyle(fontSize: 12, color: AppColors.inkMuted)),
            ]),
          ),
          IconButton(tooltip: 'Remove $name', onPressed: onRemove, icon: const Icon(Icons.close_rounded, size: 20, color: AppColors.danger)),
        ]),
      );

  static String _size(int b) => b >= 1024 * 1024 ? '${(b / 1024 / 1024).toStringAsFixed(1)} MB' : '${(b / 1024).ceil()} KB';

  @override
  Widget build(BuildContext context) {
    final digits = [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)];
    return SalesDialog(
      title: 'Other Options',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DropdownButtonFormField<String>(
          initialValue: _type,
          isExpanded: true,
          decoration: salesFieldDecoration('Type'),
          items: [for (final t in SalesOrderApi.orderTypes) DropdownMenuItem(value: t, child: Text(SalesOrderApi.orderTypeLabels[t]!))],
          onChanged: (v) {
            setState(() => _type = v!);
            widget.onType(v!);
          },
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String?>(
          initialValue: widget.salesPersons.any((p) => p.id == _person) ? _person : null,
          isExpanded: true,
          decoration: salesFieldDecoration('Sales Force'),
          items: [
            const DropdownMenuItem<String?>(value: null, child: Text('None')),
            for (final p in widget.salesPersons) DropdownMenuItem<String?>(value: p.id, child: Text(p.name, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (v) {
            setState(() => _person = v);
            widget.onSalesPerson(v);
          },
        ),
        const SizedBox(height: 12),
        _field(widget.po, 'Customer PO/Ref.', Icons.edit_rounded),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(children: [
            Expanded(child: SalesTapField(label: 'Customer PO/Ref. Date', compact: true, value: _poDate == null ? null : quotationDate(_poDate!), icon: Icons.calendar_month_rounded, onTap: _pickPoDate)),
            if (_poDate != null)
              IconButton(
                tooltip: 'Clear date',
                onPressed: () {
                  setState(() => _poDate = null);
                  widget.onPoDate(null);
                },
                icon: const Icon(Icons.close_rounded),
              ),
          ]),
        ),
        _field(widget.poAmount, 'Customer PO Amount', Icons.payments_outlined, max: 16, keyboard: const TextInputType.numberWithOptions(decimal: true), format: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))]),
        _field(widget.invoice, 'Ref Invoice', Icons.receipt_rounded),
        _field(widget.remarks, 'Remarks', Icons.map_outlined, max: 500, lines: 3),
        _field(widget.termDays, 'Payment Term Days', Icons.schedule_rounded, keyboard: TextInputType.number, format: digits),
        for (final a in widget.attachments) _fileRow(a.name, 'Saved · ${_size(a.size)}', () => setState(() => widget.onRemoveSaved(a.id))),
        for (final f in widget.files) _fileRow(f.name, 'Uploads on save · ${_size(f.bytes.length)}', () => setState(() => widget.onRemoveFile(f))),
        if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_error!, style: const TextStyle(color: AppColors.danger))),
        Material(
          color: AppColors.accentSoft,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            key: const Key('order-attach'),
            borderRadius: BorderRadius.circular(16),
            onTap: _attach,
            child: const SizedBox(
              height: 52,
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.attach_file_rounded, color: AppColors.accentStrong),
                SizedBox(width: 8),
                Flexible(child: Text('Upload Attachment (Max 5MB)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.accentStrong))),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}
