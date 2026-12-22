import '../approvals/approval_engine.dart';
import '../core/database.dart';
import '../rtm/order_api.dart' show officeSerialCode;
import 'order_api.dart';
import 'sales_access.dart';
import 'sales_pricing.dart';

export 'order_api.dart' show OrderCustomer, SalesException, SalesScope, round2;

/// Sales › Advance Collection, ported from the ERP's collection.service.ts (createAdvanceVoucher,
/// updateAdvance, listCollections for ADVANCE), approval/engine.ts and the advance's pending
/// journal voucher (accounting/posting.service.ts): money taken from customers before invoicing.
/// An advance waits for approval when the "Sales Collection" pipeline applies to it, with a
/// PENDING voucher in Multilayer Approval › Journal Voucher; otherwise it counts at once.
class AdvanceCollectionApi {
  AdvanceCollectionApi(this.db, {required this.userId, Query? query, this.now})
      : _access = SalesAccess(db, userId: userId, query: query),
        _tx = query;
  final Database db;
  final String userId;
  final SalesAccess _access;
  final Query? _tx;
  final DateTime? now;

  static const page = '/sales/collections';
  static const feature = 'Sales Collection';
  static const listLimit = 2000;
  static const maxAmount = 999999999999.0;
  static const voucherTypes = ['CASH_RECEIVE', 'BANK_RECEIVE'];
  static const voucherTypeLabels = {'CASH_RECEIVE': 'Cash Receive', 'BANK_RECEIVE': 'Bank Receive'};

  /// Advances are taken at HO-Sales and Marketing (office 1104) unless another office is picked.
  static const defaultOfficeCode = '1104';

  DateTime get today {
    final n = now ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Advance Collection');

  Future<T> _inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);

  /// [t] with only the parameters the SQL names (the driver refuses the rest).
  static Query _filtered(Query t) => (sql, [params = const {}]) => t(sql, {for (final e in params.entries) if (RegExp('@${e.key}\\b').hasMatch(sql)) e.key: e.value});

  // ── List ───────────────────────────────────────────────────────────────────

  /// Advance collections, newest first: approved and waiting for approval (or only cancelled ones).
  Future<List<AdvanceRow>> list(SalesScope scope, {String search = '', bool cancelled = false, String? officeId}) => SalesAccess.guard(() async {
    final term = search.trim();
    final filters = [
      if (officeId != null)
        scope.canSeeOffice(officeId) ? 'sc."officeId" = @office::uuid' : 'FALSE'
      else if (scope.officeAccess != null)
        'sc."officeId"::text = ANY(@offices::text[])',
      if (term.isNotEmpty) '(sc.number ILIKE @term OR c.name ILIKE @term OR c.code ILIKE @term OR jv."voucherNumber" ILIKE @term OR sc.narration ILIKE @term)',
    ];
    final rows = await _access.q(
      '''
      SELECT sc.id::text AS id, sc.number, sc.status::text AS status, sc."collectionDate"::text AS date, sc.amount::float8 AS amount, sc."createdBy", sc."businessUnitId"::text AS unit,
             sc."voucherType", sc.narration, sc."cancelReason", c.code, c.name AS customer, o.name AS office, e.name AS employee, jv."voucherNumber" AS voucher,
             (SELECT COALESCE(SUM(a.amount), 0) FROM sales_collection_allocations a WHERE a."collectionId" = sc.id)::float8 AS allocated
        FROM sales_collections sc JOIN customers c ON c.id = sc."customerId" LEFT JOIN offices o ON o.id = sc."officeId" LEFT JOIN employees e ON e.id = sc."employeeId"
        LEFT JOIN journal_vouchers jv ON jv."sourceType" = 'SALES_COLLECTION' AND jv."sourceId" = sc.id
       WHERE sc."businessUnitId" = @unit::uuid AND sc.kind::text = 'ADVANCE' AND ${cancelled ? "sc.status::text = 'CANCELLED'" : "sc.status::text IN ('SUBMITTED', 'DRAFT')"}
             AND ${scope.areaSql('c')} ${filters.map((f) => 'AND $f').join(' ')}
       ORDER BY sc."collectionDate" DESC, sc.number DESC
       LIMIT $listLimit''',
      {'unit': scope.unit.id, 'office': officeId, 'offices': scope.officeAccess, 'term': '%$term%', ...scope.areaParams},
    );
    final pending = [for (final r in rows) if (r['status'] == 'DRAFT') r];
    final ids = [for (final r in pending) r['id'] as String];
    final stored = await storedStages(_access.q, feature, ids);
    final pipeline = pending.isEmpty ? null : (await loadPipelines(_access.q, [feature]))[feature];
    final started = await _approvalStarted(_access.q, ids);
    return [
      for (final r in rows)
        () {
          final id = r['id'] as String, status = r['status'] as String, amount = (r['amount'] as num).toDouble();
          final allocated = round2((r['allocated'] as num).toDouble());
          final waiting = status == 'DRAFT' ? waitingStage(pipeline, stored[id] ?? const [], amount: amount, businessUnitId: r['unit'] as String) : null;
          final isStarted = started.contains(id);
          return AdvanceRow(
            id: id,
            number: r['number'] as String,
            voucherNumber: r['voucher'] as String?,
            status: status,
            started: isStarted,
            waitingStage: status == 'DRAFT' ? (waiting?.stageName ?? 'Approval') : null,
            date: DateTime.parse(r['date'] as String),
            customerCode: r['code'] as String,
            customer: r['customer'] as String,
            office: r['office'] as String?,
            employee: r['employee'] as String?,
            voucherType: r['voucherType'] as String?,
            narration: r['narration'] as String?,
            cancelReason: r['cancelReason'] as String?,
            amount: amount,
            allocated: allocated,
            remaining: round2((amount - allocated).clamp(0, double.infinity)),
            canModify: _mayModify(scope, status: status, createdBy: r['createdBy'] as String?, started: isStarted),
          );
        }(),
    ];
  });

