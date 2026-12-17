import 'dart:math' as math;

import '../approvals/approval_engine.dart';
import '../core/database.dart';
import '../rtm/order_api.dart' show officeSerialCode;
import '../sales/sales_access.dart';
import '../sales/sales_pricing.dart' show salesDay;

export '../sales/sales_access.dart' show SalesException, SalesScope;

double _r2(double v) => (v * 100).roundToDouble() / 100;

/// A receipt (GRN) or an ad-hoc bill with what is still owed on it — the ERP's SupplierInvoiceItem.
class SupplierInvoice {
  const SupplierInvoice({
    required this.key,
    this.receiptId,
    this.billId,
    required this.number,
    this.grnNumber,
    this.poNumber,
    this.billNumber,
    this.billStatus,
    required this.supplierId,
    required this.supplier,
    this.supplierCode,
    required this.date,
    required this.dueDate,
    required this.total,
    required this.paid,
    this.officeId,
  });
  final String key, number, supplierId, supplier;
  final String? receiptId, billId, grnNumber, poNumber, billNumber, billStatus, supplierCode, officeId;
  final DateTime date, dueDate;
  final double total, paid;
  double get due => _r2(math.max(0, total - paid));

  /// Days the supplier gives: the bill's due date less the receipt / bill date.
  int get creditDays => math.max(0, dueDate.difference(date).inDays);
  String get status => due <= 0.005 ? 'Paid' : (paid > 0 ? 'Partially Paid' : 'Unpaid');

  /// An ad-hoc bill or a bill booked on a receipt that is still waiting for approval cannot be paid.
  bool get payable => due > 0.005 && billStatus != 'PENDING';
}

class SupplierBillRow {
  const SupplierBillRow({
    required this.id,
    required this.number,
    required this.supplierId,
    required this.supplier,
    this.receiptId,
    this.grnNumber,
    this.poNumber,
    required this.date,
    required this.dueDate,
    required this.amount,
    required this.due,
    required this.status,
    this.remarks,
    required this.createdBy,
  });
  final String id, number, supplierId, supplier, status, createdBy;
  final String? receiptId, grnNumber, poNumber, remarks;
  final DateTime date, dueDate;
  final double amount, due;
  String get statusLabel => switch (status) { 'APPROVED' => 'Approved', 'CANCELLED' => 'Cancelled', _ => 'Pending' };
}

class SupplierPaymentRow {
  const SupplierPaymentRow({
    required this.id,
    required this.number,
    required this.date,
    required this.supplierId,
    required this.supplier,
    required this.settles,
    required this.method,
    this.reference,
    this.remarks,
    required this.amount,
    required this.status,
    required this.isAdvance,
    this.account,
    this.office,
    required this.createdBy,
  });
  final String id, number, supplierId, supplier, settles, method, status, createdBy;
  final String? reference, remarks, account, office;
  final DateTime date;
  final double amount;
  final bool isAdvance;
  String get statusLabel => switch (status) { 'DRAFT' => 'Pending Approval', 'CANCELLED' => 'Cancelled', _ => 'Paid' };
  String get methodLabel => method.isEmpty ? method : '${method[0]}${method.substring(1).toLowerCase()}';
}

class PaymentOptions {
  const PaymentOptions({required this.offices, required this.suppliers, required this.cashAccounts, required this.bankAccounts});
  final List<({String id, String name})> offices;
  final List<({String id, String code, String name, String? phone})> suppliers;
  final List<({String id, String code, String name})> cashAccounts;
  final List<({String id, String bank, String number, String? glAccountId, double balance})> bankAccounts;
}

/// Purchase › Purchase Payment, ported from the ERP's payables (listSupplierInvoices, allocateCredits,
/// createSupplierBill, cancelSupplierBill, listPaymentHistory) and purchase store (createSupplierPayment,
/// cancelSupplierPayment): payments settle a receipt or a bill (never more than is due), or go on
/// account / as an advance; a payment `PAY-<office><YY><MM><00001>` lowers the supplier's balance
/// and the bank account's — or waits as DRAFT while a "Payment Approval" stage applies (a payment
/// of an approved bill does not wait). The GL posts them from the ERP.
class SupplierPaymentApi {
  SupplierPaymentApi(this.db, {required this.userId, Query? query, this.now})
      : _access = SalesAccess(db, userId: userId, query: query),
        _tx = query;
  final Database db;
  final String userId;
  final SalesAccess _access;
  final Query? _tx;
  final DateTime? now;

  static const page = '/purchase/supplier-payments';
  static const feature = 'Payment Approval';
  static const methods = ['CASH', 'BANK', 'CHEQUE', 'ONLINE'];

