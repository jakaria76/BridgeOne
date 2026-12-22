import 'dart:math' as math;

import '../core/database.dart';
import '../rtm/order_api.dart' show officeSerialCode;
import 'order_api.dart';
import 'sales_access.dart';
import 'sales_pricing.dart';

export 'order_api.dart' show OrderCustomer, SalesException, SalesScope, round2;

/// Sales › Sales Collection, ported from the ERP's collection.service.ts and
/// collection.schema.ts: the Due List (what each customer still owes on its invoices), a
/// customer's due invoices and bills, Bill Create (a Bill or a Factoring Bill of a
/// customer's unbilled invoices with a due), Due Collection (money received against
/// invoices of one or more customers, one money receipt each) and the Collected Invoice list.
class SalesCollectionApi {
  SalesCollectionApi(this.db, {required this.userId, Query? query, this.now})
      : _access = SalesAccess(db, userId: userId, query: query),
        _tx = query;
  final Database db;
  final String userId;
  final SalesAccess _access;
  final Query? _tx;
  final DateTime? now;

  static const page = '/sales/collections';
  static const listLimit = 2000;
  static const maxInvoices = 300;
  static const billTypes = ['NORMAL', 'FACTORING'];
  static const billTypeLabels = {'NORMAL': 'Bill', 'FACTORING': 'Factoring Bill'};
  static const methods = ['CASH', 'BANK', 'CHEQUE', 'MOBILE_BANKING'];
  static const methodLabels = {'CASH': 'Cash', 'BANK': 'Bank', 'CHEQUE': 'Cheque', 'MOBILE_BANKING': 'Mobile Banking'};
  static const cashTypes = ['Cash in Hand', 'Petty Cash', 'Cash at Bank'];
  static const maxAmount = 999999999999.0;

