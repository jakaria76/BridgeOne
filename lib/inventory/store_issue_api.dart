import 'dart:convert';
import 'dart:typed_data';

import '../core/cloudinary.dart';
import '../core/database.dart';
import '../rtm/outlet_api.dart' show OutletFile;
import '../sales/sales_access.dart';
import '../sales/sales_pricing.dart' show round3, salesDay;
import 'inventory_stock.dart';
import 'store_requisition_api.dart';
import 'transfer_request_api.dart';

/// What stock is issued for against a requisition; a direct issue is always "Others".
const storeIssueTypes = ['Production', 'Maintenance', 'Others'];

double _num(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
String _cut(String v, int max) => v.length > max ? v.substring(0, max) : v;
String? _given(String? v) => (v ?? '').trim().isEmpty ? null : v!.trim();

/// [asked] is what the requisition asked of the item; null for a direct issue.
typedef StoreIssueLine = ({String itemId, String code, String name, String uom, bool batch, double qty, double? asked, String? remarks});

/// A batch / lot known to have come into a warehouse. The ERP keeps no stock per batch, so
/// [qty] is what came in, not what is left.
typedef KnownBatch = ({String code, double qty, DateTime? expiry});
typedef BatchQty = ({String code, double qty});

/// The line remark that names the batches issued: the ERP's "Batch: A", or "Batch: A (10), B (5)".
String? batchRemark(List<BatchQty> batches) => switch (batches) {
      [] => null,
      [final one] => 'Batch: ${one.code}',
      _ => 'Batch: ${[for (final b in batches) '${b.code} (${b.qty == b.qty.roundToDouble() ? b.qty.toStringAsFixed(0) : b.qty})'].join(', ')}',
    };

/// What [batchRemark] wrote, for a line of [qty].
List<BatchQty> batchesOf(String? remarks, double qty) {
  if (remarks == null || !remarks.startsWith('Batch:')) return const [];
  final text = remarks.substring(6).trim();
  final parts = [for (final p in text.split(', ')) RegExp(r'^(.+) \((\d+(?:\.\d+)?)\)$').firstMatch(p)];
  if (parts.length > 1 && !parts.contains(null)) return [for (final p in parts) (code: p![1]!, qty: double.parse(p[2]!))];
  return text.isEmpty ? const [] : [(code: text, qty: qty)];
}

/// A file picked for an issue: PDF, PNG, JPEG or WebP, up to 1 MB.
class IssueFile {
  IssueFile._(this.name, this.bytes, this.mimeType);
  final String name, mimeType;
  final Uint8List bytes;

  /// Its attachment id once uploaded, so that saving again does not upload it again.
  String? uploadedAs;

  static IssueFile of(String name, Uint8List bytes) {
    if (bytes.isEmpty) throw SalesException('The selected file is empty.');
    if (bytes.length > 1024 * 1024) throw SalesException('Attachments must be 1 MB or smaller.');
    final type = OutletFile.sniff(bytes);
    if (type == null) throw SalesException('Only PDF, PNG, JPEG or WebP files are allowed.');
    final clean = _cut(name.replaceAll(RegExp(r'[^\w.\- ()]'), '_'), 200);
    return IssueFile._(clean.isEmpty ? 'attachment' : clean, bytes, type);
  }
}

class StoreIssue {
  const StoreIssue({
    required this.id,
    required this.number,
    required this.date,
    required this.requisition,
    this.requisitionId,
    this.warehouseId,
    this.cancelled = false,
    required this.reference,
    required this.forType,
    required this.forName,
    required this.office,
    required this.warehouse,
    required this.remarks,
    required this.createdBy,
    required this.meta,
    required this.lines,
  });
  final String id, number, forType, forName, office, warehouse, createdBy;
  final DateTime date;

  /// The requisition's number; empty for a direct issue.
  final String requisition;
  final String? requisitionId, warehouseId;

  /// Deleted: the stock went back.
  final bool cancelled;

  /// The production document it belongs to; empty when none.
  final String reference;
  final String? remarks;

  /// The form's other fields: issueType, issueFor, receiveBy, createDate, attachmentName …
  final Map<String, String> meta;
  final List<StoreIssueLine> lines;

  double get qty => round3(lines.fold(0.0, (t, l) => t + l.qty));

  bool matches(String term) {
    final s = term.trim().toLowerCase();
    return s.isEmpty || [number, requisition.isEmpty ? 'Direct' : requisition, reference, forName, remarks ?? ''].any((v) => v.toLowerCase().contains(s));
  }
}

class StoreIssueOptions {
  const StoreIssueOptions({required this.base, required this.expenseHeads, required this.costs});

  /// Offices, warehouses, items, employees, departments and projects, as Store Requisition offers them.
  final StoreRequisitionOptions base;

  /// "Issue For": the expense accounts, named `<code> - <name>`.
  final List<RequisitionParty> expenseHeads;

  /// The cost price of each item that has one.
  final Map<String, double> costs;
}

class StoreIssueInput {
  /// The Direct Store Issue form; it may still fulfil a [requisition] (Requisition Code).
  const StoreIssueInput.direct({required this.date, required DateTime this.createDate, required this.forType, required this.party, required this.warehouseId, required this.issueFor, this.receiveBy, this.remarks = '', this.file, this.requisition, required this.lines})
      : direct = true,
        issueType = 'Others';

  /// Stock given out against an approved requisition: who it is for and where it comes from
  /// are the requisition's.
  StoreIssueInput.against(StoreRequisition this.requisition, {required this.date, required this.issueType, this.receiveBy, this.file, required this.lines})
      : direct = false,
        createDate = null,
        forType = requisition.forType,
        party = requisition.forName.isEmpty ? null : (id: requisition.forId ?? requisition.forName, name: requisition.forName),
        warehouseId = requisition.warehouseId,
        issueFor = null,
        remarks = requisition.remarks ?? '';
  final bool direct;
  final StoreRequisition? requisition;
  final IssueFile? file;
  final DateTime date;
  final DateTime? createDate;
  final String forType, issueType, remarks;

  /// The employee, department or project; a department's id is its name.
  final RequisitionParty? party, issueFor, receiveBy;
  final String? warehouseId;
  final List<TransferRequestLine> lines;
}

/// Inventory › Store Issue, ported from the ERP's inventory.service.ts (createDocument for
/// STORE_ISSUE): numbered `SI-<office><YY><MM><00001>`, with no approval. Saving takes the
/// stock out of the warehouse at once and counts it on the requisition and, when that came
/// from a production order, on the order's materials.
class StoreIssueApi {
  StoreIssueApi(this.db, {required this.userId, Query? query, DateTime? now, this.store})
      : requisitions = StoreRequisitionApi(db, userId: userId, query: query, now: now),
        _access = SalesAccess(db, userId: userId, query: query),
        _tx = query;
  final Database db;
  final String userId;
  final StoreRequisitionApi requisitions;

  /// Where attachments go; null when the app has no file storage set up.
  final CloudinaryStore? store;
  final SalesAccess _access;
  final Query? _tx;

  static const page = '/inventory/store-issue';

  DateTime get today => requisitions.today;

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Store Issue', module: 'inventory', moduleName: 'Inventory');

  Future<T> _inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);
  static Query _filtered(Query t) => (sql, [params = const {}]) => t(sql, {for (final e in params.entries) if (RegExp('@${e.key}\\b').hasMatch(sql)) e.key: e.value});

  /// The requisitions that wait for stock, whatever their date.
  Future<List<StoreRequisition>> approved(SalesScope scope) => requisitions.list(scope, approved: true);

  Future<Map<String, double>> stock(SalesScope scope, String warehouseId) => requisitions.requests.stock(scope, warehouseId);

  /// The unit's issues, newest first (at most 1,000, as in the ERP).
  Future<List<StoreIssue>> issued(SalesScope scope) => SalesAccess.guard(() async => [
        for (final r in await _access.q(
          '''
          SELECT d.id::text AS id, d.number, d."docDate" AS date, d.status::text AS status, d."requestId"::text AS requisition_id, d."warehouseId"::text AS warehouse_id, d.subtype, d."partyName" AS party, d.reference, d.remarks, d."createdBy" AS by, d.meta::text AS meta,
                 r.number AS requisition, w.name AS warehouse, o.name AS office,
                 (SELECT json_agg(json_build_object('item', l."itemId", 'code', i.code, 'name', i.name, 'uom', i.uom, 'tracking', i.tracking, 'qty', l.qty, 'remarks', l.remarks,
                         'asked', (SELECT sum(a.qty) FROM inventory_document_lines a WHERE a."documentId" = d."requestId" AND a."itemId" = l."itemId")) ORDER BY l."lineNo")
                    FROM inventory_document_lines l JOIN items i ON i.id = l."itemId" WHERE l."documentId" = d.id)::text AS lines
            FROM inventory_documents d LEFT JOIN inventory_documents r ON r.id = d."requestId"
            LEFT JOIN warehouses w ON w.id = d."warehouseId" LEFT JOIN offices o ON o.id = w."officeId"
           WHERE d."businessUnitId" = @unit::uuid AND d.type::text = 'STORE_ISSUE'
           ORDER BY d."docDate" DESC, d."createdAt" DESC LIMIT 1000''',
          {'unit': scope.unit.id},
        ))
          () {
            final meta = {
              for (final e in ((r['meta'] == null ? null : jsonDecode(r['meta'] as String)) as Map? ?? const {}).entries)
                if (_given('${e.value ?? ''}') != null) '${e.key}': '${e.value}',
            };
            return StoreIssue(
              id: r['id'] as String,
              number: r['number'] as String,
              date: r['date'] as DateTime,
              requisition: (r['requisition'] as String?) ?? '',
              requisitionId: r['requisition_id'] as String?,
              warehouseId: r['warehouse_id'] as String?,
              cancelled: r['status'] == 'CANCELLED',
              reference: (r['reference'] as String?) ?? '',
              forType: (r['subtype'] as String?) ?? '',
              forName: (r['party'] as String?) ?? '',
              office: (r['office'] as String?) ?? meta['officeName'] ?? '',
              warehouse: (r['warehouse'] as String?) ?? '',
              remarks: r['remarks'] as String?,
              createdBy: r['by'] as String,
              meta: meta,
              lines: [
                for (final l in (jsonDecode((r['lines'] as String?) ?? '[]') as List).cast<Map<String, dynamic>>())
                  (itemId: l['item'] as String, code: l['code'] as String, name: l['name'] as String, uom: l['uom'] as String, batch: l['tracking'] == 'BATCH', qty: _num(l['qty']), asked: l['asked'] == null ? null : _num(l['asked']), remarks: l['remarks'] as String?),
              ],
            );
          }(),
      ]);

  Future<StoreIssueOptions> options(SalesScope scope) => SalesAccess.guard(() async {
        final [base as StoreRequisitionOptions, heads as List<Map<String, dynamic>>, costs as List<Map<String, dynamic>>] = await Future.wait<Object>([
          requisitions.options(scope),
          _access.q('''SELECT id::text AS id, code, name FROM accounts WHERE "accountType"::text = 'EXPENSE' AND NOT "isGroup" AND status::text = 'ACTIVE' ORDER BY code'''),
          _access.q('SELECT id::text AS id, "purchasePrice"::float8 AS cost FROM items WHERE "businessUnitId" = @unit::uuid AND "isActive" AND "purchasePrice" IS NOT NULL', {'unit': scope.unit.id}),
        ]);
        return StoreIssueOptions(
          base: base,
          expenseHeads: [for (final a in heads) (id: a['id'] as String, name: '${a['code']} - ${a['name']}')],
          costs: {for (final c in costs) c['id'] as String: _num(c['cost'])},
        );
      });

  /// The batches of [itemId] that came into [warehouseId] (goods receipts, production and
  /// opening stock), newest first.
  Future<List<KnownBatch>> batches(SalesScope scope, String warehouseId, String itemId) => SalesAccess.guard(() async => [
        for (final r in await _access.q(
          '''
          SELECT code, sum(qty)::float8 AS qty, max(expiry) AS expiry FROM ($knownBatches) b
           WHERE wh = @wh::uuid AND item = @item::uuid AND code <> '' GROUP BY code ORDER BY max(at) DESC, code LIMIT 200''',
          {'unit': scope.unit.id, 'wh': warehouseId, 'item': itemId},
        ))
          (code: r['code'] as String, qty: round3(_num(r['qty'])), expiry: (r['expiry'] as DateTime?)?.toLocal()),
      ]);

  /// The attached file of [issue], as the ERP stored it.
  Future<({String name, String mimeType, Uint8List bytes})> attachment(StoreIssue issue) => SalesAccess.guard(() async {
        const elsewhere = 'This file cannot be opened in the app. Open it in the ERP.';
        final row = await _access.one('SELECT "storageKey" AS key, "originalName" AS name, "mimeType" AS mime FROM accounts_attachments WHERE id::text = @id', {'id': issue.meta['attachment']});
        final key = row?['key'] as String?;
        if (key == null || !key.startsWith('inventory/store-issue/') || store == null) throw SalesException(elsewhere);
        try {
          final bytes = await store!.get(key);
          if (bytes == null) throw SalesException(elsewhere);
          return (name: row!['name'] as String, mimeType: row['mime'] as String, bytes: bytes);
        } on CloudinaryException catch (e) {
          throw SalesException(e.message.replaceAll('photo', 'file'));
        }
      });

  /// What is wrong with [input], or null.
  static String? validate(StoreIssueInput input) {
    if (input.direct) {
      if (!requisitionForTypes.contains(input.forType)) return 'Select the user type.';
      if (input.party == null) return 'Enter ${input.forType}.';
    }
    if (input.warehouseId == null) return 'Select the warehouse.';
    if (input.direct && input.issueFor == null) return 'Enter Issue For.';
    if (input.lines.isEmpty) return input.direct ? 'Add at least one item.' : 'Enter Issue Quantity for at least one item.';
    if (input.lines.length > 200) return 'An issue can have at most 200 items.';
    if (input.lines.any((l) => !(round3(l.qty) > 0))) return 'Quantities must be greater than 0.';
    for (final l in input.lines) {
      if ((l.remarks ?? '').length > 300) return '${l.name}: too many batches for one issue.';
    }
    return null;
  }

  /// The ERP's two forms keep different fields.
  static Map<String, String> _metaOf(StoreIssueInput i, String office) {
    final direct = i.direct, file = i.file, party = i.party, issueFor = i.issueFor, receiver = i.receiveBy;
    final meta = {
      if (direct) ...{
        'createDate': salesDay(i.createDate!),
        if (i.forType == 'Employee') 'employeeId': party!.id,
        if (i.forType == 'Project') 'projectId': party!.id,
        if (issueFor != null) ...{'issueFor': issueFor.name, 'issueForId': issueFor.id},
        if (receiver != null) 'receiveById': receiver.id,
        'officeName': office,
      },
      'issueType': i.issueType,
      if (receiver != null) 'receiveBy': receiver.name,
      if (file != null) ...{'attachment': file.uploadedAs!, 'attachmentName': file.name},
    };
    return {for (final e in meta.entries) e.key: _cut(e.value.trim(), 200)};
  }

  /// Uploads [file] under the key the ERP would give it. Its row is written with the issue.
  Future<void> _upload(IssueFile file) async {
    if (file.uploadedAs != null) return;
    if (store == null) throw SalesException('File upload is not set up in this app. Save without the file, or ask your administrator.');
    final id = (await _access.one('SELECT gen_random_uuid()::text AS id'))!['id'] as String;
    try {
      await store!.put('inventory/store-issue/$id', file.bytes);
    } on CloudinaryException catch (e) {
      throw SalesException(e.message.replaceAll('photo', 'file'));
    }
    file.uploadedAs = id;
  }

  /// Gives the stock out and gives the issue's number.
  Future<String> create(SalesScope scope, StoreIssueInput input) => SalesAccess.guard(() async {
        if (!scope.may('create')) throw SalesException('You do not have permission to issue stock. Ask your administrator for it.');
        final invalid = validate(input);
        if (invalid != null) throw SalesException(invalid);
        // Settled first: if the connection drops and the transaction runs again, an issue that
        // was already saved is found, so the stock never goes out twice.
        final id = (await _access.one('SELECT gen_random_uuid()::text AS id'))!['id'] as String;
        final file = input.file;
        if (file != null) await _upload(file);
        return _inTx((raw) async {
          final t = _filtered(raw);
          final saved = (await t('SELECT number FROM inventory_documents WHERE id = @id::uuid', {'id': id})).firstOrNull;
          if (saved != null) return saved['number'] as String;

          final warehouse = (await requisitions.requests.warehouses(t, scope)).where((w) => w.id == input.warehouseId).firstOrNull;
          if (warehouse == null) throw SalesException('Warehouse not found.');
          await checkInventoryItems(t, scope, [for (final l in input.lines) l.itemId], [warehouse]);
          final by = (await t('SELECT name FROM users WHERE id = @id', {'id': userId})).firstOrNull?['name'] as String? ?? userId;
          final number = await inventoryNumber(t, scope, type: 'STORE_ISSUE', prefix: 'SI-', officeName: warehouse.officeName, date: input.date);

          // Locks are taken in the ERP's order (number, warehouse, requisition), so the two never block each other.
          await lockStock(t, [warehouse.id]);
          final asked = qtyByItem([for (final l in input.lines) (l.itemId, l.qty)]);
          final from = input.requisition;
          final request = from == null ? null : await openStockRequest(t, scope, id: from.id, type: 'STORE_REQUISITION', notFound: 'Requisition not found.', fromId: warehouse.id, asked: asked);

          if (file != null) {
            await t(
              'INSERT INTO accounts_attachments (id, "storageKey", "originalName", "mimeType", size, "createdBy") VALUES (@id::uuid, @key, @name, @mime, @size, @by)',
              {'id': file.uploadedAs, 'key': 'inventory/store-issue/${file.uploadedAs}', 'name': file.name, 'mime': file.mimeType, 'size': file.bytes.length, 'by': _cut(by, 150)},
            );
          }
          final party = _given(input.party?.name), remarks = _given(input.remarks);
          await t(
            '''INSERT INTO inventory_documents (id, "businessUnitId", type, number, "docDate", "warehouseId", "requestId", status, subtype, "partyName", reference, meta, remarks, "createdBy", "completedAt", "updatedAt")
               VALUES (@id::uuid, @unit::uuid, 'STORE_ISSUE', @number, @date::date, @warehouse::uuid, @request::uuid, 'COMPLETED', @subtype, @party, @reference, @meta::text::jsonb, @remarks, @by, now(), now())''',
            {
              'id': id,
              'unit': scope.unit.id,
              'number': number,
              'date': salesDay(input.date),
              'warehouse': warehouse.id,
              'request': request?.id,
              'subtype': _given(input.forType),
              'party': party == null ? null : _cut(party, 150),
              'reference': request?.reference,
              'meta': jsonEncode(_metaOf(input, warehouse.officeName)),
              'remarks': remarks == null ? null : _cut(remarks, 500),
              'by': _cut(by, 150),
            },
          );
          await StoreRequisitionApi.insertLines(t, id, input.lines);
          await postStock(t, scope, id: id, number: number, date: input.date, by: by, moves: [
            for (final l in input.lines) (warehouse: warehouse.id, item: l.itemId, qty: -round3(l.qty), source: 'STORE_ISSUE'),
          ]);
          if (request != null) {
            await fulfilRequest(t, request, asked);
            if (request.reference != null) await _countOnOrder(t, scope, request.reference!, asked);
          }
          return number;
        });
      });

  /// Deletes an issue saved by mistake (the ERP has no such action). Nothing is erased: the
  /// issue is marked cancelled, its stock goes back on the same date, its requisition opens
  /// again and the production order's materials count down. Refused once Accounts has posted it
  /// or production has used the materials.
  Future<void> delete(SalesScope scope, StoreIssue issue) => SalesAccess.guard(() async {
        if (!scope.may('delete')) throw SalesException('You do not have permission to delete store issues. Ask your administrator for it.');
        var ran = false;
        await _inTx((raw) async {
          final t = _filtered(raw);
          final p = {'id': issue.id, 'unit': scope.unit.id};
          if (issue.warehouseId == null || !(await requisitions.requests.warehouses(t, scope)).any((w) => w.id == issue.warehouseId)) throw SalesException('Warehouse not found.');
          await lockStock(t, [issue.warehouseId!]);
          final d = (await t(
            '''SELECT number, status::text AS status, "docDate" AS date, "requestId"::text AS request, remarks FROM inventory_documents
                WHERE id = @id::uuid AND type::text = 'STORE_ISSUE' AND "businessUnitId" = @unit::uuid FOR UPDATE''',
            p,
          ))
              .firstOrNull;
          if (d == null) throw SalesException('Store issue not found.');
          final number = d['number'] as String;
          if (d['status'] != 'COMPLETED') {
            // The first try was saved and only its answer was lost.
            if (ran) return;
            throw SalesException('$number has already been deleted.');
          }
          final voucher = (await t('''SELECT "voucherNumber" AS number FROM journal_vouchers WHERE "sourceType" = 'INVENTORY' AND "sourceId" = @id::uuid LIMIT 1''', {'id': issue.id})).firstOrNull;
          if (voucher != null) throw SalesException('$number is already posted in Accounts (${voucher['number']}), so it cannot be deleted.');

          final lines = await t('SELECT "itemId"::text AS item, qty::float8 AS qty FROM inventory_document_lines WHERE "documentId" = @id::uuid ORDER BY "lineNo"', {'id': issue.id});
          final returned = qtyByItem([for (final l in lines) (l['item'] as String, _num(l['qty']))]);
          if (d['request'] != null) {
            final order = await reopenRequest(t, scope, d['request'] as String, returned);
            if (order != null) await _countOnOrder(t, scope, order, returned, back: true);
          }
          final by = (await t('SELECT name FROM users WHERE id = @id', {'id': userId})).firstOrNull?['name'] as String? ?? userId;
          await postStock(t, scope, id: issue.id, number: number, date: d['date'] as DateTime, by: by, moves: [
            for (final e in returned.entries) (warehouse: issue.warehouseId!, item: e.key, qty: e.value, source: 'STORE_ISSUE'),
          ]);
          // The ERP's list has no status column: the remarks say it there.
          await t(
            '''UPDATE inventory_documents SET status = 'CANCELLED', "completedAt" = NULL, "reviewComment" = @comment, remarks = @remarks, "updatedAt" = now() WHERE id = @id::uuid''',
            {'id': issue.id, 'comment': _cut('Cancelled by $by', 500), 'remarks': _cut(['CANCELLED', ?_given(d['remarks'] as String?)].join(' · '), 500)},
          );
          ran = true;
        });
      });

  /// Adds what was issued to the materials of production order [number], if there is one;
  /// [back] takes it off again, unless production has used it.
  static Future<void> _countOnOrder(Query t, SalesScope scope, String number, Map<String, double> asked, {bool back = false}) async {
    final materials = await t(
      '''SELECT DISTINCT ON (m."itemId") m.id::text AS id, m."itemId"::text AS item, (m."issueQty" - m."usedQty" - m."returnQty")::float8 AS unused FROM production_order_materials m JOIN production_orders o ON o.id = m."orderId"
          WHERE o."businessUnitId" = @unit::uuid AND o.number = @number ORDER BY m."itemId", m."lineNo" DESC''',
      {'unit': scope.unit.id, 'number': number},
    );
    for (final m in materials) {
      final qty = asked[m['item']] ?? 0;
      if (qty > 0 && back && _num(m['unused']) + 1e-6 < qty) throw SalesException('Materials of this issue are already used in production order $number, so it cannot be deleted.');
      if (qty > 0) await t('UPDATE production_order_materials SET "issueQty" = "issueQty" + @qty::text::numeric WHERE id = @id::uuid', {'id': m['id'], 'qty': '${round3(back ? -qty : qty)}'});
    }
  }
}