  DateTime get today {
    final n = now ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Purchase Payment');

  Future<T> _inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);
  static Query _filtered(Query t) => (sql, [params = const {}]) => t(sql, {for (final e in params.entries) if (RegExp('@${e.key}\\b').hasMatch(sql)) e.key: e.value});
  Future<String> _userName(Query q) async => ((await q('SELECT name FROM users WHERE id = @id', {'id': userId})).firstOrNull?['name'] as String? ?? 'User').trim();

  static String _entry(String action, String by, [String? comment]) {
    final clean = (comment ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    return '[${DateTime.now().toUtc().toIso8601String()} $action by ${by.replaceAll(RegExp(r'[\]\n]'), ' ')}]${clean.isEmpty ? '' : ' ${clean.length > 200 ? clean.substring(0, 200) : clean}'}';
  }

  static String _append(String? notes, String entry, [int max = 500]) {
    final out = [if ((notes ?? '').trim().isNotEmpty) notes!.trim(), entry].join('\n');
    return out.length > max ? out.substring(out.length - max) : out;
  }

  static String? _text(String? v, int max) {
    final t = v?.trim() ?? '';
    return t.isEmpty ? null : (t.length > max ? t.substring(0, max) : t);
  }

  static DateTime _date(Object? v) => v is DateTime ? DateTime(v.year, v.month, v.day) : DateTime.parse(v.toString());

  // ── Options ────────────────────────────────────────────────────────────────

  Future<PaymentOptions> options(SalesScope scope) => SalesAccess.guard(() async {
    final p = {'unit': scope.unit.id, 'offices': [for (final o in scope.offices) o.id]};
    final suppliers = await _access.q('SELECT id::text AS id, code, name, phone FROM suppliers WHERE "businessUnitId" = @unit::uuid AND "isActive" ORDER BY name', p);
    final accounts = await _access.q(
      '''SELECT id::text AS id, code, name, "accountSubtype" AS sub FROM accounts
          WHERE NOT "isGroup" AND status::text = 'ACTIVE' AND "accountType"::text = 'ASSET' AND (name ILIKE '%cash%' OR "accountSubtype" ILIKE '%cash%')
            AND ("officeId" IS NULL OR "officeId"::text = ANY(@offices::text[])) ORDER BY code''',
      p,
    );
    final banks = await _access.q(
      '''SELECT b.id::text AS id, b."bankName" AS bank, b."accountNumber" AS number, b."glAccountId"::text AS gl, COALESCE(b."currentBalance", 0)::float8 AS balance
           FROM bank_accounts b LEFT JOIN accounts a ON a.id = b."glAccountId"
          WHERE b."isActive" AND b."businessUnitId" = @unit::uuid AND (a."officeId" IS NULL OR a."officeId"::text = ANY(@offices::text[])) ORDER BY b."bankName"''',
      p,
    );
    // Cash in hand first; "Cash At Bank" accounts belong to the bank accounts.
    final cash = [for (final a in accounts) if (!((a['sub'] as String?) ?? '').toLowerCase().contains('bank')) a];
    return PaymentOptions(
      offices: [for (final o in scope.offices) (id: o.id, name: o.name)],
      suppliers: [for (final s in suppliers) (id: s['id'] as String, code: (s['code'] as String?) ?? '', name: s['name'] as String, phone: s['phone'] as String?)],
      cashAccounts: [for (final a in (cash.isEmpty ? accounts : cash)) (id: a['id'] as String, code: a['code'] as String, name: a['name'] as String)],
      bankAccounts: [for (final b in banks) (id: b['id'] as String, bank: b['bank'] as String, number: b['number'] as String, glAccountId: b['gl'] as String?, balance: (b['balance'] as num).toDouble())],
    );
  });

  // ── Due List ───────────────────────────────────────────────────────────────

