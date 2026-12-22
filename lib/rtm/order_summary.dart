import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../core/money.dart';
import '../core/theme.dart';
import 'create_order_screen.dart' show ItemImages;
import 'rtm_style.dart';
import 'order_api.dart';
import '../widgets/animated_logo.dart';

/// Shares a file (the order PDF).
typedef FileSharer = Future<void> Function(Uint8List bytes, String name, String mime);

Future<void> shareFile(Uint8List bytes, String name, String mime) async {
  await SharePlus.instance.share(
    ShareParams(
      files: [XFile.fromData(bytes, name: name, mimeType: mime)],
      fileNameOverrides: [name],
    ),
  );
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "Dec 13, 2026 | 5:22 PM" in Dhaka time (UTC+6).
String orderStamp(DateTime at) {
  final d = at.toUtc().add(const Duration(hours: 6));
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '${_months[d.month - 1]} ${d.day}, ${d.year} | $h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
}

String _qty(double n) => n == n.roundToDouble() ? n.toStringAsFixed(0) : n.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '');

/// "1 items and 1 quantities".
String itemsAndQuantities(int items, double quantity) => '$items items and ${_qty(quantity)} quantities';

/// The status as the sheet shows it.
(String, Color) orderStatusOf(OrderDetail o) => switch (o.status) {
  'PENDING' => ('Ordered', AppColors.accent),
  'APPROVED' => ('Approved', AppColors.teal),
  'COMPLETED' || 'DELIVERED' => ('Delivered', AppColors.success),
  'CANCELLED' => ('Cancelled', AppColors.danger),
  final s => (s[0] + s.substring(1).toLowerCase(), AppColors.inkMuted),
};

/// The order as text, for Share.
String orderText(OrderDetail o) => [
  'Retail Order ${o.number}',
  orderStamp(o.createdAt),
  '${o.outlet.name} (${o.outlet.code})',
  if (o.outlet.area != null) o.outlet.area!,
  '',
  for (final (i, l) in o.bought.indexed) '${i + 1}. ${l.name}: ${_qty(l.qty)} ${l.uom} × ${l.rate.toStringAsFixed(2)} = ${l.amount.toStringAsFixed(2)}',
  for (final l in o.free) 'Free: ${l.name} ${_qty(l.qty)} ${l.uom}',
  '',
  'Item Total: ${taka(o.subtotal)}',
  if (o.itemDiscount > 0) 'Item Discount: −${taka(o.itemDiscount)}',
  if (o.invoiceDiscount > 0) 'Invoice Discount: −${taka(o.invoiceDiscount)}',
  'Net Payable: ${taka(o.total)}',
  if (o.collected > 0) 'Collection: ${taka(o.collected)}',
].join('\n');

