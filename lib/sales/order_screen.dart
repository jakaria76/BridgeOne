import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/theme.dart';
import '../profile/profile_photo.dart' show ProfilePhotos;
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'order_api.dart';
import 'order_form_screen.dart';
import 'quotation_form_screen.dart' show SalesPrimaryButton;
import 'quotation_screen.dart';
import '../widgets/page_style.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// Dec 05, 2026.
String orderDate(DateTime d) => '${_months[d.month - 1]} ${d.day.toString().padLeft(2, '0')}, ${d.year}';

Color orderStatusColor(String viewStatus) => switch (viewStatus) {
      'PENDING' => AppColors.orange,
      'IN_REVIEW' => AppColors.violet,
      'IN_PROGRESS' => AppColors.accent,
      'APPROVED_OPEN' => AppColors.teal,
      'APPROVED_PARTIAL' => AppColors.teal,
      'DELIVERED' => AppColors.success,
      'REJECTED' => AppColors.danger,
      _ => AppColors.inkMuted,
    };

/// The list's status label in its colour.
class OrderStatusPill extends StatelessWidget {
  const OrderStatusPill(this.viewStatus, {super.key});
  final String viewStatus;

  @override
  Widget build(BuildContext context) {
    final color = orderStatusColor(viewStatus);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
      child: Text(SalesOrderApi.viewStatusLabels[viewStatus] ?? viewStatus, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color)),
    );
  }
}

/// Sales › Sales Order: the orders this login may see, searchable and filterable, with
/// "+ Order" to place a new one.
class OrderListScreen extends StatefulWidget {
  const OrderListScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => OrderListScreen(auth: auth)));

  @override
  State<OrderListScreen> createState() => _OrderListScreenState();
}

/// What the filter sheet chose.
typedef _Filter = ({String? officeId, DateTime? from, DateTime? to, String? status});

class _OrderListScreenState extends State<OrderListScreen> {
  late final _api = SalesOrderApi(widget.auth.db, userId: widget.auth.user!.id, store: ProfilePhotos.store);
  final _search = TextEditingController();
  Timer? _debounce;
  SalesScope? _scope;
  List<OrderRow>? _rows;
  _Filter _filter = (officeId: null, from: null, to: null, status: null);
  String? _error;

