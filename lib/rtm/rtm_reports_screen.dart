import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../auth/auth_service.dart';
import '../core/app_icons.dart';
import '../core/money.dart';
import '../core/theme.dart';
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart' show QuotationEmpty, QuotationProblem, quotationDate, quotationGradient, quotationQty;
import '../sales/report_screen.dart' show SalesPickSheet, reportResultViews, shareReportCsv;
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'outlet_api.dart' show AreaNode, OutletException;
import 'outlet_screen.dart' show OptionSheet;
import 'rtm_style.dart';
import 'retail_order_api.dart';
import 'rtm_access.dart';
import 'rtm_order_report_api.dart';
import 'rtm_report_api.dart';

const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

/// The page every RTM report screen sits on: header, then [children] in a refreshable list.
class _Page extends StatelessWidget {
  const _Page({required this.title, required this.children, this.onRefresh, this.trailing, this.listKey});
  final String title;
  final List<Widget> children;
  final Future<void> Function()? onRefresh;
  final Widget? trailing;
  final Key? listKey;

  @override
  Widget build(BuildContext context) {
    final list = ListView(
      key: listKey,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(16, 14, 16, 32 + MediaQuery.paddingOf(context).bottom),
      children: children,
    );
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: RtmCanvas(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              RtmHeader(title: title, trailing: trailing),
              Expanded(child: onRefresh == null ? list : LogoRefresh(onRefresh: onRefresh!, child: list)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Two fields to a row.
List<Widget> _pairs(List<Widget> fields) => [
      for (var i = 0; i < fields.length; i += 2)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: fields[i]),
            const SizedBox(width: 10),
            Expanded(child: i + 1 < fields.length ? fields[i + 1] : const SizedBox.shrink()),
          ]),
        ),
    ];

Future<DateTime?> _pickDate(BuildContext context, DateTime? v, DateTime today, String label) =>
    showDatePicker(context: context, initialDate: v ?? today, firstDate: DateTime(2020), lastDate: DateTime(today.year + 2), helpText: label);

/// Base Point › Route › Market of the RTM pages.
class _AreaFields extends StatelessWidget {
  const _AreaFields({required this.areas, required this.basePoint, required this.route, required this.market, required this.onChanged, this.baseRequired = false});
  final SalesAreas? areas;
  final String? basePoint, route, market;
  final bool baseRequired;
  final void Function(String? basePoint, String? route, String? market) onChanged;

  @override
  Widget build(BuildContext context) {
    Widget field(String label, String? value, List<AreaNode> options, ValueChanged<String?> set, {bool clearable = true}) => SalesTapField(
          key: Key('area-$label'),
          label: label,
          required: !clearable,
          value: options.where((o) => o.id == value).firstOrNull?.name,
          placeholder: 'All',
          icon: Icons.keyboard_arrow_down_rounded,
          greyed: options.isEmpty,
          onTap: options.isEmpty
              ? null
              : () async {
                  final picked = await showModalBottomSheet<(String?,)>(
                    context: context,
                    isScrollControlled: true,
                    showDragHandle: true,
                    builder: (_) => OptionSheet<String>(title: label, options: [for (final o in options) (o.id, o.name)], value: value, clearable: clearable),
                  );
                  if (picked != null) set(picked.$1);
                },
        );
    final a = areas;
    return Column(children: _pairs([
      field('Base Point', basePoint, a?.basePoints ?? const [], (v) => onChanged(v, null, null), clearable: !baseRequired),
      field('Route', route, a?.under(basePoint) ?? const [], (v) => onChanged(basePoint, v, null)),
      field('Market', market, a?.under(route) ?? const [], (v) => onChanged(basePoint, route, v)),
    ]));
  }
}

// ───────────────────────────── Sales Analytics ─────────────────────────────

/// Quick Access › Sales Analytics: the ERP's RTM Sales Reports, searchable.
class RtmSalesAnalyticsScreen extends StatefulWidget {
  const RtmSalesAnalyticsScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => RtmSalesAnalyticsScreen(auth: auth)));

  @override
  State<RtmSalesAnalyticsScreen> createState() => _RtmSalesAnalyticsScreenState();
}

class _RtmSalesAnalyticsScreenState extends State<RtmSalesAnalyticsScreen> {
  var _term = '';

