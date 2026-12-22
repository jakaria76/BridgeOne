import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'quotation_api.dart';
import 'quotation_form_screen.dart';

String _two(int n) => n.toString().padLeft(2, '0');

/// 17-12-2026.
String quotationDate(DateTime d) => '${_two(d.day)}-${_two(d.month)}-${d.year}';

String quotationQty(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');

/// The brand's blue-to-violet, for primary buttons and the value card.
const quotationGradient = LinearGradient(colors: [Color(0xFF3B4FE0), Color(0xFF5B3EE6)]);

Color quotationStatusColor(String status) => switch (status) {
      'DRAFT' => AppColors.warning,
      'SUBMITTED' => AppColors.success,
      'ORDERED' => AppColors.accent,
      'LOST' => AppColors.danger,
      'EXPIRED' => AppColors.orange,
      _ => AppColors.inkMuted,
    };

/// A status label in its colour.
class QuotationStatusPill extends StatelessWidget {
  const QuotationStatusPill(this.status, {super.key});
  final String status;

  @override
  Widget build(BuildContext context) {
    final color = quotationStatusColor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
      child: Text(quotationStatusLabels[status] ?? status, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color)),
    );
  }
}

/// The page band: back, title, and an optional action.
class QuotationHeader extends StatelessWidget {
  const QuotationHeader({super.key, required this.title, this.trailing, this.onBack});
  final String title;
  final Widget? trailing;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) => Container(
        color: Colors.white.withValues(alpha: 0.5),
        padding: const EdgeInsets.all(8),
        child: Row(children: [
          IconButton(tooltip: 'Back', onPressed: onBack ?? () => Navigator.of(context).maybePop(), icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink)),
          const SizedBox(width: 12),
          Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w500, color: AppColors.ink))),
          ?trailing,
        ]),
      );
}

/// A message with Retry, for a failed load.
class QuotationProblem extends StatelessWidget {
  const QuotationProblem({super.key, required this.text, this.onRetry});
  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        decoration: BoxDecoration(color: AppColors.danger.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.danger.withValues(alpha: 0.18))),
        child: Row(children: [
          const Icon(Icons.error_outline, color: AppColors.danger, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(color: AppColors.danger, height: 1.35))),
          if (onRetry != null) TextButton(onPressed: onRetry, style: TextButton.styleFrom(minimumSize: const Size(44, 44)), child: const Text('Retry')),
        ]),
      );
}

/// An icon in a violet tile over a title and a line of text.
class QuotationEmpty extends StatelessWidget {
  const QuotationEmpty({super.key, required this.icon, required this.title, required this.text});
  final IconData icon;
  final String title, text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
        child: Column(children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFB57BFA), Color(0xFF8B45E8)]),
              borderRadius: BorderRadius.circular(18),
              boxShadow: const [BoxShadow(color: Color(0x338B45E8), blurRadius: 14, offset: Offset(0, 6))],
            ),
            child: Icon(icon, color: Colors.white, size: 30),
          ),
          const SizedBox(height: 16),
          if (title.isNotEmpty) ...[Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.ink)), const SizedBox(height: 8)],
          Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14.5, height: 1.4, color: AppColors.inkSoft)),
        ]),
      );
}

/// Sales › Sales Quotation: the quotations this login may see, searchable and by status,
/// with "+ Quotation" to raise a new one.
class QuotationListScreen extends StatefulWidget {
  const QuotationListScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => QuotationListScreen(auth: auth)));

  @override
  State<QuotationListScreen> createState() => _QuotationListScreenState();
}

const _filters = [(null, 'All'), ('DRAFT', 'Pending'), ('SUBMITTED', 'Approved'), ('EXPIRED', 'Expired'), ('ORDERED', 'Ordered'), ('LOST', 'Reject'), ('CANCELLED', 'Cancelled')];

class _QuotationListScreenState extends State<QuotationListScreen> {
  late final _api = QuotationApi(widget.auth.db, userId: widget.auth.user!.id);
  final _search = TextEditingController();
  Timer? _debounce;
  SalesScope? _scope;
  List<QuotationRow>? _rows;
  String? _status;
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
      final rows = await _api.list(scope, search: _search.text, status: _status);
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

  void _pickStatus(String? status) {
    if (status == _status) return;
    setState(() {
      _status = status;
      _rows = null;
    });
    _load();
  }