  /// Its creator (or the master account) may edit an advance until the first approval, with the
  /// Edit permission.
  bool _mayModify(SalesScope scope, {required String status, required String? createdBy, required bool started}) =>
      status == 'DRAFT' && !started && (scope.actions == null || createdBy == userId) && scope.may('edit');

  /// Pending advances among [ids] that someone has already approved at some stage.
  Future<Set<String>> _approvalStarted(Query q, List<String> ids) async {
    if (ids.isEmpty) return const {};
    return {
      for (final r in await q(
        '''SELECT DISTINCT "documentId" FROM document_approvals WHERE feature = ANY(@aliases::text[]) AND "documentId" = ANY(@ids::text[])
             AND (status <> 'PENDING' OR cardinality("approvedUserIds") > 0)''',
        {'aliases': featureAliases(feature), 'ids': ids},
      ))
        r['documentId'] as String,
    };
  }

  /// One advance, to edit it.
  Future<AdvanceDetail?> detail(SalesScope scope, String id) => SalesAccess.guard(() async {
    final r = await _access.one(
      '''
      SELECT sc.id::text AS id, sc.number, sc.kind::text AS kind, sc.status::text AS status, sc."updatedAt", sc."createdBy", sc."officeId"::text AS "officeId", sc."collectionDate"::text AS date,
             sc."employeeId"::text AS "employeeId", e.name AS employee, sc."voucherType", sc.project, sc.narration, sc."cashAccountId"::text AS "cashAccountId", sc."cashRemarks",
             sc."adjustAccountId"::text AS "adjustAccountId", sc."customerId"::text AS "customerId", c.code, c.name AS customer, sc."salesOrderId"::text AS "salesOrderId",
             sc."adjustmentAmount"::float8 AS adjustment, sc.amount::float8 AS amount, sc.remarks
        FROM sales_collections sc JOIN customers c ON c.id = sc."customerId" LEFT JOIN employees e ON e.id = sc."employeeId"
       WHERE sc.id = @id::uuid AND sc."businessUnitId" = @unit::uuid AND ${scope.areaSql('c')}''',
      {'id': id, 'unit': scope.unit.id, ...scope.areaParams},
    );
    if (r == null || r['kind'] != 'ADVANCE') return null;
    final officeId = r['officeId'] as String?;
    if (officeId != null && !scope.canSeeOffice(officeId)) return null;
    final started = (await _approvalStarted(_access.q, [id])).contains(id);
    return AdvanceDetail(
      id: r['id'] as String,
      number: r['number'] as String,
      status: r['status'] as String,
      version: r['updatedAt'] as DateTime,
      officeId: officeId,
      date: DateTime.parse(r['date'] as String),
      employeeId: r['employeeId'] as String?,
      employee: r['employee'] as String?,
      voucherType: r['voucherType'] as String? ?? 'BANK_RECEIVE',
      project: r['project'] as String?,
      narration: r['narration'] as String?,
      cashAccountId: r['cashAccountId'] as String?,
      cashRemarks: r['cashRemarks'] as String?,
      adjustAccountId: r['adjustAccountId'] as String?,
      customerId: r['customerId'] as String,
      customerLabel: '${r['code']} - ${r['customer']}',
      salesOrderId: r['salesOrderId'] as String?,
      adjustmentAmount: (r['adjustment'] as num).toDouble(),
      amount: (r['amount'] as num).toDouble(),
      remarks: r['remarks'] as String?,
      canModify: _mayModify(scope, status: r['status'] as String, createdBy: r['createdBy'] as String?, started: started),
    );
  });

