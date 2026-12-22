import 'dart:math' as math;

import '../approvals/approval_engine.dart';
import '../core/database.dart';
import '../inventory/store_issue_api.dart' show BatchQty, batchRemark, batchesOf;
import '../inventory/transfer_request_api.dart' show TransferRequestApi;
import '../rtm/order_api.dart' show officeSerialCode;
import '../sales/sales_access.dart';
import '../sales/sales_pricing.dart' show salesDay, round3;
import 'payment_api.dart' show SupplierPaymentApi;
import 'po_api.dart';

export '../inventory/store_issue_api.dart' show BatchQty;
export 'po_api.dart';

double _r2(double v) => (v * 100).roundToDouble() / 100;

/// How the ERP marks goods that came free: a line at rate 0 that takes nothing of the order.
const freeItemNote = 'Free Item';

/// A line's remark without its batches.
String _otherNote(String? remarks) => [for (final p in (remarks ?? '').split(' | ')) if (!p.startsWith('Batch:') && p.trim().isNotEmpty) p.trim()].join(' | ');

/// The batches a line's remark names, for its accepted quantity.
List<BatchQty> _batchesIn(String? remarks, double accepted) => batchesOf((remarks ?? '').split(' | ').where((p) => p.startsWith('Batch:')).firstOrNull, accepted);

class ReceiptLine {
  const ReceiptLine({
    this.itemId,
    required this.code,
    required this.name,
    required this.uom,
    required this.ordered,
    required this.received,
    required this.accepted,
    required this.rejected,
    required this.rate,
    required this.total,
    this.remarks,
    this.unitPrice = 0,
    this.discountPercent = 0,
    this.vatPercent = 0,
  });
  final String? itemId, remarks;
  final String code, name, uom;

  /// [rate] is the cost per unit the receipt books (the order line's total ÷ its quantity);
  /// [unitPrice], [discountPercent] and [vatPercent] are the order line's own price.
  final double ordered, received, accepted, rejected, rate, total, unitPrice, discountPercent, vatPercent;

  /// Goods that came free with the order.
  bool get free => ordered == 0 && rate == 0 && (remarks ?? '').contains(freeItemNote);
  List<BatchQty> get batches => _batchesIn(remarks, accepted);
  String get note => _otherNote(remarks);

  /// The accepted goods priced as the order line: before discount, the discount and the VAT.
  ({double gross, double discount, double tax, double total}) get priced => priceLine(accepted, unitPrice, discountPercent, vatPercent);
}

final _chargesNote = RegExp(r'Charges: Labour ([\d.]+), Delivery ([\d.]+), Other ([\d.]+)');
final _shipmentNote = RegExp(r'Shipment Doc: ([^|\n]+)');
final _paymentNote = RegExp(r'Payment Type: (Cash|Credit)');
final _vdsNote = RegExp(r'VDS: ([\d.]+)');
const _notePrefixes = ['Shipment Doc:', 'Charges:', 'Payment Type:', 'VDS:'];

class GoodsReceipt {
  const GoodsReceipt({
    required this.id,
    required this.number,
    required this.date,
    required this.orderId,
    required this.orderNumber,
    required this.orderDate,
    required this.direct,
    required this.supplierId,
    required this.supplier,
    required this.officeId,
    required this.office,
    this.warehouseId,
    this.warehouse,
    this.challanNumber,
    this.challanDate,
    this.gatePass,
    this.vatChallan,
    this.supplierInvoice,
    this.remarks,
    required this.history,
    required this.status,
    required this.returned,
    required this.total,
    required this.vat,
    required this.pending,
    required this.receivedBy,
    required this.lines,
    this.itemType,
    this.paymentTerms,
  });
  final String id, number, orderId, orderNumber, supplierId, supplier, officeId, office, status, receivedBy;
  final String? warehouseId, warehouse, challanNumber, gatePass, vatChallan, supplierInvoice, remarks, itemType, paymentTerms;

  /// As chosen on the receipt, else Cash when the order is paid at once, otherwise Credit.
  String get paymentType => _paymentNote.firstMatch(remarks ?? '')?.group(1) ?? paymentTypeOf(paymentTerms);
  static String paymentTypeOf(String? terms) => (terms ?? '').startsWith('Cash') ? 'Cash' : 'Credit';

  /// VAT deducted at source: written on the receipt, taken off when the supplier is paid.
  double get vds => double.tryParse(_vdsNote.firstMatch(remarks ?? '')?.group(1) ?? '') ?? 0;

  /// The labour, delivery and other charges added to the receipt (kept in its remarks).
  ({double labour, double delivery, double other}) get charges {
    final m = _chargesNote.firstMatch(remarks ?? '');
    double v(int i) => m == null ? 0 : double.tryParse(m.group(i)!) ?? 0;
    return (labour: v(1), delivery: v(2), other: v(3));
  }

  double get othersCost => _r2(charges.labour + charges.delivery + charges.other);
  String? get shipmentDocument => _shipmentNote.firstMatch(remarks ?? '')?.group(1)?.trim();

  /// The remarks as typed, without the shipment document and charges the app keeps there.
  String get note => (remarks ?? '').split(' | ').where((s) => !_notePrefixes.any(s.startsWith)).join(' | ').trim();
  final DateTime date, orderDate;
  final DateTime? challanDate;
  final bool direct;

  /// Amount returned to the supplier against this receipt (completed returns).
  final double returned;
  final double total, vat, pending;
  final List<({String action, String by, DateTime at, String? comment})> history;
  final List<ReceiptLine> lines;

  double get qty => round3(lines.fold(0.0, (s, l) => s + l.received));
  double get accepted => round3(lines.fold(0.0, (s, l) => s + l.accepted));

  /// The ERP's receipt status: RECEIVED, or how much of it has gone back to the supplier.
  String get statusLabel => switch (status) {
        'DRAFT' => 'Pending Approval',
        'CANCELLED' => 'Cancelled',
        _ => returned <= 0 ? 'Received' : (returned + 0.005 >= total ? 'Fully Returned' : 'Partially Returned'),
      };
  bool get live => status == 'RECEIVED' || status == 'INSPECTED' || status == 'DRAFT';
}

/// What arrives against one line of an order.
class ReceiveLine {
  const ReceiveLine({required this.orderLineId, required this.received, this.rejected = 0, this.free = 0, this.batches = const [], this.remarks});
  final String orderLineId;

  /// [free] came on top of [received], without a price.
  final double received, rejected, free;

  /// The batches of the accepted goods; together they hold all of it.
  final List<BatchQty> batches;
  final String? remarks;
}

class ReceiveInput {
  const ReceiveInput({
    this.id,
    this.warehouseId,
    this.paymentType,
    this.vds = 0,
    required this.date,
    this.challanNumber = '',
    this.challanDate,
    this.shipmentDocument = '',
    this.gatePass = '',
    this.vatChallan = '',
    this.supplierInvoice = '',
    this.remarks = '',
    this.labour = 0,
    this.delivery = 0,
    this.other = 0,
    required this.lines,
  });

  /// The id a new receipt gets (a new one when null): a caller that settles it first can tell
  /// after a dropped connection whether the receipt was saved.
  final String? id;

  /// Where the goods go; the order's warehouse when null. An edited receipt stays where it is.
  final String? warehouseId;

  /// Cash or Credit; the order's terms when null.
  final String? paymentType;

  /// VAT deducted at source, kept on the receipt until the supplier is paid.
  final double vds;
  final DateTime date;
  final DateTime? challanDate;
  final String challanNumber, shipmentDocument, gatePass, vatChallan, supplierInvoice, remarks;

  /// Charges added to the receipt's amount (owed to the supplier with the goods).
  final double labour, delivery, other;
  final List<ReceiveLine> lines;
  double get charges => _r2([labour, delivery, other].fold(0.0, (s, v) => s + (v > 0 ? v : 0)));
}

