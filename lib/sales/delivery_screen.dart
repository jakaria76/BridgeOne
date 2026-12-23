import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/theme.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'delivery_api.dart';
import 'delivery_form_screen.dart';
import 'order_api.dart' show SalesOrderApi;
import 'order_screen.dart';
import 'quotation_screen.dart';
import '../widgets/page_style.dart';

Color deliveryStatusColor(String confirmation) => confirmation == 'CONFIRMED' ? AppColors.success : AppColors.warning;

/// Sales › Sales Delivery: saved deliveries ("Direct Delivery") and the approved orders
/// waiting for delivery ("SO Based"), with "+ Delivery" for a direct delivery and a tap on
/// an order to deliver it.
class DeliveryListScreen extends StatefulWidget {
  const DeliveryListScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => DeliveryListScreen(auth: auth)));

  @override
  State<DeliveryListScreen> createState() => _DeliveryListScreenState();
}

typedef _Filter = ({String? officeId, DateTime? from, DateTime? to, String? type, String? confirmation});

class _DeliveryListScreenState extends State<DeliveryListScreen> {
  late final _api = SalesDeliveryApi(widget.auth.db, userId: widget.auth.user!.id);
  final _search = TextEditingController();
  Timer? _debounce;
  var _tab = 0;
  SalesScope? _scope;
  List<DeliveryRow>? _rows;
  List<ApprovedOrderRow>? _orders;
  _Filter _filter = (officeId: null, from: null, to: null, type: null, confirmation: null);
  String? _error;

  bool get _filtered => _filter.officeId != null || _filter.from != null || _filter.to != null || _filter.type != null || _filter.confirmation != null;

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
      if (_tab == 0) {
        final rows = await _api.list(scope, search: _search.text, officeId: f.officeId, from: f.from, to: f.to, type: f.type, confirmation: f.confirmation);
        if (mounted) {
          setState(() {
            _scope = scope;
            _rows = rows;
          });
        }
      } else {
        final orders = await _api.approvedOrders(scope, search: _search.text, officeId: f.officeId, from: f.from, to: f.to);
        if (mounted) {
          setState(() {
            _scope = scope;
            _orders = orders;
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
      builder: (_) => _FilterSheet(scope: scope, initial: _filter, today: _api.today, deliveries: _tab == 0),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _filter = picked;
      _rows = null;
      _orders = null;
    });
    await _load();
  }

  Future<void> _saved(({String id, String number, String challanNo})? saved) async {
    if (saved == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${saved.number} saved (challan ${saved.challanNo}).')));
    setState(() => _rows = null);
    await _load();
  }

  Future<void> _createDirect() async {
    final scope = _scope;
    if (scope == null) return;
    await _saved(await DeliveryFormScreen.open(context, api: _api, scope: scope));
  }

  Future<void> _deliverOrder(ApprovedOrderRow row) async {
    final scope = _scope;
    if (scope == null) return;
    if (!scope.may('create')) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('You do not have permission to create sales deliveries.')));
      return;
    }
    final saved = await DeliveryFormScreen.open(context, api: _api, scope: scope, orderId: row.id);
    if (saved == null || !mounted) return;
    setState(() => _orders = null);
    await _saved(saved);
  }

  @override
  Widget build(BuildContext context) {
    final canCreate = _scope?.may('create') ?? false;
    final loading = (_tab == 0 ? _rows == null : _orders == null) && _error == null;
    return Scaffold(
      floatingActionButton: canCreate && _tab == 0 ? SalesGradientFab(label: 'Delivery', onPressed: _createDirect) : null,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: PageCanvas(
          child: SafeArea(
            top: false,
            bottom: false,
            child: Column(children: [
              const PageHeader(title: 'Sales Delivery'),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                child: Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(18)),
                  child: Row(children: [
                    for (final (i, label) in const ['Direct Delivery', 'SO Based'].indexed)
                      Expanded(
                        child: GestureDetector(
                          onTap: () => _pickTab(i),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            height: 46,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(gradient: _tab == i ? quotationGradient : null, borderRadius: BorderRadius.circular(14)),
                            child: Text(label, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: _tab == i ? Colors.white : AppColors.inkSoft)),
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
                        hintText: _tab == 0 ? 'Search deliveries...' : 'Search orders...',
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
                            if (_tab == 0 && _rows != null) ..._deliveryCards(_rows!),
                            if (_tab == 1 && _orders != null) ..._orderCards(_orders!),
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

  List<Widget> _deliveryCards(List<DeliveryRow> rows) => [
        if (rows.isEmpty)
          QuotationEmpty(
            icon: Icons.local_shipping_rounded,
            title: _search.text.isEmpty && !_filtered ? 'No deliveries' : 'Nothing found',
            text: _search.text.isEmpty && !_filtered ? 'Deliveries you make appear here.' : 'Try another search or filter.',
          ),
        for (final r in rows) ...[
          _Card(
            title: r.challanNo ?? r.number,
            date: r.date,
            subtitle: [r.customer, if (r.contact != null && r.contact!.trim().isNotEmpty) r.contact!.trim(), if (r.orderNumber != null) r.orderNumber!].join(' · '),
            amount: r.total,
            status: r.confirmation == 'CONFIRMED' ? 'Confirmed' : 'Pending',
            color: deliveryStatusColor(r.confirmation),
            highlight: r.confirmation != 'CONFIRMED',
            onTap: () => DeliveryDetailScreen.open(context, api: _api, scope: _scope!, id: r.id, title: r.challanNo ?? r.number),
          ),
          const SizedBox(height: 10),
        ],
      ];

  List<Widget> _orderCards(List<ApprovedOrderRow> rows) => [
        if (rows.isEmpty)
          QuotationEmpty(
            icon: Icons.assignment_turned_in_rounded,
            title: _search.text.isEmpty && !_filtered ? 'No orders to deliver' : 'Nothing found',
            text: _search.text.isEmpty && !_filtered ? 'Approved sales orders waiting for delivery appear here.' : 'Try another search or filter.',
          ),
        for (final r in rows) ...[
          _Card(
            title: r.number,
            date: r.date,
            subtitle: '${r.customer} · Qty ${quotationQty(r.qty)} · delivered ${quotationQty(r.delivered)}',
            amount: r.total,
            status: r.status,
            color: r.delivered > 0 ? AppColors.teal : AppColors.success,
            highlight: false,
            onTap: () => _deliverOrder(r),
          ),
          const SizedBox(height: 10),
        ],
      ];
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.date, required this.subtitle, required this.amount, required this.status, required this.color, required this.highlight, required this.onTap});
  final String title, subtitle, status;
  final DateTime date;
  final double amount;
  final Color color;
  final bool highlight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [highlight ? const Color(0xFFFFF1DC) : const Color(0xFFEFF4FF), Colors.white.withValues(alpha: 0)], stops: const [0, 0.45]),
            ),
            child: Row(children: [
              Container(width: 4, height: 34, decoration: BoxDecoration(color: highlight ? AppColors.warning : const Color(0xFF60A5FA), borderRadius: BorderRadius.circular(4))),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text(title, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink))),
                    Text(orderDate(date), style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
                  ]),
                  const SizedBox(height: 3),
                  Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
                  const SizedBox(height: 5),
                  Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Expanded(child: Text(taka(amount), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
                    Text(status, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color)),
                  ]),
                ]),
              ),
            ]),
          ),
        ),
      );
}