  // ── Form masters ───────────────────────────────────────────────────────────

  /// Offices (the default first), the unit's active employees, active GL accounts (not groups)
  /// and the Accounts Receivable head the rows credit.
  Future<AdvanceMasters> masters(SalesScope scope) => SalesAccess.guard(() async {
    final offices = await _access.q('SELECT id::text AS id, name, code FROM offices WHERE id::text = ANY(@ids::text[]) ORDER BY name', {'ids': [for (final o in scope.offices) o.id]});
    final employees = await _access.q(
      '''SELECT e.id::text AS id, e.name, e."employeeCode" AS code FROM employees e JOIN offices o ON o.id = e."officeId"
          WHERE e."isActive" AND o."businessUnitId" = @unit::uuid ORDER BY e.name''',
      {'unit': scope.unit.id},
    );
    final accounts = await _access.q('''SELECT id::text AS id, code, name, "accountType"::text AS type FROM accounts WHERE NOT "isGroup" AND status::text = 'ACTIVE' ORDER BY code''');
    final receivable = await _access.one('''SELECT a.code, a.name FROM posting_accounts p JOIN accounts a ON a.id = p."accountId" WHERE p.key = 'RECEIVABLE' ''');
    final me = await _access.one('SELECT e.id::text AS id FROM employees e WHERE e."userId" = @u AND e."isActive" LIMIT 1', {'u': userId});
    final def = offices.where((o) => (o['code'] as String?)?.trim() == defaultOfficeCode).firstOrNull ?? offices.firstOrNull;
    return AdvanceMasters(
      offices: [for (final o in offices) (id: o['id'] as String, name: o['name'] as String)],
      defaultOfficeId: def?['id'] as String?,
      employees: [for (final e in employees) (id: e['id'] as String, name: e['name'] as String, code: e['code'] as String?)],
      myEmployeeId: me?['id'] as String?,
      accounts: [for (final a in accounts) (id: a['id'] as String, code: a['code'] as String, name: a['name'] as String)],
      receivable: receivable == null ? null : '${receivable['code']} - ${receivable['name']}',
    );
  });

  Future<List<OrderCustomer>> customers(SalesScope scope, {String search = ''}) => SalesOrderApi(db, userId: userId, query: _tx, now: now).customers(scope, search: search);

  /// The customer's orders an advance may name (not cancelled or draft), with what is left on
  /// each after the advances already taken against it ("SO Balance").
  Future<List<AdvanceOrder>> orders(SalesScope scope, String customerId) => SalesAccess.guard(() async => [
        for (final r in await _access.q(
          '''
          SELECT s.id::text AS id, s.number, s."salesTotal"::float8 AS total,
                 (SELECT COALESCE(SUM(sc.amount), 0) FROM sales_collections sc WHERE sc."salesOrderId" = s.id AND sc.kind::text = 'ADVANCE' AND sc.status::text <> 'CANCELLED')::float8 AS advanced
            FROM sales_orders s WHERE s."customerId" = @c::uuid AND s."businessUnitId" = @unit::uuid AND s.status::text NOT IN ('CANCELLED', 'DRAFT')
           ORDER BY s."orderDate" DESC, s.number DESC''',
          {'c': customerId, 'unit': scope.unit.id},
        ))
          (id: r['id'] as String, number: r['number'] as String, total: (r['total'] as num).toDouble(), advanced: round2((r['advanced'] as num).toDouble())),
      ]);

  // ── Save ───────────────────────────────────────────────────────────────────