  Future<void> _create() async {
    final scope = _scope;
    if (scope == null) return;
    final saved = await QuotationFormScreen.open(context, api: _api, scope: scope);
    if (saved == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Quotation ${saved.number} created. It waits for approval.')));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final canCreate = _scope?.may('create') ?? false;
    return Scaffold(
      floatingActionButton: canCreate ? SalesGradientFab(label: 'Quotation', onPressed: _create) : null,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Sales Quotation'),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: TextField(
                  controller: _search,
                  onChanged: _searchChanged,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Search quotations...',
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
              SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    for (final (value, label) in _filters)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(label),
                          selected: _status == value,
                          onSelected: (_) => _pickStatus(value),
                          showCheckmark: false,
                          selectedColor: AppColors.accent,
                          labelStyle: TextStyle(color: _status == value ? Colors.white : AppColors.inkSoft, fontWeight: FontWeight.w600),
                          backgroundColor: Colors.white.withValues(alpha: 0.8),
                          side: BorderSide.none,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                        ),
                      ),
                  ],
                ),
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
                                icon: Icons.inbox_rounded,
                                title: _search.text.isEmpty && _status == null ? 'No quotations' : 'Nothing found',
                                text: _search.text.isEmpty && _status == null ? 'Quotations you raise for a customer appear here.' : 'Try another search or status.',
                              ),
                            if (rows != null)
                              for (final r in rows) ...[
                                _QuotationCard(row: r, onTap: () => QuotationDetailScreen.open(context, api: _api, scope: _scope!, id: r.id, number: r.number)),
                                const SizedBox(height: 10),
                              ],
                            if (rows != null && rows.length >= QuotationApi.listLimit)
                              const Padding(
                                padding: EdgeInsets.all(8),
                                child: Text('Showing the latest ${QuotationApi.listLimit}. Search to find older ones.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.inkMuted)),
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

class SalesGradientFab extends StatelessWidget {
  const SalesGradientFab({super.key, required this.label, required this.onPressed});
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          gradient: quotationGradient,
          borderRadius: BorderRadius.circular(28),
          boxShadow: const [BoxShadow(color: Color(0x553B4FE0), blurRadius: 16, offset: Offset(0, 6))],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(28),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 15, 24, 15),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.add_rounded, color: Colors.white),
                const SizedBox(width: 8),
                Flexible(child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600))),
              ]),
            ),
          ),
        ),
      );
}

class _QuotationCard extends StatelessWidget {
  const _QuotationCard({required this.row, required this.onTap});
  final QuotationRow row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.white.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border(left: BorderSide(color: quotationStatusColor(row.status), width: 3))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(row.number, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink))),
                QuotationStatusPill(row.status),
              ]),
              const SizedBox(height: 6),
              Text(row.customer, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, color: AppColors.inkSoft)),
              const SizedBox(height: 6),
              Row(children: [
                const Icon(Icons.event_rounded, size: 15, color: AppColors.inkMuted),
                const SizedBox(width: 4),
                Expanded(
                  child: Text('${quotationDate(row.date)} · valid till ${quotationDate(row.validTill)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                ),
                Text(taka(row.total), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink)),
              ]),
            ]),
          ),
        ),
      );
}

/// One quotation: who it is for, its items, totals and terms.
class QuotationDetailScreen extends StatefulWidget {
  const QuotationDetailScreen({super.key, required this.api, required this.scope, required this.id, required this.number});
  final QuotationApi api;
  final SalesScope scope;
  final String id, number;

  static Future<void> open(BuildContext context, {required QuotationApi api, required SalesScope scope, required String id, required String number}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => QuotationDetailScreen(api: api, scope: scope, id: id, number: number)));

  @override
  State<QuotationDetailScreen> createState() => _QuotationDetailScreenState();
}

class _QuotationDetailScreenState extends State<QuotationDetailScreen> {
  QuotationDetail? _data;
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
          if (data == null) _error = 'This quotation was not found, or you may not see it.';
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
              QuotationHeader(title: widget.number, trailing: d == null ? null : Padding(padding: const EdgeInsets.only(right: 8), child: QuotationStatusPill(d.status))),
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
                            if (d != null) ...[
                              QuotationValueCard(total: d.total),
                              const SizedBox(height: 12),
                              QuotationCard(
                                title: 'Customer',
                                child: Column(children: [
                                  _Info('Customer', '${d.customerCode} - ${d.customer}'),
                                  _Info('Office', d.office),
                                  _Info('Create Date', quotationDate(d.date)),
                                  _Info('Valid Till', quotationDate(d.validTill)),
                                  if (d.mobile != null && d.mobile!.isNotEmpty) _Info('Mobile', d.mobile!),
                                  if (d.address != null && d.address!.isNotEmpty) _Info('Billing Address', d.address!),
                                  if (d.contactPerson != null && d.contactPerson!.isNotEmpty) _Info('Contact Person', d.contactPerson!),
                                  if (d.contactNo != null && d.contactNo!.isNotEmpty) _Info('Contact No', d.contactNo!),
                                  if (d.subject != null && d.subject!.isNotEmpty) _Info('Subject', d.subject!),
                                  if (d.reference != null && d.reference!.isNotEmpty) _Info('Reference', d.reference!),
                                  if (d.type.isNotEmpty) _Info('Type', d.type),
                                  _Info('Prices', d.includingVat ? 'Including VAT' : 'Excluding VAT'),
                                  if (d.lostReason != null && d.lostReason!.isNotEmpty) _Info('Reject reason', d.lostReason!),
                                ]),
                              ),
                              if (d.remarksBody.isNotEmpty) ...[const SizedBox(height: 12), QuotationCard(title: 'Remarks', child: Text(d.remarksBody, style: const TextStyle(fontSize: 14, height: 1.4, color: AppColors.inkSoft)))],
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
                                      note: l.description ?? (l.warranty == null || l.warranty!.isEmpty ? null : 'Warranty: ${l.warranty}'),
                                      last: i == d.lines.length - 1,
                                    ),
                                ]),
                              ),
                              const SizedBox(height: 12),
                              QuotationCard(
                                title: 'Totals',
                                child: QuotationTotalsTable(subTotal: d.subTotal, discount: d.discount, ait: d.ait, vat: d.vat, total: d.total),
                              ),
                              if (d.remarksFooter.isNotEmpty) ...[const SizedBox(height: 12), QuotationCard(title: 'Remarks', child: Text(d.remarksFooter, style: const TextStyle(fontSize: 14, height: 1.4, color: AppColors.inkSoft)))],
                              if (d.terms.isNotEmpty) ...[const SizedBox(height: 12), QuotationCard(title: 'Terms & Conditions', child: QuotationTermsList(terms: d.terms))],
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

