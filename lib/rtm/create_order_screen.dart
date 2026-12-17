import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/place.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../hr/leave_screen.dart' show HrEmpty, HrProblem, leaveDate;
import '../profile/profile_photo.dart' show ProfilePhotos;
import 'order_api.dart';
import 'order_summary.dart';
import 'outlet_api.dart';
import 'outlet_screen.dart' show OptionSheet, PhotoPicker;
import 'retail_order_api.dart';
import 'retail_order_screen.dart' show NoOrderSheet, takePhoto;
import '../widgets/animated_logo.dart';

/// Where item pictures saved as paths ("/menu-images/x.jpg") are served: the ERP's site,
/// from ERP_PUBLIC_URL in env/db.env.json. Without it such items show an icon.
class ItemImages {
  static String? base;

  static String? url(String? path) {
    final p = path?.trim() ?? '';
    if (p.isEmpty) return null;
    if (p.startsWith('http://') || p.startsWith('https://')) return p;
    final b = base?.trim() ?? '';
    if (b.isEmpty) return null;
    return '${b.endsWith('/') ? b.substring(0, b.length - 1) : b}${p.startsWith('/') ? p : '/$p'}';
  }
}

String _qtyText(double n) => n == n.roundToDouble() ? n.toStringAsFixed(0) : n.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '');

/// How Create Order ended: the order saved, or No Order.
class OrderOutcome {
  const OrderOutcome(this.message);
  final String message;
}

/// RTM › Retail Order › Take Order › Create Order: at the outlet, the items it orders with
/// their quantities (TP from Standard Price Setup, the day's offers), then Next to review and
/// place the order. Saving checks again that the phone is within 50 m of the outlet.
class CreateOrderScreen extends StatefulWidget {
  const CreateOrderScreen({super.key, required this.auth, required this.outletId, required this.at, this.now, this.locator, this.photo, this.orderId});
  final AuthService auth;
  final String outletId;

  /// Where the phone was when Take Order found it at the outlet.
  final ({double lat, double lng, double accuracy}) at;
  final DateTime? now;
  final Locator? locator;
  final PhotoPicker? photo;

  /// Edit Order: today's pending order of the outlet.
  final String? orderId;

  @override
  State<CreateOrderScreen> createState() => _CreateOrderScreenState();
}

enum _Show { all, ordered, inStock, offers }

const _showNames = {_Show.all: 'All items', _Show.ordered: 'Added items only', _Show.inStock: 'In stock only', _Show.offers: 'Items with an offer'};

