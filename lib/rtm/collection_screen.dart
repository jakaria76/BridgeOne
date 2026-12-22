import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../hr/leave_screen.dart' show HrProblem, leaveDate;
import 'collection_api.dart';
import 'order_api.dart' show paymentMethods;
import 'outlet_api.dart';
import 'outlet_screen.dart' show OptionSheet;
import 'retail_order_api.dart' show SalesAreas;
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';

/// Reads an outlet code: the camera (QR or barcode), or typed.
typedef CodeScanner = Future<String?> Function(BuildContext context);

Future<String?> scanOutletCode(BuildContext context) => Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const OutletCodeScanner()));

BoxDecoration _glass([double radius = 20]) => BoxDecoration(
  borderRadius: BorderRadius.circular(radius),
  gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFF9FAFE), Color(0xFFE9EEFA)]),
  border: Border.all(color: Colors.white.withValues(alpha: 0.9)),
  boxShadow: const [BoxShadow(color: Color(0x1A1E1B4B), blurRadius: 10, offset: Offset(0, 4))],
);

const _gradient = LinearGradient(colors: [Color(0xFF3B4FD8), Color(0xFF6D3FE0)]);

Color _statusColor(PayStatus s) => switch (s) {
  PayStatus.paid => AppColors.success,
  PayStatus.partly => AppColors.warning,
  PayStatus.unpaid => AppColors.danger,
};

/// RTM › Retail Collection: per outlet of a Base Point › Route › Market, what it was invoiced
/// (delivered), paid and still owes in the period, and Collect (at most what it owes).
class RetailCollectionScreen extends StatefulWidget {
  const RetailCollectionScreen({super.key, required this.auth, this.now, this.scanner, this.code});
  final AuthService auth;
  final DateTime? now;
  final CodeScanner? scanner;

  /// An outlet code already scanned (Quick Access › Scan QR): opens on that outlet.
  final String? code;

  static Future<void> open(BuildContext context, AuthService auth, {String? code}) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => RetailCollectionScreen(auth: auth, code: code)));

  @override
  State<RetailCollectionScreen> createState() => _RetailCollectionScreenState();
}

