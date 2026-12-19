import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../core/soft_background.dart';
import '../core/theme.dart';
import '../inventory/inventory_widgets.dart' show inventoryQtyInput, pickInventory;
import '../inventory/purchase_form_screen.dart' show purchaseMoneyInput;
import '../rtm/create_order_screen.dart' show ItemImages;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart' show QuotationHeader, QuotationProblem, quotationQty;
import '../widgets/animated_logo.dart';
import 'item_api.dart';

typedef _Tax = ({double vat, double sd, double ait});

/// Gives a photo, or null when none was taken.
typedef ItemPhotoPicker = Future<Uint8List?> Function(BuildContext context);

/// A photo from the camera or the gallery, made smaller for the upload.
Future<Uint8List?> pickItemPhoto(BuildContext context) async {
  final from = await pickInventory<ImageSource>(context, 'Upload Photo', [
    (value: ImageSource.camera, title: 'Take Photo', subtitle: null, search: ''),
    (value: ImageSource.gallery, title: 'Choose from Gallery', subtitle: null, search: ''),
  ]);
  if (from?.value == null) return null;
  final photo = await ImagePicker().pickImage(source: from!.value!, maxWidth: 1200, maxHeight: 1200, imageQuality: 75);
  return photo?.readAsBytes();
}

/// 0 to 100 with 2 decimals, as a percent is stored.
final _percentInput = TextInputFormatter.withFunction((before, after) => RegExp(r'^\d{0,3}(\.\d{0,2})?$').hasMatch(after.text) && (double.tryParse(after.text) ?? 0) <= 100 ? after : before);

/// "SUP-1 - AB Printing (01700…)".
String itemSupplierLabel(ItemSupplier s) => '${s.code} - ${s.name}${(s.phone ?? '').trim().isEmpty ? '' : ' (${s.phone!.trim()})'}';

/// Create Item / Edit Item, with the fields of the ERP's Item Profile form. Pops the saved item.
class ItemFormScreen extends StatefulWidget {
  const ItemFormScreen({super.key, required this.api, required this.scope, this.id, this.picker = pickItemPhoto});
  final ItemApi api;
  final SalesScope scope;
  final String? id;
  final ItemPhotoPicker picker;

  static Future<({String id, String code})?> open(BuildContext context, {required ItemApi api, required SalesScope scope, String? id}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ItemFormScreen(api: api, scope: scope, id: id)));

  @override
  State<ItemFormScreen> createState() => _ItemFormScreenState();
}

class _ItemFormScreenState extends State<ItemFormScreen> {
  ItemFormOptions? _options;
  String? _error;
  var _busy = false, _more = false;

  /// Typed by the user, so no longer filled in for them.
  var _codeTouched = false, _printedCodeTouched = false, _printedNameTouched = false;

  var _isActive = true, _autoBarcode = false, _allowEbt = false, _canBeSold = true, _canBePurchased = true, _canBeProduced = false, _canBeRented = false, _noDecimal = false, _isDefault = false;
  var _batch = false;
  String? _itemType, _uom, _altUom, _weightUnit, _divisionId, _categoryId, _subCategoryId, _minorCategoryId;
  String? _supplierId, _tag, _salesSetup, _taxItemType;
  _Tax? _tax;
  final _code = TextEditingController(), _printedCode = TextEditingController(), _name = TextEditingController(), _printedName = TextEditingController();
  final _cost = TextEditingController(), _price = TextEditingController(), _mrp = TextEditingController(), _dealer = TextEditingController(), _trading = TextEditingController();
  final _altUnit = TextEditingController(), _weight = TextEditingController(), _brand = TextEditingController(), _barcode = TextEditingController();
  final _discount = TextEditingController(), _reorder = TextEditingController();

  /// The stored photo; [_photo] is a newly picked one and [_uploaded] its address once sent.
  String? _imageUrl, _uploaded;
  Uint8List? _photo;
  var _photoRemoved = false;

