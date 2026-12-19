import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../rtm/order_summary.dart' show shareFile;
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart';
import '../sales/report_screen.dart' show SalesCustomerSheet;
import '../sales/sales_pricing.dart' show salesDay;
import '../widgets/animated_logo.dart';
import 'inventory_report_api.dart';
import 'inventory_widgets.dart';
import 'transfer_request_api.dart' show SalesException, SalesScope;

const _icons = {
  InventoryReport.inventory: Icons.archive_rounded,
  InventoryReport.batch: Icons.qr_code_2_rounded,
  InventoryReport.aging: Icons.hourglass_bottom_rounded,
  InventoryReport.serial: Icons.pin_rounded,
  InventoryReport.issue: Icons.unarchive_rounded,
};

String _figure(Object? v, StockFormat format) => switch ((v, format)) {
      (null, StockFormat.text) => 'N/A',
      ('', _) || (null, _) => '-',
      (final num n, StockFormat.qty) => inventoryFigure(n.toDouble()),
      (final num n, StockFormat.money) => transferQty(n.toDouble()),
      (final String d, StockFormat.date) => orderDate(DateTime.parse(d)),
      _ => '$v',
    };

class _Page extends StatelessWidget {
  const _Page({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.dark,
          child: SoftBackground(child: SafeArea(bottom: false, child: Column(children: [QuotationHeader(title: title), Expanded(child: child)]))),
        ),
      );
}

/// Inventory › Inventory Report: the reports to choose from.
class InventoryReportListScreen extends StatelessWidget {
  const InventoryReportListScreen({super.key, required this.auth, this.now});
  final AuthService auth;
  final DateTime? now;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => InventoryReportListScreen(auth: auth)));

  @override
  Widget build(BuildContext context) => _Page(
        title: 'Inventory Report',
        child: ListView(
          padding: EdgeInsets.fromLTRB(12, 10, 12, 24 + MediaQuery.paddingOf(context).bottom),
          children: [
            for (final r in InventoryReport.values)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Material(
                  color: Colors.white.withValues(alpha: 0.88),
                  borderRadius: BorderRadius.circular(18),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => InventoryReportScreen(auth: auth, report: r, now: now))),
                    child: Padding(
                      padding: const EdgeInsets.all(13),
                      child: Row(children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFF34D399), Color(0xFF059669)], begin: Alignment.topLeft, end: Alignment.bottomRight), borderRadius: BorderRadius.circular(13)),
                          child: Icon(_icons[r], color: Colors.white, size: 23),
                        ),
                        const SizedBox(width: 14),
                        Expanded(child: Text(r.label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.ink))),
                        const Icon(Icons.chevron_right_rounded, color: AppColors.inkSoft),
                      ]),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
}

/// One report: its filters, View, the totals and a card per row. Tapping a row opens the
/// item's stock card; Share sends every row as CSV.
class InventoryReportScreen extends StatefulWidget {
  const InventoryReportScreen({super.key, required this.auth, required this.report, this.now});
  final AuthService auth;
  final InventoryReport report;
  final DateTime? now;

  @override
  State<InventoryReportScreen> createState() => _InventoryReportScreenState();
}

class _InventoryReportScreenState extends State<InventoryReportScreen> {
  late final _api = InventoryReportApi(widget.auth.db, userId: widget.auth.user!.id, now: widget.now);
  SalesScope? _scope;
  StockReportOptions? _o;
  String? _error;
  var _loading = false;

  late DateTime _from = _monthBefore(_api.today), _to = _api.today;
  String? _office, _warehouse, _type, _category, _sub, _minor, _supplier, _item, _account, _person;
  ({String id, String label})? _customer;
  var _netWeight = false, _expiry = false, _details = false;
  final _search = TextEditingController();

  StockReport? _result;

  /// What [_result] was made for; the filters may have changed since.
  StockReportQuery? _shown;

