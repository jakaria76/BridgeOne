import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'order_screen.dart' show orderDate;
import 'quotation_screen.dart';
import 'return_api.dart';
import 'return_form_screen.dart';

Color returnStatusColor(String status) => switch (status) {
      'DRAFT' || 'PENDING' => AppColors.warning,
      'CANCELLED' || 'DELETED' => AppColors.danger,
      'FACTORY_RECEIVED' => AppColors.teal,
      _ => AppColors.success,
    };

/// Sales › Sales Return: approved deliveries to return ("Delivery List", with Full and
/// Partial), the saved returns ("Return List") and market returns ("Market Return"), with
/// "+ Return w/o Ref." for a return without a delivery.
class ReturnListScreen extends StatefulWidget {
  const ReturnListScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReturnListScreen(auth: auth)));

  @override
  State<ReturnListScreen> createState() => _ReturnListScreenState();
}

typedef _Filter = ({String? officeId, DateTime? from, DateTime? to, String? mode, String? status});

class _ReturnListScreenState extends State<ReturnListScreen> {
  late final _api = SalesReturnApi(widget.auth.db, userId: widget.auth.user!.id);
  final _search = TextEditingController();
  Timer? _debounce;
  var _tab = 0;
  SalesScope? _scope;
  List<ReturnableDelivery>? _deliveries;
  List<ReturnRow>? _returns;
  _Filter _filter = (officeId: null, from: null, to: null, mode: null, status: null);
  String? _error;

  static const _tabs = ['Delivery List', 'Return List', 'Market Return'];

