import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'payment_api.dart';
import 'payment_form_screen.dart';
import 'po_form_screen.dart' show PurchasePickSheet;

String _n(double v) => taka(v).replaceFirst('৳ ', '');
String _iso(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

Color _statusColor(String label) => switch (label) {
      'Paid' || 'Approved' => const Color(0xFF15803D),
      'Cancelled' => AppColors.danger,
      'Partially Paid' => const Color(0xFF1D4ED8),
      _ => const Color(0xFFB45309),
    };

typedef _Filter = ({String? supplierId, DateTime? from, DateTime? to, String? status});

/// Purchase › Purchase Payment: the Due List (a supplier's GRNs and bills with what is owed, and
/// Pay), Pending Bill (booked bills still to pay) and Paid Grn/Bill (payments), with Payment by
/// GRN, Advance Payment and Create Bill — the ERP's supplier payments page.
class SupplierPaymentScreen extends StatefulWidget {
  const SupplierPaymentScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SupplierPaymentScreen(auth: auth)));

  @override
  State<SupplierPaymentScreen> createState() => _SupplierPaymentScreenState();
}

class _SupplierPaymentScreenState extends State<SupplierPaymentScreen> {
  late final _api = SupplierPaymentApi(widget.auth.db, userId: widget.auth.user!.id);
  final _search = TextEditingController();
  Timer? _debounce;
  var _tab = 0;
  SalesScope? _scope;
  PaymentOptions? _options;
  ({List<SupplierInvoice> invoices, Map<String, double> unapplied})? _dues;
  List<SupplierBillRow>? _bills;
  List<SupplierPaymentRow>? _payments;
  _Filter _filter = (supplierId: null, from: null, to: null, status: null);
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
      _options ??= await _api.options(scope);
      final f = _filter;
      switch (_tab) {
        case 0:
          final d = await _api.invoices(scope, supplierId: f.supplierId);
          if (mounted) setState(() => _dues = d);
        case 1:
          final b = await _api.bills(scope, search: _search.text, supplierId: f.supplierId, status: f.status);
          if (mounted) setState(() => _bills = b);
        default:
          final p = await _api.payments(scope, search: _search.text, supplierId: f.supplierId, from: f.from, to: f.to, status: f.status);
          if (mounted) setState(() => _payments = p);
      }
      if (mounted) setState(() => _scope = scope);
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _reload() async {
    setState(() {
      _dues = null;
      _bills = null;
      _payments = null;
    });
    await _load();
  }

  void _paid(PaymentResult? r) {
    if (r == null) return;
    final n = r.numbers.length;
    _toast(r.pending > 0
        ? (r.pending == n ? '${r.numbers.join(', ')} saved; paid once Payment Approval is complete.' : '$n payments saved; ${r.pending} wait for Payment Approval, the rest are posted.')
        : '${r.numbers.join(', ')} posted. Supplier payable updated.');
    _reload();
  }

  Future<void> _pay({PaymentMode mode = PaymentMode.invoice, SupplierInvoice? invoice}) async {
    final scope = _scope, o = _options;
    if (scope == null || o == null) return;
    _paid(await PaymentFormScreen.open(context, api: _api, scope: scope, options: o, mode: mode, invoice: invoice));
  }

  Future<void> _payByGrn() async {
    final scope = _scope, o = _options;
    if (scope == null || o == null) return;
    _paid(await GrnPaymentScreen.open(context, api: _api, scope: scope, options: o, supplierId: _filter.supplierId));
  }

  Future<void> _payAdvance() async {
    final scope = _scope, o = _options;
    if (scope == null || o == null) return;
    _paid(await AdvancePaymentScreen.open(context, api: _api, scope: scope, options: o, supplierId: _filter.supplierId));
  }