  /// Receipts and ad-hoc bills with what is paid and due (the ERP's listSupplierInvoices): payments
  /// and returns go to their own receipt or bill first, the rest of each supplier's credit to the
  /// oldest open documents. Also each supplier's credit not used yet (advance).
  Future<({List<SupplierInvoice> invoices, Map<String, double> unapplied})> invoices(SalesScope scope, {String? supplierId, Query? q}) =>
      SalesAccess.guard(() async {
    final run = q ?? _access.q;
    final p = {'unit': scope.unit.id, 'offices': [for (final o in scope.offices) o.id], 'supplier': supplierId};
    final sup = supplierId == null ? '' : 'AND "supplierId" = @supplier::uuid';
    final receipts = await run(
      '''SELECT g.id::text AS id, g."supplierId"::text AS s, g.number, g."receiveDate" AS d, g."totalAmount"::float8 AS amount, g."challanNumber", g."officeId"::text AS office,
                o.number AS po, b.id::text AS "billId", b.number AS "billNumber", b.status::text AS "billStatus", b."dueDate" AS due
           FROM goods_receipts g LEFT JOIN purchase_orders o ON o.id = g."orderId"
           LEFT JOIN supplier_bills b ON b."receiptId" = g.id AND b.status::text <> 'CANCELLED'
          WHERE g."businessUnitId" = @unit::uuid AND g.status::text IN ('RECEIVED', 'INSPECTED') ${supplierId == null ? '' : 'AND g."supplierId" = @supplier::uuid'}''',
      p,
    );
    final returns = await run('''SELECT "supplierId"::text AS s, "receiptId"::text AS r, "totalAmount"::float8 AS amount FROM purchase_returns WHERE "businessUnitId" = @unit::uuid AND status::text = 'COMPLETED' $sup''', p);
    final bills = await run(
      '''SELECT id::text AS id, "supplierId"::text AS s, number, "billDate" AS d, "dueDate" AS due, amount::float8 AS amount, status::text AS status
           FROM supplier_bills WHERE "businessUnitId" = @unit::uuid AND "receiptId" IS NULL AND status::text <> 'CANCELLED' $sup''',
      p,
    );
    final receiptBills = await run('''SELECT id::text AS id, "receiptId"::text AS r FROM supplier_bills WHERE "businessUnitId" = @unit::uuid AND "receiptId" IS NOT NULL $sup''', p);
    final payments = await run(
      '''SELECT "supplierId"::text AS s, amount::float8 AS amount, "receiptId"::text AS r, "billId"::text AS b FROM supplier_payments
          WHERE "businessUnitId" = @unit::uuid AND status::text = 'PAID' $sup''',
      p,
    );
    final suppliers = {
      for (final s in await run('SELECT id::text AS id, code, name FROM suppliers WHERE "businessUnitId" = @unit::uuid $sup'.replaceFirst('"supplierId"', 'id'), p)) s['id'] as String: s,
    };
    final returnedBy = <String, double>{};
    for (final r in returns) {
      if (r['r'] != null) returnedBy[r['r'] as String] = (returnedBy[r['r']] ?? 0) + (r['amount'] as num).toDouble();
    }
    final docs = <({String key, String supplier, DateTime date, double amount})>[
      for (final g in receipts) (key: 'R:${g['id']}', supplier: g['s'] as String, date: _date(g['d']), amount: math.max(0, (g['amount'] as num).toDouble() - (returnedBy[g['id']] ?? 0))),
      for (final b in bills) (key: 'B:${b['id']}', supplier: b['s'] as String, date: _date(b['d']), amount: (b['amount'] as num).toDouble()),
    ];
    final receiptOfBill = {for (final b in receiptBills) b['id'] as String: b['r'] as String};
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
    final offices = {for (final o in scope.offices) o.id};
    final out = <SupplierInvoice>[
      for (final g in receipts)
        if (offices.contains(g['office']))
          SupplierInvoice(
            key: 'R:${g['id']}',
            receiptId: g['id'] as String,
            billId: g['billId'] as String?,
            number: (g['billNumber'] as String?) ?? (g['challanNumber'] as String?) ?? g['number'] as String,
            grnNumber: g['number'] as String,
            poNumber: g['po'] as String?,
            billNumber: g['billNumber'] as String?,
            billStatus: g['billStatus'] as String?,
            supplierId: g['s'] as String,
            supplier: (suppliers[g['s']]?['name'] as String?) ?? 'Supplier',
            supplierCode: suppliers[g['s']]?['code'] as String?,
            date: _date(g['d']),
            dueDate: g['due'] == null ? _date(g['d']) : _date(g['due']),
            total: _r2(amount['R:${g['id']}'] ?? 0),
            paid: _r2(paid['R:${g['id']}'] ?? 0),
            officeId: g['office'] as String?,
          ),
      for (final b in bills)
        SupplierInvoice(
          key: 'B:${b['id']}',
          billId: b['id'] as String,
          number: b['number'] as String,
          billNumber: b['number'] as String,
          billStatus: b['status'] as String,
          supplierId: b['s'] as String,
          supplier: (suppliers[b['s']]?['name'] as String?) ?? 'Supplier',
          supplierCode: suppliers[b['s']]?['code'] as String?,
          date: _date(b['d']),
          dueDate: _date(b['due']),
          total: _r2(amount['B:${b['id']}'] ?? 0),
          paid: _r2(paid['B:${b['id']}'] ?? 0),
        ),
    ]..sort((a, b) => b.date.compareTo(a.date));
    return (invoices: out, unapplied: {for (final e in pool.entries) e.key: _r2(e.value)});
  });

  // ── Pending Bill ───────────────────────────────────────────────────────────