class _CreateOrderScreenState extends State<CreateOrderScreen> with SingleTickerProviderStateMixin {
  late final _api = OrderApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name, now: widget.now);
  late final _retail = RetailOrderApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name, store: ProfilePhotos.store, now: widget.now);
  late final _tabs = TabController(length: 2, vsync: this);
  final _started = DateTime.now();
  final _qty = <String, double>{};
  final _fields = <String, TextEditingController>{};
  Timer? _ticker;
  OrderForm? _form;
  String? _error;
  String _search = '';
  String? _itemType, _category, _subCategory;
  _Show _show = _Show.all;
  String? _special;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _load();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _tabs.dispose();
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final form = await _api.form(widget.outletId, orderId: widget.orderId);
      if (!mounted) return;
      setState(() {
        _form = form;
        final editing = form.editing;
        if (editing != null) {
          _qty
            ..clear()
            ..addAll(editing.quantities);
          for (final MapEntry(:key, :value) in editing.quantities.entries) {
            _field(key).text = _qtyText(value);
          }
          _special = editing.specialOfferId;
        }
      });
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  String get _timer {
    final s = DateTime.now().difference(_started).inSeconds;
    final h = s ~/ 3600, m = (s ~/ 60) % 60, sec = s % 60;
    return '${h > 0 ? '$h:' : ''}${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
  }

  TextEditingController _field(String id) => _fields[id] ??= TextEditingController(text: _qty[id] == null ? '' : _qtyText(_qty[id]!));

  /// The most of an item that can be ordered (with Stock Check on).
  double? _cap(PricedItem i) => i.available;

  void _setQty(PricedItem item, double qty, {bool fromField = false}) {
    var q = qty < 0 ? 0.0 : r3(qty);
    final cap = _cap(item);
    if (cap != null && q > cap) {
      q = cap;
      _say('${item.name}: the distributor can supply only ${_qtyText(cap)} ${item.uom}.');
      fromField = false;
    }
    setState(() {
      if (q > 0) {
        _qty[item.id] = q;
      } else {
        _qty.remove(item.id);
      }
    });
    if (!fromField) {
      final text = q > 0 ? _qtyText(q) : '';
      final c = _field(item.id);
      if (c.text != text) {
        c.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
      }
    }
  }

  /// The order as priced now, and why the picked special discount does not apply.
  (PricedOrder?, String?) _priced() {
    final form = _form;
    if (form == null || _qty.isEmpty) return (null, null);
    try {
      return (form.price(_qty, specialOfferId: _special), null);
    } on OutletException catch (e) {
      if (_special == null) return (null, e.message);
      try {
        return (form.price(_qty), e.message);
      } on OutletException {
        return (null, e.message);
      }
    }
  }

  Future<String?> _pick(String title, List<String> values, String? value) async {
    final picked = await showModalBottomSheet<(String?,)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => OptionSheet<String>(title: title, options: [for (final v in values) (v, v)], value: value, clearable: true),
    );
    return picked == null ? value : picked.$1;
  }

  Future<void> _tune() async {
    final picked = await showModalBottomSheet<_Show>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Show',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink),
                ),
              ),
            ),
            for (final s in _Show.values)
              ListTile(
                title: Text(_showNames[s]!),
                trailing: _show == s ? const Icon(Icons.check_rounded, color: AppColors.accent) : null,
                onTap: () => Navigator.of(context).pop(s),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked != null) setState(() => _show = picked);
  }

  Future<void> _noOrder() async {
    final form = _form;
    if (form == null) return;
    if (_qty.isNotEmpty) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('No Order?'),
          content: Text('The ${_qty.length} items added will be dropped and ${form.outlet.name} marked No Order today.'),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Keep ordering')),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('No Order', style: TextStyle(color: AppColors.danger)),
            ),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => NoOrderSheet(api: _retail, outletId: form.outlet.id, outletName: form.outlet.name, at: widget.at, photo: widget.photo ?? takePhoto),
    );
    if (saved == true && mounted) Navigator.of(context).pop(OrderOutcome('${form.outlet.name}: No Order saved.'));
  }

  Future<void> _history(PricedItem item) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _HistorySheet(api: _api, outletId: widget.outletId, item: item),
    );
  }

  Future<void> _next() async {
    final form = _form;
    if (form == null) return;
    final (order, problem) = _priced();
    if (order == null || _qty.isEmpty) {
      _say(problem ?? 'Add at least one item with its quantity.');
      return;
    }
    if (problem != null) {
      _say(problem);
      return;
    }
    final outcome = await Navigator.of(context).push<OrderOutcome>(
      MaterialPageRoute(
        builder: (_) => OrderReviewScreen(api: _api, form: form, quantities: Map.of(_qty), specialOfferId: _special, order: order, locator: widget.locator),
      ),
    );
    if (outcome != null && mounted) Navigator.of(context).pop(outcome);
  }

  @override
  Widget build(BuildContext context) {
    final form = _form;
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
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        form?.outlet.name ?? 'Create Order',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w500, color: AppColors.ink),
                      ),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(shape: const StadiumBorder(), padding: const EdgeInsets.fromLTRB(18, 10, 10, 10)),
                      onPressed: form == null ? null : _next,
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('Next', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                          Icon(Icons.chevron_right_rounded),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                ),
              ),
              Container(
                color: Colors.white.withValues(alpha: 0.5),
                child: TabBar(
                  controller: _tabs,
                  labelStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  tabs: const [
                    Tab(text: 'Order'),
                    Tab(text: 'Offer'),
                  ],
                ),
              ),
              Expanded(
                child: form == null
                    ? (_error == null
                          ? const Center(child: LogoLoader())
                          : ListView(
                              padding: const EdgeInsets.all(16),
                              children: [HrProblem(text: _error!, onRetry: _load)],
                            ))
                    : TabBarView(controller: _tabs, children: [_orderTab(form), _offerTab(form)]),
              ),
              if (form != null) _bottomBar(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _orderTab(OrderForm form) {
    final types = {for (final i in form.items) ?i.itemType}.toList()..sort();
    final categories = {
      for (final i in form.items)
        if (_itemType == null || i.itemType == _itemType) ?i.category,
    }.toList()..sort();
    final subs = {
      for (final i in form.items)
        if ((_itemType == null || i.itemType == _itemType) && (_category == null || i.category == _category)) ?i.subCategory,
    }.toList()..sort();
    final s = _search.toLowerCase();
    final shown = [
      for (final i in form.items)
        if ((s.isEmpty || i.name.toLowerCase().contains(s) || i.code.toLowerCase().contains(s)) &&
            (_itemType == null || i.itemType == _itemType) &&
            (_category == null || i.category == _category) &&
            (_subCategory == null || i.subCategory == _subCategory) &&
            switch (_show) {
              _Show.all => true,
              _Show.ordered => _qty.containsKey(i.id),
              _Show.inStock => (i.available ?? i.stock) > 0,
              _Show.offers => i.offer != null,
            })
          i,
    ];
    final (_, problem) = _priced();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
      children: [
        _OutletCard(outlet: form.outlet, timer: _timer),
        if (form.editing != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              'Editing ${form.editing!.number}: change the items and place it again.',
              style: const TextStyle(color: AppColors.accent, fontWeight: FontWeight.w500),
            ),
          ),
        if (form.outlet.noOrder)
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: Text(
              'Marked No Order today: placing an order replaces it.',
              style: TextStyle(color: AppColors.warning, fontWeight: FontWeight.w500),
            ),
          ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                onChanged: (v) => setState(() => _search = v.trim()),
                decoration: InputDecoration(
                  hintText: 'Search item',
                  isDense: true,
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: IconButton(
                    tooltip: 'Show',
                    onPressed: _tune,
                    icon: Icon(Icons.tune_rounded, color: _show == _Show.all ? AppColors.inkSoft : AppColors.accent),
                  ),
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.9),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                ),
              ),
            ),
            if (form.editing == null) ...[
              const SizedBox(width: 10),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.danger,
                  side: const BorderSide(color: AppColors.danger),
                  minimumSize: const Size(0, 48),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: _noOrder,
                child: const Text('No Order', style: TextStyle(fontWeight: FontWeight.w600)),
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _Dropdown(
                label: 'Item Type',
                value: _itemType,
                onTap: () async {
                  final v = await _pick('Item Type', types, _itemType);
                  if (v != _itemType) {
                    setState(() {
                      _itemType = v;
                      _category = null;
                      _subCategory = null;
                    });
                  }
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _Dropdown(
                label: 'Category',
                value: _category,
                onTap: () async {
                  final v = await _pick('Category', categories, _category);
                  if (v != _category) {
                    setState(() {
                      _category = v;
                      _subCategory = null;
                    });
                  }
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _Dropdown(
                label: 'Sub Cat',
                value: _subCategory,
                onTap: () async {
                  final v = await _pick('Sub Cat', subs, _subCategory);
                  setState(() => _subCategory = v);
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _Dropdown(
          label: 'Special discount',
          value: _special == null ? null : form.specials.where((o) => o.id == _special).map((o) => o.name).firstOrNull,
          empty: form.specials.isEmpty ? 'No offer applied' : 'Best automatic offer',
          icon: Icons.local_offer_outlined,
          onTap: form.specials.isEmpty
              ? null
              : () async {
                  final picked = await showModalBottomSheet<(String?,)>(
                    context: context,
                    isScrollControlled: true,
                    showDragHandle: true,
                    builder: (_) => OptionSheet<String>(title: 'Special discount', options: [for (final o in form.specials) (o.id, specialText(o))], value: _special, clearable: true),
                  );
                  if (picked != null) setState(() => _special = picked.$1);
                },
        ),
        if (problem != null && _special != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(problem, style: const TextStyle(color: AppColors.danger)),
          ),
        if (form.stockChecked)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Stock Check is on: only what the distributor can supply (stock less open orders of the last 6 days) can be ordered.', style: TextStyle(fontSize: 13, color: AppColors.inkMuted)),
          ),
        const SizedBox(height: 12),
        if (form.items.isEmpty)
          const HrEmpty(icon: Icons.inventory_2_outlined, title: 'No items', text: 'No item has a trade price in Standard Price Setup for today.')
        else if (shown.isEmpty)
          const HrEmpty(icon: Icons.search_off_rounded, title: 'No items', text: 'No item matches the search or the filters.'),
        for (final i in shown)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: ItemOrderCard(
              item: i,
              qty: _qty[i.id] ?? 0,
              field: _field(i.id),
              onChanged: (q, {bool fromField = false}) => _setQty(i, q, fromField: fromField),
              onHistory: () => _history(i),
            ),
          ),
      ],
    );
  }

  Widget _offerTab(OrderForm form) {
    final names = {for (final i in form.items) i.id: i.name, ...form.names};
    if (form.offers.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: const [HrEmpty(icon: Icons.local_offer_outlined, title: 'No offers', text: 'No offer runs for this outlet today.')],
      );
    }
    String line(ActiveOffer o, OfferLine l) => switch (o.kind) {
      'OFFER' => '${names[l.itemId] ?? 'Item'}: buy ${_qtyText(l.buyQty)} get ${_qtyText(l.freeQty)} ${l.freeItemId == l.itemId ? 'free' : names[l.freeItemId] ?? 'free item'}${l.maxQty != null && l.maxQty! > 0 ? ' (up to ${_qtyText(l.maxQty!)} free)' : ''}',
      _ => '${names[l.itemId] ?? 'Item'}: ${l.discountBy == 'PERCENT' ? '${_qtyText(l.discountValue)}% off TP' : '${taka(l.discountValue)} off per unit'}${l.maxQty != null && l.maxQty! > 0 ? ' (up to ${_qtyText(l.maxQty!)})' : ''}',
    };
    const kinds = {'SPECIAL': ('Special discount', AppColors.violet), 'PRODUCT': ('Product discount', AppColors.accent), 'OFFER': ('Free goods', AppColors.success)};
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
      children: [
        for (final o in form.offers)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: _card(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        o.name,
                        style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600, color: AppColors.ink),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(color: (kinds[o.kind]?.$2 ?? AppColors.inkMuted).withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
                      child: Text(
                        kinds[o.kind]?.$1 ?? o.kind,
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: kinds[o.kind]?.$2 ?? AppColors.inkMuted),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                if (o.kind == 'SPECIAL') Text(specialText(o), style: const TextStyle(color: AppColors.inkSoft)),
                for (final l in o.items)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text('• ${line(o, l)}', style: const TextStyle(color: AppColors.inkSoft)),
                  ),
                if (o.kind == 'SPECIAL' && form.specials.length > 1 || (o.kind == 'SPECIAL' && !o.isAutoApplied))
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => setState(() {
                        _special = _special == o.id ? null : o.id;
                        _tabs.animateTo(0);
                      }),
                      child: Text(_special == o.id ? 'Remove' : 'Apply'),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _bottomBar() {
    final (order, _) = _priced();
    final items = _qty.length;
    final quantity = _qty.values.fold<double>(0, (t, q) => t + q);
    return Material(
      color: AppColors.accent,
      child: InkWell(
        onTap: _next,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Net Pay ${taka(order?.total ?? 0)}',
                        style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: Colors.white),
                      ),
                      Text(
                        '$items items, and ${_qtyText(quantity)} quantities${order != null && order.discount > 0 ? ' · discount ${taka(order.discount)}' : ''}${order != null && order.free.isNotEmpty ? ' · ${order.free.length} free' : ''}',
                        style: TextStyle(fontSize: 13.5, color: Colors.white.withValues(alpha: 0.85)),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: Colors.white, size: 30),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

BoxDecoration _card() => BoxDecoration(
  color: Colors.white.withValues(alpha: 0.92),
  borderRadius: BorderRadius.circular(18),
  boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 8, offset: Offset(0, 3))],
);

class _OutletCard extends StatelessWidget {
  const _OutletCard({required this.outlet, required this.timer});
  final OrderOutlet outlet;
  final String timer;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: _card(),
    child: Row(
      children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(14)),
          child: const Icon(Icons.storefront_rounded, color: AppColors.accent),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                outlet.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600, color: AppColors.ink),
              ),
              const SizedBox(height: 2),
              Text(
                outlet.area ?? outlet.code,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            const Text('At outlet', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
            Text(
              timer,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.success, fontFeatures: [FontFeature.tabularFigures()]),
            ),
          ],
        ),
      ],
    ),
  );
}