/// A white card with a title.
class QuotationCard extends StatelessWidget {
  const QuotationCard({super.key, required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(20),
          boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
          const SizedBox(height: 8),
          child,
        ]),
      );
}

/// "৳ 536.39 · Quotation Value" on the brand gradient.
class QuotationValueCard extends StatelessWidget {
  const QuotationValueCard({super.key, required this.total, this.label = 'Quotation Value'});
  final double total;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
        decoration: BoxDecoration(gradient: quotationGradient, borderRadius: BorderRadius.circular(18)),
        child: Column(children: [
          FittedBox(child: Text(taka(total), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700, color: Colors.white))),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(fontSize: 15, color: Colors.white)),
        ]),
      );
}

/// Total, Total Discount, Item Total (after discount), Total AIT, Total VAT and Net Total.
class QuotationTotalsTable extends StatelessWidget {
  const QuotationTotalsTable({super.key, required this.subTotal, required this.discount, required this.ait, required this.vat, required this.total});
  final double subTotal, discount, ait, vat, total;

  @override
  Widget build(BuildContext context) {
    Widget row(String label, double v, {bool strong = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Expanded(child: Text(label, style: TextStyle(fontSize: strong ? 15.5 : 14.5, fontWeight: strong ? FontWeight.w700 : FontWeight.w400, color: strong ? AppColors.ink : AppColors.inkSoft))),
            Text(taka(v).replaceFirst('৳ ', ''), style: TextStyle(fontSize: strong ? 16 : 14.5, fontWeight: FontWeight.w700, color: AppColors.ink, fontFeatures: const [FontFeature.tabularFigures()])),
          ]),
        );
    return Column(children: [
      row('Total:', subTotal),
      row('Total Discount:', discount),
      row('Item Total (after discount):', round2(subTotal - discount)),
      row('Total AIT:', ait),
      row('Total VAT:', vat),
      const Divider(height: 14, color: AppColors.line),
      row('Net Total:', total, strong: true),
    ]);
  }
}

/// "1. text", "2. text (optional)".
class QuotationTermsList extends StatelessWidget {
  const QuotationTermsList({super.key, required this.terms});
  final List<QuotationTerm> terms;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final (i, t) in terms.indexed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Text('${i + 1}. ${t.text}${t.optional ? ' (optional)' : ''}', style: const TextStyle(fontSize: 14, height: 1.4, color: AppColors.inkSoft)),
          ),
      ]);
}

/// A quotation line: name, code, quantity, rate, discount and amount.
class QuotationLineTile extends StatelessWidget {
  const QuotationLineTile({
    super.key,
    required this.name,
    required this.code,
    required this.qty,
    required this.uom,
    required this.rate,
    required this.discountPercent,
    required this.vatPercent,
    required this.aitPercent,
    required this.amount,
    this.note,
    this.free = false,
    this.last = false,
    this.onTap,
    this.onDelete,
  });
  final String name, code, uom;
  final double qty, rate, discountPercent, vatPercent, aitPercent, amount;
  final String? note;
  final bool free, last;
  final VoidCallback? onTap, onDelete;

  @override
  Widget build(BuildContext context) {
    final extras = [
      '${quotationQty(qty)} ${uom.toUpperCase()} × ${taka(rate).replaceFirst('৳ ', '')}',
      if (discountPercent > 0 && !free) 'Disc ${quotationQty(discountPercent)}%',
      if (vatPercent > 0) 'VAT ${quotationQty(vatPercent)}%',
      if (aitPercent > 0) 'AIT ${quotationQty(aitPercent)}%',
    ];
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink)),
              const SizedBox(height: 5),
              Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(8)),
                  child: Text(code, style: const TextStyle(fontSize: 12, color: AppColors.inkSoft)),
                ),
                if (free)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: AppColors.success.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
                    child: const Text('FREE', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.success)),
                  ),
                Text(extras.join(' · '), style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
              ]),
              if (note != null) ...[const SizedBox(height: 3), Text(note!, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted))],
            ]),
          ),
          const SizedBox(width: 8),
          Text(taka(amount), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink)),
          if (onDelete != null)
            IconButton(
              tooltip: 'Remove',
              visualDensity: VisualDensity.compact,
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger, size: 20),
            ),
        ]),
      ),
    );
  }
}
