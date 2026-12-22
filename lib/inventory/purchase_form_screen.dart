import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart' show BarcodeFormat;

import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../rtm/collection_screen.dart' show OutletCodeScanner;
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart' show QuotationHeader, QuotationProblem, quotationQty;
import '../widgets/animated_logo.dart';
import 'inventory_widgets.dart';
import 'purchase_scan.dart';
import 'purchases_api.dart';

/// Up to 10 digits and 2 decimals, as an amount is stored.
final purchaseMoneyInput = TextInputFormatter.withFunction((before, after) => RegExp(r'^\d{0,10}(\.\d{0,2})?$').hasMatch(after.text) ? after : before);

double _value(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;

/// Scans an item's barcode; null when the page was closed.
typedef ItemCodeScanner = Future<String?> Function(BuildContext context);

Future<String?> scanItemCode(BuildContext context) =>
    Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const OutletCodeScanner(name: 'item code', hint: 'RM-00001', formats: [BarcodeFormat.all])));

/// The page around both purchase forms.
class _Page extends StatelessWidget {
  const _Page({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.dark,
          child: SoftBackground(child: SafeArea(bottom: false, child: Column(children: [QuotationHeader(title: title), ...children]))),
        ),
      );
}

/// "Purchases" › Add: items one by one, or many at once from a photo or PDF; both go on one
/// Review. Pops what was saved.
class PurchaseFormScreen extends StatefulWidget {
  const PurchaseFormScreen({super.key, required this.api, required this.scope, this.scanner = scanItemCode, this.reader = readPurchaseDocument});
  final PurchasesApi api;
  final SalesScope scope;
  final ItemCodeScanner scanner;
  final PurchaseReader reader;

  static Future<SavedPurchase?> open(BuildContext context, {required PurchasesApi api, required SalesScope scope}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => PurchaseFormScreen(api: api, scope: scope)));

  @override
  State<PurchaseFormScreen> createState() => _PurchaseFormScreenState();
}

class _PurchaseFormScreenState extends State<PurchaseFormScreen> {
  PurchaseOptions? _o;
  String? _error;
  var _tab = 0;

  var _type = purchaseItemTypes.first;
  String? _supplierId, _categoryId;
  PurchaseItem? _item;
  final _code = TextEditingController(), _qty = TextEditingController(text: '1'), _desc = TextEditingController();
  final _units = TextEditingController(text: '0'), _cost = TextEditingController(text: '0'), _discount = TextEditingController(text: '0'), _retail = TextEditingController(text: '0');

  /// Added one by one, and read from documents.
  final _lines = <ScannedLine>[], _scanned = <ScannedLine>[], _returned = <ScannedLine>[];