  void _open(RtmReportDef def) {
    if (def.key == 'OUTLET_REPORT') {
      RtmOutletReportScreen.open(context, widget.auth);
    } else {
      RtmReportScreen.open(context, widget.auth, def);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = _term.toLowerCase();
    final shown = [for (final r in rtmReports) if (t.isEmpty || r.label.toLowerCase().contains(t)) r];
    return _Page(title: 'Sales Analytics', children: [
      TextField(
        onChanged: (v) => setState(() => _term = v.trim()),
        decoration: InputDecoration(
          hintText: 'Search ${rtmReports.length} reports',
          prefixIcon: const Icon(Icons.search_rounded),
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(vertical: 16),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: Colors.white)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: Colors.white)),
        ),
      ),
      const SizedBox(height: 14),
      for (final r in shown) ...[
        Material(
          key: Key('report-${r.key}'),
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () => _open(r),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
              child: Row(children: [
                // The team's logo for the report, else its icon on the page's gradient.
                if (appIconAsset(r.label) != null)
                  AppIcon(r.label, fallback: r.icon, size: 48)
                else
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(gradient: quotationGradient, borderRadius: BorderRadius.circular(16)),
                    child: Icon(r.icon, color: Colors.white),
                  ),
                const SizedBox(width: 14),
                Expanded(child: Text(r.label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.ink))),
                const Icon(Icons.chevron_right_rounded, color: AppColors.inkSoft),
              ]),
            ),
          ),
        ),
        const SizedBox(height: 12),
      ],
      if (shown.isEmpty) const QuotationEmpty(icon: Icons.search_off_rounded, title: 'No report found', text: 'Try another name.'),
    ]);
  }
}

// ───────────────────────────── One report ─────────────────────────────

/// One RTM report: the filters its Report Type shows, View, a total card and a card per row.
class RtmReportScreen extends StatefulWidget {
  const RtmReportScreen({super.key, required this.auth, required this.def, this.now});
  final AuthService auth;
  final RtmReportDef def;
  final DateTime? now;

  static Future<void> open(BuildContext context, AuthService auth, RtmReportDef def) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => RtmReportScreen(auth: auth, def: def)));

  @override
  State<RtmReportScreen> createState() => _RtmReportScreenState();
}

class _RtmReportScreenState extends State<RtmReportScreen> {
  late final _api = RtmReportApi(widget.auth.db, userId: widget.auth.user!.id, now: widget.now);
  RtmReportOptions? _options;
  String? _officeId, _groupId, _distId, _itemId, _categoryId, _srId, _routeId;
  final _area = <int, String>{};
  late final DateTime _today = _api.today;
  late DateTime? _from = DateTime(_today.year, _today.month), _to = _today, _date = _today;
  late int _year = _today.year, _month = _today.month;
  DateTime? _compareFrom, _compareTo;
  var _basis = 'EMPLOYEE', _rankWhat = 'DISTRIBUTOR', _rankBy = 'SALES_VALUE';
  var _quantityWise = false, _distributorWise = false, _outletWise = false;
  ReportResult? _result;
  var _loading = false;
  String? _error;