  bool get _filtered => _filter.officeId != null || _filter.from != null || _filter.to != null || _filter.mode != null || _filter.status != null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final scope = _scope ?? await _api.scope();
      final f = _filter;
      final tab = _tab;
      if (tab == 0) {
        final rows = await _api.returnableDeliveries(scope, search: _search.text, officeId: f.officeId, from: f.from, to: f.to);
        if (mounted && tab == _tab) {
          setState(() {
            _scope = scope;
            _deliveries = rows;
          });
        }
      } else {
        final rows = await _api.list(scope, search: _search.text, kind: tab == 2 ? 'MARKET' : null, mode: f.mode, status: f.status, officeId: f.officeId, from: f.from, to: f.to);
        if (mounted && tab == _tab) {
          setState(() {
            _scope = scope;
            _returns = rows;
          });
        }
      }
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _searchChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _load);
  }

  void _pickTab(int tab) {
    if (tab == _tab) return;
    setState(() {
      _tab = tab;
      _error = null;
      _returns = null;
      _filter = (officeId: _filter.officeId, from: _filter.from, to: _filter.to, mode: null, status: null);
    });
    _load();
  }

  Future<void> _openFilter() async {
    final scope = _scope;
    if (scope == null) return;
    final picked = await showModalBottomSheet<_Filter>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _FilterSheet(scope: scope, initial: _filter, today: _api.today, returns: _tab > 0),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _filter = picked;
      _deliveries = null;
      _returns = null;
    });
    await _load();
  }

  bool _mayCreate() {
    if (_scope?.may('create') ?? false) return true;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('You do not have permission to create sales returns.')));
    return false;
  }

  Future<void> _saved(({String id, String number})? saved) async {
    if (saved == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${saved.number} saved. It waits for approval.')));
    setState(() {
      _deliveries = null;
      _returns = null;
    });
    await _load();
  }

  Future<void> _return(ReturnableDelivery d, String mode) async {
    if (!_mayCreate()) return;
    await _saved(await ReturnFormScreen.open(context, api: _api, scope: _scope!, mode: mode, deliveryId: d.id));
  }

  Future<void> _withoutReference() async {
    if (_scope == null || !_mayCreate()) return;
    await _saved(await ReturnFormScreen.open(context, api: _api, scope: _scope!, mode: 'WITHOUT_REFERENCE'));
  }

  @override
  Widget build(BuildContext context) {
    final canCreate = _scope?.may('create') ?? false;
    final loading = (_tab == 0 ? _deliveries == null : _returns == null) && _error == null;
    return Scaffold(
      floatingActionButton: canCreate ? SalesGradientFab(label: 'Return w/o Ref.', onPressed: _withoutReference) : null,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Sales Return'),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                child: Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(18)),
                  child: Row(children: [
                    for (final (i, label) in _tabs.indexed)
                      Expanded(
                        child: GestureDetector(
                          onTap: () => _pickTab(i),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            height: 46,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(gradient: _tab == i ? quotationGradient : null, borderRadius: BorderRadius.circular(14)),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6),
                                child: Text(label, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: _tab == i ? Colors.white : AppColors.inkSoft)),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ]),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _search,
                      onChanged: _searchChanged,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: _tab == 0 ? 'Search delivery' : 'Search return',
                        prefixIcon: const Icon(Icons.search_rounded),
                        suffixIcon: ValueListenableBuilder(
                          valueListenable: _search,
                          builder: (_, v, _) => v.text.isEmpty
                              ? const SizedBox.shrink()
                              : IconButton(
                                  tooltip: 'Clear',
                                  onPressed: () {
                                    _search.clear();
                                    _load();
                                  },
                                  icon: const Icon(Icons.close_rounded),
                                ),
                        ),
                        filled: true,
                        fillColor: Colors.white.withValues(alpha: 0.85),
                        contentPadding: const EdgeInsets.symmetric(vertical: 16),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Colors.white)),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Colors.white)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Material(
                    color: _filtered ? AppColors.accent : Colors.white.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      onTap: _openFilter,
                      borderRadius: BorderRadius.circular(16),
                      child: SizedBox(width: 56, height: 56, child: Tooltip(message: 'Filter', child: Icon(Icons.tune_rounded, color: _filtered ? Colors.white : AppColors.accent))),
                    ),
                  ),
                ]),
              ),
              Expanded(
                child: loading
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _load,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(16, 8, 16, 100 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
                            if (_tab == 0 && _deliveries != null) ..._deliveryCards(_deliveries!),
                            if (_tab > 0 && _returns != null) ..._returnCards(_returns!),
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

  List<Widget> _deliveryCards(List<ReturnableDelivery> rows) => [
        if (rows.isEmpty)
          QuotationEmpty(
            icon: Icons.local_shipping_rounded,
            title: _search.text.isEmpty && !_filtered ? 'No delivery found' : 'Nothing found',
            text: _search.text.isEmpty && !_filtered ? 'Approved deliveries you can take back appear here.' : 'Try another search or filter.',
          ),
        for (final d in rows) ...[
          _DeliveryCard(row: d, onFull: d.canReturnFull ? () => _return(d, 'FULL') : null, onPartial: d.canReturn ? () => _return(d, 'PARTIAL') : null),
          const SizedBox(height: 10),
        ],
      ];

  List<Widget> _returnCards(List<ReturnRow> rows) {
    final market = _tab == 2;
    final plain = _search.text.isEmpty && !_filtered;
    return [
      if (rows.isEmpty)
        QuotationEmpty(
          icon: market ? Icons.storefront_rounded : Icons.assignment_return_rounded,
          title: !plain ? 'Nothing found' : (market ? 'No market return found' : 'No return found'),
          text: !plain ? 'Try another search or filter.' : (market ? 'Stock your distributors send back appears here.' : 'Returns you raise against an invoice appear here.'),
        ),
      for (final r in rows) ...[
        _ReturnCard(row: r, onTap: () => ReturnDetailScreen.open(context, api: _api, scope: _scope!, id: r.id, title: r.number)),
        const SizedBox(height: 10),
      ],
    ];
  }
}

class _DeliveryCard extends StatelessWidget {
  const _DeliveryCard({required this.row, required this.onFull, required this.onPartial});
  final ReturnableDelivery row;
  final VoidCallback? onFull, onPartial;

  @override
  Widget build(BuildContext context) {
    final d = row;
    final refs = [if (d.orderNumber != null) 'SO: ${d.orderNumber}', if (d.challanNo != null) 'CH: ${d.challanNo}'].join('  ·  ');
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(16),
        gradient: LinearGradient(colors: [const Color(0xFFEFF4FF), Colors.white.withValues(alpha: 0.92)], stops: const [0, 0.45]),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Flexible(child: Text(d.number, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink))),
          const SizedBox(width: 8),
          Text('• ${SalesReturnApi.deliveryTypeLabels[d.deliveryType] ?? d.deliveryType}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.success)),
          const Spacer(),
          Text(orderDate(d.date), style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
        ]),
        if (refs.isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(refs, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
        ],
        const SizedBox(height: 6),
        Text(d.customer, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
        Text([d.customerCode, if (d.salesPerson != null) d.salesPerson!].join(' · '), style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(color: AppColors.canvas, borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            _Figure('Deli. QTY', quotationQty(d.deliveredQty)),
            _Figure('Ret. QTY', quotationQty(d.returnedQty), color: d.returnedQty > 0 ? AppColors.danger : null),
            _Figure('Item Total', taka(d.totalAmount).replaceFirst('৳ ', '')),
          ]),
        ),
        const SizedBox(height: 10),
        if (!d.canReturn)
          const Align(alignment: Alignment.centerRight, child: Text('Returned', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.inkMuted)))
        else
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: onFull,
                icon: const Icon(Icons.keyboard_return_rounded, size: 18),
                label: const Text('Full'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                onPressed: onPartial,
                icon: const Icon(Icons.call_split_rounded, size: 18),
                label: const Text('Partial'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
              ),
            ),
          ]),
      ]),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure(this.label, this.value, {this.color});
  final String label, value;
  final Color? color;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(children: [
          Text(label, style: const TextStyle(fontSize: 12, color: AppColors.inkMuted)),
          const SizedBox(height: 2),
          FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: color ?? AppColors.ink))),
        ]),
      );
}

