import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'party_due_api.dart';
import 'quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import 'quotation_screen.dart';

String _d(DateTime d) => '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}-${d.year}';

/// Comma groups the Indian way (5,93,500.00), as the report shows them.
String _bdt(double v) {
  final neg = v < 0;
  final parts = v.abs().toStringAsFixed(2).split('.');
  var whole = parts[0];
  if (whole.length > 3) {
    final last3 = whole.substring(whole.length - 3);
    var rest = whole.substring(0, whole.length - 3);
    final groups = <String>[];
    while (rest.length > 2) {
      groups.insert(0, rest.substring(rest.length - 2));
      rest = rest.substring(0, rest.length - 2);
    }
    if (rest.isNotEmpty) groups.insert(0, rest);
    whole = '${groups.join(',')},$last3';
  }
  return '${neg ? '-' : ''}$whole.${parts[1]}';
}

const _saleColor = Color(0xFF2563EB);
const _purchaseColor = Color(0xFF7C3AED);
const _saleGradient = LinearGradient(colors: [Color(0xFF3B82F6), Color(0xFF1D4ED8)], begin: Alignment.topLeft, end: Alignment.bottomRight);
const _purchaseGradient = LinearGradient(colors: [Color(0xFF8B5CF6), Color(0xFF6D28D9)], begin: Alignment.topLeft, end: Alignment.bottomRight);

enum _Sort { amount, name }

/// Account › Customer Due (Customer Wise Due Report): Office, From and To, Generate Report; the
/// sale due of each customer and the purchase due of each supplier, with totals, a category
/// switch (All / Customer / Supplier), a search by party and a sort.
class PartyDueScreen extends StatefulWidget {
  const PartyDueScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PartyDueScreen(auth: auth)));

  @override
  State<PartyDueScreen> createState() => _PartyDueScreenState();
}

class _PartyDueScreenState extends State<PartyDueScreen> {
  late final _api = PartyDueApi(widget.auth.db, userId: widget.auth.user!.id);
  SalesScope? _scope;
  String? _officeId;

