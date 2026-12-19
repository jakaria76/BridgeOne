part of 'report_api.dart';

const _salesArea = [ReportFilter.office, ..._range, ReportFilter.zone, ReportFilter.customerGroup, ReportFilter.territory, ReportFilter.route];

/// The Report Type of the Customer Sales (Details) view, which has its own filters and table
/// (customer_sales_api.dart).
const customerSalesKey = 'customer-sales-details';

/// Sales › Sales Analytics: the ERP's ANALYTICS list and Customer Sales (Details), by name.
const analyticsReports = <ReportDef>[
  ReportDef('ABP Target vs Achievement', 'abp-target', _salesArea, required: _range),
  ReportDef('Category Wise Sales Comparison Report', 'category-comparison', _salesArea, required: _range),
  ReportDef('Collection', 'collection', _salesArea, required: _range),
  ReportDef('Credit Note', 'credit-note', _salesArea, required: _range),
  ReportDef('Customer & Category Wise Sales', 'customer-category-sales', _salesArea, required: _range),
  ReportDef('Customer Aging (Day Wise)', 'customer-aging', _salesArea, required: _range),
  ReportDef('Customer Credit with Invoice', 'customer-credit-invoice', _salesArea, required: _range),
  ReportDef('Customer Sales (Details)', customerSalesKey, []),
  ReportDef('Item Wise Pending Delivery', 'item-pending-delivery', [..._salesArea, ReportFilter.item], required: _range),
  ReportDef('Master Report(Invoice Wise)', 'master-invoice', _salesArea, required: _range),
  ReportDef('Sales, Recovery & Adjustment (Group Wise)', 'group-recovery', _salesArea, required: _range),
  ReportDef('Season/Year Closing', 'season-closing', _salesArea, required: _range),
];

typedef NamedOption = ({String id, String name});

/// The choices of the Sales Analytics filters, as the ERP names them.
class AnalyticsOptions {
  const AnalyticsOptions({required this.nationals, required this.divisions, required this.bases, required this.basePoints});
  final List<NamedOption> nationals, divisions, bases, basePoints;
}

/// Item Details: "label, value" lines, as recorded (N/A when empty).
typedef ItemDetailLines = List<(String, String)>;

/// Sales Analytics' own lists and Item Details, ported from the ERP's getSetupLookups and
/// report-items.service.ts.
extension SalesAnalytics on SalesReportApi {
  Future<AnalyticsOptions> analyticsOptions(SalesScope scope) => SalesAccess.guard(() async {
    final p = {'unit': scope.unit.id};
    List<NamedOption> named(Iterable<Map<String, dynamic>> rows) => [for (final r in rows) (id: r['id'] as String, name: r['name'] as String)];
    final [groups, areas, nodes] = await Future.wait([
      _access.q('SELECT id::text AS id, name FROM customer_groups WHERE "businessUnitId" = @unit::uuid AND "parentId" IS NULL AND "isActive" ORDER BY name', p),
      _access.q('SELECT id::text AS id, name, kind::text AS kind FROM sales_areas WHERE "businessUnitId" = @unit::uuid ORDER BY name', p),
      // Sales Setup places above the Territory layer: each stands for every base below it.
      _access.q(
        '''SELECT n.id::text AS id, l.name || ': ' || n.name || ' (all)' AS name FROM sales_territory_nodes n JOIN sales_territory_layers l ON l.id = n."layerId"
             JOIN sales_territory_layers t ON t."businessUnitId" = n."businessUnitId" AND t."isTerritory"
            WHERE n."businessUnitId" = @unit::uuid AND n."isActive" AND l.level < t.level ORDER BY l.level, n.name''',
        p,
      ),
    ]);
    List<NamedOption> area(String kind) => named(areas.where((a) => a['kind'] == kind));
    return AnalyticsOptions(nationals: area('ZONE'), divisions: named(groups), bases: [...named(nodes), ...area('TERRITORY')], basePoints: area('ROUTE'));
  });

