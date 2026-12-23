import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/theme.dart';
import '../inventory/inventory_widgets.dart' show InventoryDetailsPage, InventoryFigures, InventoryInfo, InventorySurface;
import '../widgets/animated_logo.dart';
import 'analytics_screen.dart' show plainAmount;
import 'customer_sales_api.dart';
import 'delivery_api.dart' show SalesDeliveryApi;
import 'delivery_screen.dart' show DeliveryDetailScreen;
import 'order_api.dart' show SalesOrderApi;
import 'order_screen.dart' show OrderDetailScreen, orderDate;
import 'quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField;
import 'quotation_screen.dart';
import 'report_export.dart';
import 'report_screen.dart' show SalesPickSheet;
import 'return_api.dart' show SalesReturnApi;
import 'return_screen.dart' show ReturnDetailScreen;
import '../widgets/page_style.dart';

String _day(String iso) => orderDate(DateTime.parse(iso));

/// General Ledger Report of one customer: sales, returns, collections and journals with their
/// vouchers, opened from Customer Sales (Details).
class CustomerLedgerScreen extends StatefulWidget {
  const CustomerLedgerScreen({super.key, required this.auth, required this.scope, required this.customerId, required this.name, required this.officeId, required this.from, required this.to});
  final AuthService auth;
  final SalesScope scope;
  final String customerId, name;
  final String? officeId;
  final DateTime from, to;

  static Future<void> open(BuildContext context, {required AuthService auth, required SalesScope scope, required String customerId, required String name, required String? officeId, required DateTime from, required DateTime to}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => CustomerLedgerScreen(auth: auth, scope: scope, customerId: customerId, name: name, officeId: officeId, from: from, to: to)));

  @override
  State<CustomerLedgerScreen> createState() => _CustomerLedgerScreenState();
}

class _CustomerLedgerScreenState extends State<CustomerLedgerScreen> {
  late final _api = CustomerSalesApi(widget.auth.db, userId: widget.auth.user!.id);
  late String? _office = widget.officeId;
  late DateTime _from = widget.from, _to = widget.to;

  /// The ledger on screen and the filters it was read with.
  ({CustomerLedger ledger, String office, DateTime from, DateTime to})? _shown;
  var _loading = false, _term = '';
  String? _error;

  String get _officeName => widget.scope.offices.where((o) => o.id == _office).firstOrNull?.name ?? 'All';

  @override
  void initState() {
    super.initState();
    _view();
  }

  Future<void> _view() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final office = _officeName, from = _from, to = _to;
    try {
      final l = await _api.ledger(widget.scope, customerId: widget.customerId, from: from, to: to, officeId: _office);
      if (mounted) setState(() => _shown = (ledger: l, office: office, from: from, to: to));
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
    if (mounted) setState(() => _loading = false);
  }

  List<CustomerLedgerEntry> _entries(CustomerLedger l) {
    final t = _term.toLowerCase();
    return [
      for (final e in l.entries)
        if (t.isEmpty || [e.office, e.number, e.contra, e.narration].any((s) => (s ?? '').toLowerCase().contains(t))) e,
    ];
  }

  ExportTable? _export() {
    final s = _shown;
    if (s == null) return null;
    final l = s.ledger;
    return ExportTable(
      title: 'General Ledger Of: (Customer) ${l.name} - Office: ${s.office} - ${orderDate(s.from)} to ${orderDate(s.to)}',
      file: 'ledger_${l.code}',
      headers: const ['Date', 'Office', 'Transaction No', 'Contra Account Name', 'Remarks/Narration', 'Debit', 'Credit', 'Closing Balance'],
      rows: [
        ['', '', '', '', 'Opening Balance', '', '', l.opening],
        for (final e in _entries(l)) [_day(e.date), e.office, e.number, e.contra, e.narration, e.debit, e.credit, e.balance],
        ['', '', '', '', 'Total', l.debit, l.credit, ''],
        ['', '', '', '', 'Balance (During the Period)', l.balance, '', ''],
        ['', '', '', '', 'Closing Balance', '', '', l.closing],
      ],
    );
  }

