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

  Locator get _locator => widget.locator ?? () => locateMe(refuseMock: true);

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

  Future<void> _shareSummary() => (widget.share ?? _share)(_summary());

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
        padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: rtmLine),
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
                    selected ?? 'All',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: selected == null ? AppColors.inkMuted : AppColors.ink),
                  ),
                ],
              ),
            ),
            Icon(Icons.expand_more_rounded, color: enabled ? AppColors.inkSoft : AppColors.line),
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
                      tooltip: 'Share summary',
                      onPressed: rows == null ? null : _shareSummary,
                      icon: const Icon(Icons.share_rounded, color: AppColors.inkSoft),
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
                              Container(
                                padding: const EdgeInsets.all(16),
                                decoration: _glass(),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 54,
                                      height: 54,
                                      decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(16)),
                                      child: const Icon(Icons.location_on_rounded, color: AppColors.accent),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text(
                                            "TODAY'S ORDER VALUE",
                                            style: TextStyle(fontSize: 13, letterSpacing: 1, fontWeight: FontWeight.w600, color: AppColors.inkMuted),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            taka(_todayValue),
                                            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: AppColors.ink),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            _place.isEmpty ? 'Pick a Base Point' : _place,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(fontSize: 14, color: AppColors.inkSoft),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _searchText,
                                onChanged: (v) => setState(() => _search = v.trim()),
                                decoration: InputDecoration(
                                  hintText: 'Search by Outlet Name',
                                  prefixIcon: const Icon(Icons.search_rounded),
                                  filled: true,
                                  fillColor: Colors.white,
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
                                ),
                              ),
                              const SizedBox(height: 12),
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
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: _select('Route', _route, areas.under(_basePoint), (v) {
                                      setState(() {
                                        _route = v;
                                        _market = null;
                                      });
                                      _load();
                                    }),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Expanded(
                                    child: _select('Market', _market, areas.under(_route), (v) {
                                      setState(() => _market = v);
                                      _load();
                                    }),
                                  ),
                                  const SizedBox(width: 12),
                                  const Expanded(child: SizedBox()),
                                ],
                              ),
                              const SizedBox(height: 14),
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: [
                                    for (final f in _Filter.values)
                                      Padding(
                                        padding: const EdgeInsets.only(right: 8),
                                        child: ChoiceChip(
                                          label: Text(_filterNames[f]!),
                                          selected: _filter == f,
                                          showCheckmark: false,
                                          selectedColor: AppColors.accent,
                                          labelStyle: TextStyle(color: _filter == f ? Colors.white : AppColors.inkSoft, fontWeight: FontWeight.w500),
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

/// An outlet on the sheet: status, previous order, delivered, pending orders, today's amount and Take Order.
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
    Widget cell(String label, String value, [String? sub, IconData? icon]) => Expanded(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (icon != null) ...[Icon(icon, size: 15, color: AppColors.accent), const SizedBox(width: 4)],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, color: AppColors.inkMuted),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              value,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink),
            ),
            if (sub != null) Text(sub, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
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
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onDetails,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        o.name,
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.ink),
                      ),
                      Text(o.phone ?? o.code, style: const TextStyle(fontSize: 14, color: AppColors.inkMuted)),
                    ],
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: color.withValues(alpha: 0.3)),
                ),
                child: Text(
                  status,
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: color),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
            child: Column(
              children: [
                InkWell(
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
                  onTap: ordered ? (busy ? null : onSummary) : onDetails,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
                    child: Row(
                      children: [
                        Icon(ordered ? Icons.shopping_cart_rounded : Icons.info_rounded, size: 18, color: AppColors.accent),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            ordered ? 'Order Summary' : 'Outlet Details',
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: AppColors.accent),
                          ),
                        ),
                        const Icon(Icons.chevron_right_rounded, color: AppColors.inkSoft),
                      ],
                    ),
                  ),
                ),
                Container(
                  margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                  decoration: BoxDecoration(color: AppColors.canvas, borderRadius: BorderRadius.circular(12)),
                  child: IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: ordered
                          ? [
                              cell('Date', date ?? '', null, Icons.calendar_month_rounded),
                              const VerticalDivider(width: 1, color: AppColors.line),
                              cell('Items', '${o.orderItems} Items', null, Icons.inventory_2_rounded),
                              const VerticalDivider(width: 1, color: AppColors.line),
                              cell('Amount', taka(o.total), null, Icons.account_balance_wallet_rounded),
                            ]
                          : [
                              cell('Prev Order', taka(o.prevTotal), '${o.prevItems} Items'),
                              const VerticalDivider(width: 1, color: AppColors.line),
                              cell('Delivered', taka(o.deliveredTotal), '${o.deliveredItems} Items'),
                              const VerticalDivider(width: 1, color: AppColors.line),
                              cell('Pending #', '${o.pendingOrders}'),
                            ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Amount', style: TextStyle(fontSize: 14, color: AppColors.inkMuted)),
                    Text(
                      taka(o.total),
                      style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: AppColors.ink),
                    ),
                    if (o.status == SheetStatus.noOrder && o.noOrderReason != null)
                      Text(
                        o.noOrderReason!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, color: AppColors.danger),
                      ),
                    if (o.status == SheetStatus.ordered) Text('${o.orderNumber} · ${o.orderItems} Items', style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                  ],
                ),
              ),
              switch (o.status) {
                SheetStatus.pending => _ActionButton(label: 'Take Order', busy: busy, onPressed: onTakeOrder),
                SheetStatus.noOrder => TextButton.icon(onPressed: onUndoNoOrder, icon: const Icon(Icons.undo_rounded, size: 18), label: const Text('Undo No Order')),
                SheetStatus.ordered => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _SquareButton(tooltip: 'Order PDF', icon: Icons.picture_as_pdf_rounded, onPressed: busy ? null : onPdf),
                    const SizedBox(width: 6),
                    _SquareButton(tooltip: 'Share order', icon: Icons.share_rounded, onPressed: busy ? null : onShare),
                    if (onEditOrder != null) ...[
                      const SizedBox(width: 6),
                      FilledButton.tonal(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 46),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        ),
                        onPressed: busy ? null : onEditOrder,
                        child: busy ? const SizedBox(width: 18, height: 18, child: LogoLoader()) : const Text('Edit Order', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
                      ),
                    ],
                  ],
                ),
              },
            ],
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
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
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
      borderRadius: BorderRadius.circular(18),
      gradient: const LinearGradient(colors: [Color(0xFF3B4FD8), Color(0xFF5B3FE0)]),
      boxShadow: const [BoxShadow(color: Color(0x334338CA), blurRadius: 10, offset: Offset(0, 4))],
    ),
    child: Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: busy ? null : onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          child: busy
              ? const SizedBox(
                  width: 92,
                  height: 20,
                  child: Center(
                    child: SizedBox(width: 20, height: 20, child: LogoLoader(color: Colors.white)),
                  ),
                )
              : Text(
                  label,
                  style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600, color: Colors.white),
                ),
        ),
      ),
    ),
  );
}

