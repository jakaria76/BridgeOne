import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/app_icons.dart';
import '../core/theme.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'bill_form_screen.dart';
import 'collection_api.dart';
import 'due_collection_form_screen.dart';
import 'quotation_form_screen.dart' show salesFieldDecoration;
import 'order_screen.dart' show orderDate;
import 'quotation_screen.dart';
import '../widgets/page_style.dart';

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
  List<CollectionRow>? _collected;
  var _tab = 0;
  var _cancelled = false;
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
      final tab = _tab;
      if (tab == 0) {
        final rows = await _api.dueList(scope, search: _search.text, officeId: _officeId);
        if (mounted && _tab == tab) {
          setState(() {
            _scope = scope;
            _rows = rows;
          });
        }
      } else {
        final rows = await _api.collections(scope, search: _search.text, officeId: _officeId, cancelled: _cancelled);
        if (mounted && _tab == tab) {
          setState(() {
            _scope = scope;
            _collected = rows;
          });
        }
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
      _collected = null;
    });
    await _load();
  }

  void _switch(int tab) {
    if (tab == _tab) return;
    setState(() {
      _tab = tab;
      _error = null;
    });
    _load();
  }

  /// Due Collection: money received against invoices (a customer's, or a bill's).
  Future<void> _collect({DueCustomer? customer, BillRow? bill}) async {
    final scope = _scope;
    if (scope == null) return;
    if (!scope.may('create')) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('You do not have permission to collect.')));
      return;
    }
    final saved = await DueCollectionFormScreen.open(
      context,
      api: _api,
      scope: scope,
      customer: customer == null ? null : (id: customer.customerId, label: '${customer.code} - ${customer.name}${customer.phone == null ? '' : ' (${customer.phone})'}'),
      bill: bill,
    );
    if (saved == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Money receipt ${saved.map((s) => s.number).join(', ')} saved.')));
    setState(() {
      _rows = null;
      _collected = null;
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
    final collected = _collected;
    final loading = _tab == 0 ? rows == null : collected == null;
    return Scaffold(
      floatingActionButton: canCreate ? SalesGradientFab(label: 'Collect', onPressed: _collect) : null,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: PageCanvas(
          child: SafeArea(
            top: false,
            bottom: false,
            child: Column(children: [
              PageHeader(
                title: 'Sales Collection',
                trailing: canCreate ? IconButton(tooltip: 'Create Bill', onPressed: _bill, icon: const AppIcon('Create Bill', fallback: Icons.receipt_long_rounded, size: 32)) : null,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(16)),
                  child: Row(children: [
                    for (final (i, name) in const [(0, 'Due List'), (1, 'Collected')])
                      Expanded(
                        child: Material(
                          color: _tab == i ? AppColors.accent : Colors.transparent,
                          borderRadius: BorderRadius.circular(12),
                          child: InkWell(
                            onTap: () => _switch(i),
                            borderRadius: BorderRadius.circular(12),
                            child: SizedBox(
                              height: 42,
                              child: Center(child: Text(name, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: _tab == i ? Colors.white : AppColors.inkSoft))),
                            ),
                          ),
                        ),
                      ),
                  ]),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _search,
                      onChanged: _searchChanged,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: _tab == 0 ? 'Search customers...' : 'Search receipts...',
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
                child: loading && _error == null
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _load,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(16, 8, 16, 100 + MediaQuery.paddingOf(context).bottom),
                          children: _tab == 1 ? _collectedList(collected) : [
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
                                onTap: () => CustomerDueScreen.open(
                                  context,
                                  api: _api,
                                  scope: scope!,
                                  customer: r,
                                  onBill: () => _bill(r),
                                  onCollect: (bill) => _collect(customer: r, bill: bill),
                                ),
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

extension on _CollectionListScreenState {
  /// Collected Invoice: money receipts on invoices, with "Cancelled" to see the cancelled ones.
  List<Widget> _collectedList(List<CollectionRow>? rows) {
    final total = round2((rows ?? const <CollectionRow>[]).fold(0.0, (s, r) => s + r.amount));
    return [
      if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(children: [
          Expanded(
            child: Text(
              rows == null ? '' : '${rows.length} receipt${rows.length == 1 ? '' : 's'}',
              style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
            ),
          ),
          if (rows != null && rows.isNotEmpty) Text(taka(total), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _cancelled ? AppColors.danger : AppColors.success)),
          const SizedBox(width: 8),
          FilterChip(
            label: const Text('Cancelled'),
            selected: _cancelled,
            onSelected: (v) {
              // ignore: invalid_use_of_protected_member
              setState(() {
                _cancelled = v;
                _collected = null;
              });
              _load();
            },
          ),
        ]),
      ),
      if (rows != null && rows.isEmpty)
        QuotationEmpty(
          icon: Icons.payments_rounded,
          title: _search.text.isEmpty ? (_cancelled ? 'No cancelled receipt' : 'No collection yet') : 'Nothing found',
          text: _search.text.isEmpty ? 'Money received on invoices appears here.' : 'Try another search or office.',
        ),
      for (final r in rows ?? const <CollectionRow>[]) ...[
        _CollectionCard(
          row: r,
          onTap: () async {
            final changed = await CollectionDetailScreen.open(context, api: _api, scope: _scope!, id: r.id);
            if (changed == true && mounted) _load();
          },
        ),
        const SizedBox(height: 10),
      ],
    ];
  }
}

class _CollectionCard extends StatelessWidget {
  const _CollectionCard({required this.row, required this.onTap});
  final CollectionRow row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = row;
    final cancelled = r.status == 'CANCELLED';
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
          child: Row(children: [
            Container(width: 4, height: 34, decoration: BoxDecoration(color: cancelled ? AppColors.danger : AppColors.success, borderRadius: BorderRadius.circular(4))),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(r.number, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink))),
                  Text(orderDate(r.date), style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
                ]),
                const SizedBox(height: 2),
                Text('${r.customerCode} - ${r.customer}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, color: AppColors.ink)),
                Text(
                  [
                    SalesCollectionApi.methodLabels[r.method] ?? r.method,
                    if ((r.bankName ?? '').trim().isNotEmpty) r.bankName!.trim(),
                    '${r.invoices} invoice${r.invoices == 1 ? '' : 's'}',
                    if (r.onDelivery) 'on delivery',
                    if ((r.salesPerson ?? '').isNotEmpty) r.salesPerson!,
                  ].join(' · '),
                  style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft),
                ),
                const SizedBox(height: 3),
                Text(taka(r.amount), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: cancelled ? AppColors.danger : AppColors.success, decoration: cancelled ? TextDecoration.lineThrough : null)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// One money receipt: how it came, the invoices it paid and its bank deductions; Cancel with
/// the Approve permission. Returns true when it was cancelled.
class CollectionDetailScreen extends StatefulWidget {
  const CollectionDetailScreen({super.key, required this.api, required this.scope, required this.id});
  final SalesCollectionApi api;
  final SalesScope scope;
  final String id;

  static Future<bool?> open(BuildContext context, {required SalesCollectionApi api, required SalesScope scope, required String id}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => CollectionDetailScreen(api: api, scope: scope, id: id)));

  @override
  State<CollectionDetailScreen> createState() => _CollectionDetailScreenState();
}

class _CollectionDetailScreenState extends State<CollectionDetailScreen> {
  CollectionDetail? _c;
  String? _error;
  var _loaded = false;
  var _changed = false;
  var _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final c = await widget.api.collection(widget.scope, widget.id);
      if (mounted) {
        setState(() {
          _c = c;
          _loaded = true;
        });
      }
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _cancel(CollectionDetail c) async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Cancel ${c.number}?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${taka(c.amount)} comes off the invoices it paid; they are due again.', style: const TextStyle(color: AppColors.inkSoft)),
          const SizedBox(height: 12),
          TextField(key: const Key('cancel-reason'), controller: reason, maxLength: 500, minLines: 1, maxLines: 3, decoration: salesFieldDecoration('Reason', required: true).copyWith(counterText: '')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Cancel receipt', style: TextStyle(color: AppColors.danger))),
        ],
      ),
    );
    final why = reason.text;
    reason.dispose();
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.api.cancelCollection(widget.scope, c, why);
      _changed = true;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${c.number} is cancelled.')));
      await _load();
    } on SalesException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    String? text(String? v) => v == null || v.trim().isEmpty ? null : v.trim();
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.dark,
          child: PageCanvas(
            child: SafeArea(
              top: false,
              bottom: false,
              child: Column(children: [
                PageHeader(title: c?.number ?? 'Money Receipt', onBack: () => Navigator.of(context).pop(_changed)),
                Expanded(
                  child: !_loaded
                      ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                      : c == null
                          ? const Padding(padding: EdgeInsets.all(16), child: QuotationEmpty(icon: Icons.search_off_rounded, title: 'Not found', text: 'This receipt is not in your offices or sales area.'))
                          : ListView(
                              padding: EdgeInsets.fromLTRB(16, 14, 16, 24 + MediaQuery.paddingOf(context).bottom),
                              children: [
                                QuotationValueCard(total: c.amount, label: c.status == 'CANCELLED' ? 'Cancelled' : 'Collected'),
                                const SizedBox(height: 12),
                                QuotationCard(
                                  title: 'Money Receipt',
                                  child: Column(children: [
                                    for (final (label, value) in [
                                      ('Receipt', c.number),
                                      ('Date', orderDate(c.date)),
                                      ('Customer', '${c.customerCode} - ${c.customer}'),
                                      ('Mobile', text(c.customerPhone)),
                                      ('Office', text(c.office)),
                                      ('Type', SalesCollectionApi.methodLabels[c.method] ?? c.method),
                                      ('Cash Type', text(c.cashType)),
                                      ('Bank / Wallet', text(c.bankName)),
                                      (c.method == 'CHEQUE' ? 'Cheque No' : 'Reference', text(c.reference)),
                                      ('Money Receipt No', text(c.moneyReceiptNo)),
                                      ('Collect By', text(c.salesPerson)),
                                      ('Adjust With GL', text(c.adjustAccount)),
                                      ('Remarks', text(c.remarks)),
                                      if (c.onDelivery) ('Note', 'Collected on a delivery'),
                                      if (c.status == 'CANCELLED') ('Cancel Reason', text(c.cancelReason) ?? '-'),
                                    ])
                                      if (value != null)
                                        Padding(
                                          padding: const EdgeInsets.symmetric(vertical: 4),
                                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                            SizedBox(width: 128, child: Text(label, style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted))),
                                            Expanded(child: Text(value, style: const TextStyle(fontSize: 14, color: AppColors.ink))),
                                          ]),
                                        ),
                                  ]),
                                ),
                                const SizedBox(height: 12),
                                QuotationCard(
                                  title: 'Invoices · ${c.allocations.length}',
                                  child: Column(children: [
                                    for (final (i, a) in c.allocations.indexed)
                                      Container(
                                        padding: const EdgeInsets.symmetric(vertical: 9),
                                        decoration: BoxDecoration(border: i == c.allocations.length - 1 ? null : const Border(bottom: BorderSide(color: AppColors.line))),
                                        child: Row(children: [
                                          Expanded(
                                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                              Text(a.number, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                                              Text('${orderDate(a.date)} · invoice ${_plain(a.invoiceAmount)}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                                            ]),
                                          ),
                                          Text(_plain(a.amount), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink)),
                                        ]),
                                      ),
                                  ]),
                                ),
                                if (c.deductions.isNotEmpty) ...[
                                  const SizedBox(height: 12),
                                  QuotationCard(
                                    title: 'Bank Deduction · ${_plain(c.deductionAmount)}',
                                    child: Column(children: [
                                      for (final d in c.deductions)
                                        Padding(
                                          padding: const EdgeInsets.symmetric(vertical: 5),
                                          child: Row(children: [
                                            Expanded(
                                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                                Text(d.expense, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.ink)),
                                                Text(d.account, style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                                              ]),
                                            ),
                                            Text(_plain(d.amount), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                                          ]),
                                        ),
                                      const Divider(color: AppColors.line),
                                      Row(children: [
                                        const Expanded(child: Text('Net Received', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink))),
                                        Text(_plain(round2(c.amount - c.deductionAmount)), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink)),
                                      ]),
                                    ]),
                                  ),
                                ],
                                if (c.status == 'SUBMITTED' && !c.onDelivery && widget.scope.may('approve')) ...[
                                  const SizedBox(height: 16),
                                  OutlinedButton.icon(
                                    key: const Key('collection-cancel'),
                                    onPressed: _busy ? null : () => _cancel(c),
                                    icon: const Icon(Icons.block_rounded, color: AppColors.danger),
                                    label: const Text('Cancel receipt', style: TextStyle(color: AppColors.danger)),
                                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50), backgroundColor: Colors.white, side: const BorderSide(color: AppColors.danger), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                                  ),
                                ],
                              ],
                            ),
                ),
              ]),
            ),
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
      color: Colors.white,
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
  const CustomerDueScreen({super.key, required this.api, required this.scope, required this.customer, required this.onBill, required this.onCollect});
  final SalesCollectionApi api;
  final SalesScope scope;
  final DueCustomer customer;
  final Future<void> Function() onBill;

  /// Due Collection of this customer, or of one of its bills.
  final Future<void> Function(BillRow? bill) onCollect;

  static Future<void> open(
    BuildContext context, {
    required SalesCollectionApi api,
    required SalesScope scope,
    required DueCustomer customer,
    required Future<void> Function() onBill,
    required Future<void> Function(BillRow? bill) onCollect,
  }) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => CustomerDueScreen(api: api, scope: scope, customer: customer, onBill: onBill, onCollect: onCollect)));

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
              label: 'Collect',
              onPressed: () async {
                await widget.onCollect(null);
                if (mounted) _load();
              },
            )
          : null,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: PageCanvas(
          child: SafeArea(
            top: false,
            bottom: false,
            child: Column(children: [
              PageHeader(
                title: c.name,
                trailing: widget.scope.may('create')
                    ? IconButton(
                        tooltip: 'Create Bill',
                        onPressed: () async {
                          await widget.onBill();
                          if (mounted) _load();
                        },
                        icon: const AppIcon('Create Bill', fallback: Icons.receipt_long_rounded, size: 32),
                      )
                    : null,
              ),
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
                                        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                                          Text(_plain(b.due), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: b.due > 0 ? _dueColor : AppColors.success)),
                                          if (b.due > 0 && widget.scope.may('create'))
                                            TextButton(
                                              key: Key('collect-${b.number}'),
                                              onPressed: () async {
                                                await widget.onCollect(b);
                                                if (mounted) _load();
                                              },
                                              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6)),
                                              child: const Text('Collect'),
                                            ),
                                        ]),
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