  /// The sales document behind an entry, under that page's own access rules.
  Future<void> _openDocument(CustomerLedgerEntry e) async {
    final db = widget.auth.db, userId = widget.auth.user!.id, id = e.documentId!;
    try {
      switch (e.document!) {
        case LedgerDocument.order:
          final api = SalesOrderApi(db, userId: userId);
          final scope = await api.scope();
          if (mounted) await OrderDetailScreen.open(context, api: api, scope: scope, id: id, number: 'Sales Order');
        case LedgerDocument.delivery:
          final api = SalesDeliveryApi(db, userId: userId);
          final scope = await api.scope();
          if (mounted) await DeliveryDetailScreen.open(context, api: api, scope: scope, id: id, title: 'Sales Delivery');
        case LedgerDocument.salesReturn:
          final api = SalesReturnApi(db, userId: userId);
          final scope = await api.scope();
          if (mounted) await ReturnDetailScreen.open(context, api: api, scope: scope, id: id, title: 'Sales Return');
        case LedgerDocument.collection:
      }
    } on SalesException catch (x) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(x.message)));
      }
    }
  }

  Widget _date(String label, DateTime value, ValueChanged<DateTime> set) => SalesTapField(
        label: label,
        value: orderDate(value),
        icon: Icons.calendar_month_rounded,
        compact: true,
        onTap: () async {
          final p = await showDatePicker(context: context, initialDate: value, firstDate: DateTime(2015), lastDate: DateTime(DateTime.now().year + 2, 12, 31), helpText: label);
          if (p != null && mounted) setState(() => set(p));
        },
      );

  Widget _filterCard() => InventorySurface(
        child: Column(children: [
          SalesTapField(
            label: 'Office',
            value: _officeName,
            icon: Icons.keyboard_arrow_down_rounded,
            onTap: () async {
              final id = await showModalBottomSheet<String>(
                context: context,
                isScrollControlled: true,
                backgroundColor: Colors.white,
                shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
                builder: (_) => SalesPickSheet(title: 'Office', options: [(id: '', name: 'All'), ...widget.scope.offices]),
              );
              if (id != null && mounted) setState(() => _office = id.isEmpty ? null : id);
            },
          ),
          const SizedBox(height: 12),
          Row(children: [Expanded(child: _date('From', _from, (v) => _from = v)), const SizedBox(width: 12), Expanded(child: _date('To', _to, (v) => _to = v))]),
          const SizedBox(height: 12),
          SalesPrimaryButton(label: 'View', icon: Icons.refresh_rounded, busy: _loading, onPressed: _loading ? null : _view),
        ]),
      );

  Widget _entry(CustomerLedgerEntry e) => InventorySurface(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: InkWell(
                // A collection has no page of its own here: its journal opens instead.
                onTap: e.document != null && e.document != LedgerDocument.collection
                    ? () => _openDocument(e)
                    : e.voucherId == null
                    ? null
                    : () => _Journal.open(context, _api, widget.scope, e.voucherId!),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(e.number, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.accentStrong)),
                ),
              ),
            ),
            if (e.voucherId != null)
              IconButton(tooltip: 'Account journal', visualDensity: VisualDensity.compact, icon: const Icon(Icons.menu_book_rounded, size: 20, color: AppColors.accentStrong), onPressed: () => _Journal.open(context, _api, widget.scope, e.voucherId!)),
          ]),
          Text([_day(e.date), ?e.office].join(' · '), style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
          const SizedBox(height: 6),
          if (e.contra.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 6), child: InventoryInfo('Contra Account', e.contra)),
          if (e.voucherId == null) const Padding(padding: EdgeInsets.only(bottom: 6), child: Text('Not posted to accounts yet', style: TextStyle(fontSize: 12.5, color: Color(0xFFB45309)))),
          if (e.narration.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(e.narration, style: const TextStyle(fontSize: 13.5, color: AppColors.ink))),
          InventoryFigures([('Debit', plainAmount(e.debit)), ('Credit', plainAmount(e.credit)), ('Closing Balance', plainAmount(e.balance))]),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final l = _shown?.ledger;
    final entries = l == null ? const <CustomerLedgerEntry>[] : _entries(l);
    final children = [
      _filterCard(),
      if (_error != null)
        QuotationProblem(text: _error!, onRetry: _view)
      else if (l == null || _loading)
        const Padding(padding: EdgeInsets.only(top: 40), child: Center(child: LogoLoader()))
      else ...[
        InventorySurface(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${l.name} (${l.code})', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
            const SizedBox(height: 8),
            InventoryFigures([
              ('Opening Balance', plainAmount(l.opening)),
              ('Total Debit', plainAmount(l.debit)),
              ('Total Credit', plainAmount(l.credit)),
              ('During the Period', plainAmount(l.balance)),
              ('Closing Balance', plainAmount(l.closing)),
            ]),
          ]),
        ),
        TextField(
          onChanged: (v) => setState(() => _term = v.trim()),
          decoration: InputDecoration(hintText: 'Search the ledger', prefixIcon: const Icon(Icons.search_rounded), isDense: true, filled: true, fillColor: Colors.white, border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none)),
        ),
        if (entries.isEmpty) QuotationEmpty(icon: Icons.inbox_rounded, title: 'No entries', text: _term.isEmpty ? 'No sales, returns or collections in this period.' : 'Nothing matches the search.'),
      ],
    ];
    final shown = l == null || _loading || _error != null ? const <CustomerLedgerEntry>[] : entries;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: PageCanvas(
          child: SafeArea(
            top: false,
            bottom: false,
            child: Column(children: [
              PageHeader(title: 'General Ledger Report', trailing: l == null || _loading ? null : ExportMenu(table: _export)),
              Expanded(
                child: ListView.separated(
                  padding: EdgeInsets.fromLTRB(12, 14, 12, 24 + MediaQuery.paddingOf(context).bottom),
                  itemCount: children.length + shown.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (_, i) => i < children.length ? children[i] : _entry(shown[i - children.length]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Account Journal Details of one voucher.
class _Journal extends StatefulWidget {
  const _Journal(this.api, this.scope, this.id);
  final CustomerSalesApi api;
  final SalesScope scope;
  final String id;

  static Future<void> open(BuildContext context, CustomerSalesApi api, SalesScope scope, String id) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _Journal(api, scope, id)));

  @override
  State<_Journal> createState() => _JournalState();
}

class _JournalState extends State<_Journal> {
  late var _load = widget.api.journal(widget.scope, widget.id);

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _load,
        builder: (_, s) {
          final j = s.data;
          return InventoryDetailsPage(
            title: 'Account Journal Details',
            children: [
              if (s.hasError)
                QuotationProblem(text: '${s.error}', onRetry: () => setState(() => _load = widget.api.journal(widget.scope, widget.id)))
              else if (j == null)
                const Padding(padding: EdgeInsets.only(top: 40), child: Center(child: LogoLoader()))
              else ...[
                InventorySurface(
                  child: Column(children: [
                    for (final (label, value) in [('Voucher No', j.number), ('Voucher Date', _day(j.date)), ('Voucher Type', j.type), ('Office Name', j.office ?? '-'), ('Narration', j.narration.isEmpty ? '-' : j.narration), ('Created By', j.createdBy)])
                      Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: InventoryInfo(label, value)),
                  ]),
                ),
                for (final l in j.lines)
                  InventorySurface(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Text(l.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink)),
                      Text(l.code, style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
                      if ((l.remarks ?? '').isNotEmpty) Text(l.remarks!, style: const TextStyle(fontSize: 13.5, color: AppColors.ink)),
                      const SizedBox(height: 8),
                      InventoryFigures([('Debit', l.debit == 0 ? '' : plainAmount(l.debit)), ('Credit', l.credit == 0 ? '' : plainAmount(l.credit))]),
                    ]),
                  ),
                InventorySurface(child: InventoryFigures([('Total Debit', plainAmount(j.lines.fold(0, (s, l) => s + l.debit))), ('Total Credit', plainAmount(j.lines.fold(0, (s, l) => s + l.credit)))])),
              ],
            ],
          );
        },
      );
}