  static String? _headerError(AdvanceHeader h) {
    if (h.officeId.isEmpty) return 'Select an office.';
    if ((h.employeeId ?? '').isEmpty) return 'Select the employee.';
    if (!voucherTypes.contains(h.voucherType)) return 'Pick a voucher type.';
    if ((h.cashAccountId ?? '').isEmpty) return 'Select the cash account.';
    if (h.project.trim().length > 150) return 'Project can be at most 150 characters.';
    if (h.narration.trim().length > 500) return 'Narration can be at most 500 characters.';
    if (h.cashRemarks.trim().length > 300) return 'Cash remarks can be at most 300 characters.';
    return null;
  }

  static String? _rowError(AdvanceLine r) {
    if (r.customerId.isEmpty) return 'Select a partner.';
    if (!(r.amount > 0)) return 'Amount must be more than 0.';
    if (r.amount > maxAmount) return 'Amount is too large.';
    if (r.adjustmentAmount < 0) return 'Adjustment amount cannot be negative.';
    if (r.adjustmentAmount > r.amount + 1e-9) return 'Adjustment amount cannot be more than the amount.';
    if (r.remarks.trim().length > 500) return 'Remarks can be at most 500 characters.';
    return null;
  }

  /// The ERP's advanceVoucherSchema checks.
  static String? validate(AdvanceHeader h, List<AdvanceLine> rows, {double? controlAmount}) {
    final e = _headerError(h);
    if (e != null) return e;
    if (rows.isEmpty) return 'Add at least one row.';
    if (rows.length > 100) return 'At most 100 rows.';
    for (final r in rows) {
      final re = _rowError(r);
      if (re != null) return re;
    }
    if (controlAmount != null && round2(rows.fold(0.0, (s, r) => s + r.amount)) != round2(controlAmount)) return 'The amounts must add up to the control amount.';
    return null;
  }

  /// Saves one advance per row (the ERP's createAdvanceVoucher). Returns what was saved.
  Future<List<({String id, String number, String status})>> create(SalesScope scope, AdvanceHeader h, List<AdvanceLine> rows, {double? controlAmount}) => SalesAccess.guard(() async {
    if (!scope.may('create')) throw SalesException('You do not have permission to create collections. Ask your administrator for it.');
    final invalid = validate(h, rows, controlAmount: controlAmount);
    if (invalid != null) throw SalesException(invalid);
    await _checkParty(_access.q, scope, h, rows);
    return _inTx((raw) async {
      final t = _filtered(raw);
      await _assertTransactionIdUnused(t, h);
      final unit = scope.unit.id;
      final out = <({String id, String number, String status})>[];
      for (final r in rows) {
        await t('SELECT pg_advisory_xact_lock(hashtext(@k))', {'k': 'collect:${r.customerId}'});
        final number = await _number(t, unit, h.officeId, 'SALES_COLLECTION', 'CR', h.date);
        final status = await _status(t, unit, r.amount);
        final id = (await t(
          '''
          INSERT INTO sales_collections (id, "businessUnitId", number, kind, "officeId", "customerId", "collectionDate", method, amount, remarks, "voucherType", "cashAccountId", "cashRemarks",
                 "adjustAccountId", project, narration, "controlAmount", "adjustmentAmount", "salesOrderId", "employeeId", status, "createdBy", "updatedAt")
          VALUES (gen_random_uuid(), @unit::uuid, @number, 'ADVANCE', @office::uuid, @customer::uuid, @date::date, @method::"CollectionMethod", @amount, @remarks, @vtype, @cash::uuid, @cashRemarks,
                 @adjust::uuid, @project, @narration, @control, @adjustment, @order::uuid, @employee::uuid, @status::"SalesDocStatus", @by, now())
          RETURNING id::text AS id''',
          {
            'unit': unit,
            'number': number,
            'office': h.officeId,
            'customer': r.customerId,
            'date': salesDay(h.date),
            'method': h.voucherType == 'BANK_RECEIVE' ? 'BANK' : 'CASH',
            'amount': round2(r.amount),
            'remarks': _text(r.remarks),
            'vtype': h.voucherType,
            'cash': h.cashAccountId,
            'cashRemarks': _text(h.cashRemarks),
            'adjust': h.adjustAccountId,
            'project': _text(h.project),
            'narration': _text(h.narration),
            'control': controlAmount,
            'adjustment': round2(r.adjustmentAmount),
            'order': r.salesOrderId,
            'employee': h.employeeId,
            'status': status,
            'by': userId,
          },
        ))
            .single['id'] as String;
        if (status == 'DRAFT') await _pendingVoucher(t, id);
        out.add((id: id, number: number, status: status));
      }
      return out;
    });
  });