  /// Active items for "Select Item".
  Future<List<NamedOption>> analyticsItems(SalesScope scope) => SalesAccess.guard(() async => [
        for (final r in await _access.q('SELECT id::text AS id, code, name FROM items WHERE "businessUnitId" = @unit::uuid AND "isActive" ORDER BY name, code LIMIT 10000', {'unit': scope.unit.id}))
          (id: r['id'] as String, name: '${r['code']} - ${r['name']}'),
      ]);

  Future<ItemDetailLines> itemDetails(SalesScope scope, String id) => SalesAccess.guard(() async {
    final i = await _access.one(
      '''
      SELECT i.code, i.name, i."printedCode", i."printedName", i.barcode, i.uom, i."altUom", i."altUomFactor"::float8 AS factor, i."itemType", i.brand, i."salesRate"::float8 AS sale, i.mrp::float8 AS mrp,
             i."dealerPrice"::float8 AS dealer, i."tradingPrice"::float8 AS trading, i."purchasePrice"::float8 AS purchase, i."vatPercent"::float8 AS vat, i."sdPercent"::float8 AS sd, i."aitPercent"::float8 AS ait,
             i."netWeight"::float8 AS weight, i."netWeightUnit", i."restrictedAge", i.tracking, i."canBeSold", i."canBePurchased", i."canBeProduced", i."canBeRented", i."allowEbt", i."isDefault", i."isActive",
             i."updatedAt", c.name AS category, p.name AS parent, d.name AS division, b.name AS unit
        FROM items i JOIN business_units b ON b.id = i."businessUnitId" LEFT JOIN item_categories c ON c.id = i."categoryId" LEFT JOIN item_categories p ON p.id = c."parentId" LEFT JOIN item_divisions d ON d.id = i."divisionId"
       WHERE i.id = @id::uuid AND i."businessUnitId" = @unit::uuid''',
      {'id': id, 'unit': scope.unit.id},
    );
    if (i == null) throw SalesException('Item not found.');
    String text(Object? v) => '${v ?? ''}'.trim().isEmpty ? 'N/A' : '$v';
    String plain(num v) => v == v.roundToDouble() ? '${v.toInt()}' : '$v';
    String price(Object? v) => v == null ? 'N/A' : taka(_n(v)).replaceFirst('৳ ', '');
    String percent(Object? v) => _n(v) == 0 ? 'N/A' : '${plain(v as num)}%';
    String yes(Object? v) => v == true ? 'True' : 'False';
    final at = (i['updatedAt'] as DateTime).toUtc().add(const Duration(hours: 6));
    String two(int n) => '$n'.padLeft(2, '0');
    return [
      ('Item Code', text(i['code'])),
      ('Item Name', text(i['name'])),
      ('UOM', text(i['uom'])),
      ('Alternative UOM', text(i['altUom'])),
      ('Conversion Unit', i['factor'] == null ? 'N/A' : plain(i['factor'] as num)),
      ('Type', text(i['itemType'])),
      ('Tracking', i['tracking'] == 'BATCH' ? 'Batch' : 'None'),
      ('Restricted Age', text(i['restrictedAge'])),
      ('Net Weight', i['weight'] == null ? 'N/A' : '${plain(i['weight'] as num)} ${i['netWeightUnit'] ?? ''}'.trim()),
      ('Business Unit', text(i['unit'])),
      ('Last Action Time', '${two(at.day)}-${two(at.month)}-${at.year} ${at.hour % 12 == 0 ? 12 : at.hour % 12}:${two(at.minute)}:${two(at.second)} ${at.hour < 12 ? 'AM' : 'PM'}'),
      // Category is the parent of the item's category, Sub Category its own (when it has a parent).
      ('Category', text(i['parent'] ?? i['category'])),
      ('Sub Category', i['parent'] == null ? 'N/A' : text(i['category'])),
      ('Brand', text(i['brand'])),
      ('Division', text(i['division'])),
      ('Selling Price', price(i['sale'])),
      ('Retail Price', price(i['mrp'])),
      ('Dealer Price', price(i['dealer'])),
      ('Trading Price', price(i['trading'])),
      ('Purchase Price', price(i['purchase'])),
      ('VAT', percent(i['vat'])),
      ('SD', percent(i['sd'])),
      ('AIT', percent(i['ait'])),
      ('Barcode', text(i['barcode'])),
      ('Printed/Customer Item Code', text(i['printedCode'])),
      ('Printed/Customer Item Name', text(i['printedName'])),
      ('Saleable', yes(i['canBeSold'])),
      ('Producible', yes(i['canBeProduced'])),
      ('Purchased', yes(i['canBePurchased'])),
      ('Rent', yes(i['canBeRented'])),
      ('Is Allow EBT', i['allowEbt'] == true ? 'Yes' : 'No'),
      ('Is Default Item', i['isDefault'] == true ? 'Yes' : 'No'),
      ('Status', i['isActive'] == true ? 'Active' : 'Inactive'),
    ];
  });
}

