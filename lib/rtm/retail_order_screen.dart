import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/place.dart';
import '../core/theme.dart';
import '../hr/leave_screen.dart' show HrEmpty, HrProblem, leaveDate;
import '../profile/profile_photo.dart' show ProfilePhotos;
import 'create_order_screen.dart' show CreateOrderScreen, OrderOutcome;
import 'order_api.dart' show OrderApi, OrderDetail;
import 'rtm_style.dart';
import 'order_summary.dart';
import 'outlet_api.dart';
import 'outlet_details_screen.dart';
import 'outlet_geofence.dart';
import 'outlet_screen.dart' show OptionSheet, PhotoPicker;
import 'pending_orders_screen.dart';
import 'retail_order_api.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';

/// Shares text with another app.
typedef Sharer = Future<void> Function(String text);

Future<void> _share(String text) async {
  await SharePlus.instance.share(ShareParams(text: text));
}

/// A photo from the camera (No Order).
Future<Uint8List?> takePhoto() async {
  final shot = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 1600, maxHeight: 1600, imageQuality: 80);
  return shot?.readAsBytes();
}

enum _Filter { all, ordered, noOrder, pending, completed }

const _filterNames = {_Filter.all: 'All', _Filter.ordered: 'Ordered', _Filter.noOrder: 'No Order', _Filter.pending: 'Pending', _Filter.completed: 'Completed'};

bool _matches(_Filter f, SheetOutlet o) => switch (f) {
  _Filter.all => true,
  _Filter.ordered => o.status == SheetStatus.ordered,
  _Filter.noOrder => o.status == SheetStatus.noOrder,
  _Filter.pending => o.status == SheetStatus.pending,
  _Filter.completed => o.completed,
};

(String, Color) _statusOf(SheetOutlet o) => o.completed
    ? ('Completed', AppColors.teal)
    : switch (o.status) {
        SheetStatus.ordered => ('Ordered', AppColors.success),
        SheetStatus.noOrder => ('No Order', AppColors.danger),
        SheetStatus.pending => ('Pending', AppColors.warning),
      };

BoxDecoration _glass([double radius = 20]) => BoxDecoration(
  borderRadius: BorderRadius.circular(radius),
  color: Colors.white,
  border: Border.all(color: rtmLine),
  boxShadow: const [BoxShadow(color: Color(0x0F0F172A), blurRadius: 10, offset: Offset(0, 4))],
);

/// RTM › Retail Order: today's outlets of the picked Base Point › Route › Market, with what
/// each ordered, and Take Order (at the outlet only: within 50 m of its saved location).
class RetailOrderScreen extends StatefulWidget {
  const RetailOrderScreen({super.key, required this.auth, this.now, this.locator, this.photo, this.share, this.shareFile, this.focus});
  final AuthService auth;

  /// A scanned outlet (Quick Access › Scan QR): its Base Point › Route › Market, searched by its code.
  final ({List<String> path, String code})? focus;
  final DateTime? now;
  final Locator? locator;
  final PhotoPicker? photo;
  final Sharer? share;

  /// Shares the order PDF.
  final FileSharer? shareFile;

  static Future<void> open(BuildContext context, AuthService auth, {({List<String> path, String code})? focus}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => RetailOrderScreen(auth: auth, focus: focus)));

  @override
  State<RetailOrderScreen> createState() => _RetailOrderScreenState();
}