  Future<void> _createBill() async {
    final scope = _scope, o = _options;
    if (scope == null || o == null) return;
    final no = await BillFormScreen.open(context, api: _api, scope: scope, options: o, supplierId: _filter.supplierId);
    if (no == null || !mounted) return;
    _toast('Bill $no booked. Approve it to release it for payment.');
    setState(() => _tab = 1);
    await _reload();
  }

  Future<String?> _reason(String title, String text, {bool required = false}) async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(text),
          const SizedBox(height: 12),
          TextField(controller: c, maxLength: 200, decoration: salesFieldDecoration(required ? 'Reason *' : 'Comment').copyWith(counterText: '')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Back')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: AppColors.danger), onPressed: () => Navigator.pop(d, true), child: const Text('Cancel it')),
        ],
      ),
    );
    final text0 = c.text.trim();
    c.dispose();
    if (ok != true) return null;
    if (required && text0.isEmpty) {
      _toast('Give a reason.');
      return null;
    }
    return text0;
  }

  Future<void> _cancelBill(SupplierBillRow b) async {
    final reason = await _reason('Cancel bill ${b.number}?', b.receiptId == null ? 'The ad-hoc amount is no longer owed to the supplier.' : 'Only the invoice record is dropped; the GRN stays payable.', required: true);
    if (reason == null || !mounted) return;
    try {
      await _api.cancelBill(_scope!, b.id, reason);
      _toast('Bill ${b.number} cancelled.');
      await _reload();
    } on SalesException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _cancelPayment(SupplierPaymentRow p) async {
    final comment = await _reason('Cancel ${p.number}?', p.status == 'PAID' ? 'The amount is due to the supplier again${p.account == null ? '' : ' and goes back to ${p.account}'}.' : 'The payment waiting for approval is dropped.');
    if (comment == null || !mounted) return;
    try {
      await _api.cancelPayment(_scope!, p.id, comment: comment);
      _toast('Payment ${p.number} cancelled; the amount is due to the supplier again.');
      await _reload();
    } on SalesException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _pickSupplier() async {
    final o = _options;
    if (o == null) return;
    final id = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => PurchasePickSheet<String>(title: 'Supplier', options: [for (final s in o.suppliers) (s.id, s.name, [s.code, ?s.phone].where((x) => x.isNotEmpty).join(' · '))]),
    );
    if (id == null || !mounted) return;
    setState(() {
      _filter = (supplierId: id, from: _filter.from, to: _filter.to, status: _filter.status);
      _dues = null;
    });
    await _load();
  }

  Future<void> _openFilter() async {
    final o = _options;
    if (o == null) return;
    final picked = await showModalBottomSheet<_Filter>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _FilterSheet(options: o, initial: _filter, today: _api.today, tab: _tab),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _filter = picked;
      _dues = null;
      _bills = null;
      _payments = null;
    });
    await _load();
  }

  void _viewPayment(SupplierPaymentRow p) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        builder: (_) => _PaymentSheet(p: p),
      );

  @override
  Widget build(BuildContext context) {
    final scope = _scope;
    final canCreate = scope?.may('create') ?? false;
    final loading = switch (_tab) { 0 => _dues == null, 1 => _bills == null, _ => _payments == null } && _error == null;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Purchase Payment'),
              Container(
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.5), border: const Border(bottom: BorderSide(color: Colors.white))),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    for (final (i, label) in const ['Due List', 'Pending Bill', 'Paid Grn/Bill'].indexed)
                      InkWell(
                        onTap: () {
                          if (_tab == i) return;
                          setState(() {
                            _tab = i;
                            _error = null;
                            _search.clear();
                          });
                          _load();
                        },
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: _tab == i ? AppColors.accent : Colors.transparent, width: 3))),
                          child: Text(label, style: TextStyle(fontSize: 15.5, fontWeight: _tab == i ? FontWeight.w600 : FontWeight.w500, color: _tab == i ? AppColors.accent : AppColors.inkSoft)),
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
                      onChanged: (_) {
                        _debounce?.cancel();
                        _debounce = Timer(const Duration(milliseconds: 350), _tab == 0 ? () => setState(() {}) : _load);
                      },
                      decoration: InputDecoration(
                        hintText: switch (_tab) { 0 => 'Search in the due list', 1 => 'Search bill / supplier', _ => 'Search paid bill / GRN' },
                        prefixIcon: const Icon(Icons.search_rounded),
                        filled: true,
                        fillColor: Colors.white.withValues(alpha: 0.85),
                        contentPadding: const EdgeInsets.symmetric(vertical: 16),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: const BorderSide(color: Colors.white)),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: const BorderSide(color: Colors.white)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Material(
                    color: Colors.white.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(20),
                    child: InkWell(
                      onTap: _openFilter,
                      borderRadius: BorderRadius.circular(20),
                      child: const SizedBox(width: 58, height: 58, child: Tooltip(message: 'Filter', child: Icon(Icons.tune_rounded, color: AppColors.accent))),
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
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                          children: [
                            if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
                            if (_tab == 0 && _dues != null) ..._dueList(_dues!),
                            if (_tab == 1 && _bills != null) ..._billCards(_bills!),
                            if (_tab == 2 && _payments != null) ..._paymentCards(_payments!),
                          ],
                        ),
                      ),
              ),
              Container(
                padding: EdgeInsets.fromLTRB(8, 6, 8, 6 + MediaQuery.paddingOf(context).bottom),
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.9), border: const Border(top: BorderSide(color: Colors.white)), boxShadow: const [BoxShadow(color: Color(0x101E1B4B), blurRadius: 12, offset: Offset(0, -2))]),
                child: Row(children: [
                  for (final (icon, label, onTap) in [
                    (Icons.local_shipping_rounded, 'Payment by GRN', _payByGrn),
                    (Icons.bolt_rounded, 'Advance Payment', _payAdvance),
                    (Icons.edit_note_rounded, 'Create Bill', _createBill),
                  ])
                    Expanded(
                      child: InkWell(
                        onTap: canCreate && _options != null ? onTap : null,
                        borderRadius: BorderRadius.circular(14),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            Icon(icon, color: canCreate ? AppColors.accent : AppColors.inkMuted),
                            const SizedBox(height: 4),
                            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: canCreate ? AppColors.accent : AppColors.inkMuted)),
                          ]),
                        ),
                      ),
                    ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  // ── Due List ───────────────────────────────────────────────────────────────

  List<Widget> _dueList(({List<SupplierInvoice> invoices, Map<String, double> unapplied}) d) {
    final supplierId = _filter.supplierId;
    final term = _search.text.trim().toLowerCase();
    if (supplierId == null) {
      // Supplier-wise dues: pick one to see its GRNs and bills.
      final by = <String, ({String name, String? code, double due, int open})>{};
      for (final i in d.invoices) {
        if (i.due <= 0.005) continue;
        final c = by[i.supplierId];
        by[i.supplierId] = (name: i.supplier, code: i.supplierCode, due: (c?.due ?? 0) + i.due, open: (c?.open ?? 0) + 1);
      }
      final rows = [
        for (final e in by.entries)
          if (term.isEmpty || e.value.name.toLowerCase().contains(term) || (e.value.code ?? '').toLowerCase().contains(term)) e,
      ]..sort((a, b) => b.value.due.compareTo(a.value.due));
      return [
        _supplierPicker(null),
        const SizedBox(height: 12),
        if (rows.isEmpty) const QuotationEmpty(icon: Icons.check_circle_rounded, title: 'Nothing due', text: 'No supplier is owed anything right now.'),
        for (final e in rows) ...[
          _Frame(
            onTap: () async {
              setState(() {
                _filter = (supplierId: e.key, from: _filter.from, to: _filter.to, status: _filter.status);
                _dues = null;
              });
              await _load();
            },
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(e.value.name, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                  Text('${e.value.code ?? ''}${(e.value.code ?? '').isEmpty ? '' : ' · '}${e.value.open} open GRN/bill${e.value.open == 1 ? '' : 's'}', style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
                ]),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                const Text('Due', style: TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                Text(_n(e.value.due), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink)),
              ]),
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right_rounded, color: AppColors.inkMuted),
            ]),
          ),
          const SizedBox(height: 10),
        ],
      ];
    }
    final rows = [
      for (final i in d.invoices)
        if (i.supplierId == supplierId && i.due > 0.005 && (term.isEmpty || [i.number, i.grnNumber ?? '', i.poNumber ?? '', i.billNumber ?? ''].any((v) => v.toLowerCase().contains(term)))) i,
    ]..sort((a, b) => a.date.compareTo(b.date));
    final due = rows.fold(0.0, (s, i) => s + i.due);
    final advance = d.unapplied[supplierId] ?? 0;
    final canCreate = _scope!.may('create');
    return [
      _supplierPicker(supplierId),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(22), gradient: quotationGradient),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Total Due', style: TextStyle(fontSize: 13.5, color: Colors.white70)),
              FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(taka(due), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: Colors.white))),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('${rows.length} open', style: const TextStyle(fontSize: 13.5, color: Colors.white70)),
            if (advance > 0) Text('Unused advance ${_n(advance)}', style: const TextStyle(fontSize: 13.5, color: Colors.white)),
          ]),
        ]),
      ),
      const SizedBox(height: 12),
      if (rows.isEmpty) const QuotationEmpty(icon: Icons.check_circle_rounded, title: 'Nothing due', text: 'This supplier is fully paid.'),
      for (final i in rows) ...[
        _Frame(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(i.receiptId != null ? i.grnNumber! : i.number, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink))),
              Text('• ${i.status}', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: _statusColor(i.status))),
            ]),
            Text(
              [
                if (i.receiptId != null) ...[?i.poNumber, if (i.billNumber != null) 'Bill ${i.billNumber}${i.billStatus == 'PENDING' ? ' (pending)' : ''}'] else 'Ad-hoc bill',
              ].join(' · '),
              style: const TextStyle(fontSize: 14, color: AppColors.inkSoft),
            ),
            Text('${_iso(i.date)} · Pay by ${_iso(i.dueDate)}${i.creditDays > 0 ? ' (${i.creditDays} days)' : ''}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            const SizedBox(height: 10),
            _Figures(cells: [('Total', _n(i.total)), ('Paid', _n(i.paid)), ('Due', _n(i.due))]),
            Row(children: [
              _Action(icon: Icons.payments_rounded, label: i.payable ? 'Pay' : 'Bill not approved', color: AppColors.accent, onTap: canCreate && i.payable ? () => _pay(invoice: i) : null),
            ]),
          ]),
        ),
        const SizedBox(height: 12),
      ],
    ];
  }

  Widget _supplierPicker(String? supplierId) {
    final name = _options?.suppliers.where((s) => s.id == supplierId).firstOrNull?.name;
    return SalesTapField(
      label: 'Supplier',
      value: name,
      placeholder: 'All suppliers — tap to pick one',
      icon: supplierId == null ? Icons.keyboard_arrow_down_rounded : Icons.close_rounded,
      onTap: supplierId == null
          ? _pickSupplier
          : () async {
              setState(() {
                _filter = (supplierId: null, from: _filter.from, to: _filter.to, status: _filter.status);
                _dues = null;
              });
              await _load();
            },
    );
  }

  // ── Pending Bill ───────────────────────────────────────────────────────────

  List<Widget> _billCards(List<SupplierBillRow> rows) {
    final scope = _scope!;
    final dues = <String, SupplierInvoice>{};
    return [
      if (rows.isEmpty) const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No supplier bills yet', text: 'Bills you raise against a receive appear here with what is still due.'),
      for (final b in rows) ...[
        _Frame(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(b.number, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink))),
              Text('• ${b.statusLabel}', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: _statusColor(b.statusLabel))),
            ]),
            Text('${_iso(b.date)} · Due ${_iso(b.dueDate)}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            const SizedBox(height: 8),
            Text(b.supplier, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
            Text([b.grnNumber ?? 'Ad-hoc', ?b.poNumber].join(' · '), style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            if ((b.remarks ?? '').isNotEmpty) Text(b.remarks!.split('\n').first, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted)),
            const SizedBox(height: 10),
            _Figures(cells: [('Bill Amount', _n(b.amount)), ('Net Payable', _n(b.due))]),
            Row(children: [
              _Action(
                icon: Icons.payments_rounded,
                label: b.status == 'APPROVED' ? 'Pay' : 'Waiting approval',
                color: AppColors.accent,
                onTap: b.status == 'APPROVED' && scope.may('create')
                    ? () async {
                        dues.addAll({
                          for (final i in (await _api.invoices(scope, supplierId: b.supplierId)).invoices)
                            if (i.billId != null) i.billId!: i,
                        });
                        final inv = dues[b.id];
                        if (inv == null) return _toast('Nothing is due on bill ${b.number}.');
                        await _pay(invoice: inv);
                      }
                    : null,
              ),
              _Action(icon: Icons.close_rounded, label: 'Cancel', color: AppColors.danger, onTap: scope.may('delete') ? () => _cancelBill(b) : null),
            ]),
          ]),
        ),
        const SizedBox(height: 12),
      ],
    ];
  }

  // ── Paid Grn/Bill ──────────────────────────────────────────────────────────

  List<Widget> _paymentCards(List<SupplierPaymentRow> rows) {
    final canDelete = _scope!.may('delete');
    final total = rows.where((p) => p.status == 'PAID').fold(0.0, (s, p) => s + p.amount);
    return [
      if (rows.isNotEmpty) ...[
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), gradient: quotationGradient),
          child: Row(children: [
            const Expanded(child: Text('Total Paid', style: TextStyle(fontSize: 14, color: Colors.white70))),
            Text(taka(total), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white)),
          ]),
        ),
        const SizedBox(height: 12),
      ],
      if (rows.isEmpty) const QuotationEmpty(icon: Icons.receipt_long_rounded, title: 'No payments', text: 'Payments made to suppliers appear here.'),
      for (final p in rows) ...[
        _Frame(
          onTap: () => _viewPayment(p),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(p.number, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink))),
              Text('• ${p.statusLabel}', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: _statusColor(p.statusLabel))),
            ]),
            Text('${_iso(p.date)} · ${p.settles}', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            const SizedBox(height: 8),
            Text(p.supplier, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
            if (p.account != null) Text(p.account!, style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
            const SizedBox(height: 10),
            _Figures(cells: [('Paid', _n(p.amount)), ('Method', p.methodLabel)]),
            Row(children: [
              _Action(icon: Icons.visibility_rounded, label: 'View', color: AppColors.accent, onTap: () => _viewPayment(p)),
              _Action(icon: Icons.close_rounded, label: 'Cancel', color: AppColors.danger, onTap: p.status != 'CANCELLED' && canDelete ? () => _cancelPayment(p) : null),
            ]),
          ]),
        ),
        const SizedBox(height: 12),
      ],
    ];
  }
}

