import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../rtm/order_summary.dart' show shareFile;
import '../sales/sales_pricing.dart' show salesDay;
import '../widgets/animated_logo.dart';
import 'inventory_widgets.dart';
import 'store_issue_api.dart';
import 'transfer_request_api.dart' show SalesException, SalesScope;

String _or(String? v) => (v ?? '').trim().isEmpty ? '-' : v!.trim();

/// "Issue Details". Pops true when the issue was deleted.
class StoreIssueDetailsScreen extends StatefulWidget {
  const StoreIssueDetailsScreen({super.key, required this.api, required this.scope, required this.row});
  final StoreIssueApi api;
  final SalesScope scope;
  final StoreIssue row;

  static Future<bool?> open(BuildContext context, {required StoreIssueApi api, required SalesScope scope, required StoreIssue row}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoreIssueDetailsScreen(api: api, scope: scope, row: row)));

  @override
  State<StoreIssueDetailsScreen> createState() => _StoreIssueDetailsScreenState();
}

class _StoreIssueDetailsScreenState extends State<StoreIssueDetailsScreen> {
  var _deleting = false, _opening = false;

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _delete() async {
    final r = widget.row;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${r.number}?'),
        content: Text('The stock goes back to ${r.warehouse}${r.requisition.isEmpty ? '' : ' and ${r.requisition} opens again'}. The issue stays in the list as Cancelled.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: AppColors.danger), onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (yes != true || !mounted || _deleting) return;
    setState(() => _deleting = true);
    try {
      await widget.api.delete(widget.scope, r);
      if (!mounted) return;
      setState(() => _deleting = false);
      Navigator.of(context).pop(true);
    } on SalesException catch (e) {
      if (!mounted) return;
      setState(() => _deleting = false);
      _toast(e.message);
    }
  }

  Future<void> _openFile() async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final f = await widget.api.attachment(widget.row);
      if (!mounted) return;
      if (f.mimeType.startsWith('image/')) {
        await showDialog<void>(context: context, builder: (_) => Dialog(clipBehavior: Clip.antiAlias, child: InteractiveViewer(child: Image.memory(f.bytes, fit: BoxFit.contain))));
      } else {
        await shareFile(f.bytes, f.name, f.mimeType);
      }
    } on SalesException catch (e) {
      if (mounted) _toast(e.message);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  void _showBatches(StoreIssueLine l) {
    final batches = batchesOf(l.remarks, l.qty);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Batch/Lot Details', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
            Text(l.name, style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            const SizedBox(height: 14),
            if (batches.isEmpty) const Text('No batch was recorded for this item.', style: TextStyle(fontSize: 14.5, color: AppColors.inkSoft)),
            for (final b in batches) Padding(padding: const EdgeInsets.only(bottom: 10), child: InventoryInfo(b.code, '${inventoryFigure(b.qty)} ${l.uom}')),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    return PopScope(
      canPop: !_deleting,
      child: InventoryDetailsPage(title: 'Issue Details', children: [
        InventoryCard(
          title: r.requisition.isEmpty ? 'Direct Store Issue' : 'Requisition No: ${r.requisition}',
          trailing: r.cancelled
              ? const InventoryPill('Cancelled', AppColors.danger)
              : _deleting
                  ? const LogoLoader(size: 28)
                  : widget.scope.may('delete')
                      ? IconButton(tooltip: 'Delete', onPressed: _delete, icon: const Icon(Icons.delete_rounded, size: 28, color: AppColors.danger))
                      : null,
          children: [
            InventoryInfo('Issue Code', r.number),
            InventoryInfo('Office', _or(r.office)),
            InventoryInfo('Type', r.forType.isEmpty ? 'N/A' : r.forType),
            if (r.forType != 'Project' && r.forType.isNotEmpty) InventoryInfo(r.forType, _or(r.forName)),
            InventoryInfo('Project', r.forType == 'Project' ? _or(r.forName) : '-'),
            InventoryInfo('Remarks', _or(r.remarks)),
            InventoryInfo('Issue Date', salesDay(r.date).split('-').reversed.join('-')),
            InventoryInfo('Issue Type', _or(r.meta['issueType'])),
            InventoryInfo('Issue For', _or(r.meta['issueFor'])),
            InventoryInfo('Receive By', _or(r.meta['receiveBy'])),
            InventoryInfo('Warehouse', _or(r.warehouse)),
            if (r.reference.isNotEmpty) InventoryInfo('Production Entry', r.reference),
            InventoryInfo('Created By', _or(r.createdBy)),
            if (r.meta['attachmentName'] != null)
              // Without an id the ERP kept only the name of the file.
              r.meta['attachment'] == null
                  ? InventoryInfo('Attachment', r.meta['attachmentName']!)
                  : Align(
                      alignment: Alignment.centerLeft,
                      child: _opening ? const LogoLoader(size: 28) : InventoryLink(r.meta['attachmentName']!, Icons.attach_file_rounded, _openFile),
                    ),
          ],
        ),
        Text('Items (${r.lines.length}) · Total ${inventoryFigure(r.qty)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.ink)),
        for (final (i, l) in r.lines.indexed)
          InventorySurface(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 28, child: Text('${i + 1}', style: const TextStyle(fontSize: 14, height: 1.5, color: AppColors.inkSoft))),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l.name, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                    Text('${l.code} · ${l.uom}', style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
                  ]),
                ),
              ]),
              const SizedBox(height: 10),
              InventoryFigures([if (l.asked != null) ('Request QTY', inventoryFigure(l.asked!)), ('Issue QTY', inventoryFigure(l.qty))]),
              if (l.batch || (l.remarks ?? '').startsWith('Batch:'))
                Align(alignment: Alignment.centerLeft, child: InventoryLink('Batch/Lot Details', Icons.inventory_2_rounded, () => _showBatches(l)))
              else if ((l.remarks ?? '').isNotEmpty)
                Padding(padding: const EdgeInsets.only(top: 6), child: Text(l.remarks!, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft))),
            ]),
          ),
      ]),
    );
  }
}