  InventoryReport get _report => widget.report;
  static DateTime _monthBefore(DateTime d) => DateTime(d.year, d.month, d.day - 31);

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
      final scope = await _api.scope();
      final o = await _api.options(scope, _report);
      if (!mounted) return;
      setState(() {
        _scope = scope;
        _o = o;
      });
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _view() async {
    FocusScope.of(context).unfocus();
    final aging = _report == InventoryReport.aging;
    final q = StockReportQuery(
      from: aging ? _monthBefore(_to) : _from,
      to: _to,
      officeId: _office,
      warehouseId: _warehouse,
      itemType: _type,
      category: _category,
      subCategory: _sub,
      minorCategory: _minor,
      supplier: _supplier,
      itemId: _item,
      accountId: _account,
      customerId: _customer?.id,
      salesPersonId: _person,
      netWeight: _netWeight,
      expiry: _expiry,
      details: _details,
    );
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await _api.run(_scope!, _report, q);
      if (!mounted) return;
      setState(() {
        _result = r;
        _shown = q;
        _loading = false;
      });
    } on SalesException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Future<void> _share(StockReport r) async {
    String cell(Object? v) {
      final s = '${v ?? ''}';
      return s.contains(RegExp('[,"\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
    }

    final csv = [
      r.columns.map((c) => cell(c.label)).join(','),
      for (final row in r.rows) r.columns.map((c) => cell(row[c.key])).join(','),
    ].join('\r\n');
    final name = _report.label.replaceAll(RegExp(r'[^A-Za-z]+'), '_').toLowerCase();
    // With a byte order mark Excel reads it as UTF-8.
    await shareFile(Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(csv)]), '${name}_${salesDay(_shown!.to)}.csv', 'text/csv');
  }