  bool get _filtered => _filter.officeId != null || _filter.from != null || _filter.to != null || _filter.status != null;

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
      final rows = await _api.list(scope, search: _search.text, officeId: _filter.officeId, from: _filter.from, to: _filter.to);
      if (mounted) {
        setState(() {
          _scope = scope;
          _rows = rows;
        });
      }
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _searchChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _load);
  }

  Future<void> _openFilter() async {
    final scope = _scope;
    if (scope == null) return;
    final picked = await showModalBottomSheet<_Filter>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _FilterSheet(scope: scope, initial: _filter, today: _api.today),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _filter = picked;
      _rows = null;
    });
    await _load();
  }

  Future<void> _create() async {
    final scope = _scope;
    if (scope == null) return;
    final saved = await OrderFormScreen.open(context, api: _api, scope: scope);
    if (saved == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Sales order ${saved.number} placed. It waits in Multilayer Approval.')));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final all = _rows;
    final rows = all == null || _filter.status == null ? all : [for (final r in all) if (r.viewStatus == _filter.status) r];
    final canCreate = _scope?.may('create') ?? false;
    return Scaffold(
      floatingActionButton: canCreate ? SalesGradientFab(label: 'Order', onPressed: _create) : null,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: PageCanvas(
          child: SafeArea(
            top: false,
            bottom: false,
            child: Column(children: [
              const PageHeader(title: 'Sales Order'),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _search,
                      onChanged: _searchChanged,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: 'Search sales orders...',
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
                      child: SizedBox(
                        width: 56,
                        height: 56,
                        child: Tooltip(message: 'Filter', child: Icon(Icons.tune_rounded, color: _filtered ? Colors.white : AppColors.inkSoft)),
                      ),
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
                          padding: EdgeInsets.fromLTRB(16, 8, 16, 100 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
                            if (rows != null && rows.isEmpty)
                              QuotationEmpty(
                                icon: Icons.receipt_long_rounded,
                                title: _search.text.isEmpty && !_filtered ? 'No sales orders' : 'Nothing found',
                                text: _search.text.isEmpty && !_filtered ? 'Orders you place for a customer appear here.' : 'Try another search or filter.',
                              ),
                            if (rows != null)
                              for (final r in rows) ...[
                                _OrderCard(
                                  row: r,
                                  onTap: () async {
                                    if (await OrderDetailScreen.open(context, api: _api, scope: _scope!, id: r.id, number: r.number) && mounted) await _load();
                                  },
                                ),
                                const SizedBox(height: 10),
                              ],
                            if (all != null && all.length >= SalesOrderApi.listLimit)
                              const Padding(
                                padding: EdgeInsets.all(8),
                                child: Text('Showing the latest ${SalesOrderApi.listLimit}. Search or filter to find older ones.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.inkMuted)),
                              ),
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

class _OrderCard extends StatelessWidget {
  const _OrderCard({required this.row, required this.onTap});
  final OrderRow row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = orderStatusColor(row.viewStatus);
    final pending = row.viewStatus == 'PENDING';
    return Material(
      color: pending ? const Color(0xFFFFF4EA) : Colors.white.withValues(alpha: 0.92),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: pending ? Border.all(color: AppColors.orange.withValues(alpha: 0.45)) : Border(left: BorderSide(color: color, width: 3)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(row.number, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink))),
              Text(orderDate(row.date), style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
            ]),
            const SizedBox(height: 6),
            Text(
              [row.customer, ?row.salesPerson].join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14.5, color: AppColors.inkSoft),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: Text(taka(row.total), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink))),
              if (row.holdReason == 'CREDIT_LIMIT_EXCEEDED' || row.holdReason == 'OVERDUE_BALANCE')
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Tooltip(message: SalesOrderApi.holdReasonLabels[row.holdReason]!, child: const Icon(Icons.pan_tool_rounded, size: 17, color: AppColors.danger)),
                ),
              OrderStatusPill(row.viewStatus),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// Office, From, To and Status, with Reset and View.
class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.scope, required this.initial, required this.today});
  final SalesScope scope;
  final _Filter initial;
  final DateTime today;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late String? _office = widget.initial.officeId;
  late DateTime? _from = widget.initial.from, _to = widget.initial.to;
  late String? _status = widget.initial.status;

  Future<void> _pick(bool from) async {
    final initial = (from ? _from : _to) ?? widget.today;
    final picked = await showDatePicker(context: context, initialDate: initial, firstDate: DateTime(2020), lastDate: DateTime(widget.today.year + 2), helpText: from ? 'From' : 'To');
    if (picked == null) return;
    setState(() => from ? _from = picked : _to = picked);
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
          child: InputDecorator(
            decoration: deco.copyWith(labelText: label, suffixIcon: const Icon(Icons.calendar_month_rounded)),
            child: Text(v == null ? 'Any' : orderDate(v), style: const TextStyle(fontSize: 15)),
          ),
        );
    return Padding(
      padding: EdgeInsets.fromLTRB(18, 10, 18, 18 + MediaQuery.paddingOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(4)))),
        const SizedBox(height: 14),
        const Text('Filter', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
        const SizedBox(height: 14),
        if (widget.scope.offices.length > 1) ...[
          DropdownButtonFormField<String?>(
            initialValue: _office,
            isExpanded: true,
            decoration: deco.copyWith(labelText: 'Office'),
            items: [const DropdownMenuItem<String?>(value: null, child: Text('All offices')), for (final o in widget.scope.offices) DropdownMenuItem<String?>(value: o.id, child: Text(o.name, overflow: TextOverflow.ellipsis))],
            onChanged: (v) => setState(() => _office = v),
          ),
          const SizedBox(height: 12),
        ],
        Row(children: [Expanded(child: date('From', _from, true)), const SizedBox(width: 10), Expanded(child: date('To', _to, false))]),
        const SizedBox(height: 12),
        DropdownButtonFormField<String?>(
          initialValue: _status,
          isExpanded: true,
          decoration: deco.copyWith(labelText: 'Status'),
          items: [const DropdownMenuItem<String?>(value: null, child: Text('All')), for (final e in SalesOrderApi.viewStatusLabels.entries) DropdownMenuItem<String?>(value: e.key, child: Text(e.value))],
          onChanged: (v) => setState(() => _status = v),
        ),
        const SizedBox(height: 18),
        Row(children: [
          Expanded(
            child: OutlinedButton(
              onPressed: () => Navigator.of(context).pop<_Filter>((officeId: null, from: null, to: null, status: null)),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
              child: const Text('Reset'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton(
              onPressed: () {
                if (_from != null && _to != null && _to!.isBefore(_from!)) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('To date cannot be before From date.')));
                  return;
                }
                Navigator.of(context).pop<_Filter>((officeId: _office, from: _from, to: _to, status: _status));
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

/// One sales order: customer and terms, items, totals and its history.
class OrderDetailScreen extends StatefulWidget {
  const OrderDetailScreen({super.key, required this.api, required this.scope, required this.id, required this.number});
  final SalesOrderApi api;
  final SalesScope scope;
  final String id, number;

  /// True when the order was edited there.
  static Future<bool> open(BuildContext context, {required SalesOrderApi api, required SalesScope scope, required String id, required String number}) async =>
      await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => OrderDetailScreen(api: api, scope: scope, id: id, number: number))) ?? false;

  @override
  State<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends State<OrderDetailScreen> {
  OrderDetail? _data;
  String? _error;
  var _loaded = false, _edited = false;

  bool get _canEdit => _data != null && SalesOrderApi.editableStatuses.contains(_data!.status) && widget.scope.may('edit');

  Future<void> _editOrder() async {
    final saved = await OrderFormScreen.open(context, api: widget.api, scope: widget.scope, editId: widget.id);
    if (saved == null || !mounted) return;
    _edited = true;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Sales order ${saved.number} saved. Multilayer Approval starts over.')));
    await _load();
  }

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
          if (data == null) _error = 'This sales order was not found, or you may not see it.';
        });
      }
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_edited);
      },
      child: Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: PageCanvas(
          child: SafeArea(
            top: false,
            bottom: false,
            child: Column(children: [
              PageHeader(title: widget.number, trailing: d == null ? null : Padding(padding: const EdgeInsets.only(right: 8), child: OrderStatusPill(d.viewStatus))),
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
              if (_canEdit)
                Container(
                  padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + MediaQuery.paddingOf(context).bottom),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), border: const Border(top: BorderSide(color: Colors.white))),
                  child: SalesPrimaryButton(key: const Key('order-edit'), label: 'Edit order', icon: Icons.edit_rounded, onPressed: _editOrder),
                ),
            ]),
          ),
        ),
      ),
      ),
    );
  }

  List<Widget> _body(OrderDetail d) {
    final t = d.totals;
    final held = d.holdReason == 'CREDIT_LIMIT_EXCEEDED' || d.holdReason == 'OVERDUE_BALANCE';
    String? text(String? v) => v == null || v.trim().isEmpty ? null : v.trim();
    return [
      QuotationValueCard(total: t.salesTotal, label: 'Sales Total'),
      if (held) ...[
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: AppColors.danger.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.danger.withValues(alpha: 0.2))),
          child: Row(children: [
            const Icon(Icons.pan_tool_rounded, size: 18, color: AppColors.danger),
            const SizedBox(width: 10),
            Expanded(child: Text('On hold: ${SalesOrderApi.holdReasonLabels[d.holdReason]}', style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w600))),
          ]),
        ),
      ],
      const SizedBox(height: 12),
      QuotationCard(
        title: 'Customer',
        child: Column(children: [
          _Info('Customer', '${d.customerCode} - ${d.customer}'),
          if (text(d.customerPhone) case final v?) _Info('Phone', v),
          _Info('Office', d.office),
          if (text(d.salesPerson) case final v?) _Info('Sales Force', v),
          _Info('Create Date', orderDate(d.date)),
          _Info('Exp. Delivery', orderDate(d.deliveryDate)),
          _Info('Order Type', SalesOrderApi.orderTypeLabels[d.orderType] ?? d.orderType),
          _Info('Payment', SalesOrderApi.paymentMethodLabels[d.paymentMethod] ?? d.paymentMethod),
          if (d.paymentTermDays > 0) _Info('Payment Term', '${d.paymentTermDays} days'),
          if (text(d.priceList) case final v?) _Info('Price Type', v),
          _Info('Prices', d.priceIncludesVat ? 'Including VAT' : 'Excluding VAT'),
          if (text(d.quotation) case final v?) _Info('Quotation', v),
          if (text(d.shippingAddress) case final v?) _Info('Ship To', v),
          if (text(d.contactPerson) case final v?) _Info('Contact To', v),
          if (text(d.referredBy) case final v?) _Info('Referred By', v),
          if (text(d.refCustomerPo) case final v?) _Info('Customer PO', v),
          if (text(d.refInvoice) case final v?) _Info('Ref Invoice', v),
          if (text(d.refProjectOutlet) case final v?) _Info('Project/Outlet', v),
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
              amount: l.total,
              free: l.discountPercent >= 100,
              note: [
                if (l.altUom != null && l.altUomFactor != null && l.altUomFactor! > 0) '${quotationQty(l.qty / l.altUomFactor!)} ${l.altUom}',
                if (l.delivered > 0) 'Delivered ${quotationQty(l.delivered)} ${l.uom}',
              ].join(' · ').let((s) => s.isEmpty ? null : s),
              last: i == d.lines.length - 1,
            ),
        ]),
      ),
      const SizedBox(height: 12),
      QuotationCard(title: 'Totals', child: OrderTotalsTable(totals: t)),
      if (text(d.terms) case final v?) ...[
        const SizedBox(height: 12),
        QuotationCard(title: 'Terms & Conditions', child: Text(v, style: const TextStyle(fontSize: 14, height: 1.45, color: AppColors.inkSoft))),
      ],
      if (d.events.isNotEmpty) ...[
        const SizedBox(height: 12),
        QuotationCard(
          title: 'History',
          child: Column(children: [
            for (final e in d.events)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Padding(padding: EdgeInsets.only(top: 4), child: Icon(Icons.circle, size: 9, color: AppColors.accent)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(
                        '${e.action[0]}${e.action.substring(1).toLowerCase().replaceAll('_', ' ')}${e.actor == null ? '' : ' · ${e.actor}'}',
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.ink),
                      ),
                      Text('${orderDate(e.at)} ${e.at.hour.toString().padLeft(2, '0')}:${e.at.minute.toString().padLeft(2, '0')}', style: const TextStyle(fontSize: 12, color: AppColors.inkMuted)),
                      if (text(e.remarks) case final v?) Text(v, style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
                    ]),
                  ),
                ]),
              ),
          ]),
        ),
      ],
    ];
  }
}

