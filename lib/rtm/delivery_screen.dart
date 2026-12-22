import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../hr/leave_screen.dart' show HrProblem, leaveDate;
import 'collection_api.dart';
import 'collection_screen.dart' show CodeScanner, scanOutletCode;
import 'delivery_api.dart';
import 'outlet_api.dart';
import 'outlet_screen.dart' show OptionSheet;
import 'retail_order_api.dart' show SalesAreas;
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';

BoxDecoration _glass([double radius = 20]) => BoxDecoration(
  borderRadius: BorderRadius.circular(radius),
  gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFF9FAFE), Color(0xFFE9EEFA)]),
  border: Border.all(color: Colors.white.withValues(alpha: 0.9)),
  boxShadow: const [BoxShadow(color: Color(0x1A1E1B4B), blurRadius: 10, offset: Offset(0, 4))],
);

const _gradient = LinearGradient(colors: [Color(0xFF3B4FD8), Color(0xFF6D3FE0)]);

String _qty(double n) => n == n.roundToDouble() ? n.toStringAsFixed(0) : n.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '');

Color _statusColor(String s) => switch (s) {
  'COMPLETED' => AppColors.success,
  'APPROVED' => AppColors.warning,
  'PENDING' => AppColors.accent,
  _ => AppColors.danger,
};

/// RTM › Retail Delivery (Order Wise): the retail orders of a Base Point › Route › Market served
/// by a distributor between two dates. Tick orders and Clear Order delivers everything open on
/// each; Deliver delivers one order line by line. Stock leaves the distributor and the outlet owes it.
class RetailDeliveryScreen extends StatefulWidget {
  const RetailDeliveryScreen({super.key, required this.auth, this.now, this.scanner, this.code});
  final AuthService auth;
  final DateTime? now;
  final CodeScanner? scanner;

  /// An outlet code already scanned (Quick Access › Scan QR): opens on that outlet.
  final String? code;

  static Future<void> open(BuildContext context, AuthService auth, {String? code}) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => RetailDeliveryScreen(auth: auth, code: code)));

  @override
  State<RetailDeliveryScreen> createState() => _RetailDeliveryScreenState();
}