  void _openCard(Map<String, Object?> row) {
    final wh = _report == InventoryReport.batch ? row['warehouseId'] as String? : null;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => _StockCardScreen(api: _api, scope: _scope!, query: _shown!, itemId: row['itemId'] as String, name: '${row['name']}', unit: '${row['code']} · ${row['uom']}', warehouseId: wh == '' ? null : wh),
    ));
  }

  // ── Filters ──

  /// "All" of [options]; [floating] shows it as a value, else the field is named by its label only.
  Widget _pick(String label, String? value, List<({String id, String name})> options, ValueChanged<String?> set, {bool all = false, bool enabled = true, String Function(String id)? note}) => SalesTapField(
        label: label,
        value: options.where((o) => o.id == value).firstOrNull?.name ?? (all ? 'All' : null),
        icon: Icons.keyboard_arrow_down_rounded,
        greyed: !enabled,
        compact: true,
        onTap: !enabled
            ? null
            : () async {
                final p = await pickInventory<String?>(context, label, [
                  (value: null, title: 'All', subtitle: null, search: ''),
                  for (final o in options) (value: o.id, title: o.name, subtitle: note?.call(o.id), search: ''),
                ]);
                if (p != null && mounted) setState(() => set(p.value));
              },
      );

  static List<({String id, String name})> _named(List<String> names) => [for (final n in names) (id: n, name: n)];

  Widget _date(String label, DateTime value, ValueChanged<DateTime> set) => SalesTapField(
        label: label,
        value: _report == InventoryReport.inventory ? '${'${value.month}'.padLeft(2, '0')}-${'${value.day}'.padLeft(2, '0')}-${value.year}' : orderDate(value),
        icon: Icons.calendar_month_rounded,
        compact: true,
        onTap: () async {
          final p = await showDatePicker(context: context, initialDate: value, firstDate: DateTime(2020), lastDate: DateTime(_api.today.year + 1, 12, 31), helpText: label);
          if (p != null && mounted) setState(() => set(p));
        },
      );

  Widget _check(String label, bool value, ValueChanged<bool> set) => InkWell(
        onTap: () => setState(() => set(!value)),
        child: Row(children: [
          Checkbox(value: value, onChanged: (v) => setState(() => set(v ?? false))),
          Flexible(child: Text(label, style: const TextStyle(fontSize: 15.5, color: AppColors.inkSoft))),
        ]),
      );

  Widget _searchField(String hint, {IconData? icon}) => TextField(
        controller: _search,
        // Searches what is shown; no need to tap View again.
        onChanged: (_) => setState(() {}),
        decoration: salesFieldDecoration(hint).copyWith(floatingLabelBehavior: FloatingLabelBehavior.never, prefixIcon: icon == null ? null : Icon(icon)),
      );

  static Widget _two(Widget a, Widget b) => Row(children: [Expanded(child: a), const SizedBox(width: 12), Expanded(child: b)]);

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

  List<Widget> _filters(StockReportOptions o) {
    final office = _pick('Office', _office, o.offices, all: true, (v) {
      _office = v;
      if (v != null && !o.warehouses.any((w) => w.id == _warehouse && w.officeId == v)) _warehouse = null;
    });
    Widget warehouse() => _pick(
          'Warehouse (Location)',
          _warehouse,
          [for (final w in o.warehouses) if (_office == null || w.officeId == _office) (id: w.id, name: w.name)],
          (v) => _warehouse = v,
          all: true,
          note: (id) => o.warehouses.firstWhere((w) => w.id == id).officeName,
        );
    final type = _pick('Item Type', _type, _named(o.itemTypes), all: true, (v) {
      _type = v;
      _category = _sub = _minor = null;
    });
    Widget category(String label) => _pick(label, _category, _named(o.categories(_type)), (v) {
          _category = v;
          _sub = _minor = null;
        });
    Widget sub() => _pick('Sub Category', _sub, _named(o.subCategories(_category)), enabled: _category != null, (v) {
          _sub = v;
          _minor = null;
        });
    Widget supplier() => _pick('Supplier', _supplier, _named(o.suppliers), (v) => _supplier = v);
    Widget item({bool all = false}) => _pick(
          'Item',
          _item,
          [
            for (final i in o.items)
              if ((_type == null || i.itemType == _type) && (_category == null || i.category == _category) && (_sub == null || i.subCategory == _sub)) (id: i.id, name: i.name),
          ],
          (v) => _item = v,
          all: all,
          note: (id) => o.items.firstWhere((i) => i.id == id).code,
        );
    final from = _date('From Date', _from, (v) => _from = v), to = _date('To Date', _to, (v) => _to = v);
    Widget titled(String title, Widget field) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: AppColors.ink)),
          const SizedBox(height: 6),
          field,
        ]);
    final ready = _report != InventoryReport.serial || _item != null;
    final view = SalesPrimaryButton(label: 'View', icon: _report == InventoryReport.inventory ? null : Icons.search_rounded, busy: _loading, onPressed: ready ? _view : null);
    return switch (_report) {
      InventoryReport.inventory => [
          _two(office, warehouse()),
          _two(type, category('Item Category')),
          _two(sub(), _pick('Minor Category', _minor, _named(o.minorCategories(_category, _sub)), enabled: _sub != null, (v) => _minor = v)),
          _two(supplier(), from),
          _two(to, _check('Net Weight', _netWeight, (v) => _netWeight = v)),
          _searchField('Search item', icon: Icons.search_rounded),
          view,
        ],
      InventoryReport.batch => [
          _two(office, warehouse()),
          _two(type, category('Category')),
          _two(sub(), item()),
          supplier(),
          _two(from, to),
          _check('Expiry Date', _expiry, (v) => _expiry = v),
          titled('Batch', _searchField('Search batch')),
          view,
        ],
      InventoryReport.aging => [
          _two(_date('As on Date', _to, (v) => _to = v), office),
          SalesTapField(label: 'Customer', value: _customer?.label ?? 'All', icon: Icons.keyboard_arrow_down_rounded, compact: true, onTap: _pickCustomer),
          _two(_pick('Sales Force', _person, o.salesPersons, (v) => _person = v, all: true), type),
          view,
        ],
      InventoryReport.serial => [
          item(),
          // No item has serial numbers, so there are none to choose from.
          _pick('Serial', null, const [], (_) {}, enabled: false),
          view,
        ],
      InventoryReport.issue => [
          item(all: true),
          _pick('Chart Of Accounts', _account, o.accounts, (v) => _account = v, all: true),
          _two(from, to),
          titled('Search', _searchField('Search')),
          _check('Details', _details, (v) => _details = v),
          view,
        ],
    };
  }

  // ── Page ──

  @override
  Widget build(BuildContext context) {
    final o = _o, r = _result?.where(_search.text);
    final filters = o == null ? const <Widget>[] : [for (final f in _filters(o)) Padding(padding: const EdgeInsets.only(bottom: 12), child: f)];
    final listed = r != null && r.rows.isNotEmpty && _error == null && !_loading;
    return _Page(
      title: _report.title,
      child: o == null
          ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _start)))
          : CustomScrollView(slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 14, 12, 4),
                sliver: SliverToBoxAdapter(
                  child: _report == InventoryReport.inventory
                      ? Column(children: filters)
                      : InventorySurface(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            const Padding(padding: EdgeInsets.only(bottom: 14), child: Text('FILTERS', style: TextStyle(fontSize: 13, letterSpacing: 0.6, color: AppColors.inkSoft))),
                            ...filters,
                          ]),
                        ),
                ),
              ),
              if (!listed)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                    child: _error != null
                        ? QuotationProblem(text: _error!, onRetry: _view)
                        : _loading
                            ? const Padding(padding: EdgeInsets.only(top: 40), child: Center(child: LogoLoader()))
                            : _report == InventoryReport.inventory && r == null
                                ? const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No movement to show yet', text: 'Pick an office and a warehouse above, then tap View.')
                                : QuotationEmpty(icon: Icons.inbox_rounded, title: 'No Data Found', text: r?.note != null && _report == InventoryReport.serial ? r!.note! : 'Change the filters above and search again.'),
                  ),
                )
              else ...[
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  sliver: SliverToBoxAdapter(child: _totals(r)),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(12, 0, 12, 24 + MediaQuery.paddingOf(context).bottom),
                  sliver: SliverList.separated(itemCount: r.rows.length, separatorBuilder: (_, _) => const SizedBox(height: 12), itemBuilder: (_, i) => _rowCard(r, i)),
                ),
              ],
            ]),
    );
  }

  Widget _totals(StockReport r) {
    final q = _shown!;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (r.note != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(r.note!, style: const TextStyle(fontSize: 12.5, height: 1.35, color: AppColors.inkSoft))),
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(gradient: quotationGradient, borderRadius: BorderRadius.circular(20)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('Total · ${r.rows.length} row${r.rows.length == 1 ? '' : 's'} · ${orderDate(q.from)} – ${orderDate(q.to)}', style: const TextStyle(fontSize: 13, color: Colors.white70))),
            if (_scope!.may('export')) IconButton(tooltip: 'Share as CSV', visualDensity: VisualDensity.compact, onPressed: () => _share(r), icon: const Icon(Icons.ios_share_rounded, size: 21, color: Colors.white)),
          ]),
          const SizedBox(height: 4),
          Wrap(spacing: 20, runSpacing: 10, children: [
            for (final c in r.columns)
              if (c.total)
                Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(c.label, style: const TextStyle(fontSize: 12, color: Colors.white70)),
                  Text(_figure(r.total(c.key), c.format), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.white)),
                ]),
          ]),
        ]),
      ),
    ]);
  }

  Widget _rowCard(StockReport r, int i) {
    final row = r.rows[i];
    final texts = [for (final c in r.columns) if (c.format == StockFormat.text && !const ['code', 'name', 'uom'].contains(c.key) && row[c.key] != null && row[c.key] != '') c];
    return GestureDetector(
      onTap: () => _openCard(row),
      child: InventorySurface(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 28, child: Text('${i + 1}', style: const TextStyle(fontSize: 13.5, height: 1.5, color: AppColors.inkSoft))),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${row['name']}', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                Text('${row['code']} · ${row['uom']}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
              ]),
            ),
            const Icon(Icons.chevron_right_rounded, color: AppColors.inkMuted),
          ]),
          const SizedBox(height: 8),
          for (final c in texts) Padding(padding: const EdgeInsets.only(bottom: 6), child: InventoryInfo(c.label, '${row[c.key]}')),
          InventoryFigures([for (final c in r.columns) if (c.format != StockFormat.text) (c.label, _figure(row[c.key], c.format))]),
        ]),
      ),
    );
  }
}

