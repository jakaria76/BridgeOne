import 'dart:async';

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
import 'transfer_api.dart';
import 'transfer_request_api.dart';

/// Direct Transfer, or Transfer Out against an approved [request] (its warehouse and open
/// quantities are filled in). Pops the saved transfer's number.
class TransferFormScreen extends StatefulWidget {
  const TransferFormScreen({super.key, required this.api, required this.scope, this.request, this.onSaved});
  final TransferApi api;
  final SalesScope scope;
  final OpenTransferRequest? request;

  /// Told of each saved transfer, also when the form stays open (Save & New).
  final VoidCallback? onSaved;

  static Future<String?> open(BuildContext context, {required TransferApi api, required SalesScope scope, OpenTransferRequest? request, VoidCallback? onSaved}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => TransferFormScreen(api: api, scope: scope, request: request, onSaved: onSaved)));

  @override
  State<TransferFormScreen> createState() => _TransferFormScreenState();
}

class _TransferFormScreenState extends State<TransferFormScreen> {
  TransferRequestOptions? _o;
  List<TransferVehicle> _vehicles = const [];
  String? _error;

  /// 'new' or 'save' while saving.
  String? _busy;
  final _scroll = ScrollController();

  /// Save & New goes on with a form that fulfils no request.
  late OpenTransferRequest? _request = widget.request;

  // Transfer Information
  var _directIn = false, _supplierWise = false;
  ({String id, String name})? _supplier;
  late DateTime _date = widget.api.today;
  String? _fromOffice, _from, _toOffice, _to;
  final _remarks = TextEditingController();

  // Stock and sources of the sending warehouse; null while they load.
  Map<String, double>? _stock = const {};
  ({List<TransferSource> grns, List<TransferSource> production})? _sources = (grns: const [], production: const []);
  var _loadFailed = false;

  // Add From Source
  TransferSource? _grn, _production;
  var _adding = false;
  final _usedGrns = <String>{}, _usedProduction = <String>{};

  // Add Item
  TransferItem? _item;
  final _qty = TextEditingController(), _batch = TextEditingController();

  // Transportation Details
  var _newVehicle = false;
  final _vehicleNo = TextEditingController(), _vehicleName = TextEditingController();
  ({String id, String name})? _driver;
  final _driverName = TextEditingController(), _phone = TextEditingController(), _code = TextEditingController();

  final _lines = <TransferRequestLine>[];