  /// Booked bills (on a receipt or ad-hoc) with what is still due on them.
  Future<List<SupplierBillRow>> bills(SalesScope scope, {String search = '', String? supplierId, String? status, bool openOnly = true}) => SalesAccess.guard(() async {
    final rows = await _access.q(
      '''SELECT b.id::text AS id, b.number, b."supplierId"::text AS s, sp.name AS supplier, b."receiptId"::text AS r, g.number AS grn, o.number AS po, b."billDate" AS d, b."dueDate" AS due,
                b.amount::float8 AS amount, b.status::text AS status, b.remarks, b."createdBy"
           FROM supplier_bills b JOIN suppliers sp ON sp.id = b."supplierId" LEFT JOIN goods_receipts g ON g.id = b."receiptId" LEFT JOIN purchase_orders o ON o.id = g."orderId"
          WHERE b."businessUnitId" = @unit::uuid ${supplierId == null ? '' : 'AND b."supplierId" = @supplier::uuid'}
          ORDER BY b."billDate" DESC, b."createdAt" DESC LIMIT 1000''',
      {'unit': scope.unit.id, 'supplier': supplierId},
    );
    final inv = (await invoices(scope, supplierId: supplierId)).invoices;
    final dueOf = {for (final i in inv) if (i.billId != null) i.billId!: i.due};
    final term = search.trim().toLowerCase();
    return [
      for (final r in rows)
        if (term.isEmpty || [r['number'], r['supplier'], r['grn'] ?? 'Ad-hoc', r['po'] ?? ''].any((v) => (v as String).toLowerCase().contains(term)))
          SupplierBillRow(
            id: r['id'] as String,
            number: r['number'] as String,
            supplierId: r['s'] as String,
            supplier: r['supplier'] as String,
            receiptId: r['r'] as String?,
            grnNumber: r['grn'] as String?,
            poNumber: r['po'] as String?,
            date: _date(r['d']),
            dueDate: _date(r['due']),
            amount: (r['amount'] as num).toDouble(),
            due: r['status'] == 'CANCELLED' ? 0 : (dueOf[r['id']] ?? 0),
            status: r['status'] as String,
            remarks: r['remarks'] as String?,
            createdBy: ((r['createdBy'] as String?) ?? '').trim(),
          ),
    ].where((b) => (!openOnly || (b.status != 'CANCELLED' && b.due > 0.005)) && (status == null || b.statusLabel == status)).toList();
  });