/// An order line as Edit Receipt shows it: what this receipt took of it, and what else is due.
class EditReceiptLine {
  const EditReceiptLine({required this.line, required this.received, required this.rejected, required this.due, this.free = 0, this.batches = const [], this.note = ''});
  final PoLine line;

  /// This receipt's received and rejected quantities on the line (0 when not on the receipt).
  final double received, rejected;

  /// What came free with it, and its batches and other remark.
  final double free;
  final List<BatchQty> batches;
  final String note;

  /// What the line can take on this receipt: still due on the order plus what this receipt accepted.
  final double due;
  double get rate => line.qty > 0 ? _r2(line.total / line.qty) : 0;
}

/// What the receive form needs besides the order: where goods can go, which of its items are kept
/// by batch, and the supplier's advance no receipt or bill has used yet (the ERP settles the next
/// dues with it).
typedef ReceiveFormInfo = ({List<({String id, String name, String office})> warehouses, Set<String> batchItems, double advance});

/// Purchase Receive (Goods Receipt), ported from the ERP's purchase store (getGoodsReceipts,
/// createGoodsReceipt, cancelGoodsReceipt) and its payables: a receipt `GRN-<office><YY><MM><00001>`
/// books the accepted goods into the warehouse's stock, moves the item's moving average cost,
/// raises the order's received quantities and status, and puts the amount on the supplier's
/// balance — or waits as DRAFT while a "Goods Receipt" approval stage applies.
class GoodsReceiptApi {
  GoodsReceiptApi(this.db, {required this.userId, Query? query, this.now})
      : _access = SalesAccess(db, userId: userId, query: query),
        _tx = query,
        orders = PurchaseOrderApi(db, userId: userId, query: query, now: now);
  final Database db;
  final String userId;
  final SalesAccess _access;
  final Query? _tx;
  final DateTime? now;
  final PurchaseOrderApi orders;

  static const page = '/purchase/receive';
  static const feature = 'Goods Receipt';

  DateTime get today => orders.today;

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Purchase Receive');

