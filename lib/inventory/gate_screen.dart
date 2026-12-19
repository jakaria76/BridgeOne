import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField;
import '../sales/quotation_screen.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'gate_api.dart';
import 'gate_form_screen.dart';
import 'inventory_widgets.dart';
import 'transfer_request_api.dart' show SalesException, SalesScope;

typedef _Filter = ({DateTime from, DateTime to, String? type});

const _green = Color(0xFF166534), _amber = Color(0xFFB45309);

Color _statusColor(GateEntry e) => switch (e.status) {
      'Inside' => _amber,
      'Out' => AppColors.accentStrong,
      'Exited' => AppColors.inkMuted,
      _ => _green,
    };

String gateTime(DateTime d) => '${d.hour % 12 == 0 ? 12 : d.hour % 12}:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';

Future<bool> _sureLeft(BuildContext context, GateEntry e) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Mark Exit', style: TextStyle(fontSize: 18)),
        content: Text('Has ${e.party} left?'),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Yes, Left'))],
      ),
    ) ??
    false;

/// Inventory › Gate In Out: goods that came in or went out, and visitors. "+ Gate Entry"
/// writes a new one; a visitor inside is marked as left.
class GateScreen extends StatefulWidget {
  const GateScreen({super.key, required this.auth, this.now});
  final AuthService auth;
  final DateTime? now;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => GateScreen(auth: auth)));

  @override
  State<GateScreen> createState() => _GateScreenState();
}

class _GateScreenState extends State<GateScreen> {
  late final _api = GateApi(widget.auth.db, userId: widget.auth.user!.id, now: widget.now);
  final _search = TextEditingController();
  var _kind = gateIn;
  SalesScope? _scope;
  List<GateEntry>? _rows;
  String? _error;

  /// The visitor being marked as left.
  String? _leaving;

  /// The last month.
  _Filter get _month => (from: DateTime(_api.today.year, _api.today.month, _api.today.day - 31), to: _api.today, type: null);
  late _Filter _filter = _month;