class _RetailDeliveryScreenState extends State<RetailDeliveryScreen> {
  late final _api = DeliveryApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name, now: widget.now);
  late final _finder = CollectionApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name, now: widget.now);
  SalesAreas? _areas;
  String? _basePoint, _route, _market, _distributor;
  List<Distributor>? _distributors;
  late DateTime _from = _api.today, _to = _api.today;
  DeliveryStatus? _status;
  List<DeliveryOrder>? _rows;
  final _picked = <String>{};
  final _search = TextEditingController();
  String? _error;
  bool _loading = false;

  /// Bumped on every load, so an older answer never replaces a newer one.
  int _ticket = 0;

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
      if (!mounted) return;
      setState(() {
        _areas = areas;
        _basePoint = areas.basePoints.firstOrNull?.id;
      });
      await _areaChanged();
      if (widget.code != null && mounted) await _scan(widget.code);
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  /// A new area: its distributors ("Delivered By" keeps its pick while it serves the area, and
  /// takes the only one), then the orders.
  Future<void> _areaChanged() async {
    final node = _node;
    setState(() {
      _distributors = null;
      _rows = null;
      _picked.clear();
    });
    if (node == null) return;
    try {
      final list = await _api.distributors(node);
      if (!mounted || node != _node) return;
      setState(() {
        _distributors = list;
        _distributor = list.any((d) => d.id == _distributor) ? _distributor : (list.length == 1 ? list.single.id : null);
      });
      await _load();
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _load() async {
    final node = _node, distributor = _distributor;
    if (node == null || distributor == null) {
      setState(() => _rows = null);
      return;
    }
    final ticket = ++_ticket;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await _api.sheet(node, distributorId: distributor, from: _from, to: _to, status: _status);
      if (!mounted || ticket != _ticket) return;
      setState(() {
        _rows = rows;
        _picked.retainWhere((id) => rows.any((o) => o.id == id && o.deliverable));
      });
    } on OutletException catch (e) {
      if (mounted && ticket == _ticket) setState(() => _error = e.message);
    } finally {
      if (mounted && ticket == _ticket) setState(() => _loading = false);
    }
  }

  Future<void> _scan([String? given]) async {
    final code = given ?? await (widget.scanner ?? scanOutletCode)(context);
    if (code == null || code.trim().isEmpty || !mounted) return;
    try {
      final found = await _finder.findOutlet(code);
      if (!mounted) return;
      setState(() {
        _basePoint = found.path.elementAtOrNull(0) ?? _basePoint;
        _route = found.path.elementAtOrNull(1);
        _market = found.path.elementAtOrNull(2);
        _search.text = found.code;
      });
      await _areaChanged();
      if (!mounted) return;
      final rows = _shown;
      if (_distributor == null) {
        _say('Pick Delivered By to see ${found.name}\'s orders.');
      } else if (rows.isEmpty) {
        _say('${found.name} has no order to deliver in these dates.');
      } else if (rows.where((o) => o.deliverable).length == 1) {
        await _deliver(rows.firstWhere((o) => o.deliverable));
      }
    } on OutletException catch (e) {
      if (mounted) _say(e.message);
    }
  }

  List<DeliveryOrder> get _shown {
    final words = _search.text.trim().toLowerCase();
    return [
      for (final o in _rows ?? const <DeliveryOrder>[])
        if (words.isEmpty || '${o.outletName} ${o.outletCode} ${o.phone ?? ''} ${o.number}'.toLowerCase().contains(words)) o,
    ];
  }

  Future<void> _pickDate({required bool from}) async {
    final today = _api.today;
    final picked = await showDatePicker(context: context, initialDate: from ? _from : _to, firstDate: DateTime.utc(today.year - 2), lastDate: DateTime.utc(today.year + 1, 12, 31), helpText: from ? 'From date' : 'To date');
    if (picked == null || !mounted) return;
    final day = DateTime.utc(picked.year, picked.month, picked.day);
    setState(() {
      if (from) {
        _from = day;
        if (_to.isBefore(day)) _to = day;
      } else {
        _to = day;
        if (_from.isAfter(day)) _from = day;
      }
    });
    await _load();
  }

  Future<void> _deliver(DeliveryOrder order) async {
    final saved = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => DeliverSheet(api: _api, order: order),
    );
    if (saved != null && mounted) {
      _say('$saved saved. Stock left the distributor.');
      await _load();
    }
  }

  Future<void> _view(DeliveryOrder order) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => OrderLinesSheet(order: order),
  );

  Future<void> _clear() async {
    final orders = [
      for (final o in _rows ?? const <DeliveryOrder>[])
        if (_picked.contains(o.id) && o.deliverable) o,
    ];
    if (orders.isEmpty) return;
    final result = await showModalBottomSheet<ClearResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ClearOrderSheet(api: _api, orders: orders),
    );
    if (result == null || !mounted) return;
    setState(() => _picked.removeAll(result.delivered.map((d) => d.orderId)));
    if (result.delivered.isNotEmpty) _say('${result.delivered.length} order${result.delivered.length == 1 ? '' : 's'} delivered. Stock left the distributor.');
    await _load();
  }

  Widget _select(String label, String? value, List<(String, String)> options, ValueChanged<String?> onChanged, {bool clearable = true, String empty = 'All'}) {
    final selected = options.where((o) => o.$1 == value).firstOrNull?.$2;
    return _Field(
      label: label,
      value: selected ?? empty,
      muted: selected == null,
      icon: Icons.expand_more_rounded,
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final areas = _areas;
    final rows = _rows;
    final shown = _shown;
    final open = [
      for (final o in shown)
        if (o.deliverable) o,
    ];
    final picked = [
      for (final o in rows ?? const <DeliveryOrder>[])
        if (_picked.contains(o.id) && o.deliverable) o,
    ];
    final allPicked = open.isNotEmpty && open.every((o) => _picked.contains(o.id));
    List<(String, String)> nodes(String? parent) => [for (final n in areas?.under(parent) ?? const []) (n.id, n.name)];
    final distributors = _distributors;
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
                        'Delivery',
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
                        onRefresh: _load,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(16, 16, 16, (picked.isEmpty ? 32 : 110) + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) HrProblem(text: _error!, onRetry: areas == null ? _start : _load),
                            if (areas != null) ...[
                              if (areas.basePoints.isEmpty) const HrProblem(text: 'You are not placed on any Base Point in Sales Setup, so there are no orders to deliver. Ask the administrator.'),
                              Container(
                                padding: const EdgeInsets.all(5),
                                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(18)),
                                child: Container(
                                  height: 46,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), gradient: _gradient),
                                  child: const Text(
                                    'Order Wise',
                                    style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w500, color: Colors.white),
                                  ),
                                ),
                              ),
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
                                    }),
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
                                    }),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: _Field(label: 'From Date', value: leaveDate(_from), icon: Icons.calendar_month_rounded, onTap: () => _pickDate(from: true)),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Expanded(
                                    child: _Field(label: 'To Date', value: leaveDate(_to), icon: Icons.calendar_month_rounded, onTap: () => _pickDate(from: false)),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: _select(
                                      'Delivered By',
                                      _distributor,
                                      [for (final d in distributors ?? const <Distributor>[]) (d.id, d.label)],
                                      (v) {
                                        setState(() => _distributor = v);
                                        _load();
                                      },
                                      clearable: false,
                                      empty: distributors == null ? 'Loading…' : (distributors.isEmpty ? 'None here' : 'Select'),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              Container(
                                padding: const EdgeInsets.all(5),
                                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(18)),
                                child: Row(
                                  children: [
                                    for (final s in <DeliveryStatus?>[null, ...DeliveryStatus.values])
                                      Expanded(
                                        child: InkWell(
                                          borderRadius: BorderRadius.circular(14),
                                          onTap: () {
                                            setState(() => _status = s);
                                            _load();
                                          },
                                          child: Container(
                                            height: 46,
                                            alignment: Alignment.center,
                                            decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), gradient: _status == s ? _gradient : null),
                                            child: FittedBox(
                                              fit: BoxFit.scaleDown,
                                              child: Text(
                                                s == null ? 'All' : deliveryStatusNames[s]!,
                                                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: _status == s ? Colors.white : AppColors.inkSoft),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 16),
                              if (rows != null && rows.isNotEmpty) ...[
                                TextField(
                                  key: const ValueKey('delivery-search'),
                                  controller: _search,
                                  onChanged: (_) => setState(() {}),
                                  decoration: InputDecoration(
                                    hintText: 'Search by outlet, code, mobile or order…',
                                    prefixIcon: const Icon(Icons.search_rounded),
                                    suffixIcon: _search.text.isEmpty ? null : IconButton(tooltip: 'Clear search', onPressed: () => setState(_search.clear), icon: const Icon(Icons.close_rounded)),
                                    fillColor: Colors.white.withValues(alpha: 0.85),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
                                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text('${shown.length} order${shown.length == 1 ? '' : 's'} · ${open.length} to deliver · ${taka(shown.fold(0.0, (t, o) => t + o.total))}', style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted)),
                                    ),
                                    TextButton(
                                      onPressed: open.isEmpty
                                          ? null
                                          : () => setState(() {
                                              if (allPicked) {
                                                _picked.removeAll(open.map((o) => o.id));
                                              } else {
                                                _picked.addAll(open.map((o) => o.id));
                                              }
                                            }),
                                      child: Text(allPicked ? 'Untick all' : 'Tick all (${open.length})'),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                              ],
                              if (rows == null || rows.isEmpty)
                                _Empty(
                                  text: distributors != null && distributors.isEmpty
                                      ? 'No distributor serves outlets here.'
                                      : _distributor == null
                                      ? 'Pick Delivered By to see the orders.'
                                      : rows == null
                                      ? 'Outlets for the selected location and dates appear here.'
                                      : 'No retail order of this area and distributor in these dates.',
                                )
                              else if (shown.isEmpty)
                                Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 24),
                                  child: Text(
                                    'No order matches "${_search.text.trim()}".',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(color: AppColors.inkMuted),
                                  ),
                                )
                              else
                                for (final o in shown)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 12),
                                    child: DeliveryOrderCard(order: o, picked: _picked.contains(o.id), onPick: o.deliverable ? (v) => setState(() => v ? _picked.add(o.id) : _picked.remove(o.id)) : null, onView: () => _view(o), onDeliver: o.deliverable ? () => _deliver(o) : null),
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
      bottomNavigationBar: picked.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    gradient: _gradient,
                    boxShadow: const [BoxShadow(color: Color(0x334338CA), blurRadius: 12, offset: Offset(0, 5))],
                  ),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: _clear,
                      child: SizedBox(
                        height: 56,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.local_shipping_rounded, color: Colors.white),
                            const SizedBox(width: 10),
                            Text(
                              'Clear Order (${picked.length})',
                              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Colors.white),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

/// A filter box: label over the value, with an icon on the right.
class _Field extends StatelessWidget {
  const _Field({required this.label, required this.value, required this.icon, this.onTap, this.muted = false});
  final String label;
  final String value;
  final IconData icon;
  final VoidCallback? onTap;
  final bool muted;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(18),
    onTap: onTap,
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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                const SizedBox(height: 2),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: muted ? AppColors.inkMuted : AppColors.ink),
                ),
              ],
            ),
          ),
          Icon(icon, color: onTap == null ? AppColors.line : AppColors.inkSoft),
        ],
      ),
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty({required this.text});
  final String text;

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
          'No outlets to deliver',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.ink),
        ),
        const SizedBox(height: 6),
        Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 14, color: AppColors.inkMuted),
        ),
      ],
    ),
  );
}

