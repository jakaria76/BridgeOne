import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/soft_background.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart';
import '../widgets/animated_logo.dart';
import 'inventory_add_item.dart';
import 'inventory_widgets.dart';
import 'store_requisition_api.dart';
import 'transfer_request_api.dart';

/// Create Requisition, or Edit Requisition for [old]. Pops the saved requisition's number.
class StoreRequisitionFormScreen extends StatefulWidget {
  const StoreRequisitionFormScreen({super.key, required this.api, required this.scope, this.old});
  final StoreRequisitionApi api;
  final SalesScope scope;
  final StoreRequisition? old;

  static Future<String?> open(BuildContext context, {required StoreRequisitionApi api, required SalesScope scope, StoreRequisition? old}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoreRequisitionFormScreen(api: api, scope: scope, old: old)));

  @override
  State<StoreRequisitionFormScreen> createState() => _StoreRequisitionFormScreenState();
}

class _StoreRequisitionFormScreenState extends State<StoreRequisitionFormScreen> {
  StoreRequisitionOptions? _o;
  String? _error;
  var _saving = false;

  late DateTime _date = widget.old?.date ?? widget.api.today, _expected = widget.old?.expectedDate ?? _date;
  var _forType = requisitionForTypes.first;
  RequisitionParty? _party;
  String? _officeId, _warehouseId;
  late final _remarks = TextEditingController(text: widget.old?.remarks);