/// The order as a PDF (cash memo layout). Amounts are in Tk: the built-in font has no ৳.
Future<Uint8List> orderPdf(OrderDetail o) async {
  final doc = pw.Document(title: o.number, author: 'Bridge One');
  String tk(double v) => taka(v).replaceFirst('৳', 'Tk');
  pw.Widget row(String label, String value, {bool bold = false}) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 2),
    child: pw.Row(
      children: [
        pw.Expanded(
          child: pw.Text(label, style: pw.TextStyle(fontWeight: bold ? pw.FontWeight.bold : null)),
        ),
        pw.Text(value, style: pw.TextStyle(fontWeight: bold ? pw.FontWeight.bold : null)),
      ],
    ),
  );
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text('Retail Order', style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 4),
          pw.Text('Invoice Code: ${o.number}'),
          pw.Text(orderStamp(o.createdAt).replaceFirst(' | ', ', ')),
          pw.SizedBox(height: 12),
          pw.Text('${o.outlet.name} (${o.outlet.code})', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
          if (o.outlet.area != null) pw.Text(o.outlet.area!),
          pw.Text('Distributor: ${o.outlet.distributor}'),
          if (o.sr != null) pw.Text('SR: ${o.sr}'),
          pw.SizedBox(height: 14),
          pw.TableHelper.fromTextArray(
            headers: ['#', 'Item', 'Qty', 'Rate', 'Discount', 'Amount'],
            data: [
              for (final (i, l) in o.lines.indexed) ['${i + 1}', l.isFree ? '${l.name} (free)' : l.name, '${_qty(l.qty)} ${l.uom}', l.rate.toStringAsFixed(2), l.discount.toStringAsFixed(2), l.amount.toStringAsFixed(2)],
            ],
            headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
            cellAlignments: {0: pw.Alignment.centerLeft, 1: pw.Alignment.centerLeft, 2: pw.Alignment.centerRight, 3: pw.Alignment.centerRight, 4: pw.Alignment.centerRight, 5: pw.Alignment.centerRight},
          ),
          pw.SizedBox(height: 14),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.SizedBox(
              width: 240,
              child: pw.Column(
                children: [row('Item Total', tk(o.subtotal)), row('Item Discount (-)', tk(o.itemDiscount)), row('Invoice Discount (-)', tk(o.invoiceDiscount)), row('Collection', tk(o.collected)), row('Ledger Balance', tk(o.ledger)), pw.Divider(), row('Net Payable', tk(o.total), bold: true)],
              ),
            ),
          ),
          if (o.remarks != null) ...[pw.SizedBox(height: 12), pw.Text('Remarks: ${o.remarks}')],
        ],
      ),
    ),
  );
  return doc.save();
}

/// A picture tile of an item with its quantity (Order Review).
class ItemQtyTile extends StatelessWidget {
  const ItemQtyTile({super.key, required this.name, required this.imageUrl, required this.qty, required this.uom, this.free = false});
  final String name;
  final String? imageUrl;
  final double qty;
  final String uom;
  final bool free;

  @override
  Widget build(BuildContext context) {
    final url = ItemImages.url(imageUrl);
    final placeholder = Container(
      color: AppColors.accentSoft,
      alignment: Alignment.center,
      child: Text(
        name.isEmpty ? '?' : name[0].toUpperCase(),
        style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: AppColors.accent),
      ),
    );
    return Tooltip(
      message: name,
      child: Container(
        width: 98,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: free ? AppColors.success.withValues(alpha: 0.5) : rtmLine),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 64,
                    height: 64,
                    child: url == null ? placeholder : Image.network(url, fit: BoxFit.cover, errorBuilder: (_, _, _) => placeholder),
                  ),
                ),
                if (free)
                  Positioned(
                    right: 0,
                    top: 0,
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: const BoxDecoration(color: AppColors.success, shape: BoxShape.circle),
                      child: const Icon(Icons.card_giftcard_rounded, size: 12, color: Colors.white),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${_qty(qty)} ${uom.toLowerCase()}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: free ? AppColors.success : AppColors.ink),
            ),
          ],
        ),
      ),
    );
  }
}

/// The outlet with its area, and how many items and quantities.
class OrderOutletCard extends StatelessWidget {
  const OrderOutletCard({super.key, required this.name, required this.area, required this.items, required this.quantity, this.status});
  final String name;
  final String? area;
  final int items;
  final double quantity;
  final (String, Color)? status;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: orderCardDecoration(),
    child: Column(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                gradient: const LinearGradient(colors: [Color(0xFFF472B6), Color(0xFFDB2777)]),
              ),
              child: const Icon(Icons.storefront_rounded, color: Colors.white),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink),
                  ),
                  if (area != null) Text(area!, style: const TextStyle(fontSize: 14, color: AppColors.inkMuted)),
                ],
              ),
            ),
          ],
        ),
        const Divider(height: 22, color: AppColors.line),
        Row(
          children: [
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(14)),
              child: const Icon(Icons.event_note_rounded, color: AppColors.accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(itemsAndQuantities(items, quantity), style: const TextStyle(fontSize: 16, color: AppColors.inkSoft)),
            ),
            if (status != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(color: status!.$2.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
                child: Text(
                  status!.$1,
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: status!.$2),
                ),
              ),
          ],
        ),
      ],
    ),
  );
}

