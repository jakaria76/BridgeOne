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
import '../sales/sales_pricing.dart' show salesDay;
import 'inventory_widgets.dart';
import 'transfer_api.dart';
import 'transfer_details_screen.dart';
import 'transfer_form_screen.dart';
import 'transfer_request_api.dart';

typedef _Place = ({String id, String name});
typedef _Filter = ({DateTime from, DateTime to, _Place? fromOffice, _Place? fromWarehouse, _Place? toOffice, _Place? toWarehouse, TransferPerson? requestTo});

/// Inventory › Transfer: approved requests waiting for stock, everything sent out, what is on
/// the way (to receive), what came back and what arrived. "+ Direct Out" sends stock without a request.
class TransferScreen extends StatefulWidget {
  const TransferScreen({super.key, required this.auth, this.now});
  final AuthService auth;
  final DateTime? now;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TransferScreen(auth: auth)));

  @override
  State<TransferScreen> createState() => _TransferScreenState();
}

class _TransferScreenState extends State<TransferScreen> {
  late final _api = TransferApi(widget.auth.db, userId: widget.auth.user!.id, now: widget.now);
  final _search = TextEditingController();
  var _tab = 0;
  SalesScope? _scope;
  List<OpenTransferRequest>? _approved;
  List<StockTransfer>? _transfers, _returns;
  List<TransferWarehouse>? _warehouses;
  List<TransferPerson>? _people;
  String? _error;
  late _Filter _filter = _month;

  /// Counts the loads, so an older answer never replaces a newer one.
  var _round = 0;

  /// The last 31 days and today.
  _Filter get _month {
    final t = _api.today;
    return (from: DateTime(t.year, t.month, t.day - 31), to: t, fromOffice: null, fromWarehouse: null, toOffice: null, toWarehouse: null, requestTo: null);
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
      final approved = await _api.approved(scope);
      final transfers = await _api.transfers(scope, from: _filter.from, to: _filter.to);
      final returns = await _api.returns(scope);
      if (mounted && round == _round) {
        setState(() {
          _returns = returns;
          _approved = approved;
          _transfers = transfers;
        });
      }
    } on SalesException catch (e) {
      if (mounted && round == _round) setState(() => _error = e.message);
    }
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _openForm([OpenTransferRequest? request]) async {
    final saved = await TransferFormScreen.open(context, api: _api, scope: _scope!, request: request, onSaved: () {
      if (mounted) _load();
    });
    if (saved != null && mounted) _toast('$saved saved.');
  }

  Future<T?> _sheet<T>(Widget child, {bool drag = true}) => showModalBottomSheet<T>(
        context: context,
        isScrollControlled: true,
        showDragHandle: drag,
        enableDrag: drag,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        builder: (_) => child,
      );

  Future<void> _receive(StockTransfer t) async {
    final done = await _sheet<bool>(_ReceiveSheet(api: _api, scope: _scope!, transfer: t), drag: false);
    if (!mounted) return;
    if (done == true) _toast('${t.number} received.');
    if (done != null) await _load();
  }

  Future<void> _openFilter() async {
    FocusScope.of(context).unfocus();
    final scope = _scope;
    if (scope == null) return;
    final picked = await _sheet<_Filter>(_FilterSheet(
      initial: _filter,
      reset: _month,
      offices: scope.offices,
      loadWarehouses: () async => _warehouses ??= await _api.warehouses(scope),
      loadPeople: () async => _people ??= await _api.requests.people(scope),
    ));
    if (picked == null || !mounted) return;
    final samePeriod = picked.from == _filter.from && picked.to == _filter.to;
    setState(() {
      _filter = picked;
      if (!samePeriod) _transfers = null;
    });
    if (!samePeriod) await _load();
  }

  bool _shown(TransferRow r) {
    final f = _filter;
    return (f.fromOffice == null || r.from.officeId == f.fromOffice!.id) &&
        (f.fromWarehouse == null || r.from.id == f.fromWarehouse!.id) &&
        (f.toOffice == null || r.to.officeId == f.toOffice!.id) &&
        (f.toWarehouse == null || r.to.id == f.toWarehouse!.id) &&
        (f.requestTo == null || r.requestTo.toLowerCase().contains(f.requestTo!.name.trim().toLowerCase())) &&
        r.matches(_search.text);
  }