class _RetailCollectionScreenState extends State<RetailCollectionScreen> {
  late final _api = CollectionApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name, now: widget.now);
  SalesAreas? _areas;
  String? _basePoint, _route, _market, _outlet;

  /// The Outlet filter: outlets of the picked area (loaded when the area changes).
  List<({String id, String code, String name})> _outlets = const [];
  String? _outletsOf;
  final _search = TextEditingController();
  CollectionType _type = CollectionType.regular;
  PayStatus? _status;
  CollectionPeriod _period = CollectionPeriod.all;
  List<CollectionRow>? _rows;
  String? _error;
  bool _loading = false;

  /// The filters the shown rows were loaded with (View loads the picked ones).
  String? _viewed;

  String? get _node => _market ?? _route ?? _basePoint;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// A new area: its outlets for the Outlet filter (the picked outlet is cleared).
  Future<void> _areaChanged() async {
    final node = _node;
    setState(() {
      _outlet = null;
      _outlets = const [];
      _outletsOf = node;
    });
    if (node == null) return;
    try {
      final list = await _api.outlets(node);
      if (mounted && _outletsOf == node) setState(() => _outlets = list);
    } on OutletException catch (e) {
      if (mounted) _say(e.message);
    }
  }

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    setState(() => _error = null);
    try {
      final areas = await _api.areas();
      if (!mounted) return;
      setState(() {
        _areas = areas;
        _basePoint = areas.basePoints.firstOrNull?.id;
      });
      _areaChanged();
      if (widget.code != null && mounted) await _scan(widget.code);
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _view() async {
    final node = _node;
    if (node == null) {
      _say('Pick the Base Point.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await _api.sheet(node, period: _period, type: _type, status: _status, outletId: _outlet);
      if (mounted) {
        setState(() {
          _rows = rows;
          _viewed = node;
        });
      }
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _scan([String? given]) async {
    final code = given ?? await (widget.scanner ?? scanOutletCode)(context);
    if (code == null || code.trim().isEmpty || !mounted) return;
    try {
      final found = await _api.findOutlet(code);
      if (!mounted) return;
      setState(() {
        _basePoint = found.path.elementAtOrNull(0) ?? _basePoint;
        _route = found.path.elementAtOrNull(1);
        _market = found.path.elementAtOrNull(2);
        _type = CollectionType.regular;
        _status = null;
      });
      await _areaChanged();
      if (!mounted) return;
      setState(() => _outlet = _outlets.any((o) => o.id == found.outletId) ? found.outletId : null);
      await _view();
      if (!mounted) return;
      final row = _rows?.where((r) => r.outletId == found.outletId).firstOrNull;
      if (row == null) {
        _say('${found.name} has no invoice, collection or due here.');
      } else if (row.due > 0) {
        await _collect(row);
      } else {
        _say('${found.name} owes nothing.');
      }
    } on OutletException catch (e) {
      if (mounted) _say(e.message);
    }
  }

  Future<void> _collect(CollectionRow row) async {
    final saved = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => CollectSheet(api: _api, row: row),
    );
    if (saved != null && mounted) {
      _say('$saved saved.');
      await _view();
    }
  }

  Future<void> _history(CollectionRow row) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => CollectionsSheet(api: _api, row: row, period: _period),
    );
    if (changed == true && mounted) await _view();
  }

  Widget _select(String label, String? value, List<(String, String)> options, ValueChanged<String?> onChanged, {bool clearable = true, String empty = 'All'}) {
    final selected = options.where((o) => o.$1 == value).firstOrNull?.$2;
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: options.isEmpty
          ? null
          : () async {
              final picked = await showModalBottomSheet<(String?,)>(
                context: context,
                isScrollControlled: true,
                showDragHandle: true,
                builder: (_) => OptionSheet<String>(title: label, options: options, value: value, clearable: clearable),
              );
              if (picked != null) onChanged(picked.$1);
            },
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white),
        ),
        child: Row(
          children: [
            Expanded(
              child: selected == null && clearable && empty.isEmpty
                  ? Text(label, style: const TextStyle(fontSize: 16, color: AppColors.inkSoft))
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(label, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                        const SizedBox(height: 2),
                        Text(
                          selected ?? empty,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: selected == null ? AppColors.inkMuted : AppColors.ink),
                        ),
                      ],
                    ),
            ),
            Icon(Icons.expand_more_rounded, color: options.isEmpty ? AppColors.line : AppColors.inkSoft),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final areas = _areas;
    final rows = _rows;
    final words = _search.text.trim().toLowerCase();
    final shown = [
      for (final r in rows ?? const <CollectionRow>[])
        if (words.isEmpty || '${r.name} ${r.code} ${r.phone ?? ''}'.toLowerCase().contains(words)) r,
    ];
    double sum(double Function(CollectionRow r) f) => (rows ?? const <CollectionRow>[]).fold(0, (t, r) => t + f(r));
    List<(String, String)> nodes(String? parent) => [for (final n in areas?.under(parent) ?? const []) (n.id, n.name)];
    return Scaffold(
      body: SoftBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Container(
                color: Colors.white.withValues(alpha: 0.5),
                padding: const EdgeInsets.all(8),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Back',
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'Retail Collection',
                        style: TextStyle(fontSize: 21, fontWeight: FontWeight.w500, color: AppColors.ink),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Scan outlet code',
                      onPressed: areas == null ? null : _scan,
                      icon: const Icon(Icons.qr_code_scanner_rounded, color: AppColors.inkSoft),
                    ),
                  ],
                ),
              ),
              if (_loading) const LinearProgressIndicator(minHeight: 2),
              Expanded(
                child: areas == null && _error == null
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: () async {
                          if (_viewed != null) await _view();
                        },
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(16, 16, 16, 32 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) HrProblem(text: _error!, onRetry: areas == null ? _start : _view),
                            if (areas != null) ...[
                              if (areas.basePoints.isEmpty) const HrProblem(text: 'You are not placed on any Base Point in Sales Setup, so there are no outlets to collect from. Ask the administrator.'),
                              Row(
                                children: [
                                  Expanded(
                                    child: _select('Base Point', _basePoint, [for (final b in areas.basePoints) (b.id, b.name)], (v) {
                                      setState(() {
                                        _basePoint = v;
                                        _route = null;
                                        _market = null;
                                      });
                                      _areaChanged();
                                    }, clearable: false),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: _select('Route', _route, nodes(_basePoint), (v) {
                                      setState(() {
                                        _route = v;
                                        _market = null;
                                      });
                                      _areaChanged();
                                    }, empty: ''),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Expanded(
                                    child: _select('Market', _market, nodes(_route), (v) {
                                      setState(() => _market = v);
                                      _areaChanged();
                                    }, empty: ''),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: _select('Collection Type', _type.name, [for (final t in CollectionType.values) (t.name, collectionTypeNames[t]!)], (v) {
                                      setState(() => _type = CollectionType.values.firstWhere((t) => t.name == v, orElse: () => CollectionType.regular));
                                    }, clearable: false),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Expanded(
                                    child: _select('Status', _status?.name, [for (final s in PayStatus.values) (s.name, payStatusNames[s]!)], (v) {
                                      setState(() => _status = PayStatus.values.where((s) => s.name == v).firstOrNull);
                                    }),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(child: _select('Outlet', _outlet, [for (final o in _outlets) (o.id, '${o.code} · ${o.name}')], (v) => setState(() => _outlet = v))),
                                ],
                              ),
                              const SizedBox(height: 16),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(22),
                                  gradient: _gradient,
                                  boxShadow: const [BoxShadow(color: Color(0x334338CA), blurRadius: 12, offset: Offset(0, 5))],
                                ),
                                child: Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(22),
                                    onTap: _loading ? null : _view,
                                    child: const SizedBox(
                                      height: 58,
                                      child: Center(
                                        child: Text(
                                          'View',
                                          style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: Colors.white),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                              Container(
                                padding: const EdgeInsets.all(4),
                                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(16)),
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    children: [
                                      for (final p in CollectionPeriod.values)
                                        Padding(
                                          padding: const EdgeInsets.only(right: 4),
                                          child: InkWell(
                                            borderRadius: BorderRadius.circular(12),
                                            onTap: () {
                                              setState(() => _period = p);
                                              if (_viewed != null) _view();
                                            },
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                                              decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), gradient: _period == p ? _gradient : null),
                                              child: Text(
                                                collectionPeriodNames[p]!,
                                                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: _period == p ? Colors.white : AppColors.inkSoft),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 14),
                              GridView(
                                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, mainAxisSpacing: 12, crossAxisSpacing: 12, mainAxisExtent: 108),
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                children: [
                                  _Kpi(icon: Icons.account_balance_wallet_rounded, color: AppColors.accent, label: "Today's Collection", value: sum((r) => r.todayCollected)),
                                  _Kpi(icon: Icons.description_rounded, color: AppColors.violet, label: 'Total Invoice', value: sum((r) => r.delivered)),
                                  _Kpi(icon: Icons.payments_rounded, color: AppColors.success, label: 'Total Collection', value: sum((r) => r.collected)),
                                  _Kpi(icon: Icons.error_rounded, color: AppColors.warning, label: 'Total Remaining', value: sum((r) => r.rest)),
                                ],
                              ),
                              const SizedBox(height: 16),
                              if (rows != null && rows.isNotEmpty) ...[
                                TextField(
                                  key: const ValueKey('collection-search'),
                                  controller: _search,
                                  onChanged: (_) => setState(() {}),
                                  decoration: InputDecoration(
                                    hintText: 'Search by outlet name, code or mobile…',
                                    prefixIcon: const Icon(Icons.search_rounded),
                                    suffixIcon: _search.text.isEmpty ? null : IconButton(tooltip: 'Clear search', onPressed: () => setState(_search.clear), icon: const Icon(Icons.close_rounded)),
                                    fillColor: Colors.white.withValues(alpha: 0.85),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
                                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
                                  ),
                                ),
                                const SizedBox(height: 12),
                              ],
                              if (rows == null || rows.isEmpty)
                                _Empty(viewed: rows != null)
                              else if (shown.isEmpty)
                                Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 24),
                                  child: Text(
                                    'No outlet matches "${_search.text.trim()}".',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(color: AppColors.inkMuted),
                                  ),
                                )
                              else
                                for (final r in shown)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 12),
                                    child: CollectionCard(row: r, onCollect: r.due > 0 ? () => _collect(r) : null, onHistory: r.collections > 0 ? () => _history(r) : null),
                                  ),
                            ],
                          ],
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Kpi extends StatelessWidget {
  const _Kpi({required this.icon, required this.color, required this.label, required this.value});
  final IconData icon;
  final Color color;
  final String label;
  final double value;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: _glass(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Row(
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, color: AppColors.inkSoft),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            taka(value).replaceFirst(' ', ''),
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: AppColors.ink),
          ),
        ),
      ],
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty({required this.viewed});
  final bool viewed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 28),
    child: Column(
      children: [
        Container(
          width: 74,
          height: 74,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: const LinearGradient(colors: [Color(0xFFC084FC), Color(0xFF7C3AED)]),
          ),
          child: const Icon(Icons.inbox_rounded, size: 36, color: Colors.white),
        ),
        const SizedBox(height: 14),
        const Text(
          'No collection data available',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.ink),
        ),
        const SizedBox(height: 6),
        Text(
          viewed ? 'No outlet here had an invoice or a collection in this period, and none owes money.' : 'Select filters and tap View to load data.',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 14, color: AppColors.inkMuted),
        ),
      ],
    ),
  );
}

