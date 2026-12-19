import 'dart:convert';

import '../core/database.dart';
import '../sales/sales_access.dart';
import '../sales/sales_pricing.dart' show round3, salesDay;
import 'transfer_request_api.dart';

/// Who a requisition is for.
const requisitionForTypes = ['Employee', 'Department', 'Project'];

double _num(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
String _cut(String v, int max) => v.length > max ? v.substring(0, max) : v;

class StoreRequisitionLine {
  const StoreRequisitionLine({required this.itemId, required this.code, required this.name, required this.uom, required this.category, required this.batch, required this.qty, required this.issuedQty, this.remarks});
  final String itemId, code, name, uom, category;
  final bool batch;
  final double qty, issuedQty;
  final String? remarks;

  double get openQty => qty > issuedQty ? round3(qty - issuedQty) : 0;
}

class StoreRequisition {
  const StoreRequisition({
    required this.id,
    required this.number,
    required this.date,
    required this.expectedDate,
    required this.status,
    required this.forType,
    required this.forName,
    required this.forId,
    required this.officeId,
    required this.office,
    required this.warehouseId,
    required this.warehouse,
    required this.remarks,
    required this.reviewComment,
    this.reference,
    required this.createdBy,
    required this.reviewed,
    required this.lines,
  });
  final String id, number, forType, forName, office, warehouse, createdBy;
  final DateTime date;
  final DateTime? expectedDate;

  /// Pending, Approved, Completed, Rejected or Closed.
  final String status;
  final String? forId, officeId, warehouseId, remarks, reviewComment;

  /// The production order that raised it.
  final String? reference;

  /// An approver has already decided on it.
  final bool reviewed;
  final List<StoreRequisitionLine> lines;

  double get qty => round3(lines.fold(0.0, (t, l) => t + l.qty));

  /// Only what no approver has looked at yet may change.
  bool get editable => status == 'Pending' && !reviewed;

  bool matches(String term) {
    final s = term.trim().toLowerCase();
    return s.isEmpty || [number, remarks ?? '', status, forName].any((v) => v.toLowerCase().contains(s));
  }

  static String statusOf(String stored) => switch (stored) {
        'PENDING' => 'Pending',
        'APPROVED' => 'Approved',
        'COMPLETED' => 'Completed',
        'REJECTED' => 'Rejected',
        _ => 'Closed',
      };
}

/// What was requested and issued of one item.
typedef RequisitionSummary = ({String code, String name, String category, String uom, double requested, double issued, double pending});

typedef RequisitionParty = ({String id, String name});

class StoreRequisitionOptions {
  const StoreRequisitionOptions({required this.base, required this.departments, required this.projects, this.me, this.myOfficeId});

  /// Offices, warehouses, items and employees, as Transfer Request offers them.
  final TransferRequestOptions base;
  final List<String> departments;

  /// The active cost centers, named `<code> - <name>` as the ERP keeps them.
  final List<RequisitionParty> projects;

  /// The employee of this login, and their office.
  final RequisitionParty? me;
  final String? myOfficeId;
}

class StoreRequisitionInput {
  const StoreRequisitionInput({required this.date, required this.expectedDate, required this.forType, required this.party, required this.warehouseId, this.remarks = '', required this.lines});
  final DateTime date, expectedDate;
  final String forType;

  /// The employee, department or project; a department's id is its name.
  final RequisitionParty? party;
  final String? warehouseId;
  final String remarks;
  final List<TransferRequestLine> lines;
}

/// Inventory › Store Requisition, ported from the ERP's inventory.service.ts (listDocuments,
/// createDocument for STORE_REQUISITION): numbered `SR-<office><YY><MM><00001>`, saved PENDING
/// for the "Store Requisition" approval. Saving moves no stock; Store Issue does.
class StoreRequisitionApi {
  StoreRequisitionApi(this.db, {required this.userId, Query? query, DateTime? now})
      : requests = TransferRequestApi(db, userId: userId, query: query, now: now),
        _access = SalesAccess(db, userId: userId, query: query),
        _tx = query;
  final Database db;
  final String userId;

  /// The same warehouses, items, employees and stock as Transfer Request.
  final TransferRequestApi requests;
  final SalesAccess _access;
  final Query? _tx;

  static const page = '/inventory/store-requisition';

  DateTime get today => requests.today;

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Store Requisition', module: 'inventory', moduleName: 'Inventory');

  Future<T> _inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);
  static Query _filtered(Query t) => (sql, [params = const {}]) => t(sql, {for (final e in params.entries) if (RegExp('@${e.key}\\b').hasMatch(sql)) e.key: e.value});

  /// The unit's requisitions, newest first (at most 1,000, as in the ERP); [approved] gives
  /// only those that wait for stock.
  Future<List<StoreRequisition>> list(SalesScope scope, {bool approved = false}) => SalesAccess.guard(() async => [
        for (final r in await _access.q(
          '''
          SELECT d.id::text AS id, d.number, d."docDate" AS date, d."expectedDate" AS expected, d.status::text AS status, d.subtype, d."partyName" AS party, d.reference,
                 d.remarks, d."reviewComment" AS review, d."createdBy" AS by, d.meta::text AS meta, w.id::text AS warehouse_id, w.name AS warehouse, o.id::text AS office_id, o.name AS office,
                 EXISTS (SELECT 1 FROM document_approvals a WHERE a."documentId" = d.id::text) AS reviewed,
                 (SELECT json_agg(json_build_object('item', l."itemId", 'code', i.code, 'name', i.name, 'uom', i.uom, 'category', c.name, 'tracking', i.tracking, 'qty', l.qty, 'issued', l."processedQty", 'remarks', l.remarks) ORDER BY l."lineNo")
                    FROM inventory_document_lines l JOIN items i ON i.id = l."itemId" LEFT JOIN item_categories c ON c.id = i."categoryId" WHERE l."documentId" = d.id)::text AS lines
            FROM inventory_documents d LEFT JOIN warehouses w ON w.id = d."warehouseId" LEFT JOIN offices o ON o.id = w."officeId"
           WHERE d."businessUnitId" = @unit::uuid AND d.type::text = 'STORE_REQUISITION'${approved ? " AND d.status::text = 'APPROVED'" : ''}
           ORDER BY d."docDate" DESC, d."createdAt" DESC LIMIT 1000''',
          {'unit': scope.unit.id},
        ))
          _requisition(r),
      ]);

  static StoreRequisition _requisition(Map<String, dynamic> r) {
    final meta = ((r['meta'] == null ? null : jsonDecode(r['meta'] as String)) as Map?) ?? const {};
    final type = (r['subtype'] as String?) ?? '';
    return StoreRequisition(
      id: r['id'] as String,
      number: r['number'] as String,
      date: r['date'] as DateTime,
      expectedDate: r['expected'] as DateTime?,
      status: StoreRequisition.statusOf(r['status'] as String),
      forType: type,
      forName: (r['party'] as String?) ?? '',
      forId: switch (type) { 'Employee' => meta['employeeId'], 'Project' => meta['projectId'], _ => r['party'] } as String?,
      officeId: r['office_id'] as String?,
      office: (r['office'] ?? meta['officeName'] ?? '') as String,
      warehouseId: r['warehouse_id'] as String?,
      warehouse: (r['warehouse'] as String?) ?? '',
      remarks: r['remarks'] as String?,
      reviewComment: r['review'] as String?,
      reference: r['reference'] as String?,
      createdBy: r['by'] as String,
      reviewed: r['reviewed'] == true,
      lines: [
        for (final l in (jsonDecode((r['lines'] as String?) ?? '[]') as List).cast<Map<String, dynamic>>())
          StoreRequisitionLine(
            itemId: l['item'] as String,
            code: l['code'] as String,
            name: l['name'] as String,
            uom: l['uom'] as String,
            category: (l['category'] as String?) ?? 'Uncategorised',
            batch: l['tracking'] == 'BATCH',
            qty: _num(l['qty']),
            issuedQty: _num(l['issued']),
            remarks: l['remarks'] as String?,
          ),
      ],
    );
  }

  /// Requested against issued per item, in the period and (if given) the office; rejected
  /// requisitions do not count.
  static List<RequisitionSummary> summary(List<StoreRequisition> rows, {required DateTime from, required DateTime to, String? officeId}) {
    final byItem = <String, RequisitionSummary>{};
    final first = salesDay(from), last = salesDay(to);
    for (final r in rows) {
      final day = salesDay(r.date);
      if (r.status == 'Rejected' || (officeId != null && r.officeId != officeId) || day.compareTo(first) < 0 || day.compareTo(last) > 0) continue;
      for (final l in r.lines) {
        final was = byItem[l.itemId];
        final requested = round3((was?.requested ?? 0) + l.qty), issued = round3((was?.issued ?? 0) + l.issuedQty);
        byItem[l.itemId] = (code: l.code, name: l.name, category: l.category, uom: l.uom, requested: requested, issued: issued, pending: requested > issued ? round3(requested - issued) : 0);
      }
    }
    return byItem.values.toList();
  }

  Future<StoreRequisitionOptions> options(SalesScope scope) => SalesAccess.guard(() async {
        final unit = {'unit': scope.unit.id};
        final base = await requests.options(scope);
        final departments = await _access.q(
          '''SELECT DISTINCT e.department AS name FROM employees e JOIN offices o ON o.id = e."officeId"
              WHERE e."isActive" AND o."businessUnitId" = @unit::uuid AND trim(coalesce(e.department, '')) <> '' ORDER BY 1''',
          unit,
        );
        final projects = await _access.q(
          '''SELECT id::text AS id, code, name FROM cost_centers
              WHERE status = 'ACTIVE' AND ("officeId" IS NULL OR "officeId" IN (SELECT id FROM offices WHERE "businessUnitId" = @unit::uuid)) ORDER BY code''',
          unit,
        );
        final me = await _access.one('SELECT e.id::text AS id, e.name, e."officeId"::text AS office FROM employees e WHERE e."isActive" AND e."userId" = @user LIMIT 1', {'user': userId});
        final mine = base.employees.where((e) => e.id == me?['id']).firstOrNull;
        final office = me?['office'] as String?;
        return StoreRequisitionOptions(
          base: base,
          departments: [for (final d in departments) d['name'] as String],
          projects: [for (final p in projects) (id: p['id'] as String, name: '${p['code']} - ${p['name']}')],
          me: mine == null ? null : (id: mine.id, name: mine.name),
          myOfficeId: base.offices.any((o) => o.id == office) ? office : null,
        );
      });

  /// What is wrong with [input], or null.
  static String? validate(StoreRequisitionInput input) {
    if (!requisitionForTypes.contains(input.forType)) return 'Select who the requisition is for.';
    if (input.party == null) return 'Enter ${input.forType}.';
    if (input.warehouseId == null) return 'Select the warehouse.';
    if (input.lines.isEmpty) return 'Add at least one item.';
    if (input.lines.length > 200) return 'A requisition can have at most 200 items.';
    if (input.lines.any((l) => !(round3(l.qty) > 0))) return 'Quantities must be greater than 0.';
    return null;
  }

  Map<String, Object?> _fields(StoreRequisitionInput input, TransferWarehouse warehouse) {
    final remarks = input.remarks.trim(), party = input.party!;
    return {
      'expected': salesDay(input.expectedDate),
      'warehouse': warehouse.id,
      'subtype': input.forType,
      'party': _cut(party.name, 150),
      'remarks': remarks.isEmpty ? null : _cut(remarks, 500),
      'meta': jsonEncode({
        if (input.forType == 'Employee') 'employeeId': party.id,
        if (input.forType == 'Project') 'projectId': party.id,
        'officeName': warehouse.officeName,
      }),
    };
  }

  Future<TransferWarehouse> _check(Query t, SalesScope scope, StoreRequisitionInput input) async {
    final warehouse = (await requests.warehouses(t, scope)).where((w) => w.id == input.warehouseId).firstOrNull;
    if (warehouse == null) throw SalesException('Warehouse not found.');
    await checkInventoryItems(t, scope, [for (final l in input.lines) l.itemId], [warehouse]);
    return warehouse;
  }

  /// Writes the lines of a document, in their order.
  static Future<void> insertLines(Query t, String id, List<TransferRequestLine> lines) => t(
        '''INSERT INTO inventory_document_lines (id, "documentId", "lineNo", "itemId", qty, remarks)
           SELECT gen_random_uuid(), @id::uuid, (l->>'no')::int, (l->>'item')::uuid, (l->>'qty')::numeric, l->>'remarks' FROM jsonb_array_elements(@lines::text::jsonb) l''',
        {
          'id': id,
          'lines': jsonEncode([
            for (final (i, l) in lines.indexed) {'no': i + 1, 'item': l.itemId, 'qty': round3(l.qty), if ((l.remarks ?? '').trim().isNotEmpty) 'remarks': _cut(l.remarks!.trim(), 300)},
          ]),
        },
      );

  /// Saves a new requisition and gives its number.
  Future<String> create(SalesScope scope, StoreRequisitionInput input) => SalesAccess.guard(() async {
        if (!scope.may('create')) throw SalesException('You do not have permission to create store requisitions. Ask your administrator for it.');
        final invalid = validate(input);
        if (invalid != null) throw SalesException(invalid);
        // Settled first: if the connection drops and the transaction runs again, a requisition
        // that was already saved is found, not saved twice.
        final id = (await _access.one('SELECT gen_random_uuid()::text AS id'))!['id'] as String;
        return _inTx((raw) async {
          final t = _filtered(raw);
          final saved = (await t('SELECT number FROM inventory_documents WHERE id = @id::uuid', {'id': id})).firstOrNull;
          if (saved != null) return saved['number'] as String;
          final warehouse = await _check(t, scope, input);
          final by = (await t('SELECT name FROM users WHERE id = @id', {'id': userId})).firstOrNull?['name'] as String? ?? userId;
          final number = await inventoryNumber(t, scope, type: 'STORE_REQUISITION', prefix: 'SR-', officeName: warehouse.officeName, date: input.date);
          await t(
            '''INSERT INTO inventory_documents (id, "businessUnitId", type, number, "docDate", "expectedDate", "warehouseId", status, subtype, "partyName", meta, remarks, "createdBy", "updatedAt")
               VALUES (@id::uuid, @unit::uuid, 'STORE_REQUISITION', @number, @date::date, @expected::date, @warehouse::uuid, 'PENDING', @subtype, @party, @meta::text::jsonb, @remarks, @by, now())''',
            {'id': id, 'unit': scope.unit.id, 'number': number, 'date': salesDay(input.date), 'by': _cut(by, 150), ..._fields(input, warehouse)},
          );
          await insertLines(t, id, input.lines);
          return number;
        });
      });

  /// Changes a requisition no approver has decided on. Its number carries the office and the
  /// month, so those stay. (The ERP has no edit; it would only be rejected and raised again.)
  Future<void> update(SalesScope scope, StoreRequisition old, StoreRequisitionInput input) => SalesAccess.guard(() async {
        if (!scope.may('edit')) throw SalesException('You do not have permission to edit store requisitions. Ask your administrator for it.');
        final invalid = validate(input);
        if (invalid != null) throw SalesException(invalid);
        await _inTx((raw) async {
          final t = _filtered(raw);
          final p = {'id': old.id, 'unit': scope.unit.id};
          final now = (await t(
            '''SELECT status::text AS status, EXISTS (SELECT 1 FROM document_approvals a WHERE a."documentId" = d.id::text) AS reviewed
                 FROM inventory_documents d WHERE d.id = @id::uuid AND d.type::text = 'STORE_REQUISITION' AND d."businessUnitId" = @unit::uuid FOR UPDATE''',
            p,
          ))
              .firstOrNull;
          if (now == null) throw SalesException('Requisition not found.');
          if (now['status'] != 'PENDING' || now['reviewed'] == true) throw SalesException('${old.number} has been reviewed and can no longer be changed.');
          final warehouse = await _check(t, scope, input);
          if (old.officeId != null && warehouse.officeId != old.officeId) throw SalesException('Choose a warehouse of ${old.office}.');
          await t(
            '''UPDATE inventory_documents SET "expectedDate" = @expected::date, "warehouseId" = @warehouse::uuid, subtype = @subtype, "partyName" = @party, remarks = @remarks,
                      meta = (coalesce(meta, '{}'::jsonb) - 'employeeId' - 'projectId') || @meta::text::jsonb, "updatedAt" = now() WHERE id = @id::uuid''',
            {...p, ..._fields(input, warehouse)},
          );
          await t('DELETE FROM inventory_document_lines WHERE "documentId" = @id::uuid', p);
          await insertLines(t, old.id, input.lines);
        });
      });
}