class _Dropdown extends StatelessWidget {
  const _Dropdown({required this.label, required this.value, required this.onTap, this.empty, this.icon});
  final String label;
  final String? value;
  final VoidCallback? onTap;
  final String? empty;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(14),
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white),
      ),
      child: Row(
        children: [
          if (icon != null) ...[Icon(icon, size: 20, color: value == null ? AppColors.inkMuted : AppColors.violet), const SizedBox(width: 8)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5, color: AppColors.inkMuted),
                ),
                Text(
                  value ?? empty ?? 'All',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500, color: value == null ? AppColors.inkMuted : AppColors.ink),
                ),
              ],
            ),
          ),
          Icon(Icons.expand_more_rounded, color: onTap == null ? AppColors.line : AppColors.inkSoft),
        ],
      ),
    ),
  );
}

typedef QtyChanged = void Function(double qty, {bool fromField});

/// An item on Create Order: picture, MRP and TP, total, stock, the quantity and − / +.
class ItemOrderCard extends StatelessWidget {
  const ItemOrderCard({super.key, required this.item, required this.qty, required this.field, required this.onChanged, required this.onHistory});
  final PricedItem item;
  final double qty;
  final TextEditingController field;
  final QtyChanged onChanged;
  final VoidCallback onHistory;

  @override
  Widget build(BuildContext context) {
    final url = ItemImages.url(item.imageUrl);
    final placeholder = Container(
      color: AppColors.accentSoft,
      child: const Icon(Icons.inventory_2_outlined, color: AppColors.accent),
    );
    final stock = item.available ?? item.stock;
    final added = qty > 0;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: _card().copyWith(border: Border.all(color: added ? AppColors.accent.withValues(alpha: 0.6) : Colors.transparent, width: 1.4)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 64,
                  height: 64,
                  child: url == null ? placeholder : Image.network(url, fit: BoxFit.cover, errorBuilder: (_, _, _) => placeholder),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink),
                    ),
                    const SizedBox(height: 3),
                    Text('MRP ${item.mrp.toStringAsFixed(2)} • TP ${item.tp.toStringAsFixed(2)}', style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
                    const SizedBox(height: 2),
                    Text(
                      'Total: ${(r2(qty * item.tp)).toStringAsFixed(2)}',
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: added ? AppColors.accent : AppColors.inkMuted),
                    ),
                    const SizedBox(height: 2),
                    Text('${item.available != null ? 'Available' : 'Stock'}: ${_qtyText(stock)} ${item.uom.toUpperCase()}   Min: ${_qtyText(item.minQty)}', style: TextStyle(fontSize: 12.5, color: stock > 0 ? AppColors.inkMuted : AppColors.warning)),
                    if (item.offer != null) ...[
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          const Icon(Icons.local_offer_rounded, size: 14, color: AppColors.success),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              item.offer!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5, color: AppColors.success, fontWeight: FontWeight.w500),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 44,
                  child: TextField(
                    key: ValueKey('qty-${item.id}'),
                    controller: field,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d{0,7}(\.\d{0,3})?'))],
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                    onChanged: (v) => onChanged(double.tryParse(v) ?? 0, fromField: true),
                    decoration: InputDecoration(
                      hintText: 'Qty',
                      contentPadding: EdgeInsets.zero,
                      filled: true,
                      fillColor: AppColors.control,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'Order history',
                onPressed: onHistory,
                icon: const Icon(Icons.history_rounded, color: AppColors.inkSoft),
              ),
              IconButton.filledTonal(tooltip: 'Less', onPressed: qty > 0 ? () => onChanged(qty - 1) : null, icon: const Icon(Icons.remove_rounded)),
              const SizedBox(width: 4),
              IconButton.filled(tooltip: 'More', onPressed: () => onChanged(qty + 1), icon: const Icon(Icons.add_rounded)),
            ],
          ),
        ],
      ),
    );
  }
}

