import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'bill_form_screen.dart';
import 'collection_api.dart';
import 'order_screen.dart' show orderDate;
import 'quotation_screen.dart';

const _dueColor = Color(0xFFB45309);

String _plain(double v) => taka(v).replaceFirst('৳ ', '');

/// Sales › Sales Collection: the Due List (each customer with what it still owes), a tap
/// for the customer's due invoices and bills, and "+ Bill" for Bill Create.
class CollectionListScreen extends StatefulWidget {
  const CollectionListScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => CollectionListScreen(auth: auth)));

  @override
  State<CollectionListScreen> createState() => _CollectionListScreenState();
}

class _CollectionListScreenState extends State<CollectionListScreen> {
  late final _api = SalesCollectionApi(widget.auth.db, userId: widget.auth.user!.id);
  final _search = TextEditingController();
  Timer? _debounce;
  SalesScope? _scope;
  List<DueCustomer>? _rows;
  String? _officeId;
  String? _error;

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
      final rows = await _api.dueList(scope, search: _search.text, officeId: _officeId);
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
    _debounce = Timer(const Duration(milliseconds: 300), _load);
  }

  Future<void> _pickOffice() async {
    final scope = _scope;
    if (scope == null) return;
    final picked = await showModalBottomSheet<(String?,)>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(8, 12, 8, 12), children: [
          const Padding(padding: EdgeInsets.fromLTRB(12, 0, 12, 8), child: Text('Office', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink))),
          for (final (id, name) in [(null, 'All offices'), for (final o in scope.offices) (o.id, o.name)])
            ListTile(
              title: Text(name),
              trailing: id == _officeId ? const Icon(Icons.check_rounded, color: AppColors.accent) : null,
              onTap: () => Navigator.pop(c, (id,)),
            ),
        ]),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _officeId = picked.$1;
      _rows = null;
    });
    await _load();
  }

  Future<void> _bill([DueCustomer? customer]) async {
    final scope = _scope;
    if (scope == null) return;
    if (!scope.may('create')) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('You do not have permission to create bills.')));
      return;
    }
    final saved = await BillFormScreen.open(context, api: _api, scope: scope, customer: customer == null ? null : (id: customer.customerId, label: '${customer.code} - ${customer.name}${customer.phone == null ? '' : ' (${customer.phone})'}'));
    if (saved == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${saved.number} created for ${taka(saved.total)}.')));
    setState(() => _rows = null);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final scope = _scope;
    final canCreate = scope?.may('create') ?? false;
    final rows = _rows;
    return Scaffold(
      floatingActionButton: canCreate ? SalesGradientFab(label: 'Bill', onPressed: _bill) : null,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Sales Collection'),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _search,
                      onChanged: _searchChanged,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: 'Search customers...',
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
                  if (scope != null && scope.offices.length > 1) ...[
                    const SizedBox(width: 10),
                    Material(
                      color: _officeId != null ? AppColors.accent : Colors.white.withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(16),
                      child: InkWell(
                        onTap: _pickOffice,
                        borderRadius: BorderRadius.circular(16),
                        child: SizedBox(width: 56, height: 56, child: Tooltip(message: 'Office', child: Icon(Icons.tune_rounded, color: _officeId != null ? Colors.white : AppColors.accent))),
                      ),
                    ),
                  ],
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
                            if (rows != null && rows.isNotEmpty) _TotalBar(rows: rows),
                            if (rows != null && rows.isEmpty)
                              QuotationEmpty(
                                icon: Icons.account_balance_wallet_rounded,
                                title: _search.text.isEmpty && _officeId == null ? 'No customer owes anything' : 'Nothing found',
                                text: _search.text.isEmpty && _officeId == null ? 'Customers with a due on their invoices appear here.' : 'Try another search or office.',
                              ),
                            for (final r in rows ?? const <DueCustomer>[]) ...[
                              _CustomerCard(
                                row: r,
                                onTap: () => CustomerDueScreen.open(context, api: _api, scope: scope!, customer: r, onBill: () => _bill(r)),
                              ),
                              const SizedBox(height: 10),
                            ],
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

class _TotalBar extends StatelessWidget {
  const _TotalBar({required this.rows});
  final List<DueCustomer> rows;

  @override
  Widget build(BuildContext context) {
    final due = round2(rows.fold(0.0, (s, r) => s + r.due));
    final overdue = round2(rows.fold(0.0, (s, r) => s + r.overdue));
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(children: [
        Expanded(child: Text('${rows.length} customer${rows.length == 1 ? '' : 's'} · overdue ${_plain(overdue)}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft))),
        Text('Due ${taka(due)}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _dueColor)),
      ]),
    );
  }
}

class _CustomerCard extends StatelessWidget {
  const _CustomerCard({required this.row, required this.onTap});
  final DueCustomer row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = row;
    return Material(
      color: Colors.white.withValues(alpha: 0.92),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
          decoration: BoxDecoration(gradient: LinearGradient(colors: [const Color(0xFFEFF4FF), Colors.white.withValues(alpha: 0)], stops: const [0, 0.45])),
          child: Row(children: [
            Container(width: 4, height: 34, decoration: BoxDecoration(color: const Color(0xFF60A5FA), borderRadius: BorderRadius.circular(4))),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: Text(r.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink))),
                  const SizedBox(width: 8),
                  Text(r.code, style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
                ]),
                const SizedBox(height: 3),
                Text(
                  [
                    if (r.phone != null && r.phone!.trim().isNotEmpty) r.phone!.trim(),
                    'total ${_plain(r.total)}',
                    'return ${_plain(r.returned)}',
                    if (r.collected > 0) 'paid ${_plain(r.collected)}',
                  ].join(' · '),
                  style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
                ),
                const SizedBox(height: 4),
                Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Expanded(child: Text(taka(r.due), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: _dueColor))),
                  if (r.overdue > 0) Text('overdue ${_plain(r.overdue)}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.danger)),
                ]),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// A customer's invoices with a due and its live bills.
class CustomerDueScreen extends StatefulWidget {
  const CustomerDueScreen({super.key, required this.api, required this.scope, required this.customer, required this.onBill});
  final SalesCollectionApi api;
  final SalesScope scope;
  final DueCustomer customer;
  final Future<void> Function() onBill;

  static Future<void> open(BuildContext context, {required SalesCollectionApi api, required SalesScope scope, required DueCustomer customer, required Future<void> Function() onBill}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => CustomerDueScreen(api: api, scope: scope, customer: customer, onBill: onBill)));

  @override
  State<CustomerDueScreen> createState() => _CustomerDueScreenState();
}

class _CustomerDueScreenState extends State<CustomerDueScreen> {
  List<DueInvoice>? _invoices;
  List<BillRow>? _bills;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final invoices = await widget.api.dueInvoices(widget.scope, customerId: widget.customer.customerId);
      final bills = await widget.api.bills(widget.scope, customerId: widget.customer.customerId);
      if (mounted) {
        setState(() {
          _invoices = invoices;
          _bills = bills;
        });
      }
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.customer;
    final invoices = _invoices, bills = _bills;
    final due = invoices == null ? c.due : round2(invoices.fold(0.0, (s, i) => s + i.due));
    return Scaffold(
      floatingActionButton: widget.scope.may('create')
          ? SalesGradientFab(
              label: 'Bill',
              onPressed: () async {
                await widget.onBill();
                if (mounted) _load();
              },
            )
          : null,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              QuotationHeader(title: c.name),
              Expanded(
                child: invoices == null && _error == null
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _load,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(16, 14, 16, 100 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
                            QuotationValueCard(total: due, label: 'Due'),
                            const SizedBox(height: 12),
                            QuotationCard(
                              title: 'Customer',
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                for (final (label, value) in [
                                  ('Code', c.code),
                                  ('Mobile', c.phone),
                                  ('Customer Group', c.customerGroup),
                                  ('Territory', c.territory),
                                  ('Sales Force', c.salesPerson),
                                  ('Total', _plain(c.total)),
                                  ('Returned', _plain(c.returned)),
                                  ('Collected', _plain(c.collected)),
                                  ('Overdue', _plain(c.overdue)),
                                ])
                                  if (value != null && value.trim().isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 3),
                                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                        SizedBox(width: 118, child: Text(label, style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted))),
                                        Expanded(child: Text(value, style: const TextStyle(fontSize: 14, color: AppColors.ink))),
                                      ]),
                                    ),
                              ]),
                            ),
                            if (invoices != null) ...[
                              const SizedBox(height: 12),
                              QuotationCard(
                                title: 'Due Invoices · ${invoices.length}',
                                child: invoices.isEmpty
                                    ? const Text('Nothing is due now.', style: TextStyle(color: AppColors.inkMuted))
                                    : Column(children: [for (final (i, d) in invoices.indexed) DueInvoiceTile(invoice: d, last: i == invoices.length - 1)]),
                              ),
                            ],
                            if (bills != null && bills.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              QuotationCard(
                                title: 'Bills · ${bills.length}',
                                child: Column(children: [
                                  for (final (i, b) in bills.indexed)
                                    Container(
                                      padding: const EdgeInsets.symmetric(vertical: 10),
                                      decoration: BoxDecoration(border: i == bills.length - 1 ? null : const Border(bottom: BorderSide(color: AppColors.line))),
                                      child: Row(children: [
                                        Expanded(
                                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                            Text(b.number, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                                            Text('${SalesCollectionApi.billTypeLabels[b.billType] ?? b.billType} · ${orderDate(b.date)} · ${b.invoices} invoice${b.invoices == 1 ? '' : 's'}',
                                                style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                                            Text('Bill ${_plain(b.billAmount)} · collected ${_plain(b.collected)}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                                          ]),
                                        ),
                                        Text(_plain(b.due), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: b.due > 0 ? _dueColor : AppColors.success)),
                                      ]),
                                    ),
                                ]),
                              ),
                            ],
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

class DueInvoiceTile extends StatelessWidget {
  const DueInvoiceTile({super.key, required this.invoice, required this.last});
  final DueInvoice invoice;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final d = invoice;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: AppColors.line))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(d.number, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
            Text('${orderDate(d.date)} · due ${orderDate(d.dueDate)}${d.billNumber == null ? '' : ' · ${d.billNumber}'}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
            Text('Total ${_plain(d.totalAmount)} · received ${_plain(d.received)}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
          ]),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(_plain(d.due), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: _dueColor)),
          if (d.overdueDays > 0) Text('${d.overdueDays} days late', style: const TextStyle(fontSize: 12, color: AppColors.danger)),
        ]),
      ]),
    );
  }
}
