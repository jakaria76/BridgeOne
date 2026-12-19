import '../core/database.dart';
import '../sales/report_api.dart' show SalesReportApi;
import '../sales/sales_access.dart';
import '../sales/sales_pricing.dart' show round3, salesDay;
import 'inventory_dashboard_api.dart' show stockSourceLabels;
import 'inventory_stock.dart';
import 'transfer_request_api.dart';

/// The reports of Inventory › Inventory Report; each is a "View By" of the ERP's page.
enum InventoryReport {
  inventory('Inventory Report', 'Inventory Report'),
  batch('Batch Wise Stock Report', 'Batch Wise Stock Report'),
  aging('Stock In/Out and Aging Report', 'Stock In/Out and Aging report'),
  serial('Serial Report', 'Serial Report'),
  issue('Item Issue Report', 'Item Issue Report');

  const InventoryReport(this.label, this.title);
  final String label, title;
}

/// The ERP's item types, offered even when no item has them yet.
const _itemTypes = ['Raw Material', 'Packaging Material', 'Semi-Finished Goods', 'Finished Goods', 'Trading Goods', 'Consumables', 'Spare Parts', 'Asset'];

enum StockFormat { text, qty, money, date, count }

typedef StockColumn = ({String key, String label, StockFormat format, bool total});
StockColumn _text(String key, String label) => (key: key, label: label, format: StockFormat.text, total: false);
StockColumn _qty(String key, String label) => (key: key, label: label, format: StockFormat.qty, total: true);
StockColumn _money(String key, String label, {bool total = true}) => (key: key, label: label, format: StockFormat.money, total: total);
StockColumn _date(String key, String label) => (key: key, label: label, format: StockFormat.date, total: false);
StockColumn _count(String key, String label, {bool total = false}) => (key: key, label: label, format: StockFormat.count, total: total);

/// Rows hold a value per column key, and 'itemId' / 'warehouseId' for the stock card.
/// Dates are "2026-12-19".
class StockReport {
  const StockReport({required this.columns, required this.rows, this.note});
  final List<StockColumn> columns;
  final List<Map<String, Object?>> rows;
  final String? note;

  StockReport where(String term) {
    final t = term.trim().toLowerCase();
    return t.isEmpty ? this : StockReport(columns: columns, note: note, rows: [for (final r in rows) if (columns.any((c) => '${r[c.key] ?? ''}'.toLowerCase().contains(t))) r]);
  }

  double total(String key) => round3(rows.fold(0.0, (t, r) => t + ((r[key] as num?)?.toDouble() ?? 0)));
}

/// Null = all.
class StockReportQuery {
  const StockReportQuery({
    required this.from,
    required this.to,
    this.officeId,
    this.warehouseId,
    this.itemType,
    this.category,
    this.subCategory,
    this.minorCategory,
    this.supplier,
    this.itemId,
    this.accountId,
    this.customerId,
    this.salesPersonId,
    this.netWeight = false,
    this.expiry = false,
    this.details = false,
  });
  final DateTime from, to;

  /// [supplier] is a name: who delivered the item last.
  final String? officeId, warehouseId, itemType, category, subCategory, minorCategory, supplier, itemId, accountId, customerId, salesPersonId;
  final bool netWeight, expiry, details;
}

class StockReportOptions {
  StockReportOptions({required TransferRequestOptions base, this.accounts = const [], this.salesPersons = const []})
      : warehouses = base.warehouses,
        items = base.items,
        suppliers = [for (final s in base.suppliers) s.name];
  final List<TransferWarehouse> warehouses;
  final List<TransferItem> items;
  final List<String> suppliers;

  /// The expense accounts a store issue may be charged to, and the sales force.
  final List<({String id, String name})> accounts, salesPersons;

  late final List<({String id, String name})> offices = [
    for (final e in {for (final w in warehouses) w.officeId: w.officeName}.entries) (id: e.key, name: e.value),
  ];
  late final List<String> itemTypes = _sorted([..._itemTypes, for (final i in items) i.itemType]);

