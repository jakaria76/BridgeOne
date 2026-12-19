import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../profile/profile_photo.dart' show ProfilePhotos;
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField;
import '../sales/quotation_screen.dart';
import '../sales/sales_pricing.dart' show salesDay;
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'inventory_widgets.dart';
import 'store_issue_api.dart';
import 'store_issue_details_screen.dart';
import 'store_issue_form_screen.dart';
import 'store_requisition_api.dart';
import 'store_requisition_screen.dart' show StoreRequisitionCard, StoreRequisitionDetailsScreen;
import 'transfer_request_api.dart' show SalesException, SalesScope;

/// A null date or type does not limit the list.
typedef _Filter = ({DateTime? from, DateTime? to, String? type});

const _all = (from: null, to: null, type: null);

String _or(String? v) => (v ?? '').trim().isEmpty ? 'N/A' : v!.trim();

/// Inventory › Store Issue: the approved requisitions that wait for stock, and what was
/// issued. "+ Direct Store Issue" gives stock out without a requisition.
class StoreIssueScreen extends StatefulWidget {
  const StoreIssueScreen({super.key, required this.auth, this.now, this.picker = pickIssueFile});
  final AuthService auth;
  final IssueFilePicker picker;
  final DateTime? now;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoreIssueScreen(auth: auth)));

  @override
  State<StoreIssueScreen> createState() => _StoreIssueScreenState();
}

class _StoreIssueScreenState extends State<StoreIssueScreen> {
  late final _api = StoreIssueApi(widget.auth.db, userId: widget.auth.user!.id, now: widget.now, store: ProfilePhotos.store);
  final _search = TextEditingController();

  /// 0 = Approved Requisition List, 1 = Issued Item; each has its own filter.
  var _tab = 0;
  final _filters = <_Filter>[_all, _all];
  SalesScope? _scope;
  List<StoreRequisition>? _approved;
  List<StoreIssue>? _issued;
  String? _error;