  Future<T> _inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);
  static Query _filtered(Query t) => (sql, [params = const {}]) => t(sql, {for (final e in params.entries) if (RegExp('@${e.key}\\b').hasMatch(sql)) e.key: e.value});
  Future<String> _userName(Query q) async => ((await q('SELECT name FROM users WHERE id = @id', {'id': userId})).firstOrNull?['name'] as String? ?? 'User').trim();

  static final _historyLine = RegExp(r'^\[(\d{4}-\d{2}-\d{2}T\S+) ([A-Z_]+) by ([^\]]+)\](?: (.*))?$');

  static String _entry(String action, String by, [String? comment]) {
    final clean = (comment ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    final who = by.replaceAll(RegExp(r'[\]\n]'), ' ');
    return '[${DateTime.now().toUtc().toIso8601String()} $action by ${who.length > 80 ? who.substring(0, 80) : who}]${clean.isEmpty ? '' : ' ${clean.length > 300 ? clean.substring(0, 300) : clean}'}';
  }

  static String _append(String? notes, String entry) {
    final lines = [...((notes ?? '').trim().isEmpty ? <String>[] : notes!.trim().split('\n')), entry];
    while (lines.join('\n').length > 1000) {
      final i = lines.indexWhere((l) => _historyLine.hasMatch(l));
      if (i < 0 || i == lines.length - 1) break;
      lines.removeAt(i);
    }
    final out = lines.join('\n');
    return out.length > 1000 ? out.substring(out.length - 1000) : out;
  }

  static String? _text(String? v, int max) {
    final t = v?.trim() ?? '';
    return t.isEmpty ? null : (t.length > max ? t.substring(0, max) : t);
  }

  /// The ERP's fiscal year of a voucher date: July to June.
  static String _fiscalYear(DateTime d) {
    final start = d.month >= 7 ? d.year : d.year - 1;
    return '$start-${start + 1}';
  }

  Future<ReceiveFormInfo> receiveInfo(SalesScope scope, PurchaseOrderRow order) => SalesAccess.guard(() async {
    final (warehouses, items, dues) = await (
      _access.q('''SELECT w.id::text AS id, w.name, f.name AS office FROM warehouses w JOIN offices f ON f.id = w."officeId"
                    WHERE w."officeId"::text = ANY(@offices::text[]) ORDER BY (w."officeId"::text = @office) DESC, f.name, w.name''', {'offices': [for (final o in scope.offices) o.id], 'office': order.officeId}),
      _access.q('''SELECT id::text AS id FROM items WHERE id::text = ANY(@ids::text[]) AND tracking::text = 'BATCH' ''', {'ids': [for (final l in order.lines) ?l.itemId]}),
      SupplierPaymentApi(db, userId: userId, query: _tx, now: now).invoices(scope, supplierId: order.supplierId),
    ).wait;
    return (
      warehouses: [for (final w in warehouses) (id: w['id'] as String, name: w['name'] as String, office: w['office'] as String)],
      batchItems: {for (final i in items) i['id'] as String},
      advance: _r2(dues.unapplied[order.supplierId] ?? 0),
    );
  });

  /// The ERP's batch code: BAT-RM00518-261221-01.
  static String batchCode(String itemCode, DateTime date, int seq) => TransferRequestApi.batchCode(itemCode, date, seq);

  /// An id for a receipt about to be saved.
  Future<String> newId() => SalesAccess.guard(() async => (await _access.q('SELECT gen_random_uuid()::text AS id')).single['id'] as String);

  // ── Approved PO tab ────────────────────────────────────────────────────────

  /// Orders that can still be received: approved or partly received, with something due.
  Future<List<PurchaseOrderRow>> approvedOrders(SalesScope scope, {String search = '', String? officeId, String? supplierId, DateTime? from, DateTime? to}) async => [
        for (final po in await orders.list(scope, search: search, officeId: officeId, supplierId: supplierId, from: from, to: to))
          if ((po.status == 'APPROVED' || po.status == 'PARTIAL_RECEIVED') && po.lines.any((l) => l.outstanding > 0)) po,
      ];

  // ── Received PO tab ────────────────────────────────────────────────────────

  Future<List<GoodsReceipt>> list(SalesScope scope, {String search = '', String? officeId, String? supplierId, DateTime? from, DateTime? to, String? type, String? itemType}) => SalesAccess.guard(() async {
    final rows = await _access.q(
      '''
      SELECT g.id::text AS id, g.number, g."receiveDate"::text AS date, g."orderId"::text AS "orderId", o.number AS "orderNumber", o."orderDate"::text AS "orderDate",
             (o."createdAt" = g."createdAt" OR o.number LIKE 'DIR-%') AS direct, g."supplierId"::text AS "supplierId", s.name AS supplier,
             g."officeId"::text AS "officeId", f.name AS office, g."warehouseId"::text AS "warehouseId", w.name AS warehouse, g."challanNumber", g."challanDate"::text AS "challanDate",
             g."gatePassNumber", g."vatChallanNumber", g."supplierInvoiceNumber", g.remarks, g.status::text AS status, g."totalAmount"::float8 AS total, g."receivedBy", o."paymentTerms",
             COALESCE((SELECT SUM(r."totalAmount") FROM purchase_returns r WHERE r."receiptId" = g.id AND r.status::text <> 'CANCELLED'), 0)::float8 AS returned
        FROM goods_receipts g JOIN purchase_orders o ON o.id = g."orderId" JOIN suppliers s ON s.id = g."supplierId" JOIN offices f ON f.id = g."officeId"
        LEFT JOIN warehouses w ON w.id = g."warehouseId"
       WHERE g."businessUnitId" = @unit::uuid AND g."officeId"::text = ANY(@offices::text[])
             ${officeId == null ? '' : 'AND g."officeId" = @office::uuid'} ${supplierId == null ? '' : 'AND g."supplierId" = @supplier::uuid'}
             ${from == null ? '' : 'AND g."receiveDate" >= @from::date'} ${to == null ? '' : 'AND g."receiveDate" <= @to::date'}
       ORDER BY g."receiveDate" DESC, g."createdAt" DESC LIMIT 1000''',
      {'unit': scope.unit.id, 'offices': [for (final o in scope.offices) o.id], 'office': officeId, 'supplier': supplierId, 'from': from == null ? null : salesDay(from), 'to': to == null ? null : salesDay(to)},
    );
    if (rows.isEmpty) return const [];
    final ids = [for (final r in rows) r['id'] as String];
    final lines = await _access.q(
      '''SELECT l."receiptId"::text AS g, l."itemId"::text AS item, l."itemCode" AS code, l."itemName" AS name, l.uom, l."orderedQty"::float8 AS ordered, l."receivedQty"::float8 AS received,
                l."acceptedQty"::float8 AS accepted, l."rejectedQty"::float8 AS rejected, l."unitPrice"::float8 AS rate, l."lineTotal"::float8 AS total, l.remarks, i."itemType" AS "itemType",
                ol."vatPercent"::float8 AS vat, ol."unitPrice"::float8 AS price, ol."discountPercent"::float8 AS disc
           FROM goods_receipt_lines l JOIN goods_receipts gg ON gg.id = l."receiptId" LEFT JOIN items i ON i.id = l."itemId"
           LEFT JOIN LATERAL (SELECT x."vatPercent", x."unitPrice", x."discountPercent" FROM purchase_order_lines x
                               WHERE x."orderId" = gg."orderId" AND (x."itemId" = l."itemId" OR (l."itemId" IS NULL AND x."itemCode" = l."itemCode")) ORDER BY x."lineNo" LIMIT 1) ol ON true
          WHERE l."receiptId"::text = ANY(@ids::text[]) ORDER BY l."lineNo"''',
      {'ids': ids},
    );
    final pending = await _pending([for (final r in rows) r['supplierId'] as String]);
    final term = search.trim().toLowerCase();
    final out = <GoodsReceipt>[];
    for (final r in rows) {
      final own = [for (final l in lines) if (l['g'] == r['id']) l];
      if (itemType != null && !own.any((l) => ((l['itemType'] as String?) ?? 'Inventory Item') == itemType)) continue;
      final direct = r['direct'] as bool;
      if (type == 'PO' && direct || type == 'Direct' && !direct) continue;
      final notes = ((r['remarks'] as String?) ?? '').split('\n');
      final g = GoodsReceipt(
        id: r['id'] as String,
        number: r['number'] as String,
        date: DateTime.parse(r['date'] as String),
        orderId: r['orderId'] as String,
        orderNumber: r['orderNumber'] as String,
        orderDate: DateTime.parse(r['orderDate'] as String),
        direct: direct,
        supplierId: r['supplierId'] as String,
        supplier: r['supplier'] as String,
        officeId: r['officeId'] as String,
        office: r['office'] as String,
        warehouseId: r['warehouseId'] as String?,
        warehouse: r['warehouse'] as String?,
        challanNumber: r['challanNumber'] as String?,
        challanDate: r['challanDate'] == null ? null : DateTime.parse(r['challanDate'] as String),
        gatePass: r['gatePassNumber'] as String?,
        vatChallan: r['vatChallanNumber'] as String?,
        supplierInvoice: r['supplierInvoiceNumber'] as String?,
        remarks: [for (final l in notes) if (l.trim().isNotEmpty && !_historyLine.hasMatch(l)) l].join('\n'),
        history: [
          for (final l in notes)
            if (_historyLine.firstMatch(l) case final m?) (action: m.group(2)!, by: m.group(3)!.trim(), at: DateTime.tryParse(m.group(1)!)?.toLocal() ?? DateTime.now(), comment: m.group(4)),
        ],
        status: r['status'] as String,
        returned: (r['returned'] as num).toDouble(),
        total: (r['total'] as num).toDouble(),
        // The VAT inside the accepted amount, at each order line's VAT %.
        vat: _r2(own.fold(0.0, (s, l) {
          final v = ((l['vat'] as num?) ?? 0).toDouble();
          return s + (v > 0 ? (l['total'] as num).toDouble() * v / (100 + v) : 0);
        })),
        pending: pending[r['id']] ?? 0,
        receivedBy: (r['receivedBy'] as String).trim(),
        paymentTerms: r['paymentTerms'] as String?,
        itemType: {for (final l in own) ?l['itemType'] as String?}.join(', '),
        lines: [
          for (final l in own)
            ReceiptLine(
              itemId: l['item'] as String?,
              code: l['code'] as String,
              name: l['name'] as String,
              uom: l['uom'] as String,
              ordered: (l['ordered'] as num).toDouble(),
              received: (l['received'] as num).toDouble(),
              accepted: (l['accepted'] as num).toDouble(),
              rejected: (l['rejected'] as num).toDouble(),
              rate: (l['rate'] as num).toDouble(),
              total: (l['total'] as num).toDouble(),
              remarks: l['remarks'] as String?,
              // Free goods have no price, whatever the order line costs.
              unitPrice: (((l['ordered'] as num) == 0 ? null : l['price'] as num?) ?? (l['rate'] as num)).toDouble(),
              discountPercent: ((l['disc'] as num?) ?? 0).toDouble(),
              vatPercent: ((l['vat'] as num?) ?? 0).toDouble(),
            ),
        ],
      );
      if (term.isNotEmpty &&
          ![g.number, g.orderNumber, g.supplier, g.office, g.challanNumber ?? '', g.vatChallan ?? '', g.supplierInvoice ?? '', g.receivedBy].any((v) => v.toLowerCase().contains(term))) {
        continue;
      }
      out.add(g);
    }
    return out;
  });

  /// What is still unpaid on each receipt of these suppliers — the ERP's listSupplierInvoices:
  /// payments and returns go to their own receipt or bill first, the rest of each supplier's
  /// credit to the oldest open documents.
  Future<Map<String, double>> _pending(List<String> supplierIds) async {
    final p = {'s': supplierIds.toSet().toList()};
    final receipts = await _access.q(
      '''SELECT g.id::text AS id, g."supplierId"::text AS s, g."receiveDate"::text AS d, g."totalAmount"::float8 AS amount
           FROM goods_receipts g WHERE g."supplierId"::text = ANY(@s::text[]) AND g.status::text IN ('RECEIVED', 'INSPECTED')''',
      p,
    );
    final returns = await _access.q('''SELECT "supplierId"::text AS s, "receiptId"::text AS r, "totalAmount"::float8 AS amount FROM purchase_returns WHERE "supplierId"::text = ANY(@s::text[]) AND status::text = 'COMPLETED' ''', p);
    final bills = await _access.q(
      '''SELECT id::text AS id, "supplierId"::text AS s, "billDate"::text AS d, amount::float8 AS amount, "receiptId"::text AS r, status::text AS status FROM supplier_bills WHERE "supplierId"::text = ANY(@s::text[])''',
      p,
    );
    final payments = await _access.q(
      '''SELECT "supplierId"::text AS s, amount::float8 AS amount, "receiptId"::text AS r, "billId"::text AS b FROM supplier_payments WHERE "supplierId"::text = ANY(@s::text[]) AND status::text = 'PAID' ''',
      p,
    );
    final returnedBy = <String, double>{};
    for (final r in returns) {
      if (r['r'] != null) returnedBy[r['r'] as String] = (returnedBy[r['r']] ?? 0) + (r['amount'] as num).toDouble();
    }
    final docs = <({String key, String supplier, String date, double amount})>[
      for (final g in receipts) (key: 'R:${g['id']}', supplier: g['s'] as String, date: g['d'] as String, amount: math.max(0, (g['amount'] as num).toDouble() - (returnedBy[g['id']] ?? 0))),
      for (final b in bills)
        if (b['r'] == null && b['status'] != 'CANCELLED') (key: 'B:${b['id']}', supplier: b['s'] as String, date: b['d'] as String, amount: (b['amount'] as num).toDouble()),
    ];
    final receiptOfBill = {for (final b in bills) if (b['r'] != null) b['id'] as String: b['r'] as String};
    final credits = [
      for (final pay in payments)
        (
          supplier: pay['s'] as String,
          amount: (pay['amount'] as num).toDouble(),
          key: pay['r'] != null ? 'R:${pay['r']}' : (pay['b'] != null ? (receiptOfBill.containsKey(pay['b']) ? 'R:${receiptOfBill[pay['b']]}' : 'B:${pay['b']}') : null),
        ),
      for (final r in returns)
        if (r['r'] == null) (supplier: r['s'] as String, amount: (r['amount'] as num).toDouble(), key: null),
    ];
    final amount = {for (final d in docs) d.key: d.amount};
    final paid = {for (final d in docs) d.key: 0.0};
    final pool = <String, double>{};
    double open(String key) => math.max(0, (amount[key] ?? 0) - (paid[key] ?? 0));
    for (final c in credits) {
      if (c.key != null && amount.containsKey(c.key)) {
        final applied = math.min(c.amount, open(c.key!));
        paid[c.key!] = paid[c.key!]! + applied;
        if (c.amount > applied) pool[c.supplier] = (pool[c.supplier] ?? 0) + c.amount - applied;
      } else {
        pool[c.supplier] = (pool[c.supplier] ?? 0) + c.amount;
      }
    }
    for (final d in [...docs]..sort((a, b) => a.date.compareTo(b.date) != 0 ? a.date.compareTo(b.date) : a.key.compareTo(b.key))) {
      final available = pool[d.supplier] ?? 0;
      if (available <= 0) continue;
      final applied = math.min(available, open(d.key));
      paid[d.key] = paid[d.key]! + applied;
      pool[d.supplier] = available - applied;
    }
    return {for (final d in docs) if (d.key.startsWith('R:')) d.key.substring(2): _r2(open(d.key))};
  }

  // ── Receive ────────────────────────────────────────────────────────────────

  /// Receives goods against an approved order. Returns the receipt's number and status.
  Future<({String id, String number, String status})> receive(SalesScope scope, String orderId, ReceiveInput input) => SalesAccess.guard(() async {
    if (!scope.may('create')) throw SalesException('You do not have permission to receive goods. Ask your administrator for it.');
    return _inTx((raw) async {
      // Saved already by a try whose answer was lost: it is not booked twice.
      if (input.id != null) {
        final done = (await _filtered(raw)('SELECT number, status::text AS status FROM goods_receipts WHERE id = @id::uuid', {'id': input.id})).firstOrNull;
        if (done != null) return (id: input.id!, number: done['number'] as String, status: done['status'] as String);
      }
      return _receive(_filtered(raw), scope, orderId, input);
    });
  });

  /// Direct Receive: an order is made for what arrives (approved at once, as the ERP does)
  /// and received in the same step. [order] carries the place, supplier and lines.
  Future<({String id, String number, String status, String order})> directReceive(SalesScope scope, PoInput order, ReceiveInput input) => SalesAccess.guard(() async {
    if (!scope.may('create')) throw SalesException('You do not have permission to receive goods. Ask your administrator for it.');
    if (order.warehouseId.isEmpty) throw SalesException('Warehouse is required.');
    if (order.supplierId.isEmpty) throw SalesException('Select a supplier.');
    if (order.lines.isEmpty) throw SalesException('Add at least one item to receive.');
    final invalid = PurchaseOrderApi.validate(order);
    if (invalid != null) throw SalesException(invalid);
    return _inTx((raw) async {
      final t = _filtered(raw);
      final po = await PurchaseOrderApi(db, userId: userId, query: t, now: now).insertOrder(t, scope, order, autoApprove: true, deliveryDefault: 'FOB Destination');
      final lines = await t('SELECT id::text AS id, quantity::float8 AS q FROM purchase_order_lines WHERE "orderId" = @o::uuid ORDER BY "lineNo"', {'o': po.id});
      final g = await _receive(t, scope, po.id, ReceiveInput(
        id: input.id,
        date: input.date,
        challanNumber: input.challanNumber,
        challanDate: input.challanDate,
        shipmentDocument: input.shipmentDocument,
        gatePass: input.gatePass,
        vatChallan: input.vatChallan,
        supplierInvoice: input.supplierInvoice,
        remarks: input.remarks,
        labour: input.labour,
        delivery: input.delivery,
        other: input.other,
        lines: [for (final (i, l) in lines.indexed) ReceiveLine(orderLineId: l['id'] as String, received: (l['q'] as num).toDouble(), remarks: order.lines[i].remarks)],
      ));
      return (id: g.id, number: g.number, status: g.status, order: po.number);
    });
  });

  /// Books a receipt against an order: a new one, or [existing] again after Edit Receipt took
  /// its old quantities out (it keeps its number and status).
  Future<({String id, String number, String status})> _receive(Query t, SalesScope scope, String orderId, ReceiveInput input, {({String id, String number, String status, String? remarks, String? warehouse})? existing}) async {
    final order = (await t(
      '''SELECT o.id::text AS id, o.number, o.status::text AS status, o."officeId"::text AS office, o."warehouseId"::text AS warehouse, o."supplierId"::text AS supplier, o."orderDate"::text AS date, o."paymentTerms" AS terms
           FROM purchase_orders o WHERE o.id = @id::uuid AND o."businessUnitId" = @unit::uuid''',
      {'id': orderId, 'unit': scope.unit.id},
    ))
        .firstOrNull;
    if (order == null) throw SalesException('The purchase order does not exist.');
    if (!scope.canSeeOffice(order['office'] as String)) throw SalesException('The purchase order does not exist.');
    final status = order['status'] as String;
    if (!(status == 'APPROVED' || status == 'PARTIAL_RECEIVED')) {
      throw SalesException('Order ${order['number']} is ${status.toLowerCase().replaceFirst('_', ' ')}; only approved orders can be received.');
    }
    // Goods often come into another warehouse than the order names; an edited receipt stays in its own.
    final whId = existing?.warehouse ?? input.warehouseId ?? order['warehouse'] as String?;
    final wh = whId == null
        ? null
        : (await t('SELECT w.id::text AS id, w."officeId"::text AS office, f.name AS "officeName", f."businessUnitId"::text AS unit FROM warehouses w JOIN offices f ON f.id = w."officeId" WHERE w.id = @id::uuid', {'id': whId})).firstOrNull;
    if (wh == null) throw SalesException('Select the warehouse the goods are received into or returned from.');
    if (wh['office'] != order['office'] && (wh['unit'] != scope.unit.id || !scope.canSeeOffice(wh['office'] as String))) throw SalesException('You cannot receive goods into that warehouse.');
    final active = [for (final l in input.lines) if (l.received > 0) l];
    if (active.isEmpty) throw SalesException('Enter a received quantity for at least one item.');
    await t('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@k))', {'k': 'stock:${wh['id']}'});

    final orderLines = {
      for (final l in await t(
        '''SELECT id::text AS id, "itemId"::text AS item, "itemCode" AS code, "itemName" AS name, uom, quantity::float8 AS qty, "receivedQuantity"::float8 AS received, "lineTotal"::float8 AS total
             FROM purchase_order_lines WHERE "orderId" = @o::uuid''',
        {'o': orderId},
      ))
        l['id'] as String: l,
    };
    // Receipts still waiting for approval count against what is left to receive.
    final pendingByItem = {
      for (final r in await t(
        '''SELECT l."itemId"::text AS item, SUM(l."acceptedQty")::float8 AS q FROM goods_receipt_lines l JOIN goods_receipts g ON g.id = l."receiptId"
            WHERE g."orderId" = @o::uuid AND g.status::text = 'DRAFT' AND g.id::text <> @ex AND l."itemId" IS NOT NULL AND l."orderedQty" > 0 GROUP BY 1''',
        {'o': orderId, 'ex': existing?.id ?? ''},
      ))
        r['item'] as String: (r['q'] as num).toDouble(),
    };
    final used = <String>{};
    final lines = <Map<String, Object?>>[];
    for (final (i, it) in active.indexed) {
      final line = orderLines[it.orderLineId];
      if (line == null || !used.add(it.orderLineId)) throw SalesException('Line ${i + 1} is not on order ${order['number']}.');
      final name = line['name'] as String;
      final received = round3(it.received), rejected = round3(it.rejected);
      final item = line['item'] as String?;
      final pendingQty = item == null ? 0.0 : (pendingByItem.remove(item) ?? 0.0);
      final outstanding = round3((line['qty'] as num).toDouble() - (line['received'] as num).toDouble() - pendingQty);
      if (rejected < 0 || rejected > received) throw SalesException('$name: rejected quantity cannot exceed the received quantity.');
      final accepted = round3(received - rejected);
      if (accepted > outstanding + 1e-9) throw SalesException('$name: only ${_fmt(outstanding)} is still due on the order, ${_fmt(accepted)} was entered.');
      if (it.free < 0) throw SalesException('$name: free quantity cannot be negative.');
      if (it.batches.isNotEmpty) {
        final held = round3(it.batches.fold(0.0, (s, b) => s + b.qty));
        if (it.batches.any((b) => b.code.trim().isEmpty || !(b.qty > 0) && accepted > 0)) throw SalesException('$name: every batch needs a code and a quantity.');
        if ((held - accepted).abs() > 1e-6) throw SalesException('$name: the batches hold ${_fmt(held)}, but ${_fmt(accepted)} is accepted.');
        if (batchRemark(it.batches)!.length > 480) throw SalesException('$name: too many batches for one line.');
      }
      final qty = (line['qty'] as num).toDouble();
      final rate = qty > 0 ? _r2((line['total'] as num).toDouble() / qty) : 0.0;
      lines.add({
        'orderLine': it.orderLineId,
        'no': i + 1,
        'item': item,
        'code': line['code'],
        'name': name,
        'uom': line['uom'],
        'ordered': qty,
        'received': received,
        'accepted': accepted,
        'rejected': rejected,
        'rate': rate,
        // Only accepted goods are owed to the supplier.
        'total': _r2(accepted * rate),
        'remarks': _text([?batchRemark(it.batches), if ((it.remarks ?? '').trim().isNotEmpty) it.remarks!.trim()].join(' | '), 500),
      });
    }
    // Free goods are lines of their own at rate 0, after all others: they enter the stock and
    // bring the item's average cost down, and take nothing of the order.
    for (final it in active) {
      final free = round3(it.free);
      if (!(free > 0)) continue;
      final line = orderLines[it.orderLineId]!;
      lines.add({
        'orderLine': null,
        'no': lines.length + 1,
        'item': line['item'],
        'code': line['code'],
        'name': line['name'],
        'uom': line['uom'],
        'ordered': 0.0,
        'received': free,
        'accepted': free,
        'rejected': 0.0,
        'rate': 0.0,
        'total': 0.0,
        'remarks': [if (it.batches.isNotEmpty) batchRemark([it.batches.first])!, freeItemNote].join(' | '),
      });
    }

    var number = existing?.number ?? '';
    if (existing == null) {
      final code = officeSerialCode(wh['officeName'] as String);
      final yy = (input.date.year % 100).toString().padLeft(2, '0'), mm = input.date.month.toString().padLeft(2, '0');
      do {
        final seq = (await t(
          '''INSERT INTO document_sequences ("businessUnitId", "docType", year, "lastNumber", "updatedAt") VALUES (@unit::uuid, @type, @period, 1, now())
             ON CONFLICT ("businessUnitId", "docType", year) DO UPDATE SET "lastNumber" = document_sequences."lastNumber" + 1, "updatedAt" = now() RETURNING "lastNumber"''',
          {'unit': scope.unit.id, 'type': 'GOODS_RECEIPT_$code', 'period': input.date.year * 100 + input.date.month},
        ))
            .single['lastNumber'] as int;
        number = 'GRN-$code$yy$mm${seq.toString().padLeft(5, '0')}';
      } while ((await t('SELECT 1 FROM goods_receipts WHERE "businessUnitId" = @unit::uuid AND number = @n', {'unit': scope.unit.id, 'n': number})).isNotEmpty);
    }

    // Labour, delivery and other charges are owed with the goods, so they join the receipt's amount.
    final totalAmount = _r2(lines.fold(0.0, (s, l) => s + (l['total'] as double)) + input.charges);
    final bool needsApproval;
    if (existing != null) {
      needsApproval = existing.status == 'DRAFT';
    } else {
      final pipeline = (await loadPipelines(t, [feature]))[feature];
      needsApproval = pipeline != null && pipeline.plan(amount: totalAmount, businessUnitId: scope.unit.id).isNotEmpty;
    }
    if (needsApproval && lines.any((l) => l['orderLine'] == null)) {
      throw SalesException('Goods receipts wait for approval here, and the ERP cannot approve one with free items. Take the free quantity off and bring it in with Direct Receive.');
    }
    if (input.vds > totalAmount + 0.005) throw SalesException('The VDS amount is more than the receipt.');
    final by = await _userName(t);
    final challan = _text(input.challanNumber.trim().isNotEmpty ? input.challanNumber : input.shipmentDocument, 100);
    final shipment = input.shipmentDocument.trim();
    String n(double v) => v > 0 ? (v == v.roundToDouble() ? v.toInt().toString() : _r2(v).toString()) : '0';
    final body = [
      input.remarks.trim(),
      if (input.challanNumber.trim().isNotEmpty && shipment.isNotEmpty && shipment != input.challanNumber.trim()) 'Shipment Doc: $shipment',
      if (input.charges > 0) 'Charges: Labour ${n(input.labour)}, Delivery ${n(input.delivery)}, Other ${n(input.other)}',
      if (input.paymentType != null && input.paymentType != GoodsReceipt.paymentTypeOf(order['terms'] as String?)) 'Payment Type: ${input.paymentType}',
      if (input.vds > 0) 'VDS: ${n(input.vds)}',
    ].where((s) => s.isNotEmpty).join(' | ');
    final values = {
      'unit': scope.unit.id,
      'office': wh['office'],
      'wh': wh['id'],
      'order': orderId,
      'supplier': order['supplier'],
      'number': number,
      'challan': challan,
      'challanDate': input.challanDate == null ? null : salesDay(input.challanDate!),
      'date': salesDay(input.date),
      'gate': _text(input.gatePass, 100),
      'invoice': _text(input.supplierInvoice, 100),
      'vat': _text(input.vatChallan, 100),
      'status': needsApproval ? 'DRAFT' : 'RECEIVED',
      'rq': round3(lines.fold(0.0, (s, l) => s + (l['received'] as double))),
      'aq': round3(lines.fold(0.0, (s, l) => s + (l['accepted'] as double))),
      'jq': round3(lines.fold(0.0, (s, l) => s + (l['rejected'] as double))),
      'total': totalAmount,
      'by': by.length > 150 ? by.substring(0, 150) : by,
    };
    final String id;
    if (existing == null) {
      id = (await t(
        '''INSERT INTO goods_receipts (id, "businessUnitId", "officeId", "warehouseId", "orderId", "supplierId", number, "challanNumber", "challanDate", "receiveDate", "gatePassNumber",
                  "supplierInvoiceNumber", "vatChallanNumber", status, "totalReceivedQty", "totalAcceptedQty", "totalRejectedQty", "totalAmount", remarks, "receivedBy", "updatedAt")
           VALUES (COALESCE(@newId::uuid, gen_random_uuid()), @unit::uuid, @office::uuid, @wh::uuid, @order::uuid, @supplier::uuid, @number, @challan, @challanDate::date, @date::date, @gate,
                  @invoice, @vat, @status::"GoodsReceiptStatus", @rq, @aq, @jq, @total, @remarks, @by, now())
           RETURNING id::text AS id''',
        {...values, 'newId': input.id, 'remarks': _text(body, 1000)},
      ))
          .single['id'] as String;
    } else {
      id = existing.id;
      final history = [for (final l in (existing.remarks ?? '').split('\n')) if (_historyLine.hasMatch(l)) l];
      await t(
        '''UPDATE goods_receipts SET "challanNumber" = @challan, "challanDate" = @challanDate::date, "receiveDate" = @date::date, "gatePassNumber" = @gate,
                  "supplierInvoiceNumber" = @invoice, "vatChallanNumber" = @vat, "totalReceivedQty" = @rq, "totalAcceptedQty" = @aq, "totalRejectedQty" = @jq,
                  "totalAmount" = @total, remarks = @remarks, "updatedAt" = now()
            WHERE id = @id::uuid''',
        {...values, 'id': id, 'remarks': _append([?_text(body, 600), ...history].join('\n'), _entry('EDITED', by))},
      );
    }
    for (final l in lines) {
      await t(
        '''INSERT INTO goods_receipt_lines (id, "receiptId", "lineNo", "itemId", "itemCode", "itemName", uom, "orderedQty", "receivedQty", "acceptedQty", "rejectedQty", "unitPrice", "lineTotal", remarks)
           VALUES (gen_random_uuid(), @g::uuid, @no, @item::uuid, @code, @name, @uom, @ordered, @received, @accepted, @rejected, @rate, @total, @remarks)''',
        {...l, 'g': id},
      );
    }
    if (needsApproval) return (id: id, number: number, status: 'DRAFT');

    await _absorbCost(t, scope.unit.id, [for (final l in lines) (item: l['item'] as String?, qty: l['accepted'] as double, cost: l['rate'] as double)]);
    final byItem = <String, double>{};
    for (final l in lines) {
      if (l['item'] != null && (l['accepted'] as double) > 0) byItem[l['item'] as String] = (byItem[l['item']] ?? 0) + (l['accepted'] as double);
    }
    for (final e in byItem.entries) {
      await t(
        '''INSERT INTO stock_entries (id, "businessUnitId", "warehouseId", "itemId", qty, source, "sourceId", "postingDate", remarks, "createdBy")
           VALUES (gen_random_uuid(), @unit::uuid, @wh::uuid, @item::uuid, @qty, 'PURCHASE_RECEIPT', @g::uuid, @date::date, @remarks, @by)''',
        {'unit': scope.unit.id, 'wh': wh['id'], 'item': e.key, 'qty': round3(e.value), 'g': id, 'date': salesDay(input.date), 'remarks': 'Goods receipt $number', 'by': by.length > 100 ? by.substring(0, 100) : by},
      );
    }
    for (final l in lines) {
      if (l['orderLine'] != null && (l['accepted'] as double) > 0) {
        await t('UPDATE purchase_order_lines SET "receivedQuantity" = "receivedQuantity" + @q WHERE id = @id::uuid', {'q': l['accepted'], 'id': l['orderLine']});
      }
    }
    await _orderStatus(t, orderId);
    if (totalAmount > 0) await t('UPDATE suppliers SET balance = balance + @a, "updatedAt" = now() WHERE id = @id::uuid', {'a': totalAmount, 'id': order['supplier']});
    return (id: id, number: number, status: 'RECEIVED');
  }

  static String _fmt(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  /// The ERP's receivingStatus, from the order's lines.
  Future<void> _orderStatus(Query t, String orderId) async {
    final o = (await t('SELECT status::text AS s FROM purchase_orders WHERE id = @id::uuid', {'id': orderId})).single['s'] as String;
    if (o == 'CLOSED' || o == 'CANCELLED') return;
    final lines = await t('SELECT quantity::float8 AS q, "receivedQuantity"::float8 AS r FROM purchase_order_lines WHERE "orderId" = @id::uuid', {'id': orderId});
    final any = lines.any((l) => (l['r'] as num) > 0);
    final to = !any ? 'APPROVED' : (lines.every((l) => (l['r'] as num) + 1e-9 >= (l['q'] as num)) ? 'RECEIVED' : 'PARTIAL_RECEIVED');
    await t('UPDATE purchase_orders SET status = @s::"PurchaseOrderStatus", "updatedAt" = now() WHERE id = @id::uuid', {'s': to, 'id': orderId});
  }

  /// The ERP's absorbInflowCost: the item's purchase price becomes the moving weighted average of
  /// the stock on hand (all warehouses of the unit) and this inflow. Run before the stock is written.
  /// With [release] it is releaseInflowCost: the inflow leaves the average again.
  Future<void> _absorbCost(Query t, String unit, List<({String? item, double qty, double cost})> inflows, {bool release = false}) async {
    final byItem = <String, ({double qty, double value})>{};
    for (final f in inflows) {
      if (f.item == null || !(f.qty > 0) || !(f.cost >= 0)) continue;
      final c = byItem[f.item!] ?? (qty: 0.0, value: 0.0);
      byItem[f.item!] = (qty: c.qty + f.qty, value: c.value + f.qty * f.cost);
    }
    if (byItem.isEmpty) return;
    final ids = byItem.keys.toList();
    final items = await t('SELECT id::text AS id, "purchasePrice"::float8 AS price FROM items WHERE id::text = ANY(@ids::text[])', {'ids': ids});
    final stock = {
      for (final s in await t('SELECT "itemId"::text AS id, SUM(qty)::float8 AS q FROM stock_entries WHERE "businessUnitId" = @unit::uuid AND "itemId"::text = ANY(@ids::text[]) GROUP BY 1', {'unit': unit, 'ids': ids}))
        s['id'] as String: (s['q'] as num).toDouble(),
    };
    for (final it in items) {
      final id = it['id'] as String, inflow = byItem[id]!;
      final price = (it['price'] as num?)?.toDouble();
      double? cost;
      if (release) {
        if (price == null) continue;
        final onHand = stock[id] ?? 0, rest = onHand - inflow.qty;
        if (!(rest > 1e-9)) continue;
        cost = (onHand * price - inflow.value) / rest;
        if (!(cost >= 0)) continue;
      } else {
        final before = math.max(0.0, stock[id] ?? 0);
        cost = before > 0 && price != null ? (before * price + inflow.value) / (before + inflow.qty) : inflow.value / inflow.qty;
      }
      await t('UPDATE items SET "purchasePrice" = @p, "updatedAt" = now() WHERE id = @id::uuid', {'p': _r2(cost), 'id': id});
    }
  }

  // ── Received PO actions ────────────────────────────────────────────────────

  Future<Map<String, dynamic>> _receipt(Query t, SalesScope scope, String id) async {
    final g = (await t(
      '''SELECT g.status::text AS status, g.remarks, g."warehouseId"::text AS warehouse, g."orderId"::text AS "order", g."supplierId"::text AS supplier, g."officeId"::text AS office,
                g."businessUnitId"::text AS unit, g."totalAmount"::float8 AS total, g.number, o."orderDate"::text AS "orderDate"
           FROM goods_receipts g JOIN purchase_orders o ON o.id = g."orderId" WHERE g.id = @id::uuid AND g."businessUnitId" = @unit::uuid''',
      {'id': id, 'unit': scope.unit.id},
    ))
        .firstOrNull;
    if (g == null || !scope.canSeeOffice(g['office'] as String)) throw SalesException('Goods receipt not found.');
    return g;
  }

  /// Refuses when returns, payments or a bill were made against the receipt (the ERP's cancel rules).
  Future<void> _assertUntouched(Query t, String id, String verb) async {
    Future<int> count(String table) async => (await t('SELECT count(*)::int AS n FROM $table WHERE "receiptId" = @id::uuid AND status::text <> \'CANCELLED\'', {'id': id})).single['n'] as int;
    if (await count('purchase_returns') > 0) throw SalesException('Cancel the returns made against this receipt first.');
    if (await count('supplier_payments') > 0) throw SalesException('Payments have been made against this receipt; it cannot be $verb.');
    if (await count('supplier_bills') > 0) throw SalesException('A supplier bill has been booked for this receipt; cancel the bill first.');
  }

  Future<Map<String, double>> _stock(Query t, String warehouseId, List<String> items) async => {
        for (final s in await t('SELECT "itemId"::text AS item, SUM(qty)::float8 AS q FROM stock_entries WHERE "warehouseId" = @w::uuid AND "itemId"::text = ANY(@ids::text[]) GROUP BY 1', {'w': warehouseId, 'ids': items}))
          s['item'] as String: (s['q'] as num).toDouble(),
      };

  /// Takes a booked receipt out of stock, the item cost, the order and the supplier balance.
  /// With [strict] the goods must still be in the warehouse (Reverse); Edit Receipt checks the
  /// stock after the new quantities are booked instead.
  Future<List<Map<String, dynamic>>> _unbook(Query t, String id, Map<String, dynamic> g, {required bool strict}) async {
    final lines = await t('SELECT "itemId"::text AS item, "itemCode" AS code, "acceptedQty"::float8 AS q, "unitPrice"::float8 AS rate, "orderedQty"::float8 AS ordered FROM goods_receipt_lines WHERE "receiptId" = @id::uuid ORDER BY "lineNo"', {'id': id});
    final wh = g['warehouse'] as String?;
    if (wh != null) {
      await t('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@k))', {'k': 'stock:$wh'});
      await _absorbCost(t, g['unit'] as String, [for (final l in lines) (item: l['item'] as String?, qty: (l['q'] as num).toDouble(), cost: (l['rate'] as num).toDouble())], release: true);
      if (strict) {
        // The goods must still be in the warehouse to take them back out.
        final entries = await t(
          '''SELECT e."itemId"::text AS item, i.name, SUM(e.qty)::float8 AS q FROM stock_entries e JOIN items i ON i.id = e."itemId"
              WHERE e.source::text = 'PURCHASE_RECEIPT' AND e."sourceId" = @id::uuid AND e.qty > 0 GROUP BY 1, 2''',
          {'id': id},
        );
        if (entries.isNotEmpty) {
          final have = await _stock(t, wh, [for (final e in entries) e['item'] as String]);
          for (final e in entries) {
            final need = (e['q'] as num).toDouble(), stock = have[e['item']] ?? 0;
            if (stock + 1e-9 < need) throw SalesException('Not enough stock of ${e['name']} to reverse: ${_fmt(round3(stock))} in the warehouse, ${_fmt(round3(need))} needed.');
          }
        }
      }
      await t('''DELETE FROM stock_entries WHERE source::text = 'PURCHASE_RECEIPT' AND "sourceId" = @id::uuid''', {'id': id});
    }
    final orderId = g['order'] as String;
    final orderLines = await t('SELECT id::text AS id, "itemId"::text AS item, "itemCode" AS code, "receivedQuantity"::float8 AS r FROM purchase_order_lines WHERE "orderId" = @o::uuid ORDER BY "lineNo"', {'o': orderId});
    final receivedNow = {for (final o in orderLines) o['id'] as String: (o['r'] as num).toDouble()};
    final used = <String>{};
    for (final l in lines) {
      if (l['ordered'] == 0) continue; // free goods took nothing of the order
      final line = orderLines.where((o) => !used.contains(o['id']) && (l['item'] != null ? o['item'] == l['item'] : o['code'] == l['code'])).firstOrNull;
      if (line == null) continue;
      used.add(line['id'] as String);
      final back = math.min(receivedNow[line['id']]!, (l['q'] as num).toDouble());
      if (back > 0) await t('UPDATE purchase_order_lines SET "receivedQuantity" = "receivedQuantity" - @q WHERE id = @id::uuid', {'q': back, 'id': line['id']});
    }
    await _orderStatus(t, orderId);
    final total = (g['total'] as num).toDouble();
    if (total > 0) await t('UPDATE suppliers SET balance = balance - @a, "updatedAt" = now() WHERE id = @id::uuid', {'a': total, 'id': g['supplier']});
    return lines;
  }

  /// Reverse (the ERP's cancelGoodsReceipt): stock leaves again, the order reopens and the
  /// supplier balance comes down. Refused after returns, payments or a bill against it.
  Future<void> reverse(SalesScope scope, String id, {String comment = ''}) => SalesAccess.guard(() async {
    if (!scope.may('delete')) throw SalesException('You do not have permission to reverse receipts. Ask your administrator for it.');
    await _inTx((raw) async {
      final t = _filtered(raw);
      final g = await _receipt(t, scope, id);
      final status = g['status'] as String;
      final by = await _userName(t);
      if (status == 'CANCELLED') throw SalesException('The receipt is already cancelled.');
      if (status != 'DRAFT') {
        await _assertUntouched(t, id, 'cancelled');
        await _unbook(t, id, g, strict: true);
      }
      await t('''UPDATE goods_receipts SET status = 'CANCELLED', remarks = @r, "updatedAt" = now() WHERE id = @id::uuid''', {'id': id, 'r': _append(g['remarks'] as String?, _entry('CANCELLED', by, comment))});
    });
  });

  /// Edit Receipt: the order's lines with this receipt's quantities and what each can take.
  Future<({PurchaseOrderRow order, List<EditReceiptLine> lines})> editData(SalesScope scope, GoodsReceipt g) => SalesAccess.guard(() async {
    final order = (await orders.list(scope, from: DateTime(2000))).where((o) => o.id == g.orderId).firstOrNull;
    if (order == null) throw SalesException('The purchase order of ${g.number} is not available.');
    final left = [for (final r in g.lines) if (!r.free) r];
    final free = [for (final r in g.lines) if (r.free) r];
    final out = <EditReceiptLine>[];
    for (final l in order.lines) {
      final mine = left.where((r) => l.itemId != null ? r.itemId == l.itemId : r.code == l.code).firstOrNull;
      if (mine != null) left.remove(mine);
      final accepted = g.status == 'DRAFT' ? 0.0 : (mine?.accepted ?? 0);
      final gift = free.where((r) => l.itemId != null ? r.itemId == l.itemId : r.code == l.code).firstOrNull;
      if (gift != null) free.remove(gift);
      out.add(EditReceiptLine(free: gift?.accepted ?? 0, batches: mine?.batches ?? const [], note: mine?.note ?? '', line: l, received: mine?.received ?? 0, rejected: mine?.rejected ?? 0, due: round3(math.max(0, l.qty - l.received + accepted))));
    }
    return (order: order, lines: out);
  });

  /// Edit Receipt (not in the ERP's screens): the old quantities come out of stock, the order and
  /// the supplier balance, the new ones go in, and the receipt keeps its number. Its journal
  /// voucher follows the new amount and date, and the GL balances with it.
  Future<void> edit(SalesScope scope, String id, ReceiveInput input) => SalesAccess.guard(() async {
    if (!scope.may('edit')) throw SalesException('You do not have permission to edit receipts. Ask your administrator for it.');
    final day = DateTime(input.date.year, input.date.month, input.date.day);
    if (day.isAfter(today)) throw SalesException('The receive date cannot be in the future.');
    await _inTx((raw) async {
      final t = _filtered(raw);
      final g = await _receipt(t, scope, id);
      final status = g['status'] as String;
      if (status == 'CANCELLED') throw SalesException('A cancelled receipt cannot be edited.');
      if (day.isBefore(DateTime.parse(g['orderDate'] as String))) throw SalesException('The receive date cannot be before the order date.');
      await _assertUntouched(t, id, 'edited');
      final booked = status != 'DRAFT';
      final old = booked ? await _unbook(t, id, g, strict: false) : const <Map<String, dynamic>>[];
      await t('DELETE FROM goods_receipt_lines WHERE "receiptId" = @id::uuid', {'id': id});
      await _receive(t, scope, g['order'] as String, input, existing: (id: id, number: g['number'] as String, status: status, remarks: g['remarks'] as String?, warehouse: g['warehouse'] as String?));
      if (!booked) return;

      // Goods taken out by the edit must not already have been used.
      final wh = g['warehouse'] as String?;
      final items = {for (final l in old) ?l['item'] as String?}.toList();
      if (wh != null && items.isNotEmpty) {
        final have = await _stock(t, wh, items);
        for (final item in items) {
          if ((have[item] ?? 0) < -1e-9) {
            final name = (await t('SELECT name FROM items WHERE id = @id::uuid', {'id': item})).single['name'];
            throw SalesException('$name has already been used from the warehouse; its received quantity cannot go that low.');
          }
        }
      }

      // The receipt's journal voucher follows the new amount and date.
      final total = ((await t('SELECT "totalAmount"::float8 AS a FROM goods_receipts WHERE id = @id::uuid', {'id': id})).single['a'] as num).toDouble();
      final jv = (await t('''SELECT id::text AS id, status FROM journal_vouchers WHERE "sourceType" = 'PURCHASE_RECEIPT' AND "sourceId" = @id::uuid''', {'id': id})).firstOrNull;
      if (jv != null) {
        final posted = jv['status'] == 'POSTED';
        final lines = await t('SELECT id::text AS id, "accountId"::text AS account, debit::float8 AS debit, credit::float8 AS credit FROM journal_voucher_lines WHERE "voucherId" = @v::uuid', {'v': jv['id']});
        if (posted) await _applyToAccounts(t, lines, -1);
        final updated = <Map<String, dynamic>>[];
        for (final l in lines) {
          final debit = (l['debit'] as num) > 0 ? total : 0.0, credit = (l['credit'] as num) > 0 ? total : 0.0;
          await t('UPDATE journal_voucher_lines SET debit = @d, credit = @c WHERE id = @id::uuid', {'d': debit, 'c': credit, 'id': l['id']});
          updated.add({...l, 'debit': debit, 'credit': credit});
        }
        if (posted) await _applyToAccounts(t, updated, 1);
        await t(
          '''UPDATE journal_vouchers SET amount = @a, "totalDebit" = @a, "totalCredit" = @a, "transactionDate" = @d::date, "fiscalYear" = @fy, "updatedAt" = now() WHERE id = @id::uuid''',
          {'a': total, 'd': salesDay(day), 'fy': _fiscalYear(day), 'id': jv['id']},
        );
      }
    });
  });

  /// The ERP's applyVoucherLinesToAccounts: posted lines move each GL account's current balance.
  Future<void> _applyToAccounts(Query t, List<Map<String, dynamic>> lines, int direction) async {
    for (final l in lines) {
      if (l['account'] == null) continue;
      final acc = (await t('SELECT "normalBalance"::text AS n FROM accounts WHERE id = @id::uuid', {'id': l['account']})).firstOrNull;
      if (acc == null) continue;
      final debit = (l['debit'] as num).toDouble(), credit = (l['credit'] as num).toDouble();
      final delta = acc['n'] == 'DEBIT' ? debit - credit : credit - debit;
      await t('UPDATE accounts SET "currentBalance" = ROUND(("currentBalance" + @d)::numeric, 2), "updatedAt" = now() WHERE id = @id::uuid', {'d': delta * direction, 'id': l['account']});
    }
  }

  /// Date: moves the receipt, its stock entries and its journal voucher to another day. Not in
  /// the ERP's screens; it keeps the three in step so stock and accounts agree.
  Future<void> changeDate(SalesScope scope, String id, DateTime date) => SalesAccess.guard(() async {
    if (!scope.may('edit')) throw SalesException('You do not have permission to edit receipts. Ask your administrator for it.');
    final day = DateTime(date.year, date.month, date.day);
    if (day.isAfter(today)) throw SalesException('The receive date cannot be in the future.');
    await _inTx((raw) async {
      final t = _filtered(raw);
      final g = await _receipt(t, scope, id);
      if (g['status'] == 'CANCELLED') throw SalesException('A cancelled receipt cannot be changed.');
      if (day.isBefore(DateTime.parse(g['orderDate'] as String))) throw SalesException('The receive date cannot be before the order date.');
      final by = await _userName(t);
      await t('UPDATE goods_receipts SET "receiveDate" = @d::date, remarks = @r, "updatedAt" = now() WHERE id = @id::uuid', {'id': id, 'd': salesDay(day), 'r': _append(g['remarks'] as String?, _entry('DATE_CHANGED', by, salesDay(day)))});
      await t('''UPDATE stock_entries SET "postingDate" = @d::date WHERE source::text = 'PURCHASE_RECEIPT' AND "sourceId" = @id::uuid''', {'id': id, 'd': salesDay(day)});
      await t(
        '''UPDATE journal_vouchers SET "transactionDate" = @d::date, "fiscalYear" = @fy, "updatedAt" = now() WHERE "sourceType" = 'PURCHASE_RECEIPT' AND "sourceId" = @id::uuid''',
        {'id': id, 'd': salesDay(day), 'fy': _fiscalYear(day)},
      );
    });
  });

  /// Sales orders for "Create From Sales Order" on Direct Receive, with their prices.
  Future<List<({String id, String number, String customer, String officeId, List<({String? itemId, String code, String name, String uom, double qty, double rate, double vat})> lines})>> salesOrders(SalesScope scope) =>
      SalesAccess.guard(() async {
    final p = {'unit': scope.unit.id, 'offices': [for (final o in scope.offices) o.id]};
    final orders = await _access.q(
      '''SELECT s.id::text AS id, s.number, c.name AS customer, s."officeId"::text AS office FROM sales_orders s JOIN customers c ON c.id = s."customerId"
          WHERE s."businessUnitId" = @unit::uuid AND s.status::text <> 'CANCELLED' AND s."officeId"::text = ANY(@offices::text[]) ORDER BY s."orderDate" DESC LIMIT 60''',
      p,
    );
    final lines = orders.isEmpty
        ? const <Map<String, dynamic>>[]
        : await _access.q(
            '''SELECT l."orderId"::text AS o, l."itemId"::text AS item, i.code, i.name, COALESCE(l.uom, i.uom) AS uom, l.qty::float8 AS qty, l."unitPrice"::float8 AS rate, l."vatPercent"::float8 AS vat
                 FROM sales_order_lines l JOIN items i ON i.id = l."itemId" WHERE l."orderId"::text = ANY(@ids::text[]) ORDER BY l."lineNo"''',
            {'ids': [for (final o in orders) o['id'] as String]},
          );
    return [
      for (final o in orders)
        (
          id: o['id'] as String,
          number: o['number'] as String,
          customer: o['customer'] as String,
          officeId: o['office'] as String,
          lines: [
            for (final l in lines)
              if (l['o'] == o['id'])
                (itemId: l['item'] as String?, code: l['code'] as String, name: l['name'] as String, uom: l['uom'] as String? ?? 'PCS', qty: (l['qty'] as num).toDouble(), rate: (l['rate'] as num).toDouble(), vat: ((l['vat'] as num?) ?? 0).toDouble()),
          ],
        ),
    ];
  });

  /// Item types for the Received PO filter.
  Future<List<String>> itemTypes(SalesScope scope) => SalesAccess.guard(() async => [
        for (final r in await _access.q('SELECT DISTINCT "itemType" AS t FROM items WHERE "businessUnitId" = @unit::uuid AND "itemType" IS NOT NULL ORDER BY 1', {'unit': scope.unit.id})) r['t'] as String,
      ]);
}
