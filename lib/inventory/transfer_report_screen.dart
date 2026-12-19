import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../rtm/order_summary.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart';
import '../sales/sales_pricing.dart' show salesDay;
import '../widgets/animated_logo.dart';
import 'inventory_widgets.dart';
import 'transfer_report_api.dart';
import 'transfer_request_api.dart' show SalesException, SalesScope, TransferRequestOptions;

typedef _Choice = ({String id, String name, String note});

/// Inventory › Transfer Report: what was sent, received or is on the way, per transfer or item.
class TransferReportScreen extends StatefulWidget {
  const TransferReportScreen({super.key, required this.auth, this.now});
  final AuthService auth;
  final DateTime? now;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TransferReportScreen(auth: auth)));

  @override
  State<TransferReportScreen> createState() => _TransferReportScreenState();
}

class _TransferReportScreenState extends State<TransferReportScreen> {
  late final _api = TransferReportApi(widget.auth.db, userId: widget.auth.user!.id, now: widget.now);
  SalesScope? _scope;
  TransferRequestOptions? _o;
  String? _error;
  var _loading = false;

  var _view = transferOut;
  String? _basedOn, _item, _supplier, _category, _fromOffice, _fromWarehouse, _toOffice, _toWarehouse;
  final _code = TextEditingController();
  late DateTime _from = DateTime(_api.today.year, _api.today.month, _api.today.day - 31), _to = _api.today;
  var _details = false;

  /// What was last viewed; the filters may have changed since.
  TransferReport? _result;