/// The analytics reports Sales Report does not have (the ERP's ANALYTICS_BUILDERS).
extension _AnalyticsBuilders on _Ctx {
  Future<_Built> creditNote() async {
    final rows = await q(
      '''
      SELECT x."returnDate"::text AS date, x.number, x.mode::text AS mode, x.kind::text AS kind, x.reason, x."totalQty"::float8 AS qty, x."itemsBase"::float8 AS base, x."vatAmount"::float8 AS vat,
             x."totalAmount"::float8 AS amount, c.code, c.name, d.number AS invoice
        FROM sales_returns x ${_Ctx._customerJoins} LEFT JOIN sales_deliveries d ON d.id = x."deliveryId"
       WHERE ${party('x')} ${range('x."returnDate"')} ORDER BY x."returnDate", x.number LIMIT $_readLimit''',
      params,
    );
    return (
      columns: const [
        ReportColumn('date', 'Date', ColumnKind.date),
        ReportColumn('number', 'Credit Note No'),
        ReportColumn('type', 'Return Type'),
        ReportColumn('kind', 'Type'),
        ReportColumn('invoice', 'Against Invoice'),
        ReportColumn('code', 'Customer Code'),
        ReportColumn('name', 'Customer'),
        ReportColumn('reason', 'Reason'),
        ReportColumn('qty', 'Quantity', ColumnKind.qty, true),
        ReportColumn('base', 'Value (Without VAT)', ColumnKind.amount, true),
        ReportColumn('vat', 'VAT', ColumnKind.amount, true),
        ReportColumn('amount', 'Credit Amount', ColumnKind.amount, true),
      ],
      rows: [
        for (final r in rows)
          {
            'date': r['date'],
            'number': r['number'],
            'type': _returnModeLabels[r['mode']],
            'kind': _returnKindLabels[r['kind']],
            'invoice': r['invoice'],
            'code': r['code'],
            'name': r['name'],
            'reason': r['reason'],
            'qty': _n(r['qty']),
            'base': _n(r['base']),
            'vat': _n(r['vat']),
            'amount': _n(r['amount']),
          },
      ],
      note: 'Approved returns: each one credits the customer.',
    );
  }

  Future<_Built> customerCategorySales() async {
    final path = await categoryPaths();
    final totals = await itemTotals((l) => '${l['code']}\u0000${l['name']}\u0000${path(l['cat'] as String?)}');
    return (
      columns: const [ReportColumn('code', 'Customer Code'), ReportColumn('name', 'Customer'), ReportColumn('category', 'Item Category'), ..._itemColumns],
      rows: [
        for (final e in totals.entries)
          if (e.key.split('\u0000') case [final code, final name, final category]) <String, Object?>{'code': code, 'name': name, 'category': category, ..._itemCells(e.value)},
      ]..sort((a, b) => _byName(a, b) != 0 ? _byName(a, b) : _byName(a, b, 'category')),
      note: null,
    );
  }

