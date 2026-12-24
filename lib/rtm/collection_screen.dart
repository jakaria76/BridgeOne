import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/theme.dart';
import '../hr/leave_screen.dart' show HrProblem, leaveDate;
import 'rtm_style.dart';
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
  color: Colors.white,
  border: Border.all(color: rtmLine),
  boxShadow: const [BoxShadow(color: Color(0x0F0F172A), blurRadius: 10, offset: Offset(0, 4))],
);

Color _statusColor(PayStatus s) => switch (s) {
  PayStatus.paid => AppColors.success,
  PayStatus.partly => AppColors.warning,
  PayStatus.unpaid => AppColors.danger,
};

/// Which outlets the list shows.
enum _Show { due, all, paid }

const _showNames = {_Show.due: 'Has due', _Show.all: 'All', _Show.paid: 'Paid'};

/// RTM › Retail Collection: money the outlets owe for what was delivered to them (invoices),
/// and collecting it. Opens on today's Route with the outlets that owe, those that owe most
/// first; Collect takes at most what an outlet owes and gives a money receipt (RC-…).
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
  String? _basePoint, _route, _market;
  final _search = TextEditingController();
  _Show _show = _Show.due;
  CollectionPeriod _period = CollectionPeriod.all;
  List<CollectionRow>? _rows;
  String? _error;
  bool _loading = false;

  /// Loads in flight: only the last one may show its rows.
  int _ask = 0;

  String? get _node => _market ?? _route ?? _basePoint;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() => _error = null);
    try {
      final areas = await _api.areas();
      final route = await _api.routeToday();
      if (!mounted) return;
      // Today's Route (SR Calendar Setup) when there is one, else the first Base Point.
      final base = route == null ? null : areas.basePoints.where((b) => areas.under(b.id).any((r) => r.id == route)).firstOrNull;
      setState(() {
        _areas = areas;
        _basePoint = base?.id ?? areas.basePoints.firstOrNull?.id;
        _route = base == null ? null : route;
      });
      if (widget.code != null) {
        await _scan(widget.code);
      } else {
        await _load();
      }
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  /// The outlets of the area with the picked period and filter.
  Future<void> _load() async {
    final node = _node;
    if (node == null) return;
    final ask = ++_ask;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await _api.sheet(
        node,
        period: _period,
        type: _show == _Show.due ? CollectionType.due : CollectionType.regular,
        status: _show == _Show.paid ? PayStatus.paid : null,
      );
      rows.sort((a, b) => b.due.compareTo(a.due));
      if (mounted && ask == _ask) setState(() => _rows = rows);
    } on OutletException catch (e) {
      if (mounted && ask == _ask) setState(() => _error = e.message);
    } finally {
      if (mounted && ask == _ask) setState(() => _loading = false);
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
        _show = _Show.all;
        _period = CollectionPeriod.all;
        _search.text = found.code;
      });
      await _load();
      if (!mounted) return;
      final row = _rows?.where((r) => r.outletId == found.outletId).firstOrNull;
      if (row == null) {
        _say('${found.name} has no invoice, collection or due.');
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
    final saved = await showModalBottomSheet<({String number, double due})>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => CollectSheet(api: _api, row: row),
    );
    if (saved != null && mounted) {
      _say('${saved.number} saved. ${saved.due > 0 ? '${row.name} still owes ${taka(saved.due)}.' : '${row.name} owes nothing now.'}');
      await _load();
    }
  }

  Future<void> _history(CollectionRow row) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => CollectionsSheet(api: _api, row: row, period: _period),
    );
    if (changed == true && mounted) await _load();
  }

  Widget _select(String label, String? value, List<(String, String)> options, ValueChanged<String?> onChanged, {bool clearable = true}) {
    final selected = options.where((o) => o.$1 == value).firstOrNull?.$2;
    final enabled = options.isNotEmpty;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: !enabled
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
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: rtmLine)),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: AppColors.inkMuted)),
                  const SizedBox(height: 1),
                  Text(
                    selected ?? 'All',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: selected == null ? AppColors.inkMuted : AppColors.ink),
                  ),
                ],
              ),
            ),
            Icon(Icons.expand_more_rounded, size: 20, color: enabled ? AppColors.inkSoft : AppColors.line),
          ],
        ),
      ),
    );
  }

  Widget _chips<T>(List<T> values, T current, String Function(T) name, ValueChanged<T> onPick) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final v in values)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text(name(v)),
              selected: current == v,
              showCheckmark: false,
              selectedColor: AppColors.accent,
              backgroundColor: Colors.white,
              side: BorderSide(color: current == v ? AppColors.accent : rtmLine),
              labelStyle: TextStyle(color: current == v ? Colors.white : AppColors.inkSoft, fontWeight: FontWeight.w600),
              shape: const StadiumBorder(),
              onSelected: _loading ? null : (_) => onPick(v),
            ),
          ),
      ],
    ),
  );

  Widget _summary(List<CollectionRow> rows) {
    double sum(double Function(CollectionRow r) f) => rows.fold(0, (t, r) => t + f(r));
    final owing = rows.where((r) => r.due > 0).length;
    Widget mini(String label, double value) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.8))),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(taka(value).replaceFirst(' ', ''), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white)),
          ),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF2B3FC7), Color(0xFF5B3FE0)]),
        boxShadow: const [BoxShadow(color: Color(0x332B3FC7), blurRadius: 16, offset: Offset(0, 6))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('TO COLLECT', style: TextStyle(fontSize: 12, letterSpacing: 1, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.8))),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(taka(sum((r) => r.due)), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: Colors.white)),
                    ),
                    Text('$owing ${owing == 1 ? 'outlet owes' : 'outlets owe'}', style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.85))),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(14)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text("Today's Collection", style: TextStyle(fontSize: 11.5, color: Colors.white.withValues(alpha: 0.85))),
                    Text(taka(sum((r) => r.todayCollected)).replaceFirst(' ', ''), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(height: 1, color: Colors.white.withValues(alpha: 0.2)),
          const SizedBox(height: 12),
          Text(collectionPeriodNames[_period]!, style: TextStyle(fontSize: 11.5, letterSpacing: 0.5, color: Colors.white.withValues(alpha: 0.75))),
          const SizedBox(height: 6),
          Row(
            children: [
              mini('Total Invoice', sum((r) => r.delivered)),
              mini('Total Collection', sum((r) => r.collected)),
              mini('Total Remaining', sum((r) => r.rest)),
            ],
          ),
        ],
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
    List<(String, String)> nodes(String? parent) => [for (final n in areas?.under(parent) ?? const []) (n.id, n.name)];
    return Scaffold(
      body: RtmCanvas(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Container(
                decoration: rtmHeaderDecoration,
                padding: rtmHeaderPadding,
                child: Row(
                  children: [
                    IconButton(tooltip: 'Back', onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink)),
                    const SizedBox(width: 12),
                    const Expanded(child: Text('Retail Collection', style: rtmTitleStyle)),
                    IconButton(tooltip: 'Scan outlet code', onPressed: areas == null ? null : _scan, icon: const Icon(Icons.qr_code_scanner_rounded, color: AppColors.inkSoft)),
                  ],
                ),
              ),
              if (_loading && rows != null) const LinearProgressIndicator(minHeight: 2),
              Expanded(
                child: areas == null && _error == null
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _load,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(16, 16, 16, 32 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) HrProblem(text: _error!, onRetry: areas == null ? _start : _load),
                            if (areas != null) ...[
                              if (areas.basePoints.isEmpty) const HrProblem(text: 'You are not placed on any Base Point in Sales Setup, so there are no outlets to collect from. Ask the administrator.'),
                              _summary(rows ?? const []),
                              const SizedBox(height: 14),
                              Row(
                                children: [
                                  Expanded(
                                    child: _select('Base Point', _basePoint, [for (final b in areas.basePoints) (b.id, b.name)], (v) {
                                      setState(() {
                                        _basePoint = v;
                                        _route = null;
                                        _market = null;
                                      });
                                      _load();
                                    }, clearable: false),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: _select('Route', _route, nodes(_basePoint), (v) {
                                      setState(() {
                                        _route = v;
                                        _market = null;
                                      });
                                      _load();
                                    }),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: _select('Market', _market, nodes(_route), (v) {
                                      setState(() => _market = v);
                                      _load();
                                    }),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              _chips<_Show>(_Show.values, _show, (s) => _showNames[s]!, (s) {
                                setState(() => _show = s);
                                _load();
                              }),
                              const SizedBox(height: 8),
                              _chips<CollectionPeriod>(CollectionPeriod.values, _period, (p) => collectionPeriodNames[p]!, (p) {
                                setState(() => _period = p);
                                _load();
                              }),
                              const SizedBox(height: 12),
                              TextField(
                                key: const ValueKey('collection-search'),
                                controller: _search,
                                onChanged: (_) => setState(() {}),
                                decoration: InputDecoration(
                                  hintText: 'Search outlet name, code or mobile',
                                  prefixIcon: const Icon(Icons.search_rounded),
                                  suffixIcon: _search.text.isEmpty ? null : IconButton(tooltip: 'Clear search', onPressed: () => setState(_search.clear), icon: const Icon(Icons.close_rounded)),
                                  filled: true,
                                  fillColor: Colors.white,
                                  contentPadding: const EdgeInsets.symmetric(vertical: 14),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: rtmLine)),
                                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: rtmLine)),
                                ),
                              ),
                              const SizedBox(height: 12),
                              if (rows == null && _error == null)
                                const Padding(padding: EdgeInsets.all(32), child: Center(child: LogoLoader()))
                              else if (rows != null && rows.isEmpty)
                                _Empty(show: _show)
                              else if (rows != null && shown.isEmpty)
                                Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 24),
                                  child: Text('No outlet matches "${_search.text.trim()}".', textAlign: TextAlign.center, style: const TextStyle(color: AppColors.inkMuted)),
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

class _Empty extends StatelessWidget {
  const _Empty({required this.show});
  final _Show show;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 28),
    child: Column(
      children: [
        Container(
          width: 74,
          height: 74,
          decoration: BoxDecoration(color: AppColors.success.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(22)),
          child: Icon(show == _Show.due ? Icons.task_alt_rounded : Icons.inbox_rounded, size: 36, color: show == _Show.due ? AppColors.success : AppColors.inkMuted),
        ),
        const SizedBox(height: 14),
        Text(
          show == _Show.due ? 'Nothing to collect here' : 'No collection data available',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.ink),
        ),
        const SizedBox(height: 6),
        Text(
          show == _Show.due ? 'No outlet in this area owes money. Pick another Route, or All.' : 'No outlet here had an invoice or a collection in this period.',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 14, color: AppColors.inkMuted),
        ),
      ],
    ),
  );
}