/// A retail order on Delivery: outlet, order, ordered / delivered / amount, status, with a tick
/// for Clear Order, View and Deliver.
class DeliveryOrderCard extends StatelessWidget {
  const DeliveryOrderCard({super.key, required this.order, required this.picked, this.onPick, this.onView, this.onDeliver});
  final DeliveryOrder order;
  final bool picked;
  final ValueChanged<bool>? onPick;
  final VoidCallback? onView;
  final VoidCallback? onDeliver;

  @override
  Widget build(BuildContext context) {
    final o = order;
    final color = _statusColor(o.status);
    Widget cell(String label, String value, {Color? tone}) => Expanded(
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
                value,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: tone ?? AppColors.ink),
              ),
            ),
          ],
        ),
      ),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 12, 16, 12),
      decoration: _glass(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Checkbox(value: picked, onChanged: onPick == null ? null : (v) => onPick!(v ?? false)),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      o.outletName,
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink),
                    ),
                    Text([o.outletCode, ?o.phone].join(' · '), style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted)),
                    Text('${o.number} · ${leaveDate(o.orderDate)}', style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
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
                  deliveryStatusLabel(o.status),
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Container(
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.75), borderRadius: BorderRadius.circular(14)),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    cell('Ordered', _qty(o.orderedQty)),
                    const VerticalDivider(width: 1, color: AppColors.line),
                    cell('Delivered', _qty(o.deliveredQty), tone: o.deliveredQty > 0 ? AppColors.success : null),
                    const VerticalDivider(width: 1, color: AppColors.line),
                    cell('Amount', taka(o.total)),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Text(
              [if (o.sr != null) 'SR: ${o.sr}', if (o.deliveries.isNotEmpty) o.deliveries.join(', ')].join(' · ').ifEmptyThen(o.distributor),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, color: AppColors.inkMuted),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              TextButton.icon(onPressed: onView, icon: const Icon(Icons.visibility_outlined, size: 18), label: const Text('View')),
              const Spacer(),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: onDeliver,
                icon: const Icon(Icons.local_shipping_rounded, size: 18),
                label: const Text('Deliver'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

extension on String {
  String ifEmptyThen(String other) => isEmpty ? other : this;
}

/// An order's lines: ordered, delivered and open per item, with the totals.
class OrderLinesSheet extends StatelessWidget {
  const OrderLinesSheet({super.key, required this.order});
  final DeliveryOrder order;

  @override
  Widget build(BuildContext context) {
    final o = order;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.paddingOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Order ${o.number}',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink),
            ),
            Text('${o.outletCode} · ${o.outletName}', style: const TextStyle(color: AppColors.inkMuted)),
            const SizedBox(height: 4),
            Text([leaveDate(o.orderDate), deliveryStatusLabel(o.status), if (o.sr != null) 'SR: ${o.sr}', o.distributor].join(' · '), style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
            if (o.deliveries.isNotEmpty) Text('Deliveries: ${o.deliveries.join(', ')}', style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
            if (o.remarks != null && o.remarks!.isNotEmpty) Text('Remarks: ${o.remarks}', style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
            const SizedBox(height: 10),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final l in o.lines)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(l.isFree ? '${l.name} (free)' : l.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text('Ordered ${_qty(l.qty)} ${l.uom} · delivered ${_qty(l.delivered)} · open ${_qty(l.open)}'),
                      trailing: Text(taka(l.qty * l.rate), style: const TextStyle(fontWeight: FontWeight.w600)),
                    ),
                ],
              ),
            ),
            const Divider(),
            _total('Subtotal', o.subtotal),
            if (o.discount > 0) _total('Discount', -o.discount),
            _total('Total', o.total, bold: true),
          ],
        ),
      ),
    );
  }

  Widget _total(String label, double value, {bool bold = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Expanded(
          child: Text(label, style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w400)),
        ),
        Text(taka(value), style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w500)),
      ],
    ),
  );
}