BoxDecoration orderCardDecoration() => BoxDecoration(
  color: Colors.white,
  borderRadius: BorderRadius.circular(20),
  border: Border.all(color: rtmLine),
  boxShadow: const [BoxShadow(color: Color(0x0F0F172A), blurRadius: 10, offset: Offset(0, 4))],
);

/// ORDER TRANSACTION: Item Total, discounts, Collection, Ledger Balance, VAT and Net Payable.
class OrderTransaction extends StatelessWidget {
  const OrderTransaction({super.key, required this.itemTotal, required this.itemDiscount, required this.invoiceDiscount, required this.collection, required this.ledger, required this.netPayable, this.netLabel = 'Net Payable', this.onEditCollection});
  final double itemTotal;
  final double itemDiscount;
  final double invoiceDiscount;
  final double collection;
  final double ledger;
  final double netPayable;
  final String netLabel;

  /// Shows Edit beside Collection.
  final VoidCallback? onEditCollection;

  @override
  Widget build(BuildContext context) {
    Widget row(String label, double value, {Widget? action}) => Container(
      constraints: const BoxConstraints(minHeight: 54),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: const TextStyle(fontSize: 15.5, color: AppColors.inkSoft)),
          ),
          Text(
            taka(value),
            style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink),
          ),
          if (action != null) ...[const SizedBox(width: 10), action],
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Text(
            'ORDER TRANSACTION',
            style: TextStyle(fontSize: 13.5, letterSpacing: 1, fontWeight: FontWeight.w600, color: AppColors.inkMuted),
          ),
        ),
        ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: DecoratedBox(
            decoration: orderCardDecoration(),
            child: Column(
              children: [
                row('Item Total', itemTotal),
                row('Item Discount (-)', itemDiscount),
                row('Invoice Discount (-)', invoiceDiscount),
                row(
                  'Collection',
                  collection,
                  action: onEditCollection == null
                      ? null
                      : FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(visualDensity: VisualDensity.compact, shape: const StadiumBorder()),
                          onPressed: onEditCollection,
                          icon: const Icon(Icons.edit_rounded, size: 16),
                          label: const Text('Edit'),
                        ),
                ),
                row('Ledger Balance', ledger),
                row('Total VAT', 0),
                Container(
                  color: AppColors.accentSoft,
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          netLabel,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink),
                        ),
                      ),
                      Text(
                        taka(netPayable),
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: AppColors.accent),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// "For order complete, please — Tap & hold": fills while held and confirms when full.
class HoldToConfirm extends StatefulWidget {
  const HoldToConfirm({super.key, required this.onConfirmed, this.title = 'For order complete, please', this.label = 'Tap & hold', this.busy = false, this.hold = const Duration(milliseconds: 1200)});
  final VoidCallback? onConfirmed;
  final String title;
  final String label;
  final bool busy;
  final Duration hold;

  @override
  State<HoldToConfirm> createState() => _HoldToConfirmState();
}

class _HoldToConfirmState extends State<HoldToConfirm> with SingleTickerProviderStateMixin {
  late final _fill = AnimationController(vsync: this, duration: widget.hold)..addStatusListener(_done);

  void _done(AnimationStatus s) {
    if (s == AnimationStatus.completed) {
      _holding = false;
      _fill.value = 0;
      widget.onConfirmed?.call();
    }
  }

  @override
  void dispose() {
    _fill.dispose();
    super.dispose();
  }

  bool get _enabled => widget.onConfirmed != null && !widget.busy;