  /// Create Bill (the ERP's createSupplierBill): the supplier's invoice for a receipt (its amount is
  /// the receipt's; the receipt already made it payable) or an ad-hoc bill that adds to what is owed.
  Future<String> createBill(SalesScope scope, {required String supplierId, String? receiptId, required String number, double amount = 0, required DateTime billDate, DateTime? dueDate, String remarks = ''}) =>
      SalesAccess.guard(() async {
    if (!scope.may('create')) throw SalesException('You do not have permission to book supplier bills. Ask your administrator for it.');
    final no = number.trim();
    if (no.isEmpty) throw SalesException("Enter the supplier's bill / invoice number.");
    if (no.length > 100) throw SalesException('The bill number must be 100 characters or fewer.');
    final due = dueDate ?? billDate;
    if (due.isBefore(billDate)) throw SalesException('The due date is before the bill date.');
    return _inTx((raw) async {
      final t = _filtered(raw);
      final supplier = (await t('SELECT id FROM suppliers WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': supplierId, 'unit': scope.unit.id})).firstOrNull;
      if (supplier == null) throw SalesException('Select the supplier.');
      var value = _r2(amount);
      if (receiptId != null) {
        final g = (await t(
          '''SELECT "supplierId"::text AS s, status::text AS status, "totalAmount"::float8 AS total, "officeId"::text AS office,
                    (SELECT count(*)::int FROM supplier_bills b WHERE b."receiptId" = g.id AND b.status::text <> 'CANCELLED') AS billed
               FROM goods_receipts g WHERE id = @id::uuid''',
          {'id': receiptId},
        ))
            .firstOrNull;
        if (g == null || g['s'] != supplierId || !scope.canSeeOffice(g['office'] as String)) throw SalesException('The goods receipt does not belong to this supplier.');
        if (g['status'] == 'CANCELLED') throw SalesException('The goods receipt is cancelled; a bill cannot be booked for it.');
        if (g['status'] == 'DRAFT') throw SalesException('The goods receipt is waiting for approval; book the bill once it is approved.');
        if ((g['billed'] as int) > 0) throw SalesException('A bill is already booked for this goods receipt.');
        value = _r2((g['total'] as num).toDouble());
      }
      if (!(value > 0)) throw SalesException('Enter a bill amount greater than 0.');
      final same = (await t('SELECT status::text AS status FROM supplier_bills WHERE "supplierId" = @s::uuid AND number = @n', {'s': supplierId, 'n': no})).firstOrNull;
      if (same != null) {
        throw SalesException(same['status'] == 'CANCELLED' ? 'Bill number $no belongs to a cancelled bill of this supplier; enter it with a suffix (e.g. $no-R).' : 'Bill number $no is already booked for this supplier.');
      }
      final by = await _userName(t);
      await t(
        '''INSERT INTO supplier_bills (id, "businessUnitId", "supplierId", "receiptId", number, "billDate", "dueDate", amount, status, remarks, "createdBy", "updatedAt")
           VALUES (gen_random_uuid(), @unit::uuid, @s::uuid, @r::uuid, @n, @bd::date, @dd::date, @a, 'PENDING', @remarks, @by, now())''',
        {'unit': scope.unit.id, 's': supplierId, 'r': receiptId, 'n': no, 'bd': salesDay(billDate), 'dd': salesDay(due), 'a': value, 'remarks': _text(remarks, 500), 'by': by.length > 150 ? by.substring(0, 150) : by},
      );
      // Ad-hoc bills (services, utilities) add to what is owed.
      if (receiptId == null) await t('UPDATE suppliers SET balance = balance + @a, "updatedAt" = now() WHERE id = @id::uuid', {'a': value, 'id': supplierId});
      return no;
    });
  });

  /// Create Bill for several goods receives at once: a bill holds one receive (the ERP's rule), so
  /// each receive gets its own bill — `number` for one, `number/1`, `number/2`… for more — all
  /// saved together or none.
  Future<List<String>> createReceiptBills(SalesScope scope, {required String supplierId, required List<String> receiptIds, required String number, required DateTime billDate, DateTime? dueDate, String remarks = ''}) =>
      SalesAccess.guard(() async {
    if (receiptIds.isEmpty) throw SalesException('Select at least one goods receive.');
    if (receiptIds.toSet().length != receiptIds.length) throw SalesException('A goods receive is listed twice.');
    final no = number.trim();
    if (no.length > 94) throw SalesException('The bill number must be 94 characters or fewer.');
    return _inTx((t) async {
      final inner = SupplierPaymentApi(db, userId: userId, query: t, now: now);
      return [
        for (final (i, r) in receiptIds.indexed)
          await inner.createBill(
            scope,
            supplierId: supplierId,
            receiptId: r,
            number: receiptIds.length == 1 ? no : '$no/${i + 1}',
            billDate: billDate,
            dueDate: dueDate,
            remarks: receiptIds.length == 1 ? remarks : [remarks, 'Part ${i + 1} of $no (${receiptIds.length} goods receives)'].where((s) => s.trim().isNotEmpty).join(' | '),
          ),
      ];
    });
  });

  /// Cancel a bill (the ERP's cancelSupplierBill); refused while payments stand against it.
  Future<void> cancelBill(SalesScope scope, String id, String reason) => SalesAccess.guard(() async {
    if (!scope.may('delete')) throw SalesException('You do not have permission to cancel supplier bills. Ask your administrator for it.');
    if (reason.trim().isEmpty) throw SalesException('Give a reason for cancelling the bill.');
    await _inTx((raw) async {
      final t = _filtered(raw);
      final b = (await t(
        '''SELECT b.number, b.status::text AS status, b."supplierId"::text AS s, b."receiptId"::text AS r, b.amount::float8 AS amount, b.remarks, g.number AS grn
             FROM supplier_bills b LEFT JOIN goods_receipts g ON g.id = b."receiptId" WHERE b.id = @id::uuid AND b."businessUnitId" = @unit::uuid''',
        {'id': id, 'unit': scope.unit.id},
      ))
          .firstOrNull;
      if (b == null) throw SalesException('Bill not found.');
      if (b['status'] == 'CANCELLED') throw SalesException('Bill ${b['number']} is already cancelled.');
      final payments = (await t('''SELECT count(*)::int AS n FROM supplier_payments WHERE "billId" = @id::uuid AND status::text <> 'CANCELLED' ''', {'id': id})).single['n'] as int;
      if (payments > 0) throw SalesException('Payments have been made against bill ${b['number']}; cancel those payments first.');
      final by = await _userName(t);
      final stamp = DateTime.now().toUtc().toIso8601String().substring(0, 16).replaceFirst('T', ' ');
      final note = '[$stamp] CANCELLED by $by${b['grn'] == null ? '' : ' (was for ${b['grn']})'}: ${reason.trim()}';
      final remarks = [if (((b['remarks'] as String?) ?? '').isNotEmpty) b['remarks'] as String, note].join('\n');
      await t(
        '''UPDATE supplier_bills SET status = 'CANCELLED', "receiptId" = NULL, remarks = @remarks, "updatedAt" = now() WHERE id = @id::uuid''',
        {'id': id, 'remarks': remarks.length > 500 ? remarks.substring(remarks.length - 500) : remarks},
      );
      if (b['r'] == null) await t('UPDATE suppliers SET balance = balance - @a, "updatedAt" = now() WHERE id = @id::uuid', {'a': b['amount'], 'id': b['s']});
    });
  });

  // ── Paid Grn/Bill ──────────────────────────────────────────────────────────

  Future<List<SupplierPaymentRow>> payments(SalesScope scope, {String search = '', String? supplierId, DateTime? from, DateTime? to, String? status}) => SalesAccess.guard(() async {
    final rows = await _access.q(
      '''SELECT p.id::text AS id, p.number, p."paymentDate" AS d, p."supplierId"::text AS s, sp.name AS supplier, p.method::text AS method, p."referenceNumber", p.remarks,
                p.amount::float8 AS amount, p.status::text AS status, p."isAdvance", p."createdBy", g.number AS grn, b.number AS bill, f.name AS office,
                COALESCE(ba."bankName" || ' (' || ba."accountNumber" || ')', a.name) AS account
           FROM supplier_payments p JOIN suppliers sp ON sp.id = p."supplierId" LEFT JOIN goods_receipts g ON g.id = p."receiptId" LEFT JOIN supplier_bills b ON b.id = p."billId"
           LEFT JOIN offices f ON f.id = p."officeId" LEFT JOIN bank_accounts ba ON ba.id = p."bankAccountId" LEFT JOIN accounts a ON a.id = p."cashAccountId"
          WHERE p."businessUnitId" = @unit::uuid AND (p."officeId" IS NULL OR p."officeId"::text = ANY(@offices::text[]))
                ${supplierId == null ? '' : 'AND p."supplierId" = @supplier::uuid'} ${from == null ? '' : 'AND p."paymentDate" >= @from::date'} ${to == null ? '' : 'AND p."paymentDate" <= @to::date'}
          ORDER BY p."paymentDate" DESC, p."createdAt" DESC LIMIT 1000''',
      {'unit': scope.unit.id, 'offices': [for (final o in scope.offices) o.id], 'supplier': supplierId, 'from': from == null ? null : salesDay(from), 'to': to == null ? null : salesDay(to)},
    );
    final term = search.trim().toLowerCase();
    return [
      for (final r in rows)
        SupplierPaymentRow(
          id: r['id'] as String,
          number: r['number'] as String,
          date: _date(r['d']),
          supplierId: r['s'] as String,
          supplier: r['supplier'] as String,
          settles: (r['bill'] as String?) ?? (r['grn'] as String?) ?? ((r['isAdvance'] as bool) ? 'Advance' : 'On account'),
          method: r['method'] as String,
          reference: r['referenceNumber'] as String?,
          remarks: r['remarks'] as String?,
          amount: (r['amount'] as num).toDouble(),
          status: r['status'] as String,
          isAdvance: r['isAdvance'] as bool,
          account: r['account'] as String?,
          office: r['office'] as String?,
          createdBy: ((r['createdBy'] as String?) ?? '').trim(),
        ),
    ]
        .where((p) => (status == null || p.statusLabel == status) && (term.isEmpty || [p.number, p.supplier, p.settles, p.reference ?? ''].any((v) => v.toLowerCase().contains(term))))
        .toList();
  });

  // ── Pay ────────────────────────────────────────────────────────────────────

  /// Pays a supplier (the ERP's createSupplierPayment): against a receipt or bill (at most its due),
  /// as an advance, or on account. Returns the number and status (PAID, or DRAFT for approval).
  Future<({String id, String number, String status})> pay(
    SalesScope scope, {
    required String supplierId,
    String? receiptId,
    String? billId,
    required String officeId,
    required String method,
    String? cashAccountId,
    String? bankAccountId,
    required double amount,
    required DateTime date,
    String reference = '',
    String narration = '',
    bool advance = false,
    String? orderId,
  }) => SalesAccess.guard(() async {
    if (!scope.may('create')) throw SalesException('You do not have permission to pay suppliers. Ask your administrator for it.');
    final value = _r2(amount);
    if (!(value > 0)) throw SalesException('Enter a payment amount greater than 0.');
    if (advance && (receiptId != null || billId != null)) throw SalesException('An advance is paid before a receipt or bill, so it cannot settle one.');
    final how = methods.contains(method) ? method : 'BANK';
    if (how == 'CHEQUE' && reference.trim().isEmpty) throw SalesException('Enter the cheque number.');
    if (!scope.canSeeOffice(officeId)) throw SalesException('Office is required.');
    final day = DateTime(date.year, date.month, date.day);
    if (day.isAfter(today)) throw SalesException('The payment date cannot be in the future.');
    return _inTx((raw) async {
      final t = _filtered(raw);
      final supplier = (await t('SELECT id FROM suppliers WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': supplierId, 'unit': scope.unit.id})).firstOrNull;
      if (supplier == null) throw SalesException('Supplier not found.');
      String? cash = cashAccountId;
      if (bankAccountId != null) {
        final bank = (await t('SELECT "glAccountId"::text AS gl FROM bank_accounts WHERE id = @id::uuid AND "isActive"', {'id': bankAccountId})).firstOrNull;
        if (bank == null) throw SalesException('Selected bank account was not found.');
        cash ??= bank['gl'] as String?;
      } else if (cash != null && (await t('SELECT 1 FROM accounts WHERE id = @id::uuid', {'id': cash})).isEmpty) {
        throw SalesException('Selected cash/GL account was not found.');
      }
      // One payment per supplier at a time, so two payments cannot both settle the same due amount.
      await t('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@k))', {'k': 'supplier-payment:$supplierId'});
      if (receiptId != null || billId != null) {
        final target = (await invoices(scope, supplierId: supplierId, q: t)).invoices.where((i) => receiptId != null ? i.receiptId == receiptId : i.billId == billId).firstOrNull;
        if (target == null || target.supplierId != supplierId) throw SalesException('The invoice does not belong to this supplier.');
        if (target.billStatus == 'PENDING') throw SalesException('Bill ${target.billNumber ?? target.number} is not approved yet; approve it before paying.');
        if (value > target.due + 0.005) throw SalesException('Only ${target.due.toStringAsFixed(2)} is due on ${target.number}.');
      }
      // A payment against a bill does not wait: the same pipeline already approved the bill.
      final pipeline = billId != null ? null : (await loadPipelines(t, [feature]))[feature];
      final needsApproval = pipeline != null && pipeline.plan(amount: value, businessUnitId: scope.unit.id).isNotEmpty;
      final office = (await t('SELECT name FROM offices WHERE id = @id::uuid', {'id': officeId})).single['name'] as String;
      final code = officeSerialCode(office);
      final yy = (day.year % 100).toString().padLeft(2, '0'), mm = day.month.toString().padLeft(2, '0');
      String number;
      do {
        final seq = (await t(
          '''INSERT INTO document_sequences ("businessUnitId", "docType", year, "lastNumber", "updatedAt") VALUES (@unit::uuid, @type, @period, 1, now())
             ON CONFLICT ("businessUnitId", "docType", year) DO UPDATE SET "lastNumber" = document_sequences."lastNumber" + 1, "updatedAt" = now() RETURNING "lastNumber"''',
          {'unit': scope.unit.id, 'type': 'SUPPLIER_PAYMENT_$code', 'period': day.year * 100 + day.month},
        ))
            .single['lastNumber'] as int;
        number = 'PAY-$code$yy$mm${seq.toString().padLeft(5, '0')}';
      } while ((await t('SELECT 1 FROM supplier_payments WHERE "businessUnitId" = @unit::uuid AND number = @n', {'unit': scope.unit.id, 'n': number})).isNotEmpty);
      String? order = orderId;
      if (receiptId != null) {
        order = (await t('SELECT "orderId"::text AS o FROM goods_receipts WHERE id = @id::uuid', {'id': receiptId})).firstOrNull?['o'] as String?;
      } else if (order != null) {
        // An advance against an order: the order must be this supplier's and still open.
        final po = (await t('SELECT "supplierId"::text AS s, status::text AS status, number FROM purchase_orders WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': order, 'unit': scope.unit.id})).firstOrNull;
        if (po == null || po['s'] != supplierId) throw SalesException('The purchase order does not belong to this supplier.');
        if (po['status'] == 'CANCELLED' || po['status'] == 'CLOSED') throw SalesException('Order ${po['number']} is ${(po['status'] as String).toLowerCase()}; pick an open order.');
      }
      final by = await _userName(t);
      final id = (await t(
        '''INSERT INTO supplier_payments (id, "businessUnitId", "supplierId", "orderId", "receiptId", "billId", "officeId", "bankAccountId", "cashAccountId", "isAdvance", number, "paymentDate",
                  amount, method, "referenceNumber", status, remarks, "createdBy", "updatedAt")
           VALUES (gen_random_uuid(), @unit::uuid, @s::uuid, @o::uuid, @r::uuid, @b::uuid, @office::uuid, @bank::uuid, @cash::uuid, @adv, @number, @date::date,
                  @a, @method::"PurchasePaymentMethod", @ref, @status::"PurchasePaymentStatus", @remarks, @by, now())
           RETURNING id::text AS id''',
        {
          'unit': scope.unit.id,
          's': supplierId,
          'o': order,
          'r': receiptId,
          'b': billId,
          'office': officeId,
          'bank': bankAccountId,
          'cash': cash,
          'adv': advance,
          'number': number,
          'date': salesDay(day),
          'a': value,
          'method': how,
          'ref': _text(reference, 100),
          'status': needsApproval ? 'DRAFT' : 'PAID',
          'remarks': _text(narration, 500),
          'by': by.length > 150 ? by.substring(0, 150) : by,
        },
      ))
          .single['id'] as String;
      if (needsApproval) return (id: id, number: number, status: 'DRAFT');
      await t('UPDATE suppliers SET balance = balance - @a, "updatedAt" = now() WHERE id = @id::uuid', {'a': value, 'id': supplierId});
      if (bankAccountId != null) await t('UPDATE bank_accounts SET "currentBalance" = COALESCE("currentBalance", 0) - @a, "updatedAt" = now() WHERE id = @id::uuid', {'a': value, 'id': bankAccountId});
      return (id: id, number: number, status: 'PAID');
    });
  });

  /// A supplier's open orders an advance can be paid against, with the advances already paid on each.
  Future<List<({String id, String number, DateTime date, String status, double total, double advanced})>> supplierOrders(SalesScope scope, String supplierId) =>
      SalesAccess.guard(() async => [
            for (final r in await _access.q(
              '''SELECT o.id::text AS id, o.number, o."orderDate" AS d, o.status::text AS status, o."totalAmount"::float8 AS total,
                        COALESCE((SELECT SUM(p.amount) FROM supplier_payments p WHERE p."orderId" = o.id AND p."isAdvance" AND p.status::text <> 'CANCELLED'), 0)::float8 AS advanced
                   FROM purchase_orders o
                  WHERE o."businessUnitId" = @unit::uuid AND o."supplierId" = @s::uuid AND o."officeId"::text = ANY(@offices::text[])
                        AND o.status::text IN ('DRAFT', 'PENDING', 'APPROVED', 'PARTIAL_RECEIVED')
                  ORDER BY o."orderDate" DESC''',
              {'unit': scope.unit.id, 's': supplierId, 'offices': [for (final o in scope.offices) o.id]},
            ))
              (id: r['id'] as String, number: r['number'] as String, date: _date(r['d']), status: r['status'] as String, total: (r['total'] as num).toDouble(), advanced: (r['advanced'] as num).toDouble()),
          ]);

  /// Payment by GRN: one payment per receipt, all saved together or none (each checked against
  /// what is still due on its receipt, as [pay] does).
  Future<List<({String id, String number, String status})>> payReceipts(
    SalesScope scope, {
    required String supplierId,
    required List<({String receiptId, double amount})> lines,
    required String officeId,
    required String method,
    String? cashAccountId,
    String? bankAccountId,
    required DateTime date,
    String reference = '',
    String narration = '',
  }) => SalesAccess.guard(() async {
    if (lines.isEmpty) throw SalesException('Select at least one goods receive to pay.');
    if (lines.map((l) => l.receiptId).toSet().length != lines.length) throw SalesException('A goods receive is listed twice.');
    return _inTx((t) async {
      final inner = SupplierPaymentApi(db, userId: userId, query: t, now: now);
      return [
        for (final l in lines)
          await inner.pay(scope, supplierId: supplierId, receiptId: l.receiptId, officeId: officeId, method: method, cashAccountId: cashAccountId, bankAccountId: bankAccountId, amount: l.amount, date: date, reference: reference, narration: narration),
      ];
    });
  });

  /// Cancel a payment (the ERP's cancelSupplierPayment): the amount is owed to the supplier again.
  Future<void> cancelPayment(SalesScope scope, String id, {String comment = ''}) => SalesAccess.guard(() async {
    if (!scope.may('delete')) throw SalesException('You do not have permission to cancel supplier payments. Ask your administrator for it.');
    await _inTx((raw) async {
      final t = _filtered(raw);
      final p = (await t(
        '''SELECT status::text AS status, remarks, amount::float8 AS amount, "supplierId"::text AS s, "bankAccountId"::text AS bank, "officeId"::text AS office
             FROM supplier_payments WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid''',
        {'id': id, 'unit': scope.unit.id},
      ))
          .firstOrNull;
      if (p == null || (p['office'] != null && !scope.canSeeOffice(p['office'] as String))) throw SalesException('Supplier payment not found.');
      if (p['status'] == 'CANCELLED') throw SalesException('The payment is already cancelled.');
      await t('''UPDATE supplier_payments SET status = 'CANCELLED', remarks = @r, "updatedAt" = now() WHERE id = @id::uuid''', {'id': id, 'r': _append(p['remarks'] as String?, _entry('CANCELLED', await _userName(t), comment))});
      if (p['status'] == 'PAID') {
        await t('UPDATE suppliers SET balance = balance + @a, "updatedAt" = now() WHERE id = @id::uuid', {'a': p['amount'], 'id': p['s']});
        if (p['bank'] != null) await t('UPDATE bank_accounts SET "currentBalance" = COALESCE("currentBalance", 0) + @a, "updatedAt" = now() WHERE id = @id::uuid', {'a': p['amount'], 'id': p['bank']});
      }
    });
  });
}