  /// The rows whose lines are shown.
  final _open = <TransferReportRow>{};

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() => _error = null);
    try {
      final scope = await _api.scope();
      final o = await _api.options(scope);
      if (!mounted) return;
      setState(() {
        _scope = scope;
        _o = o;
      });
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _run() async {
    FocusScope.of(context).unfocus();
    final based = _basedOn;
    if (based == null) return _say('Select Based On.');
    final places = based != 'Transfer';
    if (places && _to.isBefore(_from)) return _say('From Date must be on or before To Date.');
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await _api.run(
        _scope!,
        TransferReportQuery(
          view: _view,
          basedOn: based,
          code: _code.text,
          from: _from,
          to: _to,
          itemId: _item,
          supplierId: _supplier,
          category: _category,
          fromOfficeId: _fromOffice,
          fromWarehouseId: _fromWarehouse,
          toOfficeId: _toOffice,
          toWarehouseId: _toWarehouse,
          details: _details,
        ),
        _o!,
      );
      if (mounted) {
        setState(() {
          _result = r;
          _open.clear();
        });
      }
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _share(TransferReport r) async {
    String cell(Object? v) {
      final s = '${v ?? ''}';
      return s.contains(RegExp('[,"\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
    }

    final csv = r.table.map((row) => row.map(cell).join(',')).join('\r\n');
    // With a byte order mark Excel reads it as UTF-8.
    await shareFile(Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(csv)]), 'transfer_report_${salesDay(_api.today)}.csv', 'text/csv');
  }

  // ── Filters ──

  Widget _pick(String label, String? value, List<_Choice> options, ValueChanged<String?> set, {bool all = true, bool enabled = true}) => SalesTapField(
        label: label,
        value: options.where((o) => o.id == value).firstOrNull?.name ?? (all ? 'All' : null),
        icon: Icons.keyboard_arrow_down_rounded,
        greyed: !enabled,
        compact: true,
        onTap: !enabled
            ? null
            : () async {
                FocusScope.of(context).unfocus();
                final p = await showDialog<({String? id})>(context: context, builder: (_) => _ChoiceDialog(options: options, selected: value, all: all));
                if (p != null && mounted) setState(() => set(p.id));
              },
      );

  Widget _date(String label, DateTime value, ValueChanged<DateTime> set) => SalesTapField(
        label: label,
        value: orderDate(value),
        icon: Icons.calendar_month_rounded,
        compact: true,
        onTap: () async {
          final p = await showDatePicker(context: context, initialDate: value, firstDate: DateTime(2020), lastDate: DateTime(_api.today.year + 1, 12, 31), helpText: label);
          if (p != null && mounted) setState(() => set(p));
        },
      );

  static List<_Choice> _named(Iterable<String> names) => [for (final n in names) (id: n, name: n, note: '')];
  static Widget _two(Widget a, Widget b) => Row(children: [Expanded(child: a), const SizedBox(width: 12), Expanded(child: b)]);

  List<Widget> _filters(TransferRequestOptions o) {
    final based = _basedOn;
    final offices = [for (final x in o.offices) (id: x.id, name: x.name, note: '')];
    List<_Choice> warehouses(String? office) => [for (final w in o.warehouses) if (w.officeId == office) (id: w.id, name: w.name, note: '')];
    Widget supplier() => _pick('Supplier', _supplier, [for (final s in o.suppliers) (id: s.id, name: s.name, note: s.code)], (v) => _supplier = v);
    Widget category() => _pick('Category', _category, _named({for (final i in o.items) i.category}.toList()..sort()), (v) => _category = v);
    return [
      _two(
        _pick('View By', _view, _named(transferReportViews), (v) => _view = v!, all: false),
        _pick('Based On', based, _named(transferReportBases), (v) {
          if (v == _basedOn) return;
          _basedOn = v;
          _item = _supplier = _category = null;
        }, all: false),
      ),
      if (based == 'Transfer') TextField(controller: _code, textInputAction: TextInputAction.search, onSubmitted: (_) => _run(), decoration: salesFieldDecoration('Transfer Code', icon: Icons.search_rounded)),
      if (based == 'Item') _pick('Item', _item, [for (final i in o.items) (id: i.id, name: i.name, note: i.code)], (v) => _item = v),
      if (based == 'Supplier') _two(supplier(), category()),
      if (based == 'Category') _two(category(), supplier()),
      if (based != null && based != 'Transfer') ...[
        _two(
          _pick('From Office', _fromOffice, offices, (v) {
            _fromOffice = v;
            _fromWarehouse = null;
          }),
          _pick('From Warehouse', _fromWarehouse, warehouses(_fromOffice), (v) => _fromWarehouse = v, enabled: _fromOffice != null),
        ),
        _two(
          _pick('To Office', _toOffice, offices, (v) {
            _toOffice = v;
            _toWarehouse = null;
          }),
          _pick('To Warehouse', _toWarehouse, warehouses(_toOffice), (v) => _toWarehouse = v, enabled: _toOffice != null),
        ),
        _two(_date('From Date', _from, (v) => _from = v), _date('To Date', _to, (v) => _to = v)),
      ],
      if (based != null)
        InkWell(
          onTap: () => setState(() => _details = !_details),
          child: Row(children: [
            Checkbox(value: _details, onChanged: (v) => setState(() => _details = v ?? false)),
            const Text('Is Details', style: TextStyle(fontSize: 15.5, color: AppColors.inkSoft)),
          ]),
        ),
      SalesPrimaryButton(label: 'View', icon: Icons.search_rounded, busy: _loading, onPressed: _run),
    ];
  }

  // ── Report ──

  static List<(String, String)> _figures(TransferReportRow r, List<TransferFigure> figures) =>
      [for (final f in figures) (f.label, f.money ? transferQty(r.figures[f.key] ?? 0) : inventoryFigure(r.figures[f.key] ?? 0))];

  Widget _totals(TransferReport r) {
    final totals = r.totals, q = r.query;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(gradient: quotationGradient, borderRadius: BorderRadius.circular(20)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(
              '${q.view} · ${r.rows.length} row${r.rows.length == 1 ? '' : 's'}${q.byTransfer ? '' : ' · ${orderDate(q.from)} – ${orderDate(q.to)}'}',
              style: const TextStyle(fontSize: 13, color: Colors.white70),
            ),
          ),
          if (_scope!.may('export')) IconButton(tooltip: 'Share as CSV', visualDensity: VisualDensity.compact, onPressed: () => _share(r), icon: const Icon(Icons.ios_share_rounded, size: 21, color: Colors.white)),
        ]),
        const SizedBox(height: 4),
        Wrap(spacing: 20, runSpacing: 10, children: [
          for (final f in r.figures)
            Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(f.label, style: const TextStyle(fontSize: 12, color: Colors.white70)),
              Text(f.money ? transferQty(totals[f.key] ?? 0) : inventoryFigure(totals[f.key] ?? 0), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.white)),
            ]),
        ]),
      ]),
    );
  }

  /// [line]: one item line, else a transfer or an item added up.
  Widget _row(TransferReportQuery q, TransferReportRow r, int no) {
    final line = q.details, transfer = !line && q.byTransfer, open = _open.contains(r);
    String place((String, String) p) => [p.$2, p.$1].where((v) => v.isNotEmpty).join(' · ');
    final path = [r.category, r.subCategory, r.minorCategory].where((v) => v.isNotEmpty && v != 'N/A').join(' › ');
    final about = [
      if (transfer) ...[
        if (r.requestNo.isNotEmpty) ('Request No.', r.requestNo),
        ('From', place(r.fromPlace)),
        ('To', place(r.toPlace)),
      ] else ...[
        if (line) ('Transfer No.', r.transferNo),
        if (line && r.requestNo.isNotEmpty) ('Request No.', r.requestNo),
        if (path.isNotEmpty) ('Category', path),
        if (r.supplier.isNotEmpty) ('Supplier', r.supplier),
        if (line && r.remarks.isNotEmpty) ('Remarks', r.remarks),
      ],
    ];
    return InventorySurface(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 28, child: Text('$no', style: const TextStyle(fontSize: 13.5, height: 1.5, color: AppColors.inkSoft))),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(transfer ? r.transferNo : r.itemName, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
              Text([if (!transfer) '${r.barcode} · ${r.uom}', if ((transfer || line) && r.date != null) orderDate(r.date!)].join(' · '), style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
            ]),
          ),
        ]),
        const SizedBox(height: 8),
        for (final (label, value) in about) Padding(padding: const EdgeInsets.only(bottom: 6), child: InventoryInfo(label, value)),
        InventoryFigures(_figures(r, TransferReport.figuresOf(q, line: line))),
        if (!line) ...[
          Align(
            alignment: Alignment.centerRight,
            child: InventoryLink(open ? 'Hide Details' : 'Details (${r.lines.length})', open ? Icons.expand_less_rounded : Icons.expand_more_rounded, () => setState(() => open ? _open.remove(r) : _open.add(r))),
          ),
          if (open)
            for (final l in r.lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(transfer ? l.itemName : l.transferNo, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.ink)),
                  Text(
                    transfer ? '${l.barcode} · ${l.uom}' : [if (l.date != null) orderDate(l.date!), '${l.fromPlace.$2} → ${l.toPlace.$2}', if (l.requestNo.isNotEmpty) l.requestNo].join(' · '),
                    style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft),
                  ),
                  const SizedBox(height: 6),
                  InventoryFigures(_figures(l, TransferReport.figuresOf(q, line: true))),
                ]),
              ),
        ],
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final o = _o, r = _result;
    final listed = r != null && r.rows.isNotEmpty && _error == null && !_loading;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Transfer Report'),
              Expanded(
                child: o == null
                    ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _start)))
                    : CustomScrollView(slivers: [
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
                          sliver: SliverToBoxAdapter(
                            child: InventorySurface(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                const Padding(padding: EdgeInsets.only(bottom: 14), child: Text('FILTERS', style: TextStyle(fontSize: 13, letterSpacing: 0.6, color: AppColors.inkSoft))),
                                for (final f in _filters(o)) Padding(padding: const EdgeInsets.only(bottom: 12), child: f),
                              ]),
                            ),
                          ),
                        ),
                        if (!listed)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                              child: _error != null
                                  ? QuotationProblem(text: _error!, onRetry: _run)
                                  : _loading
                                      ? const Padding(padding: EdgeInsets.only(top: 40), child: Center(child: LogoLoader()))
                                      : const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No Data Found', text: 'Change the filters above and search again.'),
                            ),
                          )
                        else ...[
                          SliverPadding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), sliver: SliverToBoxAdapter(child: _totals(r))),
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(12, 0, 12, 24 + MediaQuery.paddingOf(context).bottom),
                            sliver: SliverList.separated(itemCount: r.rows.length, separatorBuilder: (_, _) => const SizedBox(height: 12), itemBuilder: (_, i) => _row(r.query, r.rows[i], i + 1)),
                          ),
                        ],
                      ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The options with the chosen one ticked; from 3 letters only those that match. Pops the id,
