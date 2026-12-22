import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../inventory/inventory_widgets.dart' show inventoryQtyInput, pickInventory;
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart';
import '../sales/sales_pricing.dart' show round3;
import '../widgets/animated_logo.dart';
import 'po_form_screen.dart' show PurchasePickSheet, PurchaseStep, PurchaseSupplierSheet;
import 'receive_api.dart';

String _n(double v) => taka(v).replaceFirst('৳ ', '');
String _plain(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);
double _num(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;
double _r2(double v) => (v * 100).roundToDouble() / 100;

typedef ReceiveResult = ({String number, String status, String order});

Widget _card(String title, List<Widget> children) => Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24), boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))]),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), gradient: const LinearGradient(colors: [Colors.white, Color(0xFFE4EBFB)], begin: Alignment.topCenter, end: Alignment.bottomCenter)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
          const Divider(height: 18, color: Color(0xFFE6EAF4)),
          for (final c in children) Padding(padding: const EdgeInsets.only(bottom: 12), child: c),
        ]),
      ),
    );

Widget _field(TextEditingController c, String label, {int max = 100, bool number = false, VoidCallback? changed, bool enabled = true}) => TextField(
      controller: c,
      maxLength: max,
      enabled: enabled,
      keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : null,
      inputFormatters: number ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))] : null,
      onChanged: changed == null ? null : (_) => changed(),
      decoration: salesFieldDecoration(label).copyWith(counterText: '', fillColor: enabled ? null : const Color(0xFFE5E9F2)),
    );

Widget _bottomBar(BuildContext context, double net, String label, bool busy, VoidCallback? onPressed) => Container(
      padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + MediaQuery.paddingOf(context).bottom),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), border: const Border(top: BorderSide(color: Colors.white))),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            const Text('Net Amount', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
            FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(_n(net), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
          ]),
        ),
        SizedBox(width: 200, child: SalesPrimaryButton(label: label, busy: busy, onPressed: onPressed)),
      ]),
    );

Widget _check(String label, bool value, ValueChanged<bool> set) => InkWell(
      onTap: () => set(!value),
      child: Row(children: [
        Checkbox(value: value, onChanged: (v) => set(v ?? false)),
        Flexible(child: Text(label, style: const TextStyle(fontSize: 15.5, color: AppColors.ink))),
      ]),
    );

/// An order line on the receive form: what arrives, what is lost of it, what came free with it
/// and the batches it came in.
class _Entry {
  _Entry({required this.line, required this.due, required this.before, required this.tracked, double received = 0, double loss = 0, double free = 0, this.batches = const [], this.note = '', this.autoBatch = false}) {
    if (received > 0) qty.text = _plain3(received);
    this.loss.text = loss > 0 ? _plain3(loss) : '0';
    if (free > 0) this.free.text = _plain3(free);
    showFree = free > 0;
  }
  final PoLine line;

  /// What can still come on this receipt, and what came on others.
  final double due, before;

  /// Kept by batch.
  final bool tracked;
  final String note;
  final qty = TextEditingController(), loss = TextEditingController(), free = TextEditingController();
  late bool showFree;
  List<BatchQty> batches;

  /// The one batch still has the code the app gave it, which follows the receive date.
  bool autoBatch;

  double get accepted => math.max(0, round3(_num(qty) - _num(loss)));
  double get rate => line.qty > 0 ? _r2(line.total / line.qty) : 0;
  double get net => _r2(accepted * rate);
  double get vat => line.vatPercent > 0 ? _r2(net * line.vatPercent / (100 + line.vatPercent)) : 0;

  /// A single batch holds all that is accepted.
  List<BatchQty> get held => batches.length == 1 ? [(code: batches.single.code, qty: accepted)] : batches;

  void dateBatch(DateTime date, int seq) {
    if (tracked && autoBatch) batches = [(code: GoodsReceiptApi.batchCode(line.code, date, seq), qty: 0)];
  }

  /// What is wrong with the line, or null. Lines with nothing received are left out.
  String? get problem {
    if (_num(qty) <= 0) return showFree && _num(free) > 0 ? 'Enter the receive quantity the free goods came with.' : null;
    if (_num(loss) > _num(qty)) return 'Loss is more than received.';
    if (accepted > due + 1e-9) return 'Only ${_n(due)} is due.';
    final inBatches = round3(held.fold(0.0, (s, b) => s + b.qty));
    if (batches.isNotEmpty && (inBatches - accepted).abs() > 1e-6) return 'The batches hold ${_n(inBatches)}, but ${_n(accepted)} is accepted.';
    return null;
  }

  ReceiveLine get input => ReceiveLine(orderLineId: line.id!, received: _num(qty), rejected: _num(loss), free: showFree ? _num(free) : 0, batches: accepted > 0 ? held : const [], remarks: note.isEmpty ? null : note);

  void dispose() {
    qty.dispose();
    loss.dispose();
    free.dispose();
  }
}

