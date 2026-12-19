import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'inventory_widgets.dart';
import 'transfer_request_api.dart';
import 'transfer_request_form_screen.dart';

Color transferRequestColor(String status) => switch (status) {
      'Approved' => const Color(0xFF15803D),
      'In Progress' => AppColors.accent,
      'Review' => AppColors.violet,
      'Rejected' => AppColors.danger,
      'Closed' => AppColors.inkMuted,
      _ => const Color(0xFFB45309),
    };

typedef _Filter = ({DateTime from, DateTime to, String? status, TransferPerson? person});

/// Inventory › Transfer Request: the business unit's requests for stock, searchable and
/// filtered by date, status and person, with "+ Request" to raise a new one.
class TransferRequestScreen extends StatefulWidget {
  const TransferRequestScreen({super.key, required this.auth, this.now});
  final AuthService auth;
  final DateTime? now;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TransferRequestScreen(auth: auth)));

  @override
  State<TransferRequestScreen> createState() => _TransferRequestScreenState();
}

class _TransferRequestScreenState extends State<TransferRequestScreen> {
  late final _api = TransferRequestApi(widget.auth.db, userId: widget.auth.user!.id, now: widget.now);
  final _search = TextEditingController();
  SalesScope? _scope;
  List<TransferRequest>? _rows;
  String? _error;
  late _Filter _filter = _week;

  List<TransferPerson>? _people;

  /// Counts the loads, so an older answer never replaces a newer one.
  var _round = 0;

  /// The last 7 days, today included.
  _Filter get _week {
    final t = _api.today;
    return (from: DateTime(t.year, t.month, t.day - 6), to: t, status: null, person: null);
  }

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

  Future<void> _openForm() async {
    final saved = await TransferRequestFormScreen.open(context, api: _api, scope: _scope!, onSaved: () {
      if (mounted) _load();
    });
    if (saved == null || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('$saved saved.')));
  }

  Future<T?> _sheet<T>(Widget child) => showModalBottomSheet<T>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        builder: (_) => child,
      );

  /// The employees, and whoever else raised a listed request (a login that is no employee).
  Future<List<TransferPerson>> _loadPeople() async {
    final employees = _people ??= await _api.people(_scope ??= await _api.scope());
    final others = {for (final r in _rows ?? const <TransferRequest>[]) if (!employees.any((p) => p.raised(r.createdBy))) r.createdBy.trim()}.toList()..sort();
    return [for (final name in others) TransferPerson(name: name), ...employees];
  }

  Future<void> _openFilter() async {
    FocusScope.of(context).unfocus();
    final picked = await _sheet<_Filter>(_FilterSheet(initial: _filter, reset: _week, loadPeople: _loadPeople));
    if (picked == null || !mounted) return;
    final samePeriod = picked.from == _filter.from && picked.to == _filter.to;
    setState(() {
      _filter = picked;
      if (!samePeriod) _rows = null;
    });
    if (!samePeriod) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final shown = [
      for (final r in rows ?? const <TransferRequest>[])
        if ((_filter.status == null || r.status == _filter.status) && (_filter.person == null || _filter.person!.raised(r.createdBy)) && r.matches(_search.text)) r,
    ];
    return Scaffold(
      floatingActionButton: _scope?.may('create') ?? false ? SalesGradientFab(label: 'Request', onPressed: _openForm) : null,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Transfer Request'),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: 'Search request',
                        prefixIcon: const Icon(Icons.search_rounded),
                        fillColor: Colors.white.withValues(alpha: 0.85),
                        contentPadding: const EdgeInsets.symmetric(vertical: 16),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: Colors.white)),
                        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: AppColors.accent)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Material(
                    color: Colors.white.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(18),
                    child: InkWell(
                      onTap: _openFilter,
                      borderRadius: BorderRadius.circular(18),
                      child: const SizedBox(width: 56, height: 56, child: Tooltip(message: 'Filter', child: Icon(Icons.tune_rounded, color: AppColors.accent))),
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
                          padding: EdgeInsets.fromLTRB(12, 8, 12, 100 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
                            if (rows != null && shown.isEmpty) const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No transfer requests', text: 'Requests you raise appear here with their status.'),
                            for (final r in shown) Padding(padding: const EdgeInsets.only(bottom: 12), child: _RequestCard(row: r, onTap: () => _sheet<void>(_ViewSheet(row: r)))),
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

class _RequestCard extends StatelessWidget {
  const _RequestCard({required this.row, required this.onTap});
  final TransferRequest row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = row;
    const soft = TextStyle(fontSize: 13.5, color: AppColors.inkSoft);
    Widget figure(String label, double v) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
            FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(quotationQty(v), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink))),
          ]),
        );
    return Material(
      color: Colors.white.withValues(alpha: 0.92),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Text(r.number, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600, color: AppColors.ink))),
              InventoryPill(r.status, transferRequestColor(r.status)),
            ]),
            const SizedBox(height: 2),
            Text([orderDate(r.date), if (r.expectedDate != null) 'Expected ${orderDate(r.expectedDate!)}'].join(' · '), style: soft),
            const SizedBox(height: 8),
            Text([r.warehouse, r.office].where((v) => v.isNotEmpty).join(' · '), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink)),
            if (r.requestTo.isNotEmpty) Text('Request to: ${r.requestTo}', style: soft),
            if (r.salesOrder.isNotEmpty) Text('Sales order: ${r.salesOrder}', style: soft),
            Text('By: ${r.createdBy}', style: soft),
            const SizedBox(height: 10),
            Row(children: [figure('Req. Qty', r.qty), figure('Out', r.outQty), figure('In', r.inQty), figure('Remaining', r.remaining)]),
          ]),
        ),
      ),
    );
  }
}