  Future<_Built> seasonClosing() async {
    String part(String table, String date, String amount, String as) =>
        '''SELECT x."customerId" AS id, '$as' AS kind, COALESCE(SUM(x."$amount") FILTER (WHERE x."$date" < @from::date), 0)::float8 AS before, COALESCE(SUM(x."$amount") FILTER (WHERE x."$date" >= @from::date), 0)::float8 AS during
             FROM $table x JOIN customers c ON c.id = x."customerId" WHERE ${party('x')} AND x."$date" <= @to::date GROUP BY 1''';
    final rows = await q(
      '''
      WITH t AS (${part('sales_deliveries', 'deliveryDate', 'totalAmount', 'S')} UNION ALL ${part('sales_returns', 'returnDate', 'totalAmount', 'R')} UNION ALL ${part('sales_collections', 'collectionDate', 'amount', 'C')})
      SELECT c.code, c.name, SUM(CASE WHEN t.kind = 'S' THEN t.before ELSE -t.before END)::float8 AS opening,
             COALESCE(SUM(t.during) FILTER (WHERE t.kind = 'S'), 0)::float8 AS sales, COALESCE(SUM(t.during) FILTER (WHERE t.kind = 'R'), 0)::float8 AS returns, COALESCE(SUM(t.during) FILTER (WHERE t.kind = 'C'), 0)::float8 AS collections
        FROM t JOIN customers c ON c.id = t.id GROUP BY c.id, c.code, c.name ORDER BY c.code''',
      params,
    );
    return (
      columns: const [
        ReportColumn('code', 'Customer Code'),
        ReportColumn('name', 'Customer'),
        ReportColumn('opening', 'Opening Balance', ColumnKind.amount, true),
        ReportColumn('sales', 'Sales', ColumnKind.amount, true),
        ReportColumn('returns', 'Returns', ColumnKind.amount, true),
        ReportColumn('collections', 'Collections', ColumnKind.amount, true),
        ReportColumn('closing', 'Closing Balance', ColumnKind.amount, true),
      ],
      rows: [
        for (final r in rows)
          {
            'code': r['code'],
            'name': r['name'],
            'opening': round2(_n(r['opening'])),
            'sales': round2(_n(r['sales'])),
            'returns': round2(_n(r['returns'])),
            'collections': round2(_n(r['collections'])),
            'closing': round2(_n(r['opening']) + _n(r['sales']) - _n(r['returns']) - _n(r['collections'])),
          },
      ],
      note: 'Closing = opening + sales − returns − collections.',
    );
  }

  Future<_Built> customerCreditInvoice() async {
    final by = <String, ({int invoices, double due, double overdue, DateTime oldest})>{};
    for (final d in await areaDues()) {
      final v = by[d.customerId] ?? (invoices: 0, due: 0.0, overdue: 0.0, oldest: d.date);
      by[d.customerId] = (invoices: v.invoices + 1, due: v.due + d.due, overdue: v.overdue + (d.overdueDays > 0 ? d.due : 0), oldest: d.date.isBefore(v.oldest) ? d.date : v.oldest);
    }
    final customers = by.isEmpty
        ? const <Map<String, dynamic>>[]
        : await q('SELECT id::text AS id, code, name, "creditLimit"::float8 AS "limit", "creditDays" AS days FROM customers WHERE id::text = ANY(@ids::text[]) ORDER BY code', {'ids': by.keys.toList()});
    return (
      columns: const [
        ReportColumn('code', 'Customer Code'),
        ReportColumn('name', 'Customer'),
        ReportColumn('limit', 'Credit Limit', ColumnKind.amount, true),
        ReportColumn('days', 'Credit Days', ColumnKind.number),
        ReportColumn('invoices', 'Open Invoices', ColumnKind.number, true),
        ReportColumn('oldest', 'Oldest Invoice', ColumnKind.date),
        ReportColumn('due', 'Due', ColumnKind.amount, true),
        ReportColumn('overdue', 'Overdue', ColumnKind.amount, true),
        ReportColumn('available', 'Available Credit', ColumnKind.amount, true),
      ],
      rows: [
        for (final c in customers)
          if (by[c['id']] case final v?)
            {
              'code': c['code'],
              'name': c['name'],
              'limit': c['limit'],
              'days': c['days'],
              'invoices': v.invoices,
              'oldest': _day(v.oldest),
              'due': round2(v.due),
              'overdue': round2(v.overdue),
              'available': c['limit'] == null ? null : round2(_n(c['limit']) - v.due),
            },
      ],
      note: null,
    );
  }