/// An outlet on Retail Collection: what it owes (big), its invoice, collected and rest in the
/// period, with Collect and its collections.
class CollectionCard extends StatelessWidget {
  const CollectionCard({super.key, required this.row, this.onCollect, this.onHistory});
  final CollectionRow row;
  final VoidCallback? onCollect;
  final VoidCallback? onHistory;

  @override
  Widget build(BuildContext context) {
    final r = row;
    final color = _statusColor(r.status);
    final initial = r.name.trim().isEmpty ? '?' : r.name.trim()[0].toUpperCase();
    Widget cell(String label, double value, {Color? tone}) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: AppColors.inkMuted)),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(taka(value), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: tone ?? AppColors.ink)),
          ),
        ],
      ),
    );
    return Container(
      decoration: _glass(20),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned(left: 0, top: 0, bottom: 0, width: 5, child: ColoredBox(color: color)),
          Padding(
            padding: const EdgeInsets.fromLTRB(19, 14, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(13)),
                      child: Text(initial, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: color)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(r.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                          Text([r.code, ?r.phone].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                          if (r.area != null) Text(r.area!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
                      child: Text(payStatusNames[r.status]!, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color)),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  decoration: BoxDecoration(color: r.due > 0 ? AppColors.danger.withValues(alpha: 0.06) : AppColors.success.withValues(alpha: 0.07), borderRadius: BorderRadius.circular(14)),
                  child: Row(
                    children: [
                      Expanded(child: Text('Total Due', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: r.due > 0 ? AppColors.danger : AppColors.success))),
                      Text(taka(r.due), style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: r.due > 0 ? AppColors.danger : AppColors.success)),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    cell('Invoice', r.delivered),
                    cell('Collected', r.collected, tone: AppColors.success),
                    cell('Rest', r.rest, tone: r.rest > 0 ? AppColors.warning : null),
                  ],
                ),
                if (r.sr != null) ...[
                  const SizedBox(height: 8),
                  Text('SR: ${r.sr}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    if (onHistory != null) ...[
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                          onPressed: onHistory,
                          icon: const Icon(Icons.receipt_long_rounded, size: 18),
                          label: Text('Collections (${r.collections})', maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(minimumSize: const Size(0, 46), backgroundColor: AppColors.accent, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                        onPressed: onCollect,
                        icon: const Icon(Icons.account_balance_wallet_rounded, size: 18),
                        label: const Text('Collect', style: TextStyle(fontWeight: FontWeight.w600)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Collect from an outlet: amount (quick picks: the rest of its invoices, or all it owes),
/// how it was paid, reference and remarks. Pops with the money receipt number and what the
/// outlet still owes.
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
  void initState() {
    super.initState();
    _amount.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    _remarks.dispose();
    super.dispose();
  }

  double get _value => double.tryParse(_amount.text.trim()) ?? 0;

  Future<void> _save() async {
    final amount = _value;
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
      if (mounted) Navigator.of(context).pop(saved);
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    final left = r.due - _value;
    Widget quick(String label, double value) => ActionChip(
      label: Text('$label ${taka(value)}'),
      onPressed: _busy ? null : () => _amount.text = value.toStringAsFixed(2),
      backgroundColor: AppColors.accentSoft,
      side: BorderSide.none,
      labelStyle: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.accent),
      shape: const StadiumBorder(),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom + MediaQuery.paddingOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Collect · ${r.name}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink)),
            Text(r.code, style: const TextStyle(color: AppColors.inkMuted)),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: AppColors.danger.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(14)),
              child: Row(
                children: [
                  const Expanded(child: Text('Owes now', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.danger))),
                  Text(taka(r.due), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AppColors.danger)),
                ],
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              key: const ValueKey('collect-amount'),
              controller: _amount,
              enabled: !_busy,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d{0,10}(\.\d{0,2})?'))],
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              decoration: InputDecoration(labelText: 'Amount *', prefixText: '৳ ', border: OutlineInputBorder(borderRadius: BorderRadius.circular(14))),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (r.rest > 0 && (r.rest - r.due).abs() > 0.005) quick('Rest', r.rest),
                quick('All due', r.due),
              ],
            ),
            if (_value > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  left < -0.005 ? 'More than it owes.' : (left <= 0.005 ? 'It will owe nothing after this.' : 'It will still owe ${taka(left)}.'),
                  style: TextStyle(fontSize: 13, color: left < -0.005 ? AppColors.danger : AppColors.inkMuted),
                ),
              ),
            const SizedBox(height: 14),
            const Text('Paid by', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.inkSoft)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final MapEntry(:key, :value) in paymentMethods.entries)
                  ChoiceChip(
                    label: Text(value),
                    selected: _method == key,
                    showCheckmark: false,
                    selectedColor: AppColors.accent,
                    backgroundColor: Colors.white,
                    side: BorderSide(color: _method == key ? AppColors.accent : rtmLine),
                    labelStyle: TextStyle(color: _method == key ? Colors.white : AppColors.inkSoft, fontWeight: FontWeight.w600),
                    shape: const StadiumBorder(),
                    onSelected: _busy ? null : (_) => setState(() => _method = key),
                  ),
              ],
            ),
            const SizedBox(height: 14),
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
              decoration: InputDecoration(labelText: 'Remarks', border: OutlineInputBorder(borderRadius: BorderRadius.circular(14))),
            ),
            if (_error != null)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: AppColors.danger.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
                child: Text(_error!, style: const TextStyle(color: AppColors.danger)),
              ),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
              onPressed: _busy ? null : _save,
              child: _busy
                  ? const SizedBox(width: 22, height: 22, child: LogoLoader(color: Colors.white))
                  : Text(_value > 0 ? 'Collect ${taka(_value)}' : 'Collect', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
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