/// or a null id for "All".
class _ChoiceDialog extends StatefulWidget {
  const _ChoiceDialog({required this.options, required this.selected, required this.all});
  final List<_Choice> options;
  final String? selected;

  /// An "All" row comes first.
  final bool all;

  @override
  State<_ChoiceDialog> createState() => _ChoiceDialogState();
}

class _ChoiceDialogState extends State<_ChoiceDialog> {
  var _term = '';

  Widget _row(String? id, String name, String note) {
    final chosen = id == widget.selected;
    return InkWell(
      onTap: () => Navigator.pop(context, (id: id)),
      child: Container(
        color: chosen ? const Color(0xFFDCE6FF) : null,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: TextStyle(fontSize: 15, fontWeight: chosen ? FontWeight.w500 : null, color: chosen ? AppColors.accentStrong : AppColors.ink)),
              if (note.isNotEmpty) Text(note, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
            ]),
          ),
          if (chosen) const Icon(Icons.check_circle_rounded, color: AppColors.accent),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final searching = _term.length >= 3;
    final shown = searching ? [for (final o in widget.options) if ('${o.name}\n${o.note}'.toLowerCase().contains(_term)) o] : widget.options;
    final all = widget.all && !searching ? 1 : 0;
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
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Color(0xFFDDE6F5))),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: shown.length + all == 0
                ? const Center(child: Text('Nothing found', style: TextStyle(color: AppColors.inkMuted)))
                : ListView.separated(
                    itemCount: shown.length + all,
                    separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.line),
                    itemBuilder: (_, i) => i < all ? _row(null, 'All', '') : _row(shown[i - all].id, shown[i - all].name, shown[i - all].note),
                  ),
          ),
        ]),
      ),
    );
  }
}