  DateTime get today {
    final n = now ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Sales Collection');

  SalesOrderApi get _orders => SalesOrderApi(db, userId: userId, query: _tx, now: now);

  // ── Invoice dues ───────────────────────────────────────────────────────────

  /// What is still owed on each approved invoice: its total less approved returns (and goods
  /// taken back on an exchange) less collections applied to it (the ERP's invoiceDues).
  Future<List<DueInvoice>> _invoiceDues(Query q, SalesScope scope, {String? officeId, String? customerId, String? salesPersonId, List<String>? ids, bool officeRequired = false, DateTime? asOf}) async {
    final filters = [
      if (salesPersonId != null) 'd."salesPersonId" = @person::uuid',
      if (officeRequired) 'd."officeId" IS NOT NULL',
      if (officeId != null)
        scope.canSeeOffice(officeId) ? 'd."officeId" = @office::uuid' : 'FALSE'
      else if (scope.officeAccess != null)
        'd."officeId"::text = ANY(@offices::text[])',
      if (customerId != null) 'd."customerId" = @customer::uuid',
      if (ids != null) 'd.id::text = ANY(@ids::text[])',
    ];
    final rows = await q(
      '''
      SELECT d.id::text AS id, d.number, d."challanNo", d."deliveryDate"::text AS date, d."dueDate"::text AS "dueDate", d."totalAmount"::float8 AS total,
             d."customerId"::text AS "customerId", d."officeId"::text AS "officeId", o.name AS office, sp.name AS "salesPerson",
             c.code, c.name AS customer, COALESCE(NULLIF(c."billingContactNo", ''), c.phone) AS phone,
             ((CASE WHEN er.status::text = 'SUBMITTED' THEN er."totalAmount" ELSE 0 END)
               + (SELECT COALESCE(SUM(r."totalAmount"), 0) FROM sales_returns r WHERE r."deliveryId" = d.id AND r.status::text = 'SUBMITTED'))::float8 AS returned,
             (SELECT COALESCE(SUM(a.amount), 0) FROM sales_collection_allocations a JOIN sales_collections sc ON sc.id = a."collectionId"
               WHERE a."deliveryId" = d.id AND sc.status::text = 'SUBMITTED')::float8 AS collected,
             bill.id AS "billId", bill.number AS "billNumber"
        FROM sales_deliveries d JOIN customers c ON c.id = d."customerId" LEFT JOIN offices o ON o.id = d."officeId"
        LEFT JOIN sales_persons sp ON sp.id = d."salesPersonId" LEFT JOIN sales_returns er ON er.id = d."exchangeReturnId"
        LEFT JOIN LATERAL (SELECT b.id::text AS id, b.number FROM sales_bill_lines bl JOIN sales_bills b ON b.id = bl."billId"
                            WHERE bl."deliveryId" = d.id AND b.status::text = 'SUBMITTED' LIMIT 1) bill ON TRUE
       WHERE d."businessUnitId" = @unit::uuid AND d.status::text = 'SUBMITTED' AND ${scope.areaSql('c')} ${filters.map((f) => 'AND $f').join(' ')}
       ORDER BY d."deliveryDate", d.number
       LIMIT $listLimit''',
      {'unit': scope.unit.id, 'office': officeId, 'offices': scope.officeAccess, 'customer': customerId, 'person': salesPersonId, 'ids': ids, ...scope.areaParams}
        ..removeWhere((k, v) => v == null),
    );
    final day = asOf ?? today;
    return [
      for (final r in rows)
        () {
          final total = (r['total'] as num).toDouble();
          final returned = round2((r['returned'] as num).toDouble());
          final collected = round2((r['collected'] as num).toDouble());
          final dueDate = DateTime.parse(r['dueDate'] as String);
          return DueInvoice(
            deliveryId: r['id'] as String,
            number: r['number'] as String,
            challanNo: r['challanNo'] as String?,
            date: DateTime.parse(r['date'] as String),
            dueDate: dueDate,
            overdueDays: math.max(0, day.difference(dueDate).inDays),
            officeId: r['officeId'] as String? ?? '',
            office: r['office'] as String? ?? '',
            customerId: r['customerId'] as String,
            customerCode: r['code'] as String,
            customer: r['customer'] as String,
            customerPhone: r['phone'] as String?,
            salesPerson: r['salesPerson'] as String?,
            totalAmount: total,
            returnedAmount: returned,
            collectedAmount: collected,
            due: round2(math.max(0, total - returned - collected)),
            billId: r['billId'] as String?,
            billNumber: r['billNumber'] as String?,
          );
        }(),
    ];
  }

  // ── Due List ───────────────────────────────────────────────────────────────

  /// One row per customer with something owed, the biggest due first (the ERP's listDue).
  Future<List<DueCustomer>> dueList(SalesScope scope, {String search = '', String? officeId}) => SalesAccess.guard(() async {
    final dues = (await _invoiceDues(_access.q, scope, officeId: officeId)).where((d) => d.due > 0);
    final byCustomer = <String, List<DueInvoice>>{};
    for (final d in dues) {
      (byCustomer[d.customerId] ??= []).add(d);
    }
    if (byCustomer.isEmpty) return const [];
    final info = {
      for (final c in await _access.q(
        '''
        SELECT c.id::text AS id, g.name AS "group", t.name AS territory, sp.name AS "salesPerson"
          FROM customers c LEFT JOIN customer_groups g ON g.id = c."customerGroupId" LEFT JOIN sales_areas t ON t.id = c."territoryId" LEFT JOIN sales_persons sp ON sp.id = c."salesPersonId"
         WHERE c.id::text = ANY(@ids::text[])''',
        {'ids': byCustomer.keys.toList()},
      ))
        c['id'] as String: c,
    };
    final term = search.trim().toLowerCase();
    final rows = [
      for (final e in byCustomer.entries)
        () {
          final first = e.value.first, c = info[e.key];
          double sum(double Function(DueInvoice) f) => round2(e.value.fold(0.0, (s, d) => s + f(d)));
          return DueCustomer(
            customerId: e.key,
            code: first.customerCode,
            name: first.customer,
            phone: first.customerPhone,
            customerGroup: c?['group'] as String?,
            territory: c?['territory'] as String?,
            salesPerson: c?['salesPerson'] as String?,
            invoices: e.value.length,
            total: sum((d) => d.totalAmount),
            returned: sum((d) => d.returnedAmount),
            collected: sum((d) => d.collectedAmount),
            due: sum((d) => d.due),
            overdue: sum((d) => d.overdueDays > 0 ? d.due : 0),
          );
        }(),
    ]..sort((a, b) => b.due.compareTo(a.due));
    if (term.isEmpty) return rows;
    return [for (final r in rows) if (r.name.toLowerCase().contains(term) || r.code.toLowerCase().contains(term) || (r.phone ?? '').contains(term)) r];
  });

  /// A customer's invoices with a due (the ERP's listDueInvoices); [notSubmitted] leaves out those on a live bill.
  Future<List<DueInvoice>> dueInvoices(SalesScope scope, {required String customerId, String? officeId, bool notSubmitted = false}) => SalesAccess.guard(() async => [
        for (final d in await _invoiceDues(_access.q, scope, customerId: customerId, officeId: officeId, officeRequired: true))
          if (d.due > 0 && (!notSubmitted || d.billId == null)) d,
      ]);

  /// A customer's live bills with what is still owed on their invoices (the ERP's listBills / billRows).
  Future<List<BillRow>> bills(SalesScope scope, {required String customerId}) => SalesAccess.guard(() async {
    final rows = await _access.q(
      '''
      SELECT b.id::text AS id, b.number, b."billDate"::text AS date, b."billType" AS type, b."totalAmount"::float8 AS amount, o.name AS office, b."officeId"::text AS "officeId",
             array_agg(bl."deliveryId"::text) AS deliveries
        FROM sales_bills b JOIN offices o ON o.id = b."officeId" JOIN sales_bill_lines bl ON bl."billId" = b.id
       WHERE b."businessUnitId" = @unit::uuid AND b."customerId" = @customer::uuid AND b.status::text = 'SUBMITTED'
       GROUP BY b.id, o.name ORDER BY b."billDate" DESC, b.number DESC''',
      {'unit': scope.unit.id, 'customer': customerId},
    );
    final visible = [for (final r in rows) if (scope.canSeeOffice(r['officeId'] as String)) r];
    if (visible.isEmpty) return const [];
    final ids = {for (final r in visible) ...(r['deliveries'] as List).cast<String>()}.toList();
    final dues = {for (final d in await _invoiceDues(_access.q, scope, ids: ids)) d.deliveryId: d.due};
    return [
      for (final r in visible)
        () {
          final amount = (r['amount'] as num).toDouble();
          final due = round2((r['deliveries'] as List).fold(0.0, (s, id) => s + (dues[id] ?? 0)));
          return BillRow(
            id: r['id'] as String,
            number: r['number'] as String,
            date: DateTime.parse(r['date'] as String),
            billType: r['type'] as String,
            office: r['office'] as String,
            invoices: (r['deliveries'] as List).length,
            billAmount: amount,
            due: due,
            collected: round2(math.max(0, amount - due)),
          );
        }(),
    ];
  });

  Future<List<OrderCustomer>> customers(SalesScope scope, {String search = ''}) => _orders.customers(scope, search: search);

  // ── Bill Create ────────────────────────────────────────────────────────────

  static String? validate(BillInput input) {
    if (input.officeId.isEmpty) return 'Select an office.';
    if (input.customerId.isEmpty) return 'Select a customer.';
    if (!billTypes.contains(input.billType)) return 'Pick a bill type.';
    if (input.deliveryIds.isEmpty) return 'Select at least one invoice.';
    if (input.deliveryIds.length > maxInvoices) return 'At most $maxInvoices invoices.';
    if (input.deliveryIds.toSet().length != input.deliveryIds.length) return 'An invoice appears twice.';
    if (input.remarks.trim().length > 500) return 'Remarks can be at most 500 characters.';
    if (input.terms.trim().length > 4000) return 'Terms and conditions can be at most 4000 characters.';
    for (final d in input.details.values) {
      if (d.challanManual.trim().length > 60) return 'Challan (manual) can be at most 60 characters.';
      if (d.grnNumber.trim().length > 60) return 'GRN number can be at most 60 characters.';
    }
    return null;
  }

  /// Saves the bill of the picked invoices, each at what is still due on it. Returns its id and number.
  Future<({String id, String number, double total})> createBill(SalesScope scope, BillInput input) => SalesAccess.guard(() async {
    if (!scope.may('create')) throw SalesException('You do not have permission to create bills. Ask your administrator for it.');
    final invalid = validate(input);
    if (invalid != null) throw SalesException(invalid);
    final unit = scope.unit.id;
    final office = await _access.one('SELECT 1 FROM offices WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': input.officeId, 'unit': unit});
    if (office == null || !scope.canSeeOffice(input.officeId)) throw SalesException('Office not found.');
    final customer = await _access.one(
      'SELECT ${scope.areaSql('c')} AS "inArea" FROM customers c WHERE c.id = @id::uuid AND c."businessUnitId" = @unit::uuid',
      {'id': input.customerId, 'unit': unit, ...scope.areaParams},
    );
    if (customer == null) throw SalesException('Customer does not belong to the office\'s business unit.');
    if (customer['inArea'] != true) throw SalesException('This customer is outside your sales area.');

    Future<T> inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);
    return inTx((t) async {
      await t('SELECT pg_advisory_xact_lock(hashtext(@k))', {'k': 'collect:${input.customerId}'});
      Future<List<Map<String, dynamic>>> q(String sql, [Map<String, Object?> p = const {}]) =>
          t(sql, {for (final e in p.entries) if (RegExp('@${e.key}\\b').hasMatch(sql)) e.key: e.value});
      final dues = {
        for (final d in await _invoiceDues(q, _unscoped(scope), customerId: input.customerId, ids: input.deliveryIds)) d.deliveryId: d,
      };
      final lines = [
        for (final id in input.deliveryIds)
          () {
            final invoice = dues[id];
            if (invoice == null) throw SalesException('An invoice does not belong to this customer or was deleted.');
            if (invoice.due <= 0) throw SalesException('${invoice.number} has nothing due.');
            if (invoice.billNumber != null) throw SalesException('${invoice.number} is already on bill ${invoice.billNumber}.');
            return (invoice: invoice, detail: input.details[id]);
          }(),
      ];
      final total = round2(lines.fold(0.0, (s, l) => s + l.invoice.due));
      final number = await _number(t, unit, input.officeId, 'SALES_BILL', 'BL', input.billDate);
      final id = (await t(
        '''
        INSERT INTO sales_bills (id, "businessUnitId", number, "officeId", "customerId", "billDate", status, "totalAmount", remarks, "billType", terms, "createdBy", "updatedAt")
        VALUES (gen_random_uuid(), @unit::uuid, @number, @office::uuid, @customer::uuid, @date::date, 'SUBMITTED', @total, @remarks, @type, @terms, @by, now())
        RETURNING id::text AS id''',
        {
          'unit': unit,
          'number': number,
          'office': input.officeId,
          'customer': input.customerId,
          'date': salesDay(input.billDate),
          'total': total,
          'remarks': _text(input.remarks),
          'type': input.billType,
          'terms': _text(input.terms),
          'by': userId,
        },
      ))
          .single['id'] as String;
      for (final l in lines) {
        await t(
          '''
          INSERT INTO sales_bill_lines (id, "billId", "deliveryId", amount, "challanManual", "grnNumber", "submissionDate")
          VALUES (gen_random_uuid(), @b::uuid, @d::uuid, @amount, @challan, @grn, @submitted::date)''',
          {
            'b': id,
            'd': l.invoice.deliveryId,
            'amount': l.invoice.due,
            'challan': _text(l.detail?.challanManual),
            'grn': _text(l.detail?.grnNumber),
            'submitted': l.detail?.submissionDate == null ? null : salesDay(l.detail!.submissionDate!),
          },
        );
      }
      return (id: id, number: number, total: total);
    });
  });

  // ── Due Collection ─────────────────────────────────────────────────────────

  /// Collect By (sales forces of the unit), the leaf GL accounts (Adjust With GL and bank
  /// deduction heads) and the Wallet Setup wallets of each office (all offices or that one).
  Future<CollectionMasters> collectionMasters(SalesScope scope) => SalesAccess.guard(() async {
    final p = {'unit': scope.unit.id};
    final persons = await _access.q('SELECT id::text AS id, name FROM sales_persons WHERE "businessUnitId" = @unit::uuid AND "isActive" ORDER BY name', p);
    final accounts = await _access.q('''SELECT id::text AS id, code, name FROM accounts WHERE NOT "isGroup" AND status::text = 'ACTIVE' ORDER BY code''');
    final wallets = await _access.q(
      '''
      SELECT w.id::text AS id, w.name, w."officeId"::text AS office, w."commissionPercent"::float8 AS commission, w."isCash", w."isMfs", w."isReferenceRequired",
             b."glAccountId"::text AS gl
        FROM sales_wallets w LEFT JOIN bank_accounts b ON b.id = w."bankAccountId"
       WHERE w."businessUnitId" = @unit::uuid AND w."isActive" ORDER BY w.name''',
      p,
    );
    return CollectionMasters(
      salesPersons: [for (final r in persons) (id: r['id'] as String, name: r['name'] as String)],
      accounts: [for (final r in accounts) (id: r['id'] as String, code: r['code'] as String, name: r['name'] as String)],
      wallets: [
        for (final r in wallets)
          CollectionWallet(
            id: r['id'] as String,
            name: r['name'] as String,
            officeId: r['office'] as String?,
            commissionPercent: (r['commission'] as num?)?.toDouble() ?? 0,
            isCash: r['isCash'] == true,
            isMfs: r['isMfs'] == true,
            isReferenceRequired: r['isReferenceRequired'] == true,
            glAccountId: r['gl'] as String?,
          ),
      ],
    );
  });

  /// The ERP's dueCollectionSchema checks, with its messages.
  static String? validateDue(DueCollectionInput input) {
    if (input.officeId.isEmpty) return 'Select an office.';
    if (!methods.contains(input.method)) return 'Pick the collection type.';
    if (input.method == 'CASH' && (input.cashType ?? '').trim().isEmpty) return 'Select the cash type.';
    for (final (label, value, max) in [
      ('Cash type', input.cashType ?? '', 30),
      ('Money receipt no', input.moneyReceiptNo, 60),
      ('Bank name', input.bankName, 100),
      ('Reference', input.reference, 100),
      ('Remarks', input.remarks, 500),
    ]) {
      if (value.trim().length > max) return '$label must be at most $max characters.';
    }
    if (input.deductions.length > 20) return 'At most 20 bank deductions.';
    for (final d in input.deductions) {
      if (d.expense.trim().isEmpty) return 'Expenses is required.';
      if (d.expense.trim().length > 150) return 'Expenses must be at most 150 characters.';
      if (d.accountId.isEmpty) return 'Select the account head (GL).';
      if (!(d.amount > 0)) return 'Deduction amount must be more than 0.';
    }
    if (input.rows.isEmpty) return 'Add at least one invoice.';
    if (input.rows.length > 100) return 'At most 100 customers.';
    if ({for (final r in input.rows) r.customerId}.length != input.rows.length) return 'A customer appears twice.';
    for (final r in input.rows) {
      if (r.allocations.isEmpty) return 'Select at least one invoice.';
      if (r.allocations.length > maxInvoices) return 'At most $maxInvoices invoices.';
      if ({for (final a in r.allocations) a.deliveryId}.length != r.allocations.length) return 'An invoice appears twice.';
      for (final a in r.allocations) {
        if (!(a.amount > 0)) return 'Collect amount must be more than 0.';
        if (a.amount > maxAmount) return 'Collect amount is too large.';
      }
    }
    if (input.deductionTotal >= input.total) return 'Bank deductions must be less than the collected amount.';
    return null;
  }

  /// Due Collection: settles invoices of one or more customers at once, one money receipt
  /// per customer; bank deductions are kept on the first receipt (the ERP's createDueCollection).
  Future<List<({String id, String number})>> createDueCollection(SalesScope scope, DueCollectionInput input) => SalesAccess.guard(() async {
    if (!scope.may('create')) throw SalesException('You do not have permission to collect. Ask your administrator for it.');
    final invalid = validateDue(input);
    if (invalid != null) throw SalesException(invalid);
    final unit = scope.unit.id;
    final office = await _access.one('SELECT 1 FROM offices WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': input.officeId, 'unit': unit});
    if (office == null || !scope.canSeeOffice(input.officeId)) throw SalesException('Office not found.');
    final ids = [for (final r in input.rows) r.customerId];
    final customers = await _access.q(
      'SELECT c.id::text AS id, ${scope.areaSql('c')} AS "inArea" FROM customers c WHERE c.id::text = ANY(@ids::text[]) AND c."businessUnitId" = @unit::uuid',
      {'ids': ids, 'unit': unit, ...scope.areaParams},
    );
    if (customers.length != ids.length) throw SalesException('A customer does not belong to the office\'s business unit.');
    if (customers.any((c) => c['inArea'] != true)) throw SalesException('A customer is outside your sales area.');
    if (input.salesPersonId != null && await _access.one('SELECT 1 FROM sales_persons WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': input.salesPersonId, 'unit': unit}) == null) {
      throw SalesException('Collect By does not belong to the office\'s business unit.');
    }
    var bankName = _text(input.bankName);
    var adjustAccountId = input.adjustAccountId;
    // Wallet Setup: the wallet names the receipt and gives its bank account's GL.
    if (input.walletId case final walletId?) {
      final w = await _access.one(
        '''SELECT w.name, w."isReferenceRequired", b."glAccountId"::text AS gl FROM sales_wallets w LEFT JOIN bank_accounts b ON b.id = w."bankAccountId"
            WHERE w.id = @id::uuid AND w."businessUnitId" = @unit::uuid AND w."isActive" AND (w."officeId" IS NULL OR w."officeId" = @office::uuid)''',
        {'id': walletId, 'unit': unit, 'office': input.officeId},
      );
      if (w == null) throw SalesException('The wallet is not active for this office.');
      if (w['isReferenceRequired'] == true && _text(input.reference) == null) throw SalesException('Enter the transaction / reference no for ${w['name']}.');
      bankName = w['name'] as String;
      adjustAccountId ??= w['gl'] as String?;
    }
    final accounts = {adjustAccountId, for (final d in input.deductions) d.accountId}.whereType<String>().toList();
    if (accounts.isNotEmpty) {
      final found = await _access.q('SELECT count(*)::int AS n FROM accounts WHERE id::text = ANY(@ids::text[]) AND NOT "isGroup"', {'ids': accounts});
      if (found.single['n'] != accounts.length) throw SalesException('Select an active GL account (not a group).');
    }
    final deductionAmount = round2(input.deductionTotal);

    Future<T> inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);
    return inTx((t) async {
      Future<List<Map<String, dynamic>>> q(String sql, [Map<String, Object?> p = const {}]) =>
          t(sql, {for (final e in p.entries) if (RegExp('@${e.key}\\b').hasMatch(sql)) e.key: e.value});
      final created = <({String id, String number})>[];
      for (final (index, row) in input.rows.indexed) {
        await t('SELECT pg_advisory_xact_lock(hashtext(@k))', {'k': 'collect:${row.customerId}'});
        // Each amount against what is still owed on that invoice of the customer (assertPayable).
        final dues = {
          for (final d in await _invoiceDues(q, _unscoped(scope), customerId: row.customerId, ids: [for (final a in row.allocations) a.deliveryId], asOf: input.collectionDate)) d.deliveryId: d,
        };
        for (final a in row.allocations) {
          final invoice = dues[a.deliveryId];
          if (invoice == null) throw SalesException('An invoice does not belong to this customer or was deleted.');
          if (a.amount > invoice.due + 1e-9) throw SalesException('${invoice.number}: only ${invoice.due.toStringAsFixed(2)} is due.');
        }
        final first = index == 0;
        final number = await _number(t, unit, input.officeId, 'SALES_COLLECTION', 'CR', input.collectionDate);
        final id = (await t(
          '''
          INSERT INTO sales_collections (id, "businessUnitId", number, kind, "officeId", "customerId", "salesPersonId", "collectionDate", method, amount, reference, "bankName",
                 "moneyReceiptNo", "cashType", "adjustAccountId", remarks, status, "createdBy", "deductionAmount", "updatedAt")
          VALUES (gen_random_uuid(), @unit::uuid, @number, 'INVOICE', @office::uuid, @customer::uuid, @person::uuid, @date::date, @method::"CollectionMethod", @amount, @reference, @bank,
                 @receipt, @cashType, @adjust::uuid, @remarks, 'SUBMITTED', @by, @deduction, now())
          RETURNING id::text AS id''',
          {
            'unit': unit,
            'number': number,
            'office': input.officeId,
            'customer': row.customerId,
            'person': input.salesPersonId,
            'date': salesDay(input.collectionDate),
            'method': input.method,
            'amount': round2(row.allocations.fold(0.0, (s, a) => s + a.amount)),
            'reference': _text(input.reference) ?? _text(input.moneyReceiptNo),
            'bank': bankName,
            'receipt': _text(input.moneyReceiptNo),
            'cashType': input.method == 'CASH' ? _text(input.cashType) : null,
            'adjust': adjustAccountId,
            'remarks': _text(input.remarks),
            'by': userId,
            'deduction': first ? deductionAmount : 0,
          },
        ))
            .single['id'] as String;
        for (final a in row.allocations) {
          await t(
            'INSERT INTO sales_collection_allocations (id, "collectionId", "deliveryId", amount, "updatedAt") VALUES (gen_random_uuid(), @c::uuid, @d::uuid, @amount, now())',
            {'c': id, 'd': a.deliveryId, 'amount': round2(a.amount)},
          );
        }
        if (first) {
          for (final d in input.deductions) {
            await t(
              'INSERT INTO sales_collection_deductions (id, "collectionId", expense, "accountId", amount) VALUES (gen_random_uuid(), @c::uuid, @expense, @account::uuid, @amount)',
              {'c': id, 'expense': d.expense.trim(), 'account': d.accountId, 'amount': round2(d.amount)},
            );
          }
        }
        created.add((id: id, number: number));
      }
      return created;
    });
  });

  // ── Collected Invoice ──────────────────────────────────────────────────────

  /// Money receipts on invoices, newest first (the ERP's listCollections, kind INVOICE).
  Future<List<CollectionRow>> collections(SalesScope scope, {String search = '', String? officeId, DateTime? from, DateTime? to, bool cancelled = false}) => SalesAccess.guard(() async {
    final term = search.trim();
    final filters = [
      if (officeId != null)
        scope.canSeeOffice(officeId) ? 'sc."officeId" = @office::uuid' : 'FALSE'
      else if (scope.officeAccess != null)
        '(sc."officeId" IS NULL OR sc."officeId"::text = ANY(@offices::text[]))',
      if (from != null) 'sc."collectionDate" >= @from::date',
      if (to != null) 'sc."collectionDate" <= @to::date',
      if (term.isNotEmpty) '(sc.number ILIKE @term OR c.name ILIKE @term OR c.code ILIKE @term OR sc."moneyReceiptNo" ILIKE @term OR sc.reference ILIKE @term)',
    ];
    final rows = await _access.q(
      '''
      SELECT sc.id::text AS id, sc.number, sc."collectionDate"::text AS date, sc.method::text AS method, sc.amount::float8 AS amount, sc.reference, sc."bankName",
             sc."moneyReceiptNo", sc."deductionAmount"::float8 AS deduction, sc."deliveryId" IS NOT NULL AS "onDelivery", sc.status::text AS status,
             c.code, c.name AS customer, o.name AS office, sp.name AS "salesPerson",
             (SELECT count(*)::int FROM sales_collection_allocations a WHERE a."collectionId" = sc.id) AS invoices
        FROM sales_collections sc JOIN customers c ON c.id = sc."customerId" LEFT JOIN offices o ON o.id = sc."officeId" LEFT JOIN sales_persons sp ON sp.id = sc."salesPersonId"
       WHERE sc."businessUnitId" = @unit::uuid AND sc.kind::text = 'INVOICE' AND sc.status::text = @status AND ${scope.areaSql('c')} ${filters.map((f) => 'AND $f').join(' ')}
       ORDER BY sc."collectionDate" DESC, sc.number DESC
       LIMIT $listLimit''',
      {
        'unit': scope.unit.id,
        'status': cancelled ? 'CANCELLED' : 'SUBMITTED',
        'office': officeId,
        'offices': scope.officeAccess,
        'from': from == null ? null : salesDay(from),
        'to': to == null ? null : salesDay(to),
        'term': term.isEmpty ? null : '%${term.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')}%',
        ...scope.areaParams,
      }..removeWhere((k, v) => v == null),
    );
    return [
      for (final r in rows)
        CollectionRow(
          id: r['id'] as String,
          number: r['number'] as String,
          date: DateTime.parse(r['date'] as String),
          method: r['method'] as String,
          amount: (r['amount'] as num).toDouble(),
          deductionAmount: (r['deduction'] as num).toDouble(),
          customerCode: r['code'] as String,
          customer: r['customer'] as String,
          office: r['office'] as String?,
          salesPerson: r['salesPerson'] as String?,
          reference: r['reference'] as String?,
          bankName: r['bankName'] as String?,
          moneyReceiptNo: r['moneyReceiptNo'] as String?,
          invoices: r['invoices'] as int,
          onDelivery: r['onDelivery'] == true,
          status: r['status'] as String,
        ),
    ];
  });

  /// One money receipt with the invoices it paid and its bank deductions (the ERP's getCollection).
  Future<CollectionDetail?> collection(SalesScope scope, String id) => SalesAccess.guard(() async {
    final h = await _access.one(
      '''
      SELECT sc.id::text AS id, sc.number, sc.kind::text AS kind, sc."collectionDate"::text AS date, sc.method::text AS method, sc.amount::float8 AS amount, sc.reference, sc."bankName",
             sc."moneyReceiptNo", sc."cashType", sc."deductionAmount"::float8 AS deduction, sc."deliveryId" IS NOT NULL AS "onDelivery", sc.status::text AS status, sc.remarks,
             sc."cancelReason", sc."updatedAt"::text AS version, sc."officeId"::text AS "officeId",
             c.code, c.name AS customer, COALESCE(NULLIF(c."billingContactNo", ''), c.phone) AS phone, o.name AS office, sp.name AS "salesPerson",
             CASE WHEN ga.id IS NULL THEN NULL ELSE ga.code || ' - ' || ga.name END AS "adjustAccount"
        FROM sales_collections sc JOIN customers c ON c.id = sc."customerId" LEFT JOIN offices o ON o.id = sc."officeId"
        LEFT JOIN sales_persons sp ON sp.id = sc."salesPersonId" LEFT JOIN accounts ga ON ga.id = sc."adjustAccountId"
       WHERE sc.id = @id::uuid AND sc."businessUnitId" = @unit::uuid AND ${scope.areaSql('c')}''',
      {'id': id, 'unit': scope.unit.id, ...scope.areaParams},
    );
    if (h == null || (h['officeId'] != null && !scope.canSeeOffice(h['officeId'] as String))) return null;
    final allocations = await _access.q(
      '''SELECT d.number, d."deliveryDate"::text AS date, d."totalAmount"::float8 AS total, a.amount::float8 AS amount
           FROM sales_collection_allocations a JOIN sales_deliveries d ON d.id = a."deliveryId" WHERE a."collectionId" = @id::uuid ORDER BY d."deliveryDate", d.number''',
      {'id': id},
    );
    final deductions = await _access.q(
      '''SELECT x.expense, a.code || ' - ' || a.name AS account, x.amount::float8 AS amount
           FROM sales_collection_deductions x JOIN accounts a ON a.id = x."accountId" WHERE x."collectionId" = @id::uuid ORDER BY x.expense''',
      {'id': id},
    );
    return CollectionDetail(
      id: h['id'] as String,
      number: h['number'] as String,
      kind: h['kind'] as String,
      date: DateTime.parse(h['date'] as String),
      method: h['method'] as String,
      amount: (h['amount'] as num).toDouble(),
      deductionAmount: (h['deduction'] as num).toDouble(),
      customerCode: h['code'] as String,
      customer: h['customer'] as String,
      customerPhone: h['phone'] as String?,
      office: h['office'] as String?,
      salesPerson: h['salesPerson'] as String?,
      reference: h['reference'] as String?,
      bankName: h['bankName'] as String?,
      moneyReceiptNo: h['moneyReceiptNo'] as String?,
      cashType: h['cashType'] as String?,
      adjustAccount: h['adjustAccount'] as String?,
      remarks: h['remarks'] as String?,
      cancelReason: h['cancelReason'] as String?,
      onDelivery: h['onDelivery'] == true,
      status: h['status'] as String,
      version: h['version'] as String,
      allocations: [
        for (final a in allocations) (number: a['number'] as String, date: DateTime.parse(a['date'] as String), invoiceAmount: (a['total'] as num).toDouble(), amount: (a['amount'] as num).toDouble()),
      ],
      deductions: [for (final d in deductions) (expense: d['expense'] as String, account: d['account'] as String, amount: (d['amount'] as num).toDouble())],
    );
  });

  /// Cancels a money receipt (Approve permission; one taken on a delivery is changed there).
  Future<void> cancelCollection(SalesScope scope, CollectionDetail c, String reason) => SalesAccess.guard(() async {
    if (!scope.may('approve')) throw SalesException('You do not have permission to cancel collections.');
    final why = reason.trim();
    if (why.isEmpty) throw SalesException('Enter why it is cancelled.');
    if (why.length > 500) throw SalesException('Reason must be at most 500 characters.');
    if (c.onDelivery) throw SalesException('This money was collected on a delivery. Edit or delete that delivery instead.');
    final updated = await _access.q(
      '''UPDATE sales_collections SET status = 'CANCELLED', "cancelledAt" = now(), "cancelledBy" = @by, "cancelReason" = @reason, "updatedAt" = now()
          WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid AND status::text = 'SUBMITTED' AND "updatedAt"::text = @version
          RETURNING id''',
      {'id': c.id, 'unit': scope.unit.id, 'by': userId, 'reason': why, 'version': c.version},
    );
    if (updated.isEmpty) throw SalesException('This collection was already cancelled or changed. Reload it and try again.');
  });

  /// Inside the bill's transaction the invoices are read by id and customer, as the ERP does (no office or area limit).
  SalesScope _unscoped(SalesScope s) => SalesScope(unit: s.unit, offices: s.offices, officeAccess: null, area: null, actions: s.actions, hideStock: s.hideStock);

  /// `<PREFIX>-<office><YY><MM><00001>`, one counter per document type, office and month (the ERP's officeDocumentNumber).
  Future<String> _number(Query t, String unit, String officeId, String docType, String prefix, DateTime date) async {
    final office = (await t('SELECT code, name FROM offices WHERE id = @id::uuid', {'id': officeId})).firstOrNull;
    final code = (office?['code'] as String?)?.trim() ?? '';
    final officeCode = officeSerialCode(code.isEmpty ? (office?['name'] as String?) : code);
    final seq = await t(
      '''
      INSERT INTO document_sequences ("businessUnitId", "docType", year, "lastNumber", "updatedAt") VALUES (@unit::uuid, @type, @period, 1, now())
      ON CONFLICT ("businessUnitId", "docType", year) DO UPDATE SET "lastNumber" = document_sequences."lastNumber" + 1, "updatedAt" = now()
      RETURNING "lastNumber"''',
      {'unit': unit, 'type': '${docType}_$officeCode', 'period': date.year * 100 + date.month},
    );
    final yy = (date.year % 100).toString().padLeft(2, '0'), mm = date.month.toString().padLeft(2, '0');
    return '$prefix-$officeCode$yy$mm${(seq.single['lastNumber'] as int).toString().padLeft(5, '0')}';
  }
}