  List<TextEditingController> get _texts => [_remarks, _qty, _batch, _vehicleNo, _vehicleName, _driverName, _phone, _code];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    for (final c in _texts) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final (o, vehicles) = await (widget.api.requests.options(widget.scope), widget.api.vehicles(widget.scope)).wait;
      if (!mounted) return;
      final r = _request;
      if (r != null && !o.warehouses.any((w) => w.id == r.to.id)) {
        setState(() => _error = 'Request ${r.number} is for ${r.to.warehouse}, a warehouse your login cannot use. Ask your administrator.');
        return;
      }
      setState(() {
        _o = o;
        _vehicles = vehicles;
        if (r == null) return;
        _toOffice = r.to.officeId;
        _to = r.to.id;
        for (final l in r.lines) {
          final open = round3(l.qty - l.processedQty);
          if (open > 0) _addLine(TransferRequestLine(itemId: l.itemId, code: l.code, name: l.name, uom: l.uom, qty: open));
        }
      });
      final from = o.warehouses.where((w) => w.id == r?.from.id).firstOrNull;
      if (from != null) {
        setState(() => _fromOffice = from.officeId);
        _setFrom(from.id);
      }
    } on ParallelWaitError catch (e) {
      final errors = e.errors as (AsyncError?, AsyncError?);
      final first = (errors.$1 ?? errors.$2)!.error;
      if (first is! SalesException) rethrow;
      if (mounted) setState(() => _error = first.message);
    }
  }

  void _toast(String text) => inventoryToast(context, text);

  // ── Transfer Information ───────────────────────────────────────────────────

  List<TransferWarehouse> _warehousesOf(String? office) => [for (final w in _o!.warehouses) if (w.officeId == office) w];
  String? _warehouseName(String? id) => _o!.warehouses.where((w) => w.id == id).firstOrNull?.name;

  Future<void> _pickDate() async {
    final year = widget.api.today.year;
    final p = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(year - 1), lastDate: DateTime(year + 2, 12, 31), helpText: 'Transfer Date');
    if (p != null && mounted) setState(() => _date = p);
  }

  Future<String?> _pickOffice(String title, String? now) async {
    final o = _o!;
    if (o.offices.isEmpty) {
      _toast('No office is open to your login. Ask your administrator.');
      return null;
    }
    final p = await pickInventory<String>(context, title, [for (final x in o.offices) (value: x.id, title: x.name, subtitle: null, search: '')]);
    return p == null || p.value == now || !mounted ? null : p.value;
  }

  Future<String?> _pickWarehouse(String title, String office, {String? except}) async {
    final all = _warehousesOf(office);
    if (all.isEmpty) {
      _toast('This office has no warehouse you can use. Add one in the ERP or choose another office.');
      return null;
    }
    final p = await pickInventory<String>(context, title, [for (final w in all) if (w.id != except) (value: w.id, title: w.name, subtitle: null, search: '')]);
    return mounted ? p?.value : null;
  }

  void _setFrom(String? id) {
    setState(() {
      _from = id;
      if (_to != null && _to == id && _request == null) _to = null;
      _grn = _production = null;
      _checkItem();
    });
    _loadFrom();
  }

  /// The picked item may no longer be allowed.
  void _checkItem() {
    if (_item != null && !_pickable.contains(_item)) _item = null;
  }

  Future<void> _loadFrom() async {
    final id = _from;
    setState(() {
      _stock = id == null ? const {} : null;
      _sources = id == null ? (grns: const [], production: const []) : null;
      _loadFailed = false;
    });
    if (id == null) return;
    try {
      final stock = await widget.api.requests.stock(widget.scope, id);
      final sources = await widget.api.sources(widget.scope, id);
      if (mounted && _from == id) {
        setState(() {
          _stock = stock;
          _sources = sources;
        });
      }
    } on SalesException catch (e) {
      if (!mounted || _from != id) return;
      setState(() {
        _stock = const {};
        _sources = (grns: const [], production: const []);
        _loadFailed = true;
      });
      _toast(e.message);
    }
  }

  // ── Items ──────────────────────────────────────────────────────────────────

  Iterable<TransferItem> get _pickable =>
      _o!.items.where((i) => i.allowedIn(_from) && i.allowedIn(_to) && (!_supplierWise || _supplier == null || i.supplierIds.contains(_supplier!.id)));

  /// Adds [line], or its quantity to the same item's line.
  void _addLine(TransferRequestLine line) {
    final at = _lines.indexWhere((l) => l.itemId == line.itemId);
    if (at >= 0) {
      _lines[at] = _lines[at].withQty(round3(_lines[at].qty + line.qty), remarks: line.remarks);
    } else {
      _lines.add(line);
    }
  }

  Future<void> _pickSource(String title, List<TransferSource> options, ValueChanged<TransferSource?> set) async {
    if (options.isEmpty) return _toast(title == 'GRN' ? 'No goods receipt came into this warehouse${_supplierWise && _supplier != null ? ' from ${_supplier!.name}' : ''}.' : 'No production entry came into this warehouse.');
    final p = await pickInventory<TransferSource>(context, title, [for (final s in options) (value: s, title: s.number, subtitle: '${orderDate(s.date)} · ${s.note}', search: '')], clearable: true);
    if (p != null && mounted) setState(() => set(p.value));
  }

  Future<void> _addList() async {
    final grn = _grn, production = _production, from = _from;
    if (_adding || (grn == null && production == null)) return;
    setState(() => _adding = true);
    try {
      final qty = await widget.api.sourceItems(widget.scope, grnId: grn?.id, productionId: production?.id);
      if (!mounted) return;
      // The warehouse was changed meanwhile.
      if (from != _from) return setState(() => _adding = false);
      final items = {for (final i in _pickable) i.id: i};
      var added = 0, skipped = 0;
      setState(() {
        _adding = false;
        for (final e in qty.entries) {
          final i = items[e.key];
          if (i == null) {
            skipped++;
            continue;
          }
          _addLine(TransferRequestLine(itemId: i.id, code: i.code, name: i.name, uom: i.uom, qty: e.value));
          added++;
        }
        if (added > 0) {
          if (grn != null) _usedGrns.add(grn.number);
          if (production != null) _usedProduction.add(production.number);
        }
        _grn = _production = null;
      });
      _toast([
        added == 0 ? 'No item was added' : '$added item${added == 1 ? '' : 's'} added',
        if (skipped > 0) '$skipped left out (not allowed in the chosen warehouses, or inactive)',
      ].join('; '));
    } on SalesException catch (e) {
      if (!mounted) return;
      setState(() => _adding = false);
      _toast(e.message);
    }
  }

  Future<void> _pickItem() async {
    final stock = _stock;
    final p = await pickInventory<TransferItem>(context, 'Select Item', [
      for (final i in _pickable) (value: i, title: i.name, subtitle: [i.code, i.uom, if (stock != null && !_loadFailed) 'stock ${transferQty(stock[i.id] ?? 0)}'].join(' · '), search: i.barcode ?? ''),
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
      _addLine(TransferRequestLine(itemId: item.id, code: item.code, name: item.name, uom: item.uom, qty: qty, remarks: batch));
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

  // ── Transportation ─────────────────────────────────────────────────────────

  Future<void> _pickVehicle() async {
    if (_vehicles.isEmpty) return _toast('No vehicle yet. Press Add New Vehicle.');
    final p = await pickInventory<TransferVehicle>(context, 'Vehicle No', [for (final v in _vehicles) (value: v, title: v.number, subtitle: v.name.isEmpty ? null : v.name, search: '')], clearable: true);
    if (p == null || !mounted) return;
    final v = p.value;
    setState(() {
      _vehicleNo.text = v?.number ?? '';
      _vehicleName.text = v?.name ?? '';
      if (v == null) return;
      // The vehicle's own driver, where it has one.
      final driver = _o!.employees.where((e) => e.id == v.driverId).firstOrNull;
      if (driver != null) _driver = (id: driver.id, name: driver.name);
      if (v.driverName.isNotEmpty) _driverName.text = v.driverName;
      final phone = v.contact.isNotEmpty ? v.contact : driver?.phone ?? '';
      if (phone.isNotEmpty) _phone.text = phone;
      if (v.securityCode.isNotEmpty) _code.text = v.securityCode;
    });
  }

  Future<void> _pickDriver() async {
    final p = await pickInventory<String>(context, 'Driver (Employee)', [for (final e in _o!.employees) (value: e.id, title: e.name, subtitle: [e.code, ?e.phone].join(' · '), search: '')], clearable: true);
    if (p == null || !mounted) return;
    final e = _o!.employees.where((e) => e.id == p.value).firstOrNull;
    setState(() {
      _driver = e == null ? null : (id: e.id, name: e.name);
      if ((e?.phone ?? '').isNotEmpty) _phone.text = e!.phone!;
    });
  }

  // ── Saving ─────────────────────────────────────────────────────────────────

  Future<void> _save(bool andNew) async {
    if (_busy != null || _adding) return;
    FocusScope.of(context).unfocus();
    final input = TransferInput(
      date: _date,
      fromId: _from,
      toId: _to,
      requestId: _request?.id,
      directIn: _directIn,
      supplierWise: _supplierWise,
      supplier: _supplier,
      grn: _usedGrns.join(', '),
      productionEntry: _usedProduction.join(', '),
      vehicleNo: _vehicleNo.text,
      vehicleName: _vehicleName.text,
      driver: _driver,
      driverName: _driverName.text,
      driverPhone: _phone.text,
      securityCode: _code.text,
      remarks: _remarks.text,
      lines: List.of(_lines),
    );
    final invalid = TransferApi.validate(input);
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
    _request = null;
    _directIn = _supplierWise = _newVehicle = false;
    _supplier = null;
    _date = widget.api.today;
    _fromOffice = _from = _toOffice = _to = null;
    _stock = const {};
    _sources = (grns: const [], production: const []);
    _loadFailed = false;
    _grn = _production = null;
    _usedGrns.clear();
    _usedProduction.clear();
    _item = null;
    _driver = null;
    _lines.clear();
    for (final c in _texts) {
      c.clear();
    }
  }

  // ── Page ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final o = _o;
    final ready = o != null && _busy == null;
    const gap = SizedBox(height: 18);
    return PopScope(
      canPop: _busy == null,
      child: Scaffold(
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.dark,
          child: SoftBackground(
            child: SafeArea(
              bottom: false,
              child: Column(children: [
                QuotationHeader(title: _request == null ? 'Direct Transfer' : 'Transfer Out'),
                Expanded(
                  child: o == null
                      ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                      : SingleChildScrollView(
                          controller: _scroll,
                          padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
                          child: Column(children: [
                            _info(o),
                            gap,
                            // A request's own items are sent, nothing else.
                            if (_request == null) ...[_sourceCard(), gap, _addCard(), gap],
                            _transport(),
                            gap,
                            _items(),
                          ]),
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

  Widget _field(String label, String? value, VoidCallback? onTap, {String? hint, bool required = false, IconData icon = Icons.keyboard_arrow_down_rounded}) =>
      SalesTapField(label: label, value: value, placeholder: hint, icon: icon, required: required, onTap: onTap, greyed: onTap == null, showPlaceholder: hint != null);

  Widget _text(TextEditingController c, String label, int max, {TextInputType? type}) =>
      TextField(controller: c, maxLength: max, keyboardType: type, textCapitalization: TextCapitalization.sentences, decoration: salesFieldDecoration(label).copyWith(counterText: ''));

  Widget _check(String label, bool value, ValueChanged<bool> set) => InkWell(
        onTap: () => setState(() => set(!value)),
        borderRadius: BorderRadius.circular(10),
        child: Row(children: [
          SizedBox(width: 24, height: 44, child: Checkbox(value: value, onChanged: (v) => setState(() => set(v ?? false)), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)))),
          const SizedBox(width: 14),
          Expanded(child: Text(label, style: const TextStyle(fontSize: 15.5, color: AppColors.ink))),
        ]),
      );

  Widget _info(TransferRequestOptions o) {
    String? office(String? id) => o.offices.where((x) => x.id == id).firstOrNull?.name ?? o.warehouses.where((w) => w.officeId == id).firstOrNull?.officeName;
    String? none(String? id) => id != null && _warehousesOf(id).isEmpty ? 'No warehouse in this office' : null;
    final request = _request;
    final fixedFrom = request?.from.id != null && _from == request?.from.id;
    return InventoryCard(title: 'Transfer Information', children: [
      Column(children: [
        _check('Direct Transfer in', _directIn, (v) => _directIn = v),
        _check('Supplier Wise', _supplierWise, (v) {
          _supplierWise = v;
          if (!v) _supplier = null;
          _grn = null;
          _checkItem();
        }),
      ]),
      if (_supplierWise)
        _field('Supplier', _supplier?.name, () async {
          final p = await pickInventory<({String id, String name})>(context, 'Supplier', [for (final s in o.suppliers) (value: (id: s.id, name: s.name), title: s.name, subtitle: s.code, search: '')]);
          if (p == null || !mounted) return;
          setState(() {
            _supplier = p.value;
            _grn = null;
            _checkItem();
          });
        }, hint: 'Select Supplier', required: true),
      if (request != null) _field('Transfer Request', request.number, null),
      _field('Transfer Date', orderDate(_date), _pickDate, required: true, icon: Icons.calendar_month_rounded),
      _field('From Office', office(_fromOffice), fixedFrom ? null : () async {
        final id = await _pickOffice('From Office', _fromOffice);
        if (id == null) return;
        _fromOffice = id;
        _setFrom(null);
      }, required: true),
      _field('From Warehouse', _warehouseName(_from), _fromOffice == null || fixedFrom ? null : () async {
        final id = await _pickWarehouse('From Warehouse', _fromOffice!, except: request?.to.id);
        if (id != null && id != _from) _setFrom(id);
      }, hint: none(_fromOffice), required: true),
      _field('To Office', office(_toOffice), request != null ? null : () async {
        final id = await _pickOffice('To Office', _toOffice);
        if (id != null) {
          setState(() {
            _toOffice = id;
            _to = null;
          });
        }
      }, required: true),
      _field('To Warehouse', _warehouseName(_to), _toOffice == null || request != null ? null : () async {
        final id = await _pickWarehouse('To Warehouse', _toOffice!, except: _from);
        if (id != null) {
          setState(() {
            _to = id;
            _checkItem();
          });
        }
      }, hint: none(_toOffice), required: true),
      TextField(controller: _remarks, maxLength: 500, minLines: 1, maxLines: 4, textCapitalization: TextCapitalization.sentences, decoration: salesFieldDecoration('Remarks').copyWith(counterText: '')),
    ]);
  }

  Widget _sourceCard() {
    final s = _sources;
    final ready = _from != null && s != null;
    final grns = [for (final g in s?.grns ?? const <TransferSource>[]) if (!_supplierWise || _supplier == null || g.supplierId == _supplier!.id) g];
    return InventoryCard(title: 'Add From Source', children: [
      _field('GRN', _grn?.number, ready ? () => _pickSource('GRN', grns, (v) => _grn = v) : null, hint: 'Select/Search GRN'),
      _field('Production Entry', _production?.number, ready ? () => _pickSource('Production Entry', s.production, (v) => _production = v) : null),
      SalesPrimaryButton(label: 'Add List', busy: _adding, onPressed: _grn == null && _production == null ? null : _addList),
    ]);
  }

  Widget _addCard() {
    final item = _item, stock = _stock;
    return InventoryCard(title: 'Add Item', children: [
      _field('Item', item == null ? null : '${item.code} - ${item.name}', _from == null ? null : _pickItem, hint: 'Select/Search Item', required: true),
      if (item != null && item.batch) _text(_batch, 'Batch Code', 60),
      Column(children: [
        Row(children: [
          const Expanded(child: Text.rich(TextSpan(text: 'Quantity', children: [TextSpan(text: ' *', style: TextStyle(color: AppColors.danger))]), style: TextStyle(fontSize: 14, color: AppColors.inkSoft))),
          Tooltip(
            message: 'Stock in the sending warehouse',
            child: stock == null
                ? const LogoLoader(size: 20, wait: false)
                : Text(_loadFailed ? '—' : transferQty(item == null ? 0 : stock[item.id] ?? 0), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.ink)),
          ),
        ]),
        const SizedBox(height: 8),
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
      SalesPrimaryButton(label: 'Add', onPressed: item == null ? null : _add),
    ]);
  }

  Widget _transport() => InventoryCard(title: 'Transportation Details', children: [
        InventoryLightButton(
          label: _newVehicle ? 'Select From List' : 'Add New Vehicle',
          icon: _newVehicle ? Icons.list_rounded : Icons.add_rounded,
          onPressed: () => setState(() {
            _newVehicle = !_newVehicle;
            _vehicleNo.clear();
            _vehicleName.clear();
          }),
        ),
        if (_newVehicle) ...[_text(_vehicleNo, 'Vehicle No', 40), _text(_vehicleName, 'Vehicle Name', 100)] else _field('Vehicle No', _vehicleNo.text.isEmpty ? null : _vehicleNo.text, _pickVehicle),
        _field('Driver (Employee)', _driver?.name, _pickDriver, required: true),
        _text(_driverName, 'Driver Name', 100),
        _text(_phone, 'Contact No', 30, type: TextInputType.phone),
        _text(_code, 'Security Code', 40),
      ]);

  Widget _items() => InventoryCard(title: 'Items (${_lines.length})', children: [
        if (_lines.isEmpty) const QuotationEmpty(icon: Icons.inbox_rounded, title: 'Nothing here', text: 'No item added yet.'),
        for (final (i, l) in _lines.indexed) InventoryLineTile(
            line: l,
            stock: _from == null || _loadFailed || _stock == null ? null : _stock![l.itemId] ?? 0,
            onQty: () => _editQty(i),
            onRemove: () => setState(() => _lines.removeAt(i)),
          ),
      ]);

}