String _plain3(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

/// The first line that cannot be saved, or that nothing is received; null when all is well.
String? _entriesProblem(List<_Entry> entries, String nothing) {
  for (final e in entries) {
    if (e.problem case final p?) return '${e.line.name}: $p';
  }
  return entries.any((e) => _num(e.qty) > 0) ? null : nothing;
}

class _EntryCard extends StatelessWidget {
  const _EntryCard({required this.entry, required this.index, required this.date, required this.changed});
  final _Entry entry;
  final int index;
  final DateTime date;
  final VoidCallback changed;

  Future<void> _batches(BuildContext context) async {
    final e = entry;
    final picked = await showModalBottomSheet<List<BatchQty>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _BatchSheet(name: e.line.name, uom: e.line.uom, accepted: e.accepted, batches: e.held, suggest: (n) => GoodsReceiptApi.batchCode(e.line.code, date, index + n)),
    );
    if (picked == null) return;
    e.autoBatch = picked.length == 1 && e.autoBatch && e.batches.length == 1 && picked.single.code == e.batches.single.code;
    e.batches = picked;
    changed();
  }

  @override
  Widget build(BuildContext context) {
    final e = entry, l = e.line;
    final problem = e.problem;
    Widget cell(String label, TextEditingController c, {Key? key}) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
            const SizedBox(height: 4),
            TextField(
              key: key,
              controller: c,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [inventoryQtyInput],
              onChanged: (_) => changed(),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink),
              decoration: InputDecoration(
                hintText: '0',
                filled: true,
                fillColor: Colors.white.withValues(alpha: 0.9),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Color(0xFFDDE6F5))),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Color(0xFFDDE6F5))),
              ),
            ),
          ]),
        );
    Widget figure(String label, double v) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
            FittedBox(fit: BoxFit.scaleDown, child: Text(_n(v), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink))),
          ]),
        );
    final held = e.held;
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20), boxShadow: const [BoxShadow(color: Color(0x1A1E1B4B), blurRadius: 8, offset: Offset(0, 3))]),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), gradient: const LinearGradient(colors: [Colors.white, Color(0xFFDFE8FB)], begin: Alignment.topLeft, end: Alignment.bottomRight)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(l.name, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
          Text('${l.code} · ${l.uom}', style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
          const SizedBox(height: 6),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            cell('Receive Qty', e.qty, key: Key('qty-${l.code}')),
            const SizedBox(width: 8),
            cell('Loss Qty', e.loss, key: Key('loss-${l.code}')),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Rate', style: TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
                const SizedBox(height: 4),
                Container(
                  height: 48,
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(color: const Color(0xFFE2E7F1), borderRadius: BorderRadius.circular(16)),
                  child: FittedBox(fit: BoxFit.scaleDown, child: Text(_plain(l.rate), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.inkMuted))),
                ),
              ]),
            ),
          ]),
          const SizedBox(height: 8),
          Text('Item Total: ${_n(_r2(e.net - e.vat))} · VAT: ${_n(e.vat)} · Net: ${_n(e.net)}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(12)),
            child: Row(children: [figure('Ordered', l.qty), figure('Received', e.before), figure('Remaining', e.due)]),
          ),
          if (problem != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(problem, style: const TextStyle(fontSize: 13, color: AppColors.danger))),
          Wrap(spacing: 4, children: [
            if (e.tracked || held.isNotEmpty)
              TextButton.icon(
                key: Key('batch-${l.code}'),
                onPressed: () => _batches(context),
                icon: const Icon(Icons.inventory_2_rounded, size: 20),
                label: Text('Batch (${held.length} · ${_n(held.fold(0.0, (s, b) => s + b.qty))})'),
              ),
            if (!e.showFree)
              TextButton.icon(
                key: Key('free-${l.code}'),
                onPressed: () {
                  e.showFree = true;
                  changed();
                },
                icon: const Icon(Icons.card_giftcard_rounded, size: 20),
                label: const Text('Free Item'),
              ),
          ]),
          if (e.showFree)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                cell('Free Qty (${l.uom})', e.free, key: Key('free-qty-${l.code}')),
                const SizedBox(width: 8),
                const Expanded(child: Padding(padding: EdgeInsets.only(bottom: 8), child: Text('Goes into stock at no cost.', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)))),
                IconButton(
                  tooltip: 'Remove free item',
                  onPressed: () {
                    e.showFree = false;
                    e.free.clear();
                    changed();
                  },
                  icon: const Icon(Icons.close_rounded, color: AppColors.danger),
                ),
              ]),
            ),
        ]),
      ),
    );
  }
}

/// The batches one line came in: their codes, and how much each holds.
class _BatchSheet extends StatefulWidget {
  const _BatchSheet({required this.name, required this.uom, required this.accepted, required this.batches, required this.suggest});
  final String name, uom;
  final double accepted;
  final List<BatchQty> batches;

  /// A code for the nth batch.
  final String Function(int n) suggest;

  @override
  State<_BatchSheet> createState() => _BatchSheetState();
}

typedef _BatchRow = ({TextEditingController code, TextEditingController qty});

class _BatchSheetState extends State<_BatchSheet> {
  late final _rows = [for (final b in widget.batches) _row(b.code, b.qty)];
  final _gone = <_BatchRow>[];
  String? _problem;

  static _BatchRow _row(String code, double qty) => (code: TextEditingController(text: code), qty: TextEditingController(text: qty > 0 ? _plain3(qty) : ''));
  double get _total => round3(_rows.fold(0.0, (s, r) => s + _num(r.qty)));

  @override
  void dispose() {
    for (final r in [..._rows, ..._gone]) {
      r.code.dispose();
      r.qty.dispose();
    }
    super.dispose();
  }

  void _add() {
    final used = {for (final r in _rows) r.code.text.trim()};
    var n = 1;
    while (used.contains(widget.suggest(n))) {
      n++;
    }
    setState(() {
      _problem = null;
      _rows.add(_row(widget.suggest(n), math.max(0, round3(widget.accepted - _total))));
    });
  }

  void _done() {
    final out = [for (final r in _rows) (code: r.code.text.trim(), qty: _num(r.qty))];
    String? bad;
    if (out.any((b) => b.code.isEmpty)) {
      bad = 'Every batch needs a code.';
    } else if (out.map((b) => b.code).toSet().length != out.length) {
      bad = 'Two batches have the same code.';
    } else if (out.length > 1 && out.any((b) => !(b.qty > 0))) {
      bad = 'Every batch needs a quantity.';
    } else if (out.isNotEmpty && (_total - widget.accepted).abs() > 1e-6) {
      bad = 'The batches hold ${_n(_total)}, but ${_n(widget.accepted)} is accepted.';
    }
    if (bad != null) return setState(() => _problem = bad);
    Navigator.pop<List<BatchQty>>(context, out);
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(18, 16, 18, 18 + MediaQuery.viewInsetsOf(context).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Batches of ${widget.name}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
            Text('${_n(_total)} of ${_n(widget.accepted)} ${widget.uom} in batches', style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                child: Column(children: [
                  for (final (i, r) in _rows.indexed)
                    Padding(
                      key: ObjectKey(r.code),
                      padding: const EdgeInsets.only(top: 6, bottom: 8),
                      child: Row(children: [
                        Expanded(
                          flex: 3,
                          child: TextField(
                            key: Key('batch-code-$i'),
                            controller: r.code,
                            maxLength: 60,
                            // The line's remark lists batches as "A (10), B (5) | …".
                            inputFormatters: [FilteringTextInputFormatter.deny(RegExp(r'[|,()\n]'))],
                            decoration: salesFieldDecoration('Batch Code').copyWith(counterText: ''),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: TextField(
                            key: Key('batch-qty-$i'),
                            controller: r.qty,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            inputFormatters: [inventoryQtyInput],
                            onChanged: (_) => setState(() => _problem = null),
                            decoration: salesFieldDecoration('Qty'),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Remove batch',
                          onPressed: () => setState(() => _gone.add(_rows.removeAt(i))),
                          icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger),
                        ),
                      ]),
                    ),
                ]),
              ),
            ),
            TextButton.icon(key: const Key('batch-add'), onPressed: _rows.length >= 12 ? null : _add, icon: const Icon(Icons.add_rounded), label: const Text('Add batch')),
            if (_problem != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_problem!, style: const TextStyle(color: AppColors.danger))),
            SalesPrimaryButton(key: const Key('batch-done'), label: 'Done', onPressed: _done),
          ]),
        ),
      );
}

const _paymentTypes = ['Credit', 'Cash'];
const _moneyKeys = ['labour', 'deliveryCharge', 'other', 'vds'];
double _chargesOf(Map<String, TextEditingController> c) => _r2(_num(c['labour']!) + _num(c['deliveryCharge']!) + _num(c['other']!));
double _netOf(List<_Entry> entries, Map<String, TextEditingController> c) => _r2(entries.fold(0.0, (s, e) => s + e.net) + _chargesOf(c));