/// An outlet on Retail Collection: invoice, collected, rest and total due, with Collect.
class CollectionCard extends StatelessWidget {
  const CollectionCard({super.key, required this.row, this.onCollect, this.onHistory});
  final CollectionRow row;
  final VoidCallback? onCollect;
  final VoidCallback? onHistory;

  @override
  Widget build(BuildContext context) {
    final r = row;
    final color = _statusColor(r.status);
    Widget cell(String label, double value, {Color? tone}) => Expanded(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted),
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                taka(value),
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: tone ?? AppColors.ink),
              ),
            ),
          ],
        ),
      ),
    );
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _glass(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: const LinearGradient(colors: [Color(0xFFF472B6), Color(0xFFDB2777)]),
                ),
                child: const Icon(Icons.storefront_rounded, color: Colors.white),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      r.name,
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink),
                    ),
                    Text([r.code, ?r.phone].join(' · '), style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted)),
                    if (r.area != null)
                      Text(
                        r.area!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, color: AppColors.inkMuted),
                      ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: color.withValues(alpha: 0.3)),
                ),
                child: Text(
                  payStatusNames[r.status]!,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.75), borderRadius: BorderRadius.circular(14)),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  cell('Invoice', r.delivered),
                  const VerticalDivider(width: 1, color: AppColors.line),
                  cell('Collected', r.collected, tone: AppColors.success),
                  const VerticalDivider(width: 1, color: AppColors.line),
                  cell('Rest', r.rest, tone: r.rest > 0 ? AppColors.warning : null),
                  const VerticalDivider(width: 1, color: AppColors.line),
                  cell('Total Due', r.due, tone: r.due > 0 ? AppColors.danger : null),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            r.sr == null ? r.distributor : 'SR: ${r.sr}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, color: AppColors.inkMuted),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              if (onHistory != null)
                Flexible(
                  child: TextButton.icon(
                    onPressed: onHistory,
                    icon: const Icon(Icons.receipt_long_rounded, size: 18),
                    label: Text('Collections (${r.collections})', overflow: TextOverflow.ellipsis),
                  ),
                ),
              const Spacer(),
              FilledButton.icon(
                style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                onPressed: onCollect,
                icon: const Icon(Icons.account_balance_wallet_rounded, size: 18),
                label: const Text('Collect'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Collect from an outlet: amount (the rest of its invoices, at most all it owes), method,
/// reference and remarks. Pops with the money receipt number.
class CollectSheet extends StatefulWidget {
  const CollectSheet({super.key, required this.api, required this.row});
  final CollectionApi api;
  final CollectionRow row;

  @override
  State<CollectSheet> createState() => _CollectSheetState();
}

class _CollectSheetState extends State<CollectSheet> {
  late final _amount = TextEditingController(text: (widget.row.rest > 0 ? widget.row.rest : widget.row.due).toStringAsFixed(2));
  final _reference = TextEditingController();
  final _remarks = TextEditingController();
  String _method = 'CASH';
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    _remarks.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final amount = double.tryParse(_amount.text.trim()) ?? 0;
    final error = amount <= 0
        ? 'Enter the amount collected.'
        : amount > widget.row.due + 0.005
        ? '${widget.row.name} owes ${taka(widget.row.due)}; collect at most that.'
        : _method != 'CASH' && _reference.text.trim().isEmpty
        ? 'Bank, mobile money and cheque collections need a reference (transaction or cheque no.).'
        : null;
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final saved = await widget.api.collect(widget.row.outletId, amount: amount, method: _method, reference: _reference.text, remarks: _remarks.text);
      if (mounted) Navigator.of(context).pop(saved.number);
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom + MediaQuery.paddingOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Collect · ${r.name}',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink),
            ),
            const SizedBox(height: 2),
            Text('Rest ${taka(r.rest)} · owes ${taka(r.due)} in all', style: const TextStyle(color: AppColors.inkMuted)),
            const SizedBox(height: 14),
            TextField(
              key: const ValueKey('collect-amount'),
              controller: _amount,
              enabled: !_busy,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d{0,10}(\.\d{0,2})?'))],
              decoration: InputDecoration(
                labelText: 'Amount *',
                prefixText: '৳ ',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                suffixIcon: TextButton(onPressed: _busy ? null : () => _amount.text = r.due.toStringAsFixed(2), child: const Text('All due')),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [for (final MapEntry(:key, :value) in paymentMethods.entries) ChoiceChip(label: Text(value), selected: _method == key, onSelected: _busy ? null : (_) => setState(() => _method = key))],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _reference,
              enabled: !_busy,
              maxLength: 100,
              decoration: InputDecoration(
                labelText: _method == 'CASH' ? 'Reference (money receipt no.)' : 'Reference (transaction or cheque no.) *',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
              ),
            ),
            TextField(
              controller: _remarks,
              enabled: !_busy,
              maxLength: 500,
              minLines: 1,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: 'Remarks',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(_error!, style: const TextStyle(color: AppColors.danger)),
              ),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              ),
              onPressed: _busy ? null : _save,
              child: _busy ? const SizedBox(width: 22, height: 22, child: LogoLoader(color: Colors.white)) : const Text('Collect', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ),
    );
  }
}