  /// Stock in the warehouse; null while it loads.
  Map<String, double>? _stock = const {};
  var _stockFailed = false;
  final _lines = <TransferRequestLine>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_remarks]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final o = await widget.api.options(widget.scope);
      if (!mounted) return;
      final old = widget.old;
      setState(() {
        _o = o;
        if (old == null) {
          _party = o.me;
          _officeId = o.myOfficeId;
          return;
        }
        if (requisitionForTypes.contains(old.forType)) _forType = old.forType;
        if (old.forName.isNotEmpty) _party = (id: old.forId ?? _partyId(o, old.forName), name: old.forName);
        _officeId = old.officeId;
        _lines.addAll([for (final l in old.lines) TransferRequestLine(itemId: l.itemId, code: l.code, name: l.name, uom: l.uom, qty: l.qty, remarks: l.remarks)]);
      });
      if (old != null && o.base.warehouses.any((w) => w.id == old.warehouseId)) _setWarehouse(old.warehouseId);
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  /// The id of an employee or project saved only by name.
  String _partyId(StoreRequisitionOptions o, String name) => switch (_forType) {
        'Employee' => o.base.employees.where((e) => e.name == name).firstOrNull?.id,
        'Project' => o.projects.where((p) => p.name == name).firstOrNull?.id,
        _ => null,
      } ??
      name;

  void _toast(String text) => inventoryToast(context, text);

  // ── Requisition Info ───────────────────────────────────────────────────────

  Future<void> _pickDay(DateTime value, String label, ValueChanged<DateTime> set) async {
    final year = widget.api.today.year;
    final p = await showDatePicker(context: context, initialDate: value, firstDate: DateTime(year - 1), lastDate: DateTime(year + 2, 12, 31), helpText: label);
    if (p != null && mounted) setState(() => set(p));
  }

  Future<void> _pickForType() async {
    final p = await pickInventory<String>(context, 'Requisition For', [for (final t in requisitionForTypes) (value: t, title: t, subtitle: null, search: '')]);
    if (p?.value == null || p!.value == _forType || !mounted) return;
    setState(() {
      _forType = p.value!;
      _party = _forType == 'Employee' ? _o!.me : null;
    });
  }

  Future<void> _pickParty() async {
    final o = _o!;
    final options = <InventoryChoice<RequisitionParty>>[
      if (_forType == 'Employee') for (final e in o.base.employees) (value: (id: e.id, name: e.name), title: e.name, subtitle: e.code, search: e.phone ?? ''),
      if (_forType == 'Department') for (final d in o.departments) (value: (id: d, name: d), title: d, subtitle: null, search: ''),
      if (_forType == 'Project') for (final p in o.projects) (value: p, title: p.name, subtitle: null, search: ''),
    ];
    if (options.isEmpty) return _toast('No ${_forType.toLowerCase()} yet. Add one in the ERP.');
    final p = await pickInventory<RequisitionParty>(context, _forType, options);
    if (p != null && mounted) setState(() => _party = p.value);
  }

  Future<void> _pickOffice() async {
    final offices = _o!.base.offices;
    if (offices.isEmpty) return _toast('No office is open to your login. Ask your administrator.');
    final p = await pickInventory<String>(context, 'Office', [for (final x in offices) (value: x.id, title: x.name, subtitle: null, search: '')]);
    if (p == null || p.value == _officeId || !mounted) return;
    setState(() => _officeId = p.value);
    _setWarehouse(null);
  }

  bool get _noWarehouse => _officeId != null && !_o!.base.warehouses.any((w) => w.officeId == _officeId);

  Future<void> _pickWarehouse() async {
    if (_noWarehouse) return _toast('This office has no warehouse you can use. Add one in the ERP or choose another office.');
    final p = await pickInventory<String>(context, 'Warehouse', [for (final w in _o!.base.warehouses) if (w.officeId == _officeId) (value: w.id, title: w.name, subtitle: null, search: '')]);
    if (p != null && p.value != _warehouseId && mounted) _setWarehouse(p.value);
  }

  void _setWarehouse(String? id) {
    setState(() => _warehouseId = id);
    _loadStock();
  }

  Future<void> _loadStock() async {
    final id = _warehouseId;
    setState(() {
      _stock = id == null ? const {} : null;
      _stockFailed = false;
    });
    if (id == null) return;
    try {
      final stock = await widget.api.requests.stock(widget.scope, id);
      if (mounted && _warehouseId == id) setState(() => _stock = stock);
    } on SalesException catch (e) {
      if (!mounted || _warehouseId != id) return;
      setState(() {
        _stock = const {};
        _stockFailed = true;
      });
      _toast(e.message);
    }
  }

  // ── Items ──────────────────────────────────────────────────────────────────

  Future<void> _editQty(int at) async {
    final line = _lines[at];
    final qty = await showDialog<double>(context: context, builder: (_) => InventoryQtyDialog(name: line.name, uom: line.uom, qty: line.qty));
    if (qty != null && mounted) setState(() => _lines[at] = line.withQty(qty));
  }

  // ── Saving ─────────────────────────────────────────────────────────────────

  Future<void> _save() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    final input = StoreRequisitionInput(date: _date, expectedDate: _expected, forType: _forType, party: _party, warehouseId: _warehouseId, remarks: _remarks.text, lines: List.of(_lines));
    final invalid = StoreRequisitionApi.validate(input);
    if (invalid != null) return _toast(invalid);
    setState(() => _saving = true);
    try {
      final old = widget.old;
      String number;
      if (old == null) {
        number = await widget.api.create(widget.scope, input);
      } else {
        await widget.api.update(widget.scope, old, input);
        number = old.number;
      }
      if (!mounted) return;
      setState(() => _saving = false);
      Navigator.of(context).pop(number);
    } on SalesException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _toast(e.message);
    }
  }

  // ── Page ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final o = _o;
    const gap = SizedBox(height: 18);
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.dark,
          child: SoftBackground(
            child: SafeArea(
              bottom: false,
              child: Column(children: [
                QuotationHeader(title: widget.old == null ? 'Create Requisition' : 'Edit Requisition'),
                Expanded(
                  child: o == null
                      ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                      : SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
                          child: Column(children: [_info(o), gap, _addCard(), gap, _items()]),
                        ),
                ),
                InventorySaveBar(total: _lines.isEmpty ? null : _lines.fold<double>(0, (t, l) => t + l.qty), saving: _saving, onSave: o == null ? null : _save),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _field(String label, String? value, VoidCallback? onTap, {String? hint, bool required = false, IconData icon = Icons.keyboard_arrow_down_rounded}) =>
      SalesTapField(label: label, value: value, placeholder: hint, icon: icon, required: required, onTap: onTap, greyed: onTap == null, showPlaceholder: hint != null);

  Widget _info(StoreRequisitionOptions o) {
    // The number carries the office and the month, so an edit keeps them.
    final editing = widget.old != null;
    return InventoryCard(title: 'Requisition Info', children: [
      _field('Requisition For', _forType, _pickForType),
      _field('Create Date', orderDate(_date), editing ? null : () => _pickDay(_date, 'Create Date', (v) => _date = v), required: true, icon: Icons.calendar_month_rounded),
      _field(_forType, _party?.name, _pickParty, required: true),
      _field('Office', o.base.offices.where((x) => x.id == _officeId).firstOrNull?.name ?? widget.old?.office, editing && _officeId != null ? null : _pickOffice, required: true),
      _field('Warehouse', o.base.warehouses.where((w) => w.id == _warehouseId).firstOrNull?.name, _officeId == null ? null : _pickWarehouse, hint: _noWarehouse ? 'No warehouse in this office' : 'Warehouse', required: true),
      _field('Expected Date', orderDate(_expected), () => _pickDay(_expected, 'Expected Date', (v) => _expected = v), required: true, icon: Icons.calendar_month_rounded),
      TextField(controller: _remarks, maxLength: 500, minLines: 1, maxLines: 4, textCapitalization: TextCapitalization.sentences, decoration: salesFieldDecoration('Remarks').copyWith(counterText: '')),
    ]);
  }

  Widget _addCard() => InventoryAddItem(
        items: _o!.base.items,
        warehouse: _o!.base.warehouses.where((w) => w.id == _warehouseId).firstOrNull,
        stock: _stock,
        stockFailed: _stockFailed,
        date: _date,
        lineCount: _lines.length,
        qtyLabel: 'Request Quantity',
        onAdd: (l) => setState(() => addInventoryLine(_lines, l)),
      );

  Widget _items() => InventoryCard(title: 'Items (${_lines.length})', children: [
        if (_lines.isEmpty) const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No items yet', text: 'Pick an item above and add it to build the requisition.'),
        for (final (i, l) in _lines.indexed)
          InventoryLineTile(
            line: l,
            stock: _warehouseId == null || _stockFailed || _stock == null ? null : _stock![l.itemId] ?? 0,
            onQty: () => _editQty(i),
            onRemove: () => setState(() => _lines.removeAt(i)),
          ),
      ]);
}
