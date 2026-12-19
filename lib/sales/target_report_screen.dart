import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'order_screen.dart' show orderDate;
import 'quotation_form_screen.dart';
import 'quotation_screen.dart';
import 'target_report_api.dart';

String _plain(double v) => taka(v).replaceFirst('৳ ', '');

/// Sales › Sales Target Report: Office, Target Name, Employee, Designation, From / To and
/// "Customer Group", then View; a card per sales force with target, achievement, collection
/// and commission.
class TargetReportScreen extends StatefulWidget {
  const TargetReportScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TargetReportScreen(auth: auth)));

  @override
  State<TargetReportScreen> createState() => _TargetReportScreenState();
}

class _TargetReportScreenState extends State<TargetReportScreen> {
  late final _api = SalesTargetReportApi(widget.auth.db, userId: widget.auth.user!.id);
  SalesScope? _scope;
  TargetFilters? _filters;
  String? _officeId, _planId, _personId, _designation;
  late DateTime _from = _api.today.subtract(const Duration(days: 30)), _to = _api.today;
  var _byGroup = false;
  List<TargetReportRow>? _rows;
  var _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final scope = await _api.scope();
      final filters = await _api.filters(scope);
      if (!mounted) return;
      setState(() {
        _scope = scope;
        _filters = filters;
      });
      await _view();
    } on SalesException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    }
  }

  Future<void> _view() async {
    final scope = _scope;
    if (scope == null) return _start();
    if (_to.isBefore(_from)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('From Date must be on or before To Date.')));
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await _api.report(scope, officeId: _officeId, planId: _planId, salesPersonId: _personId, designation: _designation, from: _from, to: _to, byCustomerGroup: _byGroup);
      if (mounted) {
        setState(() {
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
    }
  }

  Future<String?> _pick(String title, List<({String id, String label})> options) => showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        builder: (_) => _PickSheet(title: title, options: options),
      );

  @override
  Widget build(BuildContext context) {
    final f = _filters;
    final scope = _scope;
    String? labelOf(List<({String id, String name})> list, String? id) => list.where((e) => e.id == id).firstOrNull?.name;
    Widget field(String label, String? value, VoidCallback? onTap, {IconData icon = Icons.keyboard_arrow_down_rounded}) => SalesTapField(label: label, value: value, placeholder: label, icon: icon, onTap: onTap);
    Widget date(String label, DateTime v, ValueChanged<DateTime> set) => field(label, quotationDate(v), () async {
          final p = await showDatePicker(context: context, initialDate: v, firstDate: DateTime(2020), lastDate: DateTime(_api.today.year + 2), helpText: label);
          if (p != null) setState(() => set(p));
        }, icon: Icons.calendar_month_rounded);
    final rows = _rows;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Sales Target Report'),
              Expanded(
                child: LogoRefresh(
                  onRefresh: _view,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(16, 14, 16, 32 + MediaQuery.paddingOf(context).bottom),
                    children: [
                      Row(children: [
                        Expanded(
                          child: field('Office', scope == null ? null : labelOf(scope.offices, _officeId), scope == null
                              ? null
                              : () async {
                                  final v = await _pick('Office', [(id: '', label: 'All offices'), for (final o in scope.offices) (id: o.id, label: o.name)]);
                                  if (v != null) setState(() => _officeId = v.isEmpty ? null : v);
                                }),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: field('Target Name', f == null ? null : labelOf(f.plans, _planId), f == null
                              ? null
                              : () async {
                                  final v = await _pick('Target Name', [(id: '', label: 'All targets'), for (final p in f.plans) (id: p.id, label: p.name)]);
                                  if (v != null) setState(() => _planId = v.isEmpty ? null : v);
                                }),
                        ),
                      ]),
                      const SizedBox(height: 12),
                      Row(children: [
                        Expanded(
                          child: field('Employee', f?.salesPersons.where((p) => p.id == _personId).firstOrNull?.name, f == null
                              ? null
                              : () async {
                                  final v = await _pick('Employee', [
                                    (id: '', label: 'All employees'),
                                    for (final p in f.salesPersons) (id: p.id, label: p.designation == null ? p.name : '${p.name} · ${p.designation}'),
                                  ]);
                                  if (v != null) setState(() => _personId = v.isEmpty ? null : v);
                                }),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: field('Designation', _designation, f == null
                              ? null
                              : () async {
                                  final v = await _pick('Designation', [(id: '', label: 'All designations'), for (final d in f.designations) (id: d, label: d)]);
                                  if (v != null) setState(() => _designation = v.isEmpty ? null : v);
                                }),
                        ),
                      ]),
                      const SizedBox(height: 12),
                      Row(children: [
                        Expanded(child: date('From Date', _from, (v) => _from = v)),
                        const SizedBox(width: 10),
                        Expanded(child: date('To Date', _to, (v) => _to = v)),
                      ]),
                      const SizedBox(height: 6),
                      CheckboxListTile(
                        value: _byGroup,
                        onChanged: (v) => setState(() => _byGroup = v ?? false),
                        controlAffinity: ListTileControlAffinity.leading,
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Customer Group', style: TextStyle(fontSize: 16, color: AppColors.inkSoft)),
                      ),
                      const SizedBox(height: 6),
                      SalesPrimaryButton(label: 'View', busy: _loading && _scope != null, onPressed: _loading ? null : _view),
                      const SizedBox(height: 18),
                      if (_error != null) QuotationProblem(text: _error!, onRetry: _view),
                      if (_loading && rows == null)
                        const Padding(padding: EdgeInsets.only(top: 40), child: Center(child: LogoLoader()))
                      else if (rows != null && rows.isEmpty && _error == null)
                        const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No Data Found', text: 'Change the filters above and search again.')
                      else if (rows != null) ...[
                        _Summary(rows: rows),
                        const SizedBox(height: 10),
                        for (final r in rows) ...[_RowCard(row: r), const SizedBox(height: 10)],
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

class _Summary extends StatelessWidget {
  const _Summary({required this.rows});
  final List<TargetReportRow> rows;

  @override
  Widget build(BuildContext context) {
    final collection = round2(rows.fold(0.0, (s, r) => s + r.collection));
    final commission = round2(rows.fold(0.0, (s, r) => s + r.commission));
    final split = rows.any((r) => r.split);
    return Row(children: [
      Expanded(child: Text('${rows.length} row${rows.length == 1 ? '' : 's'} · collection ${_plain(collection)}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft))),
      if (!split) Text('Commission ${_plain(commission)}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.success)),
    ]);
  }
}

class _RowCard extends StatelessWidget {
  const _RowCard({required this.row});
  final TargetReportRow row;

  @override
  Widget build(BuildContext context) {
    final r = row;
    final qty = r.basis == 'QUANTITY';
    String fig(double v) => qty ? quotationQty(v) : _plain(v);
    final pct = r.percent;
    final color = pct >= 100 ? AppColors.success : (pct >= 50 ? AppColors.warning : AppColors.danger);
    Widget cell(String label, String value, {Color? c}) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(fontSize: 12, color: AppColors.inkMuted)),
            FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c ?? AppColors.ink))),
          ]),
        );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.94), borderRadius: BorderRadius.circular(20), boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(r.salesPerson, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink)),
              Text([if (r.designation != null) r.designation!, if (r.customerGroup != null) r.customerGroup!].join(' · '), style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
            ]),
          ),
          Text('${pct.toStringAsFixed(pct == pct.roundToDouble() ? 0 : 2)}%', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: color)),
        ]),
        const SizedBox(height: 4),
        Text('${r.planName} · ${SalesTargetReportApi.basisLabels[r.basis] ?? r.basis} · ${orderDate(r.start)} – ${orderDate(r.end)}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(value: (pct / 100).clamp(0, 1).toDouble(), minHeight: 8, color: color, backgroundColor: AppColors.line),
        ),
        const SizedBox(height: 10),
        Row(children: [cell('Target', fig(r.target)), cell('Achieved', fig(r.achieved), c: color), cell('Collection', _plain(r.collection))]),
        const SizedBox(height: 8),
        Row(children: [
          cell('Min. Collection', _plain(r.minimumCollection)),
          cell('Commission Rate', r.commissionBasis == 'PERCENT' ? '${quotationQty(r.commissionRate)}%' : _plain(r.commissionRate)),
          cell('Commission', r.split ? '—' : (r.earned ? _plain(r.commission) : 'Not earned'), c: r.split ? null : (r.earned ? AppColors.success : AppColors.inkMuted)),
        ]),
      ]),
    );
  }
}

class _PickSheet extends StatefulWidget {
  const _PickSheet({required this.title, required this.options});
  final String title;
  final List<({String id, String label})> options;

  @override
  State<_PickSheet> createState() => _PickSheetState();
}

class _PickSheetState extends State<_PickSheet> {
  var _term = '';

  @override
  Widget build(BuildContext context) {
    final t = _term.toLowerCase();
    final found = [for (final o in widget.options) if (t.isEmpty || o.label.toLowerCase().contains(t)) o];
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + MediaQuery.viewInsetsOf(context).bottom),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.6,
          child: Column(children: [
            Text(widget.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
            if (widget.options.length > 8) ...[
              const SizedBox(height: 8),
              TextField(onChanged: (v) => setState(() => _term = v.trim()), decoration: InputDecoration(hintText: 'Search', prefixIcon: const Icon(Icons.search_rounded), border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)))),
            ],
            const SizedBox(height: 6),
            Expanded(
              child: ListView.separated(
                itemCount: found.length,
                separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.line),
                itemBuilder: (_, i) => ListTile(title: Text(found[i].label), onTap: () => Navigator.pop(context, found[i].id)),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