  RtmReportDef get def => widget.def;
  bool has(RtmFilter f) => def.filters.contains(f);
  bool needs(RtmFilter f) => def.required.contains(f);

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final o = await _api.options(def);
      if (!mounted) return;
      setState(() => _options = o);
      // Shown at once unless it waits for an area or a route.
      if (!needs(RtmFilter.area) && !needs(RtmFilter.userRoute)) {
        await _view();
      } else {
        setState(() => _loading = false);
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

  String? get _nodeId {
    final layers = _options?.layers ?? const [];
    for (final l in layers.reversed) {
      if (_area[l.level] != null) return _area[l.level];
    }
    return null;
  }

  Future<void> _view() async {
    if (_options == null) return _start();
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await _api.run(
        def,
        RtmReportQuery(
          officeId: has(RtmFilter.office) ? _officeId : null,
          customerGroupId: has(RtmFilter.customerGroup) ? _groupId : null,
          distributorId: has(RtmFilter.distributor) ? _distId : null,
          itemId: has(RtmFilter.item) ? _itemId : null,
          categoryId: has(RtmFilter.category) ? _categoryId : null,
          nodeId: has(RtmFilter.area) ? _nodeId : null,
          from: has(RtmFilter.from) ? _from : null,
          to: has(RtmFilter.to) ? _to : null,
          date: has(RtmFilter.date) ? _date : null,
          year: has(RtmFilter.month) ? _year : null,
          month: has(RtmFilter.month) ? _month : null,
          srId: has(RtmFilter.salesForce) || has(RtmFilter.userRoute) ? _srId : null,
          routeId: has(RtmFilter.userRoute) ? _routeId : null,
          basis: _basis,
          quantityWise: _quantityWise,
          distributorWise: _distributorWise,
          outletWise: _outletWise,
          rankWhat: _rankWhat,
          rankBy: _rankBy,
          compareFrom: has(RtmFilter.compare) ? _compareFrom : null,
          compareTo: has(RtmFilter.compare) ? _compareTo : null,
        ),
      );
      if (mounted) {
        setState(() {
          _result = r;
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

  Future<String?> _pick(String title, List<RtmOption> options, String? all) => showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        builder: (_) => SalesPickSheet(title: title, options: [if (all != null) (id: '', name: all), ...options]),
      );

  Widget _pickField(String label, String? value, List<RtmOption>? list, String? all, ValueChanged<String?> set, {bool required = false}) => SalesTapField(
        key: Key('filter-$label'),
        label: label,
        required: required,
        value: list?.where((e) => e.id == value).firstOrNull?.name,
        placeholder: all ?? 'Pick',
        icon: Icons.keyboard_arrow_down_rounded,
        greyed: list != null && list.isEmpty,
        onTap: list == null || list.isEmpty
            ? null
            : () async {
                final v = await _pick(label, list, all);
                if (v != null) setState(() => set(v.isEmpty ? null : v));
              },
      );

  Widget _dateField(String label, DateTime? v, ValueChanged<DateTime?> set, {bool required = false, bool clearable = false}) => SalesTapField(
        key: Key('filter-$label'),
        label: label,
        required: required,
        value: v == null ? null : quotationDate(v),
        placeholder: clearable ? 'None' : label,
        icon: Icons.calendar_month_rounded,
        onTap: () async {
          final p = await _pickDate(context, v, _today, label);
          if (p != null) setState(() => set(p));
        },
      );

  Widget _dropdown(String label, String value, List<(String, String)> items, ValueChanged<String> set) => DropdownButtonFormField<String>(
        key: Key('filter-$label'),
        initialValue: value,
        isExpanded: true,
        decoration: salesFieldDecoration(label),
        items: [for (final (v, l) in items) DropdownMenuItem(value: v, child: Text(l, overflow: TextOverflow.ellipsis))],
        onChanged: (v) => setState(() => set(v ?? value)),
      );

  Widget _toggle(String label, bool value, ValueChanged<bool> set) => CheckboxListTile(
        key: Key('filter-$label'),
        value: value,
        onChanged: (v) => setState(() => set(v ?? false)),
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: Text(label, style: const TextStyle(fontSize: 15, color: AppColors.inkSoft)),
      );

  List<Widget> _areaFields(RtmReportOptions o) {
    final out = <Widget>[];
    String? parent;
    for (var i = 0; i < o.layers.length; i++) {
      final l = o.layers[i];
      final options = [for (final n in l.nodes) if (i == 0 || n.parentId == parent) (id: n.id, name: n.name)];
      final enabled = i == 0 || parent != null;
      final last = i == o.layers.length - 1;
      out.add(_pickField(l.name, _area[l.level], enabled ? options : const [], 'All', (v) {
        _area[l.level] = v ?? '';
        if (v == null) _area.remove(l.level);
        for (final k in [for (final x in o.layers) if (x.level > l.level) x.level]) {
          _area.remove(k);
        }
      }, required: last && needs(RtmFilter.area)));
      parent = _area[l.level];
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final o = _options;
    final r = _result;
    final groups = o?.groups;
    final dists = o == null
        ? null
        : [
            for (final d in o.distributors)
              if ((_officeId == null || !has(RtmFilter.office) || d.officeId == _officeId) && (_groupId == null || !has(RtmFilter.customerGroup) || d.groupId == _groupId)) (id: d.id, name: d.name),
          ];
    final force = o?.salesForce;
    final sf = force?.where((s) => s.id == _srId).firstOrNull;
    final fields = <Widget>[
      if (has(RtmFilter.office) && (o?.offices.length ?? 0) > 1) _pickField('Office', _officeId, o?.offices, 'All offices', (v) => _officeId = v),
      if (has(RtmFilter.customerGroup)) _pickField('Customer Group', _groupId, groups, 'All groups', (v) => _groupId = v),
      if (has(RtmFilter.distributor)) _pickField('Distributor', _distId, dists, 'All distributors', (v) => _distId = v),
      if (has(RtmFilter.item)) _pickField('Item', _itemId, o?.items, 'All items', (v) => _itemId = v),
      if (has(RtmFilter.category)) _pickField('Item Category', _categoryId, o?.categories, 'All categories', (v) => _categoryId = v),
      if (has(RtmFilter.salesForce) && !has(RtmFilter.userRoute))
        _pickField('Sales Force', _srId, force == null ? null : [for (final s in force) (id: s.id, name: s.label)], 'All', (v) => _srId = v),
      if (has(RtmFilter.userRoute)) ...[
        _pickField('Sales Force', _srId, force == null ? null : [for (final s in force) (id: s.id, name: s.label)], null, (v) {
          _srId = v;
          final routes = force?.where((s) => s.id == v).firstOrNull?.routes ?? const [];
          _routeId = routes.length == 1 ? routes.single.id : null;
        }, required: true),
        _pickField('Route', _routeId, sf?.routes ?? const [], null, (v) => _routeId = v, required: true),
      ],
      if (has(RtmFilter.basis)) _dropdown('Basis', _basis, const [('EMPLOYEE', 'Employee'), ('DISTRIBUTOR', 'Distributor')], (v) => _basis = v),
      if (has(RtmFilter.rankWhat))
        _dropdown('Rank', _rankWhat, const [('DISTRIBUTOR', 'Distributor'), ('PRODUCT', 'Product'), ('SALES_FORCE', 'Sales Force')], (v) {
          _rankWhat = v;
          if (v == 'PRODUCT' && _rankBy == 'COLLECTION') _rankBy = 'SALES_VALUE';
          if (v != 'PRODUCT' && _rankBy == 'SALES_QTY') _rankBy = 'SALES_VALUE';
        }),
      if (has(RtmFilter.rankBy))
        _dropdown('Rank By', _rankBy, [
          ('SALES_VALUE', 'Sales Value'),
          if (_rankWhat == 'PRODUCT') ('SALES_QTY', 'Sales Qty'),
          ('ORDER_VALUE', 'Order Value'),
          if (_rankWhat != 'PRODUCT') ('COLLECTION', 'Collection'),
          ('OUTLETS', 'Outlets'),
        ], (v) => _rankBy = v),
      if (has(RtmFilter.month)) ...[
        _dropdown('Year', '$_year', [for (var y = _today.year - 3; y <= _today.year + 1; y++) ('$y', '$y')], (v) => _year = int.parse(v)),
        _dropdown('Month', '$_month', [for (var m = 1; m <= 12; m++) ('$m', _months[m - 1])], (v) => _month = int.parse(v)),
      ],
      if (has(RtmFilter.date)) _dateField('Date', _date, (v) => _date = v, required: needs(RtmFilter.date)),
      if (has(RtmFilter.from)) ...[
        _dateField('From Date', _from, (v) => _from = v, required: needs(RtmFilter.from)),
        _dateField('To Date', _to, (v) => _to = v, required: needs(RtmFilter.to)),
      ],
      if (has(RtmFilter.compare)) ...[
        _dateField('Compare From', _compareFrom, (v) => _compareFrom = v, clearable: true),
        _dateField('Compare To', _compareTo, (v) => _compareTo = v, clearable: true),
      ],
      if (has(RtmFilter.area) && o != null) ..._areaFields(o),
    ];
    return _Page(
      title: def.label,
      onRefresh: _view,
      listKey: const Key('rtm-report'),
      trailing: r == null || r.rows.isEmpty ? null : IconButton(tooltip: 'Share as CSV', onPressed: () => shareReportCsv(r), icon: const Icon(Icons.ios_share_rounded, color: AppColors.ink)),
      children: [
        if (o != null && o.limited)
          const Padding(padding: EdgeInsets.only(bottom: 10), child: Text('Showing your own area only.', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted))),
        ..._pairs(fields),
        if (has(RtmFilter.quantityWise)) _toggle('Quantity Wise', _quantityWise, (v) => _quantityWise = v),
        if (has(RtmFilter.distributorWise)) _toggle('Distributor Wise', _distributorWise, (v) => _distributorWise = v),
        if (has(RtmFilter.outletWise)) _toggle('Outlet Wise', _outletWise, (v) => _outletWise = v),
        const SizedBox(height: 6),
        SalesPrimaryButton(key: const Key('report-view'), label: 'View', busy: _loading && o != null, onPressed: _loading ? null : _view),
        const SizedBox(height: 18),
        if (_error != null) QuotationProblem(text: _error!, onRetry: _view),
        if (_loading && r == null && _error == null)
          const Padding(padding: EdgeInsets.only(top: 40), child: Center(child: LogoLoader()))
        else if (r == null && _error == null)
          QuotationEmpty(icon: Icons.tune_rounded, title: 'Pick the filters', text: needs(RtmFilter.userRoute) ? 'Pick the sales force and route, then View.' : 'Pick the area, then View.')
        else if (r != null && r.rows.isEmpty && _error == null)
          const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No Data Found', text: 'Change the filters above and search again.')
        else if (r != null && _error == null) ...reportResultViews(r),
      ],
    );
  }
}

/// Quick Access › Stock Report: Distributor Stock on its own.
class RtmStockReportScreen {
  static Future<void> open(BuildContext context, AuthService auth) => RtmReportScreen.open(context, auth, rtmStockReport);
}

// ───────────────────────────── Order Report ─────────────────────────────

const _stageColors = {
  OrderStage.pending: AppColors.orange,
  OrderStage.partial: Color(0xFF0EA5E9),
  OrderStage.full: AppColors.success,
  OrderStage.reject: AppColors.danger,
};

/// Quick Access › Order Report: retail orders of a Base Point › Route › Market From – To, by status.
class RtmOrderReportScreen extends StatefulWidget {
  const RtmOrderReportScreen({super.key, required this.auth, this.now});
  final AuthService auth;
  final DateTime? now;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => RtmOrderReportScreen(auth: auth)));

  @override
  State<RtmOrderReportScreen> createState() => _RtmOrderReportScreenState();
}

class _RtmOrderReportScreenState extends State<RtmOrderReportScreen> {
  late final _api = RtmOrderReportApi(widget.auth.db, userId: widget.auth.user!.id, now: widget.now);
  late final _areasApi = RetailOrderApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name, now: widget.now);
  SalesAreas? _areas;
  String? _basePoint, _route, _market;
  late DateTime _from = _api.today.subtract(const Duration(days: 6)), _to = _api.today;
  OrderStage? _stage;
  List<RtmOrderRow>? _rows;
  var _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final areas = await _areasApi.areasFor(RtmPage.order);
      if (!mounted) return;
      setState(() => _areas = areas);
      await _load();
    } on OutletException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    }
  }

  Future<void> _load() async {
    if (_areas == null) return _start();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await _api.orders(nodeId: _market ?? _route ?? _basePoint, from: _from, to: _to);
      if (mounted) {
        setState(() {
          _rows = rows;
          _loading = false;
        });
      }
    } on OutletException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    }
  }

  Future<void> _details(RtmOrderRow o) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        backgroundColor: Colors.white,
        builder: (_) => _OrderLines(order: o, load: () => _api.lines(o.id)),
      );

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final counts = {for (final s in OrderStage.values) s: rows?.where((r) => r.stage == s).length ?? 0};
    final shown = rows == null ? null : [for (final r in rows) if (_stage == null || r.stage == _stage) r];
    Widget chip(String label, OrderStage? s, int n) {
      final on = _stage == s;
      final color = s == null ? AppColors.accent : _stageColors[s]!;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ChoiceChip(
          key: Key('stage-${s?.name ?? 'all'}'),
          selected: on,
          showCheckmark: false,
          label: Text('$label ($n)'),
          labelStyle: TextStyle(color: on ? Colors.white : color, fontWeight: FontWeight.w600),
          selectedColor: color,
          backgroundColor: Colors.white,
          side: BorderSide(color: color.withValues(alpha: 0.5)),
          onSelected: (_) => setState(() => _stage = s),
        ),
      );
    }

    return _Page(
      title: 'Order Report',
      onRefresh: _load,
      listKey: const Key('order-report'),
      children: [
        _AreaFields(
          areas: _areas,
          basePoint: _basePoint,
          route: _route,
          market: _market,
          onChanged: (b, r, m) {
            setState(() {
              _basePoint = b;
              _route = r;
              _market = m;
            });
            _load();
          },
        ),
        ..._pairs([
          SalesTapField(
            key: const Key('order-from'),
            label: 'From Date',
            value: quotationDate(_from),
            icon: Icons.calendar_month_rounded,
            onTap: () async {
              final p = await _pickDate(context, _from, _api.today, 'From Date');
              if (p != null) {
                setState(() => _from = p);
                _load();
              }
            },
          ),
          SalesTapField(
            key: const Key('order-to'),
            label: 'To Date',
            value: quotationDate(_to),
            icon: Icons.calendar_month_rounded,
            onTap: () async {
              final p = await _pickDate(context, _to, _api.today, 'To Date');
              if (p != null) {
                setState(() => _to = p);
                _load();
              }
            },
          ),
        ]),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            chip('All', null, rows?.length ?? 0),
            for (final s in OrderStage.values) chip(s.label, s, counts[s]!),
          ]),
        ),
        const SizedBox(height: 12),
        if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
        if (_loading && _error == null)
          const Padding(padding: EdgeInsets.only(top: 40), child: Center(child: LogoLoader()))
        else if (shown != null && shown.isEmpty && _error == null)
          const QuotationEmpty(icon: Icons.receipt_long_rounded, title: 'No order found', text: 'Change the area, dates or status above.')
        else if (shown != null && _error == null) ...[
          _OrderTotals(rows: shown),
          for (final o in shown) _OrderCard(order: o, onTap: () => _details(o)),
        ],
      ],
    );
  }
}