  bool get _editing => widget.id != null;
  bool get _maySave => widget.scope.may(_editing ? 'edit' : 'create');
  bool get _mayAdd => widget.scope.may('create') || widget.scope.may('edit');

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_code, _printedCode, _name, _printedName, _cost, _price, _mrp, _dealer, _trading, _altUnit, _weight, _brand, _barcode, _discount, _reorder]) {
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
        if (d != null) _fill(d, o);
      });
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _fill(ItemInput d, ItemFormOptions o) {
    String? orNull(String v) => v.isEmpty ? null : v;
    _codeTouched = _printedCodeTouched = _printedNameTouched = true;
    _isActive = d.isActive;
    _autoBarcode = d.autoBarcode;
    _allowEbt = d.allowEbt;
    _canBeSold = d.canBeSold;
    _canBePurchased = d.canBePurchased;
    _canBeProduced = d.canBeProduced;
    _canBeRented = d.canBeRented;
    _noDecimal = d.noDecimal;
    _isDefault = d.isDefault;
    _batch = d.tracking == 'BATCH';
    _itemType = ItemApi.itemTypes.contains(d.itemType) ? d.itemType : null;
    _uom = orNull(d.uom);
    _altUom = orNull(d.altUom);
    _weightUnit = orNull(d.netWeightUnit);
    _divisionId = d.divisionId;
    _categoryId = d.categoryId;
    _subCategoryId = d.subCategoryId;
    _minorCategoryId = d.minorCategoryId;
    _tax = (vat: double.tryParse(d.vatPercent) ?? 0, sd: double.tryParse(d.sdPercent) ?? 0, ait: double.tryParse(d.aitPercent) ?? 0);
    _imageUrl = orNull(d.imageUrl ?? '');
    _supplierId = d.supplierId;
    _tag = orNull(d.tag);
    _salesSetup = orNull(d.salesSetup);
    _taxItemType = orNull(d.taxItemType);
    _discount.text = d.maxDiscount;
    _reorder.text = d.reorderQty;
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
    _weight.text = d.netWeight;
    _brand.text = d.brand;
    _barcode.text = d.barcode;
  }

  /// Suggests the next RM- / PM- / SFG- code while the user has not typed one.
  Future<void> _suggest() async {
    final type = _itemType;
    if (_codeTouched || type == null) return;
    try {
      final code = await widget.api.suggestCode(widget.scope, type);
      if (!mounted || _codeTouched || type != _itemType) return;
      setState(() {
        _code.text = code ?? '';
        if (!_printedCodeTouched) _printedCode.text = _code.text;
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
    // "12." while typing is 12.
    String amount(TextEditingController c) => c.text.trim().replaceFirst(RegExp(r'\.$'), '').replaceFirst(RegExp(r'^\.'), '0.');
    ItemInput input({({String? url})? photo}) => ItemInput(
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
          itemType: _itemType ?? '',
          uom: _uom ?? '',
          divisionId: _divisionId,
          categoryId: _categoryId,
          subCategoryId: _subCategoryId,
          minorCategoryId: _minorCategoryId,
          altUom: _altUom ?? '',
          altUnit: amount(_altUnit),
          netWeight: amount(_weight),
          netWeightUnit: _weightUnit ?? '',
          barcode: _barcode.text,
          brand: _brand.text,
          sellingPrice: amount(_price),
          retailPrice: amount(_mrp),
          dealerPrice: amount(_dealer),
          tradingPrice: amount(_trading),
          purchasePrice: amount(_cost),
          vatPercent: n(t.vat),
          sdPercent: n(t.sd),
          aitPercent: n(t.ait),
          tracking: _batch ? 'BATCH' : 'NONE',
          supplierId: _supplierId,
          tag: _tag ?? '',
          maxDiscount: amount(_discount),
          reorderQty: amount(_reorder),
          salesSetup: _salesSetup ?? '',
          taxItemType: _taxItemType ?? '',
          photo: photo,
        );
    final invalid = ItemApi.validate(input());
    if (invalid != null) return _toast(invalid);
    setState(() => _busy = true);
    try {
      // Kept, so saving again after a refusal does not send the photo twice.
      if (_photo != null) _uploaded ??= await widget.api.uploadPhoto(_photo!);
      final saved = await widget.api.save(widget.scope, input(photo: _photo != null ? (url: _uploaded) : (_photoRemoved ? (url: null) : null)));
      if (mounted) Navigator.of(context).pop(saved);
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast(e.message);
      }
    }
  }

  // ── Picking ────────────────────────────────────────────────────────────────

  static const _new = '\u0000new';

  /// Picks one of [options] (with "None" when [clearable]); [addLabel] puts "+ …" on top, which
  /// asks for a name and gives it to [add].
  Future<void> _pick(String title, List<(String, String)> options, ValueChanged<String?> set, {bool clearable = true, String? addLabel, int maxName = 100, Future<void> Function(String name)? add}) async {
    final picked = await pickInventory<String>(
      context,
      title,
      [
        if (addLabel != null && add != null) (value: _new, title: '+ $addLabel', subtitle: null, search: ''),
        for (final (id, name) in options) (value: id, title: name, subtitle: null, search: ''),
      ],
      clearable: clearable,
    );
    if (picked == null || !mounted) return;
    if (picked.value != _new) return setState(() => set(picked.value));
    final name = await showDialog<String>(context: context, builder: (_) => _NameDialog(title: addLabel!, max: maxName));
    if (name == null || name.isEmpty || !mounted) return;
    try {
      await add!(name);
    } on SalesException catch (e) {
      if (mounted) _toast(e.message);
    }
  }

  Future<void> _pickUnit(String title, ValueChanged<String?> set, {bool clearable = true}) {
    final units = {..._options!.uoms, ?_uom, ?_altUom, ?_weightUnit}.toList();
    return _pick(title, [for (final u in units) (u, u)], set, clearable: clearable, addLabel: 'New unit', maxName: 20, add: (name) async {
      // A new unit is stored with the item; one that exists is used as it is written.
      final known = units.where((u) => u.toLowerCase() == name.toLowerCase()).firstOrNull;
      setState(() => set(known ?? name));
    });
  }

  Future<void> _pickSupplier() async {
    FocusScope.of(context).unfocus();
    final picked = await showDialog<({String? id})>(
      context: context,
      builder: (_) => _SupplierDialog(suppliers: [for (final s in _options!.suppliers) if (s.active || s.id == _supplierId) s], clearable: _supplierId != null),
    );
    if (picked != null && mounted) setState(() => _supplierId = picked.id);
  }

  /// A tag or sales setup: one the items already have, or a new one, which is stored with the item.
  Future<void> _pickWord(String title, List<String> used, String? current, ValueChanged<String?> set) {
    final words = {...used, ?current}.toList();
    return _pick(title, [for (final w in words) (w, w)], set, addLabel: _maySave ? 'New ${title.toLowerCase()}' : null, add: (name) async {
      final known = words.where((w) => w.toLowerCase() == name.toLowerCase()).firstOrNull;
      setState(() => set(known ?? name));
    });
  }

  Future<void> _addCategory(String name, String? parentId, int level) async {
    final id = await widget.api.addCategory(widget.scope, name, parentId: parentId);
    if (!mounted) return;
    setState(() {
      _options = _options!.copyWith(categories: [..._options!.categories, (id: id, name: name, parentId: parentId, level: level)]);
      _setCategory(level, id);
    });
  }

  void _setCategory(int level, String? id) {
    if (level == 1 && id != _categoryId) _subCategoryId = _minorCategoryId = null;
    if (level == 2 && id != _subCategoryId) _minorCategoryId = null;
    if (level == 1) _categoryId = id;
    if (level == 2) _subCategoryId = id;
    if (level == 3) _minorCategoryId = id;
  }

  Future<void> _pickPhoto() async {
    final Uint8List? bytes;
    try {
      bytes = await widget.picker(context);
    } on PlatformException {
      if (mounted) _toast('The photo could not be opened. Allow the camera or photos for this app and try again.');
      return;
    }
    if (bytes == null || !mounted) return;
    setState(() {
      _photo = bytes;
      _uploaded = null;
    });
  }

  // ── Page ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final o = _options;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.dark,
          child: SoftBackground(
            child: SafeArea(
              bottom: false,
              child: Column(children: [
                QuotationHeader(title: !_editing ? 'Create Item' : (_maySave ? 'Edit Item' : 'Item Details')),
                Expanded(
                  child: o == null
                      ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                      : AbsorbPointer(absorbing: _busy, child: ListView(padding: const EdgeInsets.fromLTRB(12, 10, 12, 24), children: _form(o))),
                ),
                if (_maySave)
                  Container(
                    padding: EdgeInsets.fromLTRB(12, 10, 12, 10 + bottom),
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.75), border: const Border(top: BorderSide(color: Colors.white))),
                    child: SalesPrimaryButton(label: 'Save', icon: Icons.save_rounded, busy: _busy, onPressed: o == null ? null : _save),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(Widget a, [Widget? b]) => Padding(
        padding: const EdgeInsets.only(bottom: 11),
        child: b == null ? a : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: a), const SizedBox(width: 12), Expanded(child: b)]),
      );

  /// A field's decoration with its label kept on one line (made smaller when it is long).
  InputDecoration _decoration(String label, {bool required = false}) => salesFieldDecoration(label, required: required).copyWith(
        label: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text.rich(TextSpan(text: label, children: [if (required) const TextSpan(text: ' *', style: TextStyle(color: AppColors.danger))])),
        ),
        contentPadding: const EdgeInsets.fromLTRB(14, 16, 8, 16),
      );

  Widget _text(TextEditingController c, String label, {bool required = false, int max = 200, TextInputFormatter? number, ValueChanged<String>? onChanged}) => TextField(
        controller: c,
        maxLength: number == null ? max : null,
        keyboardType: number == null ? null : const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [?number],
        onChanged: onChanged,
        decoration: _decoration(label, required: required).copyWith(counterText: ''),
      );

  Widget _drop(String label, String? value, VoidCallback? onTap, {bool required = false}) =>
      SalesTapField(label: label, value: value, required: required, icon: Icons.keyboard_arrow_down_rounded, greyed: onTap == null, onTap: onTap, compact: true);

  Widget _check(String label, bool value, ValueChanged<bool> set) => InkWell(
        onTap: () => setState(() => set(!value)),
        borderRadius: BorderRadius.circular(10),
        child: Row(children: [
          Checkbox(value: value, onChanged: (v) => setState(() => set(v ?? false))),
          Flexible(child: Text(label, style: const TextStyle(fontSize: 15, color: AppColors.inkSoft))),
        ]),
      );

  String _taxLabel(_Tax t) => 'VAT-[${quotationQty(t.vat)}%] SD-[${quotationQty(t.sd)}%] AIT-[${quotationQty(t.ait)}%]';

  List<Widget> _form(ItemFormOptions o) {
    final taxes = [...o.taxSetups, if (_tax != null && !o.taxSetups.contains(_tax)) _tax!];
    final supplier = o.suppliers.where((s) => s.id == _supplierId).firstOrNull;
    String? category(String? id) => o.categories.where((c) => c.id == id).firstOrNull?.name;
    Widget categoryField(String label, int level, String? id, String? parentId, {required bool enabled}) => _drop(
          label,
          category(id),
          !enabled
              ? null
              : () => _pick(
                    label,
                    [for (final c in o.under(level, parentId)) (c.id, c.name)],
                    (v) => _setCategory(level, v),
                    addLabel: _mayAdd ? 'New ${label.toLowerCase()}' : null,
                    add: (name) => _addCategory(name, parentId, level),
                  ),
        );
    return [
      Row(children: [
        Expanded(child: _check('AutoBarCode', _autoBarcode, (v) => _autoBarcode = v)),
        const SizedBox(width: 12),
        Expanded(child: _check('Is Allow EBT', _allowEbt, (v) => _allowEbt = v)),
      ]),
      const SizedBox(height: 6),
      _row(_drop('Select Supplier', supplier == null ? null : itemSupplierLabel(supplier), _pickSupplier)),
      _row(_text(_name, 'Master Item Name', required: true, onChanged: (v) {
        if (!_printedNameTouched) _printedName.text = v;
      })),
      _row(_text(_code, 'Item Code', required: true, max: 30, onChanged: (v) {
        _codeTouched = v.isNotEmpty;
        if (!_printedCodeTouched) _printedCode.text = v;
      })),
      _row(
        _drop('Item Type', _itemType, () async {
          await _pick('Item Type', [for (final t in ItemApi.itemTypes) (t, t)], (v) => _itemType = v, clearable: false);
          if (!_editing) _suggest();
        }, required: true),
        _drop('Tag', _tag, () => _pickWord('Tag', o.tags, _tag, (v) => _tag = v)),
      ),
      _row(
        _drop(
          'Department',
          o.divisions.where((d) => d.id == _divisionId).firstOrNull?.name,
          () => _pick('Department', [for (final d in o.divisions) (d.id, d.name)], (v) => _divisionId = v, addLabel: _mayAdd ? 'New department' : null, add: (name) async {
            final id = await widget.api.addDivision(widget.scope, name);
            if (!mounted) return;
            setState(() {
              _options = _options!.copyWith(divisions: [..._options!.divisions, (id: id, name: name)]);
              _divisionId = id;
            });
          }),
        ),
        categoryField('Category', 1, _categoryId, null, enabled: true),
      ),
      _row(
        categoryField('Sub Category', 2, _subCategoryId, _categoryId, enabled: _categoryId != null),
        categoryField('Minor Category', 3, _minorCategoryId, _subCategoryId, enabled: _subCategoryId != null),
      ),
      _row(_text(_cost, 'Cost Price', number: purchaseMoneyInput), _text(_price, 'Standard Sales Price', number: purchaseMoneyInput)),
      _row(
        _drop('UOM', _uom, () => _pickUnit('UOM', (v) => _uom = v, clearable: false), required: true),
        _drop('Sales Tax Setup', _tax == null ? null : _taxLabel(_tax!), () => _pick('Sales Tax Setup', [for (final (i, t) in taxes.indexed) ('$i', _taxLabel(t))], (v) => _tax = v == null ? null : taxes[int.parse(v)])),
      ),
      _row(
        _drop('Alt. UOM', _altUom, () => _pickUnit('Alt. UOM', (v) => _altUom = v)),
        _text(_altUnit, 'Alt. Unit', number: inventoryQtyInput),
      ),
      _row(_text(_discount, 'Max Discount(%)', number: _percentInput), _text(_reorder, 'Re-order/Minimum Qty', number: inventoryQtyInput)),
      _row(
        _drop('Sales Setup', _salesSetup, () => _pickWord('Sales Setup', o.salesSetups, _salesSetup, (v) => _salesSetup = v)),
        _drop('Tax Item Type', _taxItemType, () => _pick('Tax Item Type', [for (final t in ItemApi.taxItemTypes) (t, t)], (v) => _taxItemType = v)),
      ),
      _moreDetails(),
      const SizedBox(height: 11),
      _photoRow(),
    ];
  }

  /// What else the ERP keeps for an item, folded away: the design's fields come first.
  Widget _moreDetails() => DecoratedBox(
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFFDDE6F5))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InkWell(
            onTap: () => setState(() => _more = !_more),
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
              child: Row(children: [
                const Expanded(child: Text('More Details', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink))),
                Icon(_more ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded, color: AppColors.inkSoft),
              ]),
            ),
          ),
          if (_more)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
              child: Column(children: [
                _row(_text(_printedName, 'Printed / Customer Item Name', onChanged: (v) => _printedNameTouched = v.isNotEmpty)),
                _row(_text(_printedCode, 'Printed Item Code', max: 30, onChanged: (v) => _printedCodeTouched = v.isNotEmpty), _text(_brand, 'Brand', max: 100)),
                _row(_text(_barcode, _autoBarcode ? 'Barcode (blank = auto)' : 'Barcode', max: 60), _text(_mrp, 'MRP', number: purchaseMoneyInput)),
                _row(_text(_trading, 'Trading Price', number: purchaseMoneyInput), _text(_dealer, 'Dealer Price', number: purchaseMoneyInput)),
                _row(_text(_weight, 'Net Weight', number: inventoryQtyInput), _drop('Weight Unit', _weightUnit, () => _pickUnit('Net Weight Unit', (v) => _weightUnit = v))),
                for (final (a, b) in [
                  (_check('Can be Sold', _canBeSold, (v) => _canBeSold = v), _check('Can be Purchased', _canBePurchased, (v) => _canBePurchased = v)),
                  (_check('Can be Produced', _canBeProduced, (v) => _canBeProduced = v), _check('Can be Rented', _canBeRented, (v) => _canBeRented = v)),
                  (_check('No Decimal Qty', _noDecimal, (v) => _noDecimal = v), _check('Batch Tracking', _batch, (v) => _batch = v)),
                  (_check('Default Item', _isDefault, (v) => _isDefault = v), _check('Active', _isActive, (v) => _isActive = v)),
                ])
                  Row(children: [Expanded(child: a), Expanded(child: b)]),
              ]),
            ),
        ]),
      );

  Widget _photoRow() {
    final url = _photoRemoved ? null : ItemImages.url(_imageUrl);
    const broken = Center(child: Icon(Icons.broken_image_rounded, color: AppColors.inkMuted));
    final picture = _photo != null
        ? Image.memory(_photo!, fit: BoxFit.cover, errorBuilder: (_, _, _) => broken)
        : url == null
            ? null
            : Image.network(url, fit: BoxFit.cover, errorBuilder: (_, _, _) => broken, loadingBuilder: (_, child, progress) => progress == null ? child : const Center(child: LogoLoader(size: 28)));
    final stored = _imageUrl != null && !_photoRemoved;
    return Row(children: [
      Expanded(
        child: picture == null
            ? Text(stored ? 'Photo attached.' : 'No file attached.', textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, color: AppColors.inkSoft))
            : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                ClipRRect(borderRadius: BorderRadius.circular(14), child: SizedBox(width: 84, height: 84, child: picture)),
                IconButton(
                  tooltip: 'Remove photo',
                  onPressed: () => setState(() {
                    // A new photo first; the stored one shows again and can be removed too.
                    if (_photo == null) _photoRemoved = true;
                    _photo = _uploaded = null;
                  }),
                  icon: const Icon(Icons.close_rounded, color: AppColors.danger),
                ),
              ]),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Material(
          color: const Color(0xFFDCE7FD),
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            onTap: _pickPhoto,
            borderRadius: BorderRadius.circular(18),
            child: const SizedBox(
              height: 52,
              child: Center(
                child: FittedBox(
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    SizedBox(width: 8),
                    Text('Upload Photo', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.accent)),
                    SizedBox(width: 8),
                    Icon(Icons.camera_rounded, color: AppColors.accent),
                    SizedBox(width: 8),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    ]);
  }
}

