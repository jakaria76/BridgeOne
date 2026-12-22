import 'dart:math' as math;

import '../approvals/approval_engine.dart';
import '../core/database.dart';
import '../rtm/order_api.dart' show officeSerialCode;
import '../sales/sales_access.dart';
import '../sales/sales_pricing.dart' show salesDay, round3;
import 'receive_api.dart';

export 'receive_api.dart';

double _r2(double v) => (v * 100).roundToDouble() / 100;

/// A line of a receipt as the return screens show it: what was accepted, already returned and is left.
class ReturnableLine {
  const ReturnableLine({required this.line, required this.returned, required this.left});
  final ReceiptLine line;
  final double returned, left;
}

/// A receipt on the Received List, with what can still go back to the supplier.
class ReturnableReceipt {
  const ReturnableReceipt({required this.receipt, required this.lines, required this.returnedValue, required this.returns});
  final GoodsReceipt receipt;
  final List<ReturnableLine> lines;

  /// Value of the returns made against the receipt (not cancelled), and how many there are.
  final double returnedValue;
  final int returns;
  bool get anyLeft => lines.any((l) => l.left > 0);
  bool get untouched => returns == 0;
}

class ReturnLine {
  const ReturnLine({this.itemId, required this.code, required this.name, required this.uom, required this.qty, required this.rate, required this.amount, this.reason});
  final String? itemId, reason;
  final String code, name, uom;
  final double qty, rate, amount;
}

class PurchaseReturn {
  const PurchaseReturn({
    required this.id,
    required this.number,
    required this.date,
    required this.status,
    this.receiptId,
    this.receiptNumber,
    this.orderNumber,
    required this.supplierId,
    required this.supplier,
    required this.officeId,
    required this.office,
    this.warehouse,
    this.note,
    required this.history,
    required this.qty,
    required this.amount,
    required this.createdBy,
    required this.lines,
  });
  final String id, number, status, supplierId, supplier, officeId, office, createdBy;
  final String? receiptId, receiptNumber, orderNumber, warehouse, note;
  final DateTime date;
  final double qty, amount;
  final List<({String action, String by, DateTime at, String? comment})> history;
  final List<ReturnLine> lines;

  /// The ERP's return statuses as its list shows them.
  String get statusLabel => switch (status) {
        'SUBMITTED' || 'DRAFT' => 'Pending Approval',
        'CANCELLED' => 'Cancelled',
        _ => 'Completed',
      };
  bool get cancellable => status != 'CANCELLED';
}

/// A line to return: [itemId] (with [code] for lines without an item) and its quantity; [rate]
/// only counts on a return without a receipt (against a receipt the receipt's own cost is used).
class ReturnInputLine {
  const ReturnInputLine({this.itemId, this.code = '', required this.qty, this.rate = 0, this.reason = ''});
  final String? itemId;
  final String code, reason;
  final double qty, rate;
}

/// Purchase › Purchase Return, ported from the ERP's purchase store (getEligibleReceiptsForReturn,
/// createPurchaseReturn, cancelPurchaseReturn, getPurchaseReturns): goods go back to the supplier
/// from a receipt (at the receipt's cost, never more than was accepted less earlier returns) or
/// without one. A return `PRET-<office><YY><MM><00001>` takes the goods out of stock and the
/// amount off the supplier's balance — or waits as SUBMITTED while a "Purchase Return" approval
/// stage applies (decided in the ERP).
class PurchaseReturnApi {
  PurchaseReturnApi(this.db, {required this.userId, Query? query, this.now})
      : _access = SalesAccess(db, userId: userId, query: query),
        _tx = query,
        receipts = GoodsReceiptApi(db, userId: userId, query: query, now: now);
  final Database db;
  final String userId;
  final SalesAccess _access;
  final Query? _tx;
  final DateTime? now;
  final GoodsReceiptApi receipts;

  static const page = '/purchase/returns';
  static const feature = 'Purchase Return';

  DateTime get today => receipts.today;

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Purchase Return');