String? _text(String? v) {
  final t = v?.trim() ?? '';
  return t.isEmpty ? null : t;
}

// ── Types ────────────────────────────────────────────────────────────────────

/// An invoice (delivery) and what is still owed on it.
class DueInvoice {
  const DueInvoice({
    required this.deliveryId,
    required this.number,
    this.challanNo,
    required this.date,
    required this.dueDate,
    required this.overdueDays,
    required this.officeId,
    required this.office,
    required this.customerId,
    required this.customerCode,
    required this.customer,
    this.customerPhone,
    this.salesPerson,
    required this.totalAmount,
    required this.returnedAmount,
    required this.collectedAmount,
    required this.due,
    this.billId,
    this.billNumber,
  });
  final String deliveryId, number, officeId, office, customerId, customerCode, customer;
  final String? challanNo, customerPhone, salesPerson, billId, billNumber;
  final DateTime date, dueDate;
  final int overdueDays;
  final double totalAmount, returnedAmount, collectedAmount, due;

  /// "Receive Amount/Adjust" on Bill Create: collected plus returned.
  double get received => round2(collectedAmount + returnedAmount);
}

class DueCustomer {
  const DueCustomer({
    required this.customerId,
    required this.code,
    required this.name,
    this.phone,
    this.customerGroup,
    this.territory,
    this.salesPerson,
    required this.invoices,
    required this.total,
    required this.returned,
    required this.collected,
    required this.due,
    required this.overdue,
  });
  final String customerId, code, name;
  final String? phone, customerGroup, territory, salesPerson;
  final int invoices;
  final double total, returned, collected, due, overdue;
}

