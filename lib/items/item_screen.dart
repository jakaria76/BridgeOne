import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, salesFieldDecoration;
import '../sales/quotation_screen.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'item_api.dart';

String _qty(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '');

/// Item List: every item of the business unit, newest first, with its type and price; search,
/// a filter by type and status, "+ Item" to create one and a tap to edit.
class ItemListScreen extends StatefulWidget {
  const ItemListScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ItemListScreen(auth: auth)));

  @override
  State<ItemListScreen> createState() => _ItemListScreenState();
}

class _ItemListScreenState extends State<ItemListScreen> {
  late final _api = ItemApi(widget.auth.db, userId: widget.auth.user!.id);
  final _search = TextEditingController();
  Timer? _debounce;
  SalesScope? _scope;
  List<ItemRow>? _rows;
  String? _type;
  bool? _active;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final scope = _scope ?? await _api.scope();
      final rows = await _api.list(scope, search: _search.text, itemType: _type, active: _active);
      if (mounted) {
        setState(() {
          _scope = scope;
          _rows = rows;
        });
      }
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _filter() async {
    final picked = await showModalBottomSheet<(String?, bool?)>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (c) {
        var type = _type;
        var active = _active;
        return StatefulBuilder(
          builder: (c, set) => Padding(
            padding: EdgeInsets.fromLTRB(18, 16, 18, 18 + MediaQuery.paddingOf(c).bottom),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Filter', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
              const SizedBox(height: 14),
              DropdownButtonFormField<String?>(
                initialValue: type,
                isExpanded: true,
                decoration: salesFieldDecoration('Item Type'),
                items: [const DropdownMenuItem<String?>(value: null, child: Text('All types')), for (final t in ItemApi.itemTypes) DropdownMenuItem<String?>(value: t, child: Text(t))],
                onChanged: (v) => set(() => type = v),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<bool?>(
                initialValue: active,
                isExpanded: true,
                decoration: salesFieldDecoration('Status'),
                items: const [DropdownMenuItem<bool?>(value: null, child: Text('All')), DropdownMenuItem<bool?>(value: true, child: Text('Active')), DropdownMenuItem<bool?>(value: false, child: Text('Inactive'))],
                onChanged: (v) => set(() => active = v),
              ),
              const SizedBox(height: 18),
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(c, (null, null)),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                    child: const Text('Reset'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.pop(c, (type, active)),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                    child: const Text('View'),
                  ),
                ),
              ]),
            ]),
          ),
        );
      },
    );
    if (picked == null || !mounted) return;
    setState(() {
      _type = picked.$1;
      _active = picked.$2;
      _rows = null;
    });
    await _load();
  }

  Future<void> _open([String? id]) async {
    final scope = _scope;
    if (scope == null) return;
    final saved = await ItemFormScreen.open(context, api: _api, scope: scope, id: id);
    if (saved == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Item ${saved.code} saved.')));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final canCreate = _scope?.may('create') ?? false;
    final filtered = _type != null || _active != null;
    return Scaffold(
      floatingActionButton: canCreate ? SalesGradientFab(label: 'Item', onPressed: _open) : null,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Item List'),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _search,
                      onChanged: (_) {
                        _debounce?.cancel();
                        _debounce = Timer(const Duration(milliseconds: 350), _load);
                      },
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: 'Search items...',
                        prefixIcon: const Icon(Icons.search_rounded),
                        filled: true,
                        fillColor: Colors.white.withValues(alpha: 0.85),
                        contentPadding: const EdgeInsets.symmetric(vertical: 16),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Colors.white)),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Colors.white)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Material(
                    color: filtered ? AppColors.accent : Colors.white.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      onTap: _filter,
                      borderRadius: BorderRadius.circular(16),
                      child: SizedBox(width: 56, height: 56, child: Icon(Icons.tune_rounded, color: filtered ? Colors.white : AppColors.accent)),
                    ),
                  ),
                ]),
              ),
              Expanded(
                child: rows == null && _error == null
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _load,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(16, 8, 16, 100 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
                            if (rows != null && rows.isEmpty)
                              QuotationEmpty(icon: Icons.inventory_2_rounded, title: _search.text.isEmpty && !filtered ? 'No items' : 'Nothing found', text: _search.text.isEmpty && !filtered ? 'Items you add appear here.' : 'Try another search or filter.'),
                            if (rows != null && rows.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('${rows.length} item${rows.length == 1 ? '' : 's'}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft))),
                            for (final r in rows ?? const <ItemRow>[]) ...[_ItemCard(row: r, onTap: () => _open(r.id)), const SizedBox(height: 10)],
                          ],
                        ),
                      ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _ItemCard extends StatelessWidget {
  const _ItemCard({required this.row, required this.onTap});
  final ItemRow row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = row;
    return Material(
      color: Colors.white.withValues(alpha: 0.92),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
          decoration: BoxDecoration(gradient: LinearGradient(colors: [const Color(0xFFEFF4FF), Colors.white.withValues(alpha: 0)], stops: const [0, 0.45])),
          child: Row(children: [
            Container(width: 4, height: 34, decoration: BoxDecoration(color: r.isActive ? const Color(0xFF60A5FA) : AppColors.inkMuted, borderRadius: BorderRadius.circular(4))),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(r.code, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink))),
                  Text(orderDate(r.createdAt), style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
                ]),
                const SizedBox(height: 3),
                Text([r.name, ?r.itemType, ?(r.category ?? r.division)].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
                const SizedBox(height: 5),
                Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Expanded(child: Text(taka(r.salesRate), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
                  if (!r.isActive)
                    const Text('Inactive', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.danger))
                  else
                    Text('Stock ${_qty(r.stock)} ${r.uom}', style: TextStyle(fontSize: 12.5, color: r.stock < 0 ? AppColors.danger : AppColors.inkSoft)),
                ]),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Create Item / Edit Item, as the ERP's Item Profile form (the fields it saves).
class ItemFormScreen extends StatefulWidget {
  const ItemFormScreen({super.key, required this.api, required this.scope, this.id});
  final ItemApi api;
  final SalesScope scope;
  final String? id;

  static Future<({String id, String code})?> open(BuildContext context, {required ItemApi api, required SalesScope scope, String? id}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ItemFormScreen(api: api, scope: scope, id: id)));

  @override
  State<ItemFormScreen> createState() => _ItemFormScreenState();
}

class _ItemFormScreenState extends State<ItemFormScreen> {
  ItemFormOptions? _options;
  String? _error;
  var _busy = false;
  var _codeTouched = false;
  var _printedTouched = false;

  var _isActive = true, _autoBarcode = false, _allowEbt = false, _canBeSold = true, _canBePurchased = true, _canBeProduced = false, _canBeRented = false, _noDecimal = false, _isDefault = false;
  var _itemType = ItemApi.defaultItemType;
  String? _uom, _altUom, _divisionId, _categoryId, _subCategoryId, _minorCategoryId, _tracking = 'NONE';
  ({double vat, double sd, double ait})? _tax;
  final _code = TextEditingController(), _printedCode = TextEditingController(), _name = TextEditingController(), _printedName = TextEditingController();
  final _cost = TextEditingController(), _price = TextEditingController(), _mrp = TextEditingController(), _dealer = TextEditingController(), _trading = TextEditingController();
  final _altUnit = TextEditingController(), _brand = TextEditingController(), _barcode = TextEditingController();

  bool get _editing => widget.id != null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_code, _printedCode, _name, _printedName, _cost, _price, _mrp, _dealer, _trading, _altUnit, _brand, _barcode]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final o = await widget.api.options(widget.scope);
      final d = _editing ? await widget.api.get(widget.scope, widget.id!) : null;
      if (_editing && d == null) throw SalesException('This item was not found.');
      if (!mounted) return;
      setState(() {
        _options = o;
        if (d != null) {
          _codeTouched = _printedTouched = true;
          _isActive = d.isActive;
          _autoBarcode = d.autoBarcode;
          _allowEbt = d.allowEbt;
          _canBeSold = d.canBeSold;
          _canBePurchased = d.canBePurchased;
          _canBeProduced = d.canBeProduced;
          _canBeRented = d.canBeRented;
          _noDecimal = d.noDecimal;
          _isDefault = d.isDefault;
          _itemType = ItemApi.itemTypes.contains(d.itemType) ? d.itemType : ItemApi.defaultItemType;
          _uom = d.uom.isEmpty ? null : d.uom;
          _altUom = d.altUom.isEmpty ? null : d.altUom;
          _divisionId = d.divisionId;
          _categoryId = d.categoryId;
          _subCategoryId = d.subCategoryId;
          _minorCategoryId = d.minorCategoryId;
          _tracking = d.tracking;
          final vat = double.tryParse(d.vatPercent) ?? 0, sd = double.tryParse(d.sdPercent) ?? 0, ait = double.tryParse(d.aitPercent) ?? 0;
          _tax = o.taxSetups.where((t) => t.vat == vat && t.sd == sd && t.ait == ait).firstOrNull ?? (vat: vat, sd: sd, ait: ait);
          _code.text = d.code;
          _printedCode.text = d.printedCode;
          _name.text = d.name;
          _printedName.text = d.printedName;
          _cost.text = d.purchasePrice;
          _price.text = d.sellingPrice;
          _mrp.text = d.retailPrice;
          _dealer.text = d.dealerPrice;
          _trading.text = d.tradingPrice;
          _altUnit.text = d.altUnit;
          _brand.text = d.brand;
          _barcode.text = d.barcode;
        } else {
          _tax = o.taxSetups.firstOrNull;
        }
      });
      if (d == null) _suggest();
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  /// Suggests the next RM- / PM- / SFG- code while the user has not typed one.
  Future<void> _suggest() async {
    if (_codeTouched) return;
    try {
      final code = await widget.api.suggestCode(widget.scope, _itemType);
      if (!mounted || _codeTouched) return;
      setState(() {
        _code.text = code ?? '';
        if (!_printedTouched) _printedCode.text = _code.text;
      });
    } on SalesException {
      // No suggestion.
    }
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (_busy) return;
    final t = _tax ?? (vat: 0.0, sd: 0.0, ait: 0.0);
    String n(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();
    final input = ItemInput(
      id: widget.id,
      isActive: _isActive,
      autoBarcode: _autoBarcode,
      canBeSold: _canBeSold,
      canBePurchased: _canBePurchased,
      canBeProduced: _canBeProduced,
      canBeRented: _canBeRented,
      noDecimal: _noDecimal,
      allowEbt: _allowEbt,
      isDefault: _isDefault,
      code: _code.text,
      printedCode: _printedCode.text.trim().isEmpty ? _code.text : _printedCode.text,
      name: _name.text,
      printedName: _printedName.text.trim().isEmpty ? _name.text : _printedName.text,
      itemType: _itemType,
      uom: _uom ?? '',
      divisionId: _divisionId,
      categoryId: _categoryId,
      subCategoryId: _subCategoryId,
      minorCategoryId: _minorCategoryId,
      altUom: _altUom ?? '',
      altUnit: _altUnit.text,
      barcode: _barcode.text,
      brand: _brand.text,
      sellingPrice: _price.text,
      retailPrice: _mrp.text,
      dealerPrice: _dealer.text,
      tradingPrice: _trading.text,
      purchasePrice: _cost.text,
      vatPercent: n(t.vat),
      sdPercent: n(t.sd),
      aitPercent: n(t.ait),
      tracking: _tracking ?? 'NONE',
    );
    final invalid = ItemApi.validate(input);
    if (invalid != null) return _toast(invalid);
    setState(() => _busy = true);
    try {
      final saved = await widget.api.save(widget.scope, input);
      if (mounted) Navigator.of(context).pop(saved);
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast(e.message);
      }
    }
  }

  Future<void> _newUom(bool alt) async {
    final c = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(alt ? 'Alt. UOM' : 'UOM'),
        content: TextField(controller: c, autofocus: true, maxLength: 20, decoration: const InputDecoration(hintText: 'e.g. Pcs, Kg, CTN')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('Use')),
        ],
      ),
    );
    c.dispose();
    if (name == null || name.isEmpty || !mounted) return;
    setState(() {
      final o = _options!;
      if (!o.uoms.any((u) => u.toLowerCase() == name.toLowerCase())) {
        _options = ItemFormOptions(divisions: o.divisions, categories: o.categories, uoms: [...o.uoms, name]..sort(), taxSetups: o.taxSetups);
      }
      alt ? _altUom = name : _uom = name;
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final o = _options;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              QuotationHeader(title: _editing ? 'Edit Item' : 'Create Item'),
              Expanded(
                child: o == null
                    ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                    : ListView(padding: const EdgeInsets.fromLTRB(16, 10, 16, 24), children: _form(o)),
              ),
              Container(
                padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + bottom),
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), border: const Border(top: BorderSide(color: Colors.white))),
                child: SalesPrimaryButton(label: 'Save', busy: _busy, onPressed: o == null || !widget.scope.may(_editing ? 'edit' : 'create') ? null : _save),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  List<Widget> _form(ItemFormOptions o) {
    Widget pair(Widget a, Widget b) => Padding(padding: const EdgeInsets.only(bottom: 12), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: a), const SizedBox(width: 10), Expanded(child: b)]));
    Widget one(Widget a) => Padding(padding: const EdgeInsets.only(bottom: 12), child: a);
    Widget text(TextEditingController c, String label, {bool required = false, int max = 200, bool number = false, ValueChanged<String>? onChanged}) => TextField(
          controller: c,
          maxLength: max,
          keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : null,
          inputFormatters: number ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))] : null,
          onChanged: onChanged,
          decoration: salesFieldDecoration(label, required: required).copyWith(counterText: ''),
        );
    Widget drop<T>(String label, T? value, List<(T?, String)> items, ValueChanged<T?>? onChanged, {bool required = false, Key? key}) => DropdownButtonFormField<T?>(
          key: key,
          initialValue: items.any((i) => i.$1 == value) ? value : null,
          isExpanded: true,
          decoration: salesFieldDecoration(label, required: required),
          items: [for (final (v, t) in items) DropdownMenuItem<T?>(value: v, child: Text(t, overflow: TextOverflow.ellipsis))],
          onChanged: onChanged,
        );
    Widget check(String label, bool v, ValueChanged<bool> set) => InkWell(
          onTap: () => setState(() => set(!v)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [Checkbox(value: v, onChanged: (x) => setState(() => set(x ?? false))), Flexible(child: Text(label, style: const TextStyle(fontSize: 15, color: AppColors.inkSoft)))]),
        );
    String taxLabel(({double vat, double sd, double ait}) t) => 'VAT-[${_qty(t.vat)}%] SD-[${_qty(t.sd)}%] AIT-[${_qty(t.ait)}%]';
    final taxes = [...o.taxSetups, if (_tax != null && !o.taxSetups.contains(_tax)) _tax!];
    const other = '\u0000other';
    return [
      Wrap(spacing: 8, children: [check('AutoBarCode', _autoBarcode, (v) => _autoBarcode = v), check('Is Allow EBT', _allowEbt, (v) => _allowEbt = v)]),
      const SizedBox(height: 6),
      pair(
        text(_code, 'Master Item Code', required: true, max: 30, onChanged: (v) {
          _codeTouched = true;
          if (!_printedTouched) _printedCode.text = v;
        }),
        text(_printedCode, 'Printed Item Code', required: true, max: 30, onChanged: (_) => _printedTouched = true),
      ),
      one(text(_name, 'Master Item Name', required: true, onChanged: (v) {
        if (!_printedTouched || _printedName.text.isEmpty) _printedName.text = v;
      })),
      one(text(_printedName, 'Printed / Customer Item Name', required: true)),
      pair(
        drop<String>('Item Type', _itemType, [for (final t in ItemApi.itemTypes) (t, t)], (v) {
          setState(() => _itemType = v ?? ItemApi.defaultItemType);
          if (!_editing) _suggest();
        }, required: true),
        text(_brand, 'Brand', max: 100),
      ),
      pair(
        drop<String>('Department', _divisionId, [(null, '—'), for (final d in o.divisions) (d.id, d.name)], (v) => setState(() => _divisionId = v)),
        drop<String>('Category', _categoryId, [(null, '—'), for (final c in o.under(1, null)) (c.id, c.name)], (v) => setState(() {
              _categoryId = v;
              _subCategoryId = null;
              _minorCategoryId = null;
            })),
      ),
      pair(
        drop<String>('Sub Category', _subCategoryId, [(null, '—'), for (final c in o.under(2, _categoryId)) (c.id, c.name)], _categoryId == null
            ? null
            : (v) => setState(() {
                  _subCategoryId = v;
                  _minorCategoryId = null;
                }), key: ValueKey('sub-$_categoryId')),
        drop<String>('Minor Category', _minorCategoryId, [(null, '—'), for (final c in o.under(3, _subCategoryId)) (c.id, c.name)], _subCategoryId == null ? null : (v) => setState(() => _minorCategoryId = v), key: ValueKey('minor-$_subCategoryId')),
      ),
      pair(text(_cost, 'Cost Price', number: true, max: 15), text(_price, 'Standard Sales Price', number: true, max: 15)),
      pair(text(_mrp, 'MRP', number: true, max: 15), text(_trading, 'Trading Price', number: true, max: 15)),
      one(text(_dealer, 'Dealer Price', number: true, max: 15)),
      pair(
        drop<String>('UOM', _uom, [for (final u in o.uoms) (u, u), (other, '+ New unit…')], (v) => v == other ? _newUom(false) : setState(() => _uom = v), required: true, key: ValueKey('uom-${o.uoms.length}-$_uom')),
        drop<({double vat, double sd, double ait})>('Sales Tax Setup', _tax, [for (final t in taxes) (t, taxLabel(t))], (v) => setState(() => _tax = v)),
      ),
      pair(
        drop<String>('Alt. UOM', _altUom, [(null, '—'), for (final u in o.uoms) (u, u), (other, '+ New unit…')], (v) => v == other ? _newUom(true) : setState(() => _altUom = v), key: ValueKey('alt-${o.uoms.length}-$_altUom')),
        text(_altUnit, 'Alt. Unit', number: true, max: 15),
      ),
      pair(text(_barcode, _autoBarcode ? 'Barcode (blank = generate)' : 'Barcode', max: 60), drop<String>('Tracking', _tracking, const [('NONE', 'None'), ('BATCH', 'Batch')], (v) => setState(() => _tracking = v ?? 'NONE'))),
      Wrap(spacing: 4, runSpacing: 0, children: [
        check('Can be Sold', _canBeSold, (v) => _canBeSold = v),
        check('Can be Purchased', _canBePurchased, (v) => _canBePurchased = v),
        check('Can be Produced', _canBeProduced, (v) => _canBeProduced = v),
        check('Can be Rented', _canBeRented, (v) => _canBeRented = v),
        check('Is Not Allow Decimal', _noDecimal, (v) => _noDecimal = v),
        check('Is Default Item', _isDefault, (v) => _isDefault = v),
        if (_editing) check('Active', _isActive, (v) => _isActive = v),
      ]),
      const SizedBox(height: 10),
      Row(children: [
        const Expanded(child: Text('No file attached.', textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: AppColors.inkSoft))),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => _toast('Item photos are not uploaded from the ERP yet, so the app cannot add one either.'),
            icon: const Icon(Icons.camera_rounded),
            label: const Text('Upload Photo'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50), backgroundColor: const Color(0xFFDCE6FB), side: BorderSide.none, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
          ),
        ),
      ]),
    ];
  }
}