class _Frame extends StatelessWidget {
  const _Frame({required this.child, this.onTap});
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24), boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))]),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), gradient: const LinearGradient(colors: [Color(0xFFF4F7FE), Color(0xFFDDE6FA)], begin: Alignment.topLeft, end: Alignment.bottomRight)),
            child: child,
          ),
        ),
      );
}

class _Figures extends StatelessWidget {
  const _Figures({required this.cells});
  final List<(String, String)> cells;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          for (final c in cells)
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.$1, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
                FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(c.$2, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
              ]),
            ),
        ]),
      );
}

class _Action extends StatelessWidget {
  const _Action({required this.icon, required this.label, required this.color, required this.onTap});
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = onTap == null ? AppColors.inkMuted : color;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 14, 8),
        child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 20, color: c), const SizedBox(width: 6), Text(label, style: TextStyle(fontSize: 15, color: c))]),
      ),
    );
  }
}

class _PaymentSheet extends StatelessWidget {
  const _PaymentSheet({required this.p});
  final SupplierPaymentRow p;

  @override
  Widget build(BuildContext context) {
    Widget row(String label, String? value) => value == null || value.trim().isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 120, child: Text(label, style: const TextStyle(fontSize: 14, color: AppColors.inkMuted))),
              Expanded(child: Text(value, style: const TextStyle(fontSize: 14.5, color: AppColors.ink))),
            ]),
          );
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 12, 20, 20), children: [
          Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(4)))),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: Text(p.number, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink))),
            Text(p.statusLabel, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _statusColor(p.statusLabel))),
          ]),
          const SizedBox(height: 8),
          row('Payment Date', orderDate(p.date)),
          row('Supplier', p.supplier),
          row('Settles', p.settles),
          row('Office', p.office),
          row('Method', p.methodLabel),
          row('Account', p.account),
          row('Reference', p.reference),
          row('Amount', taka(p.amount)),
          row('Created By', p.createdBy),
          row('Remarks', p.remarks),
        ]),
      ),
    );
  }
}

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.options, required this.initial, required this.today, required this.tab});
  final PaymentOptions options;
  final _Filter initial;
  final DateTime today;
  final int tab;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late String? _supplier = widget.initial.supplierId, _status = widget.initial.status;
  late DateTime? _from = widget.initial.from, _to = widget.initial.to;

  Widget _date(String label, DateTime? v, ValueChanged<DateTime?> set) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: SalesTapField(
          label: label,
          value: v == null ? 'Any' : orderDate(v),
          icon: v == null ? Icons.calendar_month_rounded : Icons.close_rounded,
          onTap: () async {
            if (v != null) return setState(() => set(null));
            final p = await showDatePicker(context: context, initialDate: widget.today, firstDate: DateTime(2020), lastDate: DateTime(widget.today.year + 1), helpText: label);
            if (p != null) setState(() => set(p));
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    final statuses = widget.tab == 1 ? const ['Pending', 'Approved'] : const ['Paid', 'Pending Approval', 'Cancelled'];
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 10, 18, 18 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(4)))),
          Row(children: [
            const Expanded(child: Text('Filter', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink))),
            IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
          ]),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: DropdownButtonFormField<String?>(
              initialValue: _supplier,
              isExpanded: true,
              decoration: salesFieldDecoration('Supplier'),
              items: [const DropdownMenuItem<String?>(value: null, child: Text('All')), for (final s in widget.options.suppliers) DropdownMenuItem<String?>(value: s.id, child: Text(s.name, overflow: TextOverflow.ellipsis))],
              onChanged: (v) => setState(() => _supplier = v),
            ),
          ),
          if (widget.tab != 0)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: DropdownButtonFormField<String?>(
                initialValue: statuses.contains(_status) ? _status : null,
                isExpanded: true,
                decoration: salesFieldDecoration('Status'),
                items: [const DropdownMenuItem<String?>(value: null, child: Text('All')), for (final s in statuses) DropdownMenuItem<String?>(value: s, child: Text(s))],
                onChanged: (v) => setState(() => _status = v),
              ),
            ),
          if (widget.tab == 2) ...[
            _date('From Date', _from, (v) => _from = v),
            _date('To Date', _to, (v) => _to = v),
          ],
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => Navigator.pop<_Filter>(context, (supplierId: null, from: null, to: null, status: null)),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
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
                  Navigator.pop<_Filter>(context, (supplierId: _supplier, from: _from, to: _to, status: _status));
                },
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                child: const Text('View'),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}