class _RetailOrderScreenState extends State<RetailOrderScreen> {
  late final _api = RetailOrderApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name, store: ProfilePhotos.store, now: widget.now);
  late final _orders = OrderApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name, now: widget.now);
  SalesAreas? _areas;
  String? _basePoint, _route, _market;
  List<SheetOutlet>? _rows;
  String? _error;
  bool _loading = false;
  late String _search = widget.focus?.code ?? '';
  late final _searchText = TextEditingController(text: _search);
  _Filter _filter = _Filter.all;
  String? _busyOutlet;

  /// The best GPS reading of a few seconds, for the 50 m rule (one reading jumps ±15–40 m).
  Locator get _locator => widget.locator ?? () => locateBest(refuseMock: true, window: const Duration(seconds: 8), goodEnough: 15);

  String? get _node => _market ?? _route ?? _basePoint;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _searchText.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() => _error = null);
    try {
      final areas = await _api.areas();
      if (!mounted) return;
      final path = widget.focus?.path ?? const <String>[];
      setState(() {
        _areas = areas;
        _basePoint = path.elementAtOrNull(0) ?? areas.basePoints.firstOrNull?.id;
        _route = path.elementAtOrNull(1);
        _market = path.elementAtOrNull(2);
      });
      await _load();
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _load() async {
    final node = _node;
    if (node == null) {
      setState(() => _rows = const []);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await _api.sheet(node);
      if (mounted && node == _node) setState(() => _rows = rows);
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  String get _place => [?_basePoint, ?_route, ?_market].map((id) => _areas?.names[id] ?? '').join(', ');

  double get _todayValue => (_rows ?? const <SheetOutlet>[]).fold(0, (t, o) => t + o.total);

  String _summary() {
    final rows = _rows ?? const <SheetOutlet>[];
    int count(SheetStatus s) => rows.where((o) => o.status == s).length;
    return [
      'Retail Order · ${leaveDate(_api.today)}',
      _place,
      "Today's order value: ${taka(_todayValue)}",
      'Outlets: ${rows.length} · Ordered: ${count(SheetStatus.ordered)} · No Order: ${count(SheetStatus.noOrder)} · Pending: ${count(SheetStatus.pending)}',
      '',
      for (final (i, o) in rows.indexed)
        '${i + 1}. ${o.name} (${o.code}) — ${switch (o.status) {
          SheetStatus.ordered => '${o.orderNumber} ${taka(o.total)}',
          SheetStatus.noOrder => 'No Order${o.noOrderReason == null ? '' : ': ${o.noOrderReason}'}',
          SheetStatus.pending => 'Pending',
        }}',
    ].join('\n');
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _summary()));
    if (mounted) _say("Today's order summary copied.");
  }

  bool _sharing = false;

  /// Share: the day's orders as one PDF (every ordered outlet with its items, and the No Orders).
  Future<void> _shareSummary() async {
    final rows = _rows ?? const <SheetOutlet>[];
    setState(() => _sharing = true);
    try {
      final orders = [
        for (final o in rows)
          if (o.status == SheetStatus.ordered && o.orderId != null) await _orders.order(o.orderId!),
      ];
      final day = leaveDate(_api.today);
      final bytes = await dayOrdersPdf(
        date: day,
        place: _place,
        sr: widget.auth.user!.name,
        outlets: rows.length,
        orders: orders,
        noOrders: [for (final o in rows) if (o.status == SheetStatus.noOrder) (name: o.name, code: o.code, reason: o.noOrderReason)],
      );
      await (widget.shareFile ?? shareFile)(bytes, 'Retail Orders ${day.replaceAll(' ', '-')}.pdf', 'application/pdf');
    } on OutletException catch (e) {
      if (mounted) _say(e.message);
    } catch (e) {
      if (mounted) _say('Could not make the PDF: $e');
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  /// Take Order: only at the outlet (within 50 m of its saved location).
  Future<void> _takeOrder(SheetOutlet o) async {
    setState(() => _busyOutlet = o.id);
    ({double lat, double lng, double accuracy}) at;
    OutletDistance distance;
    try {
      at = await _locator();
      distance = await _api.atOutlet(o.id, at);
    } on LocationException catch (e) {
      if (mounted) _say(e.message);
      return;
    } on OutletException catch (e) {
      if (mounted) _say(e.message);
      return;
    } finally {
      if (mounted) setState(() => _busyOutlet = null);
    }
    if (!mounted) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                o.name,
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  const Icon(Icons.check_circle_rounded, size: 18, color: AppColors.success),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'You are ${distance.meters} m from the outlet.',
                      style: const TextStyle(fontSize: 14.5, color: AppColors.success, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                ),
                onPressed: () => Navigator.of(context).pop('order'),
                icon: const Icon(Icons.add_shopping_cart_rounded),
                label: const Text('Create Order', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  foregroundColor: AppColors.danger,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                ),
                onPressed: () => Navigator.of(context).pop('none'),
                icon: const Icon(Icons.remove_shopping_cart_outlined),
                label: const Text('No Order', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'order') {
      final outcome = await Navigator.of(context).push<OrderOutcome>(
        MaterialPageRoute(
          builder: (_) => CreateOrderScreen(auth: widget.auth, outletId: o.id, at: at, now: widget.now, locator: widget.locator, photo: widget.photo),
        ),
      );
      if (outcome != null && mounted) {
        _say(outcome.message);
        await _load();
      }
      return;
    }
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => NoOrderSheet(api: _api, outletId: o.id, outletName: o.name, at: at, photo: widget.photo ?? takePhoto),
    );
    if (saved == true && mounted) {
      _say('${o.name}: No Order saved.');
      await _load();
    }
  }

  Future<void> _undoNoOrder(SheetOutlet o) async {
    try {
      await _api.clearNoOrder(o.noOrderId!);
      if (!mounted) return;
      _say('${o.name} is Pending again.');
      await _load();
    } on OutletException catch (e) {
      if (mounted) _say(e.message);
    }
  }

  /// Today's order of the outlet, read again (with its lines, collection and ledger).
  Future<OrderDetail?> _order(SheetOutlet o) async {
    setState(() => _busyOutlet = o.id);
    try {
      return await _orders.order(o.orderId!);
    } on OutletException catch (e) {
      if (mounted) _say(e.message);
      return null;
    } finally {
      if (mounted) setState(() => _busyOutlet = null);
    }
  }

  Future<void> _pdf(OrderDetail order) async {
    try {
      await (widget.shareFile ?? shareFile)(await orderPdf(order), '${order.number}.pdf', 'application/pdf');
    } catch (e) {
      if (mounted) _say('Could not make the PDF: $e');
    }
  }

  Future<void> _shareOrder(OrderDetail order) => (widget.share ?? _share)(orderText(order));

  Future<void> _orderSummary(SheetOutlet o) async {
    final order = await _order(o);
    if (order == null || !mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => OrderSummarySheet(order: order, onPdf: () => _pdf(order), onShare: () => _shareOrder(order)),
    );
  }

  Future<void> _orderPdf(SheetOutlet o) async {
    final order = await _order(o);
    if (order != null) await _pdf(order);
  }

  Future<void> _orderShare(SheetOutlet o) async {
    final order = await _order(o);
    if (order != null) await _shareOrder(order);
  }

  /// Edit Order: today's pending order, changed at the outlet only (within 50 m).
  Future<void> _editOrder(SheetOutlet o) async {
    setState(() => _busyOutlet = o.id);
    ({double lat, double lng, double accuracy}) at;
    try {
      at = await _locator();
      await _api.atOutlet(o.id, at);
    } on LocationException catch (e) {
      if (mounted) _say(e.message);
      return;
    } on OutletException catch (e) {
      if (mounted) _say(e.message);
      return;
    } finally {
      if (mounted) setState(() => _busyOutlet = null);
    }
    if (!mounted) return;
    final outcome = await Navigator.of(context).push<OrderOutcome>(
      MaterialPageRoute(
        builder: (_) => CreateOrderScreen(auth: widget.auth, outletId: o.id, orderId: o.orderId, at: at, now: widget.now, locator: widget.locator, photo: widget.photo),
      ),
    );
    if (outcome != null && mounted) {
      _say(outcome.message);
      await _load();
    }
  }

  void _details(SheetOutlet o) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => OutletDetailsScreen(auth: widget.auth, outletId: o.id, locator: widget.locator),
    ),
  );

  /// Today at a glance: the order value, and how many outlets ordered, said No Order or are
  /// still to visit.
  Widget _todayCard(List<SheetOutlet> rows) {
    final ordered = rows.where((o) => o.status == SheetStatus.ordered).length;
    final noOrder = rows.where((o) => o.status == SheetStatus.noOrder).length;
    final pending = rows.length - ordered - noOrder;
    final done = rows.isEmpty ? 0.0 : (ordered + noOrder) / rows.length;
    Widget count(String label, int n, Color color) => Expanded(
      child: Row(
        children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Flexible(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: '$n ', style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.white)),
                TextSpan(text: label, style: TextStyle(color: Colors.white.withValues(alpha: 0.85))),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13),
            ),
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
                    Text("TODAY'S ORDER VALUE", style: TextStyle(fontSize: 12, letterSpacing: 1, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.8))),
                    const SizedBox(height: 4),
                    Text(taka(_todayValue), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: Colors.white)),
                  ],
                ),
              ),
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(14)),
                child: const Icon(Icons.storefront_rounded, color: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(Icons.location_on_outlined, size: 15, color: Colors.white.withValues(alpha: 0.8)),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  _place.isEmpty ? 'Pick a Base Point' : _place,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.5, color: Colors.white.withValues(alpha: 0.9)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(value: done, minHeight: 7, backgroundColor: Colors.white.withValues(alpha: 0.2), color: Colors.white),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              count('ordered', ordered, const Color(0xFF6EE7B7)),
              count('no order', noOrder, const Color(0xFFFDA4AF)),
              count('to visit', pending, const Color(0xFFFCD34D)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _select(String label, String? value, List<AreaNode> options, ValueChanged<String?> onChanged, {bool clearable = true}) {
    final selected = options.where((o) => o.id == value).firstOrNull?.name;
    final enabled = options.isNotEmpty;
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: enabled
          ? () async {
              final picked = await showModalBottomSheet<(String?,)>(
                context: context,
                isScrollControlled: true,
                showDragHandle: true,
                builder: (_) => OptionSheet<String>(title: label, options: [for (final o in options) (o.id, o.name)], value: value, clearable: clearable),
              );
              if (picked != null) onChanged(picked.$1);
            }
          : null,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: rtmLine),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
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

  @override
  Widget build(BuildContext context) {
    final areas = _areas;
    final rows = _rows;
    final shown = [
      for (final o in rows ?? const <SheetOutlet>[])
        if (_matches(_filter, o) && (_search.isEmpty || o.name.toLowerCase().contains(_search.toLowerCase()) || o.code.toLowerCase().contains(_search.toLowerCase()))) o,
    ];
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
                    IconButton(
                      tooltip: 'Back',
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'Retail Order',
                        style: rtmTitleStyle,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Copy summary',
                      onPressed: rows == null ? null : _copy,
                      icon: Badge(
                        isLabelVisible: (rows ?? const <SheetOutlet>[]).any((o) => o.status == SheetStatus.ordered),
                        label: Text('${(rows ?? const <SheetOutlet>[]).where((o) => o.status == SheetStatus.ordered).length}'),
                        backgroundColor: AppColors.accent,
                        child: const Icon(Icons.file_copy_rounded, color: AppColors.inkSoft),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Pending orders',
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(builder: (_) => PendingOrdersScreen(auth: widget.auth, now: widget.now, shareFile: widget.shareFile)),
                      ),
                      icon: const Icon(Icons.pending_actions_rounded, color: AppColors.inkSoft),
                    ),
                    IconButton(
                      tooltip: 'Share summary',
                      onPressed: rows == null || _sharing ? null : _shareSummary,
                      icon: _sharing ? const SizedBox(width: 20, height: 20, child: LogoLoader()) : const Icon(Icons.picture_as_pdf_rounded, color: AppColors.inkSoft),
                    ),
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
                              _todayCard(rows ?? const <SheetOutlet>[]),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _searchText,
                                onChanged: (v) => setState(() => _search = v.trim()),
                                decoration: InputDecoration(
                                  hintText: 'Search by Outlet Name',
                                  prefixIcon: const Icon(Icons.search_rounded),
                                  suffixIcon: _search.isEmpty
                                      ? null
                                      : IconButton(
                                          tooltip: 'Clear search',
                                          onPressed: () => setState(() {
                                            _searchText.clear();
                                            _search = '';
                                          }),
                                          icon: const Icon(Icons.close_rounded),
                                        ),
                                  filled: true,
                                  fillColor: Colors.white,
                                  contentPadding: const EdgeInsets.symmetric(vertical: 14),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: rtmLine)),
                                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: rtmLine)),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: _select('Base Point', _basePoint, areas.basePoints, (v) {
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
                                    child: _select('Route', _route, areas.under(_basePoint), (v) {
                                      setState(() {
                                        _route = v;
                                        _market = null;
                                      });
                                      _load();
                                    }),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: _select('Market', _market, areas.under(_route), (v) {
                                      setState(() => _market = v);
                                      _load();
                                    }),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: [
                                    for (final f in _Filter.values)
                                      Padding(
                                        padding: const EdgeInsets.only(right: 8),
                                        child: ChoiceChip(
                                          label: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(_filterNames[f]!),
                                              if (rows != null) ...[
                                                const SizedBox(width: 6),
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                                                  decoration: BoxDecoration(
                                                    color: _filter == f ? Colors.white.withValues(alpha: 0.25) : AppColors.canvas,
                                                    borderRadius: BorderRadius.circular(10),
                                                  ),
                                                  child: Text(
                                                    '${rows.where((o) => _matches(f, o)).length}',
                                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _filter == f ? Colors.white : AppColors.inkMuted),
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                          selected: _filter == f,
                                          showCheckmark: false,
                                          selectedColor: AppColors.accent,
                                          backgroundColor: Colors.white,
                                          side: BorderSide(color: _filter == f ? AppColors.accent : rtmLine),
                                          labelStyle: TextStyle(color: _filter == f ? Colors.white : AppColors.inkSoft, fontWeight: FontWeight.w600),
                                          shape: const StadiumBorder(),
                                          onSelected: (_) => setState(() => _filter = f),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 12),
                              if (areas.basePoints.isEmpty)
                                const HrProblem(text: 'You are not placed on any Base Point in Sales Setup, so there are no outlets to order for. Ask the administrator.')
                              else if (rows != null && shown.isEmpty)
                                HrEmpty(icon: Icons.storefront_outlined, title: 'No outlets', text: rows.isEmpty ? 'There are no approved outlets here yet.' : 'No outlet matches the search or the filter.'),
                              for (final o in shown)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: RetailOutletCard(
                                    outlet: o,
                                    busy: _busyOutlet == o.id,
                                    onDetails: () => _details(o),
                                    onTakeOrder: _busyOutlet == null ? () => _takeOrder(o) : null,
                                    onUndoNoOrder: () => _undoNoOrder(o),
                                    date: leaveDate(_api.today),
                                    onSummary: () => _orderSummary(o),
                                    onPdf: () => _orderPdf(o),
                                    onShare: () => _orderShare(o),
                                    onEditOrder: o.orderStatus == 'PENDING' && _busyOutlet == null ? () => _editOrder(o) : null,
                                  ),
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

/// An outlet on the sheet: who it is, where it stands today, and the one next step
/// (Take Order, the order's PDF / Share / Edit, or Undo No Order).
class RetailOutletCard extends StatelessWidget {
  const RetailOutletCard({super.key, required this.outlet, required this.onDetails, this.onTakeOrder, this.onUndoNoOrder, this.busy = false, this.date, this.onSummary, this.onPdf, this.onShare, this.onEditOrder});
  final SheetOutlet outlet;
  final VoidCallback onDetails;
  final VoidCallback? onTakeOrder;
  final VoidCallback? onUndoNoOrder;
  final bool busy;

  /// The sheet day ("13 Dec 2026"), and the actions of an outlet that ordered.
  final String? date;
  final VoidCallback? onSummary;
  final VoidCallback? onPdf;
  final VoidCallback? onShare;

  /// Edit Order (today's pending order only).
  final VoidCallback? onEditOrder;

  @override
  Widget build(BuildContext context) {
    final o = outlet;
    final (status, color) = _statusOf(o);
    final ordered = o.status == SheetStatus.ordered;

    Widget stat(String label, String value, {String? sub, IconData? icon}) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (icon != null) ...[Icon(icon, size: 14, color: AppColors.inkMuted), const SizedBox(width: 4)],
              Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: AppColors.inkMuted))),
            ],
          ),
          const SizedBox(height: 2),
          Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink)),
          if (sub != null) Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: AppColors.inkMuted)),
        ],
      ),
    );

    Widget link(String label, IconData icon, VoidCallback? onTap) => InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          children: [
            Icon(icon, size: 18, color: AppColors.accent),
            const SizedBox(width: 6),
            Expanded(child: Text(label, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.accent))),
            const Icon(Icons.chevron_right_rounded, color: AppColors.inkMuted),
          ],
        ),
      ),
    );

    final initial = o.name.trim().isEmpty ? '?' : o.name.trim()[0].toUpperCase();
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
                    // Who: initial, name, phone · code, status.
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: onDetails,
                      child: Row(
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
                                Text(o.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                                Text([?o.phone, o.code].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
                            child: Text(status, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color)),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    // Where it stands today.
                    Container(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                      decoration: BoxDecoration(color: AppColors.canvas, borderRadius: BorderRadius.circular(14)),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: ordered
                            ? [
                                stat('Date', date ?? '', icon: Icons.calendar_today_rounded),
                                stat('Items', '${o.orderItems} Items', icon: Icons.inventory_2_outlined),
                                stat('Amount', taka(o.total), icon: Icons.payments_outlined),
                              ]
                            : [
                                stat('Prev Order', taka(o.prevTotal), sub: '${o.prevItems} Items'),
                                stat('Delivered', taka(o.deliveredTotal), sub: '${o.deliveredItems} Items'),
                                stat('Pending #', '${o.pendingOrders}'),
                              ],
                      ),
                    ),
                    if (o.status == SheetStatus.noOrder && o.noOrderReason != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.info_outline_rounded, size: 16, color: AppColors.danger),
                            const SizedBox(width: 6),
                            Expanded(child: Text(o.noOrderReason!, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: AppColors.danger))),
                          ],
                        ),
                      ),
                    const SizedBox(height: 4),
                    if (ordered) link('Order Summary', Icons.receipt_long_rounded, busy ? null : onSummary) else link('Outlet Details', Icons.info_outline_rounded, onDetails),
                    if (ordered && o.orderNumber != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(o.orderNumber!, style: const TextStyle(fontSize: 12.5, fontFamily: 'monospace', color: AppColors.inkMuted)),
                      ),
                    // The next step.
                    switch (o.status) {
                      SheetStatus.pending => SizedBox(height: 50, child: _ActionButton(label: 'Take Order', busy: busy, onPressed: onTakeOrder)),
                      SheetStatus.noOrder => OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                        onPressed: onUndoNoOrder,
                        icon: const Icon(Icons.undo_rounded, size: 18),
                        label: const Text('Undo No Order'),
                      ),
                      SheetStatus.ordered => Row(
                        children: [
                          _SquareButton(tooltip: 'Order PDF', icon: Icons.picture_as_pdf_rounded, onPressed: busy ? null : onPdf),
                          const SizedBox(width: 8),
                          _SquareButton(tooltip: 'Share order', icon: Icons.share_rounded, onPressed: busy ? null : onShare),
                          const SizedBox(width: 8),
                          if (onEditOrder != null)
                            Expanded(
                              child: FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, 46),
                                  backgroundColor: AppColors.accent,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                ),
                                onPressed: busy ? null : onEditOrder,
                                icon: busy ? const SizedBox(width: 18, height: 18, child: LogoLoader(color: Colors.white)) : const Icon(Icons.edit_rounded, size: 18),
                                label: const Text('Edit Order', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                              ),
                            )
                          else
                            const Spacer(),
                        ],
                      ),
                    },
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