  Future<_Built> groupRecovery() async {
    final totals = await totalsBy((r, _) => r['grp'] as String? ?? 'No division');
    return (
      columns: const [
        ReportColumn('name', 'Division (Customer Group)'),
        ReportColumn('invoices', 'Invoices', ColumnKind.number, true),
        ReportColumn('sales', 'Sales', ColumnKind.amount, true),
        ReportColumn('recovery', 'Recovery', ColumnKind.amount, true),
        ReportColumn('adjustment', 'Adjustment', ColumnKind.amount, true),
        ReportColumn('net', 'Net', ColumnKind.amount, true),
        ReportColumn('percent', 'Recovery %', ColumnKind.percent),
      ],
      rows: [
        for (final MapEntry(key: name, value: v) in totals.entries)
          <String, Object?>{
            'name': name,
            'invoices': v.invoices,
            'sales': round2(v.sales),
            'recovery': round2(v.collection),
            'adjustment': round2(v.returns),
            'net': round2(v.sales - v.collection - v.returns),
            'percent': _pct(v.collection + v.returns, v.sales),
          },
      ]..sort(_byName),
      note: 'Recovery = collections; Adjustment = approved returns; Net = sales − recovery − adjustment.',
    );
  }

  Future<_Built> itemPendingDelivery() async {
    // Every order still to be delivered; a draft sent back from approval (Rejected) is not waiting.
    final rows = await q(
      '''
      SELECT l."itemId"::text AS "itemId", i.code, i.name, (array_agg(COALESCE(NULLIF(l.uom, ''), i.uom)))[1] AS uom, (array_agg(l."altUom") FILTER (WHERE l."altUom" IS NOT NULL))[1] AS "altUom",
             COUNT(DISTINCT l."orderId")::int AS orders, SUM(l.qty)::float8 AS qty, COALESCE(SUM(l.qty / NULLIF(l."altUomFactor", 0)) FILTER (WHERE l."altUomFactor" > 0), 0)::float8 AS alt,
             SUM(l."lineTotal")::float8 AS value, SUM(l."deliveredQty")::float8 AS delivered, SUM(l.qty - l."deliveredQty")::float8 AS pending
        FROM sales_order_lines l JOIN sales_orders x ON x.id = l."orderId" JOIN items i ON i.id = l."itemId" JOIN customers c ON c.id = x."customerId"
       WHERE x."businessUnitId" = @unit::uuid AND x.status::text IN ('DRAFT', 'PENDING_APPROVAL', 'APPROVED') AND l.qty > l."deliveredQty" AND $customerSql ${range('x."orderDate"')}
             ${query.itemId == null ? '' : 'AND l."itemId" = @item::uuid'} ${query.officeId == null ? '' : 'AND x."officeId" = @office::uuid'}
             AND NOT (x.status::text = 'DRAFT' AND COALESCE((SELECT e.action FROM sales_order_events e WHERE e."orderId" = x.id ORDER BY e."createdAt" DESC LIMIT 1), '') = 'REJECTED')
       GROUP BY l."itemId", i.code, i.name ORDER BY i.code''',
      params,
    );
    return (
      columns: const [
        ReportColumn('code', 'Item Code'),
        ReportColumn('name', 'Item Name'),
        ReportColumn('orders', 'Orders', ColumnKind.number),
        ReportColumn('uom', 'UOM'),
        ReportColumn('qty', 'Order Quantity', ColumnKind.qty, true),
        ReportColumn('altUom', 'Alt. UOM'),
        ReportColumn('alt', 'Alt. Qty', ColumnKind.qty, true),
        ReportColumn('value', 'Total Price', ColumnKind.amount, true),
        ReportColumn('delivered', 'Delivered Quantity', ColumnKind.qty, true),
        ReportColumn('pending', 'Pending Delivery Quantity', ColumnKind.qty, true),
      ],
      rows: [
        for (final r in rows)
          {...r, 'qty': round3(_n(r['qty'])), 'alt': round3(_n(r['alt'])), 'value': round2(_n(r['value'])), 'delivered': round3(_n(r['delivered'])), 'pending': round3(_n(r['pending']))},
      ],
      note: 'Pending, Pending Approval and Approved sales orders dated in the range, not yet fully delivered: one row per item.',
    );
  }
}