  /// null = all, 'CUSTOMER' or 'SUPPLIER' (filters the loaded rows).
  String? _category;
  late DateTime _from = _api.today.subtract(const Duration(days: 31)), _to = _api.today;
  List<PartyDue>? _rows;
  var _term = '';
  var _sort = _Sort.amount;
  var _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    // After the first frame: _generate reads FocusScope, which initState may not.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _generate();
    });
  }

  Future<void> _generate() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final scope = _scope ?? await _api.scope();
      // Both kinds at once; the category chips filter them here.
      final rows = await _api.load(scope, officeId: _officeId, from: _from, to: _to);
      if (mounted) {
        setState(() {
          _scope = scope;
          _rows = rows;
          _loading = false;
        });
      }
    } on SalesException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'The report could not be made: $e';
          _loading = false;
        });
      }
    }
  }

  Future<void> _pickDate(bool from) async {
    final v = from ? _from : _to;
    final p = await showDatePicker(context: context, initialDate: v, firstDate: DateTime(2020), lastDate: DateTime(_api.today.year + 2), helpText: from ? 'From Date' : 'To Date');
    if (p != null) setState(() => from ? _from = p : _to = p);
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Customer Wise Due Report'),
              Expanded(
                child: LogoRefresh(
                  onRefresh: _generate,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(16, 10, 16, 32 + MediaQuery.paddingOf(context).bottom),
                    children: [
                      _filters(),
                      const SizedBox(height: 16),
                      if (_error != null) QuotationProblem(text: _error!, onRetry: _generate),
                      if (rows == null && _error == null)
                        const Padding(padding: EdgeInsets.only(top: 60), child: Center(child: LogoLoader()))
                      else if (rows != null) ..._results(rows),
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

  Widget _filters() {
    final scope = _scope;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Colors.white),
        boxShadow: const [BoxShadow(color: Color(0x121E1B4B), blurRadius: 14, offset: Offset(0, 6))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DropdownButtonFormField<String?>(
          initialValue: _officeId,
          isExpanded: true,
          decoration: salesFieldDecoration('Office', icon: Icons.apartment_rounded),
          items: [
            const DropdownMenuItem<String?>(value: null, child: Text('All offices')),
            for (final o in scope?.offices ?? const <({String id, String name})>[]) DropdownMenuItem<String?>(value: o.id, child: Text(o.name, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (v) => setState(() => _officeId = v),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: SalesTapField(label: 'From Date', value: _d(_from), icon: Icons.calendar_month_rounded, onTap: () => _pickDate(true))),
          const SizedBox(width: 10),
          Expanded(child: SalesTapField(label: 'To Date', value: _d(_to), icon: Icons.calendar_month_rounded, onTap: () => _pickDate(false))),
        ]),
        const SizedBox(height: 14),
        SalesPrimaryButton(label: 'Generate Report', busy: _loading && _rows != null, onPressed: _loading ? null : _generate),
      ]),
    );
  }

  List<Widget> _results(List<PartyDue> all) {
    final customers = [for (final r in all) if (!r.isSupplier) r];
    final suppliers = [for (final r in all) if (r.isSupplier) r];
    final sale = customers.fold(0.0, (s, r) => s + r.sale), purchase = suppliers.fold(0.0, (s, r) => s + r.purchase);
    final t = _term.toLowerCase();
    final shown = [
      for (final r in switch (_category) { 'CUSTOMER' => customers, 'SUPPLIER' => suppliers, _ => all })
        if (t.isEmpty || r.name.toLowerCase().contains(t) || r.code.toLowerCase().contains(t)) r,
    ];
    double due(PartyDue r) => r.isSupplier ? r.purchase : r.sale;
    shown.sort(_sort == _Sort.amount ? (a, b) => due(b).compareTo(due(a)) : (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final top = shown.fold(0.0, (m, r) => due(r) > m ? due(r) : m);
    final office = _scope?.offices.where((o) => o.id == _officeId).firstOrNull?.name ?? 'All offices';
    return [
      Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 10),
        child: Text('$office · ${_d(_from)} to ${_d(_to)}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
      ),
      Row(children: [
        Expanded(child: _TotalCard(label: 'Total Sale Amount', hint: 'Customers owe', amount: sale, parties: customers.length, gradient: _saleGradient, icon: Icons.trending_up_rounded)),
        const SizedBox(width: 12),
        Expanded(child: _TotalCard(label: 'Total Purchase Amount', hint: 'We owe suppliers', amount: purchase, parties: suppliers.length, gradient: _purchaseGradient, icon: Icons.trending_down_rounded)),
      ]),
      const SizedBox(height: 10),
      _NetBar(sale: sale, purchase: purchase),
      const SizedBox(height: 16),
      Row(children: [
        for (final (value, label, count) in [(null, 'All', all.length), ('CUSTOMER', 'Customer', customers.length), ('SUPPLIER', 'Supplier', suppliers.length)]) ...[
          Expanded(child: _Chip(label: label, count: count, selected: _category == value, onTap: () => setState(() => _category = value))),
          if (value != 'SUPPLIER') const SizedBox(width: 8),
        ],
      ]),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
          child: TextField(
            onChanged: (v) => setState(() => _term = v.trim()),
            decoration: InputDecoration(
              hintText: 'Search By Party Name',
              prefixIcon: const Icon(Icons.search_rounded),
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.85),
              contentPadding: const EdgeInsets.symmetric(vertical: 14),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Colors.white)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Colors.white)),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Material(
          color: Colors.white.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => setState(() => _sort = _sort == _Sort.amount ? _Sort.name : _Sort.amount),
            child: SizedBox(
              height: 52,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(_sort == _Sort.amount ? Icons.sort_rounded : Icons.sort_by_alpha_rounded, color: AppColors.accent),
                  const SizedBox(width: 6),
                  Text(_sort == _Sort.amount ? 'Amount' : 'Name', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.accent)),
                ]),
              ),
            ),
          ),
        ),
      ]),
      const SizedBox(height: 12),
      if (shown.isEmpty)
        QuotationEmpty(
          icon: Icons.inbox_rounded,
          title: all.isEmpty ? 'No due found' : 'Nothing found',
          text: all.isEmpty ? 'Nobody owes or is owed anything in this range. Change the dates and generate again.' : 'Try another name or category.',
        )
      else ...[
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text('${shown.length} part${shown.length == 1 ? 'y' : 'ies'} · ৳ ${_bdt(shown.fold(0.0, (s, r) => s + due(r)))}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.inkSoft)),
        ),
        for (final (i, r) in shown.indexed) ...[_PartyCard(rank: i + 1, party: r, share: top > 0 ? due(r) / top : 0), const SizedBox(height: 10)],
      ],
    ];
  }
}

class _TotalCard extends StatelessWidget {
  const _TotalCard({required this.label, required this.hint, required this.amount, required this.parties, required this.gradient, required this.icon});
  final String label, hint;
  final double amount;
  final int parties;
  final Gradient gradient;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
        decoration: BoxDecoration(
          gradient: gradient,
          borderRadius: BorderRadius.circular(22),
          boxShadow: [BoxShadow(color: gradient.colors.last.withValues(alpha: 0.35), blurRadius: 16, offset: const Offset(0, 8))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(11)),
              child: Icon(icon, color: Colors.white, size: 20),
            ),
            const Spacer(),
            Text('$parties', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white)),
            const SizedBox(width: 3),
            Icon(Icons.people_alt_rounded, size: 15, color: Colors.white.withValues(alpha: 0.85)),
          ]),
          const SizedBox(height: 12),
          Text(label, style: TextStyle(fontSize: 12.5, color: Colors.white.withValues(alpha: 0.85))),
          const SizedBox(height: 2),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text('৳ ${_bdt(amount)}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: Colors.white))),
          Text(hint, style: TextStyle(fontSize: 11.5, color: Colors.white.withValues(alpha: 0.75))),
        ]),
      );
}