/// Office, From, To, and for deliveries Type and Status; Reset and View.
class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.scope, required this.initial, required this.today, required this.deliveries});
  final SalesScope scope;
  final _Filter initial;
  final DateTime today;
  final bool deliveries;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late String? _office = widget.initial.officeId, _type = widget.initial.type, _confirmation = widget.initial.confirmation;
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
        if (widget.deliveries) ...[
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: dropdown('Type', _type, [(null, 'All'), ('DIRECT', 'Direct'), ('SALES_ORDER', 'Sales Order'), ('EXCHANGE', 'Exchange')], (v) => setState(() => _type = v))),
            const SizedBox(width: 10),
            Expanded(child: dropdown('Status', _confirmation, const [(null, 'All'), ('PENDING', 'Pending'), ('CONFIRMED', 'Confirmed')], (v) => setState(() => _confirmation = v))),
          ]),
        ],
        const SizedBox(height: 18),
        Row(children: [
          Expanded(
            child: OutlinedButton(
              onPressed: () => Navigator.of(context).pop<_Filter>((officeId: null, from: null, to: null, type: null, confirmation: null)),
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
                Navigator.of(context).pop<_Filter>((officeId: _office, from: _from, to: _to, type: _type, confirmation: _confirmation));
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

/// One delivery: customer, references, items, totals and what is still due.
class DeliveryDetailScreen extends StatefulWidget {
  const DeliveryDetailScreen({super.key, required this.api, required this.scope, required this.id, required this.title});
  final SalesDeliveryApi api;
  final SalesScope scope;
  final String id, title;

  static Future<void> open(BuildContext context, {required SalesDeliveryApi api, required SalesScope scope, required String id, required String title}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => DeliveryDetailScreen(api: api, scope: scope, id: id, title: title)));

  @override
  State<DeliveryDetailScreen> createState() => _DeliveryDetailScreenState();
}

class _DeliveryDetailScreenState extends State<DeliveryDetailScreen> {
  DeliveryDetail? _data;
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
          if (data == null) _error = 'This delivery was not found, or you may not see it.';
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
        child: PageCanvas(
          child: SafeArea(
            top: false,
            bottom: false,
            child: Column(children: [
              PageHeader(
                title: widget.title,
                trailing: d == null
                    ? null
                    : Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: Text(d.confirmation == 'CONFIRMED' ? 'Confirmed' : 'Pending', style: TextStyle(fontWeight: FontWeight.w700, color: deliveryStatusColor(d.confirmation))),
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

  List<Widget> _body(DeliveryDetail d) {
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
      QuotationValueCard(total: t.salesTotal, label: 'Sales Total'),
      const SizedBox(height: 12),
      QuotationCard(
        title: 'Delivery',
        child: Column(children: [
          _Info('Invoice', d.number),
          if (text(d.challanNo) case final v?) _Info('Challan', v),
          if (text(d.vatChallanNo) case final v?) _Info('VAT Challan', v),
          _Info('Type', SalesDeliveryApi.typeLabels[d.type] ?? d.type),
          if (text(d.orderNumber) case final v?) _Info('Sales Order', v),
          _Info('Customer', '${d.customerCode} - ${d.customer}'),
          if (text(d.customerPhone) case final v?) _Info('Phone', v),
          _Info('Office', d.office),
          if (text(d.warehouse) case final v?) _Info('Warehouse', v),
          if (text(d.salesPerson) case final v?) _Info('Sales Force', v),
          _Info('Delivery Date', '${orderDate(d.date)}${d.deliveryTime == null ? '' : ' · ${d.deliveryTime}'}'),
          _Info('Due Date', orderDate(d.dueDate)),
          _Info('Payment', SalesOrderApi.paymentMethodLabels[d.paymentMethod] ?? d.paymentMethod),
          _Info('Prices', d.priceIncludesVat ? 'Including VAT' : 'Excluding VAT'),
          if (d.salesType != 'SALES') _Info('Sales Type', SalesOrderApi.orderTypeLabels[d.salesType] ?? d.salesType),
          if (text(d.refProjectOutlet) case final v?) _Info('Project', v),
          if (text(d.contactPerson) case final v?) _Info('Contact To', v),
          if (text(d.shippingAddress) case final v?) _Info('Ship To', v),
          if (text(d.refCustomerPo) case final v?) _Info('Customer PO', '$v${d.refCustomerPoDate == null ? '' : ' · ${orderDate(d.refCustomerPoDate!)}'}'),
          if (text(d.refInvoice) case final v?) _Info('Ref Invoice', v),
          if (text(d.referredBy) case final v?) _Info('Referred By', v),
          if (text(d.buyer) case final v?) _Info('Buyer', v),
          if (text(d.vehicle) case final v?) _Info('Vehicle', v),
          if (text(d.driver) case final v?) _Info('Driver', v),
          if (text(d.securityCode) case final v?) _Info('Security Code', v),
          if (text(d.transporter) case final v?) _Info('Transporter', v),
          if (text(d.remarks) case final v?) _Info('Remarks', v),
        ]),
      ),
      const SizedBox(height: 12),
      QuotationCard(
        title: 'Items · ${d.lines.length}',
        child: Column(children: [
          for (final (i, l) in d.lines.indexed)
            QuotationLineTile(
              name: l.name,
              code: l.code,
              qty: l.qty,
              uom: l.uom,
              rate: l.rate,
              discountPercent: l.discountPercent,
              vatPercent: l.vatPercent,
              aitPercent: l.aitPercent,
              amount: l.amount,
              free: l.discountPercent >= 100,
              note: l.altUom != null && l.altUomFactor != null && l.altUomFactor! > 0 ? '${quotationQty(round2(l.qty / l.altUomFactor!))} ${l.altUom}' : null,
              last: i == d.lines.length - 1,
            ),
        ]),
      ),
      const SizedBox(height: 12),
      QuotationCard(
        title: 'Totals',
        child: Column(children: [
          amount('Item Total (after discount):', t.itemsTotal),
          amount('Total VAT:', t.vatAmount),
          amount('Total AIT:', t.aitAmount),
          if (t.discountAmount > 0) amount('Extra Discount:', -t.discountAmount),
          if (t.deliveryCharge > 0) amount('Delivery Charge:', t.deliveryCharge),
          if (t.unloadingCharge > 0) amount('Unloading Charge:', t.unloadingCharge),
          const Divider(height: 14, color: AppColors.line),
          amount('Sales Total:', t.salesTotal, strong: true),
          amount('Paid:', d.paid),
          if (d.returned > 0) amount('Returned:', d.returned),
          amount('Due:', d.pending, strong: true),
        ]),
      ),
      if (text(d.terms) case final v?) ...[
        const SizedBox(height: 12),
        QuotationCard(title: 'Terms & Conditions', child: Text(v, style: const TextStyle(fontSize: 14, height: 1.45, color: AppColors.inkSoft))),
      ],
    ];
  }
}

class _Info extends StatelessWidget {
  const _Info(this.label, this.value);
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
