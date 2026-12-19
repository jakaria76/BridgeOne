import 'package:flutter/material.dart';

import '../core/theme.dart';
import 'inventory_widgets.dart';
import 'transfer_api.dart';

const _soft = TextStyle(fontSize: 13.5, color: AppColors.inkSoft);
const _bold = TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink);

String _day(DateTime? d) => d == null ? 'N/A' : '${'${d.day}'.padLeft(2, '0')}-${'${d.month}'.padLeft(2, '0')}-${d.year}';
String _or(String? v) => (v ?? '').trim().isEmpty ? 'N/A' : v!.trim();

/// What a transfer's extra fields are called.
const _metaLabels = {
  'directTransferIn': 'Direct Transfer in',
  'supplier': 'Supplier',
  'grnNo': 'GRN',
  'productionEntry': 'Production Entry',
  'vehicleNo': 'Vehicle No',
  'vehicleName': 'Vehicle Name',
  'driver': 'Driver',
  'driverName': 'Driver Name',
  'driverPhone': 'Contact No',
  'securityCode': 'Security Code',
};

/// A transfer, or an approved request, in full.
class TransferDetailsScreen extends StatelessWidget {
  const TransferDetailsScreen({super.key, required this.title, required this.row});
  final String title;
  final TransferRow row;

  static Future<void> open(BuildContext context, String title, TransferRow row) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TransferDetailsScreen(title: title, row: row)));

  @override
  Widget build(BuildContext context) {
    final r = row;
    final t = r is StockTransfer ? r : null;
    final extra = [for (final e in _metaLabels.entries) if ((t?.meta[e.key] ?? '').isNotEmpty) (e.value, t!.meta[e.key]!)];
    return InventoryDetailsPage(title: title, children: [
      InventoryCard(title: r.number, children: [
        InventoryInfo('Request No', _or(r.requestNumber)),
        // As in the design, a transfer without a request shows its own date here.
        InventoryInfo('Request Date', _day(t?.requestDate ?? r.date)),
        if (t?.requestDate != null) InventoryInfo('Transfer Date', _day(t!.date)),
        if (t != null) InventoryInfo('Receive Date', _day(t.receivedAt)),
        InventoryInfo('Sending/Issue Office', _or(r.from.office)),
        InventoryInfo('Sending/Issue Warehouse', _or(r.from.warehouse)),
        InventoryInfo('Requesting/Receive Office', _or(r.to.office)),
        InventoryInfo('Requesting/Receive Warehouse', _or(r.to.warehouse)),
        if (r.requestTo.isNotEmpty) InventoryInfo('Request To', r.requestTo),
        InventoryInfo('Created By', _or(t?.createdBy ?? r.requestBy)),
        if (t != null) InventoryInfo('Receiver Name', _or(t.receivedBy)),
        InventoryInfo('Narration', _or(r.remarks)),
      ]),
      if (extra.isNotEmpty) InventoryCard(title: 'Other Information', children: [for (final (label, value) in extra) InventoryInfo(label, value)]),
      for (final (i, l) in r.lines.indexed)
        InventorySurface(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 28, child: Text('${i + 1}', style: const TextStyle(fontSize: 14, height: 1.5, color: AppColors.inkSoft))),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(l.name, style: _bold),
                  Text([l.code, if (l.category.isNotEmpty) l.category].join(' · '), style: _soft),
                  if ((l.remarks ?? '').isNotEmpty) Text(l.remarks!, style: _soft),
                ]),
              ),
            ]),
            const SizedBox(height: 10),
            InventoryFigures(
              t == null
                  ? [('Requested', '${inventoryFigure(l.qty)} ${l.uom}'), ('Sent', inventoryFigure(l.processedQty)), ('Open', inventoryFigure(l.qty - l.processedQty))]
                  : [
                      ('Alt. Req. Qty', [inventoryFigure(l.altRequested), if (l.altRequested > 0) l.altUom].join(' ')),
                      ('Transferred', '${inventoryFigure(l.qty)} ${l.uom}'),
                      ('Received', inventoryFigure(t.received ? l.processedQty : 0)),
                    ],
            ),
          ]),
        ),
      InventoryCard(
        title: 'Total',
        children: t == null
            ? [InventoryInfo('Requested Qty', inventoryFigure(r.total)), InventoryInfo('Sent Qty', inventoryFigure(r.processed)), InventoryInfo('Open Qty', inventoryFigure(r.total - r.processed))]
            : [InventoryInfo('Transferred Qty', inventoryFigure(t.total)), InventoryInfo('Receive Qty', inventoryFigure(t.receivedQty)), if (t.returnQty > 0) InventoryInfo('Return Qty', inventoryFigure(t.returnQty))],
      ),
    ]);
  }
}

/// What of [transfer] did not arrive and went back to the sending warehouse.
class ReturnDetailsScreen extends StatelessWidget {
  const ReturnDetailsScreen({super.key, required this.transfer});
  final StockTransfer transfer;

  static Future<void> open(BuildContext context, StockTransfer transfer) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReturnDetailsScreen(transfer: transfer)));

  @override
  Widget build(BuildContext context) {
    final t = transfer;
    final lines = [for (final l in t.lines) if (l.qty - l.processedQty > 1e-9) l];
    return InventoryDetailsPage(title: 'Return Details', children: [
      InventoryCard(title: t.returnNumber, children: [
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // It went back the other way.
          Text('${t.to.warehouse} → ${t.from.warehouse}', style: _bold),
          Text('${t.to.office} → ${t.from.office}', style: _soft),
          Text('Return Date: ${_day(t.receivedAt)}', style: _soft),
          Text('Total Return Qty: ${inventoryFigure(t.returnQty)}', style: _soft),
          Text('Created By: ${_or(t.receivedBy)}', style: _soft),
          Text('Transfer: ${t.number}', style: _soft),
        ]),
      ]),
      InventoryCard(title: 'Items (${lines.length})', children: [
        for (final (i, l) in lines.indexed)
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${i + 1}. ${l.name}', style: _bold),
            Text('${l.code} · ${l.uom} · Return Qty ${inventoryFigure(l.qty - l.processedQty)}', style: _soft),
            if ((l.remarks ?? '').isNotEmpty) Text(l.remarks!, style: _soft),
          ]),
      ]),
    ]);
  }
}