  /// What is being read now: true for the return items.
  bool? _reading;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_code, _qty, _desc, _units, _cost, _discount, _retail]) {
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

  // ── Fields ─────────────────────────────────────────────────────────────────

  Future<void> _pickType() async {
    final p = await pickInventory<String>(context, 'Type', [for (final t in _o!.types) (value: t, title: t, subtitle: null, search: '')]);
    if (p?.value == null || !mounted) return;
    // Any item can be bought as any type: an asset or a service need not be set up as one.
    setState(() => _type = p!.value!);
  }

  Future<void> _pickPayee() async {
    final p = await pickInventory<String>(context, 'Payee', [for (final s in _o!.suppliers) (value: s.id, title: s.name, subtitle: [s.code, ?s.phone].where((v) => v.isNotEmpty).join(' · '), search: '')]);
    if (p?.value != null && mounted) setState(() => _supplierId = p!.value);
  }

  Future<void> _pickDept() async {
    final used = {for (final i in _o!.items) if (_ofType(i)) ?i.categoryId};
    final p = await pickInventory<String>(context, 'Dept.', [for (final c in _o!.categories) if (_o!.under(c.id).any(used.contains)) (value: c.id, title: c.name, subtitle: null, search: '')], clearable: true);
    if (p == null || !mounted) return;
    setState(() {
      _categoryId = p.value;
      if (_item != null && p.value != null && !_o!.under(p.value!).contains(_item!.categoryId)) _clearItem();
    });
  }

  Future<PurchaseItem?> _chooseItem({String? categoryId, bool everyType = false}) async {
    final within = categoryId == null ? null : _o!.under(categoryId);
    final p = await pickInventory<PurchaseItem>(context, 'Select Item', [
      for (final i in _o!.items)
        if ((everyType || _ofType(i)) && (within == null || within.contains(i.categoryId))) (value: i, title: i.name, subtitle: [i.code, i.uom, if (i.cost > 0) taka(i.cost)].join(' · '), search: i.barcode),
    ]);
    return p?.value;
  }

  /// Items of the chosen type, or every item when none is set up as that type.
  bool _ofType(PurchaseItem i) => i.type == _type || !_o!.items.any((o) => o.type == _type);

  Future<void> _pickItem() async {
    final item = await _chooseItem(categoryId: _categoryId);
    if (item != null && mounted) setState(() => _useItem(item));
  }

  void _useItem(PurchaseItem i) {
    _item = i;
    // A service item is bought as a service; otherwise the type chosen stays.
    if (i.type != purchaseItemTypes.first) _type = i.type;
    _categoryId = i.categoryId;
    _code.text = i.barcode.isEmpty ? i.code : i.barcode;
    _units.text = quotationQty(i.unitsPerCase);
    _cost.text = _money(i.cost * i.unitsPerCase);
    _discount.text = '0';
    _retail.text = _money(i.retail);
    if (!(_value(_qty) > 0)) _qty.text = '1';
  }

  static String _money(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

  void _clearItem() {
    _item = null;
    _code.clear();
    _desc.clear();
    _qty.text = '1';
    for (final c in [_units, _cost, _discount, _retail]) {
      c.text = '0';
    }
  }

  void _find(String code) {
    if (code.trim().isEmpty) return;
    final item = _o!.byCode(code);
    if (item == null) return _toast('No item has the code "${code.trim()}".');
    setState(() => _useItem(item));
  }

  Future<void> _scan() async {
    FocusScope.of(context).unfocus();
    final code = await widget.scanner(context);
    if (code != null && mounted) _find(code);
  }

  void _step(int by) {
    final v = _value(_qty) + by;
    if (v > 0) setState(() => _qty.text = quotationQty(v));
  }

  PurchaseLine? get _current => _item == null
      ? null
      : PurchaseLine(item: _item!, cases: _value(_qty), unitsPerCase: _value(_units), caseCost: _value(_cost), caseDiscount: _value(_discount), retail: _item!.sellable && _o!.mayPrice ? _value(_retail) : null, chosenType: _type, desc: _desc.text.trim());

  /// Adds the item on the form; false when it cannot be.
  bool _add() {
    FocusScope.of(context).unfocus();
    final line = _current;
    if (line == null) {
      _toast('Scan or select an item first.');
      return false;
    }
    final problem = line.problem;
    if (problem != null) {
      _toast(problem);
      return false;
    }
    setState(() {
      // The same item at the same cost adds to its line.
      final same = _lines.where((s) {
        final l = s.line!;
        return l.item.id == line.item.id && l.unitsPerCase == line.unitsPerCase && l.caseCost == line.caseCost && l.caseDiscount == line.caseDiscount && l.retail == line.retail && l.type == line.type && l.desc == line.desc;
      }).firstOrNull;
      same == null ? _lines.add(ScannedLine.of(line)) : same.line = same.line!.copy(cases: same.line!.cases + line.cases);
      _clearItem();
    });
    return true;
  }

  // ── Scan Multiple Items ────────────────────────────────────────────────────

  Future<void> _read({required bool returns, required bool pdf}) async {
    if (_reading != null) return;
    try {
      final pages = await widget.reader(context, pdf: pdf, onReading: () {
        if (mounted) setState(() => _reading = returns);
      });
      if (pages == null || !mounted) return;
      final found = PurchaseMatcher(_o!.items).read(pages);
      if (found.isEmpty) return _toast('No items could be read. Take a clear, straight photo of the item list.');
      setState(() => (returns ? _returned : _scanned).addAll(found));
    } on SalesException catch (e) {
      if (mounted) _toast(e.message);
    } on Exception {
      if (mounted) _toast(pdf ? 'This PDF could not be read.' : 'The photo could not be read. Check the app permissions.');
    } finally {
      if (mounted) setState(() => _reading = null);
    }
  }

  Future<void> _editScanned(ScannedLine s) async {
    var line = s.line;
    if (line == null) {
      final item = await _chooseItem(everyType: true);
      if (item == null || !mounted) return;
      setState(() => s.match(item));
      line = s.line!;
      if (s.sure) return;
    }
    final made = await showDialog<PurchaseLine>(context: context, builder: (_) => _LineDialog(line: line!));
    if (made == null || !mounted) return;
    setState(() {
      s.line = made;
      s.sure = true;
    });
  }

  // ── Review ─────────────────────────────────────────────────────────────────

  bool get _empty => _lines.isEmpty && _scanned.isEmpty && _returned.isEmpty;

  Future<void> _review() async {
    FocusScope.of(context).unfocus();
    // An item still on the form is part of the purchase.
    if (_tab == 0 && _item != null && !_add()) return;
    if (_supplierId == null) return _toast('Select the payee.');
    final lines = [..._lines, ..._scanned.where((s) => s.line != null)], returns = [..._returned.where((s) => s.line != null)];
    if (lines.isEmpty && returns.isEmpty) return _toast('Add at least one item.');
    final saved = await Navigator.of(context).push<SavedPurchase>(
      MaterialPageRoute(
        builder: (_) => PurchaseReviewScreen(
          api: widget.api,
          scope: widget.scope,
          options: _o!,
          supplierId: _supplierId!,
          lines: lines,
          returns: returns,
          unmatched: [..._scanned, ..._returned].where((s) => s.line == null).length,
          onRemoved: (s) {
            for (final list in [_lines, _scanned, _returned]) {
              list.remove(s);
            }
          },
        ),
      ),
    );
    if (!mounted) return;
    // Quantities may have been corrected there.
    if (saved == null) return setState(() {});
    setState(() {
      _lines.clear();
      _scanned.clear();
      _returned.clear();
    });
    Navigator.of(context).pop(saved);
  }

  Future<void> _leave() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Leave this purchase?'),
        content: const Text('The items added have not been saved.'),
        actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Stay')), FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Leave'))],
      ),
    );
    if (yes == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: _empty,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _leave();
        },
        child: _Page(title: 'Purchases', children: [
          _Tabs(labels: const ['Item-wise', 'Scan Multiple Items'], selected: _tab, onSelect: (i) => setState(() => _tab = i)),
          Expanded(
            child: _o == null
                ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                : SingleChildScrollView(
                    key: ValueKey(_tab),
                    padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      _Band(clear: true, children: [
                        _Tap(label: 'Type:', value: _type, onTap: _pickType),
                        _Tap(
                          label: 'Payee:',
                          value: switch (_o!.suppliers.where((s) => s.id == _supplierId).firstOrNull) {
                            final s? => s.code.isEmpty ? s.name : '${s.code} - ${s.name}',
                            null => null,
                          },
                          onTap: _pickPayee,
                        ),
                      ]),
                      if (_tab == 0) ..._itemWise() else ..._multiple(),
                    ]),
                  ),
          ),
        ]),
      );

  List<Widget> _itemWise() {
    final item = _item, line = _current;
    final lines = [for (final s in _lines) s.line!];
    final unitCost = line?.unitCost ?? 0;
    final sells = item != null && item.sellable;
    return [
      _Band(children: [
        Row(children: [
          const Text('Scan Code:', style: _rowLabel),
          const SizedBox(width: 14),
          Expanded(
            child: TextField(
              controller: _code,
              textInputAction: TextInputAction.search,
              onSubmitted: _find,
              style: const TextStyle(fontSize: 16, color: AppColors.ink),
              decoration: const InputDecoration(hintText: 'Enter Scan Code', filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, contentPadding: EdgeInsets.symmetric(vertical: 12)),
            ),
          ),
          _Chip(label: 'Scan', icon: const Icon(Icons.photo_camera_rounded, size: 18, color: AppColors.inkSoft), onTap: _scan),
        ]),
      ]),
      _Band(children: [
        _Tap(label: 'Item:', value: item == null ? null : '${item.code} - ${item.name}', hint: 'Select item', onTap: _pickItem),
        _Labelled(
          label: 'Desc:',
          child: TextField(
            key: const ValueKey('purchase-desc'),
            controller: _desc,
            inputFormatters: [LengthLimitingTextInputFormatter(200)],
            minLines: 1,
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
            style: const TextStyle(fontSize: 15, color: AppColors.ink),
            decoration: _box.copyWith(hintText: 'Enter description'),
          ),
        ),
      ]),
      _Band(children: [
        Row(children: [
          const Text('Qty', style: _rowLabel),
          Expanded(
            child: TextField(
              controller: _qty,
              textAlign: TextAlign.center,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [inventoryQtyInput],
              onChanged: (_) => setState(() {}),
              style: const TextStyle(fontSize: 16, color: AppColors.ink),
              decoration: const InputDecoration(filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none),
            ),
          ),
          _Step(icon: Icons.add_rounded, tooltip: 'More', onTap: () => _step(1)),
          const SizedBox(width: 8),
          _Step(icon: Icons.remove_rounded, tooltip: 'Less', onTap: () => _step(-1)),
        ]),
      ]),
      _Band(clear: true, children: [_Tap(label: 'Dept.:', value: _o!.categories.where((c) => c.id == _categoryId).firstOrNull?.name, hint: 'Select', onTap: _pickDept)]),
      _Band(children: [
        _pair(_field('Units/Case:', _units, inventoryQtyInput, suffix: item?.uom), _field('Case Cost:', _cost, purchaseMoneyInput)),
        _pair(_field('Case Disc.:', _discount, purchaseMoneyInput), _Shown(label: 'Extd Cost:', value: _money(line?.problem == null ? line?.total ?? 0 : 0))),
        _pair(
          _field('Units Retail:', _retail, purchaseMoneyInput, enabled: item == null || (sells && _o!.mayPrice)),
          _Shown(label: 'Margin:', value: '${quotationQty(sells ? PurchaseLine.margin(_value(_retail), unitCost) : 0)}${sells ? '%' : ''}'),
        ),
        if (item != null && !sells) const Text('This item is not sold, so it has no retail price.', style: _hint),
        if (sells && !_o!.mayPrice) const Text('You do not have permission to change retail prices.', style: _hint),
      ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: InventorySurface(
          child: Row(children: [
            for (final (label, value) in [('Scanned', '${lines.length}'), ('Qty', quotationQty(lines.fold(0.0, (s, l) => s + l.qty))), ('Total Cost', taka(lines.fold(0.0, (s, l) => s + l.total)))])
              Expanded(
                child: Column(children: [
                  FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink))),
                  Text(label, style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
                ]),
              ),
          ]),
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(children: [
          Expanded(
            child: Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              child: InkWell(
                onTap: _add,
                borderRadius: BorderRadius.circular(18),
                child: const SizedBox(height: 52, child: Center(child: Text('Add Item', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)))),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: SalesPrimaryButton(label: 'Review', onPressed: _review)),
        ]),
      ),
    ];
  }

  List<Widget> _multiple() => [
        _section('Purchase Items:', _scanned, returns: false),
        _section('Return Items:', _returned, returns: true),
        Padding(padding: const EdgeInsets.fromLTRB(16, 20, 16, 0), child: SalesPrimaryButton(label: 'Review', onPressed: _reading == null ? _review : null)),
      ];

  Widget _section(String title, List<ScannedLine> rows, {required bool returns}) {
    final matched = rows.where((r) => r.line != null).length;
    final allowed = !returns || _o!.mayReturn;
    final idle = allowed && _reading == null;
    return _Band(children: [
      Row(children: [
        Expanded(child: Text(title, style: const TextStyle(fontSize: 16.5, color: AppColors.inkSoft))),
        _Chip(label: 'Photo', icon: const Icon(Icons.attachment_rounded, size: 19, color: AppColors.inkSoft), onTap: idle ? () => _read(returns: returns, pdf: false) : null),
        const SizedBox(width: 8),
        _Chip(label: 'PDF', icon: const Icon(Icons.picture_as_pdf_rounded, size: 18, color: Color(0xFFDC2626)), onTap: idle ? () => _read(returns: returns, pdf: true) : null),
      ]),
      Container(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFFE6ECF7))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            for (final (text, color, at) in [
              ('Total: ${rows.length}', AppColors.inkSoft, Alignment.centerLeft),
              ('Matched: $matched', AppColors.accentStrong, Alignment.center),
              ('Unmatched: ${rows.length - matched}', const Color(0xFFDC2626), Alignment.centerRight),
            ])
              Expanded(child: Align(alignment: at, child: FittedBox(fit: BoxFit.scaleDown, child: Text(text, style: TextStyle(fontSize: 14.5, color: color))))),
          ]),
          const SizedBox(height: 4),
          if (!allowed)
            const Text('You do not have permission to create purchase returns.', style: _hint)
          else if (_reading == returns)
            const Padding(padding: EdgeInsets.all(12), child: Center(child: SizedBox(width: 48, height: 48, child: LogoLoader())))
          else if (rows.isEmpty)
            const Text('No items added.', style: TextStyle(fontSize: 14.5, color: AppColors.inkMuted)),
          for (final r in rows) _scannedTile(r, () => setState(() => rows.remove(r)), returns: returns),
        ]),
      ),
    ]);
  }

  Widget _scannedTile(ScannedLine s, VoidCallback remove, {required bool returns}) {
    final l = s.line;
    return InkWell(
      onTap: () => _editScanned(s),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          Icon(l == null ? Icons.help_outline_rounded : (s.sure ? Icons.check_circle_rounded : Icons.error_outline_rounded), size: 20, color: l == null ? const Color(0xFFDC2626) : (s.sure ? AppColors.success : AppColors.warning)),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l?.item.name ?? s.text, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
              Text(
                l == null ? 'Tap to select the item' : '${l.item.code} · ${quotationQty(l.qty)} ${l.item.uom} × ${taka(l.unitCost)} = ${taka(returns ? l.returnTotal : l.total)}',
                style: TextStyle(fontSize: 12.5, color: l == null ? const Color(0xFFDC2626) : AppColors.inkSoft),
              ),
              if (l != null && !s.sure) const Text('Check the quantity and cost', style: TextStyle(fontSize: 12.5, color: Color(0xFFB45309))),
            ]),
          ),
          IconButton(tooltip: 'Remove', onPressed: remove, icon: const Icon(Icons.close_rounded, size: 20, color: AppColors.danger)),
        ]),
      ),
    );
  }

  Widget _pair(Widget a, Widget b) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: a), const SizedBox(width: 16), Expanded(child: b)]);

  Widget _field(String label, TextEditingController c, TextInputFormatter format, {String? suffix, bool enabled = true}) => _Labelled(
        label: label,
        child: TextField(
          controller: c,
          enabled: enabled,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [format],
          onTap: () => c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length),
          onChanged: (_) => setState(() {}),
          decoration: _box.copyWith(suffixText: suffix, fillColor: enabled ? null : const Color(0xFFEDF1F8)),
        ),
      );
}