  List<String> categories(String? type) => _sorted([for (final i in items) if (type == null || i.itemType == type) i.category]);
  List<String> subCategories(String? category) => _sorted([for (final i in items) if (i.category == category) i.subCategory]);
  List<String> minorCategories(String? category, String? sub) => _sorted([for (final i in items) if (i.category == category && i.subCategory == sub) i.minorCategory]);

  static List<String> _sorted(Iterable<String?> names) => {for (final n in names) if ((n ?? '').isNotEmpty) n!}.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
}

/// One movement of an item's stock card, with the balance after it.
typedef StockCardRow = ({String date, String type, String reference, String warehouse, double inQty, double outQty, double balance});

double _num(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
double _r2(double v) => (v * 100).roundToDouble() / 100;
String? _later(String? a, String? b) => a == null ? b : (b == null || a.compareTo(b) >= 0 ? a : b);

/// Days from [date] to [to].
int _age(String date, DateTime to) {
  final d = DateTime.utc(to.year, to.month, to.day).difference(DateTime.parse('${date}T00:00:00Z')).inDays;
  return d < 0 ? 0 : d;
}

/// The stock of one item in one warehouse over a period.
class _Stock {
  _Stock(this.warehouseId, this.officeId, this.warehouse, this.item, {this.inTransit = 0});

  /// Empty for an item that has never been in a warehouse.
  final String warehouseId, officeId, warehouse;
  final Map<String, dynamic> item;
  final double inTransit;
  var opening = 0.0, inQty = 0.0, outQty = 0.0;
  String? lastIn, lastOut, lastOutAt;
  final received = <(String, double)>[];
  double get closing => opening + inQty - outQty;
}

/// Inventory › Inventory Report, ported from the ERP's overview.service.ts (inventoryReport,
/// stockLedger, itemStockDetails) and its report page: figures of the whole business unit from
/// the stock ledger. Read only.
class InventoryReportApi {
  InventoryReportApi(this.db, {required this.userId, Query? query, DateTime? now})
      : _requests = TransferRequestApi(db, userId: userId, query: query, now: now),
        _access = SalesAccess(db, userId: userId, query: query);
  final Database db;
  final String userId;
  final TransferRequestApi _requests;
  final SalesAccess _access;

  DateTime get today => _requests.today;

  Future<SalesScope> scope() => _access.scope(page: '/inventory/inventory-reports', title: 'Inventory Reports', module: 'inventory', moduleName: 'Inventory');

  Future<StockReportOptions> options(SalesScope scope, InventoryReport report) => SalesAccess.guard(() async {
        Future<List<({String id, String name})>> names(bool wanted, String sql) async => [
              if (wanted)
                for (final r in await _access.q(sql, {'unit': scope.unit.id})) (id: r['id'] as String, name: r['name'] as String),
            ];
        final [base as TransferRequestOptions, accounts as List<({String id, String name})>, people as List<({String id, String name})>] = await Future.wait<Object>([
          _requests.options(scope),
          names(report == InventoryReport.issue, '''SELECT id::text AS id, code || ' - ' || name AS name FROM accounts WHERE "accountType"::text = 'EXPENSE' AND NOT "isGroup" AND status::text = 'ACTIVE' ORDER BY code'''),
          names(report == InventoryReport.aging, 'SELECT id::text AS id, name FROM sales_persons WHERE "businessUnitId" = @unit::uuid AND "isActive" ORDER BY name'),
        ]);
        return StockReportOptions(base: base, accounts: accounts, salesPersons: people);
      });

  Future<List<({String id, String label})>> customers(SalesScope scope, String search) => SalesReportApi(db, userId: userId).customers(scope, search);

  Future<StockReport> run(SalesScope scope, InventoryReport report, StockReportQuery q) => SalesAccess.guard(() async {
        if (q.to.isBefore(q.from)) throw SalesException('From Date must be on or before To Date.');
        return switch (report) {
          InventoryReport.inventory => _inventory(await _stock(scope, q), q),
          InventoryReport.batch => await _batch(scope, await _stock(scope, q), q),
          InventoryReport.aging => _aging(await _stock(scope, q), q, await _soldTo(scope, q)),
          InventoryReport.serial => StockReport(
              columns: [_text('code', 'Code'), _text('name', 'Item'), _text('serial', 'Serial No'), _text('uom', 'UoM'), _qty('closing', 'Closing Qty')],
              rows: const [],
              note: 'Items are not tracked by serial number in the ERP (only by batch), so there is nothing to list.',
            ),
          InventoryReport.issue => await _issued(scope, q),
        };
      });

  /// Opening, in, out and closing per warehouse and item. Movements come added up per day:
  /// ages are counted in days, so nothing is lost.
  Future<List<_Stock>> _stock(SalesScope scope, StockReportQuery q) async {
    final p = {'unit': scope.unit.id, 'to': salesDay(q.to), 'wh': ?q.warehouseId};
    String only(String column) => q.warehouseId == null ? '' : 'AND $column = @wh::uuid';
    final [moves, items, categories, suppliers, pipeline, warehouses] = await Future.wait([
      _access.q(
        '''
        SELECT "warehouseId"::text AS wh, "itemId"::text AS item, "postingDate"::text AS day, coalesce(sum(qty) FILTER (WHERE qty > 0), 0)::float8 AS "in",
               coalesce(-sum(qty) FILTER (WHERE qty < 0), 0)::float8 AS "out", (max("createdAt") FILTER (WHERE qty < 0))::text AS out_at
          FROM stock_entries WHERE "businessUnitId" = @unit::uuid AND "postingDate" <= @to::date ${only('"warehouseId"')} GROUP BY 1, 2, 3 ORDER BY 3''',
        p,
      ),
      _access.q(
        '''
        SELECT id::text AS id, code, name, uom, "altUom" AS alt, "itemType" AS type, "categoryId"::text AS category, tracking, "isActive" AS active, "allowedWarehouseIds" AS allowed,
               coalesce("netWeight", 0)::float8 AS weight, coalesce("purchasePrice", "salesRate", 0)::float8 AS rate FROM items WHERE "businessUnitId" = @unit::uuid''',
        p,
      ),
      _access.q('SELECT id::text AS id, "parentId"::text AS parent, name FROM item_categories WHERE "businessUnitId" = @unit::uuid', p),
      _access.q(
        '''
        SELECT DISTINCT ON (l."itemId") l."itemId"::text AS item, s.name FROM goods_receipt_lines l JOIN goods_receipts r ON r.id = l."receiptId" JOIN suppliers s ON s.id = r."supplierId"
         WHERE r."businessUnitId" = @unit::uuid AND l."itemId" IS NOT NULL AND r."receiveDate" <= @to::date ORDER BY l."itemId", r."receiveDate" DESC, r."createdAt" DESC''',
        p,
      ),
      // On order or on the road: such an item belongs to its warehouse though nothing came yet.
      _access.q(
        '''
        SELECT d."toWarehouseId"::text AS wh, l."itemId"::text AS item, sum(l.qty)::float8 AS transit FROM inventory_document_lines l JOIN inventory_documents d ON d.id = l."documentId"
         WHERE d."businessUnitId" = @unit::uuid AND d.type::text = 'TRANSFER' AND d.status::text = 'IN_TRANSIT' AND d."toWarehouseId" IS NOT NULL ${only('d."toWarehouseId"')} GROUP BY 1, 2
        UNION ALL
        SELECT DISTINCT o."warehouseId"::text, l."itemId"::text, 0::float8 FROM purchase_order_lines l JOIN purchase_orders o ON o.id = l."orderId"
         WHERE o."businessUnitId" = @unit::uuid AND o.status::text IN ('APPROVED', 'PARTIAL_RECEIVED') AND o."warehouseId" IS NOT NULL AND l."itemId" IS NOT NULL AND l.quantity > l."receivedQuantity" ${only('o."warehouseId"')}''',
        p,
      ),
      _access.q('SELECT w.id::text AS id, w.name, w."officeId"::text AS office FROM warehouses w JOIN offices o ON o.id = w."officeId" WHERE o."businessUnitId" = @unit::uuid', p),
    ]);

    final tree = {for (final c in categories) c['id'] as String: c}, lastSupplier = {for (final s in suppliers) s['item']: s['name']};
    final itemOf = {
      for (final i in items)
        i['id'] as String: () {
          // Category → Sub Category → Minor Category.
          final path = <String>[];
          var at = tree[i['category']];
          for (var guard = 0; at != null && guard < 6; guard++) {
            path.insert(0, at['name'] as String);
            at = tree[at['parent']];
          }
          return {...i, 'category': path.firstOrNull ?? 'Uncategorised', 'sub': path.elementAtOrNull(1), 'minor': path.elementAtOrNull(2), 'supplier': lastSupplier[i['id']]};
        }(),
    };
    final place = {for (final w in warehouses) w['id'] as String: w};
    final transit = <(String, String), double>{};
    for (final r in pipeline) {
      transit.update((r['wh'] as String, r['item'] as String), (v) => v + _num(r['transit']), ifAbsent: () => _num(r['transit']));
    }
    final rows = <(String, String), _Stock>{};
    _Stock? rowOf(String wh, String item) {
      final w = place[wh], i = itemOf[item];
      if (w == null || i == null) return null;
      return rows[(wh, item)] ??= _Stock(wh, w['office'] as String, w['name'] as String, i, inTransit: transit[(wh, item)] ?? 0);
    }

    final from = salesDay(q.from);
    for (final m in moves) {
      final row = rowOf(m['wh'] as String, m['item'] as String), day = m['day'] as String, came = _num(m['in']), went = _num(m['out']);
      if (row == null) continue;
      if (came > 0) {
        row.received.add((day, came));
        row.lastIn = day;
      }
      if (went > 0) {
        row.lastOut = day;
        row.lastOutAt = m['out_at'] as String?;
      }
      if (day.compareTo(from) < 0) {
        row.opening += came - went;
      } else {
        row.inQty += came;
        row.outQty += went;
      }
    }
    for (final (wh, item) in transit.keys) {
      rowOf(wh, item);
    }
    // Active items without any stock are listed too; for one warehouse only those assigned to it.
    final seen = {for (final k in rows.keys) k.$2};
    for (final i in itemOf.values) {
      final id = i['id'] as String;
      if (i['active'] != true || seen.contains(id)) continue;
      if (q.warehouseId == null) {
        rows[('', id)] = _Stock('', '', '—', i);
      } else if (((i['allowed'] as List?) ?? const []).contains(q.warehouseId)) {
        rowOf(q.warehouseId!, id);
      }
    }
    bool fits(String? wanted, Object? value) => wanted == null || wanted == value;
    return [
      for (final r in rows.values)
        if ((r.officeId.isEmpty || fits(q.officeId, r.officeId)) &&
            fits(q.itemType, r.item['type']) &&
            fits(q.category, r.item['category']) &&
            fits(q.subCategory, r.item['sub']) &&
            fits(q.minorCategory, r.item['minor']) &&
            fits(q.supplier, r.item['supplier']) &&
            fits(q.itemId, r.item['id']))
          r,
    ];
  }

  static Map<String, Object?> _row(_Stock s, DateTime to) {
    final i = s.item, rate = _num(i['rate']);
    // First in, first out: what is still on hand came with the latest receipts.
    final ages = [0.0, 0.0, 0.0, 0.0, 0.0];
    var left = s.closing;
    for (final (day, qty) in s.received.reversed) {
      if (left <= 1e-9) break;
      final take = left < qty ? left : qty, age = _age(day, to);
      left -= take;
      final at = age <= 30 ? 0 : age <= 60 ? 1 : age <= 90 ? 2 : age <= 180 ? 3 : 4;
      ages[at] = round3(ages[at] + take);
    }
    return {
      'itemId': i['id'],
      'warehouseId': s.warehouseId,
      'warehouse': s.warehouse,
      'code': i['code'],
      'name': i['name'],
      'uom': i['uom'],
      'units': (i['alt'] as String? ?? '').isEmpty ? i['uom'] : '${i['uom']} - ${i['alt']}',
      'type': i['type'],
      'category': i['category'],
      'sub': i['sub'],
      'minor': i['minor'],
      'supplier': i['supplier'],
      'weight': _num(i['weight']),
      'opening': round3(s.opening),
      'in': round3(s.inQty),
      'out': round3(s.outQty),
      'closing': round3(s.closing),
      'transit': round3(s.inTransit),
      'rate': rate,
      'value': _r2(s.closing * rate),
      'lastIn': s.lastIn,
      'lastOut': s.lastOut,
      'lastOutAt': s.lastOutAt,
      for (final (n, v) in ages.indexed) 'age$n': v,
    };
  }

  static const _sums = ['opening', 'in', 'out', 'closing', 'transit', 'value', 'age0', 'age1', 'age2', 'age3', 'age4'];

  /// One row per item over its warehouses.
  static List<Map<String, Object?>> _perItem(List<_Stock> stock, DateTime to) {
    final out = <Object?, Map<String, Object?>>{};
    for (final s in stock) {
      final r = _row(s, to), g = out[r['itemId']];
      if (g == null) {
        out[r['itemId']] = r;
        continue;
      }
      for (final k in _sums) {
        g[k] = round3(_num(g[k]) + _num(r[k]));
      }
      for (final k in ['lastIn', 'lastOut', 'lastOutAt']) {
        g[k] = _later(g[k] as String?, r[k] as String?);
      }
    }
    return out.values.toList()..sort(_byLastOut);
  }

  /// What went out first, the latest at the top; then A–Z.
  static int _byLastOut(Map<String, Object?> a, Map<String, Object?> b) {
    final outA = _num(a['out']), outB = _num(b['out']);
    if ((outA > 0) != (outB > 0)) return outA > 0 ? -1 : 1;
    if (outA > 0) {
      for (final k in ['lastOut', 'lastOutAt']) {
        final c = ((b[k] as String?) ?? '').compareTo((a[k] as String?) ?? '');
        if (c != 0) return c;
      }
      if (outA != outB) return outB.compareTo(outA);
    }
    final byName = (a['name'] as String).toLowerCase().compareTo((b['name'] as String).toLowerCase());
    return byName != 0 ? byName : (a['warehouse'] as String).compareTo(b['warehouse'] as String);
  }

  static StockReport _inventory(List<_Stock> stock, StockReportQuery q) => StockReport(
        columns: [
          _text('code', 'Code'),
          _text('name', 'Item'),
          _text('type', 'Item Type'),
          _text('category', 'Item Category'),
          _text('sub', 'Item SubCategory'),
          _text('minor', 'Item MinorCategory'),
          _text('supplier', 'Supplier'),
          _text('units', 'UoM - Alt.UoM'),
          _qty('opening', 'Opening Qty'),
          _qty('in', 'In Qty'),
          _qty('out', 'Out Qty'),
          _qty('closing', 'Closing Qty'),
          _qty('transit', 'In Transit Qty'),
          if (q.netWeight) _qty('kg', 'Net Weight (Kg)'),
          _money('rate', 'Unit Price', total: false),
          _money('value', 'Closing Value'),
        ],
        rows: [
          for (final r in _perItem(stock, q.to)) {...r, 'kg': round3(_num(r['weight']) * _num(r['closing']))},
        ],
      );

  Future<StockReport> _batch(SalesScope scope, List<_Stock> stock, StockReportQuery q) async {
    final known = <(Object?, Object?), List<String>>{};
    for (final b in await _access.q(
      '''SELECT b.wh::text AS wh, b.item::text AS item, b.code, sum(b.qty)::float8 AS qty, max(b.expiry)::date::text AS expiry FROM ($knownBatches) b
          WHERE b.code <> '' AND b.at::date <= @to::date GROUP BY 1, 2, 3 ORDER BY max(b.at) DESC, 3''',
      {'unit': scope.unit.id, 'to': salesDay(q.to)},
    )) {
      final expiry = !q.expiry ? '' : ', expires ${b['expiry'] ?? 'not recorded'}', qty = round3(_num(b['qty']));
      (known[(b['wh'], b['item'])] ??= []).add('${b['code']} (received ${qty == qty.roundToDouble() ? qty.toStringAsFixed(0) : qty}$expiry)');
    }
    return StockReport(
      note: 'The ERP counts stock per warehouse, not per batch. A batch shows what was received with it, not what is left of it.',
      columns: [
        _text('warehouse', 'Warehouse'),
        _text('code', 'Code'),
        _text('name', 'Item'),
        _text('uom', 'UoM'),
        _text('batches', 'Batches'),
        _date('lastIn', 'Last Receive'),
        _qty('closing', 'Closing Qty'),
        _money('value', 'Closing Value'),
      ],
      rows: [
        for (final s in stock)
          if (s.item['tracking'] == 'BATCH') {..._row(s, q.to), 'batches': known[(s.warehouseId, s.item['id'])]?.join('\n')},
      ]..sort(_byLastOut),
    );
  }

  /// The items that left stock for the chosen customer or sales person; null when none is chosen.
  Future<Set<String>?> _soldTo(SalesScope scope, StockReportQuery q) async {
    if (q.customerId == null && q.salesPersonId == null) return null;
    return {
      for (final r in await _access.q(
        '''
        SELECT DISTINCT s."itemId"::text AS item FROM stock_entries s JOIN sales_deliveries d ON d.id = s."sourceId" JOIN customers c ON c.id = d."customerId"
         WHERE s."businessUnitId" = @unit::uuid AND s.source::text = 'SALES_DELIVERY' AND s.qty < 0 AND s."postingDate" <= @to::date AND ${scope.areaSql('c')}
           ${q.customerId == null ? '' : 'AND d."customerId" = @customer::uuid'} ${q.salesPersonId == null ? '' : 'AND d."salesPersonId" = @person::uuid'}''',
        {'unit': scope.unit.id, 'to': salesDay(q.to), 'customer': ?q.customerId, 'person': ?q.salesPersonId, ...scope.areaParams},
      ))
        r['item'] as String,
    };
  }

  static StockReport _aging(List<_Stock> stock, StockReportQuery q, Set<String>? sold) => StockReport(
        note: 'Opening, In and Out are from ${salesDay(q.from)} to ${salesDay(q.to)}. Closing stock is aged first in, first out.'
            '${sold == null ? '' : ' Only items delivered to the chosen customer or sales force are listed, with their whole stock.'}',
        columns: [
          _text('code', 'Code'),
          _text('name', 'Item'),
          _text('uom', 'UoM'),
          _qty('opening', 'Opening Qty'),
          _qty('in', 'In Qty'),
          _qty('out', 'Out Qty'),
          _qty('closing', 'Closing Qty'),
          _qty('age0', '0-30 Days'),
          _qty('age1', '31-60 Days'),
          _qty('age2', '61-90 Days'),
          _qty('age3', '91-180 Days'),
          _qty('age4', '180+ Days'),
          _date('lastIn', 'Last In Date'),
          _date('lastOut', 'Last Out Date'),
          _count('sinceIn', 'Days Since In'),
          _count('sinceOut', 'Days Since Out'),
        ],
        rows: [
          for (final r in _perItem(stock, q.to))
            if (sold == null || sold.contains(r['itemId']))
              {
                ...r,
                'sinceIn': r['lastIn'] == null ? null : _age(r['lastIn'] as String, q.to),
                'sinceOut': r['lastOut'] == null ? null : _age(r['lastOut'] as String, q.to),
              },
        ],
      );

  /// What store issues gave out: per item, or each line with [StockReportQuery.details].
  /// Deleted issues are left out: their stock came back.
  Future<StockReport> _issued(SalesScope scope, StockReportQuery q) async {
    final source = '''
        FROM stock_entries s JOIN items i ON i.id = s."itemId" JOIN warehouses w ON w.id = s."warehouseId" LEFT JOIN inventory_documents d ON d.id = s."sourceId"
       WHERE s."businessUnitId" = @unit::uuid AND s.source::text = 'STORE_ISSUE' AND s."postingDate" BETWEEN @from::date AND @to::date AND d.status::text IS DISTINCT FROM 'CANCELLED'
         ${q.itemId == null ? '' : 'AND s."itemId" = @item::uuid'} ${q.accountId == null ? '' : "AND d.meta->>'issueForId' = @account"}''';
    const rate = 'coalesce(i."purchasePrice", i."salesRate", 0)::float8';
    final rows = await _access.q(
      q.details
          ? '''SELECT s."postingDate"::text AS date, w.name AS warehouse, i.id::text AS "itemId", i.code, i.name, i.uom, coalesce(s.remarks, '') AS reference, d.meta->>'issueFor' AS account,
                      (-s.qty)::float8 AS qty, $rate AS rate $source ORDER BY s."postingDate" DESC, s."createdAt" DESC LIMIT 5000'''
          : '''SELECT i.id::text AS "itemId", i.code, i.name, i.uom, count(DISTINCT s."sourceId")::int AS issues, (-sum(s.qty))::float8 AS qty, $rate AS rate $source GROUP BY i.id ORDER BY lower(i.name)''',
      {'unit': scope.unit.id, 'from': salesDay(q.from), 'to': salesDay(q.to), 'item': ?q.itemId, 'account': ?q.accountId},
    );
    return StockReport(
      note: rows.length < 5000 || !q.details ? null : 'Only the latest 5,000 lines are shown. Choose a shorter period.',
      columns: [
        if (q.details) ...[_date('date', 'Issue Date'), _text('warehouse', 'Warehouse')],
        _text('code', 'Code'),
        _text('name', 'Item'),
        _text('uom', 'UoM'),
        if (q.details) ...[_text('reference', 'Reference'), _text('account', 'Chart Of Accounts')] else _count('issues', 'No. of Issues'),
        _qty('qty', 'Issue Qty'),
        _money('rate', 'Rate', total: false),
        _money('value', 'Value'),
      ],
      rows: [
        for (final r in rows) {...r, 'qty': round3(_num(r['qty'])), 'value': _r2(_num(r['qty']) * _num(r['rate']))},
      ],
    );
  }

  /// Every movement of [itemId] in the period after its opening balance, with the running balance.
  Future<List<StockCardRow>> card(SalesScope scope, String itemId, StockReportQuery q, {String? warehouseId}) => SalesAccess.guard(() async {
        final wh = warehouseId ?? q.warehouseId;
        final limits = '''s."businessUnitId" = @unit::uuid AND s."itemId" = @item::uuid ${wh == null ? '' : 'AND s."warehouseId" = @wh::uuid'} ${q.officeId == null ? '' : 'AND w."officeId" = @office::uuid'}''';
        final p = {'unit': scope.unit.id, 'item': itemId, 'from': salesDay(q.from), 'to': salesDay(q.to), 'wh': ?wh, 'office': ?q.officeId};
        final [before, moves] = await Future.wait([
          _access.q('SELECT coalesce(sum(s.qty), 0)::float8 AS qty FROM stock_entries s JOIN warehouses w ON w.id = s."warehouseId" WHERE $limits AND s."postingDate" < @from::date', p),
          _access.q(
            '''SELECT s.qty::float8 AS qty, s.source::text AS source, s."postingDate"::text AS day, s.remarks, w.name AS warehouse FROM stock_entries s JOIN warehouses w ON w.id = s."warehouseId"
                WHERE $limits AND s."postingDate" BETWEEN @from::date AND @to::date ORDER BY s."postingDate", s."createdAt"''',
            p,
          ),
        ]);
        var balance = round3(_num(before.firstOrNull?['qty']));
        return [
          if (balance.abs() > 1e-9 || moves.isEmpty)
            (date: salesDay(q.from), type: 'Opening Balance', reference: '', warehouse: '', inQty: balance > 0 ? balance : 0, outQty: balance < 0 ? -balance : 0, balance: balance),
          for (final m in moves)
            () {
              final qty = _num(m['qty']);
              balance = round3(balance + qty);
              return (
                date: m['day'] as String,
                type: stockSourceLabels[m['source']] ?? m['source'] as String,
                reference: ((m['remarks'] as String?) ?? '').trim(),
                warehouse: m['warehouse'] as String,
                inQty: qty > 0 ? round3(qty) : 0.0,
                outQty: qty < 0 ? round3(-qty) : 0.0,
                balance: balance,
              );
            }(),
        ];
      });
}