  List<Widget> _cards() {
    final transfers = [for (final t in _transfers!) if (_shown(t)) t];
    final scope = _scope!;
    String or(String v) => v.trim().isEmpty ? 'N/A' : v.trim();
    String people(TransferRow r) => 'By: ${or(r.requestBy)} · To: ${or(r.requestTo)}';
    return switch (_tab) {
      0 => [
          for (final r in _approved!)
            if (_shown(r))
              _RowCard(
                number: r.number,
                date: salesDay(r.date),
                // The sending warehouse is usually chosen only when the stock goes out.
                route: [r.from.warehouse, r.to.warehouse].where((v) => v.isNotEmpty).join(' → '),
                note: people(r),
                figures: [('Requested', r.total), ('Sent', r.processed), ('Open', r.open)],
                onView: () => TransferDetailsScreen.open(context, 'Request Details', r),
                action: scope.may('create') ? (label: 'Transfer Out', icon: Icons.local_shipping_outlined, onTap: () => _openForm(r)) : null,
              ),
        ],
      1 || 2 => [
          for (final t in transfers)
            if (_tab == 1 || !t.received)
              _RowCard(
                number: t.number,
                date: salesDay(t.date),
                route: '${t.from.warehouse} → ${t.to.warehouse}',
                note: people(t),
                figures: [('Total', t.total), ('Received', t.receivedQty), ('Return', t.returnQty), ('In Transit', t.inTransitQty)],
                onView: () => TransferDetailsScreen.open(context, 'Transfer Details', t),
                action: _tab == 2 && scope.may('edit') ? (label: 'Receive', icon: Icons.move_to_inbox_rounded, onTap: () => _receive(t)) : null,
              ),
        ],
      3 => [
          for (final t in _returns!)
            _RowCard(
              number: t.returnNumber,
              status: 'Approved',
              date: t.receivedAt == null ? '' : salesDay(t.receivedAt!),
              // It went back the other way.
              route: '${t.to.warehouse} → ${t.from.warehouse}',
              figures: [('Return Qty', t.returnQty)],
              onView: () => ReturnDetailsScreen.open(context, t),
            ),
        ],
      _ => [
          for (final t in transfers)
            if (t.received)
              _RowCard(
                number: t.number,
                date: ['Transfer ${salesDay(t.date)}', if (t.receivedAt != null) 'Received ${salesDay(t.receivedAt!)}'].join(' · '),
                route: '${t.from.warehouse} → ${t.to.warehouse}',
                note: 'To: ${or(t.requestTo)}',
                figures: [('Total', t.total), ('Received', t.receivedQty)],
                onView: () => TransferDetailsScreen.open(context, 'Received Transfer', t),
              ),
        ],
    };
  }

  @override
  Widget build(BuildContext context) {
    final loaded = _approved != null && _transfers != null && _returns != null;
    // The returns are always listed in full.
    final searchable = _tab != 3;
    final cards = loaded ? _cards() : const <Widget>[];
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              QuotationHeader(
                title: 'Transfer',
                trailing: _scope?.may('create') ?? false ? SizedBox(width: 146, child: SalesPrimaryButton(label: 'Direct Out', icon: Icons.add_rounded, onPressed: _openForm)) : null,
              ),
              Container(
                width: double.infinity,
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.5), border: const Border(top: BorderSide(color: Colors.white), bottom: BorderSide(color: Colors.white))),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    for (final (i, label) in const ['Approved Req.', 'Transfer Out', 'In Transit', 'Return List', 'Received'].indexed)
                      InkWell(
                        onTap: () => setState(() => _tab = i),
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
                          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: _tab == i ? AppColors.accent : Colors.transparent, width: 2.5))),
                          child: Text(label, style: TextStyle(fontSize: 14.5, fontWeight: _tab == i ? FontWeight.w600 : FontWeight.w500, color: _tab == i ? AppColors.accent : AppColors.inkSoft)),
                        ),
                      ),
                  ]),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      key: ValueKey(searchable),
                      controller: searchable ? _search : null,
                      enabled: searchable,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: searchable ? 'Search…' : 'Search unavailable here',
                        prefixIcon: const Icon(Icons.search_rounded),
                        fillColor: searchable ? Colors.white.withValues(alpha: 0.85) : const Color(0xFFE2E6F0),
                        disabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
                        contentPadding: const EdgeInsets.symmetric(vertical: 16),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: Colors.white)),
                        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: AppColors.accent)),
                      ),
                    ),
                  ),
                  if (searchable) ...[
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
                  ],
                ]),
              ),
              Expanded(
                child: !loaded && _error == null
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _load,
                        child: ListView(
                          key: ValueKey(_tab),
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(12, 8, 12, 24 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
                            if (loaded && cards.isEmpty) const QuotationEmpty(icon: Icons.inbox_rounded, title: 'Nothing in this tab', text: 'Transfers that reach this stage will appear here.'),
                            for (final c in cards) Padding(padding: const EdgeInsets.only(bottom: 12), child: c),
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

class _RowCard extends StatelessWidget {
  const _RowCard({required this.number, required this.date, required this.route, required this.figures, required this.onView, this.status, this.note, this.action});
  final String number, date, route;
  final String? status, note;
  final List<(String, double)> figures;
  final VoidCallback onView;
  final ({String label, IconData icon, VoidCallback onTap})? action;

  @override
  Widget build(BuildContext context) {
    const soft = TextStyle(fontSize: 13.5, color: AppColors.inkSoft);
    final a = action;
    Widget link(String label, IconData icon, VoidCallback onTap) => TextButton.icon(
          onPressed: onTap,
          icon: Icon(icon, size: 19),
          label: Text(label, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500)),
          style: TextButton.styleFrom(foregroundColor: AppColors.accent, padding: const EdgeInsets.symmetric(horizontal: 6)),
        );
    return InventorySurface(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(number, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.ink))),
          if (status != null) Text('• $status', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: Color(0xFF166534))),
        ]),
        if (date.isNotEmpty) Text(date, style: soft),
        const SizedBox(height: 4),
        Text(route, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
        if (note != null) Text(note!, style: soft),
        const SizedBox(height: 8),
        InventoryFigures([for (final (label, v) in figures) (label, inventoryFigure(v))]),
        const SizedBox(height: 8),
        Wrap(alignment: WrapAlignment.spaceBetween, children: [
          link('View', Icons.visibility_rounded, onView),
          if (a != null) link(a.label, a.icon, a.onTap),
        ]),
      ]),
    );
  }
}