class _SquareButton extends StatelessWidget {
  const _SquareButton({required this.tooltip, required this.icon, required this.onPressed});
  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton.filledTonal(
    tooltip: tooltip,
    style: IconButton.styleFrom(
      minimumSize: const Size(46, 46),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    onPressed: onPressed,
    icon: Icon(icon),
  );
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({required this.label, required this.onPressed, this.busy = false});
  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(14),
      gradient: const LinearGradient(colors: [Color(0xFF3B4FD8), Color(0xFF5B3FE0)]),
      boxShadow: const [BoxShadow(color: Color(0x334338CA), blurRadius: 10, offset: Offset(0, 4))],
    ),
    child: Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: busy ? null : onPressed,
        child: Center(
          child: busy
              ? const SizedBox(width: 20, height: 20, child: LogoLoader(color: Colors.white))
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.add_shopping_cart_rounded, color: Colors.white, size: 20),
                    const SizedBox(width: 8),
                    Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Colors.white)),
                  ],
                ),
        ),
      ),
    ),
  );
}

/// No Order: a photo of the outlet (required), and the reason: picked from the list
/// (Order Configuration's, else the common ones), written, or both.
class NoOrderSheet extends StatefulWidget {
  const NoOrderSheet({super.key, required this.api, required this.outletId, required this.outletName, required this.at, required this.photo});
  final RetailOrderApi api;
  final String outletId;
  final String outletName;
  final ({double lat, double lng, double accuracy}) at;
  final PhotoPicker photo;