  Future<T> _inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);
  static Query _filtered(Query t) => (sql, [params = const {}]) => t(sql, {for (final e in params.entries) if (RegExp('@${e.key}\\b').hasMatch(sql)) e.key: e.value});
  Future<String> _userName(Query q) async => ((await q('SELECT name FROM users WHERE id = @id', {'id': userId})).firstOrNull?['name'] as String? ?? 'User').trim();

  static final _historyLine = RegExp(r'^\[(\d{4}-\d{2}-\d{2}T\S+) ([A-Z_]+) by ([^\]]+)\](?: (.*))?$');

  static String _entry(String action, String by, [String? comment]) {
    final clean = (comment ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    final who = by.replaceAll(RegExp(r'[\]\n]'), ' ');
    return '[${DateTime.now().toUtc().toIso8601String()} $action by ${who.length > 80 ? who.substring(0, 80) : who}]${clean.isEmpty ? '' : ' ${clean.length > 200 ? clean.substring(0, 200) : clean}'}';
  }

  /// The return's reason column holds 500 characters: the oldest audit lines go first.
  static String _append(String? notes, String entry) {
    final lines = [...((notes ?? '').trim().isEmpty ? <String>[] : notes!.trim().split('\n')), entry];
    while (lines.join('\n').length > 500) {
      final i = lines.indexWhere((l) => _historyLine.hasMatch(l));
      if (i < 0 || i == lines.length - 1) break;
      lines.removeAt(i);
    }
    final out = lines.join('\n');
    return out.length > 500 ? out.substring(out.length - 500) : out;
  }

  static String? _text(String? v, int max) {
    final t = v?.trim() ?? '';
    return t.isEmpty ? null : (t.length > max ? t.substring(0, max) : t);
  }

  static String _key(String? itemId, String code) => itemId ?? code;

  // ── Received List ──────────────────────────────────────────────────────────

  /// Booked receipts with what each line can still give back (the ERP's returnableByItem).
  Future<List<ReturnableReceipt>> receivedList(SalesScope scope, {String search = '', String? officeId, String? supplierId, DateTime? from, DateTime? to}) => SalesAccess.guard(() async {
    final list = [
      for (final g in await receipts.list(scope, search: search, officeId: officeId, supplierId: supplierId, from: from, to: to))
        if (g.status == 'RECEIVED' || g.status == 'INSPECTED') g,
    ];
    if (list.isEmpty) return const [];
    final rows = await _access.q(
      '''SELECT r."receiptId"::text AS g, r.id::text AS ret, r."totalAmount"::float8 AS total, l."itemId"::text AS item, l."itemCode" AS code, l.qty::float8 AS qty
           FROM purchase_returns r JOIN purchase_return_lines l ON l."returnId" = r.id
          WHERE r."receiptId"::text = ANY(@ids::text[]) AND r.status::text <> 'CANCELLED' ''',
      {'ids': [for (final g in list) g.id]},
    );
    return [for (final g in list) _returnable(g, [for (final r in rows) if (r['g'] == g.id) r])];
  });

  ReturnableReceipt _returnable(GoodsReceipt g, List<Map<String, dynamic>> returned) {
    // Free goods were not paid for: there is nothing to credit for them.
    final paid = [for (final l in g.lines) if (!l.free) l];
    final left = <String, double>{};
    for (final l in paid) {
      final k = _key(l.itemId, l.code);
      left[k] = round3((left[k] ?? 0) + l.accepted);
    }
    final back = <String, double>{};
    for (final r in returned) {
      final k = _key(r['item'] as String?, r['code'] as String);
      back[k] = round3((back[k] ?? 0) + (r['qty'] as num).toDouble());
      left[k] = round3(math.max(0, (left[k] ?? 0) - (r['qty'] as num).toDouble()));
    }
    final lines = <ReturnableLine>[];
    for (final l in paid) {
      final k = _key(l.itemId, l.code);
      final can = math.max(0.0, math.min(left[k] ?? 0, l.accepted));
      left[k] = round3((left[k] ?? 0) - can);
      final gone = math.min(back[k] ?? 0, l.accepted);
      back[k] = round3((back[k] ?? 0) - gone);
      lines.add(ReturnableLine(line: l, returned: round3(gone), left: round3(can)));
    }
    final byReturn = {for (final r in returned) r['ret'] as String: (r['total'] as num).toDouble()};
    return ReturnableReceipt(receipt: g, lines: lines, returnedValue: _r2(byReturn.values.fold(0.0, (s, v) => s + v)), returns: byReturn.length);
  }

  // ── Return List ────────────────────────────────────────────────────────────

  Future<List<PurchaseReturn>> list(SalesScope scope, {String search = '', String? officeId, String? supplierId, DateTime? from, DateTime? to, String? status, String? receiptId}) => SalesAccess.guard(() async {
    final rows = await _access.q(
      '''
      SELECT r.id::text AS id, r.number, r."returnDate"::text AS date, r.status::text AS status, r."receiptId"::text AS "receiptId", g.number AS "receiptNumber", o.number AS "orderNumber",
             r."supplierId"::text AS "supplierId", s.name AS supplier, r."officeId"::text AS "officeId", f.name AS office, w.name AS warehouse, r.reason,
             r."totalQty"::float8 AS qty, r."totalAmount"::float8 AS amount, r."createdBy"
        FROM purchase_returns r JOIN suppliers s ON s.id = r."supplierId" JOIN offices f ON f.id = r."officeId" LEFT JOIN warehouses w ON w.id = r."warehouseId"
        LEFT JOIN goods_receipts g ON g.id = r."receiptId" LEFT JOIN purchase_orders o ON o.id = r."orderId"
       WHERE r."businessUnitId" = @unit::uuid AND r."officeId"::text = ANY(@offices::text[])
             ${officeId == null ? '' : 'AND r."officeId" = @office::uuid'} ${supplierId == null ? '' : 'AND r."supplierId" = @supplier::uuid'}
             ${receiptId == null ? '' : 'AND r."receiptId" = @receipt::uuid'}
             ${from == null ? '' : 'AND r."returnDate" >= @from::date'} ${to == null ? '' : 'AND r."returnDate" <= @to::date'}
       ORDER BY r."returnDate" DESC, r."createdAt" DESC LIMIT 1000''',
      {
        'unit': scope.unit.id,
        'offices': [for (final o in scope.offices) o.id],
        'office': officeId,
        'supplier': supplierId,
        'receipt': receiptId,
        'from': from == null ? null : salesDay(from),
        'to': to == null ? null : salesDay(to),
      },
    );
    if (rows.isEmpty) return const [];
    final lines = await _access.q(
      '''SELECT "returnId"::text AS r, "itemId"::text AS item, "itemCode" AS code, "itemName" AS name, uom, qty::float8 AS qty, "unitPrice"::float8 AS rate, amount::float8 AS amount, reason
           FROM purchase_return_lines WHERE "returnId"::text = ANY(@ids::text[]) ORDER BY "lineNo"''',
      {'ids': [for (final r in rows) r['id'] as String]},
    );
    final term = search.trim().toLowerCase();
    final out = <PurchaseReturn>[];
    for (final r in rows) {
      final notes = ((r['reason'] as String?) ?? '').split('\n');
      final ret = PurchaseReturn(
        id: r['id'] as String,
        number: r['number'] as String,
        date: DateTime.parse(r['date'] as String),
        status: r['status'] as String,
        receiptId: r['receiptId'] as String?,
        receiptNumber: r['receiptNumber'] as String?,
        orderNumber: r['orderNumber'] as String?,
        supplierId: r['supplierId'] as String,
        supplier: r['supplier'] as String,
        officeId: r['officeId'] as String,
        office: r['office'] as String,
        warehouse: r['warehouse'] as String?,
        note: [for (final l in notes) if (l.trim().isNotEmpty && !_historyLine.hasMatch(l)) l].join('\n'),
        history: [
          for (final l in notes)
            if (_historyLine.firstMatch(l) case final m?) (action: m.group(2)!, by: m.group(3)!.trim(), at: DateTime.tryParse(m.group(1)!)?.toLocal() ?? DateTime.now(), comment: m.group(4)),
        ],
        qty: (r['qty'] as num).toDouble(),
        amount: (r['amount'] as num).toDouble(),
        createdBy: ((r['createdBy'] as String?) ?? '—').trim(),
        lines: [
          for (final l in lines)
            if (l['r'] == r['id'])
              ReturnLine(
                itemId: l['item'] as String?,
                code: l['code'] as String,
                name: l['name'] as String,
                uom: l['uom'] as String,
                qty: (l['qty'] as num).toDouble(),
                rate: (l['rate'] as num).toDouble(),
                amount: (l['amount'] as num).toDouble(),
                reason: l['reason'] as String?,
              ),
        ],
      );
      if (status != null && ret.statusLabel != status) continue;
      if (term.isNotEmpty && ![ret.number, ret.supplier, ret.receiptNumber ?? 'Direct Return', ret.office].any((v) => v.toLowerCase().contains(term))) continue;
      out.add(ret);
    }
    return out;
  });

  // ── Create ─────────────────────────────────────────────────────────────────

  /// Returns goods. With [receiptId] they go back from that receipt (its warehouse, supplier and
  /// cost); without, [warehouseId] and [supplierId] say where from and to whom. A return that
  /// empties the receipt takes back its whole remaining amount, charges included. [id] is the
  /// id the return gets (a new one when null).
  Future<({String id, String number, String status})> create(
    SalesScope scope, {
    String? id,
    String? receiptId,
    String? warehouseId,
    String? supplierId,
    required DateTime date,
    String remarks = '',
    required List<ReturnInputLine> lines,
  }) => SalesAccess.guard(() async {
    if (!scope.may('create')) throw SalesException('You do not have permission to create purchase returns. Ask your administrator for it.');
    final day = DateTime(date.year, date.month, date.day);
    if (day.isAfter(today)) throw SalesException('The return date cannot be in the future.');
    final active = [for (final l in lines) if (l.qty > 0) l];
    if (active.isEmpty) throw SalesException('Enter a return quantity for at least one item.');
    return _inTx((raw) async {
      final t = _filtered(raw);
      Map<String, dynamic>? grn;
      ReturnableReceipt? source;
      if (receiptId != null) {
        grn = (await t(
          '''SELECT g.id::text AS id, g.number, g.status::text AS status, g."warehouseId"::text AS wh, g."officeId"::text AS office, g."supplierId"::text AS supplier,
                    g."orderId"::text AS "order", g."receiveDate"::text AS date, g."totalAmount"::float8 AS total
               FROM goods_receipts g WHERE g.id = @id::uuid AND g."businessUnitId" = @unit::uuid''',
          {'id': receiptId, 'unit': scope.unit.id},
        ))
            .firstOrNull;
        if (grn == null || !scope.canSeeOffice(grn['office'] as String)) throw SalesException('The goods receipt does not exist.');
        if (grn['status'] == 'CANCELLED') throw SalesException('Receipt ${grn['number']} is cancelled; nothing can be returned against it.');
        if (grn['status'] == 'DRAFT') throw SalesException('Receipt ${grn['number']} is waiting for approval; the goods are not in stock yet.');
        if (day.isBefore(DateTime.parse(grn['date'] as String))) throw SalesException('The return date cannot be before the receipt date.');
        final g = (await GoodsReceiptApi(db, userId: userId, query: t, now: now).list(scope, from: DateTime(2000))).where((x) => x.id == receiptId).firstOrNull;
        if (g == null) throw SalesException('The goods receipt does not exist.');
        final returned = await t(
          '''SELECT r.id::text AS ret, r."totalAmount"::float8 AS total, l."itemId"::text AS item, l."itemCode" AS code, l.qty::float8 AS qty
               FROM purchase_returns r JOIN purchase_return_lines l ON l."returnId" = r.id WHERE r."receiptId" = @g::uuid AND r.status::text <> 'CANCELLED' ''',
          {'g': receiptId},
        );
        source = _returnable(g, returned);
      }
      final whId = (grn?['wh'] as String?) ?? warehouseId;
      final wh = whId == null || whId.isEmpty
          ? null
          : (await t('SELECT w.id::text AS id, w."officeId"::text AS office, f.name AS "officeName", f."businessUnitId"::text AS unit FROM warehouses w JOIN offices f ON f.id = w."officeId" WHERE w.id = @id::uuid', {'id': whId})).firstOrNull;
      if (wh == null) throw SalesException('Select the warehouse the goods are received into or returned from.');
      final officeId = (grn?['office'] as String?) ?? wh['office'] as String;
      if (!scope.canSeeOffice(officeId) || wh['unit'] != scope.unit.id) throw SalesException('Select the warehouse the goods are received into or returned from.');
      final supplier = (grn?['supplier'] as String?) ?? supplierId;
      if (supplier == null || supplier.isEmpty) throw SalesException('Select the supplier the goods are returned to.');

      final out = <Map<String, Object?>>[];
      if (source != null) {
        final left = {for (final l in source.lines) _key(l.line.itemId, l.line.code): 0.0};
        for (final l in source.lines) {
          final k = _key(l.line.itemId, l.line.code);
          left[k] = round3(left[k]! + l.left);
        }
        for (final (i, it) in active.indexed) {
          final line = source.receipt.lines.where((l) => it.itemId != null ? l.itemId == it.itemId : l.code == it.code).firstOrNull;
          if (line == null) throw SalesException('Line ${i + 1} was not received on ${grn!['number']}.');
          final k = _key(line.itemId, line.code);
          final qty = round3(it.qty);
          final available = left[k] ?? 0;
          if (qty > available + 1e-9) throw SalesException('${line.name}: only ${_fmt(round3(available))} can still be returned from ${grn!['number']}.');
          left[k] = round3(available - qty);
          out.add({'no': i + 1, 'item': line.itemId, 'code': line.code, 'name': line.name, 'uom': line.uom, 'qty': qty, 'rate': line.rate, 'amount': _r2(qty * line.rate), 'reason': _text(it.reason.isEmpty ? 'Defective' : it.reason, 500)});
        }
      } else {
        final ids = {for (final l in active) ?l.itemId}.toList();
        final master = {
          for (final r in ids.isEmpty ? const <Map<String, dynamic>>[] : await t('SELECT id::text AS id, code, name, uom, "businessUnitId"::text AS unit FROM items WHERE id::text = ANY(@ids::text[])', {'ids': ids}))
            r['id'] as String: r,
        };
        for (final (i, it) in active.indexed) {
          final m = it.itemId == null ? null : master[it.itemId];
          if (m == null) throw SalesException('Line ${i + 1}: select the item being returned.');
          if (m['unit'] != scope.unit.id) throw SalesException('${m['name']} belongs to another business unit.');
          final rate = _r2(it.rate);
          if (rate < 0) throw SalesException('Line ${i + 1}: the unit price cannot be negative.');
          final qty = round3(it.qty);
          out.add({'no': i + 1, 'item': it.itemId, 'code': m['code'], 'name': m['name'], 'uom': (m['uom'] as String?) ?? 'PCS', 'qty': qty, 'rate': rate, 'amount': _r2(qty * rate), 'reason': _text(it.reason.isEmpty ? 'Defective' : it.reason, 500)});
        }
      }
      var total = _r2(out.fold(0.0, (s, l) => s + (l['amount'] as double)));
      // A return that empties the receipt takes back the rest of its amount (its charges too).
      if (source != null && grn != null) {
        final takenAll = source.lines.every((l) {
          final k = _key(l.line.itemId, l.line.code);
          final now = out.where((o) => _key(o['item'] as String?, o['code'] as String) == k).fold(0.0, (s, o) => s + (o['qty'] as double));
          return l.left - now <= 1e-9;
        });
        if (takenAll) total = _r2(math.max(total, (grn['total'] as num).toDouble() - source.returnedValue));
      }

      await t('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@k))', {'k': 'stock:${wh['id']}'});
      await _assertStock(t, wh['id'] as String, out);
      final code = officeSerialCode(wh['officeName'] as String);
      final yy = (day.year % 100).toString().padLeft(2, '0'), mm = day.month.toString().padLeft(2, '0');
      String number;
      do {
        final seq = (await t(
          '''INSERT INTO document_sequences ("businessUnitId", "docType", year, "lastNumber", "updatedAt") VALUES (@unit::uuid, @type, @period, 1, now())
             ON CONFLICT ("businessUnitId", "docType", year) DO UPDATE SET "lastNumber" = document_sequences."lastNumber" + 1, "updatedAt" = now() RETURNING "lastNumber"''',
          {'unit': scope.unit.id, 'type': 'PURCHASE_RETURN_$code', 'period': day.year * 100 + day.month},
        ))
            .single['lastNumber'] as int;
        number = 'PRET-$code$yy$mm${seq.toString().padLeft(5, '0')}';
      } while ((await t('SELECT 1 FROM purchase_returns WHERE "businessUnitId" = @unit::uuid AND number = @n', {'unit': scope.unit.id, 'n': number})).isNotEmpty);
      final pipeline = (await loadPipelines(t, [feature]))[feature];
      final needsApproval = pipeline != null && pipeline.plan(amount: total, businessUnitId: scope.unit.id).isNotEmpty;
      final by = await _userName(t);
      final newId = (await t(
        '''INSERT INTO purchase_returns (id, "businessUnitId", "officeId", "warehouseId", "supplierId", "receiptId", "orderId", number, "returnDate", reason, status, "totalQty", "totalAmount", "createdBy", "updatedAt")
           VALUES (COALESCE(@newId::uuid, gen_random_uuid()), @unit::uuid, @office::uuid, @wh::uuid, @supplier::uuid, @receipt::uuid, @order::uuid, @number, @date::date, @reason, @status::"PurchaseReturnStatus", @qty, @total, @by, now())
           RETURNING id::text AS id''',
        {
          'newId': id,
          'unit': scope.unit.id,
          'office': officeId,
          'wh': wh['id'],
          'supplier': supplier,
          'receipt': grn?['id'],
          'order': grn?['order'],
          'number': number,
          'date': salesDay(day),
          'reason': _text(remarks.trim().isNotEmpty ? remarks : (out.first['reason'] as String? ?? 'Defective'), 500),
          'status': needsApproval ? 'SUBMITTED' : 'COMPLETED',
          'qty': round3(out.fold(0.0, (s, l) => s + (l['qty'] as double))),
          'total': total,
          'by': by.length > 150 ? by.substring(0, 150) : by,
        },
      ))
          .single['id'] as String;
      for (final l in out) {
        await t(
          '''INSERT INTO purchase_return_lines (id, "returnId", "lineNo", "itemId", "itemCode", "itemName", uom, qty, "unitPrice", amount, reason)
             VALUES (gen_random_uuid(), @r::uuid, @no, @item::uuid, @code, @name, @uom, @qty, @rate, @amount, @reason)''',
          {...l, 'r': newId},
        );
      }
      if (needsApproval) return (id: newId, number: number, status: 'SUBMITTED');
      // Returned goods leave the warehouse.
      final byItem = <String, double>{};
      for (final l in out) {
        if (l['item'] != null) byItem[l['item'] as String] = (byItem[l['item']] ?? 0) + (l['qty'] as double);
      }
      for (final e in byItem.entries) {
        await t(
          '''INSERT INTO stock_entries (id, "businessUnitId", "warehouseId", "itemId", qty, source, "sourceId", "postingDate", remarks, "createdBy")
             VALUES (gen_random_uuid(), @unit::uuid, @wh::uuid, @item::uuid, @qty, 'PURCHASE_RETURN', @r::uuid, @date::date, @remarks, @by)''',
          {'unit': scope.unit.id, 'wh': wh['id'], 'item': e.key, 'qty': -round3(e.value), 'r': newId, 'date': salesDay(day), 'remarks': 'Purchase return $number', 'by': by.length > 100 ? by.substring(0, 100) : by},
        );
      }
      if (total > 0) await t('UPDATE suppliers SET balance = balance - @a, "updatedAt" = now() WHERE id = @id::uuid', {'a': total, 'id': supplier});
      return (id: newId, number: number, status: 'COMPLETED');
    });
  });

  static String _fmt(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  /// Stock on hand per item in a warehouse (what a return without reference can send back).
  Future<Map<String, double>> warehouseStock(SalesScope scope, String warehouseId) => SalesAccess.guard(() async => {
        for (final s in await _access.q(
          '''SELECT e."itemId"::text AS item, SUM(e.qty)::float8 AS q FROM stock_entries e JOIN warehouses w ON w.id = e."warehouseId"
              WHERE e."warehouseId" = @w::uuid AND w."officeId"::text = ANY(@offices::text[]) GROUP BY 1 HAVING SUM(e.qty) <> 0''',
          {'w': warehouseId, 'offices': [for (final o in scope.offices) o.id]},
        ))
          s['item'] as String: round3((s['q'] as num).toDouble()),
      });

  /// The goods must be in the warehouse to go back (the ERP's assertStockAvailable).
  Future<void> _assertStock(Query t, String warehouseId, List<Map<String, Object?>> lines) async {
    final need = <String, double>{};
    final names = <String, String>{};
    for (final l in lines) {
      if (l['item'] == null) continue;
      need[l['item'] as String] = (need[l['item']] ?? 0) + (l['qty'] as double);
      names[l['item'] as String] = l['name'] as String;
    }
    if (need.isEmpty) return;
    final have = {
      for (final s in await t('SELECT "itemId"::text AS item, SUM(qty)::float8 AS q FROM stock_entries WHERE "warehouseId" = @w::uuid AND "itemId"::text = ANY(@ids::text[]) GROUP BY 1', {'w': warehouseId, 'ids': need.keys.toList()}))
        s['item'] as String: (s['q'] as num).toDouble(),
    };
    for (final e in need.entries) {
      final stock = round3(have[e.key] ?? 0);
      if (stock + 1e-9 < e.value) throw SalesException('Not enough stock of ${names[e.key]}: ${_fmt(stock)} in the warehouse, ${_fmt(round3(e.value))} to return.');
    }
  }

  /// Cancel (the ERP's cancelPurchaseReturn): the goods come back into stock and the supplier
  /// balance goes up again; a return still waiting for approval just closes.
  Future<void> cancel(SalesScope scope, String id, {String comment = ''}) => SalesAccess.guard(() async {
    if (!scope.may('delete')) throw SalesException('You do not have permission to cancel purchase returns. Ask your administrator for it.');
    await _inTx((raw) async {
      final t = _filtered(raw);
      final r = (await t(
        '''SELECT status::text AS status, reason, "warehouseId"::text AS wh, "supplierId"::text AS supplier, "officeId"::text AS office, "totalAmount"::float8 AS total
             FROM purchase_returns WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid''',
        {'id': id, 'unit': scope.unit.id},
      ))
          .firstOrNull;
      if (r == null || !scope.canSeeOffice(r['office'] as String)) throw SalesException('Purchase return not found.');
      if (r['status'] == 'CANCELLED') throw SalesException('The return is already cancelled.');
      final by = await _userName(t);
      if (r['status'] == 'COMPLETED') {
        if (r['wh'] != null) {
          await t('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@k))', {'k': 'stock:${r['wh']}'});
          await t('''DELETE FROM stock_entries WHERE source::text = 'PURCHASE_RETURN' AND "sourceId" = @id::uuid''', {'id': id});
        }
        final total = (r['total'] as num).toDouble();
        if (total > 0) await t('UPDATE suppliers SET balance = balance + @a, "updatedAt" = now() WHERE id = @id::uuid', {'a': total, 'id': r['supplier']});
      }
      await t('''UPDATE purchase_returns SET status = 'CANCELLED', reason = @reason, "updatedAt" = now() WHERE id = @id::uuid''', {'id': id, 'reason': _append(r['reason'] as String?, _entry('CANCELLED', by, comment))});
    });
  });
}