/// No Order: the reason (one of Order Configuration's, or written), a note and a photo when asked for.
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
  NoOrderReason? _picked;
  Uint8List? _photo;
  bool _busy = false;
  String? _error;

  /// A daily outlet minimum is set: every No Order needs a photo (camera only).
  bool _photoAlways = false;

  @override
  void initState() {
    super.initState();
    widget.api.noOrderNeedsPhoto().then((v) {
      if (mounted && v) setState(() => _photoAlways = true);
    }, onError: (Object _) {});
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

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.markNoOrder(widget.outletId, at: widget.at, reasonId: _picked?.id, reason: _text.text, photo: _photo);
      if (mounted) Navigator.of(context).pop(true);
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reasons = _reasons;
    final written = reasons != null && reasons.isEmpty;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom + MediaQuery.paddingOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'No Order · ${widget.outletName}',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink),
          ),
          const SizedBox(height: 12),
          if (reasons == null && _error == null)
            const Center(
              child: Padding(padding: EdgeInsets.all(16), child: LogoLoader()),
            ),
          if (reasons != null && reasons.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [for (final r in reasons) ChoiceChip(label: Text(r.label), selected: _picked?.id == r.id, onSelected: _busy ? null : (_) => setState(() => _picked = r))],
            ),
          if (reasons != null) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _text,
              enabled: !_busy,
              maxLength: 500,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(
                labelText: written || (_picked?.reasonRequired ?? false) ? 'Reason *' : 'Note',
                hintText: 'Why did the outlet not order?',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
              ),
            ),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () async {
                          final bytes = await widget.photo();
                          if (bytes != null && mounted) setState(() => _photo = bytes);
                        },
                  icon: const Icon(Icons.photo_camera_outlined, size: 18),
                  label: Text(_photo == null ? (_photoAlways || (_picked?.imageRequired ?? false) ? 'Photo *' : 'Photo') : 'Retake photo'),
                ),
                const SizedBox(width: 10),
                if (_photo != null) const Text('Photo added', style: TextStyle(color: AppColors.success)),
              ],
            ),
            if (_photoAlways && _photo == null)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text('Take a photo of the outlet with the camera: a No Order counts toward your outlets today only with one.', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
              ),
          ],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(_error!, style: const TextStyle(color: AppColors.danger)),
            ),
          const SizedBox(height: 14),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              backgroundColor: AppColors.danger,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            ),
            onPressed: _busy || reasons == null ? null : _save,
            child: _busy ? const SizedBox(width: 22, height: 22, child: LogoLoader(color: Colors.white)) : const Text('Save No Order', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}