  /// Edits an advance nobody has approved yet; its approval starts over (the ERP's updateAdvance).
  Future<void> update(SalesScope scope, String id, {required DateTime version, required AdvanceHeader h, required AdvanceLine row}) => SalesAccess.guard(() async {
    final e = _headerError(h) ?? _rowError(row);
    if (e != null) throw SalesException(e);
    final existing = await detail(scope, id);
    if (existing == null) throw SalesException('Collection not found.');
    if (!scope.may('edit')) throw SalesException('You do not have permission to edit collections. Ask your administrator for it.');
    if (!existing.canModify) {
      if (existing.status != 'DRAFT' || (await _approvalStarted(_access.q, [id])).contains(id)) {
        throw SalesException('This advance can no longer be changed: it has been approved (at least one stage) or cancelled.');
      }
      throw SalesException('Only the person who entered this advance can change it.');
    }
    // The office stays: it is part of the receipt number.
    final header = AdvanceHeader(
      officeId: existing.officeId ?? h.officeId,
      date: h.date,
      employeeId: h.employeeId,
      voucherType: h.voucherType,
      project: h.project,
      narration: h.narration,
      cashAccountId: h.cashAccountId,
      cashRemarks: h.cashRemarks,
      adjustAccountId: h.adjustAccountId,
    );
    await _checkParty(_access.q, scope, header, [row]);
    await _inTx((raw) async {
      final t = _filtered(raw);
      final claimed = await t(
        '''UPDATE sales_collections SET "updatedAt" = now() WHERE id = @id::uuid AND status::text = 'DRAFT' AND date_trunc('milliseconds', "updatedAt") = date_trunc('milliseconds', @v::timestamptz) RETURNING id''',
        {'id': id, 'v': version.toUtc().toIso8601String()},
      );
      if (claimed.isEmpty || (await _approvalStarted(t, [id])).contains(id)) throw SalesException('This advance was approved or changed meanwhile. Reload it and try again.');
      await _assertTransactionIdUnused(t, header, exceptId: id);
      await t('SELECT pg_advisory_xact_lock(hashtext(@k))', {'k': 'collect:${row.customerId}'});
      final status = await _status(t, scope.unit.id, row.amount);
      await t(
        '''
        UPDATE sales_collections SET "customerId" = @customer::uuid, "collectionDate" = @date::date, method = @method::"CollectionMethod", amount = @amount, remarks = @remarks,
               "voucherType" = @vtype, "cashAccountId" = @cash::uuid, "cashRemarks" = @cashRemarks, "adjustAccountId" = @adjust::uuid, project = @project, narration = @narration,
               "controlAmount" = NULL, "adjustmentAmount" = @adjustment, "salesOrderId" = @order::uuid, "employeeId" = @employee::uuid, status = @status::"SalesDocStatus", "updatedAt" = now()
         WHERE id = @id::uuid''',
        {
          'id': id,
          'customer': row.customerId,
          'date': salesDay(header.date),
          'method': header.voucherType == 'BANK_RECEIVE' ? 'BANK' : 'CASH',
          'amount': round2(row.amount),
          'remarks': _text(row.remarks),
          'vtype': header.voucherType,
          'cash': header.cashAccountId,
          'cashRemarks': _text(header.cashRemarks),
          'adjust': header.adjustAccountId,
          'project': _text(header.project),
          'narration': _text(header.narration),
          'adjustment': round2(row.adjustmentAmount),
          'order': row.salesOrderId,
          'employee': header.employeeId,
          'status': status,
        },
      );
      // The approvers see the new figures from the first stage again.
      await t('DELETE FROM document_approvals WHERE feature = ANY(@aliases::text[]) AND "documentId" = @doc', {'aliases': featureAliases(feature), 'doc': id});
      await t('''DELETE FROM journal_vouchers WHERE "sourceType" = 'SALES_COLLECTION' AND "sourceId" = @id::uuid AND status = 'PENDING' ''', {'id': id});
      if (status == 'DRAFT') await _pendingVoucher(t, id);
    });
  });