  @override
  State<NoOrderSheet> createState() => _NoOrderSheetState();
}

class _NoOrderSheetState extends State<NoOrderSheet> {
  final _text = TextEditingController();
  List<NoOrderReason>? _reasons;

  /// Picked: a reason of Order Configuration, or one of the common ones.
  NoOrderReason? _picked;
  String? _common;
  Uint8List? _photo;
  bool _busy = false;
  bool _taking = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
    widget.api.noOrderReasons().then(
      (r) {
        if (mounted) setState(() => _reasons = r);
      },
      onError: (Object e) {
        if (mounted) setState(() => _error = '$e');
      },
    );
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  bool get _configured => (_reasons ?? const []).isNotEmpty;

  /// The written text must be there: nothing picked, or the picked reason asks for it.
  bool get _textRequired => (_picked == null && _common == null) || (_picked?.reasonRequired ?? false);

  bool get _ready => _photo != null && (!_textRequired || _text.text.trim().isNotEmpty);

  Future<void> _takePhoto() async {
    setState(() => _taking = true);
    try {
      final bytes = await widget.photo();
      if (bytes != null && mounted) setState(() => _photo = bytes);
    } finally {
      if (mounted) setState(() => _taking = false);
    }
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final written = _text.text.trim();
    try {
      await widget.api.markNoOrder(
        widget.outletId,
        at: widget.at,
        reasonId: _picked?.id,
        reason: _common == null ? written : (written.isEmpty ? _common! : '${_common!}: $written'),
        photo: _photo,
      );
      if (mounted) Navigator.of(context).pop(true);
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _step(int n, String title, {required bool done, String? hint}) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      children: [
        Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: done ? AppColors.success : AppColors.canvas, shape: BoxShape.circle, border: Border.all(color: done ? AppColors.success : rtmLine)),
          child: done ? const Icon(Icons.check_rounded, size: 16, color: Colors.white) : Text('$n', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.inkSoft)),
        ),
        const SizedBox(width: 10),
        Text(title, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
        if (hint != null) ...[
          const SizedBox(width: 8),
          Flexible(child: Text(hint, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted))),
        ],
      ],
    ),
  );

  Widget _photoBox() {
    final photo = _photo;
    if (photo == null) {
      return InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: _busy || _taking ? null : _takePhoto,
        child: Container(
          height: 120,
          decoration: BoxDecoration(
            color: AppColors.accentSoft.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.accent.withValues(alpha: 0.4), width: 1.5),
          ),
          child: Center(
            child: _taking
                ? const SizedBox(width: 26, height: 26, child: LogoLoader())
                : const Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.photo_camera_rounded, size: 34, color: AppColors.accent),
                      SizedBox(height: 6),
                      Text('Take a photo of the outlet', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.accent)),
                      Text('Camera only', style: TextStyle(fontSize: 12, color: AppColors.inkMuted)),
                    ],
                  ),
          ),
        ),
      );
    }
    return Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Image.memory(photo, width: 96, height: 96, fit: BoxFit.cover, errorBuilder: (_, _, _) => Container(width: 96, height: 96, color: AppColors.canvas, child: const Icon(Icons.image_rounded, color: AppColors.inkMuted))),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.check_circle_rounded, size: 18, color: AppColors.success),
                  SizedBox(width: 6),
                  Text('Photo added', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.success)),
                ],
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                onPressed: _busy || _taking ? null : _takePhoto,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Retake photo'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final reasons = _reasons;
    final reasonDone = (_picked != null || _common != null) && !_textRequired || _text.text.trim().isNotEmpty;
    Widget chip(String label, bool selected, VoidCallback onTap) => ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      avatar: selected ? const Icon(Icons.check_rounded, size: 16, color: Colors.white) : null,
      selectedColor: AppColors.danger,
      backgroundColor: Colors.white,
      side: BorderSide(color: selected ? AppColors.danger : rtmLine),
      labelStyle: TextStyle(color: selected ? Colors.white : AppColors.inkSoft, fontWeight: FontWeight.w600),
      shape: const StadiumBorder(),
      onSelected: _busy ? null : (_) => onTap(),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom + MediaQuery.paddingOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: AppColors.danger.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(13)),
                  child: const Icon(Icons.block_rounded, color: AppColors.danger),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('No Order', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink)),
                      Text(widget.outletName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, color: AppColors.inkMuted)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _step(1, 'Outlet photo', done: _photo != null, hint: 'required'),
            _photoBox(),
            const SizedBox(height: 20),
            _step(2, 'Reason', done: reasonDone, hint: 'pick one, write one, or both'),
            if (reasons == null && _error == null)
              const Center(
                child: Padding(padding: EdgeInsets.all(16), child: LogoLoader()),
              ),
            if (reasons != null) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _configured
                    ? [for (final r in reasons) chip(r.label, _picked?.id == r.id, () => setState(() => _picked = _picked?.id == r.id ? null : r))]
                    : [for (final r in RetailOrderApi.commonNoOrderReasons) chip(r, _common == r, () => setState(() => _common = _common == r ? null : r))],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _text,
                enabled: !_busy,
                maxLength: 500,
                minLines: 2,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: _textRequired ? 'Reason *' : 'Note (optional)',
                  hintText: _picked == null && _common == null ? 'Pick a reason above, or write it here' : 'Anything more to add?',
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                ),
              ),
            ],
            if (_error != null)
              Container(
                margin: const EdgeInsets.only(top: 4),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: AppColors.danger.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
                child: Text(_error!, style: const TextStyle(color: AppColors.danger)),
              ),
            const SizedBox(height: 14),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                backgroundColor: AppColors.danger,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              ),
              onPressed: _busy || reasons == null || !_ready ? null : _save,
              child: _busy ? const SizedBox(width: 22, height: 22, child: LogoLoader(color: Colors.white)) : const Text('Save No Order', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            ),
            if (!_ready && reasons != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _photo == null ? 'Take the outlet photo to save.' : 'Pick a reason or write one to save.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
