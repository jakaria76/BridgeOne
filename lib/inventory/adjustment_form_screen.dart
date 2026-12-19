import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart';
import '../sales/sales_pricing.dart' show round3;
import '../widgets/animated_logo.dart';
import 'adjustment_api.dart';
import 'adjustment_screen.dart' show signedQty;
import 'inventory_widgets.dart';
import 'purchase_form_screen.dart' show ItemCodeScanner, scanItemCode;
import 'transfer_request_api.dart';

/// "Stock Adjustment" (the counted stock replaces the system's) or "Dispose" (stock thrown
/// away). Pops the number.
class AdjustmentFormScreen extends StatefulWidget {
  const AdjustmentFormScreen({super.key, required this.api, required this.scope, required this.dispose, this.scanner = scanItemCode});
  final AdjustmentApi api;
  final SalesScope scope;
  final bool dispose;
  final ItemCodeScanner scanner;

  static Future<String?> open(BuildContext context, {required AdjustmentApi api, required SalesScope scope, required bool dispose, ItemCodeScanner scanner = scanItemCode}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => AdjustmentFormScreen(api: api, scope: scope, dispose: dispose, scanner: scanner)));

  @override
  State<AdjustmentFormScreen> createState() => _AdjustmentFormScreenState();
}

class _AdjustmentFormScreenState extends State<AdjustmentFormScreen> {
  ({TransferRequestOptions base, List<AdjustmentGl> accounts, List<String> reasons})? _o;
  String? _error;
  var _saving = false;
  late DateTime _date = widget.api.today;
  ({String id, String name})? _office;
  TransferWarehouse? _warehouse;
  AdjustmentGl? _gl;
  final _remarks = TextEditingController(), _qty = TextEditingController();

  /// Stock in the warehouse; null while it loads or when that failed.
  Map<String, double>? _stock;
  String? _stockError;
  TransferItem? _item;
  String? _reason;

  /// Typed with "+" in this form.
  final _newReasons = <String>[];
  final _lines = <AdjustmentLine>[];

  bool get _dispose => widget.dispose;
  String get _title => _dispose ? 'Dispose' : 'Stock Adjustment';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _remarks.dispose();
    _qty.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final o = await widget.api.options(widget.scope);
      if (mounted) setState(() => _o = o);
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _toast(String text) => inventoryToast(context, text);

  List<TransferWarehouse> get _warehouses => [for (final w in _o!.base.warehouses) if (w.officeId == _office?.id) w];