class _ViewSheet extends StatelessWidget {
  const _ViewSheet({required this.row});
  final TransferRequest row;

  @override
  Widget build(BuildContext context) {
    final r = row;
    Widget info(String label, String? value) => (value ?? '').trim().isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 120, child: Text(label, style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted))),
              Expanded(child: Text(value!, style: const TextStyle(fontSize: 14, color: AppColors.ink))),
            ]),
          );
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
          Row(children: [
            Expanded(child: Text(r.number, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink))),
            InventoryPill(r.status, transferRequestColor(r.status)),
          ]),
          const SizedBox(height: 8),
          info('Request Date', orderDate(r.date)),
          info('Expected Date', r.expectedDate == null ? null : orderDate(r.expectedDate!)),
          info('Office', r.office),
          info('Warehouse', r.warehouse),
          info('Request To', r.requestTo),
          info('Item Type', r.itemType),
          info('Sales Order', r.salesOrder),
          info('Requested By', r.createdBy),
          info('Remarks', r.remarks),
          info('Review', r.reviewComment),
          const Divider(height: 22, color: AppColors.line),
          Text('Items (${r.lines.length})', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
          for (final l in r.lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                    Text([l.code, if (l.sentQty > 0) 'sent ${quotationQty(l.sentQty)}', ?l.remarks].join(' · '), style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                  ]),
                ),
                const SizedBox(width: 10),
                Text('${quotationQty(l.qty)} ${l.uom}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.ink)),
              ]),
            ),
        ]),
      ),
    );
  }
}

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.initial, required this.reset, required this.loadPeople});
  final _Filter initial, reset;
  final Future<List<TransferPerson>> Function() loadPeople;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late DateTime _from = widget.initial.from, _to = widget.initial.to;
  late String? _status = widget.initial.status;
  late TransferPerson? _person = widget.initial.person;

  Widget _date(String label, DateTime value, ValueChanged<DateTime> set) => SalesTapField(
        label: label,
        value: orderDate(value),
        icon: Icons.calendar_month_rounded,
        onTap: () async {
          final p = await showDatePicker(context: context, initialDate: value, firstDate: DateTime(2020), lastDate: DateTime(widget.reset.to.year + 2), helpText: label);
          if (p != null && mounted) setState(() => set(p));
        },
      );

  Widget _drop(String label, String? value, String all, List<String> options, ValueChanged<String?> set, {String? hint}) => DropdownButtonFormField<String>(
        initialValue: value,
        isExpanded: true,
        icon: const Icon(Icons.keyboard_arrow_down_rounded, color: AppColors.inkSoft),
        hint: hint == null ? null : Text(hint, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w400, color: AppColors.inkMuted)),
        decoration: salesFieldDecoration(label).copyWith(floatingLabelBehavior: hint == null ? null : FloatingLabelBehavior.always),
        // "" is every one; the field then shows its hint again.
        items: [DropdownMenuItem(value: '', child: Text(all)), for (final o in options) DropdownMenuItem(value: o, child: Text(o, overflow: TextOverflow.ellipsis))],
        onChanged: (v) => setState(() => set(v == '' ? null : v)),
      );

  @override
  Widget build(BuildContext context) {
    final wrong = _to.isBefore(_from);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(12, 0, 12, 14 + MediaQuery.paddingOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Expanded(child: Text('Filter', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink))),
          IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
        ]),
        const SizedBox(height: 4),
        _date('From Date', _from, (v) => _from = v),
        const SizedBox(height: 16),
        _date('To Date', _to, (v) => _to = v),
        if (wrong) const Padding(padding: EdgeInsets.only(top: 8), child: Text('From Date must be on or before To Date.', style: TextStyle(fontSize: 13, color: AppColors.danger))),
        const SizedBox(height: 16),
        _drop('Status', _status, 'All', transferRequestStatuses, (v) => _status = v, hint: 'Filter By Status'),
        const SizedBox(height: 12),
        SalesTapField(
          label: 'Requesting Person',
          value: _person?.label,
          icon: Icons.keyboard_arrow_down_rounded,
          onTap: () async {
            final p = await showDialog<({TransferPerson? person})>(context: context, builder: (_) => InventoryPersonDialog(load: widget.loadPeople, clearable: _person != null));
            if (p != null && mounted) setState(() => _person = p.person);
          },
        ),
        const SizedBox(height: 22),
        Row(children: [
          Expanded(
            child: OutlinedButton(
              onPressed: () => Navigator.pop(context, widget.reset),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52), foregroundColor: AppColors.inkSoft, side: const BorderSide(color: AppColors.line), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
              child: const Text('Reset'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(child: SalesPrimaryButton(label: 'View', onPressed: wrong ? null : () => Navigator.pop<_Filter>(context, (from: _from, to: _to, status: _status, person: _person)))),
        ]),
      ]),
    );
  }
}