extension<T> on T {
  R let<R>(R Function(T) fn) => fn(this);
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

/// Item Total, VAT, AIT, Discount, Delivery and Unloading Charge, and Sales Total.
class OrderTotalsTable extends StatelessWidget {
  const OrderTotalsTable({super.key, required this.totals});
  final OrderTotals totals;

  @override
  Widget build(BuildContext context) {
    final t = totals;
    Widget row(String label, double v, {bool strong = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Expanded(child: Text(label, style: TextStyle(fontSize: strong ? 15.5 : 14.5, fontWeight: strong ? FontWeight.w700 : FontWeight.w400, color: strong ? AppColors.ink : AppColors.inkSoft))),
            Text(taka(v).replaceFirst('৳ ', ''), style: TextStyle(fontSize: strong ? 16 : 14.5, fontWeight: FontWeight.w700, color: AppColors.ink, fontFeatures: const [FontFeature.tabularFigures()])),
          ]),
        );
    return Column(children: [
      row('Item Total (after discount):', t.itemsTotal),
      row('Total VAT:', t.vatAmount),
      row('Total AIT:', t.aitAmount),
      if (t.discountAmount > 0) row('Extra Discount:', -t.discountAmount),
      if (t.deliveryCharge > 0) row('Delivery Charge:', t.deliveryCharge),
      if (t.unloadingCharge > 0) row('Unloading Charge:', t.unloadingCharge),
      const Divider(height: 14, color: AppColors.line),
      row('Sales Total:', t.salesTotal, strong: true),
    ]);
  }
}
