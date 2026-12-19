import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import '../sales/sales_pricing.dart' show round3;
import '../widgets/animated_logo.dart';
import 'inventory_widgets.dart';
import 'transfer_request_api.dart';

typedef _ItemFilter = ({String? type, String? category, String? sub, String? minor});

const _noFilter = (type: null, category: null, sub: null, minor: null);

/// Adds [line] to [lines]; the same item again adds to its line.
void addInventoryLine(List<TransferRequestLine> lines, TransferRequestLine line) {
  final at = lines.indexWhere((l) => l.itemId == line.itemId);
  if (at >= 0) {
    lines[at] = lines[at].withQty(round3(lines[at].qty + line.qty), remarks: line.remarks);
  } else {
    lines.add(line);
  }
}

/// The "Add Item" card of a form: an item of [warehouse] (or any, before one is chosen), its
/// stock there, its batch code when it has one, and the quantity.
class InventoryAddItem extends StatefulWidget {
  const InventoryAddItem({super.key, required this.items, required this.warehouse, required this.stock, required this.stockFailed, required this.date, required this.lineCount, required this.qtyLabel, required this.onAdd, this.pickBatch});
  final List<TransferItem> items;
  final TransferWarehouse? warehouse;

  /// Null while it loads.
  final Map<String, double>? stock;
  final bool stockFailed;

  /// Both go into the batch code.
  final DateTime date;
  final int lineCount;
  final String qtyLabel;
  final ValueChanged<TransferRequestLine> onAdd;

  /// Chooses one of the item's known batches.
  final Future<String?> Function(TransferItem item)? pickBatch;

  @override
  State<InventoryAddItem> createState() => _InventoryAddItemState();
}

class _InventoryAddItemState extends State<InventoryAddItem> {
  _ItemFilter _filter = _noFilter;
  TransferItem? _item;
  final _qty = TextEditingController(), _batch = TextEditingController();

  @override
  void didUpdateWidget(InventoryAddItem old) {
    super.didUpdateWidget(old);
    if (_item != null && !_item!.allowedIn(widget.warehouse?.id)) _item = null;
  }

  @override
  void dispose() {
    _qty.dispose();
    _batch.dispose();
    super.dispose();
  }

  void _toast(String text) => inventoryToast(context, text);

  Iterable<TransferItem> get _allowed => widget.items.where((i) => i.allowedIn(widget.warehouse?.id));
  Iterable<TransferItem> get _pickable => _allowed.where((i) =>
      (_filter.type == null || i.itemType == _filter.type) &&
      (_filter.category == null || i.category == _filter.category) &&
      (_filter.sub == null || i.subCategory == _filter.sub) &&
      (_filter.minor == null || i.minorCategory == _filter.minor));