Widget _summaryCard(List<_Entry> entries, Map<String, TextEditingController> c, VoidCallback changed, {double advance = 0}) {
  final net = _netOf(entries, c), vds = _num(c['vds']!), charges = _chargesOf(c);
  final vat = _r2(entries.fold(0.0, (s, e) => s + e.vat)), goods = _r2(entries.fold(0.0, (s, e) => s + e.net));
  final free = round3(entries.fold(0.0, (s, e) => s + (e.showFree ? _num(e.free) : 0)));
  // As the ERP allocates it: credit left over once all dues are settled goes to the next one.
  final used = math.min(advance, net);
  Widget row(String label, String value, {bool bold = false}) => Row(children: [
        Expanded(child: Text(label, style: const TextStyle(fontSize: 15, color: AppColors.inkSoft))),
        Text(value, style: TextStyle(fontSize: bold ? 18 : 15, fontWeight: bold ? FontWeight.w700 : FontWeight.w600, color: AppColors.ink)),
      ]);
  Widget money(String key, String label) => KeyedSubtree(key: Key('money-$key'), child: _field(c[key]!, label, max: 14, number: true, changed: changed));
  return _card('Summary', [
    money('labour', 'Labour Charge'),
    money('deliveryCharge', 'Delivery Charge'),
    money('other', 'Other Charge'),
    money('vds', 'VDS Amount'),
    row('Total Quantity', _n(round3(entries.fold(0.0, (s, e) => s + e.accepted)))),
    if (free > 0) row('Free Quantity', _n(free)),
    row('Item Total', _n(_r2(goods - vat))),
    row('Total VAT', _n(vat)),
    if (charges > 0) row('Charges', _n(charges)),
    row('Net Amount', _n(net), bold: true),
    if (used > 0) row('Advance adjusted', '- ${_n(used)}'),
    if (vds > 0) row('VDS', '- ${_n(vds)}'),
    if (used > 0 || vds > 0) row('To pay the supplier', _n(math.max(0, _r2(net - used - vds))), bold: true),
    if (used > 0) Text('The supplier has an unused advance of ${_n(advance)}; it settles this receipt by itself.', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
    if (vds > 0) const Text('The VDS is written on the receipt; take it off when you pay the supplier.', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
  ]);
}

/// Receive Order: goods against an approved order. The warehouse they came into, the documents,
/// each line due with its loss, batches and free goods, and the charges. What is accepted enters
/// the stock at the order line's cost.
class ReceiveFormScreen extends StatefulWidget {
  const ReceiveFormScreen({super.key, required this.api, required this.scope, required this.order});
  final GoodsReceiptApi api;
  final SalesScope scope;
  final PurchaseOrderRow order;

  static Future<ReceiveResult?> open(BuildContext context, {required GoodsReceiptApi api, required SalesScope scope, required PurchaseOrderRow order}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReceiveFormScreen(api: api, scope: scope, order: order)));

  @override
  State<ReceiveFormScreen> createState() => _ReceiveFormScreenState();
}

class _ReceiveFormScreenState extends State<ReceiveFormScreen> {
  late DateTime _date = widget.api.today;
  late DateTime? _challanDate = widget.api.today;
  final _c = {for (final k in ['challan', 'shipment', 'gate', 'vat', 'invoice', 'remarks', ..._moneyKeys]) k: TextEditingController()};
  ReceiveFormInfo? _info;
  var _entries = <_Entry>[];
  late String? _warehouseId = widget.order.warehouseId;
  late var _payment = GoodsReceipt.paymentTypeOf(widget.order.paymentTerms);
  String? _error, _receiptId;
  var _busy = false, _dirty = false;

  @override
  void initState() {
    super.initState();
    // The order's document numbers (the ERP's poDocFields).
    final notes = widget.order.notes ?? '';
    String? pick(String label) => RegExp('$label: ([^|\\n(]+)').firstMatch(notes)?.group(1)?.trim();
    _c['shipment']!.text = pick('Shipment Doc') ?? '';
    _c['gate']!.text = pick('Delivery No') ?? '';
    _c['vat']!.text = pick('VAT Challan') ?? '';
    _c['invoice']!.text = pick('Sales Inv') ?? '';
    for (final c in _c.values) {
      c.addListener(() => _dirty = _dirty || c.text.isNotEmpty);
    }
    _load();
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    for (final e in _entries) {
      e.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final info = await widget.api.receiveInfo(widget.scope, widget.order);
      if (!mounted) return;
      setState(() {
        _info = info;
        if (!info.warehouses.any((w) => w.id == _warehouseId)) _warehouseId = null;
        _entries = [
          for (final l in widget.order.lines)
            if (l.outstanding > 0) _Entry(line: l, due: l.outstanding, before: l.received, received: l.outstanding, tracked: info.batchItems.contains(l.itemId), autoBatch: true),
        ];
        _dateBatches();
      });
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _dateBatches() {
    for (final (i, e) in _entries.indexed) {
      e.dateBatch(_date, i + 1);
    }
  }

  void _changed() => setState(() => _dirty = true);

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (_busy) return;
    if (_warehouseId == null) return _toast('Select the warehouse the goods are received into.');
    final bad = _entriesProblem(_entries, 'Enter a received quantity for at least one item.');
    if (bad != null) return _toast(bad);
    if (_num(_c['vds']!) > _netOf(_entries, _c)) return _toast('The VDS amount is more than the receipt.');
    setState(() => _busy = true);
    try {
      // Settled once: pressing Receive again after a lost answer does not book the goods twice.
      final id = _receiptId ??= await widget.api.newId();
      final g = await widget.api.receive(
        widget.scope,
        widget.order.id,
        ReceiveInput(
          id: id,
          warehouseId: _warehouseId,
          paymentType: _payment,
          date: _date,
          challanNumber: _c['challan']!.text,
          challanDate: _challanDate,
          shipmentDocument: _c['shipment']!.text,
          gatePass: _c['gate']!.text,
          vatChallan: _c['vat']!.text,
          supplierInvoice: _c['invoice']!.text,
          remarks: _c['remarks']!.text,
          labour: _num(_c['labour']!),
          delivery: _num(_c['deliveryCharge']!),
          other: _num(_c['other']!),
          vds: _num(_c['vds']!),
          lines: [for (final e in _entries) if (_num(e.qty) > 0) e.input],
        ),
      );
      if (mounted) Navigator.pop<ReceiveResult>(context, (number: g.number, status: g.status, order: widget.order.number));
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast(e.message);
      }
    }
  }

  Future<void> _pickDate(DateTime? v, String help, ValueChanged<DateTime> set, {DateTime? first, DateTime? last}) async {
    final p = await showDatePicker(context: context, initialDate: v ?? widget.api.today, firstDate: first ?? DateTime(2020), lastDate: last ?? DateTime(widget.api.today.year + 1), helpText: help);
    if (p == null || !mounted) return;
    set(p);
    _changed();
  }

  Future<void> _pickWarehouse() async {
    final info = _info!;
    final several = {for (final w in info.warehouses) w.office}.length > 1;
    final picked = await pickInventory<String>(context, 'Warehouse', [
      for (final w in info.warehouses) (value: w.id, title: w.name, subtitle: [if (several) w.office, if (w.id == widget.order.warehouseId) 'On the order'].join(' · '), search: w.office),
    ]);
    if (picked?.value == null || !mounted) return;
    _warehouseId = picked!.value;
    _changed();
  }

  Future<void> _pickPayment() async {
    final picked = await pickInventory<String>(context, 'Payment Type', [for (final t in _paymentTypes) (value: t, title: t, subtitle: null, search: '')]);
    if (picked?.value == null || !mounted) return;
    _payment = picked!.value!;
    _changed();
  }

  Future<bool> _leave() async {
    if (_busy) return false;
    if (!_dirty) return true;
    return await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Leave without receiving?'),
            content: const Text('What you entered is not saved.'),
            actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Stay')), TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Leave'))],
          ),
        ) ??
        false;
  }

  @override
  Widget build(BuildContext context) {
    final po = widget.order, info = _info;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final nav = Navigator.of(context);
        if (await _leave()) nav.pop();
      },
      child: Scaffold(
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.dark,
          child: SoftBackground(
            child: SafeArea(
              bottom: false,
              child: Column(children: [
                const QuotationHeader(title: 'Receive Order'),
                Expanded(
                  child: info == null
                      ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                      : AbsorbPointer(
                          absorbing: _busy,
                          child: ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
                            _card(po.number, [Text('${po.supplier}\n${po.office}', style: const TextStyle(fontSize: 14.5, height: 1.4, color: AppColors.inkSoft))]),
                            const SizedBox(height: 16),
                            _card('Receive Info', [
                              SalesTapField(
                                label: 'Receive Date',
                                value: orderDate(_date),
                                icon: Icons.calendar_month_rounded,
                                onTap: () => _pickDate(_date, 'Receive Date', (v) {
                                  _date = v;
                                  _dateBatches();
                                }, first: po.date, last: widget.api.today),
                              ),
                              SalesTapField(
                                key: const Key('receive-warehouse'),
                                label: 'Warehouse',
                                required: true,
                                value: info.warehouses.where((w) => w.id == _warehouseId).firstOrNull?.name,
                                placeholder: 'Select Warehouse',
                                icon: Icons.keyboard_arrow_down_rounded,
                                onTap: _pickWarehouse,
                              ),
                              SalesTapField(key: const Key('receive-payment'), label: 'Payment Type', value: _payment, icon: Icons.keyboard_arrow_down_rounded, onTap: _pickPayment),
                              _field(_c['challan']!, 'Challan No'),
                              _field(_c['vat']!, 'VAT Challan No'),
                              _field(_c['invoice']!, 'Supplier Invoice No'),
                              SalesTapField(
                                label: 'Challan Date',
                                value: _challanDate == null ? null : orderDate(_challanDate!),
                                placeholder: 'Select date',
                                icon: Icons.calendar_month_rounded,
                                onTap: () => _pickDate(_challanDate, 'Challan Date', (v) => _challanDate = v),
                              ),
                              _field(_c['gate']!, 'Delivery No'),
                              _field(_c['shipment']!, 'Shipment Document No'),
                              _field(_c['remarks']!, 'Remarks', max: 600),
                            ]),
                            const SizedBox(height: 16),
                            _card('Items (${_entries.length})', [for (final (i, e) in _entries.indexed) _EntryCard(entry: e, index: i, date: _date, changed: _changed)]),
                            const SizedBox(height: 16),
                            _summaryCard(_entries, _c, _changed, advance: info.advance),
                          ]),
                        ),
                ),
                _bottomBar(context, _netOf(_entries, _c), 'Receive', _busy, _busy || info == null ? null : _save),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _Line {
  _Line({this.itemId, required this.code, required this.name, required this.uom, required this.qty, required this.rate, this.vat = 0, this.note = '', this.type = 'Inventory Item'});
  final String? itemId;
  final String code, name, uom;
  double qty, rate, vat;
  String note;

  /// Inventory Item, Asset Item or Service Item (kept in the line's remarks as "Type: …" unless Inventory Item).
  final String type;
}

/// The Type picked per line on Direct Receive.
const lineTypes = ['Inventory Item', 'Asset Item', 'Service Item'];

/// The line's remarks: its type (when not an inventory item) with brand, specification and description.
String lineNote({required String type, String brand = '', String spec = '', String desc = ''}) => [
      if (type != 'Inventory Item') 'Type: $type',
      if (brand.trim().isNotEmpty) 'Brand: ${brand.trim()}',
      if (spec.trim().isNotEmpty) spec.trim(),
      if (desc.trim().isNotEmpty) desc.trim(),
    ].join(' | ');

/// Direct Receive (the ERP's DirectReceiveView): goods that came without an order. An order is
/// made for them, approved at once, and received in the same step.
class DirectReceiveScreen extends StatefulWidget {
  const DirectReceiveScreen({super.key, required this.api, required this.scope});
  final GoodsReceiptApi api;
  final SalesScope scope;

  static Future<ReceiveResult?> open(BuildContext context, {required GoodsReceiptApi api, required SalesScope scope}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => DirectReceiveScreen(api: api, scope: scope)));

  @override
  State<DirectReceiveScreen> createState() => _DirectReceiveScreenState();
}

class _DirectReceiveScreenState extends State<DirectReceiveScreen> {
  PoOptions? _o;
  List<({String id, String number, String customer, String officeId, List<({String? itemId, String code, String name, String uom, double qty, double rate, double vat})> lines})>? _salesOrders;
  String? _error;
  var _busy = false;

  var _fromReq = false, _fromSo = false, _includesVat = true, _amountDriven = false, _vatAmount = false, _bySupplier = false, _all = false;
  String? _requisitionId, _salesOrderId, _officeId, _warehouseId, _supplierId, _cat1, _cat2, _cat3;
  /// Type of the next line added: Inventory Item, Asset Item or Service Item.
  var _lineType = 'Inventory Item';
  late DateTime _date = widget.api.today;
  DateTime? _challanDate;
  Set<String>? _supplierItems;
  PoItem? _item;
  final _lines = <_Line>[];
  final _c = {
    for (final k in ['challan', 'remarks', 'payDays', 'ship', 'shipment', 'invoice', 'vatChallan', 'delivery', 'qty', 'rate', 'amount', 'vat', 'brand', 'spec', 'desc', 'labour', 'deliveryCharge', 'other'])
      k: TextEditingController(),
  };

  @override
  void initState() {
    super.initState();
    _c['payDays']!.text = '0';
    _c['qty']!.text = '1';
    _load();
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final o = await widget.api.orders.options(widget.scope);
      final maySupplier = await widget.api.orders.mayAddSupplier();
      if (!mounted) return;
      setState(() {
        _o = o;
        _maySupplier = maySupplier;
        _officeId = o.defaultOfficeId;
        _warehouseId = o.warehouseOf(_officeId);
      });
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<T?> _pickFrom<T>(String title, List<(T, String, String?)> options) => showModalBottomSheet<T>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        builder: (_) => PurchasePickSheet<T>(title: title, options: options),
      );

  double get _charges => _r2(_num(_c['labour']!) + _num(_c['deliveryCharge']!) + _num(_c['other']!));
  ({double qty, double vat, double net}) get _totals {
    var qty = 0.0, vat = 0.0, total = 0.0;
    for (final l in _lines) {
      final p = priceLine(l.qty, l.rate, 0, l.vat);
      qty += l.qty;
      vat += p.tax;
      total += p.total;
    }
    return (qty: _r2(qty), vat: _r2(vat), net: _r2(total + _charges));
  }

  // VAT % of the line being added; with "Amount Wise VAT" the VAT field is a taka amount.
  double get _vatPercent {
    final v = _num(_c['vat']!);
    if (!_vatAmount) return v;
    final qty = _num(_c['qty']!), rate = _num(_c['rate']!);
    final base = _includesVat ? qty * rate - v : qty * rate;
    return base > 0 ? _r2(v / base * 100) : 0;
  }

  ({double baseRate, double vatPercent, double vat, double total}) get _live =>
      vatLine(qty: _num(_c['qty']!), rate: _num(_c['rate']!), amount: _num(_c['amount']!), vatPercent: _vatPercent, includesVat: _includesVat, amountDriven: _amountDriven);

  Future<void> _pickRequisition() async {
    final o = _o!;
    final id = await _pickFrom<String>('Approved Requisition', [for (final r in o.requisitions) (r.id, r.number, '${r.lines.length} item(s)')]);
    if (id == null) return;
    final r = o.requisitions.firstWhere((r) => r.id == id);
    setState(() {
      _requisitionId = id;
      if (o.offices.any((x) => x.id == r.officeId)) {
        _officeId = r.officeId;
        _warehouseId = r.warehouseId ?? o.warehouseOf(r.officeId);
      }
      _lines
        ..clear()
        ..addAll([for (final l in r.lines) _Line(itemId: l.itemId, code: l.code, name: l.name, uom: l.uom, qty: l.qty, rate: l.rate, note: l.remarks ?? '')]);
    });
    _toast('Loaded ${r.lines.length} item(s) from ${r.number}.');
  }

  Future<void> _pickSalesOrder() async {
    try {
      _salesOrders ??= await widget.api.salesOrders(widget.scope);
    } on SalesException catch (e) {
      return _toast(e.message);
    }
    final orders = _salesOrders!;
    if (orders.isEmpty) return _toast('No sales order to load.');
    final id = await _pickFrom<String>('Sales Order', [for (final s in orders) (s.id, '${s.number} — ${s.customer}', '${s.lines.length} line(s)')]);
    if (id == null) return;
    final s = orders.firstWhere((s) => s.id == id);
    setState(() {
      _salesOrderId = id;
      if (_o!.offices.any((x) => x.id == s.officeId)) {
        _officeId = s.officeId;
        _warehouseId = _o!.warehouseOf(s.officeId);
      }
      _lines
        ..clear()
        ..addAll([
          for (final l in s.lines)
            () {
              final p = vatLine(qty: l.qty, rate: l.rate, amount: 0, vatPercent: l.vat, includesVat: _includesVat, amountDriven: false);
              return _Line(itemId: l.itemId, code: l.code, name: l.name, uom: l.uom, qty: l.qty, rate: p.baseRate, vat: p.vatPercent, note: 'SO ${s.number}');
            }(),
        ]);
    });
    _toast('Loaded ${s.lines.length} item(s) from Sales Order ${s.number}.');
  }

  Future<void> _pickSupplier() async {
    final o = _o!;
    final id = await _pickFrom<String>('Supplier', [for (final s in o.suppliers) (s.id, s.name, [s.code, ?s.phone].where((x) => x.isNotEmpty).join(' · '))]);
    if (id == null) return;
    setState(() {
      _supplierId = id;
      _supplierItems = null;
    });
    if (_bySupplier) await _loadSupplierItems();
  }

  Future<void> _loadSupplierItems() async {
    if (_supplierId == null) return;
    try {
      final ids = await widget.api.orders.supplierItems(_supplierId!);
      if (mounted) setState(() => _supplierItems = ids);
    } on SalesException catch (e) {
      _toast(e.message);
    }
  }

  var _maySupplier = false;

  Future<void> _addSupplier() async {
    final officeId = _officeId;
    if (officeId == null) return _toast('Select an office first.');
    final made = await showModalBottomSheet<({String id, String code, String name, String? phone, String? address})>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => PurchaseSupplierSheet(api: widget.api.orders, scope: widget.scope, officeId: officeId),
    );
    if (made == null || !mounted) return;
    final o = _o!;
    setState(() {
      _o = PoOptions(offices: o.offices, warehouses: o.warehouses, suppliers: [...o.suppliers, made], items: o.items, categories: o.categories, projects: o.projects, requisitions: o.requisitions, terms: o.terms);
      _supplierId = made.id;
    });
    _toast('Supplier "${made.name}" created and selected.');
  }

  List<PoItem> get _visibleItems {
    final o = _o!;
    final chosen = _cat3 ?? _cat2 ?? _cat1;
    Set<String>? allowed;
    if (chosen != null) {
      allowed = {chosen};
      for (var grew = true; grew;) {
        grew = false;
        for (final c in o.categories) {
          if (c.parentId != null && allowed.contains(c.parentId) && allowed.add(c.id)) grew = true;
        }
      }
    }
    final bySupplier = _bySupplier ? _supplierItems : null;
    return [for (final i in o.items) if ((allowed == null || (i.categoryId != null && allowed.contains(i.categoryId))) && (bySupplier == null || bySupplier.contains(i.id))) i];
  }

  Future<void> _pickItem() async {
    final items = _visibleItems;
    if (items.isEmpty) return _toast('No items match the current filter.');
    final id = await _pickFrom<String>('Item', [for (final i in items) (i.id, '${i.code} - ${i.name}', '${i.uom} · rate ${_n(i.cost)}')]);
    if (id == null) return;
    final i = items.firstWhere((i) => i.id == id);
    setState(() {
      _item = i;
      if (_num(_c['qty']!) <= 0) _c['qty']!.text = '1';
      _c['rate']!.text = _plain(i.cost);
      _c['vat']!.text = _vatAmount ? '' : _plain(i.vatPercent);
      _c['brand']!.text = i.brand ?? '';
      if (i.itemType == 'Service') _lineType = 'Service Item';
      final q = _num(_c['qty']!);
      _c['amount']!.text = _plain(_includesVat ? _r2(q * i.cost) : _r2(q * i.cost * (1 + i.vatPercent / 100)));
    });
  }

  void _addItem() {
    FocusScope.of(context).unfocus();
    if (_all) {
      final items = _visibleItems;
      if (items.isEmpty) return _toast('No items match the current category filter.');
      setState(() {
        for (final i in items) {
          final p = vatLine(qty: 1, rate: i.cost, amount: i.cost, vatPercent: i.vatPercent, includesVat: _includesVat, amountDriven: false);
          final type = i.itemType == 'Service' ? 'Service Item' : _lineType;
          _lines.add(_Line(itemId: i.id, code: i.code, name: i.name, uom: i.uom, qty: 1, rate: p.baseRate, vat: p.vatPercent, type: type, note: lineNote(type: type, brand: i.brand ?? '')));
        }
        _all = false;
      });
      return _toast('Added ${items.length} filtered item(s).');
    }
    final i = _item;
    if (i == null) return _toast('Select an item first.');
    final qty = _num(_c['qty']!);
    if (!(qty > 0)) return _toast('Enter Quantity greater than 0.');
    final p = _live;
    if (p.baseRate < 0) return _toast('Rate cannot be negative.');
    final desc = _c['desc']!.text.trim();
    setState(() {
      _lines.add(_Line(
        itemId: i.id,
        code: i.code,
        name: i.name,
        uom: i.uom,
        qty: qty,
        rate: p.baseRate,
        vat: p.vatPercent,
        type: _lineType,
        note: lineNote(type: _lineType, brand: _c['brand']!.text, spec: _c['spec']!.text, desc: desc),
      ));
      _item = null;
      _lineType = 'Inventory Item';
      _c['qty']!.text = '1';
      for (final k in ['rate', 'amount', 'vat', 'brand', 'spec', 'desc']) {
        _c[k]!.clear();
      }
    });
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (_busy) return;
    if (_officeId == null) return _toast('Office is required.');
    if (_warehouseId == null) return _toast('Warehouse is required.');
    if (_supplierId == null) return _toast('Select a supplier.');
    if (_lines.isEmpty) return _toast('Add at least one item to receive.');
    if (_fromReq && _requisitionId == null) return _toast('Select the approved requisition.');
    String t(String k) => _c[k]!.text.trim();
    setState(() => _busy = true);
    try {
      final g = await widget.api.directReceive(
        widget.scope,
        PoInput(
          officeId: _officeId!,
          warehouseId: _warehouseId!,
          supplierId: _supplierId!,
          requisitionId: _fromReq ? _requisitionId : null,
          date: _date,
          expected: _date,
          reference: t('challan').isNotEmpty ? t('challan') : t('shipment'),
          paymentDays: int.tryParse(t('payDays')),
          shippingAddress: t('ship'),
          shipping: _charges,
          notes: [t('remarks').isEmpty ? 'Direct receive without a purchase order' : t('remarks')],
          lines: [for (final l in _lines) PoLine(itemId: l.itemId, code: l.code, name: l.name, uom: l.uom, qty: l.qty, rate: l.rate, vatPercent: l.vat, remarks: l.note.isEmpty ? null : l.note)],
        ),
        ReceiveInput(
          date: _date,
          challanNumber: t('challan'),
          challanDate: _challanDate,
          shipmentDocument: t('shipment'),
          gatePass: t('delivery'),
          vatChallan: t('vatChallan'),
          supplierInvoice: t('invoice'),
          remarks: t('remarks'),
          labour: _num(_c['labour']!),
          delivery: _num(_c['deliveryCharge']!),
          other: _num(_c['other']!),
          lines: const [],
        ),
      );
      if (mounted) Navigator.pop<ReceiveResult>(context, (number: g.number, status: g.status, order: g.order));
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast(e.message);
      }
    }
  }

  Widget _drop<T>(String label, T? value, List<(T?, String)> items, ValueChanged<T?>? onChanged, {Key? key, String? hint}) => DropdownButtonFormField<T?>(
        key: key,
        initialValue: items.any((i) => i.$1 == value) ? value : null,
        isExpanded: true,
        decoration: salesFieldDecoration(label),
        hint: hint == null ? null : Text(hint),
        items: [for (final (v, t) in items) DropdownMenuItem<T?>(value: v, child: Text(t, overflow: TextOverflow.ellipsis))],
        onChanged: onChanged,
      );

  Widget _dateField(String label, DateTime? v, ValueChanged<DateTime> set, {DateTime? last}) => SalesTapField(
        label: label,
        value: v == null ? null : orderDate(v),
        placeholder: 'Select date',
        icon: Icons.calendar_month_rounded,
        onTap: () async {
          final p = await showDatePicker(context: context, initialDate: v ?? widget.api.today, firstDate: DateTime(widget.api.today.year - 1), lastDate: last ?? DateTime(widget.api.today.year + 1), helpText: label);
          if (p != null) setState(() => set(p));
        },
      );

  @override
  Widget build(BuildContext context) {
    final o = _o;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Direct Receive'),
              Expanded(
                child: o == null
                    ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                    : ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
                        _info(o),
                        const SizedBox(height: 16),
                        _addCard(o),
                        const SizedBox(height: 16),
                        _itemsCard(),
                        const SizedBox(height: 16),
                        _summary(),
                      ]),
              ),
              _bottomBar(context, _totals.net, 'Receive', _busy, o == null || _busy ? null : _save),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _info(PoOptions o) {
    final warehouses = [for (final w in o.warehouses) if (w.officeId == _officeId) w];
    return _card('Receive Info', [
      _check('Create From Requisition', _fromReq, (v) => setState(() {
            _fromReq = v;
            if (v) _fromSo = false;
            if (!v) _requisitionId = null;
          })),
      if (_fromReq)
        SalesTapField(
          label: 'Approved Requisition',
          value: o.requisitions.where((r) => r.id == _requisitionId).firstOrNull?.number,
          placeholder: o.requisitions.isEmpty ? 'No approved requisition' : 'Select Requisition',
          icon: Icons.keyboard_arrow_down_rounded,
          onTap: o.requisitions.isEmpty ? null : _pickRequisition,
        ),
      _check('Create From Sales Order', _fromSo, (v) => setState(() {
            _fromSo = v;
            if (v) _fromReq = false;
            if (!v) _salesOrderId = null;
          })),
      if (_fromSo)
        SalesTapField(label: 'Sales Order', value: _salesOrders?.where((s) => s.id == _salesOrderId).firstOrNull?.number, placeholder: 'Select Sales Order', icon: Icons.keyboard_arrow_down_rounded, onTap: _pickSalesOrder),
      _check('Price Including VAT', _includesVat, (v) => setState(() => _includesVat = v)),
      _check('Amount Driven', _amountDriven, (v) => setState(() => _amountDriven = v)),
      _dateField('Receive Date', _date, (v) => _date = v, last: widget.api.today),
      _drop<String>('Office', _officeId, [for (final x in o.offices) (x.id, x.name)], (v) => setState(() {
            _officeId = v;
            _warehouseId = o.warehouseOf(v);
          }), hint: 'Select Office'),
      _drop<String>('Warehouse', _warehouseId, [for (final w in warehouses) (w.id, w.name)], (v) => setState(() => _warehouseId = v), key: ValueKey('wh-$_officeId'), hint: warehouses.isEmpty ? 'No warehouse for this office' : 'Select Warehouse'),
      Center(child: TextButton.icon(onPressed: _maySupplier ? _addSupplier : null, icon: const Icon(Icons.add_rounded), label: const Text('Add New Supplier'))),
      SalesTapField(label: 'Supplier', value: o.suppliers.where((s) => s.id == _supplierId).firstOrNull?.name, placeholder: 'Select Supplier', icon: Icons.keyboard_arrow_down_rounded, onTap: _pickSupplier, required: true),
      _field(_c['challan']!, 'Challan No'),
      _field(_c['remarks']!, 'Remarks', max: 500),
      _field(_c['payDays']!, 'Payment Days after Receive', max: 4, number: true),
      _field(_c['ship']!, 'Shipping Address'),
      _field(_c['shipment']!, 'Shipment Document Number'),
      _field(_c['invoice']!, 'Sales Invoice Number'),
      _field(_c['vatChallan']!, 'VAT Challan Number'),
      _dateField('Challan Date', _challanDate, (v) => _challanDate = v),
      _field(_c['delivery']!, 'Delivery Number'),
    ]);
  }

  Widget _addCard(PoOptions o) {
    List<(String?, String)> cats(int level, String? parent) => [(null, 'All'), for (final c in o.categories) if (c.level == level && (level == 1 || c.parentId == parent)) (c.id, c.name)];
    final i = _item;
    final live = _live;
    void refresh() => setState(() {});
    return _card('Add Item', [
      _drop<String>('Category', _cat1, cats(1, null), (v) => setState(() {
            _cat1 = v;
            _cat2 = null;
            _cat3 = null;
          })),
      _drop<String>('Sub Category', _cat2, cats(2, _cat1), _cat1 == null ? null : (v) => setState(() {
            _cat2 = v;
            _cat3 = null;
          }), key: ValueKey('c2-$_cat1')),
      _drop<String>('Minor Category', _cat3, cats(3, _cat2), _cat2 == null ? null : (v) => setState(() => _cat3 = v), key: ValueKey('c3-$_cat2')),
      _check('Item Filter By Supplier', _bySupplier, (v) {
        if (v && _supplierId == null) return _toast('Select a supplier first.');
        setState(() => _bySupplier = v);
        if (v && _supplierItems == null) _loadSupplierItems();
      }),
      _drop<String>('Type', _lineType, [for (final t in lineTypes) (t, t)], (v) => setState(() => _lineType = v ?? 'Inventory Item'), key: ValueKey('type-$_lineType')),
      SalesTapField(label: 'Item', value: i == null ? null : '${i.code} - ${i.name}', placeholder: 'Select / Search Item', icon: Icons.keyboard_arrow_down_rounded, onTap: _pickItem),
      _field(_c['qty']!, 'Quantity', max: 12, number: true, changed: refresh),
      _field(_c['rate']!, 'Rate', max: 14, number: true, changed: refresh, enabled: !_amountDriven),
      _field(_c['amount']!, 'Total Amount', max: 14, number: true, changed: refresh, enabled: _amountDriven),
      _field(_c['vat']!, _vatAmount ? 'VAT Amount' : 'VAT %', max: 12, number: true, changed: refresh),
      _check('Amount Wise VAT', _vatAmount, (v) => setState(() {
            _vatAmount = v;
            _c['vat']!.clear();
          })),
      if (i != null) Text('Base rate ${_n(live.baseRate)} · VAT ${_n(live.vat)} · Line total ${_n(live.total)}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
      _field(_c['brand']!, 'Brand', max: 60),
      _field(_c['spec']!, 'Specification', max: 200),
      TextField(
        key: const Key('line-desc'),
        controller: _c['desc'],
        maxLength: 200,
        minLines: 2,
        maxLines: 4,
        decoration: salesFieldDecoration('Desc').copyWith(counterText: '', hintText: 'Write the description', alignLabelWithHint: true),
      ),
      _check('All', _all, (v) => setState(() => _all = v)),
      Material(
        color: Colors.white.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: _addItem,
          child: const SizedBox(height: 56, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(Icons.add_rounded, color: AppColors.ink), SizedBox(width: 10), Text('Add Item', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w500, color: AppColors.ink))])),
        ),
      ),
    ]);
  }

  Widget _itemsCard() => _card('Items (${_lines.length})', [
        if (_lines.isEmpty)
          const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No items yet', text: 'Pick an item above and add it to build the receive.')
        else
          for (final (i, l) in _lines.indexed)
            Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(16)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                    Text('${l.code} · ${_n(l.qty)} ${l.uom} × ${_n(l.rate)}${l.vat > 0 ? ' · VAT ${_plain(l.vat)}%' : ''}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                    Container(
                      margin: const EdgeInsets.only(top: 4),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(10)),
                      child: Text(l.type, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.accentStrong)),
                    ),
                    if (l.note.replaceFirst(RegExp(r'^Type: [^|]*(\| )?'), '').isNotEmpty)
                      Text(l.note.replaceFirst(RegExp(r'^Type: [^|]*(\| )?'), ''), style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                    const SizedBox(height: 6),
                    Row(children: [
                      PurchaseStep(icon: Icons.remove_rounded, onTap: l.qty > 1 ? () => setState(() => l.qty -= 1) : null),
                      Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Text(_n(l.qty), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
                      PurchaseStep(icon: Icons.add_rounded, onTap: () => setState(() => l.qty += 1)),
                      const SizedBox(width: 8),
                      Flexible(
                        child: TextButton(
                          onPressed: () => _editRate(l),
                          style: TextButton.styleFrom(minimumSize: const Size(0, 36), padding: const EdgeInsets.symmetric(horizontal: 6)),
                          child: Text(l.rate == 0 ? 'Set rate' : 'Rate ${_n(l.rate)}', overflow: TextOverflow.ellipsis),
                        ),
                      ),
                    ]),
                  ]),
                ),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(_n(priceLine(l.qty, l.rate, 0, l.vat).total), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                  IconButton(tooltip: 'Remove', onPressed: () => setState(() => _lines.removeAt(i)), icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger)),
                ]),
              ]),
            ),
      ]);

  Future<void> _editRate(_Line l) async {
    final c = TextEditingController(text: l.rate == 0 ? '' : _plain(l.rate));
    final v = await showDialog<double>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(l.name),
        content: TextField(controller: c, autofocus: true, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: salesFieldDecoration('Rate (without VAT)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, double.tryParse(c.text.trim()) ?? -1), child: const Text('Set')),
        ],
      ),
    );
    c.dispose();
    if (v != null && v >= 0 && mounted) setState(() => l.rate = _r2(v));
  }

  Widget _summary() {
    final t = _totals;
    Widget row(String label, String value, {bool bold = false}) => Row(children: [
          Expanded(child: Text(label, style: TextStyle(fontSize: 15, color: bold ? AppColors.ink : AppColors.inkSoft, fontWeight: bold ? FontWeight.w700 : FontWeight.w400))),
          Text(value, style: TextStyle(fontSize: bold ? 17 : 15, fontWeight: bold ? FontWeight.w700 : FontWeight.w600, color: AppColors.ink)),
        ]);
    void refresh() => setState(() {});
    return _card('Summary', [
      _field(_c['labour']!, 'Labour Charge', max: 14, number: true, changed: refresh),
      _field(_c['deliveryCharge']!, 'Delivery Charge', max: 14, number: true, changed: refresh),
      _field(_c['other']!, 'Other Charges', max: 14, number: true, changed: refresh),
      row('Total Quantity', _n(t.qty)),
      row('Total VAT', _n(t.vat)),
      row('Net Amount', _n(t.net), bold: true),
    ]);
  }
}