  /// Counts the loads, so an older answer never replaces a newer one.
  var _round = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final round = ++_round;
    setState(() => _error = null);
    try {
      final scope = _scope ?? await _api.scope();
      if (!mounted) return;
      if (_scope == null) setState(() => _scope = scope);
      final [approved as List<StoreRequisition>, issued as List<StoreIssue>] = await Future.wait<Object>([_api.approved(scope), _api.issued(scope)]);
      if (!mounted || round != _round) return;
      setState(() {
        _approved = approved;
        _issued = issued;
      });
    } on SalesException catch (e) {
      if (mounted && round == _round) setState(() => _error = e.message);
    }
  }

  Future<void> _saved(Future<String?> form) async {
    final number = await form;
    if (!mounted) return;
    if (number != null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('$number saved.')));
    }
    // Also after leaving the form: it may have been refused because the stock was issued elsewhere.
    await _load();
  }

  Future<void> _view(StoreIssue issue) async {
    final deleted = await StoreIssueDetailsScreen.open(context, api: _api, scope: _scope!, row: issue);
    if (deleted != true || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('${issue.number} deleted. Its stock is back in ${issue.warehouse}.')));
    await _load();
  }

  Future<void> _openFilter() async {
    FocusScope.of(context).unfocus();
    final tab = _tab;
    final picked = await showModalBottomSheet<_Filter>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _FilterSheet(initial: _filters[tab], today: _api.today, types: tab == 1),
    );
    if (picked != null && mounted) setState(() => _filters[tab] = picked);
  }

  bool _within(DateTime date) {
    final f = _filters[_tab], day = salesDay(date);
    return (f.from == null || day.compareTo(salesDay(f.from!)) >= 0) && (f.to == null || day.compareTo(salesDay(f.to!)) <= 0);
  }

  List<Widget> _cards() {
    final scope = _scope!;
    if (_tab == 0) {
      return [
        for (final r in _approved!)
          if (_within(r.date) && r.matches(_search.text))
            StoreRequisitionCard(row: r, links: [
              InventoryLink('View', Icons.visibility_rounded, () => StoreRequisitionDetailsScreen.open(context, api: _api.requisitions, scope: scope, row: r)),
              InventoryLink('Issue', Icons.add_circle_rounded, scope.may('create') ? () => _saved(StoreIssueFormScreen.open(context, api: _api, scope: scope, requisition: r, picker: widget.picker)) : null, color: const Color(0xFF16A34A)),
            ]),
      ];
    }
    final type = _filters[1].type;
    return [
      for (final i in _issued!)
        if (_within(i.date) && (type == null || i.forType == type) && i.matches(_search.text))
          InventoryDocumentCard(
            number: i.number,
            pill: i.cancelled ? const InventoryPill('Cancelled', AppColors.danger) : null,
            subtitle: '${salesDay(i.date)} · ${i.requisition.isEmpty ? 'Direct' : i.requisition}',
            party: '${_or(i.forType)}: ${_or(i.forName)}',
            // The remarks of a production requisition name the document already.
            notes: [i.remarks ?? '', if (i.reference.isNotEmpty && !(i.remarks ?? '').contains(i.reference)) 'Production Entry: ${i.reference}'],
            links: [InventoryLink('View', Icons.visibility_rounded, () => _view(i))],
          ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final loaded = _approved != null;
    final cards = loaded ? _cards() : const <Widget>[];
    final narrowed = _filters[_tab] != _all || _search.text.trim().isNotEmpty;
    return Scaffold(
      floatingActionButton: _scope?.may('create') ?? false ? SalesGradientFab(label: 'Direct Store Issue', onPressed: () => _saved(DirectStoreIssueScreen.open(context, api: _api, scope: _scope!, picker: widget.picker))) : null,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Store Issue'),
              InventoryTabs(labels: const ['Approved Requisition List', 'Issued Item'], selected: _tab, onSelect: (i) => setState(() => _tab = i)),
              InventorySearchBar(controller: _search, hint: 'Search', onChanged: (_) => setState(() {}), onFilter: _openFilter, filtered: _filters[_tab] != _all),
              Expanded(
                child: !loaded && _error == null
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _load,
                        child: ListView(
                          key: ValueKey(_tab),
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(12, 8, 12, 100 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
                            if (loaded && cards.isEmpty)
                              narrowed
                                  ? const QuotationEmpty(icon: Icons.inbox_rounded, title: 'Nothing found', text: 'Change the search or the filter to see more.')
                                  : _tab == 0
                                      ? const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No approved requisitions', text: 'Approved store requisitions waiting for stock appear here.')
                                      : const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No issued items', text: 'Stock issued from the store appears here.'),
                            for (final c in cards) Padding(padding: const EdgeInsets.only(bottom: 12), child: c),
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

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.initial, required this.today, required this.types});
  final _Filter initial;
  final DateTime today;

  /// Also by user type.
  final bool types;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late DateTime? _from = widget.initial.from, _to = widget.initial.to;
  late String? _type = widget.initial.type;

  Widget _date(String label, DateTime? value, ValueChanged<DateTime> set) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: SalesTapField(
          label: label,
          value: value == null ? 'Any date' : orderDate(value),
          icon: Icons.calendar_month_rounded,
          onTap: () async {
            final p = await showDatePicker(context: context, initialDate: value ?? widget.today, firstDate: DateTime(2020), lastDate: DateTime(widget.today.year + 2), helpText: label);
            if (p != null && mounted) setState(() => set(p));
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    final wrong = _from != null && _to != null && _to!.isBefore(_from!);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Filter', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
          const SizedBox(height: 16),
          _date('From Date', _from, (v) => _from = v),
          _date('To Date', _to, (v) => _to = v),
          if (wrong) const Padding(padding: EdgeInsets.only(bottom: 12), child: Text('From Date must be on or before To Date.', style: TextStyle(fontSize: 13, color: AppColors.danger))),
          if (widget.types)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: SalesTapField(
                label: 'User Type',
                value: _type ?? 'All',
                icon: Icons.keyboard_arrow_down_rounded,
                onTap: () async {
                  final p = await pickInventory<String>(context, 'User Type', [for (final t in requisitionForTypes) (value: t, title: t, subtitle: null, search: '')], clearable: true);
                  if (p != null && mounted) setState(() => _type = p.value);
                },
              ),
            ),
          const SizedBox(height: 4),
          Row(children: [
            Expanded(child: InventoryResetButton(onPressed: () => Navigator.pop<_Filter>(context, _all))),
            const SizedBox(width: 10),
            Expanded(child: SalesPrimaryButton(label: 'View', onPressed: wrong ? null : () => Navigator.pop<_Filter>(context, (from: _from, to: _to, type: _type)))),
          ]),
        ]),
      ),
    );
  }
}