  Future<void> _openFilter() async {
    FocusScope.of(context).unfocus();
    final p = await showModalBottomSheet<_ItemFilter>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _ItemFilterSheet(items: _allowed.toList(), initial: _filter),
    );
    if (p == null || !mounted) return;
    setState(() {
      _filter = p;
      if (_item != null && !_pickable.contains(_item)) _item = null;
    });
  }

  Future<void> _pickItem() async {
    final stock = widget.stock;
    final p = await pickInventory<TransferItem>(context, 'Select Item', [
      for (final i in _pickable)
        (value: i, title: i.name, subtitle: [i.code, i.uom, if (widget.warehouse != null && stock != null && !widget.stockFailed) 'stock ${transferQty(stock[i.id] ?? 0)}'].join(' · '), search: i.barcode ?? ''),
    ]);
    if (p?.value == null || !mounted) return;
    setState(() {
      _item = p!.value;
      _batch.text = _item!.batch ? TransferRequestApi.batchCode(_item!.code, widget.date, widget.lineCount + 1) : '';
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
      _item = null;
      _qty.clear();
      _batch.clear();
    });
    widget.onAdd(TransferRequestLine(itemId: item.id, code: item.code, name: item.name, uom: item.uom, qty: qty, remarks: batch));
  }

  @override
  Widget build(BuildContext context) {
    final item = _item, stock = widget.stock, warehouse = widget.warehouse;
    final have = item == null ? 0.0 : stock?[item.id] ?? 0;
    return InventoryCard(
      title: 'Add Item',
      trailing: IconButton(
        tooltip: 'Item Filter',
        visualDensity: VisualDensity.compact,
        onPressed: _openFilter,
        // A dot shows that the item list is narrowed.
        icon: Badge(isLabelVisible: _filter != _noFilter, child: const Icon(Icons.filter_alt_rounded, color: AppColors.accent)),
      ),
      children: [
        SalesTapField(label: 'Select Item', value: item == null ? null : '${item.code} - ${item.name}', placeholder: 'Select/Search Item', showPlaceholder: true, icon: Icons.keyboard_arrow_down_rounded, onTap: _pickItem),
        if (item != null && item.batch) TextField(controller: _batch, maxLength: 60, decoration: salesFieldDecoration('Batch Code').copyWith(
              counterText: '',
              suffixIcon: widget.pickBatch == null
                  ? null
                  : IconButton(
                      tooltip: 'Select Batch',
                      icon: const Icon(Icons.inventory_2_rounded, color: AppColors.accent),
                      onPressed: () async {
                        final code = await widget.pickBatch!(item);
                        if (code != null && mounted && _item == item) _batch.text = code;
                      },
                    ),
            ),
          ),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Text('Curr. Stock: ', style: TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: stock == null
                    ? const LogoLoader(size: 20, wait: false)
                    : Text(widget.stockFailed ? '—' : transferQty(have), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.ink)),
              ),
            ),
            IconButton(
              tooltip: 'Stock',
              visualDensity: VisualDensity.compact,
              onPressed: () => _toast(warehouse == null
                  ? 'Stock in the chosen warehouse. Select the warehouse first.'
                  : widget.stockFailed
                      ? 'The stock of ${warehouse.name} could not be loaded.'
                      : item == null
                          ? 'Stock in ${warehouse.name}. Select an item to see it.'
                          : '${item.name}: ${transferQty(have)} ${item.uom} in ${warehouse.name}.'),
              icon: const Icon(Icons.info_rounded, size: 20, color: AppColors.accent),
            ),
          ]),
          Text(widget.qtyLabel, style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
          const SizedBox(height: 6),
          InventoryQtyField(controller: _qty, uom: item?.uom),
        ]),
        InventoryLightButton(label: 'Add', icon: Icons.add_rounded, onPressed: _add),
      ],
    );
  }
}

/// Item Type → Category → Sub Category → Minor Category, each narrowing the next.
class _ItemFilterSheet extends StatefulWidget {
  const _ItemFilterSheet({required this.items, required this.initial});
  final List<TransferItem> items;
  final _ItemFilter initial;

  @override
  State<_ItemFilterSheet> createState() => _ItemFilterSheetState();
}

class _ItemFilterSheetState extends State<_ItemFilterSheet> {
  late _ItemFilter _f = widget.initial;

  Iterable<TransferItem> get _byType => widget.items.where((i) => _f.type == null || i.itemType == _f.type);
  Iterable<TransferItem> get _byCategory => _byType.where((i) => i.category == _f.category);
  Iterable<TransferItem> get _bySub => _byCategory.where((i) => i.subCategory == _f.sub);

  Widget _pick(String label, String? value, Iterable<String?>? values, _ItemFilter Function(String?) next) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: SalesTapField(
          label: label,
          value: value,
          icon: Icons.keyboard_arrow_down_rounded,
          greyed: values == null,
          onTap: values == null
              ? null
              : () async {
                  final names = {for (final v in values) ?v}.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
                  final p = await pickInventory<String>(context, label, [for (final v in names) (value: v, title: v, subtitle: null, search: '')], clearable: true);
                  if (p != null && mounted) setState(() => _f = next(p.value));
                },
        ),
      );

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Item Filter', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(height: 16),
            _pick('Item Type', _f.type, widget.items.map((i) => i.itemType), (v) => (type: v, category: null, sub: null, minor: null)),
            _pick('Category', _f.category, _byType.map((i) => i.category), (v) => (type: _f.type, category: v, sub: null, minor: null)),
            _pick('Sub Category', _f.sub, _f.category == null ? null : _byCategory.map((i) => i.subCategory), (v) => (type: _f.type, category: _f.category, sub: v, minor: null)),
            _pick('Minor Category', _f.minor, _f.sub == null ? null : _bySub.map((i) => i.minorCategory), (v) => (type: _f.type, category: _f.category, sub: _f.sub, minor: v)),
            Row(children: [
              Expanded(child: InventoryResetButton(onPressed: () => Navigator.pop<_ItemFilter>(context, _noFilter))),
              const SizedBox(width: 10),
              Expanded(child: SalesPrimaryButton(label: 'Apply', onPressed: () => Navigator.pop(context, _f))),
            ]),
          ]),
        ),
      );
}