/// Edit Receipt: the receipt's date, documents and the quantities on each order line. The old
/// quantities come out and the new ones go in; the receipt keeps its number.
class EditReceiptScreen extends StatefulWidget {
  const EditReceiptScreen({super.key, required this.api, required this.scope, required this.receipt});
  final GoodsReceiptApi api;
  final SalesScope scope;
  final GoodsReceipt receipt;

  static Future<bool?> open(BuildContext context, {required GoodsReceiptApi api, required SalesScope scope, required GoodsReceipt receipt}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => EditReceiptScreen(api: api, scope: scope, receipt: receipt)));

  @override
  State<EditReceiptScreen> createState() => _EditReceiptScreenState();
}

class _EditReceiptScreenState extends State<EditReceiptScreen> {
  List<_Entry>? _lines;
  String? _error;
  var _busy = false;
  late DateTime _date = widget.receipt.date;
  late final DateTime? _challanDate = widget.receipt.challanDate;
  final _c = {for (final k in ['challan', 'gate', 'vat', 'invoice', 'remarks', ..._moneyKeys]) k: TextEditingController()};
  late var _payment = widget.receipt.paymentType;

  @override
  void initState() {
    super.initState();
    final g = widget.receipt;
    String money(double v) => v > 0 ? _plain(v) : '';
    _c['challan']!.text = g.challanNumber ?? '';
    _c['gate']!.text = g.gatePass ?? '';
    _c['vat']!.text = g.vatChallan ?? '';
    _c['invoice']!.text = g.supplierInvoice ?? '';
    _c['remarks']!.text = g.note;
    _c['labour']!.text = money(g.charges.labour);
    _c['deliveryCharge']!.text = money(g.charges.delivery);
    _c['other']!.text = money(g.charges.other);
    _c['vds']!.text = money(g.vds);
    _load();
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    for (final e in _lines ?? const <_Entry>[]) {
      e.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final d = await widget.api.editData(widget.scope, widget.receipt);
      final info = await widget.api.receiveInfo(widget.scope, d.order);
      if (!mounted) return;
      setState(() {
        _lines = [
          for (final l in d.lines)
            if (l.due > 0 || l.received > 0)
              // A line this receipt did not have gets a batch code; what it had stays as it was.
              _Entry(
                line: l.line,
                due: l.due,
                before: math.max(0, round3(l.line.qty - l.due)),
                received: l.received,
                loss: l.rejected,
                free: l.free,
                batches: l.batches,
                note: l.note,
                tracked: info.batchItems.contains(l.line.itemId),
                autoBatch: l.received == 0,
              ),
        ];
        _dateBatches();
      });
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _dateBatches() {
    for (final (i, e) in _lines!.indexed) {
      e.dateBatch(_date, i + 1);
    }
  }

  double get _net => _lines == null ? 0 : _netOf(_lines!, _c);

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    final bad = _entriesProblem(_lines!, 'Enter a received quantity for at least one item. To cancel the receipt, use Reverse.');
    if (bad != null) return _toast(bad);
    if (_num(_c['vds']!) > _net) return _toast('The VDS amount is more than the receipt.');
    setState(() => _busy = true);
    try {
      await widget.api.edit(widget.scope, widget.receipt.id, ReceiveInput(
        paymentType: _payment,
        vds: _num(_c['vds']!),
        date: _date,
        challanNumber: _c['challan']!.text,
        challanDate: _challanDate,
        shipmentDocument: widget.receipt.shipmentDocument ?? '',
        gatePass: _c['gate']!.text,
        vatChallan: _c['vat']!.text,
        supplierInvoice: _c['invoice']!.text,
        remarks: _c['remarks']!.text,
        labour: _num(_c['labour']!),
        delivery: _num(_c['deliveryCharge']!),
        other: _num(_c['other']!),
        lines: [for (final e in _lines!) if (_num(e.qty) > 0) e.input],
      ));
      if (mounted) Navigator.pop(context, true);
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast(e.message);
      }
    }
  }