class _OrderTotals extends StatelessWidget {
  const _OrderTotals({required this.rows});
  final List<RtmOrderRow> rows;

  @override
  Widget build(BuildContext context) {
    final value = rows.fold(0.0, (s, r) => s + r.total), delivered = rows.fold(0.0, (s, r) => s + r.deliveredValue);
    Widget item(String label, String v) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(label, style: const TextStyle(fontSize: 12, color: Colors.white70)),
          Text(v, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.white)),
        ]);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(gradient: quotationGradient, borderRadius: BorderRadius.circular(20)),
      child: Wrap(spacing: 22, runSpacing: 8, children: [
        item('Orders', '${rows.length}'),
        item('Order Value', taka(value)),
        item('Delivered', taka(delivered)),
      ]),
    );
  }
}

class _OrderCard extends StatelessWidget {
  const _OrderCard({required this.order, required this.onTap});
  final RtmOrderRow order;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final o = order;
    final color = _stageColors[o.stage]!;
    Widget line(IconData icon, String text) => Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(children: [
            Icon(icon, size: 15, color: AppColors.inkMuted),
            const SizedBox(width: 6),
            Expanded(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: AppColors.inkSoft))),
          ]),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        key: Key('order-${o.number}'),
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Text(o.number, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink))),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
                  child: Text(o.stage.label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color)),
                ),
              ]),
              line(Icons.storefront_rounded, o.outlet),
              line(Icons.local_shipping_outlined, o.distributor),
              if (o.area != null) line(Icons.place_outlined, o.area!),
              if (o.sr != null) line(Icons.badge_outlined, o.sr!),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: Text('${quotationDate(o.date)} · ${o.statusLabel}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted))),
                Text(taka(o.total), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink)),
              ]),
              const SizedBox(height: 2),
              Text('${o.items} item${o.items == 1 ? '' : 's'} · Qty ${quotationQty(o.orderedQty)} · Delivered ${quotationQty(o.deliveredQty)}${o.deliveredValue > 0 ? ' (${taka(o.deliveredValue)})' : ''}',
                  style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _OrderLines extends StatelessWidget {
  const _OrderLines({required this.order, required this.load});
  final RtmOrderRow order;
  final Future<List<RtmOrderLine>> Function() load;

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.6,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(order.number, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
              Text(order.outlet, style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
              const SizedBox(height: 10),
              Expanded(
                child: FutureBuilder<List<RtmOrderLine>>(
                  future: load(),
                  builder: (_, s) {
                    if (s.hasError) return Center(child: Text(s.error is OutletException ? (s.error as OutletException).message : 'Could not load the items.', style: const TextStyle(color: AppColors.danger)));
                    if (!s.hasData) return const Center(child: LogoLoader(size: 48, wait: false));
                    final lines = s.data!;
                    if (lines.isEmpty) return const Center(child: Text('No items.', style: TextStyle(color: AppColors.inkMuted)));
                    return ListView.separated(
                      itemCount: lines.length,
                      separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.line),
                      itemBuilder: (_, i) {
                        final l = lines[i];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(l.item, style: const TextStyle(fontSize: 14.5, color: AppColors.ink)),
                          subtitle: Text('Qty ${quotationQty(l.qty)} · Delivered ${quotationQty(l.deliveredQty)}${l.free ? ' · Free' : ' · Rate ${taka(l.rate)}'}'),
                          trailing: l.free ? null : Text(taka(l.amount), style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.ink)),
                        );
                      },
                    );
                  },
                ),
              ),
            ]),
          ),
        ),
      );
}

