import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/theme.dart';
import '../inventory/inventory_widgets.dart' show InventoryFigures, InventoryInfo, InventorySurface, inventoryFigure;
import '../widgets/animated_logo.dart';
import 'customer_ledger_screen.dart';
import 'customer_sales_api.dart';
import 'order_screen.dart' show orderDate;
import 'quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField;
import 'quotation_screen.dart';
import 'report_api.dart';
import 'report_export.dart';
import 'report_screen.dart' show SalesCustomerSheet, SalesPickSheet;
import '../widgets/page_style.dart';

/// An amount without the currency sign: "1,234.50".
String plainAmount(double v) => taka(v).replaceFirst('৳ ', '');

String _show(Object? v, ColumnKind kind) {
  if (v == null || v == '') return '—';
  if (v is! num) return kind == ColumnKind.date ? orderDate(DateTime.parse('$v')) : '$v';
  return switch (kind) {
    ColumnKind.amount => plainAmount(v.toDouble()),
    ColumnKind.qty => inventoryFigure(v.toDouble()),
    ColumnKind.percent => '${v.toStringAsFixed(2)}%',
    _ => v == v.roundToDouble() ? '${v.toInt()}' : '$v',
  };
}

bool _numeric(ColumnKind k) => k != ColumnKind.text && k != ColumnKind.date;

/// Sales › Sales Analytics: pick a report type, its office, dates and sales area, and View
/// (the Sales Analytics tab of the ERP's Sales Report & Analytics).
class SalesAnalyticsScreen extends StatefulWidget {
  const SalesAnalyticsScreen({super.key, required this.auth, this.now});
  final AuthService auth;
  final DateTime? now;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SalesAnalyticsScreen(auth: auth)));

  @override
  State<SalesAnalyticsScreen> createState() => _SalesAnalyticsScreenState();
}

class _SalesAnalyticsScreenState extends State<SalesAnalyticsScreen> {
  late final _api = SalesReportApi(widget.auth.db, userId: widget.auth.user!.id, now: widget.now);
  late final _sales = CustomerSalesApi(widget.auth.db, userId: widget.auth.user!.id);
  SalesScope? _scope;
  AnalyticsOptions? _o;
  SalesAreaTree? _tree;
  List<NamedOption>? _items;

  ReportDef? _def;
  String? _office, _national, _division, _base, _basePoint, _item;
  late DateTime _from = DateTime(_api.today.year, _api.today.month), _to = _api.today;

  // Customer Sales (Details): the chosen place per Sales Setup layer, and its own choices.
  final _areas = <String, String>{};
  ({String id, String label})? _customer;
  var _groupWise = false, _amountOnly = false, _netWeight = false, _salesForce = false;

  var _open = true, _loading = false;
  String? _error;
  _Shown? _shown;

  var _term = '';
  ReportColumn? _sort;
  var _down = false;

  bool get _customerSales => _def?.key == customerSalesKey;
  bool get _byItem => _def?.filters.contains(ReportFilter.item) ?? false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    setState(() => _error = null);
    try {
      final scope = await _api.scope();
      final options = _api.analyticsOptions(scope), tree = _sales.tree(scope);
      await Future.wait([options, tree]);
      final o = await options, t = await tree;
      if (!mounted) return;
      setState(() {
        _scope = scope;
        _o = o;
        _tree = t;
      });
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _view() async {
    FocusScope.of(context).unfocus();
    final def = _def, scope = _scope!;
    if (def == null) return _say('Select a report type.');
    if (_to.isBefore(_from)) return _say('From Date must be on or before To Date.');
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final office = scope.offices.where((o) => o.id == _office).firstOrNull;
      _Shown shown;
      if (_customerSales) {
        final query = CustomerSalesQuery(
          from: _from,
          to: _to,
          officeId: _office,
          areaId: _tree!.layers.map((l) => _areas[l.id]).nonNulls.lastOrNull,
          customerGroupId: _division,
          customerId: _customer?.id,
          groupWise: _groupWise,
          netWeight: _netWeight,
        );
        final lines = customerSalesLines(await _sales.report(scope, _tree!, query));
        shown = _Shown(def: def, office: office?.name ?? 'All', officeId: _office, from: _from, to: _to, lines: lines, amountOnly: _amountOnly, netWeight: _netWeight, salesForce: _salesForce);
      } else {
        final r = await _api.run(
          scope,
          def,
          ReportQuery(officeId: _office, from: _from, to: _to, zoneId: _national, customerGroupId: _division, territoryId: _base, routeId: _basePoint, itemId: _byItem ? _item : null),
        );
        shown = _Shown(def: def, office: office?.name ?? 'All', officeId: _office, from: _from, to: _to, result: r);
      }
      if (mounted) {
        setState(() {
          _shown = shown;
          _open = false;
          _term = '';
          _sort = null;
          _down = false;
        });
      }
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
    if (mounted) setState(() => _loading = false);
  }

  // ── Filters ──

  Future<String?> _sheet(String title, List<NamedOption> options, {String? all}) => showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        builder: (_) => SalesPickSheet(title: title, options: [if (all != null) (id: '', name: all), ...options]),
      );