  /// Counts the loads, so an older answer never replaces a newer one.
  var _round = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final round = ++_round;
    setState(() => _error = null);
    try {
      final scope = _scope ?? await _api.scope();
      if (!mounted) return;
      if (_scope == null) setState(() => _scope = scope);
      final rows = await _api.list(scope, from: _filter.from, to: _filter.to);
      if (mounted && round == _round) setState(() => _rows = rows);
    } on SalesException catch (e) {
      if (mounted && round == _round) setState(() => _error = e.message);
    }
  }

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  void _show(String kind) => setState(() {
        _kind = kind;
        final type = _filter.type;
        // Each tab has reference types of its own.
        if (type != null && !(gateReferenceTypes[kind]?.contains(type) ?? false)) _filter = (from: _filter.from, to: _filter.to, type: null);
      });

  Future<void> _openForm() async {
    final saved = await GateFormScreen.open(context, api: _api, scope: _scope!, kind: _kind);
    if (saved == null || !mounted) return;
    _say('${saved.number} saved.');
    _show(saved.kind);
    await _load();
  }

  Future<void> _askExit(GateEntry e) async {
    if (await _sureLeft(context, e) && mounted) await _markExit(e);
  }

  /// True when the visitor is marked as left.
  Future<bool> _markExit(GateEntry e) async {
    if (_leaving != null) return false;
    setState(() => _leaving = e.id);
    var left = false;
    try {
      await _api.markExit(_scope!, e);
      left = true;
      if (mounted) _say('${e.party} has left.');
    } on SalesException catch (x) {
      if (mounted) _say(x.message);
    }
    if (!mounted) return left;
    setState(() => _leaving = null);
    // Also when refused: someone else may have closed it.
    await _load();
    return left;
  }

  Future<void> _openFilter() async {
    FocusScope.of(context).unfocus();
    final picked = await showModalBottomSheet<_Filter>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _FilterSheet(initial: _filter, reset: _month, types: gateReferenceTypes[_kind] ?? gateReferenceTypes[gateIn]!),
    );
    if (picked == null || !mounted) return;
    final dates = picked.from != _filter.from || picked.to != _filter.to;
    setState(() {
      _filter = picked;
      // Visitors have no reference: a chosen type shows the goods that came in.
      if (picked.type != null && _kind == gateVisitor) _kind = gateIn;
      if (dates) _rows = null;
    });
    if (dates) await _load();
  }

  Widget _card(GateEntry e) {
    final edit = _scope!.may('edit');
    return InventoryDocumentCard(
      number: e.number,
      pill: InventoryPill(e.status, _statusColor(e)),
      subtitle: '${orderDate(e.date)} · ${gateTime(e.at)}${e.visitor && e.closed && e.leftAt != null ? ' – ${gateTime(e.leftAt!)}' : ''}',
      party: e.visitor ? e.party : [e.referenceType, e.reference].where((v) => v.isNotEmpty).join(': '),
      notes: e.visitor
          ? [if (e.toVisit.isNotEmpty) 'To visit: ${e.toVisit}', e.meta['contactNo'] ?? '', e.remarks]
          : [e.party, e.vehicle, e.driver, if (e.lines.isNotEmpty) '${e.lines.length} ${e.lines.length == 1 ? 'item' : 'items'} · Qty ${inventoryFigure(e.total)}'],
      links: [
        if (_leaving == e.id)
          const Padding(padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10), child: LogoLoader(size: 26))
        else if (e.inside)
          InventoryLink('Mark Exit', Icons.logout_rounded, edit && _leaving == null ? () => _askExit(e) : null, color: _amber),
        InventoryLink('View', Icons.visibility_rounded, () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => GateDetailsScreen(entry: e, onExit: e.inside && edit ? () => _markExit(e) : null)))),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final shown = [
      for (final e in rows ?? const <GateEntry>[])
        if (e.kind == _kind && (_filter.type == null || e.referenceType == _filter.type) && e.matches(_search.text)) e,
    ];
    return Scaffold(
      floatingActionButton: (_scope?.may('create') ?? false) ? SalesGradientFab(label: 'Gate Entry', onPressed: _openForm) : null,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Gate In Out'),
              InventoryTabs(labels: gateKinds, selected: gateKinds.indexOf(_kind), onSelect: (i) => _show(gateKinds[i])),
              InventorySearchBar(controller: _search, hint: 'Search entry, reference, vehicle…', onChanged: (_) => setState(() {}), onFilter: _openFilter, filtered: _filter != _month),
              Expanded(
                child: rows == null && _error == null
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _load,
                        child: ListView(
                          key: ValueKey(_kind),
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(12, 8, 12, 100 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
                            if (rows != null && shown.isEmpty) const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No entries', text: 'Gate entries in the selected dates appear here.'),
                            for (final e in shown) Padding(padding: const EdgeInsets.only(bottom: 12), child: _card(e)),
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

/// A gate entry in full.
class GateDetailsScreen extends StatefulWidget {
  const GateDetailsScreen({super.key, required this.entry, this.onExit});
  final GateEntry entry;

  /// Marks the visitor as left; true when that was done.
  final Future<bool> Function()? onExit;

  @override
  State<GateDetailsScreen> createState() => _GateDetailsScreenState();
}

class _GateDetailsScreenState extends State<GateDetailsScreen> {
  var _busy = false;

  Future<void> _exit() async {
    if (!await _sureLeft(context, widget.entry) || !mounted) return;
    setState(() => _busy = true);
    final left = await widget.onExit!();
    if (!mounted) return;
    setState(() => _busy = false);
    // Back to the list, which shows it as left.
    if (left) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    String or(String? v) => (v ?? '').trim().isEmpty ? 'N/A' : v!.trim();
    const soft = TextStyle(fontSize: 13.5, color: AppColors.inkSoft);
    return InventoryDetailsPage(title: 'View Gate Entry', children: [
      InventoryCard(title: e.number, trailing: InventoryPill(e.status, _statusColor(e)), children: [
        InventoryInfo('Type', e.kind),
        InventoryInfo('Office', or(e.office)),
        InventoryInfo('Date', orderDate(e.date)),
        InventoryInfo(e.kind == gateOut ? 'Out Time' : 'In Time', gateTime(e.at)),
        if (e.visitor) ...[
          InventoryInfo('Out Time', e.closed && e.leftAt != null ? gateTime(e.leftAt!) : 'Still inside'),
          InventoryInfo('Visitor Name', or(e.party)),
          InventoryInfo('Mobile No', or(e.meta['contactNo'])),
          // Asked by the ERP's own form only.
          if (e.meta['companyName'] != null) InventoryInfo('Company', e.meta['companyName']!),
          InventoryInfo('From Address', or(e.meta['fromAddress'])),
          InventoryInfo('To Visit', or(e.toVisit)),
          if (e.meta['purpose'] != null) InventoryInfo('Purpose', e.meta['purpose']!),
          InventoryInfo('ID Card', or(e.meta['idCardNo'])),
        ] else ...[
          InventoryInfo('Reference Type', or(e.referenceType)),
          InventoryInfo('Reference No', or(e.reference)),
          InventoryInfo('Party', or(e.party)),
          InventoryInfo('Vehicle No', or(e.meta['vehicleNo'])),
          if (e.meta['vehicleName'] != null) InventoryInfo('Vehicle Name', e.meta['vehicleName']!),
          InventoryInfo('Driver Name', or(e.meta['driverName'])),
          InventoryInfo('Driver Mobile No', or(e.meta['driverPhone'])),
          if (e.meta['weightBefore'] != null) InventoryInfo('Weight Before', e.meta['weightBefore']!),
          if (e.meta['weightAfter'] != null) InventoryInfo('Weight After', e.meta['weightAfter']!),
        ],
        InventoryInfo('Remarks', or(e.remarks)),
        InventoryInfo('Created By', or(e.createdBy)),
      ]),
      if (widget.onExit != null) SalesPrimaryButton(label: 'Mark Exit', icon: Icons.logout_rounded, busy: _busy, onPressed: _exit),
      if (!e.visitor) ...[
        Text('Items (${e.lines.length}) · Total ${inventoryFigure(e.total)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.ink)),
        for (final (i, l) in e.lines.indexed)
          InventorySurface(
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 28, child: Text('${i + 1}', style: const TextStyle(fontSize: 14, height: 1.5, color: AppColors.inkSoft))),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(l.name, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                  Text(l.code, style: soft),
                  if ((l.remarks ?? '').isNotEmpty) Text(l.remarks!, style: soft),
                ]),
              ),
              const SizedBox(width: 10),
              Text('${inventoryFigure(l.qty)} ${l.uom}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink)),
            ]),
          ),
      ],
    ]);
  }
}

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.initial, required this.reset, required this.types});
  final _Filter initial, reset;

  /// The reference types to choose from.
  final List<String> types;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late DateTime _from = widget.initial.from, _to = widget.initial.to;
  late String? _type = widget.initial.type;

  Widget _date(String label, DateTime value, ValueChanged<DateTime> set) => SalesTapField(
        label: label,
        value: orderDate(value),
        icon: Icons.calendar_month_rounded,
        onTap: () async {
          final p = await showDatePicker(context: context, initialDate: value, firstDate: DateTime(2020), lastDate: DateTime(widget.reset.to.year + 2), helpText: label);
          if (p != null && mounted) setState(() => set(p));
        },
      );

  @override
  Widget build(BuildContext context) {
    final wrong = _to.isBefore(_from), types = widget.types;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Expanded(child: Text('Filter', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink))),
            IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded, color: AppColors.inkSoft)),
          ]),
          const SizedBox(height: 12),
          SalesTapField(
            label: 'Reference Type',
              value: _type ?? 'All',
              icon: Icons.keyboard_arrow_down_rounded,
              onTap: () async {
                final p = await pickInventory<String>(context, 'Reference Type', [for (final t in ['All', ...types]) (value: t, title: t, subtitle: null, search: '')]);
                if (p?.value != null && mounted) setState(() => _type = p!.value == 'All' ? null : p.value);
              },
            ),
          const SizedBox(height: 12),
          _date('From Date', _from, (v) => _from = v),
          const SizedBox(height: 12),
          _date('To Date', _to, (v) => _to = v),
          if (wrong) const Padding(padding: EdgeInsets.only(top: 8), child: Text('From Date must be on or before To Date.', style: TextStyle(fontSize: 13, color: AppColors.danger))),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: InventoryResetButton(onPressed: () => Navigator.pop(context, widget.reset))),
            const SizedBox(width: 10),
            Expanded(child: SalesPrimaryButton(label: 'View', onPressed: wrong ? null : () => Navigator.pop<_Filter>(context, (from: _from, to: _to, type: _type)))),
          ]),
        ]),
      ),
    );
  }
}
