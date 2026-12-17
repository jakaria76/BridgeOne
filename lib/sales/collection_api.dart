import 'dart:math' as math;

import '../core/database.dart';
import '../rtm/order_api.dart' show officeSerialCode;
import 'order_api.dart';
import 'sales_access.dart';
import 'sales_pricing.dart';

export 'order_api.dart' show OrderCustomer, SalesException, SalesScope, round2;

/// Sales › Sales Collection, ported from the ERP's collection.service.ts and
/// collection.schema.ts: the Due List (what each customer still owes on its invoices), a
/// customer's due invoices and bills, and Bill Create (a Bill or a Factoring Bill of a
/// customer's unbilled invoices with a due).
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
