part of 'approval_api.dart';

/// Approving, rejecting and reviewing journal vouchers, purchase requisitions and orders, sales
/// orders and inventory requests, as the ERP's own pages do it; and each document's details.
extension ApprovalDecisions on ApprovalApi {
  /// The ERP's approvalNote: what the stage's approval did, for the document's history.
  static String? _note(ApprovalResult r) {
    if (r.stageNo == null) return null;
    final at = 'Stage ${r.stageNo} (${r.stageName})';
    if (r.isFinal) return '$at approved; all ${r.stages} stages done.';
    if (!r.stageDone) return '$at: approval recorded, more approvers needed.';
    return r.nextNo == null ? '$at approved.' : '$at approved; waiting for stage ${r.nextNo} (${r.nextName}).';
  }

  static String? _join(String? a, String b) {
    final text = [?a, if (b.isNotEmpty) b].join(' ');
    return text.isEmpty ? null : text;
  }

  static String _cut(String s, int max) => s.length > max ? s.substring(0, max) : s;

  /// The ERP's appendNote + historyEntry: an audit line in the purchase notes, the oldest audit
  /// lines dropped when the text outgrows its column.
  String _history(String? existing, String action, String? comment) {
    final clean = _cut((comment ?? '').replaceAll(RegExp(r'\s+'), ' ').trim(), 300);
    final now = DateTime.now().toUtc();
    final at = DateTime.utc(now.year, now.month, now.day, now.hour, now.minute, now.second, now.millisecond).toIso8601String();
    final entry = '[$at $action by ${_cut(userName.replaceAll(RegExp(r'[\]\n]'), ' '), 80)}]${clean.isEmpty ? '' : ' $clean'}';
    final lines = [if (existing != null && existing.isNotEmpty) ...existing.split('\n'), entry];
    while (lines.join('\n').length > 1000) {
      final oldest = lines.indexWhere((l) => l.startsWith('['));
      if (oldest < 0 || oldest == lines.length - 1) break;
      lines.removeAt(oldest);
    }
    final next = lines.join('\n');
    return next.length > 1000 ? next.substring(next.length - 1000) : next;
  }

  /// The login may see the document's office (offices picked for it limit a unit to those).
  Future<void> _seesOffice(Query q, ApprovalActor actor, String? unit, String? office, String label) async {
    if (actor.isMaster || office == null) return;
    final r = (await q(
      '''SELECT (SELECT "allOffices" FROM users WHERE id = @id) OR NOT EXISTS (SELECT 1 FROM user_office_access a JOIN offices o ON o.id = a."officeId" WHERE a."userId" = @id AND o."businessUnitId"::text = @unit)
                OR EXISTS (SELECT 1 FROM user_office_access WHERE "userId" = @id AND "officeId"::text = @office) AS ok''',
      {'id': userId, 'unit': unit, 'office': office},
    )).first['ok'];
    if (r != true) throw ApprovalException('$label not found.');
  }

  Future<String> _decideVoucher(Query q, ApprovalActor actor, List<String> units, ApprovalItem item, bool approve, String comment) async {
    final result = await db.inTransaction((t) async {
      final v = (await t(
        '''SELECT v.status, v."sourceType" AS origin, v."sourceId"::text AS "sourceId", v."totalDebit"::float8 AS amount, (SELECT f."businessUnitId"::text FROM offices f WHERE f.id = v."officeId") AS unit
             FROM journal_vouchers v WHERE v.id = @id::uuid FOR UPDATE OF v''',
        {'id': item.id},
      )).firstOrNull;
      if (v == null || !units.contains(v['unit'])) throw ApprovalException('Journal voucher not found.');
      if (v['status'] != 'PENDING' && v['status'] != 'PENDING_APPROVAL') throw ApprovalException('${item.reference} has already been decided.');
      final engine = ApprovalEngine(t);

      // An advance collection's voucher waits for the advance's own stages ("Sales Collection").
      if (v['origin'] == 'SALES_COLLECTION' && v['sourceId'] != null) {
        final c = (await t(
          '''UPDATE sales_collections SET "updatedAt" = now() WHERE id = @id::uuid AND status::text = 'DRAFT' RETURNING "businessUnitId"::text AS unit, amount::float8 AS amount''',
          {'id': v['sourceId']},
        )).firstOrNull;
        if (c == null) throw ApprovalException('This advance was already decided or changed. Reload it and try again.');
        final target = ApprovalTarget(feature: 'Sales Collection', documentId: v['sourceId'] as String, businessUnitId: c['unit'] as String?, amount: c['amount'] as double?, comment: comment);
        if (!approve) {
          await engine.recordRejection(actor, target);
          await t(
            '''UPDATE sales_collections SET status = 'CANCELLED', "cancelledAt" = now(), "cancelledBy" = @by, "cancelReason" = @reason WHERE id = @id::uuid''',
            {'id': v['sourceId'], 'by': userId, 'reason': _cut('Rejected: $comment', 500)},
          );
          await t('DELETE FROM journal_vouchers WHERE id = @id::uuid', {'id': item.id});
          return null;
        }
        final r = await engine.recordApproval(actor, target);
        if (r.isFinal) {
          await t('''UPDATE sales_collections SET status = 'SUBMITTED', "updatedAt" = now() WHERE id = @id::uuid''', {'id': v['sourceId']});
          await _postVoucher(t, item.id);
        }
        return r;
      }

      final target = ApprovalTarget(feature: 'Journal Voucher', documentId: item.id, businessUnitId: v['unit'] as String?, amount: v['amount'] as double?, comment: comment);
      if (!approve) {
        await engine.recordRejection(actor, target);
        await t('''UPDATE journal_vouchers SET status = 'REJECTED', "updatedAt" = now() WHERE id = @id::uuid''', {'id': item.id});
        return null;
      }
      final r = await engine.recordApproval(actor, target);
      if (r.isFinal) await _postVoucher(t, item.id);
      return r;
    });
    await _notifyStage(q, item, result, comment);
    return ApprovalApi._outcome(item, approve, result);
  }

  /// Posts a voucher to the ledger: its status, and each account's balance (the ERP's
  /// applyVoucherLinesToAccounts).
  Future<void> _postVoucher(Query t, String id) async {
    await t('''UPDATE journal_vouchers SET status = 'POSTED', "approvedBy" = @by, "postedAt" = now(), "updatedAt" = now() WHERE id = @id::uuid''', {'id': id, 'by': _by});
    await t(
      '''UPDATE accounts a SET "currentBalance" = round(a."currentBalance" + CASE WHEN a."normalBalance" = 'DEBIT' THEN s.debit - s.credit ELSE s.credit - s.debit END, 2), "updatedAt" = now()
           FROM (SELECT "accountId", sum(debit) AS debit, sum(credit) AS credit FROM journal_voucher_lines WHERE "voucherId" = @id::uuid AND "accountId" IS NOT NULL GROUP BY 1) s
          WHERE a.id = s."accountId"''',
      {'id': id},
    );
  }

  /// Purchase requisitions and orders (the ERP has no reject for an order).
  Future<String> _decidePurchase(Query q, ApprovalActor actor, List<String> units, ApprovalItem item, bool approve, String comment) async {
    final order = item.source.id == 'purchase-order';
    if (order && !approve) throw ApprovalException('A purchase order cannot be rejected. Cancel it in the ERP.');
    final table = order ? 'purchase_orders' : 'purchase_requisitions', type = order ? 'PurchaseOrderStatus' : 'PurchaseRequisitionStatus';
    final result = await db.inTransaction((t) async {
      final d = (await t(
        'SELECT status::text AS status, notes, "businessUnitId"::text AS unit, "officeId"::text AS office, ${order ? '"totalAmount"' : '"totalEstimated"'}::float8 AS amount FROM $table WHERE id = @id::uuid FOR UPDATE',
        {'id': item.id},
      )).firstOrNull;
      if (d == null || !units.contains(d['unit'])) throw ApprovalException('${item.source.label} not found.');
      await _seesOffice(t, actor, d['unit'] as String?, d['office'] as String?, item.source.label);
      if (d['status'] != 'PENDING') throw ApprovalException('${item.reference} has already been decided.');
      final target = ApprovalTarget(feature: item.source.feature!, documentId: item.id, businessUnitId: d['unit'] as String?, amount: d['amount'] as double?, comment: comment);
      final engine = ApprovalEngine(t);
      ApprovalResult? r;
      if (approve) {
        r = await engine.recordApproval(actor, target);
      } else {
        await engine.recordRejection(actor, target);
      }
      final done = r?.isFinal ?? true;
      await t('UPDATE $table SET status = @status::"$type", notes = @notes, "updatedAt" = now() WHERE id = @id::uuid', {
        'id': item.id,
        'status': !approve ? 'REJECTED' : (done ? 'APPROVED' : 'PENDING'),
        'notes': _history(d['notes'] as String?, !approve ? 'REJECTED' : (done ? 'APPROVED' : 'STAGE_APPROVED'), done ? comment : _join(_note(r!), comment)),
      });
      return r;
    });
    await _notifyStage(q, item, result, comment);
    return ApprovalApi._outcome(item, approve, result);
  }

  Future<void> _orderEvent(Query t, String id, String action, String to, String? remarks) => t(
    '''INSERT INTO sales_order_events (id, "orderId", action, "fromStatus", "toStatus", remarks, "actorId") VALUES (gen_random_uuid(), @id::uuid, @action, 'PENDING_APPROVAL', @to::"SalesOrderStatus", @remarks, @by)''',
    {'id': id, 'action': action, 'to': to, 'remarks': remarks, 'by': userId},
  );

  /// The order, when this login may see it: its unit, office and customer's sales area.
  Future<Map<String, dynamic>> _pendingOrder(Query t, ApprovalActor actor, List<String> units, ApprovalItem item) async {
    final d = (await t('SELECT status::text AS status, "businessUnitId"::text AS unit, "officeId"::text AS office, "customerId"::text AS customer, "salesTotal"::float8 AS amount FROM sales_orders WHERE id = @id::uuid FOR UPDATE', {'id': item.id})).firstOrNull;
    if (d == null || !units.contains(d['unit'])) throw ApprovalException('Sales Order not found.');
    await _seesOffice(t, actor, d['unit'] as String?, d['office'] as String?, 'Sales Order');
    if (!actor.isMaster) {
      final scope = await SalesAccess(db, userId: userId, query: t).scope(page: '/sales/orders', title: 'Sales Order');
      final seen = await t('SELECT 1 AS ok FROM customers c WHERE c.id = @customer::uuid AND ${scope.areaSql('c')}', {'customer': d['customer'], ...scope.areaParams});
      if (seen.isEmpty) throw ApprovalException('Sales Order not found.');
    }
    if (d['status'] != 'PENDING_APPROVAL') throw ApprovalException('${item.reference} has already been decided.');
    return d;
  }

  Future<String> _decideOrder(Query q, ApprovalActor actor, List<String> units, ApprovalItem item, bool approve, String comment) async {
    final result = await db.inTransaction((t) async {
      final d = await _pendingOrder(t, actor, units, item);
      final target = ApprovalTarget(feature: 'Sales Order', documentId: item.id, businessUnitId: d['unit'] as String?, amount: d['amount'] as double?, comment: comment);
      final engine = ApprovalEngine(t);
      if (!approve) {
        // A rejected order goes back to its maker as a draft.
        await t('''UPDATE sales_orders SET status = 'DRAFT', "holdReason" = NULL, "submittedAt" = NULL, "updatedBy" = @by, "updatedAt" = now() WHERE id = @id::uuid''', {'id': item.id, 'by': userId});
        await _orderEvent(t, item.id, 'REJECTED', 'DRAFT', comment);
        await engine.recordRejection(actor, target);
        return null;
      }
      final r = await engine.recordApproval(actor, target);
      if (r.isFinal) {
        await t('''UPDATE sales_orders SET status = 'APPROVED', "holdReason" = NULL, "approvedAt" = now(), "updatedBy" = @by, "updatedAt" = now() WHERE id = @id::uuid''', {'id': item.id, 'by': userId});
      } else {
        await t('UPDATE sales_orders SET "updatedBy" = @by, "updatedAt" = now() WHERE id = @id::uuid', {'id': item.id, 'by': userId});
      }
      await _orderEvent(t, item.id, r.isFinal ? 'APPROVED' : 'STAGE_APPROVED', r.isFinal ? 'APPROVED' : 'PENDING_APPROVAL', _join(_note(r), comment));
      return r;
    });
    await _notifyStage(q, item, result, comment);
    return ApprovalApi._outcome(item, approve, result);
  }

  /// Transfer requests and store requisitions; approving them moves no stock.
  Future<String> _decideRequest(Query q, ApprovalActor actor, List<String> units, ApprovalItem item, bool approve, String comment) async {
    final result = await db.inTransaction((t) async {
      final d = (await t('SELECT status::text AS status, "businessUnitId"::text AS unit FROM inventory_documents WHERE id = @id::uuid FOR UPDATE', {'id': item.id})).firstOrNull;
      if (d == null || !units.contains(d['unit'])) throw ApprovalException('${item.source.label} not found.');
      if (d['status'] != 'PENDING') throw ApprovalException('${item.reference} has already been decided.');
      final target = ApprovalTarget(feature: item.source.feature!, documentId: item.id, businessUnitId: d['unit'] as String?, comment: comment);
      final engine = ApprovalEngine(t);
      ApprovalResult? r;
      if (approve) {
        r = await engine.recordApproval(actor, target);
        if (!r.isFinal) {
          await t('UPDATE inventory_documents SET "reviewComment" = @note, "updatedAt" = now() WHERE id = @id::uuid', {'id': item.id, 'note': _join(_note(r), comment)});
          return r;
        }
      } else {
        await engine.recordRejection(actor, target);
      }
      await t('''UPDATE inventory_documents SET status = @status::"InventoryDocStatus", "approvedBy" = @by, "approvedAt" = now(), "reviewComment" = @note, "updatedAt" = now() WHERE id = @id::uuid''', {
        'id': item.id,
        'status': approve ? 'APPROVED' : 'REJECTED',
        'by': _by,
        'note': comment.isEmpty ? null : comment,
      });
      return r;
    });
    await _notifyStage(q, item, result, comment);
    return ApprovalApi._outcome(item, approve, result);
  }

  /// The next stage's approvers hear it is their turn.
  Future<void> _notifyStage(Query q, ApprovalItem item, ApprovalResult? r, String comment) async {
    if (r == null || r.isFinal || !r.stageDone) return;
    await _notifyNext(q, item.target(comment), null, kind: 'approval', title: _cut('${item.source.label} to approve: ${item.reference} (stage ${r.nextNo})', 200), body: 'Stage ${r.stageNo} approved by $userName. It is now waiting for you.', link: '/approvals');
  }

  // ── Review ──

  /// A reviewer's note to whoever made the document; it stays pending. A sales order also keeps
  /// the note in its history, as in the ERP.
  Future<String> review(ApprovalItem item, String note) => _guard(() async {
    note = note.trim();
    if (note.isEmpty) throw ApprovalException('Enter the review note.');
    final q = db.query;
    final user = await _user(q);
    final isMaster = user['isMaster'] == true;
    final actor = ApprovalActor(id: userId, isMaster: isMaster);
    final grants = await _grants(q, isMaster);
    if (!item.canDecide || (!item.source.pipelineOnly && !_mayApprove(item.source, grants))) throw ApprovalException('You cannot review ${item.reference} now.');
    final units = await _units(q, user);
    final spec = approvalSpecs[item.source.id]!;
    return db.inTransaction((t) async {
      final isOrder = item.source.id == 'sales-order';
      if (isOrder) {
        await _pendingOrder(t, actor, units, item);
        await _orderEvent(t, item.id, 'REVIEWED', 'PENDING_APPROVAL', note);
        await t('UPDATE sales_orders SET "updatedBy" = @by, "updatedAt" = now() WHERE id = @id::uuid', {'id': item.id, 'by': userId});
      }
      final maker = await _maker(t, spec, item.id);
      if (maker == null) {
        if (isOrder) return 'Review note saved.';
        throw ApprovalException('The note cannot be sent: ${item.createdBy ?? 'whoever made it'} has no login.');
      }
      await t('INSERT INTO user_notifications (id, "userId", kind, title, body, link) VALUES (gen_random_uuid(), @user::uuid, @kind, @title, @body, @link)', {
        'user': maker.id,
        'kind': 'review',
        'title': _cut('${item.source.label} ${item.reference}: review note', 200),
        'body': _cut('$note — $userName', 500),
        'link': '/employee/notifications',
      });
      return 'Review note sent to ${maker.name}.';
    });
  });

  /// The login of who made the document: the employee's, or the only login with the maker's name.
  Future<({String id, String name})?> _maker(Query t, DocSpec spec, String id) async {
    final ofEmployee = spec.by == approvalSpecs['employee-leave']!.by;
    final rows = await t(
      ofEmployee
          ? 'SELECT u.id::text AS id, u.name FROM ${spec.table} t JOIN employees e ON e.id = t."employeeId" JOIN users u ON u.id = e."userId" WHERE t.id = @id::uuid'
          : 'SELECT m.id::text AS id, m.name FROM ${spec.table} t JOIN users m ON lower(trim(m.name)) = lower(trim(${spec.by})) WHERE t.id = @id::uuid LIMIT 2',
      {'id': id},
    );
    return rows.length == 1 ? (id: rows.single['id'] as String, name: (rows.single['name'] as String).trim()) : null;
  }

  // ── Details ──

  static final _uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-', caseSensitive: false);

  /// A maker's name as shown: none when only an id no login has is kept.
  static String? makerName(Object? by) {
    final name = (by as String?)?.trim() ?? '';
    return name.isEmpty || _uuid.hasMatch(name) ? null : name;
  }

  /// The document in full, for its details page.
  Future<ApprovalDetails> details(ApprovalItem item) => _guard(() async {
    final spec = approvalSpecs[item.source.id]!;
    final id = {'id': item.id};
    const none = <Map<String, dynamic>>[];
    final [heads, lines, files] = await Future.wait([
      db.query(detailsSql(spec), id),
      if (spec.lines case final sql?) db.query(sql, id) else Future.value(none),
      if (spec.files case final sql?) db.query(sql, id) else Future.value(none),
    ]);
    final at = item.source.id == 'attendance-location' ? await place(item) : null;
    final head = heads.firstOrNull;
    if (head == null) throw ApprovalException('${item.reference} was not found. It may have been decided or removed.');
    List<DocValue> values(List<DocField> fields, String prefix) => [
      for (final (i, f) in fields.indexed)
        if (_shown(head['$prefix$i'], f.kind) case final v?) (label: f.label, value: v),
    ];
    return ApprovalDetails(
      createdBy: makerName(head['by']),
      createdAt: head['created'] as DateTime,
      fields: values(spec.fields, 'f'),
      amounts: values(spec.amounts, 'a'),
      linesTitle: spec.linesTitle,
      lines: [
        for (final l in lines) (title: l['title'] as String? ?? '', sub: l['sub'] as String?, label: l['label'] as String?, amount: l['amount'] as double?),
      ],
      files: [
        for (final f in files) (name: f['name'] as String, mime: f['mime'] as String, key: f['key'] as String),
      ],
      place: at,
    );
  });

  static String? _shown(Object? v, FieldKind kind) {
    if (v == null) return null;
    final text = switch (kind) {
      FieldKind.date => dayMonthYear(v as DateTime),
      FieldKind.money => taka(v as double),
      FieldKind.number => (v as double) == v.roundToDouble() ? v.toStringAsFixed(0) : '$v',
      FieldKind.text => _words((v as String).trim()),
    };
    return text.isEmpty ? null : text;
  }

  /// BANK_RECEIVE, as the ERP keeps some choices, reads "Bank Receive".
  static String _words(String v) => v.contains('_') && RegExp(r'^[A-Z]+(_[A-Z]+)+$').hasMatch(v) ? [for (final w in v.split('_')) w[0] + w.substring(1).toLowerCase()].join(' ') : v;
}

/// "08-12-2026".
String dayMonthYear(DateTime d) => '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';