const _rowLabel = TextStyle(fontSize: 16, color: AppColors.ink);
const _hint = TextStyle(fontSize: 13, color: AppColors.inkMuted);

InputDecoration get _box {
  OutlineInputBorder border(Color c) => OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: c));
  return InputDecoration(filled: true, fillColor: Colors.white.withValues(alpha: 0.85), contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 15), border: border(const Color(0xFFDDE6F5)), enabledBorder: border(const Color(0xFFDDE6F5)), disabledBorder: border(const Color(0xFFDDE6F5)), focusedBorder: border(AppColors.accent));
}

/// A strip of the form; [clear] lets the background through.
class _Band extends StatelessWidget {
  const _Band({required this.children, this.clear = false});
  final List<Widget> children;
  final bool clear;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 6),
        color: Colors.white.withValues(alpha: clear ? 0.35 : 0.85),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final c in children) Padding(padding: const EdgeInsets.only(bottom: 10), child: c)]),
      );
}

class _Labelled extends StatelessWidget {
  const _Labelled({required this.label, required this.child});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Text(label, style: const TextStyle(fontSize: 14, color: AppColors.ink)), const SizedBox(height: 5), child]);
}

class _Tap extends StatelessWidget {
  const _Tap({required this.label, required this.value, required this.onTap, this.hint = 'Select'});
  final String label, hint;
  final String? value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _Labelled(
        label: label,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: InputDecorator(decoration: _box, child: Text(value ?? hint, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, color: value == null ? AppColors.inkMuted : AppColors.ink))),
        ),
      );
}

