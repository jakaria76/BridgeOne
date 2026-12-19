import 'dart:convert';

import '../core/database.dart';
import '../sales/sales_access.dart';
import '../sales/sales_pricing.dart' show round3, salesDay;
import 'transfer_request_api.dart';

const transferOut = 'Transfer Out', transferReceived = 'Transfer Received', transferInTransit = 'Transfer In Transit';
const transferReportViews = [transferOut, transferReceived, transferInTransit];
const transferReportBases = ['Transfer', 'Item', 'Supplier', 'Category'];

double _num(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
double _round2(double v) => (v * 100).roundToDouble() / 100;

class TransferReportQuery {
  const TransferReportQuery({required this.view, required this.basedOn, required this.from, required this.to, this.code = '', this.itemId, this.supplierId, this.category, this.fromOfficeId, this.fromWarehouseId, this.toOfficeId, this.toWarehouseId, this.details = false});

  /// One of [transferReportViews], and of [transferReportBases].
  final String view, basedOn;

  /// Part of a transfer number; only for "Transfer", which looks at every date and place.
  final String code;
  final DateTime from, to;
  final String? itemId, supplierId, category, fromOfficeId, fromWarehouseId, toOfficeId, toWarehouseId;

  /// One row per item line.
  final bool details;

  bool get byTransfer => basedOn == 'Transfer';
}

/// A row of the report: a line, or the lines of one transfer or one item added up.
class TransferReportRow {
  const TransferReportRow({
    required this.date,
    this.requestNo = '',
    this.transferNo = '',
    this.fromPlace = const ('', ''),
    this.toPlace = const ('', ''),
    this.barcode = '',
    this.itemName = '',
    this.uom = '',
    this.category = '',
    this.subCategory = '',
    this.minorCategory = '',
    this.supplier = '',
    this.remarks = '',
    this.figures = const {},
    this.lines = const [],
  });

  /// The transfer's date; of a received one the day it arrived.
  final DateTime? date;

  /// (office, warehouse)
  final (String, String) fromPlace, toPlace;
  final String requestNo, transferNo, barcode, itemName, uom, category, subCategory, minorCategory, supplier, remarks;

  /// By key: see [TransferReport.figuresOf].
  final Map<String, double> figures;

  /// What is added up in this row; empty for a single line.
  final List<TransferReportRow> lines;

  TransferReportRow summary(List<TransferReportRow> lines) => TransferReportRow(
        date: date,
        requestNo: requestNo,
        transferNo: transferNo,
        fromPlace: fromPlace,
        toPlace: toPlace,
        barcode: barcode,
        itemName: itemName,
        uom: uom,
        category: category,
        subCategory: subCategory,
        minorCategory: minorCategory,
        supplier: supplier,
        figures: TransferReport.add(lines),
        lines: lines,
      );
}

typedef TransferFigure = ({String key, String label, bool money});

class TransferReport {
  const TransferReport(this.query, this.rows);
  final TransferReportQuery query;
  final List<TransferReportRow> rows;

  static Map<String, double> add(List<TransferReportRow> rows) {
    final sum = <String, double>{};
    for (final r in rows) {
      for (final e in r.figures.entries) {
        sum[e.key] = round3((sum[e.key] ?? 0) + e.value);
      }
    }
    return sum;
  }

  Map<String, double> get totals => add(rows);

  /// The figures the ERP shows for the view: of a transfer, of an item, or of a [line].
  static List<TransferFigure> figuresOf(TransferReportQuery q, {required bool line}) {
    TransferFigure f(String key, String label, {bool money = false}) => (key: key, label: label, money: money);
    if (q.view == transferReceived) {
      return [
        if (line) f('requestQty', 'Request Qty.'),
        f('qty', 'Transfer Qty.'),
        f('returned', 'Returned Qty.'),
        f('received', 'Received Qty.'),
        if (line || q.byTransfer) f('remaining', 'Remaining Qty.'),
        f('receivedCost', 'Received Amt.(Cost)', money: true),
        f('receivedSale', 'Received Amt.(Sale)', money: true),
      ];
    }
    return [
      f('qty', 'Transfer Qty.'),
      if (q.view == transferInTransit) f('inTransit', 'In Transit Qty.'),
      f('cost', 'Transfer Amt.(Cost)', money: true),
      f('sale', 'Transfer Amt.(Sale)', money: true),
    ];
  }

  List<TransferFigure> get figures => figuresOf(query, line: query.details);

  /// The rows as a table, for Excel.
  List<List<Object?>> get table {
    final places = !query.details && query.byTransfer, items = !places, transfers = query.details || query.byTransfer;
    return [
      [
        'SL',
        if (transfers) ...[query.view == transferReceived ? 'Transfer Receive Date' : 'Transfer Date', 'Request No.', 'Transfer No.'],
        if (places) ...['Sending/Issue Office', 'Sending/Issue Warehouse', 'Requesting/Receive Office', 'Requesting/Receive Warehouse'],
        if (items) ...['Barcode', 'Item Name', 'Category', 'Sub Category', 'Minor Category', 'Supplier Name'],
        for (final f in figures) f.label,
        if (query.details) 'Remarks',
      ],
      for (final (i, r) in rows.indexed)
        [
          i + 1,
          if (transfers) ...[r.date == null ? '' : salesDay(r.date!).split('-').reversed.join('-'), r.requestNo, r.transferNo],
          if (places) ...[r.fromPlace.$1, r.fromPlace.$2, r.toPlace.$1, r.toPlace.$2],
          if (items) ...[r.barcode, r.itemName, r.category, r.subCategory, r.minorCategory, r.supplier],
          for (final f in figures) r.figures[f.key] ?? 0,
          if (query.details) r.remarks,
        ],
    ];
  }
}

/// Inventory › Transfer Report, ported from the ERP's transfer-report page.
class TransferReportApi {
  TransferReportApi(this.db, {required this.userId, this.now}) : _access = SalesAccess(db, userId: userId);
  final Database db;
  final String userId;
  final SalesAccess _access;
  final DateTime? now;

  late final requests = TransferRequestApi(db, userId: userId, now: now);
  DateTime get today => requests.today;

  Future<SalesScope> scope() => _access.scope(page: '/inventory/transfer-report', title: 'Transfer Report', module: 'inventory', moduleName: 'Inventory');
  Future<TransferRequestOptions> options(SalesScope scope) => requests.options(scope);

  Future<TransferReport> run(SalesScope scope, TransferReportQuery q, TransferRequestOptions o) => SalesAccess.guard(() async {
        if (!q.byTransfer && q.to.isBefore(q.from)) throw SalesException('From Date must be on or before To Date.');
        final received = q.view == transferReceived;
        // A received transfer counts on the day it arrived, in Bangladesh time.
        final day = received ? '''(d."completedAt" AT TIME ZONE 'Asia/Dhaka')::date''' : 'd."docDate"';
        final params = <String, Object?>{'unit': scope.unit.id};
        final where = [
          received ? "d.status::text = 'COMPLETED'" : (q.view == transferInTransit ? "d.status::text = 'IN_TRANSIT'" : "d.status::text <> 'CANCELLED'"),
        ];
        void filter(String column, String key, String? id) {
          if (id == null) return;
          where.add('$column = @$key::uuid');
          params[key] = id;
        }

        if (q.byTransfer) {
          if (q.code.trim().isNotEmpty) {
            where.add('position(lower(@code) IN lower(d.number)) > 0');
            params['code'] = q.code.trim();
          }
        } else {
          where.add('$day BETWEEN @from::date AND @to::date');
          params['from'] = salesDay(q.from);
          params['to'] = salesDay(q.to);
          filter('d."warehouseId"', 'fw', q.fromWarehouseId);
          filter('d."toWarehouseId"', 'tw', q.toWarehouseId);
          filter('fw."officeId"', 'fo', q.fromOfficeId);
          filter('tw."officeId"', 'too', q.toOfficeId);
        }
        final docs = await _access.q(
          '''
          SELECT d.number, $day AS date, d.status::text AS status, r.number AS request, fo.name AS from_office, fw.name AS from_wh, o.name AS to_office, tw.name AS to_wh,
                 (SELECT json_agg(json_build_object('item', l."itemId", 'code', i.code, 'name', i.name, 'uom', i.uom, 'category', c.name, 'qty', l.qty, 'processed', l."processedQty", 'remarks', l.remarks,
                           'cost', i."purchasePrice", 'sale', coalesce(i."tradingPrice", i.mrp), 'asked', a.qty, 'sent', a."processedQty") ORDER BY l."lineNo")
                    FROM inventory_document_lines l JOIN items i ON i.id = l."itemId" LEFT JOIN item_categories c ON c.id = i."categoryId"
                    LEFT JOIN LATERAL (SELECT x.qty, x."processedQty" FROM inventory_document_lines x WHERE x."documentId" = d."requestId" AND x."itemId" = l."itemId" ORDER BY x."lineNo" LIMIT 1) a ON true
                   WHERE l."documentId" = d.id)::text AS lines
            FROM inventory_documents d LEFT JOIN warehouses fw ON fw.id = d."warehouseId" LEFT JOIN offices fo ON fo.id = fw."officeId"
            LEFT JOIN warehouses tw ON tw.id = d."toWarehouseId" LEFT JOIN offices o ON o.id = tw."officeId" LEFT JOIN inventory_documents r ON r.id = d."requestId"
           WHERE d."businessUnitId" = @unit::uuid AND d.type::text = 'TRANSFER' AND ${where.join(' AND ')}
           ORDER BY d."docDate" DESC, d."createdAt" DESC LIMIT 1000''',
          params,
        );
        return TransferReport(q, rowsOf(q, docs, o));
      });

  /// The report's rows from the transfers: lines, or added up per transfer or per item.
  static List<TransferReportRow> rowsOf(TransferReportQuery q, List<Map<String, dynamic>> docs, TransferRequestOptions o) {
    final items = {for (final i in o.items) i.id: i}, suppliers = {for (final s in o.suppliers) s.id: s.name};
    final lines = <(String item, TransferReportRow)>[];
    final byDoc = <List<TransferReportRow>>[];
    String text(Object? v) => (v as String?) ?? '';
    for (final d in docs) {
      final own = <TransferReportRow>[];
      for (final l in (jsonDecode((d['lines'] as String?) ?? '[]') as List).cast<Map<String, dynamic>>()) {
        final id = l['item'] as String, item = items[id];
        final category = item?.category ?? l['category'] as String? ?? 'Uncategorised';
        if (q.basedOn == 'Item' && q.itemId != null && id != q.itemId) continue;
        if (q.basedOn == 'Supplier' || q.basedOn == 'Category') {
          if (q.supplierId != null && !(item?.supplierIds.contains(q.supplierId) ?? false)) continue;
          if (q.category != null && category != q.category) continue;
        }
        final qty = _num(l['qty']), done = d['status'] == 'COMPLETED', got = done ? _num(l['processed']) : 0.0;
        final cost = _num(l['cost']), sale = _num(l['sale']), left = round3(_num(l['asked']) - _num(l['sent']));
        final row = TransferReportRow(
          date: d['date'] as DateTime?,
          requestNo: text(d['request']),
          transferNo: text(d['number']),
          fromPlace: (text(d['from_office']), text(d['from_wh'])),
          toPlace: (text(d['to_office']), text(d['to_wh'])),
          barcode: (item?.barcode ?? '').isNotEmpty ? item!.barcode! : text(l['code']),
          itemName: text(l['name']),
          uom: text(l['uom']),
          category: category,
          subCategory: item?.subCategory ?? 'N/A',
          minorCategory: item?.minorCategory ?? 'N/A',
          supplier: [for (final s in item?.supplierIds ?? const <String>{}) ?suppliers[s]].join(', '),
          remarks: text(l['remarks']),
          figures: {
            'requestQty': _num(l['asked']),
            'qty': qty,
            'inTransit': d['status'] == 'IN_TRANSIT' ? qty : 0,
            'returned': done ? round3(qty - got) : 0,
            'received': got,
            'remaining': left > 0 ? left : 0,
            'cost': _round2(qty * cost),
            'sale': _round2(qty * sale),
            'receivedCost': _round2(got * cost),
            'receivedSale': _round2(got * sale),
          },
        );
        own.add(row);
        lines.add((id, row));
      }
      if (own.isNotEmpty) byDoc.add(own);
    }
    if (q.details) return [for (final (_, r) in lines) r];
    if (q.byTransfer) return [for (final own in byDoc) own.first.summary(own)];
    final byItem = <String, List<TransferReportRow>>{};
    for (final (id, r) in lines) {
      (byItem[id] ??= []).add(r);
    }
    return [for (final own in byItem.values) own.first.summary(own)]..sort((a, b) => a.itemName.toLowerCase().compareTo(b.itemName.toLowerCase()));
  }
}