  /// "Inline" edit of the amount only (the pencil on the list).
  Future<void> updateAmount(SalesScope scope, String id, double amount) => SalesAccess.guard(() async {
    final d = await detail(scope, id);
    if (d == null) throw SalesException('Collection not found.');
    await update(
      scope,
      id,
      version: d.version,
      h: AdvanceHeader(
        officeId: d.officeId ?? '',
        date: d.date,
        employeeId: d.employeeId,
        voucherType: d.voucherType,
        project: d.project ?? '',
        narration: d.narration ?? '',
        cashAccountId: d.cashAccountId,
        cashRemarks: d.cashRemarks ?? '',
        adjustAccountId: d.adjustAccountId,
      ),
      row: AdvanceLine(customerId: d.customerId, salesOrderId: d.salesOrderId, adjustmentAmount: d.adjustmentAmount, amount: amount, remarks: d.remarks ?? ''),
    );
  });

  // ── Rules ──────────────────────────────────────────────────────────────────

  Future<void> _checkParty(Query q, SalesScope scope, AdvanceHeader h, List<AdvanceLine> rows) async {
    final unit = scope.unit.id;
    final office = await q('SELECT 1 FROM offices WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': h.officeId, 'unit': unit});
    if (office.isEmpty || !scope.canSeeOffice(h.officeId)) throw SalesException('Office not found.');
    final ids = {for (final r in rows) r.customerId}.toList();
    final customers = await q(
      'SELECT c.id::text AS id, ${scope.areaSql('c')} AS "inArea" FROM customers c WHERE c.id::text = ANY(@ids::text[]) AND c."businessUnitId" = @unit::uuid',
      {'ids': ids, 'unit': unit, ...scope.areaParams},
    );
    if (customers.length != ids.length) throw SalesException('A customer does not belong to the office\'s business unit.');
    if (customers.any((c) => c['inArea'] != true)) throw SalesException('A customer is outside your sales area.');
    final accounts = {h.cashAccountId, h.adjustAccountId}.whereType<String>().toList();
    final found = await q('SELECT count(*)::int AS n FROM accounts WHERE id::text = ANY(@ids::text[]) AND NOT "isGroup"', {'ids': accounts});
    if (found.single['n'] != accounts.length) throw SalesException('Select an active GL account (not a group).');
    final employee = await q(
      'SELECT 1 FROM employees e JOIN offices o ON o.id = e."officeId" WHERE e.id = @id::uuid AND e."isActive" AND o."businessUnitId" = @unit::uuid',
      {'id': h.employeeId, 'unit': unit},
    );
    if (employee.isEmpty) throw SalesException('Employee must be an active employee of this business unit.');
    for (final r in rows) {
      if (r.salesOrderId == null) continue;
      final order = await q('''SELECT 1 FROM sales_orders WHERE id = @id::uuid AND "customerId" = @c::uuid AND status::text <> 'CANCELLED' ''', {'id': r.salesOrderId, 'c': r.customerId});
      if (order.isEmpty) throw SalesException('The SO No does not belong to that partner.');
    }
  }

  /// DRAFT when a Sales Collection stage applies to this amount (the ERP's advanceStatus).
  Future<String> _status(Query t, String unit, double amount) async {
    final pipeline = (await loadPipelines(t, [feature]))[feature];
    return pipeline != null && pipeline.plan(amount: amount, businessUnitId: unit).isNotEmpty ? 'DRAFT' : 'SUBMITTED';
  }

  /// A Bank Receive's Narration holds the bank's transaction ID: one bank account never has the
  /// same transaction twice (the ERP's assertTransactionIdUnused).
  Future<void> _assertTransactionIdUnused(Query t, AdvanceHeader h, {String? exceptId}) async {
    final txn = h.narration.trim();
    if (h.voucherType != 'BANK_RECEIVE' || h.cashAccountId == null || txn.isEmpty) return;
    await t('SELECT pg_advisory_xact_lock(hashtext(@k))', {'k': 'txn:${h.cashAccountId}:${txn.toLowerCase()}'});
    final taken = await t(
      '''SELECT number FROM sales_collections WHERE "cashAccountId" = @cash::uuid AND lower(narration) = lower(@n) AND status::text <> 'CANCELLED' ${exceptId == null ? '' : 'AND id <> @except::uuid'} LIMIT 1''',
      {'cash': h.cashAccountId, 'n': txn, 'except': exceptId},
    );
    if (taken.isNotEmpty) {
      throw SalesException('Transaction ID "$txn" is already used on this bank account (collection ${taken.first['number']}). One bank account cannot have the same transaction twice.');
    }
  }

  /// The advance's PENDING journal voucher (the ERP's createPendingCollectionVoucher with
  /// collectionJournal): cash / bank debit, Accounts Receivable (or the Adjustment GL) credit.
  Future<void> _pendingVoucher(Query t, String id) async {
    final c = (await t(
      '''
      SELECT sc.number, sc."collectionDate"::text AS date, sc."officeId"::text AS "officeId", o.name AS office, sc.amount::float8 AS amount, sc.method::text AS method,
             sc.reference, sc."moneyReceiptNo", sc.narration, sc."cashAccountId"::text AS cash, sc."adjustAccountId"::text AS adjust, c.id::text AS "customerId", c.name AS customer
        FROM sales_collections sc JOIN customers c ON c.id = sc."customerId" LEFT JOIN offices o ON o.id = sc."officeId" WHERE sc.id = @id::uuid''',
      {'id': id},
    ))
        .single;
    final roles = {for (final r in await t('SELECT key, "accountId"::text AS id FROM posting_accounts')) r['key'] as String: r['id'] as String};
    final amount = round2((c['amount'] as num).toDouble());
    final isCash = c['method'] == 'CASH';
    final debitAccount = c['cash'] as String? ?? roles[isCash ? 'CASH' : 'BANK'];
    final creditAccount = c['adjust'] as String? ?? roles['RECEIVABLE'];
    if (debitAccount == null || creditAccount == null) {
      throw SalesException("The advance's journal voucher cannot be made: map Accounts Receivable and Cash / Bank in Accounts › Posting Setup (or pick an Adjustment GL), then save again.");
    }
    if (amount <= 0) return;
    final lines = [
      (accountId: debitAccount, debit: amount, credit: 0.0, partner: false),
      (accountId: creditAccount, debit: 0.0, credit: amount, partner: c['adjust'] == null),
    ];
    final accounts = {
      for (final a in await t('SELECT id::text AS id, code, name FROM accounts WHERE id::text = ANY(@ids::text[])', {'ids': [debitAccount, creditAccount]})) a['id'] as String: a,
    };
    final date = DateTime.parse(c['date'] as String);
    final office = c['office'] as String?;
    final prefix = isCash ? 'CR' : 'BR';
    final stem = '$prefix-${officeSerialCode(office)}${(date.year % 100).toString().padLeft(2, '0')}${date.month.toString().padLeft(2, '0')}';
    final last = (await t('SELECT "voucherNumber" FROM journal_vouchers WHERE "voucherNumber" LIKE @stem ORDER BY "voucherNumber" DESC LIMIT 1', {'stem': '$stem%'})).firstOrNull?['voucherNumber'] as String?;
    final suffix = last != null && last.startsWith(stem) ? last.substring(stem.length) : '';
    final voucherNumber = '$stem${((int.tryParse(suffix) ?? 0) + 1).toString().padLeft(5, '0')}';
    final typed = (c['narration'] as String? ?? '').trim();
    final txn = typed.isNotEmpty && !RegExp(r'^ID\b', caseSensitive: false).hasMatch(typed) ? 'ID $typed' : typed;
    final trRef = ((c['reference'] as String?) ?? (c['moneyReceiptNo'] as String?) ?? '').trim();
    final tail = '${txn.isEmpty ? '' : ' $txn'}${trRef.isEmpty ? '' : ' TrId-$trRef'}';
    final by = (await t('SELECT name FROM users WHERE id = @id', {'id': userId})).firstOrNull?['name'] as String? ?? userId;
    final start = date.month >= 7 ? date.year : date.year - 1;
    final voucherId = (await t(
      '''
      INSERT INTO journal_vouchers (id, "voucherNumber", "transactionDate", "officeId", "officeName", "fiscalYear", "journalType", "transType", narration, "referenceNumber",
             "totalDebit", "totalCredit", amount, status, "createdBy", "preparedBy", "sourceType", "sourceId", "updatedAt")
      VALUES (gen_random_uuid(), @no, @date::date, @office::uuid, @officeName, @fy, 'SYSTEM', 'SALES_COLLECTION', @narration, @ref,
             @amount, @amount, @amount, 'PENDING', @by, @by, 'SALES_COLLECTION', @source::uuid, now())
      RETURNING id::text AS id''',
      {
        'no': voucherNumber,
        'date': salesDay(date),
        'office': c['officeId'],
        'officeName': office,
        'fy': '$start-${start + 1}',
        'narration': '${isCash ? 'Cash Receive' : 'Bank Receive'}- $voucherNumber$tail',
        'ref': c['number'],
        'amount': amount,
        'by': by,
        'source': id,
      },
    ))
        .single['id'] as String;
    for (final (i, l) in lines.indexed) {
      final a = accounts[l.accountId];
      await t(
        '''
        INSERT INTO journal_voucher_lines (id, "voucherId", "lineNo", "accountId", "accountCode", "accountName", debit, credit, "partnerType", "partnerId", "partnerName")
        VALUES (gen_random_uuid(), @v::uuid, @no, @account::uuid, @code, @name, @debit, @credit, @ptype, @pid::uuid, @pname)''',
        {
          'v': voucherId,
          'no': i + 1,
          'account': l.accountId,
          'code': a?['code'] ?? '',
          'name': a?['name'] ?? '',
          'debit': l.debit,
          'credit': l.credit,
          'ptype': l.partner ? 'CUSTOMER' : null,
          'pid': l.partner ? c['customerId'] : null,
          'pname': l.partner ? c['customer'] : null,
        },
      );
    }
  }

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