/// A figure that follows from the others.
class _Shown extends StatelessWidget {
  const _Shown({required this.label, required this.value});
  final String label, value;

  @override
  Widget build(BuildContext context) => _Labelled(label: label, child: InputDecorator(decoration: _box.copyWith(fillColor: const Color(0xFFF1F5FC)), child: Text(value, maxLines: 1, style: const TextStyle(fontSize: 16, color: AppColors.ink))));
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.icon, required this.onTap});
  final String label;
  final Widget icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Opacity(
        opacity: onTap == null ? 0.5 : 1,
        child: Material(
          color: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: Color(0xFFEAF0F9))),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(20),
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12), child: Row(mainAxisSize: MainAxisSize.min, children: [icon, const SizedBox(width: 6), Text(label, style: const TextStyle(fontSize: 14.5, color: AppColors.inkSoft))])),
          ),
        ),
      );
}

class _Step extends StatelessWidget {
  const _Step({required this.icon, required this.tooltip, required this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Material(
          color: const Color(0xFFEFF4FF),
          borderRadius: BorderRadius.circular(16),
          child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(16), child: SizedBox(width: 48, height: 48, child: Icon(icon, size: 20, color: AppColors.ink))),
        ),
      );
}

class _Tabs extends StatelessWidget {
  const _Tabs({required this.labels, required this.selected, required this.onSelect});
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: Colors.white.withValues(alpha: 0.5),
        child: Row(children: [
          for (final (i, label) in labels.indexed)
            Expanded(
              child: InkWell(
                onTap: () => onSelect(i),
                child: Container(
                  alignment: Alignment.center,
                  padding: const EdgeInsets.fromLTRB(4, 14, 4, 12),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: i == selected ? AppColors.accent : Colors.transparent, width: 3))),
                  child: FittedBox(fit: BoxFit.scaleDown, child: Text(label, style: TextStyle(fontSize: 16.5, color: i == selected ? AppColors.ink : AppColors.inkMuted))),
                ),
              ),
            ),
        ]),
      );
}