  Widget _pick(String label, String? value, List<NamedOption> options, ValueChanged<String?> set) => SalesTapField(
        label: label,
        value: options.where((o) => o.id == value).firstOrNull?.name ?? 'All',
        icon: Icons.keyboard_arrow_down_rounded,
        compact: true,
        onTap: () async {
          FocusScope.of(context).unfocus();
          final id = await _sheet(label, options, all: 'All');
          if (id != null && mounted) setState(() => set(id.isEmpty ? null : id));
        },
      );

  Widget _date(String label, DateTime value, ValueChanged<DateTime> set) => SalesTapField(
        label: label,
        required: true,
        value: orderDate(value),
        icon: Icons.calendar_month_rounded,
        compact: true,
        onTap: () async {
          final p = await showDatePicker(context: context, initialDate: value, firstDate: DateTime(2015), lastDate: DateTime(_api.today.year + 2, 12, 31), helpText: label);
          if (p != null && mounted) setState(() => set(p));
        },
      );

  Widget _check(String label, bool value, ValueChanged<bool> set) => InkWell(
        onTap: () => setState(() => set(!value)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Checkbox(value: value, onChanged: (v) => setState(() => set(v ?? false))),
          Flexible(child: Text(label, style: const TextStyle(fontSize: 15, color: AppColors.inkSoft))),
        ]),
      );

  static Widget _two(Widget a, Widget b) => Row(children: [Expanded(child: a), const SizedBox(width: 12), Expanded(child: b)]);

  Future<void> _pickReport() async {
    final key = await _sheet('Report Type', [for (final r in analyticsReports) (id: r.key, name: r.label)]);
    if (key == null || !mounted || key == _def?.key) return;
    setState(() {
      _def = analyticsReports.firstWhere((r) => r.key == key);
      _shown = null;
      _error = null;
    });
    if (_byItem && _items == null) {
      try {
        final items = await _api.analyticsItems(_scope!);
        if (mounted) setState(() => _items = items);
      } on SalesException catch (e) {
        if (mounted) _say(e.message);
      }
    }
  }

  Future<void> _pickCustomer() async {
    final p = await showModalBottomSheet<({String id, String label})?>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => SalesCustomerSheet(load: (s) => _api.customers(_scope!, s), required: false),
    );
    if (p != null && mounted) setState(() => _customer = p.id.isEmpty ? null : p);
  }

  /// One list per Sales Setup layer, each with the places under the one chosen above it.
  List<Widget> _layers() {
    final layers = _tree!.layers;
    return [
      for (final (i, l) in layers.indexed)
        _pick(
          l.name,
          _areas[l.id],
          [for (final n in _tree!.under(l.id, layers.take(i).map((a) => _areas[a.id]).nonNulls.lastOrNull)) (id: n.id, name: n.name)],
          (id) {
            for (final below in layers.skip(i)) {
              _areas.remove(below.id);
            }
            if (id != null) _areas[l.id] = id;
          },
        ),
    ];
  }

  List<Widget> _filters() {
    final o = _o!, scope = _scope!;
    final fields = [
      if (_customerSales) ...[
        ..._layers(),
        _pick('Customer Group', _division, o.divisions, (v) => _division = v),
        SalesTapField(label: 'Customer Name', value: _customer?.label ?? 'All', icon: Icons.keyboard_arrow_down_rounded, compact: true, onTap: _pickCustomer),
      ] else ...[
        _pick('National', _national, o.nationals, (v) => _national = v),
        _pick('Division', _division, o.divisions, (v) => _division = v),
        _pick('Base', _base, o.bases, (v) => _base = v),
        _pick('Base Point', _basePoint, o.basePoints, (v) => _basePoint = v),
      ],
    ];
    return [
      SalesTapField(key: const Key('analytics-report'), label: 'Report Type', required: true, value: _def?.label, icon: Icons.keyboard_arrow_down_rounded, onTap: _pickReport),
      _two(
        // A sales record's unit is its office's, so the field is locked, as in the ERP.
        SalesTapField(label: 'Business Unit', value: scope.unit.name, icon: Icons.lock_outline_rounded, greyed: true, compact: true, onTap: null),
        _pick('Office', _office, scope.offices, (v) => _office = v),
      ),
      _two(_date('From Date', _from, (v) => _from = v), _date('To Date', _to, (v) => _to = v)),
      if (_customerSales) _check('Customer Group Wise', _groupWise, (v) => _groupWise = v),
      for (var i = 0; i < fields.length; i += 2) _two(fields[i], i + 1 < fields.length ? fields[i + 1] : const SizedBox.shrink()),
      if (_byItem) _items == null ? const Center(child: LogoLoader(size: 40, wait: false)) : _pick('Select Item', _item, _items!, (v) => _item = v),
      if (_customerSales)
        Wrap(spacing: 10, children: [
          _check('Amount Only', _amountOnly, (v) => _amountOnly = v),
          _check('Net Weight', _netWeight, (v) => _netWeight = v),
          _check('Sales Force', _salesForce, (v) => _salesForce = v),
        ]),
      SalesPrimaryButton(label: 'View', icon: Icons.refresh_rounded, busy: _loading, onPressed: _loading ? null : _view),
    ];
  }

  Widget _filterCard() => InventorySurface(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InkWell(
            key: const Key('analytics-filters'),
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Expanded(
                  child: Text(
                    _open ? 'FILTERS' : (_def?.label ?? 'FILTERS'),
                    style: _open ? const TextStyle(fontSize: 13, letterSpacing: 0.6, color: AppColors.inkSoft) : const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink),
                  ),
                ),
                Text(_open ? 'Hide' : 'Change', style: const TextStyle(fontSize: 13.5, color: AppColors.accentStrong)),
                Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: AppColors.accentStrong),
              ]),
            ),
          ),
          if (_open) ...[const SizedBox(height: 10), for (final f in _filters()) Padding(padding: const EdgeInsets.only(bottom: 12), child: f)],
        ]),
      );

  // ── Report ──

  ExportTable? _export() {
    final s = _shown;
    if (s == null || s.empty) return null;
    final title = '${s.def.label} - Office: ${s.office} - From Date: ${orderDate(s.from)} To Date: ${orderDate(s.to)}';
    final file = '${s.def.key.replaceAll('-', '_')}_${s.from.year}${'${s.from.month}'.padLeft(2, '0')}${'${s.from.day}'.padLeft(2, '0')}';
    final r = s.result;
    if (r != null) {
      final rows = _rows(r);
      return ExportTable(
        title: title,
        file: file,
        headers: ['SL', for (final c in r.columns) c.label],
        rows: [
          for (final (i, row) in rows.indexed) [i + 1, for (final c in r.columns) row[c.key]],
        ],
      );
    }
    final columns = s.columns;
    return ExportTable(
      title: title,
      file: file,
      headers: ['SL', 'Customer Code', 'Customer Name', 'Customer Group', if (s.salesForce) 'Sales Force', for (final c in columns) c.label],
      rows: [
        for (final l in s.lines!)
          switch (l) {
            CustomerSalesHeading(:final path) => [path.join(' > ')],
            CustomerSalesTotal(:final label, :final figures) => ['', '', label, '', if (s.salesForce) '', for (final c in columns) figures[c.key] ?? 0],
            CustomerSalesEntry(:final no, :final row) => [no, row.code, row.name, row.customerGroup ?? '', if (s.salesForce) row.salesForce ?? '', for (final c in columns) row.figures[c.key] ?? 0],
          },
      ],
    );
  }

  /// The report's rows that match the search, in the chosen order.
  List<ReportRow> _rows(ReportResult r) {
    final t = _term.toLowerCase();
    final texts = [for (final c in r.columns) if (!_numeric(c.kind)) c.key];
    final rows = [for (final row in r.rows) if (t.isEmpty || texts.any((k) => '${row[k] ?? ''}'.toLowerCase().contains(t))) row];
    final sort = _sort;
    if (sort != null) {
      rows.sort((a, b) {
        final x = a[sort.key], y = b[sort.key];
        final order = _numeric(sort.kind) ? ((x as num?) ?? double.negativeInfinity).compareTo((y as num?) ?? double.negativeInfinity) : '${x ?? ''}'.toLowerCase().compareTo('${y ?? ''}'.toLowerCase());
        return _down ? -order : order;
      });
    }
    return rows;
  }

  Widget _head(_Shown s, {required int count, required String noun, required List<(String, String)> totals}) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(gradient: quotationGradient, borderRadius: BorderRadius.circular(20)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Office: ${s.office}', style: const TextStyle(fontSize: 13, color: Colors.white70)),
          Text('${orderDate(s.from)} – ${orderDate(s.to)} · $count $noun${count == 1 ? '' : 's'}', style: const TextStyle(fontSize: 13, color: Colors.white70)),
          if (s.result?.note != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(s.result!.note!, style: const TextStyle(fontSize: 12.5, color: Colors.white))),
          if (totals.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 20, runSpacing: 10, children: [
              for (final (label, value) in totals)
                Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(label, style: const TextStyle(fontSize: 12, color: Colors.white70)),
                  Text(value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.white)),
                ]),
            ]),
          ],
        ]),
      );

  Widget _tools(ReportResult r) => Row(children: [
        Expanded(
          child: TextField(
            key: const Key('analytics-search'),
            onChanged: (v) => setState(() => _term = v.trim()),
            decoration: InputDecoration(
              hintText: 'Search this report',
              prefixIcon: const Icon(Icons.search_rounded),
              isDense: true,
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
            ),
          ),
        ),
        PopupMenuButton<ReportColumn>(
          tooltip: 'Sort',
          icon: Icon(_sort == null ? Icons.sort_rounded : (_down ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded), color: AppColors.ink),
          // The same column again turns the order around.
          onSelected: (c) => setState(() {
            _down = _sort == c ? !_down : _numeric(c.kind);
            _sort = c;
          }),
          itemBuilder: (_) => [for (final c in r.columns) CheckedPopupMenuItem(value: c, checked: c == _sort, child: Text(c.label))],
        ),
      ]);

  Widget _rowCard(ReportResult r, ReportRow row, int no) {
    final title = r.columns.where((c) => c.key == 'name').firstOrNull ?? r.columns.first;
    final about = [for (final c in r.columns) if (c != title && !_numeric(c.kind) && '${row[c.key] ?? ''}'.isNotEmpty) c];
    final itemId = row['itemId'] as String?;
    return InventorySurface(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 32, child: Text('$no', style: const TextStyle(fontSize: 13.5, height: 1.5, color: AppColors.inkSoft))),
          Expanded(child: Text(_show(row[title.key], title.kind), style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink))),
          if (itemId != null)
            IconButton(tooltip: 'Item details', visualDensity: VisualDensity.compact, icon: const Icon(Icons.info_outline_rounded, color: AppColors.accentStrong), onPressed: () => _ItemDetailsSheet.show(context, _api.itemDetails(_scope!, itemId))),
        ]),
        const SizedBox(height: 8),
        for (final c in about) Padding(padding: const EdgeInsets.only(bottom: 6), child: InventoryInfo(c.label, _show(row[c.key], c.kind))),
        InventoryFigures([for (final c in r.columns) if (_numeric(c.kind)) (c.label, _show(row[c.key], c.kind))]),
      ]),
    );
  }

  List<Widget> _report(_Shown s) {
    final r = s.result!;
    final rows = _rows(r);
    double sum(String key) => (rows.fold(0.0, (t, row) => t + ((row[key] as num?)?.toDouble() ?? 0)) * 1000).round() / 1000;
    return [
      SliverToBoxAdapter(child: _head(s, count: rows.length, noun: 'row', totals: [for (final c in r.columns) if (c.total) (c.label, _show(sum(c.key), c.kind))])),
      SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: _tools(r))),
      if (rows.isEmpty)
        const SliverToBoxAdapter(child: QuotationEmpty(icon: Icons.search_off_rounded, title: 'Nothing matches', text: 'Change the search above.'))
      else
        SliverList.separated(itemCount: rows.length, separatorBuilder: (_, _) => const SizedBox(height: 12), itemBuilder: (_, i) => _rowCard(r, rows[i], i + 1)),
    ];
  }

  List<(String, String)> _figures(_Shown s, CustomerSalesFigures f) => [for (final c in s.columns) (c.label, c.qty ? inventoryFigure(f[c.key] ?? 0) : plainAmount(f[c.key] ?? 0))];

  Widget _line(_Shown s, CustomerSalesLine line) => switch (line) {
        CustomerSalesHeading(:final path) => Padding(
            padding: const EdgeInsets.fromLTRB(6, 10, 6, 0),
            child: Text(path.join(' › '), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.accentStrong)),
          ),
        CustomerSalesTotal(:final label, :final figures) => Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: const Color(0xFFDCE6FF), borderRadius: BorderRadius.circular(18)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(label, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
              const SizedBox(height: 8),
              InventoryFigures(_figures(s, figures)),
            ]),
          ),
        CustomerSalesEntry(:final no, :final row) => InventorySurface(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              InkWell(
                onTap: () => CustomerLedgerScreen.open(context, auth: widget.auth, scope: _scope!, customerId: row.customerId, name: row.name, officeId: s.officeId, from: s.from, to: s.to),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 32, child: Text('$no', style: const TextStyle(fontSize: 13.5, height: 1.5, color: AppColors.inkSoft))),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(row.name, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                      Text([row.code, ?row.customerGroup].join(' · '), style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
                      if (s.salesForce && row.salesForce != null) Text('Sales Force: ${row.salesForce}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
                    ]),
                  ),
                  const Icon(Icons.menu_book_rounded, size: 20, color: AppColors.accentStrong),
                ]),
              ),
              const SizedBox(height: 8),
              InventoryFigures(_figures(s, row.figures)),
            ]),
          ),
      };

  List<Widget> _customerReport(_Shown s) {
    // The grand total stands at the top, with the report's head.
    final lines = s.lines!.where((l) => l is! CustomerSalesTotal || !l.grand).toList();
    final grand = s.lines!.last as CustomerSalesTotal;
    return [
      SliverToBoxAdapter(child: _head(s, count: lines.whereType<CustomerSalesEntry>().length, noun: 'customer', totals: _figures(s, grand.figures))),
      SliverList.separated(itemCount: lines.length, separatorBuilder: (_, _) => const SizedBox(height: 10), itemBuilder: (_, i) => _line(s, lines[i])),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final s = _shown;
    final ready = _scope != null && _o != null && _tree != null;
    final Widget? message = _error != null
        ? QuotationProblem(text: _error!, onRetry: _view)
        : _loading
        ? const Padding(padding: EdgeInsets.only(top: 40), child: Center(child: LogoLoader()))
        : s == null
        ? const QuotationEmpty(icon: Icons.insights_rounded, title: 'Sales Analytics', text: 'Choose a report type and press View.')
        : s.empty
        ? QuotationEmpty(icon: Icons.inbox_rounded, title: 'No Data Found', text: s.lines == null ? 'No data for these filters.' : 'No customer has a balance or sales for these filters.')
        : null;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: PageCanvas(
          child: SafeArea(
            top: false,
            bottom: false,
            child: Column(children: [
              PageHeader(title: 'Sales Analytics', trailing: message == null && s != null ? ExportMenu(table: _export) : null),
              Expanded(
                child: !ready
                    ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _start)))
                    : CustomScrollView(slivers: [
                        SliverPadding(padding: const EdgeInsets.fromLTRB(12, 14, 12, 12), sliver: SliverToBoxAdapter(child: _filterCard())),
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(12, 0, 12, 24 + MediaQuery.paddingOf(context).bottom),
                          sliver: message != null ? SliverToBoxAdapter(child: message) : SliverMainAxisGroup(slivers: s!.lines == null ? _report(s) : _customerReport(s)),
                        ),
                      ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// What was last viewed; the filters may have changed since.
class _Shown {
  const _Shown({required this.def, required this.office, required this.officeId, required this.from, required this.to, this.result, this.lines, this.amountOnly = false, this.netWeight = false, this.salesForce = false});
  final ReportDef def;
  final String office;
  final String? officeId;
  final DateTime from, to;
  final ReportResult? result;

  /// Customer Sales (Details) instead of [result].
  final List<CustomerSalesLine>? lines;
  final bool amountOnly, netWeight, salesForce;

  bool get empty => result?.rows.isEmpty ?? lines!.isEmpty;

  List<({String key, String label, bool qty})> get columns => [
        for (final c in customerSalesColumns)
          if (c.key == 'netWeight' ? netWeight : !(amountOnly && c.qty)) c,
      ];
}

/// Item Details, opened from an item of a report.
class _ItemDetailsSheet extends StatelessWidget {
  const _ItemDetailsSheet(this.lines);
  final Future<ItemDetailLines> lines;

  static Future<void> show(BuildContext context, Future<ItemDetailLines> lines) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        builder: (_) => _ItemDetailsSheet(lines),
      );

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.75,
          child: FutureBuilder(
            future: lines,
            builder: (_, s) => Column(children: [
              const Padding(padding: EdgeInsets.all(14), child: Text('Item Details', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
              Expanded(
                child: s.hasError
                    ? Padding(padding: const EdgeInsets.all(16), child: Text('${s.error}', style: const TextStyle(color: AppColors.danger)))
                    : !s.hasData
                    ? const Center(child: LogoLoader(size: 48, wait: false))
                    : ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [for (final (label, value) in s.data!) Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: InventoryInfo(label, value))]),
              ),
            ]),
          ),
        ),
      );
}