// ───────────────────────────── Outlet Report ─────────────────────────────

/// How an outlet stands on the day, as the Outlet Report's map colours it.
enum _Mark {
  ordered('Ordered', Color(0xFF2563EB)),
  completed('Completed', AppColors.success),
  pending('Pending', AppColors.orange),
  noOrder('No Order', AppColors.danger);

  const _Mark(this.label, this.color);
  final String label;
  final Color color;

  static _Mark of(SheetOutlet o) => o.completed ? completed : switch (o.status) { SheetStatus.ordered => ordered, SheetStatus.noOrder => noOrder, SheetStatus.pending => pending };
}

/// Quick Access › Outlet Report: the outlets of a Base Point › Route › Market on a day, on a map
/// coloured by Ordered, Completed, Pending and No Order, with the list under it.
class RtmOutletReportScreen extends StatefulWidget {
  const RtmOutletReportScreen({super.key, required this.auth, this.now, this.showTiles = true});
  final AuthService auth;
  final DateTime? now;

  /// Draws the map tiles (tests leave them out).
  final bool showTiles;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => RtmOutletReportScreen(auth: auth)));

  @override
  State<RtmOutletReportScreen> createState() => _RtmOutletReportScreenState();
}

class _RtmOutletReportScreenState extends State<RtmOutletReportScreen> {
  late final _api = RetailOrderApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name, now: widget.now);
  SalesAreas? _areas;
  String? _basePoint, _route, _market;
  late DateTime _date = _api.today;
  _Mark? _only;
  List<SheetOutlet>? _rows;
  var _loading = true;
  var _seq = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final areas = await _api.areasFor(RtmPage.analytics);
      if (!mounted) return;
      setState(() {
        _areas = areas;
        _basePoint = areas.basePoints.firstOrNull?.id;
      });
      await _load();
    } on OutletException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    }
  }

  Future<void> _load() async {
    if (_areas == null) return _start();
    final node = _market ?? _route ?? _basePoint;
    if (node == null) {
      setState(() {
        _rows = const [];
        _loading = false;
      });
      return;
    }
    final n = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await _api.sheet(node, date: _date, page: RtmPage.analytics);
      if (mounted && n == _seq) {
        setState(() {
          _rows = rows;
          _loading = false;
        });
      }
    } on OutletException catch (e) {
      if (mounted && n == _seq) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    }
  }

  String _hm(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final counts = {for (final m in _Mark.values) m: rows?.where((o) => _Mark.of(o) == m).length ?? 0};
    final shown = rows == null ? null : [for (final o in rows) if (_only == null || _Mark.of(o) == _only) o];
    return _Page(
      title: 'Outlet Report',
      onRefresh: _load,
      listKey: const Key('outlet-report'),
      children: [
        _AreaFields(
          areas: _areas,
          basePoint: _basePoint,
          route: _route,
          market: _market,
          baseRequired: true,
          onChanged: (b, r, m) {
            setState(() {
              _basePoint = b;
              _route = r;
              _market = m;
            });
            _load();
          },
        ),
        ..._pairs([
          SalesTapField(
            key: const Key('outlet-date'),
            label: 'Date',
            value: quotationDate(_date),
            icon: Icons.calendar_month_rounded,
            onTap: () async {
              final p = await _pickDate(context, _date, _api.today, 'Date');
              if (p != null) {
                setState(() => _date = p);
                _load();
              }
            },
          ),
        ]),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final m in _Mark.values)
            InkWell(
              key: Key('mark-${m.name}'),
              borderRadius: BorderRadius.circular(20),
              onTap: () => setState(() => _only = _only == m ? null : m),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: _only == m ? m.color.withValues(alpha: 0.15) : Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: _only == m ? m.color : Colors.white),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.location_on_rounded, size: 18, color: m.color),
                  const SizedBox(width: 4),
                  Text('${m.label} (${counts[m]})', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.ink)),
                ]),
              ),
            ),
        ]),
        const SizedBox(height: 12),
        _OutletMap(outlets: shown ?? const [], loading: _loading, showTiles: widget.showTiles, fitKey: '${_market ?? _route ?? _basePoint}|${quotationDate(_date)}|${_only?.name}|${rows?.length}'),
        const SizedBox(height: 14),
        if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
        if (!_loading && _error == null && shown != null) ...[
          if (shown.isEmpty)
            const QuotationEmpty(icon: Icons.storefront_rounded, title: 'No outlet found', text: 'Change the area or date above.')
          else ...[
            Text('${shown.length} outlet${shown.length == 1 ? '' : 's'}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
            const SizedBox(height: 8),
            for (final o in shown) _OutletLine(outlet: o, time: o.firstVisit == null ? null : _hm(o.firstVisit!)),
          ],
        ],
      ],
    );
  }
}

