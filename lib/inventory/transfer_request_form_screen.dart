import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart';
import '../sales/sales_pricing.dart' show round3;
import '../widgets/animated_logo.dart';
import 'inventory_widgets.dart';
import 'transfer_request_api.dart';

/// Create Transfer Request, as the ERP's form: Request Information, Item Filter, Add Item,
/// Items, then Save & New or Save. Pops the saved request's number.
class TransferRequestFormScreen extends StatefulWidget {
  const TransferRequestFormScreen({super.key, required this.api, required this.scope, this.onSaved});
  final TransferRequestApi api;
  final SalesScope scope;

  /// Told of each saved request, also when the form stays open (Save & New).
  final VoidCallback? onSaved;

  static Future<String?> open(BuildContext context, {required TransferRequestApi api, required SalesScope scope, VoidCallback? onSaved}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => TransferRequestFormScreen(api: api, scope: scope, onSaved: onSaved)));

  @override
  State<TransferRequestFormScreen> createState() => _TransferRequestFormScreenState();
}

class _TransferRequestFormScreenState extends State<TransferRequestFormScreen> {
  TransferRequestOptions? _o;
  String? _error;

  /// 'new' or 'save' while saving.
  String? _busy;
  final _scroll = ScrollController();

  // Request Information
  late DateTime _date = widget.api.today, _expected = widget.api.today;
  String? _officeId, _warehouseId;
  ({String id, String name})? _requestTo;
  var _itemType = transferRequestItemTypes.first;
  ({String id, String number})? _order;
  final _remarks = TextEditingController();

  // Item Filter
  ({String id, String name})? _supplier;
  String? _type, _category, _sub, _minor;

  // Add Item
  TransferItem? _item;
  final _qty = TextEditingController();
  final _batch = TextEditingController();

  /// Stock in the requesting warehouse; null while it loads.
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
    _scroll.dispose();
    for (final c in [_remarks, _qty, _batch]) {
      c.dispose();
    }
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

  // ── Request Information ────────────────────────────────────────────────────

  Future<void> _pickDay(DateTime value, String label, ValueChanged<DateTime> set) async {
    final year = widget.api.today.year;
    final p = await showDatePicker(context: context, initialDate: value, firstDate: DateTime(year - 1), lastDate: DateTime(year + 2, 12, 31), helpText: label);
    if (p != null && mounted) setState(() => set(p));
  }

  Future<({T? value})?> _pick<T>(String title, List<InventoryChoice<T>> options, {bool clearable = false}) => pickInventory(context, title, options, clearable: clearable);

  Future<void> _pickOffice() async {
    final o = _o!;
    if (o.offices.isEmpty) return _toast('No office is open to your login. Ask your administrator.');
    final p = await _pick<String>('Requesting Office', [for (final x in o.offices) (value: x.id, title: x.name, subtitle: null, search: '')]);
    if (p == null || p.value == _officeId || !mounted) return;
    setState(() => _officeId = p.value);
    _setWarehouse(null);
  }

  bool get _noWarehouse => _officeId != null && !_o!.warehouses.any((w) => w.officeId == _officeId);

  Future<void> _pickWarehouse() async {
    if (_noWarehouse) return _toast('This office has no warehouse you can use. Add one in the ERP or choose another office.');
    final p = await _pick<String>('Requesting Warehouse', [for (final w in _o!.warehouses) if (w.officeId == _officeId) (value: w.id, title: w.name, subtitle: null, search: '')]);
    if (p != null && p.value != _warehouseId && mounted) _setWarehouse(p.value);
  }