/// Changes a line's quantity and cost.
class _LineDialog extends StatefulWidget {
  const _LineDialog({required this.line});
  final PurchaseLine line;

  @override
  State<_LineDialog> createState() => _LineDialogState();
}

class _LineDialogState extends State<_LineDialog> {
  late final _qty = TextEditingController(text: quotationQty(widget.line.cases)), _cost = TextEditingController(text: _PurchaseFormScreenState._money(widget.line.caseCost));

  @override
  void dispose() {
    _qty.dispose();
    _cost.dispose();
    super.dispose();
  }

  PurchaseLine get _made => widget.line.copy(cases: _value(_qty), caseCost: _value(_cost));

  @override
  Widget build(BuildContext context) {
    final l = widget.line, cases = l.unitsPerCase != 1;
    final problem = _made.problem;
    Widget field(String label, TextEditingController c, TextInputFormatter format, {String? suffix}) => TextField(
          controller: c,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [format],
          onChanged: (_) => setState(() {}),
          decoration: salesFieldDecoration(label).copyWith(suffixText: suffix),
        );
    return AlertDialog(
      title: Text(l.item.name, style: const TextStyle(fontSize: 17)),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        field('Quantity', _qty, inventoryQtyInput, suffix: cases ? 'case' : l.item.uom),
        const SizedBox(height: 14),
        field(cases ? 'Case Cost' : 'Unit Cost', _cost, purchaseMoneyInput),
        const SizedBox(height: 10),
        Text(problem ?? 'Total ${taka(_made.total)}', style: TextStyle(fontSize: 13.5, color: problem == null ? AppColors.inkSoft : AppColors.danger)),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')), FilledButton(onPressed: problem == null ? () => Navigator.pop(context, _made) : null, child: const Text('Set'))],
    );
  }
}