class _OutletMap extends StatelessWidget {
  const _OutletMap({required this.outlets, required this.loading, required this.showTiles, required this.fitKey});
  final List<SheetOutlet> outlets;
  final bool loading, showTiles;
  final String fitKey;

  @override
  Widget build(BuildContext context) {
    final placed = [for (final o in outlets) if (o.latitude != null && o.longitude != null && (o.latitude != 0 || o.longitude != 0)) o];
    final points = [for (final o in placed) LatLng(o.latitude!, o.longitude!)];
    // The map always shows: on the outlets when they have a location, else on Bangladesh.
    final bounds = points.isEmpty ? null : LatLngBounds.fromPoints(points);
    final single = bounds == null || points.length == 1 || (bounds.north - bounds.south).abs() < 1e-6 && (bounds.east - bounds.west).abs() < 1e-6;
    final Widget map = FlutterMap(
        key: ValueKey('$fitKey|${points.length}'),
        options: MapOptions(
          initialCenter: bounds == null ? const LatLng(23.685, 90.3563) : (single ? points.first : bounds.center),
          initialZoom: bounds == null ? 6.4 : 15,
          initialCameraFit: single ? null : CameraFit.bounds(bounds: bounds, padding: const EdgeInsets.all(36), maxZoom: 17),
          interactionOptions: const InteractionOptions(flags: InteractiveFlag.pinchZoom | InteractiveFlag.drag | InteractiveFlag.doubleTapZoom),
        ),
        children: [
          if (showTiles) TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.marinersgroup.bridge_one'),
          MarkerLayer(markers: [
            for (final o in placed)
              Marker(
                point: LatLng(o.latitude!, o.longitude!),
                width: 34,
                height: 34,
                alignment: Alignment.topCenter,
                child: Tooltip(message: o.name, child: Icon(Icons.location_on_rounded, size: 34, color: _Mark.of(o).color)),
              ),
          ]),
        ],
      );
    Widget banner(Widget child) => Positioned(
          left: 12,
          right: 12,
          bottom: 12,
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 8)]),
              child: child,
            ),
          ),
        );
    return ClipRRect(
      key: const Key('outlet-map'),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        height: 300,
        color: const Color(0xFFE8EEF5),
        child: Stack(children: [
          Positioned.fill(child: map),
          if (loading)
            banner(const Row(mainAxisSize: MainAxisSize.min, children: [LogoLoader(size: 28, wait: false), SizedBox(width: 8), Text('Loading outlets…', style: TextStyle(color: AppColors.inkSoft))]))
          else if (points.isEmpty)
            banner(Text(outlets.isEmpty ? 'No outlet in this area' : 'No outlet here has a location yet', key: const Key('map-note'), style: const TextStyle(fontSize: 13, color: AppColors.inkSoft))),
        ]),
      ),
    );
  }
}

class _OutletLine extends StatelessWidget {
  const _OutletLine({required this.outlet, this.time});
  final SheetOutlet outlet;
  final String? time;

  @override
  Widget build(BuildContext context) {
    final o = outlet;
    final m = _Mark.of(o);
    final detail = switch (o.status) {
      SheetStatus.ordered => '${o.orderNumber ?? 'Order'} · ${taka(o.total)} · ${o.orderItems} item${o.orderItems == 1 ? '' : 's'}',
      SheetStatus.noOrder => 'No Order${o.noOrderReason == null ? '' : ': ${o.noOrderReason}'}',
      SheetStatus.pending => 'No order yet',
    };
    return Container(
      key: Key('outlet-${o.code}'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.location_on_rounded, color: m.color, size: 26),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(o.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink))),
              const SizedBox(width: 6),
              Text(m.label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: m.color)),
            ]),
            const SizedBox(height: 2),
            Text('${o.code} · ${o.distributor}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
            if (o.area != null) Text(o.area!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
            const SizedBox(height: 4),
            Text(detail, style: const TextStyle(fontSize: 13, color: AppColors.ink)),
            if (time != null) Text('First visit $time', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
          ]),
        ),
      ]),
    );
  }
}