class _ReturnCard extends StatelessWidget {
  const _ReturnCard({required this.row, required this.onTap});
  final ReturnRow row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = row;
    final market = r.kind == 'MARKET';
    final stage = market ? r.marketStage : r.status;
    final label = market ? SalesReturnApi.marketStageLabels[r.marketStage]! : SalesReturnApi.statusLabels[r.status] ?? r.status;
    final color = returnStatusColor(stage);
    final pending = stage == 'DRAFT' || stage == 'PENDING';
    final sub = [
      SalesReturnApi.modeLabels[r.mode] ?? r.mode,
      if (r.deliveryNumber != null) r.deliveryNumber!,
      if (r.refNo != null && r.refNo!.trim().isNotEmpty) 'Ref ${r.refNo}',
    ].join(' · ');
    return Material(
      color: Colors.white.withValues(alpha: 0.92),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
          decoration: BoxDecoration(gradient: LinearGradient(colors: [pending ? const Color(0xFFFFF1DC) : const Color(0xFFEFF4FF), Colors.white.withValues(alpha: 0)], stops: const [0, 0.45])),
          child: Row(children: [
            Container(width: 4, height: 34, decoration: BoxDecoration(color: pending ? AppColors.warning : const Color(0xFF60A5FA), borderRadius: BorderRadius.circular(4))),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(r.number, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink))),
                  Text(orderDate(r.date), style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
                ]),
                const SizedBox(height: 3),
                Text('${r.customer} · ${r.customerCode}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, color: AppColors.ink)),
                Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                if (market) Text('Qty ${quotationQty(r.totalQty)} · Factory rec. ${quotationQty(r.receivedQty)} · QC ${quotationQty(r.qcQty)}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                const SizedBox(height: 5),
                Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Expanded(child: Text(taka(r.totalAmount), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
                  Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color)),
                ]),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Office, From, To, and for returns Return Type and Status; Reset and View.
class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.scope, required this.initial, required this.today, required this.returns});
  final SalesScope scope;
  final _Filter initial;
  final DateTime today;
  final bool returns;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late String? _office = widget.initial.officeId, _mode = widget.initial.mode, _status = widget.initial.status;
  late DateTime? _from = widget.initial.from, _to = widget.initial.to;

  Future<void> _pick(bool from) async {
    final picked = await showDatePicker(context: context, initialDate: (from ? _from : _to) ?? widget.today, firstDate: DateTime(2020), lastDate: DateTime(widget.today.year + 2), helpText: from ? 'From' : 'To');
    if (picked != null) setState(() => from ? _from = picked : _to = picked);
  }

  @override
  Widget build(BuildContext context) {
    final deco = InputDecoration(
      filled: true,
      fillColor: AppColors.canvas,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.line)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.line)),
    );
    Widget date(String label, DateTime? v, bool from) => InkWell(
          onTap: () => _pick(from),
          borderRadius: BorderRadius.circular(14),
          child: InputDecorator(decoration: deco.copyWith(labelText: label, suffixIcon: const Icon(Icons.calendar_month_rounded)), child: Text(v == null ? 'Any' : orderDate(v), style: const TextStyle(fontSize: 15))),
        );
    Widget dropdown(String label, String? value, List<(String?, String)> options, ValueChanged<String?> onChanged) => DropdownButtonFormField<String?>(
          initialValue: value,
          isExpanded: true,
          decoration: deco.copyWith(labelText: label),
          items: [for (final (v, t) in options) DropdownMenuItem<String?>(value: v, child: Text(t, overflow: TextOverflow.ellipsis))],
          onChanged: onChanged,
        );
    return Padding(
      padding: EdgeInsets.fromLTRB(18, 10, 18, 18 + MediaQuery.paddingOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(4)))),
        const SizedBox(height: 14),
        const Text('Filter', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
        const SizedBox(height: 14),
        if (widget.scope.offices.length > 1) ...[
          dropdown('Office', _office, [(null, 'All offices'), for (final o in widget.scope.offices) (o.id, o.name)], (v) => setState(() => _office = v)),
          const SizedBox(height: 12),
        ],
        Row(children: [Expanded(child: date('From', _from, true)), const SizedBox(width: 10), Expanded(child: date('To', _to, false))]),
        if (widget.returns) ...[
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: dropdown('Return Type', _mode, [(null, 'All'), for (final m in SalesReturnApi.modes) (m, SalesReturnApi.modeLabels[m]!)], (v) => setState(() => _mode = v))),
            const SizedBox(width: 10),
            Expanded(child: dropdown('Status', _status, [(null, 'All'), for (final s in SalesReturnApi.statusLabels.entries) (s.key, s.value)], (v) => setState(() => _status = v))),
          ]),
        ],
        const SizedBox(height: 18),
        Row(children: [
          Expanded(
            child: OutlinedButton(
              onPressed: () => Navigator.of(context).pop<_Filter>((officeId: null, from: null, to: null, mode: null, status: null)),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
              child: const Text('Reset'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton(
              onPressed: () {
                if (_from != null && _to != null && _to!.isBefore(_from!)) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('From Date must be on or before To Date.')));
                  return;
                }
                Navigator.of(context).pop<_Filter>((officeId: _office, from: _from, to: _to, mode: _mode, status: _status));
              },
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
              child: const Text('View'),
            ),
          ),
        ]),
      ]),
    );
  }
}