/// Sale against purchase due, as one bar, with the net.
class _NetBar extends StatelessWidget {
  const _NetBar({required this.sale, required this.purchase});
  final double sale, purchase;

  @override
  Widget build(BuildContext context) {
    final total = sale + purchase;
    final net = sale - purchase;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(18)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Expanded(child: Text('Net position', style: TextStyle(fontSize: 13.5, color: AppColors.inkSoft))),
          Text(
            '${net >= 0 ? 'Receivable' : 'Payable'} ৳ ${_bdt(net.abs())}',
            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: net >= 0 ? _saleColor : _purchaseColor),
          ),
        ]),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            height: 10,
            child: total <= 0
                ? Container(color: const Color(0xFFE8EDF7))
                : Row(children: [
                    if (sale > 0) Expanded(flex: (sale / total * 1000).round().clamp(1, 1000), child: Container(color: _saleColor)),
                    if (purchase > 0) Expanded(flex: (purchase / total * 1000).round().clamp(1, 1000), child: Container(color: _purchaseColor)),
                  ]),
          ),
        ),
        const SizedBox(height: 6),
        Row(children: [
          const _Dot(_saleColor),
          const SizedBox(width: 5),
          Text('Sale ${total > 0 ? (sale / total * 100).toStringAsFixed(0) : 0}%', style: const TextStyle(fontSize: 12, color: AppColors.inkSoft)),
          const SizedBox(width: 14),
          const _Dot(_purchaseColor),
          const SizedBox(width: 5),
          Text('Purchase ${total > 0 ? (purchase / total * 100).toStringAsFixed(0) : 0}%', style: const TextStyle(fontSize: 12, color: AppColors.inkSoft)),
        ]),
      ]),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot(this.color);
  final Color color;

  @override
  Widget build(BuildContext context) => Container(width: 9, height: 9, decoration: BoxDecoration(color: color, shape: BoxShape.circle));
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.count, required this.selected, required this.onTap});
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        decoration: BoxDecoration(
          gradient: selected ? quotationGradient : null,
          color: selected ? null : Colors.white.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: SizedBox(
              height: 42,
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Flexible(child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: selected ? Colors.white : AppColors.inkSoft))),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                  decoration: BoxDecoration(color: selected ? Colors.white.withValues(alpha: 0.25) : const Color(0xFFE8EDF7), borderRadius: BorderRadius.circular(10)),
                  child: Text('$count', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: selected ? Colors.white : AppColors.inkSoft)),
                ),
              ]),
            ),
          ),
        ),
      );
}

class _PartyCard extends StatelessWidget {
  const _PartyCard({required this.rank, required this.party, required this.share});
  final int rank;
  final PartyDue party;

  /// This party's due against the largest shown.
  final double share;

  @override
  Widget build(BuildContext context) {
    final p = party;
    final color = p.isSupplier ? _purchaseColor : _saleColor;
    final amount = p.isSupplier ? p.purchase : p.sale;
    final words = p.name.trim().split(RegExp(r'[\s\-|.&]+')).where((w) => w.isNotEmpty && RegExp('[A-Za-z]').hasMatch(w[0])).toList();
    final initials = words.isEmpty ? '?' : (words.length == 1 ? words.first.substring(0, 1) : '${words[0][0]}${words[1][0]}').toUpperCase();
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [BoxShadow(color: Color(0x0F1E1B4B), blurRadius: 10, offset: Offset(0, 4))],
      ),
      child: Row(children: [
        Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
          child: Text(initials, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: color)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink))),
              const SizedBox(width: 8),
              Text('৳ ${_bdt(amount)}', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: color, fontFeatures: const [FontFeature.tabularFigures()])),
            ]),
            const SizedBox(height: 4),
            Row(children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
                child: Text(p.isSupplier ? 'Supplier · Purchase' : 'Customer · Sale', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color)),
              ),
              if (p.code.isNotEmpty) ...[
                const SizedBox(width: 8),
                Flexible(child: Text(p.code, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: AppColors.inkMuted))),
              ],
              const Spacer(),
              Text('#$rank', style: const TextStyle(fontSize: 12, color: AppColors.inkMuted)),
            ]),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: share.clamp(0, 1).toDouble(), minHeight: 5, color: color, backgroundColor: const Color(0xFFEDF1F8)),
            ),
          ]),
        ),
      ]),
    );
  }
}