/// "Review": what will be saved, where the goods go, and the supplier's papers. A line changed
/// or removed here stays so on the form. Pops what was saved.
class PurchaseReviewScreen extends StatefulWidget {
  const PurchaseReviewScreen({super.key, required this.api, required this.scope, required this.options, required this.supplierId, required this.lines, required this.returns, required this.onRemoved, this.unmatched = 0});
  final PurchasesApi api;
  final SalesScope scope;
  final PurchaseOptions options;
  final String supplierId;

  /// Each with its item.
  final List<ScannedLine> lines, returns;
  final ValueChanged<ScannedLine> onRemoved;

  /// Read lines without an item, which are left out.
  final int unmatched;

  @override
  State<PurchaseReviewScreen> createState() => _PurchaseReviewScreenState();
}

class _PurchaseReviewScreenState extends State<PurchaseReviewScreen> {
  late String? _warehouseId = widget.options.warehouseId;
  late DateTime _date = widget.api.today;
  final _invoice = TextEditingController(), _challan = TextEditingController(), _remarks = TextEditingController();
  late final _lines = [...widget.lines], _returns = [...widget.returns];
  var _saving = false;

  @override
  void dispose() {
    _invoice.dispose();
    _challan.dispose();
    _remarks.dispose();
    super.dispose();
  }