/// The outlet's collections in the period, with Cancel for the SR's own of today.
class CollectionsSheet extends StatefulWidget {
  const CollectionsSheet({super.key, required this.api, required this.row, required this.period});
  final CollectionApi api;
  final CollectionRow row;
  final CollectionPeriod period;

  @override
  State<CollectionsSheet> createState() => _CollectionsSheetState();
}

class _CollectionsSheetState extends State<CollectionsSheet> {
  List<CollectionEntry>? _rows;
  String? _error;
  String? _busy;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await widget.api.collections(widget.row.outletId, period: widget.period);
      if (mounted) setState(() => _rows = rows);
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _cancel(CollectionEntry c) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Cancel ${c.number}?'),
        content: Text('${widget.row.name} will owe ${taka(c.amount)} again.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Keep')),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Cancel collection', style: TextStyle(color: AppColors.danger)),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() {
      _busy = c.id;
      _error = null;
    });
    try {
      await widget.api.cancel(c.id);
      _changed = true;
      await _load();
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.paddingOf(context).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Collections · ${widget.row.name}',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink),
              ),
              Text('${widget.row.code} · ${collectionPeriodNames[widget.period]}', style: const TextStyle(color: AppColors.inkMuted)),
              const SizedBox(height: 10),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(_error!, style: const TextStyle(color: AppColors.danger)),
                ),
              if (rows == null && _error == null)
                const Center(
                  child: Padding(padding: EdgeInsets.all(16), child: LogoLoader()),
                ),
              if (rows != null)
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final c in rows)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            '${c.number} · ${taka(c.amount)}',
                            style: TextStyle(fontWeight: FontWeight.w600, decoration: c.status == 'CANCELLED' ? TextDecoration.lineThrough : null, color: c.status == 'CANCELLED' ? AppColors.inkMuted : AppColors.ink),
                          ),
                          subtitle: Text([leaveDate(c.date), paymentMethods[c.method] ?? c.method, ?c.reference, ?c.sr, if (c.status == 'CANCELLED') 'Cancelled'].join(' · ')),
                          trailing: c.canCancel
                              ? (_busy == c.id
                                    ? const SizedBox(width: 22, height: 22, child: LogoLoader())
                                    : IconButton(
                                        tooltip: 'Cancel ${c.number}',
                                        onPressed: _busy == null ? () => _cancel(c) : null,
                                        icon: const Icon(Icons.close_rounded, color: AppColors.danger),
                                      ))
                              : null,
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Scans an outlet's QR code or barcode (its outlet code), or lets the code be typed. Also scans
/// other codes: [name] says which, [hint] shows how one looks.
class OutletCodeScanner extends StatefulWidget {
  const OutletCodeScanner({super.key, this.name = 'outlet code', this.hint = 'OUT-00001', this.formats = const [BarcodeFormat.qrCode, BarcodeFormat.code128, BarcodeFormat.code39, BarcodeFormat.ean13]});
  final String name, hint;
  final List<BarcodeFormat> formats;