/// "Item Transaction Details": each movement of an item in the period, with the running balance.
class _StockCardScreen extends StatefulWidget {
  const _StockCardScreen({required this.api, required this.scope, required this.query, required this.itemId, required this.name, required this.unit, this.warehouseId});
  final InventoryReportApi api;
  final SalesScope scope;
  final StockReportQuery query;
  final String itemId, name, unit;
  final String? warehouseId;

  @override
  State<_StockCardScreen> createState() => _StockCardScreenState();
}

class _StockCardScreenState extends State<_StockCardScreen> {
  List<StockCardRow>? _rows;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final rows = await widget.api.card(widget.scope, widget.itemId, widget.query, warehouseId: widget.warehouseId);
      if (mounted) setState(() => _rows = rows);
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    const title = 'Item Transaction Details';
    final rows = _rows;
    if (rows == null) return _Page(title: title, child: Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load))));
    return InventoryDetailsPage(title: title, children: [
      InventoryCard(title: widget.name, children: [
        InventoryInfo('Item', widget.unit),
        InventoryInfo('Period', '${orderDate(widget.query.from)} – ${orderDate(widget.query.to)}'),
        InventoryInfo('Closing Qty', inventoryFigure(rows.last.balance)),
      ]),
      for (final r in rows)
        InventorySurface(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(r.type, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink)),
            Text([orderDate(DateTime.parse(r.date)), if (r.warehouse.isNotEmpty) r.warehouse, if (r.reference.isNotEmpty) r.reference].join(' · '), style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
            const SizedBox(height: 8),
            InventoryFigures([('In Qty', inventoryFigure(r.inQty)), ('Out Qty', inventoryFigure(r.outQty)), ('Balance', inventoryFigure(r.balance))]),
          ]),
        ),
    ]);
  }
}