class BillRow {
  const BillRow({required this.id, required this.number, required this.date, required this.billType, required this.office, required this.invoices, required this.billAmount, required this.due, required this.collected});
  final String id, number, billType, office;
  final DateTime date;
  final int invoices;
  final double billAmount, due, collected;
}

/// Per invoice on a bill: challan as written, GRN number and submission date.
class BillLineDetail {
  const BillLineDetail({this.challanManual = '', this.grnNumber = '', this.submissionDate});
  final String challanManual, grnNumber;
  final DateTime? submissionDate;
}

class BillInput {
  const BillInput({required this.officeId, required this.customerId, required this.billDate, this.billType = 'NORMAL', this.remarks = '', this.terms = '', required this.deliveryIds, this.details = const {}});
  final String officeId, customerId, billType, remarks, terms;
  final DateTime billDate;
  final List<String> deliveryIds;

  /// By delivery id.
  final Map<String, BillLineDetail> details;
}

/// Invoice dues for reports (the ERP's listDueInvoices): approved invoices with something owed
/// as of [asOf], of the offices and sales area the login may see.
extension CollectionReports on SalesCollectionApi {
  Future<List<DueInvoice>> dues(SalesScope scope, {String? officeId, String? customerId, String? salesPersonId, DateTime? asOf}) => SalesAccess.guard(() async => [
        for (final d in await _invoiceDues(_access.q, scope, officeId: officeId, customerId: customerId, salesPersonId: salesPersonId, officeRequired: true, asOf: asOf))
          if (d.due > 0) d,
      ]);
}