  /// A finger is on the button (released before full: not confirmed).
  bool _holding = false;

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.opaque,
    onPointerDown: (_) {
      if (!_enabled) return;
      _holding = true;
      _fill.forward();
    },
    onPointerUp: (_) {
      if (!_holding) return;
      _holding = false;
      _fill.reverse();
      {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(duration: Duration(seconds: 2), content: Text('Keep holding the button until it fills.')));
      }
    },
    onPointerCancel: (_) {
      _holding = false;
      if (_fill.value > 0) _fill.reverse();
    },
    child: AnimatedBuilder(
      animation: _fill,
      builder: (context, _) => Container(
        constraints: const BoxConstraints(minHeight: 74),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: LinearGradient(colors: _enabled ? const [Color(0xFF3B4FD8), Color(0xFF6D3FE0)] : const [Color(0xFF94A3B8), Color(0xFF94A3B8)]),
          boxShadow: const [BoxShadow(color: Color(0x334338CA), blurRadius: 12, offset: Offset(0, 5))],
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: _fill.value,
                  heightFactor: 1,
                  child: Container(color: Colors.white.withValues(alpha: 0.22)),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
              child: Row(
                children: [
                  widget.busy ? const SizedBox(width: 30, height: 30, child: LogoLoader(color: Colors.white)) : const Icon(Icons.touch_app_rounded, size: 36, color: Colors.white),
                  const SizedBox(width: 18),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.busy ? 'Placing the order…' : widget.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 15, color: Colors.white.withValues(alpha: 0.9)),
                        ),
                        if (!widget.busy)
                          Text(
                            widget.label,
                            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: Colors.white),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Retail Order Summary: after Place Order ("successful"), or from the sheet's Order Summary.
class OrderSummarySheet extends StatelessWidget {
  const OrderSummarySheet({super.key, required this.order, this.success = false, this.changed = false, this.onDone, this.onPdf, this.onShare});
  final OrderDetail order;
  final bool success;

  /// The order was changed (Edit Order), not created.
  final bool changed;

  /// Back to home.
  final VoidCallback? onDone;
  final VoidCallback? onPdf;
  final VoidCallback? onShare;

  @override
  Widget build(BuildContext context) {
    final o = order;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.92),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 8, 0),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Retail Order Summary',
                    style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: AppColors.ink),
                  ),
                ),
                IconButton(tooltip: 'Close', onPressed: onDone ?? () => Navigator.of(context).pop(), icon: const Icon(Icons.close_rounded)),
              ],
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (success) ...[
                            Text(
                              'Your Retail Order has been',
                              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: AppColors.ink),
                            ),
                            Text(
                              changed ? 'updated' : 'successful',
                              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.success),
                            ),
                            const SizedBox(height: 8),
                          ],
                          Text(
                            orderStamp(o.createdAt),
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink),
                          ),
                          const SizedBox(height: 4),
                          Text('Invoice Code : ${o.number}', style: const TextStyle(fontSize: 14, color: AppColors.inkMuted)),
                        ],
                      ),
                    ),
                    if (success)
                      Container(
                        width: 54,
                        height: 54,
                        decoration: const BoxDecoration(color: AppColors.success, shape: BoxShape.circle),
                        child: const Icon(Icons.check_rounded, color: Colors.white, size: 34),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                OrderOutletCard(name: o.outlet.name, area: o.outlet.area, items: o.bought.length, quantity: o.quantity, status: orderStatusOf(o)),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: orderCardDecoration(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final l in o.lines)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Row(
                            children: [
                              if (l.isFree)
                                const Padding(
                                  padding: EdgeInsets.only(right: 6),
                                  child: Icon(Icons.card_giftcard_rounded, size: 18, color: AppColors.success),
                                ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      l.name,
                                      style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.ink),
                                    ),
                                    Text(l.isFree ? '${_qty(l.qty)} ${l.uom} free' : '${_qty(l.qty)} ${l.uom} × ${l.rate.toStringAsFixed(2)}${l.discount > 0 ? ' · −${l.discount.toStringAsFixed(2)}' : ''}', style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                                  ],
                                ),
                              ),
                              Text(
                                l.isFree ? 'Free' : taka(l.amount),
                                style: TextStyle(fontWeight: FontWeight.w600, color: l.isFree ? AppColors.success : AppColors.ink),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                OrderTransaction(itemTotal: o.subtotal, itemDiscount: o.itemDiscount, invoiceDiscount: o.invoiceDiscount, collection: o.collected, ledger: o.ledger, netPayable: o.total, netLabel: 'Net Payable Amount'),
                if (o.remarks != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text('Remarks: ${o.remarks}', style: const TextStyle(color: AppColors.inkSoft)),
                  ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(20, 8, 20, 12 + MediaQuery.paddingOf(context).bottom),
            child: Row(
              children: [
                if (onDone != null)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      gradient: const LinearGradient(colors: [Color(0xFF3B4FD8), Color(0xFF6D3FE0)]),
                    ),
                    child: TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16)),
                      onPressed: onDone,
                      icon: const Icon(Icons.arrow_forward_rounded),
                      label: const Text('Back to home', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                    ),
                  ),
                const Spacer(),
                if (onPdf != null) IconButton.filledTonal(tooltip: 'PDF', onPressed: onPdf, icon: const Icon(Icons.picture_as_pdf_rounded)),
                if (onShare != null) IconButton.filledTonal(tooltip: 'Share order', onPressed: onShare, icon: const Icon(Icons.share_rounded)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Collection with the order: amount (at most what the outlet owes), method and reference.
class CollectionSheet extends StatefulWidget {
  const CollectionSheet({super.key, required this.due, this.initial});
  final double due;
  final CollectionInput? initial;

  @override
  State<CollectionSheet> createState() => _CollectionSheetState();
}

class _CollectionSheetState extends State<CollectionSheet> {
  late final _amount = TextEditingController(text: widget.initial == null ? '' : widget.initial!.amount.toStringAsFixed(2));
  late final _reference = TextEditingController(text: widget.initial?.reference ?? '');
  late String _method = widget.initial?.method ?? 'CASH';
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    super.dispose();
  }

  void _save() {
    final amount = double.tryParse(_amount.text.trim()) ?? 0;
    final error = amount <= 0
        ? 'Enter the amount collected.'
        : amount > widget.due + 0.005
        ? 'The outlet owes ${taka(widget.due)}; collect at most that.'
        : _method != 'CASH' && _reference.text.trim().isEmpty
        ? 'Bank, mobile money and cheque collections need a reference (transaction or cheque no.).'
        : null;
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop((CollectionInput(amount: r2(amount), method: _method, reference: _reference.text.trim()),));
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom + MediaQuery.paddingOf(context).bottom),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Collection',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink),
        ),
        Text('The outlet owes ${taka(widget.due)} (Ledger Balance).', style: const TextStyle(color: AppColors.inkMuted)),
        const SizedBox(height: 14),
        TextField(
          key: const ValueKey('collection-amount'),
          controller: _amount,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Amount collected',
            prefixText: '৳ ',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
            suffixIcon: TextButton(onPressed: () => _amount.text = widget.due.toStringAsFixed(2), child: const Text('All due')),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [for (final MapEntry(:key, :value) in paymentMethods.entries) ChoiceChip(label: Text(value), selected: _method == key, onSelected: (_) => setState(() => _method = key))],
        ),
        if (_method != 'CASH') ...[
          const SizedBox(height: 12),
          TextField(
            controller: _reference,
            maxLength: 100,
            decoration: InputDecoration(
              labelText: 'Reference (transaction or cheque no.) *',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
        ],
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_error!, style: const TextStyle(color: AppColors.danger)),
          ),
        const SizedBox(height: 14),
        Row(
          children: [
            if (widget.initial != null)
              Expanded(
                child: OutlinedButton(onPressed: () => Navigator.of(context).pop((null,)), child: const Text('No collection')),
              ),
            if (widget.initial != null) const SizedBox(width: 10),
            Expanded(
              child: FilledButton(onPressed: _save, child: const Text('Save')),
            ),
          ],
        ),
      ],
    ),
  );
}