  Future<void> _pickDate(DateTime? v, String help, ValueChanged<DateTime> set, {DateTime? first, DateTime? last}) async {
    final p = await showDatePicker(context: context, initialDate: v ?? widget.api.today, firstDate: first ?? DateTime(2020), lastDate: last ?? DateTime(widget.api.today.year + 1), helpText: help);
    if (p != null) setState(() => set(p));
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.receipt;
    final lines = _lines;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Edit Receive'),
              Expanded(
                child: lines == null
                    ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                    : ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
                        _card('Purchase Receive', [
                          Text(
                            '${g.number}\n${g.direct ? 'Direct Receive (${g.orderNumber})' : g.orderNumber}\n${g.supplier}\n${[g.office, ?g.warehouse].join(' · ')}',
                            style: const TextStyle(fontSize: 14.5, height: 1.4, color: AppColors.inkSoft),
                          ),
                        ]),
                        const SizedBox(height: 16),
                        _card('Receive Info', [
                          SalesTapField(label: 'Receive Date', value: orderDate(_date), icon: Icons.calendar_month_rounded, onTap: () => _pickDate(_date, 'Receive Date', (v) {
                                _date = v;
                                _dateBatches();
                              }, first: g.orderDate, last: widget.api.today)),
                          SalesTapField(
                            label: 'Payment Type',
                            value: _payment,
                            icon: Icons.keyboard_arrow_down_rounded,
                            onTap: () async {
                              final p = await pickInventory<String>(context, 'Payment Type', [for (final t in _paymentTypes) (value: t, title: t, subtitle: null, search: '')]);
                              if (p?.value != null && mounted) setState(() => _payment = p!.value!);
                            },
                          ),
                          _field(_c['challan']!, 'Challan No'),
                          _field(_c['vat']!, 'VAT Challan No'),
                          _field(_c['invoice']!, 'Supplier Invoice No'),
                          _field(_c['gate']!, 'Delivery No'),
                          _field(_c['remarks']!, 'Remarks', max: 600),
                        ]),
                        const SizedBox(height: 16),
                        _card('Items (${lines.length})', [
                          if (lines.isEmpty) const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No items', text: 'Nothing is left to receive on this order.'),
                          for (final (i, e) in lines.indexed) _EntryCard(entry: e, index: i, date: _date, changed: () => setState(() {})),
                        ]),
                        const SizedBox(height: 16),
                        _summaryCard(lines, _c, () => setState(() {})),
                        const Padding(
                          padding: EdgeInsets.fromLTRB(8, 10, 8, 0),
                          child: Text('Stock, the order, the supplier balance and the journal voucher follow the new quantities.', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                        ),
                      ]),
              ),
              _bottomBar(context, _net, 'Update', _busy, lines == null || _busy ? null : _save),
            ]),
          ),
        ),
      ),
    );
  }
}