// ── Due Collection types ─────────────────────────────────────────────────────

/// Wallet Setup (Sales Config): the bank / MFS wallet money came through.
class CollectionWallet {
  const CollectionWallet({required this.id, required this.name, this.officeId, this.commissionPercent = 0, this.isCash = false, this.isMfs = false, this.isReferenceRequired = false, this.glAccountId});
  final String id, name;

  /// null = every office.
  final String? officeId, glAccountId;
  final double commissionPercent;
  final bool isCash, isMfs, isReferenceRequired;
}

class CollectionMasters {
  const CollectionMasters({required this.salesPersons, required this.accounts, required this.wallets});
  final List<({String id, String name})> salesPersons;
  final List<({String id, String code, String name})> accounts;
  final List<CollectionWallet> wallets;

  List<CollectionWallet> walletsOf(String? officeId) => [for (final w in wallets) if (w.officeId == null || w.officeId == officeId) w];
}

typedef DueAllocation = ({String deliveryId, double amount});
typedef BankDeduction = ({String expense, String accountId, double amount});

class DueCollectionInput {
  const DueCollectionInput({
    required this.officeId,
    required this.collectionDate,
    this.method = 'CASH',
    this.cashType,
    this.walletId,
    this.salesPersonId,
    this.adjustAccountId,
    this.moneyReceiptNo = '',
    this.bankName = '',
    this.reference = '',
    this.remarks = '',
    this.deductions = const [],
    required this.rows,
  });
  final String officeId, method;
  final DateTime collectionDate;
  final String? cashType, walletId, salesPersonId, adjustAccountId;
  final String moneyReceiptNo, bankName, reference, remarks;
  final List<BankDeduction> deductions;