  void _setWarehouse(String? id) {
    setState(() {
      _warehouseId = id;
      if (_item != null && !_item!.allowedIn(id)) _item = null;
    });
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
      final stock = await widget.api.stock(widget.scope, id);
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

  Iterable<TransferItem> get _byType => _o!.items.where((i) => i.allowedIn(_warehouseId) && (_supplier == null || i.supplierIds.contains(_supplier!.id)) && (_type == null || i.itemType == _type));
  Iterable<TransferItem> get _byCategory => _byType.where((i) => _category == null || i.category == _category);
  Iterable<TransferItem> get _bySub => _byCategory.where((i) => _sub == null || i.subCategory == _sub);
  Iterable<TransferItem> get _pickable => _bySub.where((i) => _minor == null || i.minorCategory == _minor);

  static List<String> _names(Iterable<String?> values) => {for (final v in values) ?v}.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

  Future<void> _pickName(String title, Iterable<String?> values, void Function(String?) set) async {
    final p = await _pick<String>(title, [for (final v in _names(values)) (value: v, title: v, subtitle: null, search: '')], clearable: true);
    if (p != null && mounted) {
      setState(() {
        set(p.value);
        // The picked item may no longer be in the filter.
        if (_item != null && !_pickable.contains(_item)) _item = null;
      });
    }
  }

  Future<void> _pickItem() async {
    final stock = _stock;
    final p = await _pick<TransferItem>('Select Item', [
      for (final i in _pickable)
        (value: i, title: i.name, subtitle: [i.code, i.uom, if (_warehouseId != null && stock != null && !_stockFailed) 'stock ${transferQty(stock[i.id] ?? 0)}'].join(' · '), search: i.barcode ?? ''),
    ]);
    if (p?.value == null || !mounted) return;
    setState(() {
      _item = p!.value;
      _batch.text = _item!.batch ? TransferRequestApi.batchCode(_item!.code, _date, _lines.length + 1) : '';
    });
  }

  void _add() {
    FocusScope.of(context).unfocus();
    final item = _item;
    if (item == null) return _toast('Select the item.');
    final qty = round3(double.tryParse(_qty.text.trim()) ?? 0);
    if (!(qty > 0)) return _toast('Enter a quantity greater than 0.');
    final batch = item.batch && _batch.text.trim().isNotEmpty ? 'Batch: ${_batch.text.trim()}' : null;
    setState(() {
      // The same item again adds to its line.
      final at = _lines.indexWhere((l) => l.itemId == item.id);
      if (at >= 0) {
        _lines[at] = _lines[at].withQty(round3(_lines[at].qty + qty), remarks: batch);
      } else {
        _lines.add(TransferRequestLine(itemId: item.id, code: item.code, name: item.name, uom: item.uom, qty: qty, remarks: batch));
      }
      _item = null;
      _qty.clear();
      _batch.clear();
    });
  }

  Future<void> _editQty(int at) async {
    final line = _lines[at];
    final qty = await showDialog<double>(context: context, builder: (_) => InventoryQtyDialog(name: line.name, uom: line.uom, qty: line.qty));
    if (qty != null && mounted) setState(() => _lines[at] = line.withQty(qty));
  }

  // ── Saving ─────────────────────────────────────────────────────────────────

  Future<void> _save(bool andNew) async {
    if (_busy != null) return;
    FocusScope.of(context).unfocus();
    final input = TransferRequestInput(date: _date, expectedDate: _expected, warehouseId: _warehouseId, itemType: _itemType, requestTo: _requestTo, salesOrder: _order, remarks: _remarks.text, lines: List.of(_lines));
    final invalid = TransferRequestApi.validate(input);
    if (invalid != null) return _toast(invalid);
    setState(() => _busy = andNew ? 'new' : 'save');
    try {
      final saved = await widget.api.create(widget.scope, input);
      widget.onSaved?.call();
      if (!mounted) return;
      if (!andNew) {
        setState(() => _busy = null);
        Navigator.of(context).pop(saved.number);
        return;
      }
      setState(_clear);
      if (_scroll.hasClients) _scroll.jumpTo(0);
      _toast('${saved.number} saved.');
    } on SalesException catch (e) {
      if (!mounted) return;
      setState(() => _busy = null);
      _toast(e.message);
    }
  }

  /// A fresh form, as the ERP's Save & New opens.
  void _clear() {
    _busy = null;
    _date = _expected = widget.api.today;
    _officeId = _warehouseId = null;
    _requestTo = null;
    _itemType = transferRequestItemTypes.first;
    _order = null;
    _supplier = null;
    _type = _category = _sub = _minor = null;
    _item = null;
    _stock = const {};
    _stockFailed = false;
    _lines.clear();
    for (final c in [_remarks, _qty, _batch]) {
      c.clear();
    }
  }

  // ── Page ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final o = _o;
    final ready = o != null && _busy == null;
    return PopScope(
      canPop: _busy == null,
      child: Scaffold(
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.dark,
          child: SoftBackground(
            child: SafeArea(
              bottom: false,
              child: Column(children: [
                const QuotationHeader(title: 'Create Transfer Request'),
                Expanded(
                  child: o == null
                      ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                      : SingleChildScrollView(
                          controller: _scroll,
                          padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
                          child: Column(children: [_info(o), const SizedBox(height: 18), _filter(o), const SizedBox(height: 18), _addCard(), const SizedBox(height: 18), _items()]),
                        ),
                ),
                Container(
                  padding: EdgeInsets.fromLTRB(12, 10, 12, 10 + MediaQuery.paddingOf(context).bottom),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.75), border: const Border(top: BorderSide(color: Colors.white))),
                  child: Row(children: [
                    Expanded(child: SalesPrimaryButton(label: 'Save & New', busy: _busy == 'new', onPressed: ready ? () => _save(true) : null)),
                    const SizedBox(width: 10),
                    Expanded(child: SalesPrimaryButton(label: 'Save', icon: Icons.save_rounded, busy: _busy == 'save', onPressed: ready ? () => _save(false) : null)),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _card(String title, List<Widget> children) => InventoryCard(title: title, children: children);

  /// A field that opens a picker; greyed when it cannot be used yet.
  Widget _field(String label, String? value, VoidCallback? onTap, {String? hint, bool required = false, IconData icon = Icons.keyboard_arrow_down_rounded}) =>
      SalesTapField(label: label, value: value, placeholder: hint, icon: icon, required: required, onTap: onTap, greyed: onTap == null, showPlaceholder: hint != null);

  Widget _info(TransferRequestOptions o) => _card('Request Information', [
        _field('Request Date', orderDate(_date), () => _pickDay(_date, 'Request Date', (v) => _date = v), required: true, icon: Icons.calendar_month_rounded),
        _field('To/Requesting Office', o.offices.where((x) => x.id == _officeId).firstOrNull?.name, _pickOffice, required: true),
        _field('To/Requesting Warehouse', o.warehouses.where((w) => w.id == _warehouseId).firstOrNull?.name, _officeId == null ? null : _pickWarehouse, hint: _noWarehouse ? 'No warehouse in this office' : null, required: true),
        _field('Request To', _requestTo?.name, () async {
          final p = await _pick<({String id, String name})>('Request To', [for (final e in o.employees) (value: (id: e.id, name: e.name), title: e.name, subtitle: e.code, search: e.phone ?? '')], clearable: true);
          if (p != null && mounted) setState(() => _requestTo = p.value);
        }),
        _field('Item Type', _itemType, () async {
          final p = await _pick<String>('Item Type', [for (final t in transferRequestItemTypes) (value: t, title: t, subtitle: null, search: '')]);
          if (p?.value != null && mounted) setState(() => _itemType = p!.value!);
        }, required: true),
        _field('Expected Date', orderDate(_expected), () => _pickDay(_expected, 'Expected Date', (v) => _expected = v), required: true, icon: Icons.calendar_month_rounded),
        _field('Sales Order', _order?.number, () async {
          final p = await _pick<({String id, String number})>('Sales Order', [for (final s in o.salesOrders) (value: s, title: s.number, subtitle: null, search: '')], clearable: true);
          if (p != null && mounted) setState(() => _order = p.value);
        }),
        TextField(controller: _remarks, maxLength: 500, minLines: 1, maxLines: 4, textCapitalization: TextCapitalization.sentences, decoration: salesFieldDecoration('Remarks').copyWith(counterText: '')),
      ]);

  Widget _filter(TransferRequestOptions o) => _card('Item Filter', [
        _field('Supplier', _supplier?.name, () async {
          final p = await _pick<({String id, String name})>('Supplier', [for (final s in o.suppliers) (value: (id: s.id, name: s.name), title: s.name, subtitle: s.code, search: '')], clearable: true);
          if (p == null || !mounted) return;
          setState(() {
            _supplier = p.value;
            _category = _sub = _minor = null;
            if (_item != null && !_pickable.contains(_item)) _item = null;
          });
        }, hint: 'Select Supplier'),
        _field('Item Type', _type, () => _pickName('Item Type', o.items.map((i) => i.itemType), (v) {
              _type = v;
              _category = _sub = _minor = null;
            })),
        _field('Category', _category, () => _pickName('Category', _byType.map((i) => i.category), (v) {
              _category = v;
              _sub = _minor = null;
            }), hint: 'Select Category'),
        _field('Sub Category', _sub, _category == null ? null : () => _pickName('Sub Category', _byCategory.map((i) => i.subCategory), (v) {
              _sub = v;
              _minor = null;
            }), hint: 'Select Sub Category'),
        _field('Minor Category', _minor, _sub == null ? null : () => _pickName('Minor Category', _bySub.map((i) => i.minorCategory), (v) => _minor = v), hint: 'Select Minor Category'),
      ]);

  Widget _addCard() {
    final item = _item, stock = _stock;
    final warehouse = _o!.warehouses.where((w) => w.id == _warehouseId).firstOrNull;
    final have = item == null ? 0.0 : stock?[item.id] ?? 0;
    return _card('Add Item', [
      _field('Select Item', item == null ? null : '${item.code} - ${item.name}', _pickItem, hint: 'Select/Search Item', required: true),
      if (item != null && item.batch) TextField(controller: _batch, maxLength: 60, decoration: salesFieldDecoration('Batch Code').copyWith(counterText: '')),
      Column(children: [
        Row(children: [
          const Expanded(child: Text.rich(TextSpan(text: 'Quantity', children: [TextSpan(text: ' *', style: TextStyle(color: AppColors.danger))]), style: TextStyle(fontSize: 14, color: AppColors.inkSoft))),
          if (stock == null) const LogoLoader(size: 20, wait: false) else Text(_stockFailed ? '—' : transferQty(have), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.ink)),
          IconButton(
            tooltip: 'Stock',
            visualDensity: VisualDensity.compact,
            onPressed: () => _toast(warehouse == null
                ? 'Stock in the requesting warehouse. Select the warehouse first.'
                : _stockFailed
                    ? 'The stock of ${warehouse.name} could not be loaded.'
                    : item == null
                        ? 'Stock in ${warehouse.name}. Select an item to see it.'
                        : '${item.name}: ${transferQty(have)} ${item.uom} in ${warehouse.name}.'),
            icon: const Icon(Icons.info_rounded, size: 20, color: AppColors.accent),
          ),
        ]),
        TextField(
          controller: _qty,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [inventoryQtyInput],
          decoration: InputDecoration(
            hintText: 'Quantity',
            suffixText: item?.uom,
            fillColor: Colors.white.withValues(alpha: 0.85),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Color(0xFFDDE6F5))),
          ),
        ),
      ]),
      SalesPrimaryButton(label: 'Add', onPressed: _add),
    ]);
  }

  Widget _items() => _card('Items (${_lines.length})', [
        if (_lines.isEmpty) const QuotationEmpty(icon: Icons.inbox_rounded, title: 'Nothing here', text: 'No item added yet.'),
        for (final (i, l) in _lines.indexed)
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 0, 8),
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(14)),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(l.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                  Text([l.code, ?l.remarks].join(' · '), style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                ]),
              ),
              TextButton(onPressed: () => _editQty(i), child: Text('${quotationQty(l.qty)} ${l.uom}', style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700))),
              IconButton(tooltip: 'Remove', onPressed: () => setState(() => _lines.removeAt(i)), icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger)),
            ]),
          ),
      ]);
}