  PurchaseInput get _input => PurchaseInput(supplierId: widget.supplierId, warehouseId: _warehouseId, date: _date, invoice: _invoice.text, challan: _challan.text, remarks: _remarks.text, lines: [for (final s in _lines) s.line!], returns: [for (final s in _returns) s.line!]);

  Future<void> _pickWarehouse() async {
    final p = await pickInventory<String>(context, 'Warehouse', [for (final w in widget.options.warehouses) (value: w.id, title: w.name, subtitle: w.officeName, search: '')]);
    if (p?.value != null && mounted) setState(() => _warehouseId = p!.value);
  }

  Future<void> _pickDate() async {
    final today = widget.api.today;
    final p = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(today.year - 1), lastDate: today, helpText: 'Purchase Date');
    if (p != null && mounted) setState(() => _date = p);
  }

  Future<void> _save() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    final input = _input, invalid = widget.api.validate(input);
    if (invalid != null) return inventoryToast(context, invalid);
    setState(() => _saving = true);
    try {
      final saved = await widget.api.save(widget.scope, input);
      if (!mounted) return;
      setState(() => _saving = false);
      Navigator.of(context).pop(saved);
    } on SalesException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      inventoryToast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final input = _input, o = widget.options;
    final supplier = o.suppliers.firstWhere((s) => s.id == widget.supplierId);
    final warehouse = o.warehouses.where((w) => w.id == _warehouseId).firstOrNull;
    final unsure = [..._lines, ..._returns].where((s) => !s.sure).length;
    return PopScope(
      canPop: !_saving,
      child: _Page(title: 'Review', children: [
        Expanded(
          child: AbsorbPointer(
            // What is being saved cannot change under it.
            absorbing: _saving,
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 14, 12, 20), children: [
              if (widget.unmatched > 0) _Note('${widget.unmatched} unmatched ${widget.unmatched == 1 ? 'line is' : 'lines are'} left out. Go back to select the items.'),
              if (unsure > 0) _Note('The quantity or cost of $unsure scanned ${unsure == 1 ? 'item' : 'items'} could not be read for certain. Check them below.'),
              InventoryCard(title: supplier.name, children: [
                SalesTapField(label: 'Warehouse', required: true, value: warehouse == null ? null : '${warehouse.name} · ${warehouse.officeName}', icon: Icons.keyboard_arrow_down_rounded, onTap: _pickWarehouse),
                SalesTapField(label: 'Purchase Date', required: true, value: orderDate(_date), icon: Icons.calendar_month_rounded, onTap: _pickDate),
                TextField(controller: _invoice, inputFormatters: [LengthLimitingTextInputFormatter(100)], decoration: salesFieldDecoration('Supplier Invoice No')),
                TextField(controller: _challan, inputFormatters: [LengthLimitingTextInputFormatter(100)], decoration: salesFieldDecoration('Challan No')),
                TextField(controller: _remarks, inputFormatters: [LengthLimitingTextInputFormatter(300)], maxLines: 2, minLines: 1, decoration: salesFieldDecoration('Remarks')),
              ]),
              if (_lines.isNotEmpty) ...[const SizedBox(height: 14), _list('Purchase Items', _lines, returns: false)],
              if (_returns.isNotEmpty) ...[const SizedBox(height: 14), _list('Return Items', _returns, returns: true)],
            ]),
          ),
        ),
        Container(
          color: Colors.white.withValues(alpha: 0.85),
          padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + MediaQuery.paddingOf(context).bottom),
          child: Column(children: [
            if (_lines.isNotEmpty) InventoryInfo('Purchase Total', taka(input.total)),
            if (_returns.isNotEmpty) InventoryInfo('Return Total', '- ${taka(input.returnTotal)}'),
            const SizedBox(height: 8),
            SalesPrimaryButton(label: 'Save Purchase', busy: _saving, onPressed: _save),
          ]),
        ),
      ]),
    );
  }

  Widget _list(String title, List<ScannedLine> lines, {required bool returns}) => InventoryCard(title: '$title (${lines.length})', children: [
        for (final (s, l) in [for (final s in lines) (s, s.line!)])
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 0, 8),
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(14)),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(l.item.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                  Text([l.item.code, if (l.type != purchaseItemTypes.first) l.type, if (l.desc.isNotEmpty) l.desc, ?l.note].join(' · '), style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                  Text('${quotationQty(l.qty)} ${l.item.uom} × ${taka(l.unitCost)} = ${taka(returns ? l.returnTotal : l.total)}', style: const TextStyle(fontSize: 13, color: AppColors.ink)),
                  if (!s.sure) const Text('Check the quantity and cost', style: TextStyle(fontSize: 12.5, color: Color(0xFFB45309))),
                  if (!(l.caseCost > 0)) const Text('No cost entered', style: TextStyle(fontSize: 12.5, color: Color(0xFFB45309))),
                  if (!returns && l.newRetail) Text('Retail price ${l.item.retail > 0 ? '${taka(l.item.retail)} → ' : ''}${taka(l.retail!)}', style: const TextStyle(fontSize: 12.5, color: AppColors.accentStrong)),
                ]),
              ),
              IconButton(
                tooltip: 'Edit',
                onPressed: () async {
                  final made = await showDialog<PurchaseLine>(context: context, builder: (_) => _LineDialog(line: l));
                  if (made == null || !mounted) return;
                  setState(() {
                    s.line = made;
                    s.sure = true;
                  });
                },
                icon: const Icon(Icons.edit_outlined, size: 20, color: AppColors.accent),
              ),
              IconButton(tooltip: 'Remove', onPressed: () {
                setState(() => lines.remove(s));
                widget.onRemoved(s);
              }, icon: const Icon(Icons.delete_outline_rounded, size: 20, color: AppColors.danger)),
            ]),
          ),
      ]);
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: const Color(0xFFFFF7E6), borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0xFFF5DFAE))),
        child: Row(children: [const Icon(Icons.error_outline_rounded, size: 20, color: Color(0xFFB45309)), const SizedBox(width: 10), Expanded(child: Text(text, style: const TextStyle(fontSize: 13.5, color: Color(0xFF92400E))))]),
      );
}