  @override
  State<OutletCodeScanner> createState() => _OutletCodeScannerState();
}

class _OutletCodeScannerState extends State<OutletCodeScanner> {
  late final _controller = MobileScannerController(formats: widget.formats);
  bool _done = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _found(BarcodeCapture capture) {
    final code = capture.barcodes.map((b) => b.rawValue).whereType<String>().where((v) => v.trim().isNotEmpty).firstOrNull;
    if (code == null || _done) return;
    _done = true;
    Navigator.of(context).pop(code.trim());
  }

  Future<void> _type() async {
    final text = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${widget.name[0].toUpperCase()}${widget.name.substring(1)}'),
        content: TextField(
          controller: text,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(hintText: widget.hint),
          onSubmitted: (v) => Navigator.of(context).pop(v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(context).pop(text.text), child: const Text('Find')),
        ],
      ),
    );
    text.dispose();
    if (code != null && code.trim().isNotEmpty && mounted) Navigator.of(context).pop(code.trim());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
      title: Text('Scan ${widget.name}'),
      actions: [IconButton(tooltip: 'Torch', onPressed: () => _controller.toggleTorch(), icon: const Icon(Icons.flashlight_on_rounded))],
    ),
    body: Stack(
      children: [
        MobileScanner(
          controller: _controller,
          onDetect: _found,
          errorBuilder: (context, error) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'The camera cannot be used (${error.errorCode.name}). Type the ${widget.name} instead.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white),
              ),
            ),
          ),
        ),
        Center(
          child: Container(
            width: 250,
            height: 250,
            decoration: BoxDecoration(
              border: Border.all(color: Colors.white, width: 3),
              borderRadius: BorderRadius.circular(24),
            ),
          ),
        ),
        Positioned(
          left: 24,
          right: 24,
          bottom: 32 + MediaQuery.paddingOf(context).bottom,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: _type,
            icon: const Icon(Icons.keyboard_rounded),
            label: const Text('Type the code'),
          ),
        ),
      ],
    ),
  );
}