/// One return: the invoice it refers to, references, items with reasons, and totals.
class ReturnDetailScreen extends StatefulWidget {
  const ReturnDetailScreen({super.key, required this.api, required this.scope, required this.id, required this.title});
  final SalesReturnApi api;
  final SalesScope scope;
  final String id, title;

  static Future<void> open(BuildContext context, {required SalesReturnApi api, required SalesScope scope, required String id, required String title}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReturnDetailScreen(api: api, scope: scope, id: id, title: title)));

  @override
  State<ReturnDetailScreen> createState() => _ReturnDetailScreenState();
}

class _ReturnDetailScreenState extends State<ReturnDetailScreen> {
  ReturnDetail? _data;
  String? _error;
  var _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final data = await widget.api.detail(widget.scope, widget.id);
      if (mounted) {
        setState(() {
          _data = data;
          _loaded = true;
          if (data == null) _error = 'This return was not found, or you may not see it.';
        });
      }
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              QuotationHeader(
                title: widget.title,
                trailing: d == null
                    ? null
                    : Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: Text(d.statusLabel, style: TextStyle(fontWeight: FontWeight.w700, color: returnStatusColor(d.kind == 'MARKET' ? d.marketStage : d.status))),
                      ),
              ),
              Expanded(
                child: !_loaded && _error == null
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _load,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(16, 14, 16, 32 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
                            if (d != null) ..._body(d),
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

  List<Widget> _body(ReturnDetail d) {
    String? text(String? v) => v == null || v.trim().isEmpty ? null : v.trim();
    String plain(double v) => taka(v).replaceFirst('৳ ', '');
    Widget amount(String label, double v, {bool strong = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Expanded(child: Text(label, style: TextStyle(fontSize: strong ? 15.5 : 14.5, fontWeight: strong ? FontWeight.w700 : FontWeight.w400, color: strong ? AppColors.ink : AppColors.inkSoft))),
            Text(plain(v), style: TextStyle(fontSize: strong ? 16 : 14.5, fontWeight: FontWeight.w700, color: AppColors.ink, fontFeatures: const [FontFeature.tabularFigures()])),
          ]),
        );
    final t = d.totals;
    return [
      QuotationValueCard(total: t.totalAmount, label: 'Return Amount'),
      const SizedBox(height: 12),
      QuotationCard(
        title: 'Return',
        child: Column(children: [
          ReturnInfo('Return No', d.number),
          ReturnInfo('Type', SalesReturnApi.kindLabels[d.kind] ?? d.kind),
          ReturnInfo('Return Type', SalesReturnApi.modeLabels[d.mode] ?? d.mode),
          ReturnInfo('Return Date', orderDate(d.date)),
          if (text(d.deliveryNumber) case final v?) ReturnInfo('Invoice', v),
          if (text(d.challanNo) case final v?) ReturnInfo('Challan', v),
          ReturnInfo('Customer', '${d.customerCode} - ${d.customer}'),
          if (text(d.customerPhone) case final v?) ReturnInfo('Mobile', v),
          if (text(d.customerGroup) case final v?) ReturnInfo('Customer Group', v),
          if (text(d.territory) case final v?) ReturnInfo('Territory', v),
          if (text(d.office) case final v?) ReturnInfo('Office', v),
          if (text(d.warehouse) case final v?) ReturnInfo('Warehouse', v),
          if (text(d.salesPerson) case final v?) ReturnInfo('Sales Force', v),
          ReturnInfo('Prices', d.priceIncludesVat ? 'Including VAT' : 'Excluding VAT'),
          if (d.withoutInvoice) const ReturnInfo('Invoice', 'Without invoice'),
          if (text(d.refProjectOutlet) case final v?) ReturnInfo('Project/Outlet', v),
          if (text(d.shippingAddress) case final v?) ReturnInfo('Ship To', v),
          if (text(d.reason) case final v?) ReturnInfo('Return Reason', v),
          if (text(d.refNo) case final v?) ReturnInfo('Return Ref. No', '$v${d.refDate == null ? '' : ' · ${orderDate(d.refDate!)}'}'),
          if (d.refAmount != null) ReturnInfo('Ref. Amount', plain(d.refAmount!)),
          if (text(d.requestNo) case final v?) ReturnInfo('Return Req. No', v),
          if (text(d.remarks) case final v?) ReturnInfo('Remarks', v),
          if (text(d.deleteReason) case final v?) ReturnInfo('Deleted because', v),
        ]),
      ),
      const SizedBox(height: 12),
      QuotationCard(
        title: 'Items · ${d.lines.length}',
        child: Column(children: [
          for (final (i, l) in d.lines.indexed)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(border: i == d.lines.length - 1 ? null : const Border(bottom: BorderSide(color: AppColors.line))),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: Text(l.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink))),
                  const SizedBox(width: 8),
                  Text(plain(l.amount), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                ]),
                const SizedBox(height: 2),
                Text(
                  [
                    l.code,
                    '${quotationQty(l.qty)} ${l.uom ?? ''} × ${plain(l.rate)}'.trim(),
                    if (l.vatPercent > 0) 'VAT ${quotationQty(l.vatPercent)}% (${plain(l.vatAmount)})',
                  ].join(' · '),
                  style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft),
                ),
                if (text(l.reason) case final v?) Text('Reason: $v', style: const TextStyle(fontSize: 12.5, color: AppColors.warning)),
                if (d.kind == 'MARKET' && (l.receivedQty != null || l.qcQty != null))
                  Text('Factory rec. ${quotationQty(l.receivedQty ?? 0)} · QC ${quotationQty(l.qcQty ?? 0)}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
              ]),
            ),
        ]),
      ),
      const SizedBox(height: 12),
      QuotationCard(
        title: 'Summary',
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              const Expanded(child: Text('Total Quantity:', style: TextStyle(fontSize: 14.5, color: AppColors.inkSoft))),
              Text(quotationQty(t.totalQty), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
            ]),
          ),
          amount('Item Total:', t.itemsTotal),
          if (t.vatAmount > 0) amount('Total VAT:', t.vatAmount),
          if (t.aitAmount > 0) amount('Total AIT:', t.aitAmount),
          if (t.discountAmount > 0) amount('Special Discount:', -t.discountAmount),
          const Divider(height: 14, color: AppColors.line),
          amount('Return Amount:', t.totalAmount, strong: true),
        ]),
      ),
      if (d.status == 'DRAFT') ...[
        const SizedBox(height: 12),
        Text(
          d.kind == 'MARKET'
              ? 'Waiting for approval on the website. Stock comes in after the factory receives it and QC passes it.'
              : 'Waiting for approval on the website. Stock comes back into the warehouse when it is approved.',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13, color: AppColors.inkMuted),
        ),
      ],
    ];
  }
}

class ReturnInfo extends StatelessWidget {
  const ReturnInfo(this.label, this.value, {super.key});
  final String label, value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 118, child: Text(label, style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted))),
          Expanded(child: Text(value, style: const TextStyle(fontSize: 14, color: AppColors.ink))),
        ]),
      );
}