/// Deliver one order today, line by line: each line starts at what is still open. Pops with the
/// delivery number.
class DeliverSheet extends StatefulWidget {
  const DeliverSheet({super.key, required this.api, required this.order});
  final DeliveryApi api;
  final DeliveryOrder order;

  @override
  State<DeliverSheet> createState() => _DeliverSheetState();
}

class _DeliverSheetState extends State<DeliverSheet> {
  late final _lines = [
    for (final l in widget.order.lines)
      if (l.open > 0) l,
  ];
  late final _qtys = {for (final l in _lines) l.id: TextEditingController(text: _qty(l.open))};
  final _remarks = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in _qtys.values) {
      c.dispose();
    }
    _remarks.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final quantities = {for (final l in _lines) l.id: double.tryParse(_qtys[l.id]!.text.trim()) ?? 0};
    final over = _lines.where((l) => (quantities[l.id] ?? 0) > l.open + 1e-9).firstOrNull;
    final error = over != null
        ? '${over.name}: only ${_qty(over.open)} is open.'
        : quantities.values.every((q) => q <= 0)
        ? 'Enter a quantity to deliver.'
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
      final number = await widget.api.deliver(widget.order.id, quantities, remarks: _remarks.text);
      if (mounted) Navigator.of(context).pop(number);
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.order;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom + MediaQuery.paddingOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Deliver ${o.number}',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink),
            ),
            const SizedBox(height: 2),
            Text('${o.outletName} · ${o.distributor} · today', style: const TextStyle(color: AppColors.inkMuted)),
            const SizedBox(height: 12),
            for (final l in _lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l.isFree ? '${l.name} (free)' : l.name,
                            style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.ink),
                          ),
                          Text('Ordered ${_qty(l.qty)} · open ${_qty(l.open)} ${l.uom}', style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 96,
                      child: TextField(
                        key: ValueKey('deliver-${l.id}'),
                        controller: _qtys[l.id],
                        enabled: !_busy,
                        textAlign: TextAlign.right,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d{0,9}(\.\d{0,3})?'))],
                        decoration: InputDecoration(isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(12))),
                      ),
                    ),
                  ],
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
              child: _busy ? const SizedBox(width: 22, height: 22, child: LogoLoader(color: Colors.white)) : const Text('Deliver', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Clear Order: delivers everything open on the ticked orders today, then shows any that could
/// not be delivered. Pops with what was done.
class ClearOrderSheet extends StatefulWidget {
  const ClearOrderSheet({super.key, required this.api, required this.orders});
  final DeliveryApi api;
  final List<DeliveryOrder> orders;

  @override
  State<ClearOrderSheet> createState() => _ClearOrderSheetState();
}

class _ClearOrderSheetState extends State<ClearOrderSheet> {
  bool _busy = false;
  String? _error;
  ClearResult? _result;

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await widget.api.clear([for (final o in widget.orders) o.id]);
      if (!mounted) return;
      if (r.failed.isEmpty) {
        Navigator.of(context).pop(r);
      } else {
        setState(() => _result = r);
      }
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final orders = widget.orders;
    final result = _result;
    final amount = orders.fold(0.0, (t, o) => t + o.openAmount);
    return PopScope(
      canPop: result == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(result);
      },
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.paddingOf(context).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Clear Order',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink),
              ),
              Text(
                result == null ? 'Deliver everything still open on ${orders.length} order${orders.length == 1 ? '' : 's'} today.' : '${result.delivered.length} delivered; ${result.failed.length} order${result.failed.length == 1 ? ' was' : 's were'} not delivered:',
                style: TextStyle(color: result == null ? AppColors.inkMuted : AppColors.danger),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    if (result == null)
                      for (final o in orders)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(o.outletName, style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(o.number),
                          trailing: Text('Open ${_qty(o.openQty)}'),
                        )
                    else
                      for (final f in result.failed)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(f.number, style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(f.message),
                        ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              if (result == null) Text('About ${taka(amount)} goes on the outlets\' dues. Stock leaves the distributor; an order short of stock is skipped and shown here.', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error!, style: const TextStyle(color: AppColors.danger)),
                ),
              const SizedBox(height: 12),
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                ),
                onPressed: _busy ? null : (result == null ? _submit : () => Navigator.of(context).pop(result)),
                child: _busy ? const SizedBox(width: 22, height: 22, child: LogoLoader(color: Colors.white)) : Text(result == null ? 'Deliver ${orders.length}' : 'Close', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