/// The suppliers A–Z; from 3 letters only those whose code, name or phone matches. Pops the
/// supplier's id, or a null id to take the supplier away.
class _SupplierDialog extends StatefulWidget {
  const _SupplierDialog({required this.suppliers, required this.clearable});
  final List<ItemSupplier> suppliers;
  final bool clearable;

  @override
  State<_SupplierDialog> createState() => _SupplierDialogState();
}

class _SupplierDialogState extends State<_SupplierDialog> {
  var _term = '';

  @override
  Widget build(BuildContext context) {
    final searching = _term.length >= 3;
    final shown = searching ? [for (final s in widget.suppliers) if (itemSupplierLabel(s).toLowerCase().contains(_term)) s] : widget.suppliers;
    final none = widget.clearable && !searching ? 1 : 0;
    return Dialog(
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 40),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(children: [
          TextField(
            onChanged: (v) => setState(() => _term = v.trim().toLowerCase()),
            decoration: InputDecoration(
              hintText: 'Type minimum 3 characters',
              prefixIcon: const Icon(Icons.search_rounded),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Color(0xFFDDE6F5))),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Color(0xFFDDE6F5))),
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: shown.isEmpty && none == 0
                ? const Center(child: Text('No supplier found', style: TextStyle(color: AppColors.inkMuted)))
                : Scrollbar(
                    child: ListView.separated(
                      itemCount: shown.length + none,
                      separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.line),
                      itemBuilder: (_, i) => InkWell(
                        onTap: () => Navigator.pop(context, (id: i < none ? null : shown[i - none].id)),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
                          child: i < none
                              ? const Text('None', style: TextStyle(fontSize: 15, color: AppColors.inkMuted))
                              : Text(itemSupplierLabel(shown[i - none]), style: const TextStyle(fontSize: 15, color: AppColors.ink)),
                        ),
                      ),
                    ),
                  ),
          ),
        ]),
      ),
    );
  }
}

/// Asks for the name of something new; pops it trimmed.
class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title, required this.max});
  final String title;
  final int max;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: TextField(controller: _name, autofocus: true, maxLength: widget.max, onSubmitted: (v) => Navigator.pop(context, v.trim()), decoration: salesFieldDecoration('Name')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, _name.text.trim()), child: const Text('Add')),
        ],
      );
}