  Future<void> _pickDate() async {
    final year = widget.api.today.year;
    final p = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(year - 1), lastDate: DateTime(year + 1, 12, 31), helpText: 'Created Date');
    if (p != null && mounted) setState(() => _date = p);
  }

  Future<void> _pickOffice() async {
    final p = await pickInventory<({String id, String name})>(context, 'Office', [for (final o in _o!.base.offices) (value: o, title: o.name, subtitle: null, search: '')]);
    if (p?.value == null || !mounted || p!.value!.id == _office?.id) return;
    setState(() => _office = p.value);
    await _setWarehouse(_warehouses.length == 1 ? _warehouses.single : null);
  }

  Future<void> _pickWarehouse() async {
    if (_warehouses.isEmpty) return _toast('This office has no warehouse you can use. Choose another office.');
    final p = await pickInventory<TransferWarehouse>(context, 'Warehouse', [for (final w in _warehouses) (value: w, title: w.name, subtitle: null, search: '')]);
    if (p?.value != null && mounted && p!.value!.id != _warehouse?.id) await _setWarehouse(p.value);
  }

  /// The items were counted in another warehouse, so they go.
  Future<void> _setWarehouse(TransferWarehouse? w) async {
    setState(() {
      _warehouse = w;
      _stock = _item = null;
      _qty.clear();
      _lines.clear();
    });
    if (w != null) await _loadStock(w);
  }

  Future<void> _loadStock(TransferWarehouse w) async {
    setState(() => _stockError = null);
    try {
      final stock = await widget.api.requests.stock(widget.scope, w.id);
      if (mounted && _warehouse?.id == w.id) setState(() => _stock = stock);
    } on SalesException catch (e) {
      if (mounted && _warehouse?.id == w.id) setState(() => _stockError = e.message);
    }
  }

  double _have(TransferItem i) => _stock![i.id] ?? 0;

  /// Only what is in stock can be disposed of.
  Iterable<TransferItem> get _items => _o!.base.items.where((i) => i.allowedIn(_warehouse!.id) && (!_dispose || _have(i) > 0));

  Future<void> _pickItem() async {
    final items = _items.toList();
    if (items.isEmpty) return _toast(_dispose ? 'Nothing is in stock in ${_warehouse!.name}.' : 'No item is allowed in ${_warehouse!.name}.');
    final p = await pickInventory<TransferItem>(context, 'Select Item', [for (final i in items) (value: i, title: i.name, subtitle: '${i.code} · ${i.uom} · stock ${inventoryFigure(_have(i))}', search: i.barcode ?? '')]);
    if (p?.value != null && mounted) setState(() => _item = p!.value);
  }

  Future<void> _scan() async {
    if (_warehouse == null || _stock == null) return _toast('Select the warehouse first.');
    FocusScope.of(context).unfocus();
    final code = (await widget.scanner(context))?.trim().toLowerCase();
    if (code == null || code.isEmpty || !mounted) return;
    final item = _o!.base.items.where((i) => i.code.toLowerCase() == code || i.barcode?.trim().toLowerCase() == code).firstOrNull;
    if (item == null) return _toast('No item has the code "$code".');
    if (!item.allowedIn(_warehouse!.id)) return _toast('${item.name} is not allowed in ${_warehouse!.name}.');
    if (_dispose && _have(item) <= 0) return _toast('${item.name} is not in stock in ${_warehouse!.name}.');
    setState(() => _item = item);
  }

  Future<void> _pickReason() async {
    final p = await pickInventory<String>(context, 'Reason', [for (final r in {..._newReasons, ..._o!.reasons}) (value: r, title: r, subtitle: null, search: '')], clearable: true);
    if (p != null && mounted) setState(() => _reason = p.value);
  }

  Future<void> _newReason() async {
    FocusScope.of(context).unfocus();
    final text = await showDialog<String>(context: context, builder: (_) => const _ReasonDialog());
    if (text == null || !mounted) return;
    setState(() {
      if (!_newReasons.contains(text)) _newReasons.insert(0, text);
      _reason = text;
    });
  }

  void _add() {
    FocusScope.of(context).unfocus();
    final item = _item, typed = double.tryParse(_qty.text.trim());
    if (_warehouse == null) return _toast('Select the warehouse first.');
    if (item == null) return _toast('Select the item.');
    if (typed == null) return _toast(_dispose ? 'Enter the quantity to dispose of.' : 'Enter the physical stock.');
    final system = _have(item), qty = round3(typed);
    if (_dispose && qty <= 0) return _toast('Enter a quantity greater than 0.');
    if (_dispose && qty > system) return _toast('Only ${inventoryFigure(system)} ${item.uom} in stock.');
    if (!_dispose && qty == system) return _toast('The physical stock is the same as the system stock.');
    final line = AdjustmentLine(item: item, system: system, physical: _dispose ? round3(system - qty) : qty, reason: _dispose ? '' : _reason ?? '');
    setState(() {
      // An item is counted once: a new count replaces the earlier one.
      final at = _lines.indexWhere((l) => l.item.id == item.id);
      at < 0 ? _lines.add(line) : _lines[at] = line;
      _item = null;
      _reason = null;
      _qty.clear();
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    if (_office == null) return _toast('Select the office.');
    if (_item != null) return _toast('Press Add to add ${_item!.name} first.');
    final input = AdjustmentInput(dispose: _dispose, date: _date, warehouseId: _warehouse?.id, gl: _gl, remarks: _remarks.text, lines: List.of(_lines));
    final invalid = AdjustmentApi.validate(input);
    if (invalid != null) return _toast(invalid);
    setState(() => _saving = true);
    try {
      final number = await widget.api.create(widget.scope, input);
      if (!mounted) return;
      setState(() => _saving = false);
      Navigator.of(context).pop(number);
    } on SalesException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _toast(e.message);
      // The stock may have changed meanwhile.
      if (_warehouse != null) await _loadStock(_warehouse!);
    }
  }

  // ── Page ───────────────────────────────────────────────────────────────────

  Widget _field(String label, String? value, VoidCallback? onTap, {String? hint, bool required = false, IconData icon = Icons.keyboard_arrow_down_rounded}) =>
      SalesTapField(label: label, value: value, placeholder: hint ?? label, icon: icon, required: required, onTap: onTap, greyed: onTap == null, showPlaceholder: true);

  Widget _label(String text, {bool required = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text.rich(TextSpan(text: text, children: [if (required) const TextSpan(text: ' *', style: TextStyle(color: AppColors.danger))]), style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
      );

  Widget _addItem() {
    final w = _warehouse, item = _item, ready = w != null && _stock != null;
    return InventoryCard(
      title: 'Add Item',
      trailing: IconButton(tooltip: 'Scan Item', visualDensity: VisualDensity.compact, onPressed: _scan, icon: const Icon(Icons.qr_code_scanner_rounded, color: AppColors.inkSoft)),
      children: [
        if (_stockError != null) QuotationProblem(text: _stockError!, onRetry: () => _loadStock(w!)),
        _field('Item', item == null ? null : '${item.code} - ${item.name}', ready ? _pickItem : null, hint: 'Select/Search Item', required: true),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _label(_dispose ? 'Current Stock' : 'System Stock'),
          Row(children: [
            Expanded(
              child: Container(
                height: 52,
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(color: const Color(0xFFE2E7F1), borderRadius: BorderRadius.circular(16)),
                child: w != null && !ready && _stockError == null
                    ? const LogoLoader(size: 24, wait: false)
                    : Text(item == null || !ready ? '' : '${inventoryFigure(_have(item))} ${item.uom}', style: const TextStyle(fontSize: 15.5, color: AppColors.ink)),
              ),
            ),
            IconButton(
              tooltip: 'Stock',
              icon: const Icon(Icons.info_rounded, color: AppColors.inkMuted),
              onPressed: () => _toast(w == null
                  ? 'Stock of the item in the chosen warehouse. Select the warehouse first.'
                  : item == null || !ready
                      ? 'Stock in ${w.name}. Select an item to see it.'
                      : '${item.name}: ${inventoryFigure(_have(item))} ${item.uom} in ${w.name}.'),
            ),
          ]),
        ]),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _label(_dispose ? 'Dispose Of Qty' : 'Physical Stock', required: true),
          InventoryQtyField(controller: _qty, uom: item?.uom),
        ]),
        if (!_dispose)
          Row(children: [
            Expanded(child: _field('Reason', _reason, _pickReason, hint: 'Select a Reason')),
            IconButton(tooltip: 'New Reason', onPressed: _newReason, icon: const Icon(Icons.add_rounded, color: AppColors.accent, size: 28)),
          ]),
        InventoryLightButton(label: 'Add', icon: Icons.add_rounded, onPressed: _add),
      ],
    );
  }

  Widget _line(int i) {
    final l = _lines[i];
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 0, 8),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l.item.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
            Text([l.item.code, if (l.reason.isNotEmpty) l.reason].join(' · '), style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
            Text(_dispose ? 'Stock ${inventoryFigure(l.system)} → ${inventoryFigure(l.physical)}' : 'System ${inventoryFigure(l.system)} · Physical ${inventoryFigure(l.physical)}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
          ]),
        ),
        const SizedBox(width: 8),
        Text('${signedQty(l.change)} ${l.item.uom}', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: l.change < 0 ? AppColors.danger : const Color(0xFF166534))),
        IconButton(tooltip: 'Remove', onPressed: () => setState(() => _lines.removeAt(i)), icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger)),
      ]),
    );
  }

  List<Widget> _cards() => [
        InventoryCard(title: _title, children: [
          _field('Created Date', orderDate(_date), _pickDate, required: true, icon: Icons.calendar_month_rounded),
          _field('Office', _office?.name, _pickOffice, required: true),
          _field('Warehouse', _warehouse?.name, _office == null ? null : _pickWarehouse, required: true),
          if (_dispose)
            _field('Dispose GL', _gl?.name, () async {
              if (_o!.accounts.isEmpty) return _toast('No expense account yet. Add one in the ERP (Chart of Accounts).');
              final p = await pickInventory<AdjustmentGl>(context, 'Dispose GL', [for (final a in _o!.accounts) (value: a, title: a.name, subtitle: null, search: '')]);
              if (p?.value != null && mounted) setState(() => _gl = p!.value);
            }, required: true),
          TextField(controller: _remarks, maxLength: 500, textCapitalization: TextCapitalization.sentences, decoration: salesFieldDecoration('Remarks').copyWith(counterText: '')),
        ]),
        _addItem(),
        InventoryCard(title: 'Items (${_lines.length})', children: [
          if (_lines.isEmpty) const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No items yet', text: 'Pick or scan an item above and add it.'),
          for (final (i, _) in _lines.indexed) _line(i),
        ]),
      ];

  @override
  Widget build(BuildContext context) {
    final ready = _o != null;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.dark,
          child: SoftBackground(
            child: SafeArea(
              bottom: false,
              child: Column(children: [
                QuotationHeader(title: _title),
                Expanded(
                  child: !ready
                      ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                      : SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(12, 18, 12, 24),
                          // What is being saved cannot change under it.
                          child: AbsorbPointer(
                            absorbing: _saving,
                            child: Column(children: [for (final c in _cards()) Padding(padding: const EdgeInsets.only(bottom: 18), child: c)]),
                          ),
                        ),
                ),
                Container(
                  padding: EdgeInsets.fromLTRB(12, 10, 12, 10 + MediaQuery.paddingOf(context).bottom),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.75), border: const Border(top: BorderSide(color: Colors.white))),
                  child: SalesPrimaryButton(label: 'Save', busy: _saving, onPressed: ready && !_saving ? _save : null),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// A reason that is not in the list yet.
class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog();

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _set() {
    final v = _text.text.replaceAll('|', '/').trim();
    if (v.isNotEmpty) Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('New Reason', style: TextStyle(fontSize: 18)),
        content: TextField(controller: _text, autofocus: true, maxLength: 100, textCapitalization: TextCapitalization.sentences, onSubmitted: (_) => _set(), decoration: salesFieldDecoration('Reason').copyWith(counterText: '')),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')), FilledButton(onPressed: _set, child: const Text('Add'))],
      );
}