  /// One money receipt per customer.
  final List<({String customerId, List<DueAllocation> allocations})> rows;

  double get total => round2(rows.fold(0.0, (s, r) => s + r.allocations.fold(0.0, (t, a) => t + a.amount)));
  double get deductionTotal => round2(deductions.fold(0.0, (s, d) => s + d.amount));
}

class CollectionRow {
  const CollectionRow({
    required this.id,
    required this.number,
    required this.date,
    required this.method,
    required this.amount,
    this.deductionAmount = 0,
    required this.customerCode,
    required this.customer,
    this.office,
    this.salesPerson,
    this.reference,
    this.bankName,
    this.moneyReceiptNo,
    this.invoices = 0,
    this.onDelivery = false,
    this.status = 'SUBMITTED',
  });
  final String id, number, method, customerCode, customer, status;
  final DateTime date;
  final double amount, deductionAmount;
  final String? office, salesPerson, reference, bankName, moneyReceiptNo;
  final int invoices;
  final bool onDelivery;
}

class CollectionDetail extends CollectionRow {
  const CollectionDetail({
    required super.id,
    required super.number,
    required this.kind,
    required super.date,
    required super.method,
    required super.amount,
    super.deductionAmount,
    required super.customerCode,
    required super.customer,
    this.customerPhone,
    super.office,
    super.salesPerson,
    super.reference,
    super.bankName,
    super.moneyReceiptNo,
    this.cashType,
    this.adjustAccount,
    this.remarks,
    this.cancelReason,
    super.onDelivery,
    super.status,
    required this.version,
    required this.allocations,
    required this.deductions,
  }) : super(invoices: 0);
  final String kind, version;
  final String? customerPhone, cashType, adjustAccount, remarks, cancelReason;
  final List<({String number, DateTime date, double invoiceAmount, double amount})> allocations;
  final List<({String expense, String account, double amount})> deductions;
}