class _HistorySheet extends StatelessWidget {
  const _HistorySheet({required this.api, required this.outletId, required this.item});
  final OrderApi api;
  final String outletId;
  final PricedItem item;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
    child: Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.paddingOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            item.name,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink),
          ),
          const Text('Last orders of this item at the outlet', style: TextStyle(color: AppColors.inkMuted)),
          const SizedBox(height: 10),
          Flexible(
            child: FutureBuilder<List<ItemHistory>>(
              future: api.history(outletId, item.id),
              builder: (context, snap) {
                if (snap.hasError) return Text('${snap.error}', style: const TextStyle(color: AppColors.danger));
                final rows = snap.data;
                if (rows == null) {
                  return const Center(
                    child: Padding(padding: EdgeInsets.all(16), child: LogoLoader()),
                  );
                }
                if (rows.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('The outlet has not ordered this item yet.', textAlign: TextAlign.center),
                  );
                }
                return ListView(
                  shrinkWrap: true,
                  children: [
                    for (final r in rows)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('${_qtyText(r.qty)} ${item.uom} × ${r.rate.toStringAsFixed(2)}'),
                        subtitle: Text('${leaveDate(r.date)} · ${r.number}'),
                        trailing: Text(r.status[0] + r.status.substring(1).toLowerCase(), style: const TextStyle(color: AppColors.inkMuted)),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

/// Order Review: the outlet, the items with their quantities, ORDER TRANSACTION (with a
/// Collection taken with the order) and "Tap & hold" to place it. Placing takes the
/// location again (the phone must still be at the outlet); then Retail Order Summary.
class OrderReviewScreen extends StatefulWidget {
  const OrderReviewScreen({super.key, required this.api, required this.form, required this.quantities, required this.order, this.specialOfferId, this.locator});
  final OrderApi api;
  final OrderForm form;
  final Map<String, double> quantities;
  final String? specialOfferId;
  final PricedOrder order;
  final Locator? locator;

  @override
  State<OrderReviewScreen> createState() => _OrderReviewScreenState();
}

class _OrderReviewScreenState extends State<OrderReviewScreen> {
  late final _remarks = TextEditingController(text: widget.form.editing?.remarks ?? '');
  CollectionInput? _collection;
  bool _busy = false;
  String? _error;

  Locator get _locator => widget.locator ?? () => locateMe(refuseMock: true);

  @override
  void dispose() {
    _remarks.dispose();
    super.dispose();
  }

  Future<void> _editCollection() async {
    final due = widget.form.ledger;
    if (due <= 0.005) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('${widget.form.outlet.name} owes nothing (Ledger Balance ${taka(due)}), so there is nothing to collect.')));
      return;
    }
    final picked = await showModalBottomSheet<(CollectionInput?,)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => CollectionSheet(due: due, initial: _collection),
    );
    if (picked != null) setState(() => _collection = picked.$1);
  }

  Future<void> _place() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    OrderDetail saved;
    try {
      final at = await _locator();
      saved = await widget.api.save(widget.form.outlet.id, widget.quantities, at: at, specialOfferId: widget.specialOfferId, remarks: _remarks.text, orderId: widget.form.editing?.orderId, collection: _collection);
    } on LocationException catch (e) {
      if (mounted) setState(() => _error = e.message);
      return;
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    final changed = widget.form.editing != null;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      showDragHandle: true,
      builder: (sheet) => OrderSummarySheet(order: saved, success: true, changed: changed, onDone: () => Navigator.of(sheet).pop()),
    );
    if (mounted) Navigator.of(context).pop(OrderOutcome('Order ${saved.number} ${changed ? 'updated' : 'placed'}: ${taka(saved.total)}.'));
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.order;
    final items = widget.form.byId;
    return Scaffold(
      body: SoftBackground(
        child: SafeArea(
          child: Column(
            children: [
              Container(
                color: Colors.white.withValues(alpha: 0.5),
                padding: const EdgeInsets.all(8),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Back',
                      onPressed: _busy ? null : () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        widget.form.editing == null ? 'Order Review' : 'Order Review · ${widget.form.editing!.number}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w500, color: AppColors.ink),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                  children: [
                    OrderOutletCard(name: widget.form.outlet.name, area: widget.form.outlet.area, items: o.bought.length, quantity: o.quantity),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 128,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (final l in o.lines)
                            Padding(
                              padding: const EdgeInsets.only(right: 10),
                              child: ItemQtyTile(name: l.name ?? '', imageUrl: items[l.itemId]?.imageUrl, qty: l.qty, uom: items[l.itemId]?.uom ?? 'pcs', free: l.isFree),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    OrderTransaction(itemTotal: o.subtotal, itemDiscount: o.itemDiscount, invoiceDiscount: o.specialDiscount, collection: _collection?.amount ?? 0, ledger: widget.form.ledger, netPayable: o.total, onEditCollection: _busy ? null : _editCollection),
                    if (o.special != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8, left: 4),
                        child: Text('Invoice discount: ${o.special!.name}${o.specialAuto ? ' (auto)' : ''}', style: const TextStyle(fontSize: 13, color: AppColors.success)),
                      ),
                    if (_collection != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4, left: 4),
                        child: Text('Collection by ${paymentMethods[_collection!.method]}${(_collection!.reference ?? '').isEmpty ? '' : ' · ${_collection!.reference}'}', style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                      ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _remarks,
                      enabled: !_busy,
                      maxLength: 500,
                      minLines: 1,
                      maxLines: 4,
                      decoration: InputDecoration(
                        labelText: 'Remarks',
                        filled: true,
                        fillColor: Colors.white.withValues(alpha: 0.9),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_error != null)
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: AppColors.danger.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
                        child: Text(_error!, style: const TextStyle(color: AppColors.danger)),
                      ),
                    HoldToConfirm(busy: _busy, onConfirmed: _busy ? null : _place),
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
