import 'dart:convert';
import 'dart:math' show max;

import '../core/database.dart';
import '../sales/sales_access.dart';
import '../sales/sales_pricing.dart' show round3, salesDay;
import 'transfer_api.dart' show TransferApi, TransferVehicle;
import 'transfer_request_api.dart';

/// The kinds of gate entries, as the ERP stores them.
const gateIn = 'Gate In', gateOut = 'Gate Out', gateVisitor = 'Visitor';
const gateKinds = [gateIn, gateOut, gateVisitor];

/// A reference that is only typed, with items added by hand.
const gateOthers = 'Others';

/// What goods at the gate may belong to, per kind (none for visitors).
const gateReferenceTypes = {
  gateIn: ['Purchase Order', 'Transfer In', gateOthers],
  gateOut: ['Stock Transfer', 'Sales Delivery', 'Return to Vendor', gateOthers],
};

double _num(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
String _cut(String v, int length) => v.length > length ? v.substring(0, length) : v;

class GateEntry {
  const GateEntry({required this.id, required this.number, required this.kind, required this.date, required this.at, this.leftAt, required this.closed, this.party = '', this.reference = '', this.remarks = '', this.createdBy = '', this.meta = const {}, this.lines = const []});
  final String id, number, reference, remarks, createdBy;

  /// One of [gateKinds].
  final String kind;

  /// The visitor, or whose goods they are.
  final String party;
  final DateTime date;

  /// When it was entered, and when the visitor left.
  final DateTime at;
  final DateTime? leftAt;
  final bool closed;
  final Map<String, String> meta;
  final List<TransferRequestLine> lines;

  bool get visitor => kind == gateVisitor;

  /// A visitor who has not left yet.
  bool get inside => visitor && !closed;
  String get status => visitor ? (inside ? 'Inside' : 'Exited') : (kind == gateOut ? 'Out' : 'In');

  String get office => meta['office'] ?? '';
  String get referenceType => meta['refType'] ?? '';
  String get vehicle => [meta['vehicleNo'] ?? '', meta['vehicleName'] ?? ''].where((v) => v.isNotEmpty).join(' · ');
  String get driver => [meta['driverName'] ?? '', meta['driverPhone'] ?? ''].where((v) => v.isNotEmpty).join(' · ');
  String get toVisit => meta['personToMeet'] ?? '';
  double get total => round3(lines.fold(0.0, (t, l) => t + l.qty));

  bool matches(String term) {
    final s = term.trim().toLowerCase();
    final within = visitor
        ? [number, party, meta['companyName'] ?? '', meta['contactNo'] ?? '', toVisit]
        : [number, reference, party, vehicle, driver];
    return s.isEmpty || within.any((v) => v.toLowerCase().contains(s));
  }
}

/// A document whose goods pass the gate, with what has not passed yet.
class GateReference {
  const GateReference({required this.number, required this.date, this.party = '', this.vehicleNo = '', this.driverName = '', this.driverPhone = '', this.lines = const []});
  final String number, party, vehicleNo, driverName, driverPhone;
  final DateTime date;
  final List<TransferRequestLine> lines;
}

class GateInput {
  const GateInput({
    required this.kind,
    required this.office,
    this.referenceType,
    this.reference = '',
    this.party = '',
    this.vehicleNo = '',
    this.vehicleName = '',
    this.driverName = '',
    this.driverPhone = '',
    this.contactNo = '',
    this.fromAddress = '',
    this.toVisit,
    this.idCardNo = '',
    this.remarks = '',
    this.lines = const [],
  });
  final String kind;
  final ({String id, String name})? office, toVisit;
  final String? referenceType;

  /// [party] is the visitor, or whose goods they are.
  final String reference, party, vehicleNo, vehicleName, driverName, driverPhone, contactNo, fromAddress, idCardNo, remarks;
  final List<TransferRequestLine> lines;
}

/// Inventory › Gate In Out, ported from the ERP's inventory.service.ts (GATE_PASS) and its
/// gate-in-out page: numbered `GP-<office><YY><MM><00001>`. Goods entries are complete when
/// saved and move no stock; a visitor stays "Inside" until marked as left.
class GateApi {
  GateApi(this.db, {required this.userId, Query? query, this.now})
      : _access = SalesAccess(db, userId: userId, query: query),
        _tx = query;
  final Database db;
  final String userId;
  final SalesAccess _access;
  final Query? _tx;
  final DateTime? now;

  late final requests = TransferRequestApi(db, userId: userId, query: _tx, now: now);
  late final _transfers = TransferApi(db, userId: userId, query: _tx, now: now);

  static const page = '/inventory/gate-in-out';

  DateTime get today => requests.today;

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Gate In Out', module: 'inventory', moduleName: 'Inventory');

  Future<T> _inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);
  static Query _filtered(Query t) => (sql, [params = const {}]) => t(sql, {for (final e in params.entries) if (RegExp('@${e.key}\\b').hasMatch(sql)) e.key: e.value});

  static List<Map<String, dynamic>> _json(Object? v) => (jsonDecode((v as String?) ?? '[]') as List).cast<Map<String, dynamic>>();

  static TransferRequestLine _line(Map<String, dynamic> l, double qty) =>
      TransferRequestLine(itemId: l['item'] as String, code: l['code'] as String, name: l['name'] as String, uom: l['uom'] as String, qty: qty, remarks: l['remarks'] as String?);

  /// The entries of the period, newest first (the ERP shows at most 1,000).
  Future<List<GateEntry>> list(SalesScope scope, {required DateTime from, required DateTime to}) => SalesAccess.guard(() async {
        if (to.isBefore(from)) throw SalesException('From Date must be on or before To Date.');
        final rows = await _access.q(
          '''
          SELECT d.id::text AS id, d.number, d.subtype AS kind, d."docDate" AS date, d."createdAt" AS at, d."completedAt" AS left_at, d.status::text AS status,
                 d."partyName" AS party, d.reference, d.remarks, d."createdBy" AS by, d.meta::text AS meta,
                 (SELECT json_agg(json_build_object('item', l."itemId", 'code', i.code, 'name', i.name, 'uom', i.uom, 'qty', l.qty, 'remarks', l.remarks) ORDER BY l."lineNo")
                    FROM inventory_document_lines l JOIN items i ON i.id = l."itemId" WHERE l."documentId" = d.id)::text AS lines
            FROM inventory_documents d
           WHERE d."businessUnitId" = @unit::uuid AND d.type::text = 'GATE_PASS' AND d."docDate" BETWEEN @from::date AND @to::date
           ORDER BY d."docDate" DESC, d."createdAt" DESC LIMIT 1000''',
          {'unit': scope.unit.id, 'from': salesDay(from), 'to': salesDay(to)},
        );
        return [
          for (final r in rows)
            GateEntry(
              id: r['id'] as String,
              number: r['number'] as String,
              kind: gateKinds.contains(r['kind']) ? r['kind'] as String : gateIn,
              date: r['date'] as DateTime,
              at: (r['at'] as DateTime).toLocal(),
              leftAt: (r['left_at'] as DateTime?)?.toLocal(),
              closed: r['status'] == 'COMPLETED',
              party: (r['party'] as String?) ?? '',
              reference: (r['reference'] as String?) ?? '',
              remarks: (r['remarks'] as String?) ?? '',
              createdBy: (r['by'] as String?) ?? '',
              meta: {
                for (final e in ((r['meta'] == null ? null : jsonDecode(r['meta'] as String)) as Map? ?? const {}).entries)
                  if (e.value != null && '${e.value}'.trim().isNotEmpty) '${e.key}': '${e.value}',
              },
              lines: [for (final l in _json(r['lines'])) _line(l, _num(l['qty']))],
            ),
        ];
      });

  // ── Form ───────────────────────────────────────────────────────────────────

  /// Employees and items to choose from, and the vehicles known so far.
  Future<({TransferRequestOptions base, List<TransferVehicle> vehicles})> options(SalesScope scope) async {
    final [base as TransferRequestOptions, vehicles as List<TransferVehicle>] = await Future.wait<Object>([requests.options(scope), _transfers.vehicles(scope)]);
    return (base: base, vehicles: vehicles);
  }

  /// The documents of each reference type: table, its office, the other party and its lines.
  static const _sources = {
    'Purchase Order': '''
      SELECT d.number, d."orderDate" AS date, d."createdAt" AS made, s.name AS party, NULL::text AS vehicle, NULL::text AS driver, NULL::text AS phone,
             (SELECT json_agg(json_build_object('item', l.item, 'code', i.code, 'name', i.name, 'uom', i.uom, 'qty', l.qty, 'received', l.received) ORDER BY l.no)
                FROM (SELECT "itemId" AS item, sum(quantity) AS qty, sum("receivedQuantity") AS received, min("lineNo") AS no FROM purchase_order_lines WHERE "orderId" = d.id GROUP BY 1) l JOIN items i ON i.id = l.item)::text AS lines
        FROM purchase_orders d JOIN suppliers s ON s.id = d."supplierId"
       WHERE d."businessUnitId" = @unit::uuid AND d."officeId" = @office::uuid AND d.status::text IN ('APPROVED', 'PARTIAL_RECEIVED', 'RECEIVED')''',
    'Transfer In': '''
      SELECT d.number, d."docDate" AS date, d."createdAt" AS made, fw.name AS party, d.meta->>'vehicleNo' AS vehicle, d.meta->>'driverName' AS driver, d.meta->>'driverPhone' AS phone, $_documentLines
        FROM inventory_documents d JOIN warehouses w ON w.id = d."toWarehouseId" LEFT JOIN warehouses fw ON fw.id = d."warehouseId"
       WHERE d."businessUnitId" = @unit::uuid AND d.type::text = 'TRANSFER' AND w."officeId" = @office::uuid AND d.status::text IN ('IN_TRANSIT', 'COMPLETED')''',
    'Stock Transfer': '''
      SELECT d.number, d."docDate" AS date, d."createdAt" AS made, tw.name AS party, d.meta->>'vehicleNo' AS vehicle, d.meta->>'driverName' AS driver, d.meta->>'driverPhone' AS phone, $_documentLines
        FROM inventory_documents d JOIN warehouses w ON w.id = d."warehouseId" LEFT JOIN warehouses tw ON tw.id = d."toWarehouseId"
       WHERE d."businessUnitId" = @unit::uuid AND d.type::text = 'TRANSFER' AND w."officeId" = @office::uuid AND d.status::text IN ('IN_TRANSIT', 'COMPLETED')''',
    'Sales Delivery': '''
      SELECT d.number, d."deliveryDate" AS date, d."createdAt" AS made, c.name AS party, d."vehicleNo" AS vehicle, coalesce(e.name, d."driverName") AS driver, coalesce(d."driverPhone", e.mobile) AS phone,
             (SELECT json_agg(json_build_object('item', l.item, 'code', i.code, 'name', i.name, 'uom', i.uom, 'qty', l.qty) ORDER BY l.no)
                FROM (SELECT "itemId" AS item, sum(qty) AS qty, min("lineNo") AS no FROM sales_delivery_lines WHERE "deliveryId" = d.id GROUP BY 1) l JOIN items i ON i.id = l.item)::text AS lines
        FROM sales_deliveries d JOIN customers c ON c.id = d."customerId" LEFT JOIN warehouses w ON w.id = d."warehouseId" LEFT JOIN employees e ON e.id = d."driverEmployeeId"
       WHERE d."businessUnitId" = @unit::uuid AND coalesce(d."officeId", w."officeId") = @office::uuid AND d.status::text = 'SUBMITTED' AND d."deletedAt" IS NULL''',
    'Return to Vendor': '''
      SELECT d.number, d."returnDate" AS date, d."createdAt" AS made, s.name AS party, NULL::text AS vehicle, NULL::text AS driver, NULL::text AS phone,
             (SELECT json_agg(json_build_object('item', l.item, 'code', i.code, 'name', i.name, 'uom', i.uom, 'qty', l.qty) ORDER BY l.no)
                FROM (SELECT "itemId" AS item, sum(qty) AS qty, min("lineNo") AS no FROM purchase_return_lines WHERE "returnId" = d.id GROUP BY 1) l JOIN items i ON i.id = l.item)::text AS lines
        FROM purchase_returns d JOIN suppliers s ON s.id = d."supplierId"
       WHERE d."businessUnitId" = @unit::uuid AND d."officeId" = @office::uuid AND d.status::text IN ('SUBMITTED', 'COMPLETED')''',
  };
  static const _documentLines = '''
             (SELECT json_agg(json_build_object('item', l.item, 'code', i.code, 'name', i.name, 'uom', i.uom, 'qty', l.qty) ORDER BY l.no)
                FROM (SELECT "itemId" AS item, sum(qty) AS qty, min("lineNo") AS no FROM inventory_document_lines WHERE "documentId" = d.id GROUP BY 1) l JOIN items i ON i.id = l.item)::text AS lines''';

  /// The latest documents of [type] in the office whose goods have not all passed this gate.
  Future<List<GateReference>> references(SalesScope scope, {required String kind, required String type, required String officeId}) => SalesAccess.guard(() async {
        final source = _sources[type];
        if (source == null) return const [];
        final rows = await _access.q('$source ORDER BY date DESC, made DESC LIMIT 200', {'unit': scope.unit.id, 'office': officeId});
        if (rows.isEmpty) return const [];
        final passed = <String, Map<String, double>>{};
        for (final p in await _access.q(
          '''SELECT d.reference AS number, l."itemId"::text AS item, sum(l.qty)::float8 AS qty FROM inventory_documents d JOIN inventory_document_lines l ON l."documentId" = d.id
              WHERE d."businessUnitId" = @unit::uuid AND d.type::text = 'GATE_PASS' AND d.subtype = @kind AND d.meta->>'refType' = @type AND d.reference = ANY(@numbers::text[]) GROUP BY 1, 2''',
          {'unit': scope.unit.id, 'kind': kind, 'type': type, 'numbers': [for (final r in rows) r['number'] as String]},
        )) {
          (passed[p['number'] as String] ??= {})[p['item'] as String] = _num(p['qty']);
        }
        String text(Object? v) => ((v as String?) ?? '').trim();
        return [
          for (final r in rows)
            if (remaining(_json(r['lines']), passed[r['number']] ?? const {}) case final lines?)
              GateReference(
                number: r['number'] as String,
                date: r['date'] as DateTime,
                party: text(r['party']),
                vehicleNo: text(r['vehicle']),
                driverName: text(r['driver']),
                driverPhone: text(r['phone']),
                lines: lines,
              ),
        ];
      });

  /// What of a document's [lines] has not passed the gate; null when all of it has. Goods that
  /// were received without a gate entry count as passed, unless that was the whole document:
  /// then its entry may still be written afterwards.
  static List<TransferRequestLine>? remaining(List<Map<String, dynamic>> lines, Map<String, double> passed) {
    if (lines.isEmpty) return const [];
    List<TransferRequestLine> left(double Function(Map<String, dynamic> l) gone) => [
          for (final l in lines)
            if (round3(_num(l['qty']) - gone(l)) case final qty when qty > 0) _line(l, qty),
        ];
    double entered(Map<String, dynamic> l) => passed[l['item']] ?? 0;
    final open = left((l) => max(entered(l), _num(l['received'])));
    if (open.isNotEmpty) return open;
    final unwritten = left(entered);
    return unwritten.isEmpty ? null : unwritten;
  }

  // ── Save ───────────────────────────────────────────────────────────────────

  static String? validate(GateInput i) {
    if (!gateKinds.contains(i.kind)) return 'Choose gate in, gate out or visitor.';
    if (i.office == null) return 'Select the office.';
    if (i.kind == gateVisitor) {
      if (i.party.trim().isEmpty) return 'Enter the visitor name.';
      if (i.toVisit == null) return 'Select who the visitor came to see.';
      return null;
    }
    if (!gateReferenceTypes[i.kind]!.contains(i.referenceType)) return 'Select the reference type.';
    if (i.referenceType != gateOthers && i.reference.trim().isEmpty) return 'Select the reference no.';
    if (i.lines.length > 200) return 'An entry can have at most 200 items.';
    if (i.lines.any((l) => round3(l.qty) <= 0)) return 'Every item needs a quantity greater than 0.';
    return null;
  }

  static Map<String, String> _metaOf(GateInput i) {
    final all = {
      'office': i.office!.name,
      'officeId': i.office!.id,
      if (i.kind == gateVisitor) ...{
        'contactNo': i.contactNo,
        'fromAddress': i.fromAddress,
        'personToMeet': i.toVisit!.name,
        'personToMeetId': i.toVisit!.id,
        'idCardNo': i.idCardNo,
      } else ...{
        'refType': i.referenceType!,
        'vehicleNo': i.vehicleNo,
        'vehicleName': i.vehicleName,
        'driverName': i.driverName,
        'driverPhone': i.driverPhone,
      },
    };
    return {for (final e in all.entries) if (e.value.trim().isNotEmpty) e.key: _cut(e.value.trim(), 200)};
  }

  /// Saves the entry and gives its number.
  Future<String> create(SalesScope scope, GateInput input) => SalesAccess.guard(() async {
        if (!scope.may('create')) throw SalesException('You do not have permission to create gate entries. Ask your administrator for it.');
        final invalid = validate(input);
        if (invalid != null) throw SalesException(invalid);
        final office = scope.offices.where((o) => o.id == input.office!.id).firstOrNull;
        if (office == null) throw SalesException('Office not found.');
        final visitor = input.kind == gateVisitor, lines = visitor ? const <TransferRequestLine>[] : input.lines;
        // Settled first: if the connection drops and the transaction runs again, an entry that
        // was already saved is found, never saved twice.
        final id = (await _access.one('SELECT gen_random_uuid()::text AS id'))!['id'] as String;
        return _inTx((raw) async {
          final t = _filtered(raw);
          final saved = (await t('SELECT number FROM inventory_documents WHERE id = @id::uuid', {'id': id})).firstOrNull;
          if (saved != null) return saved['number'] as String;

          if (lines.isNotEmpty) await checkInventoryItems(t, scope, [for (final l in lines) l.itemId], const []);
          final by = (await t('SELECT name FROM users WHERE id = @id', {'id': userId})).firstOrNull?['name'] as String? ?? userId;
          final number = await inventoryNumber(t, scope, type: 'GATE_PASS', prefix: 'GP-', officeName: office.name, date: today);
          String? text(String v, int length) => v.trim().isEmpty ? null : _cut(v.trim(), length);
          await t(
            '''INSERT INTO inventory_documents (id, "businessUnitId", type, subtype, number, "docDate", status, "partyName", reference, meta, remarks, "createdBy", "completedAt", "updatedAt")
               VALUES (@id::uuid, @unit::uuid, 'GATE_PASS', @kind, @number, @date::date, @status::text::"InventoryDocStatus", @party, @reference, @meta::text::jsonb, @remarks, @by,
                       CASE WHEN @status::text = 'COMPLETED' THEN now() END, now())''',
            {
              'id': id,
              'unit': scope.unit.id,
              'kind': input.kind,
              'number': number,
              'date': salesDay(today),
              'status': visitor ? 'PENDING' : 'COMPLETED',
              'party': text(input.party, 150),
              'reference': visitor ? null : text(input.reference, 100),
              'meta': jsonEncode(_metaOf(input)),
              'remarks': text(input.remarks, 500),
              'by': _cut(by, 150),
            },
          );
          if (lines.isNotEmpty) {
            await t(
              '''INSERT INTO inventory_document_lines (id, "documentId", "lineNo", "itemId", qty, remarks)
                 SELECT gen_random_uuid(), @id::uuid, (l->>'no')::int, (l->>'item')::uuid, (l->>'qty')::numeric, l->>'remarks' FROM jsonb_array_elements(@lines::text::jsonb) l''',
              {
                'id': id,
                'lines': jsonEncode([
                  for (final (i, l) in lines.indexed) {'no': i + 1, 'item': l.itemId, 'qty': round3(l.qty), if ((l.remarks ?? '').trim().isNotEmpty) 'remarks': _cut(l.remarks!.trim(), 300)},
                ]),
              },
            );
          }
          return number;
        });
      });

  /// The visitor has left.
  Future<void> markExit(SalesScope scope, GateEntry entry) => SalesAccess.guard(() async {
        if (!scope.may('edit')) throw SalesException('You do not have permission to close gate entries. Ask your administrator for it.');
        var ran = false;
        await _inTx((raw) async {
          final t = _filtered(raw);
          final p = {'id': entry.id, 'unit': scope.unit.id};
          final closed = await t(
            '''UPDATE inventory_documents SET status = 'COMPLETED', "completedAt" = now(), "updatedAt" = now()
                WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid AND type::text = 'GATE_PASS' AND status::text = 'PENDING' RETURNING number''',
            p,
          );
          // On a second run the first one may have been saved, with only its answer lost.
          if (closed.isEmpty && !ran) {
            final found = await t('''SELECT number FROM inventory_documents WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid AND type::text = 'GATE_PASS' ''', p);
            throw SalesException(found.isEmpty ? 'Gate entry not found.' : '${entry.number} is already closed.');
          }
          ran = true;
        });
      });
}