/// Receives a transfer on the way: what arrived, per item. Pops true when saved, false when the
/// save failed (the list may be out of date).
class _ReceiveSheet extends StatefulWidget {
  const _ReceiveSheet({required this.api, required this.scope, required this.transfer});
  final TransferApi api;
  final SalesScope scope;
  final StockTransfer transfer;

  @override
  State<_ReceiveSheet> createState() => _ReceiveSheetState();
}

class _ReceiveSheetState extends State<_ReceiveSheet> {
  late final _sent = DateTime(widget.transfer.date.year, widget.transfer.date.month, widget.transfer.date.day);
  late DateTime _date = widget.api.today.isBefore(_sent) ? _sent : widget.api.today;
  late final _qty = [for (final l in widget.transfer.lines) TextEditingController(text: quotationQty(l.qty))];
  var _busy = false, _failed = false;
  String? _error;

  @override
  void dispose() {
    for (final c in _qty) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final t = widget.transfer;
    final received = <String, double>{};
    for (final (i, l) in t.lines.indexed) {
      final v = double.tryParse(_qty[i].text.trim());
      if (v == null) return setState(() => _error = 'Enter the received quantity of ${l.name} (0 if none).');
      if (v > l.qty + 1e-9) return setState(() => _error = 'Only ${quotationQty(l.qty)} ${l.uom} of ${l.name} was sent.');
      received[l.id] = v;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.receive(widget.scope, t, date: _date, received: received);
      if (!mounted) return;
      setState(() => _busy = false);
      Navigator.of(context).pop(true);
    } on SalesException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _failed = true;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.transfer;
    return PopScope(
      canPop: !_busy,
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 14, 16, 14 + MediaQuery.viewInsetsOf(context).bottom),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Text('Receive ${t.number}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
                IconButton(tooltip: 'Close', onPressed: _busy ? null : () => Navigator.pop(context, _failed ? false : null), icon: const Icon(Icons.close_rounded)),
              ]),
              Text('${t.from.warehouse} → ${t.to.warehouse}. Anything not received goes back to ${t.from.warehouse}.', style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
              const SizedBox(height: 14),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(top: 6),
                  child: Column(children: [
                    SalesTapField(
                      label: 'Receive Date',
                      value: orderDate(_date),
                      icon: Icons.calendar_month_rounded,
                      required: true,
                      onTap: _busy
                          ? null
                          : () async {
                              final p = await showDatePicker(context: context, initialDate: _date, firstDate: _sent, lastDate: DateTime(_date.year + 1, 12, 31), helpText: 'Receive Date');
                              if (p != null && mounted) setState(() => _date = p);
                            },
                    ),
                    const SizedBox(height: 6),
                    for (final (i, l) in t.lines.indexed)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(children: [
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(l.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                              Text('${l.code} · sent ${quotationQty(l.qty)} ${l.uom}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                            ]),
                          ),
                          const SizedBox(width: 10),
                          SizedBox(
                            width: 124,
                            child: TextField(
                              controller: _qty[i],
                              enabled: !_busy,
                              textAlign: TextAlign.right,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              inputFormatters: [inventoryQtyInput],
                              decoration: const InputDecoration(labelText: 'Received', isDense: true),
                            ),
                          ),
                        ]),
                      ),
                  ]),
                ),
              ),
              if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(fontSize: 13.5, color: AppColors.danger))),
              const SizedBox(height: 12),
              SalesPrimaryButton(label: 'Receive', busy: _busy, onPressed: _busy ? null : _save),
            ]),
          ),
        ),
      ),
    );
  }
}

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.initial, required this.reset, required this.offices, required this.loadWarehouses, required this.loadPeople});
  final _Filter initial, reset;
  final List<_Place> offices;
  final Future<List<TransferWarehouse>> Function() loadWarehouses;
  final Future<List<TransferPerson>> Function() loadPeople;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late DateTime _from = widget.initial.from, _to = widget.initial.to;
  late _Place? _fromOffice = widget.initial.fromOffice, _fromWarehouse = widget.initial.fromWarehouse, _toOffice = widget.initial.toOffice, _toWarehouse = widget.initial.toWarehouse;
  late TransferPerson? _person = widget.initial.requestTo;
  List<TransferWarehouse>? _warehouses;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final w = await widget.loadWarehouses();
      if (mounted) setState(() => _warehouses = w);
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Widget _date(String label, DateTime value, ValueChanged<DateTime> set) => SalesTapField(
        label: label,
        value: orderDate(value),
        icon: Icons.calendar_month_rounded,
        onTap: () async {
          final p = await showDatePicker(context: context, initialDate: value, firstDate: DateTime(2020), lastDate: DateTime(widget.reset.to.year + 2), helpText: label);
          if (p != null && mounted) setState(() => set(p));
        },
      );

  Widget _pick(String label, _Place? value, List<_Place>? options, ValueChanged<_Place?> set) => SalesTapField(
        label: label,
        value: value?.name,
        icon: Icons.keyboard_arrow_down_rounded,
        onTap: options == null
            ? null
            : () async {
                final p = await pickInventory<_Place>(context, label, [for (final o in options) (value: o, title: o.name, subtitle: null, search: '')], clearable: true);
                if (p != null && mounted) setState(() => set(p.value));
              },
      );

  List<_Place>? _of(_Place? office) {
    final all = _warehouses;
    return all == null ? null : [for (final w in all) if (office == null || w.officeId == office.id) (id: w.id, name: w.name)];
  }

  /// [warehouse] unless it is of another office.
  _Place? _keep(_Place? warehouse, _Place? office) => _of(office)?.contains(warehouse) ?? true ? warehouse : null;

  @override
  Widget build(BuildContext context) {
    final wrong = _to.isBefore(_from);
    const gap = SizedBox(height: 12);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Expanded(child: Text('Filter', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink))),
            IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
          ]),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(top: 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _date('From Date', _from, (v) => _from = v),
                gap,
                _date('To Date', _to, (v) => _to = v),
                if (wrong) const Padding(padding: EdgeInsets.only(top: 8), child: Text('From Date must be on or before To Date.', style: TextStyle(fontSize: 13, color: AppColors.danger))),
                if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: QuotationProblem(text: _error!, onRetry: _load)),
                gap,
                _pick('From/Sending Office', _fromOffice, widget.offices, (v) {
                  _fromOffice = v;
                  _fromWarehouse = _keep(_fromWarehouse, v);
                }),
                gap,
                _pick('From/Sending Warehouse', _fromWarehouse, _of(_fromOffice), (v) => _fromWarehouse = v),
                gap,
                _pick('Requesting/Receive Office', _toOffice, widget.offices, (v) {
                  _toOffice = v;
                  _toWarehouse = _keep(_toWarehouse, v);
                }),
                gap,
                _pick('Requesting/Receive Warehouse', _toWarehouse, _of(_toOffice), (v) => _toWarehouse = v),
                gap,
                SalesTapField(
                  label: 'Request To',
                  value: _person?.label,
                  icon: Icons.keyboard_arrow_down_rounded,
                  onTap: () async {
                    final p = await showDialog<({TransferPerson? person})>(context: context, builder: (_) => InventoryPersonDialog(load: widget.loadPeople, clearable: _person != null));
                    if (p != null && mounted) setState(() => _person = p.person);
                  },
                ),
              ]),
            ),
          ),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => Navigator.pop(context, widget.reset),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52), foregroundColor: AppColors.inkSoft, side: const BorderSide(color: AppColors.line), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                child: const Text('Reset'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SalesPrimaryButton(
                label: 'View',
                onPressed: wrong
                    ? null
                    : () => Navigator.pop<_Filter>(context, (from: _from, to: _to, fromOffice: _fromOffice, fromWarehouse: _fromWarehouse, toOffice: _toOffice, toWarehouse: _toWarehouse, requestTo: _person)),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}