class AdvanceRow {
  const AdvanceRow({
    required this.id,
    required this.number,
    this.voucherNumber,
    required this.status,
    required this.started,
    this.waitingStage,
    required this.date,
    required this.customerCode,
    required this.customer,
    this.office,
    this.employee,
    this.voucherType,
    this.narration,
    this.cancelReason,
    required this.amount,
    required this.allocated,
    required this.remaining,
    required this.canModify,
  });
  final String id, number, status, customerCode, customer;
  final String? voucherNumber, waitingStage, office, employee, voucherType, narration, cancelReason;
  final bool started, canModify;
  final DateTime date;
  final double amount, allocated, remaining;

  /// Pending (nobody approved yet), In Progress (a stage approved), Approved, or Cancelled / Rejected.
  String get statusLabel => switch (status) {
        'SUBMITTED' => 'Approved',
        'CANCELLED' => (cancelReason ?? '').startsWith('Rejected') ? 'Rejected' : 'Cancelled',
        _ => started ? 'In Progress' : 'Pending',
      };
}

class AdvanceDetail {
  const AdvanceDetail({
    required this.id,
    required this.number,
    required this.status,
    required this.version,
    this.officeId,
    required this.date,
    this.employeeId,
    this.employee,
    required this.voucherType,
    this.project,
    this.narration,
    this.cashAccountId,
    this.cashRemarks,
    this.adjustAccountId,
    required this.customerId,
    required this.customerLabel,
    this.salesOrderId,
    required this.adjustmentAmount,
    required this.amount,
    this.remarks,
    required this.canModify,
  });
  final String id, number, status, voucherType, customerId, customerLabel;
  final DateTime version, date;
  final String? officeId, employeeId, employee, project, narration, cashAccountId, cashRemarks, adjustAccountId, salesOrderId, remarks;
  final double adjustmentAmount, amount;
  final bool canModify;
}

class AdvanceMasters {
  const AdvanceMasters({required this.offices, this.defaultOfficeId, required this.employees, this.myEmployeeId, required this.accounts, this.receivable});
  final List<({String id, String name})> offices;
  final String? defaultOfficeId, myEmployeeId;
  final List<({String id, String name, String? code})> employees;
  final List<({String id, String code, String name})> accounts;

  /// "1200 - Accounts Receivable": the head the rows credit.
  final String? receivable;
}

typedef AdvanceOrder = ({String id, String number, double total, double advanced});

class AdvanceHeader {
  const AdvanceHeader({required this.officeId, required this.date, this.employeeId, this.voucherType = 'BANK_RECEIVE', this.project = '', this.narration = '', this.cashAccountId, this.cashRemarks = '', this.adjustAccountId});
  final String officeId, voucherType, project, narration, cashRemarks;
  final DateTime date;
  final String? employeeId, cashAccountId, adjustAccountId;
}

class AdvanceLine {
  const AdvanceLine({required this.customerId, this.salesOrderId, this.adjustmentAmount = 0, required this.amount, this.remarks = ''});
  final String customerId;
  final String? salesOrderId;
  final double adjustmentAmount, amount;
  final String remarks;
}
