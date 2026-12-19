import 'dart:convert';

import '../core/database.dart';
import '../sales/sales_access.dart';
import '../sales/sales_pricing.dart' show round3, salesDay;
import 'transfer_request_api.dart';

/// The ERP's types of a stock update, and what the app calls them: the ERP's "Damage" is a disposal.
const adjustmentTypes = {'Stock Adjustment': 'Stock Adjustment', 'Damage': 'Dispose', 'Stock Audit': 'Stock Audit'};
const adjustmentStatuses = ['Approved', 'In Review', 'Pending', 'Closed', 'Rejected'];

/// Offered before any reason was used; typed ones join them.
const _firstReasons = ['Counting Difference', 'Damaged', 'Expired', 'Lost'];

double _num(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
String _cut(String v, int max) => v.length > max ? v.substring(0, max) : v;

String _plain(double v) {
  final r = round3(v);
  return r == r.roundToDouble() ? r.toStringAsFixed(0) : '$r';
}

/// An item of an adjustment: what the system had and what is really there.
class AdjustmentLine {
  const AdjustmentLine({required this.item, required this.system, required this.physical, this.reason = ''});
  final TransferItem item;
  final double system, physical;
  final String reason;

  /// What changes in the stock: below 0 goes out.
  double get change => round3(physical - system);

  /// Kept on the line, so a reviewer sees the count behind the change.
  String get remarks => _cut([if (reason.trim().isNotEmpty) _cut(reason.trim().replaceAll('|', '/'), 200), 'System ${_plain(system)}', 'Physical ${_plain(physical)}'].join(' | '), 300);
}

class StockAdjustment {
  const StockAdjustment({required this.id, required this.number, required this.type, required this.date, required this.createdAt, required this.office, required this.warehouse, required this.status, required this.createdBy, this.actionBy = '', this.remarks = '', this.reviewComment = '', this.disposeGl = '', this.lines = const []});
  final String id, number, office, warehouse, createdBy, actionBy, remarks, reviewComment, disposeGl;

  /// As the ERP stores it: a key of [adjustmentTypes].
  final String type;
  final DateTime date, createdAt;

  /// One of [adjustmentStatuses].
  final String status;

  /// Signed quantities.
  final List<TransferRequestLine> lines;

  String get typeName => adjustmentTypes[type] ?? type;
  double get net => round3(lines.fold(0.0, (t, l) => t + l.qty));

  bool matches(String term) {
    final s = term.trim().toLowerCase();
    return s.isEmpty || [number, remarks, warehouse, createdBy, actionBy, for (final l in lines) l.name].any((v) => v.toLowerCase().contains(s));
  }

  static String statusOf(String stored, String review) => switch (stored) {
        'COMPLETED' || 'APPROVED' => 'Approved',
        'REJECTED' => 'Rejected',
        'CANCELLED' => 'Closed',
        _ => review.isNotEmpty ? 'In Review' : 'Pending',
      };
}

typedef AdjustmentGl = ({String id, String name});

class AdjustmentInput {
  const AdjustmentInput({required this.dispose, required this.date, required this.warehouseId, this.gl, this.remarks = '', required this.lines});
  final bool dispose;
  final DateTime date;
  final String? warehouseId;

  /// The expense account of a disposal.
  final AdjustmentGl? gl;
  final String remarks;
  final List<AdjustmentLine> lines;
}

/// Inventory › Stock Adjustment, ported from the ERP's inventory.service.ts (STOCK_UPDATE):
/// numbered `IA-<office><YY><MM><00001>` and saved PENDING. The stock changes only when the
/// "Stock Adjustment" approval is given.
class AdjustmentApi {
  AdjustmentApi(this.db, {required this.userId, Query? query, this.now})
      : _access = SalesAccess(db, userId: userId, query: query),
        _tx = query;
  final Database db;
  final String userId;
  final SalesAccess _access;
  final Query? _tx;
  final DateTime? now;

  late final requests = TransferRequestApi(db, userId: userId, query: _tx, now: now);
  DateTime get today => requests.today;

  Future<SalesScope> scope() => _access.scope(page: '/inventory/stock-adjustment', title: 'Stock Adjustment', module: 'inventory', moduleName: 'Inventory');

  Future<T> _inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);
  static Query _filtered(Query t) => (sql, [params = const {}]) => t(sql, {for (final e in params.entries) if (RegExp('@${e.key}\\b').hasMatch(sql)) e.key: e.value});

  /// The adjustments of the period, newest first (the ERP shows at most 1,000).
  Future<List<StockAdjustment>> list(SalesScope scope, {required DateTime from, required DateTime to}) => SalesAccess.guard(() async {
        if (to.isBefore(from)) throw SalesException('From Date must be on or before To Date.');
        final rows = await _access.q(
          '''
          SELECT d.id::text AS id, d.number, d.subtype AS type, d."docDate" AS date, d."createdAt" AS made, d.status::text AS status, d.remarks, d."reviewComment" AS review,
                 d."createdBy" AS by, d."approvedBy" AS action_by, d.meta->>'disposeGl' AS gl, w.name AS warehouse, o.name AS office,
                 (SELECT json_agg(json_build_object('item', l."itemId", 'code', i.code, 'name', i.name, 'uom', i.uom, 'qty', l.qty, 'remarks', l.remarks) ORDER BY l."lineNo")
                    FROM inventory_document_lines l JOIN items i ON i.id = l."itemId" WHERE l."documentId" = d.id)::text AS lines
            FROM inventory_documents d LEFT JOIN warehouses w ON w.id = d."warehouseId" LEFT JOIN offices o ON o.id = w."officeId"
           WHERE d."businessUnitId" = @unit::uuid AND d.type::text = 'STOCK_UPDATE' AND d."docDate" BETWEEN @from::date AND @to::date
           ORDER BY d."docDate" DESC, d."createdAt" DESC LIMIT 1000''',
          {'unit': scope.unit.id, 'from': salesDay(from), 'to': salesDay(to)},
        );
        String text(Object? v) => ((v as String?) ?? '').trim();
        return [
          for (final r in rows)
            StockAdjustment(
              id: r['id'] as String,
              number: r['number'] as String,
              type: text(r['type']),
              date: r['date'] as DateTime,
              createdAt: (r['made'] as DateTime).toLocal(),
              office: text(r['office']),
              warehouse: text(r['warehouse']),
              status: StockAdjustment.statusOf(r['status'] as String, text(r['review'])),
              createdBy: text(r['by']),
              actionBy: text(r['action_by']),
              remarks: text(r['remarks']),
              reviewComment: text(r['review']),
              disposeGl: text(r['gl']),
              lines: [
                for (final l in (jsonDecode((r['lines'] as String?) ?? '[]') as List).cast<Map<String, dynamic>>())
                  TransferRequestLine(itemId: l['item'] as String, code: l['code'] as String, name: l['name'] as String, uom: l['uom'] as String, qty: _num(l['qty']), remarks: l['remarks'] as String?),
              ],
            ),
        ];
      });

  /// What the forms choose from: the expense accounts for a disposal, and the reasons used so far.
  Future<({TransferRequestOptions base, List<AdjustmentGl> accounts, List<String> reasons})> options(SalesScope scope) => SalesAccess.guard(() async {
        final [base as TransferRequestOptions, accounts as List<Map<String, dynamic>>, used as List<Map<String, dynamic>>] = await Future.wait<Object>([
          requests.options(scope),
          _access.q('''SELECT id::text AS id, code, name FROM accounts WHERE "accountType"::text = 'EXPENSE' AND NOT "isGroup" AND status::text = 'ACTIVE' ORDER BY code'''),
          _access.q(
            '''SELECT DISTINCT trim(split_part(l.remarks, '|', 1)) AS reason FROM inventory_document_lines l JOIN inventory_documents d ON d.id = l."documentId"
                WHERE d."businessUnitId" = @unit::uuid AND d.type::text = 'STOCK_UPDATE' AND trim(split_part(l.remarks, '|', 1)) <> '' AND l.remarks NOT LIKE 'System %' LIMIT 200''',
            {'unit': scope.unit.id},
          ),
        ]);
        return (
          base: base,
          accounts: [for (final a in accounts) (id: a['id'] as String, name: '${a['code']} - ${a['name']}')],
          reasons: {..._firstReasons, for (final r in used) r['reason'] as String}.toList()..sort(),
        );
      });

  static String? validate(AdjustmentInput i) {
    if (i.warehouseId == null) return 'Select the warehouse.';
    if (i.dispose && i.gl == null) return 'Select the dispose GL.';
    if (i.lines.isEmpty) return 'Add at least one item.';
    if (i.lines.length > 200) return 'An adjustment can have at most 200 items.';
    for (final l in i.lines) {
      if (l.change == 0) return '${l.item.name}: the quantity does not change.';
      if (l.physical < 0 || (i.dispose && l.change > 0)) return '${l.item.name}: only ${_plain(l.system)} in stock.';
    }
    return null;
  }

  /// Saves the adjustment for approval and gives its number.
  Future<String> create(SalesScope scope, AdjustmentInput input) => SalesAccess.guard(() async {
        if (!scope.may('create')) throw SalesException('You do not have permission to create stock adjustments. Ask your administrator for it.');
        final invalid = validate(input);
        if (invalid != null) throw SalesException(invalid);
        // Settled first: if the connection drops and the transaction runs again, an adjustment
        // that was already saved is found, never saved twice.
        final id = (await _access.one('SELECT gen_random_uuid()::text AS id'))!['id'] as String;
        return _inTx((raw) async {
          final t = _filtered(raw);
          final saved = (await t('SELECT number FROM inventory_documents WHERE id = @id::uuid', {'id': id})).firstOrNull;
          if (saved != null) return saved['number'] as String;

          final warehouse = (await requests.warehouses(t, scope)).where((w) => w.id == input.warehouseId).firstOrNull;
          if (warehouse == null) throw SalesException('Warehouse not found.');
          final ids = [for (final l in input.lines) l.item.id];
          await checkInventoryItems(t, scope, ids, [warehouse]);
          // The change is measured from the stock on screen, so that must still be the stock.
          final have = {
            for (final r in await t(
              'SELECT "itemId"::text AS item, sum(qty)::float8 AS qty FROM stock_entries WHERE "warehouseId" = @wh::uuid AND "itemId"::text = ANY(@ids::text[]) GROUP BY 1',
              {'wh': warehouse.id, 'ids': ids},
            ))
              r['item'] as String: round3(_num(r['qty'])),
          };
          for (final l in input.lines) {
            final now = have[l.item.id] ?? 0;
            if (now != round3(l.system)) throw SalesException('The stock of ${l.item.name} is now ${_plain(now)}, not ${_plain(l.system)}. Remove it and add it again.');
          }

          final by = (await t('SELECT name FROM users WHERE id = @id', {'id': userId})).firstOrNull?['name'] as String? ?? userId;
          final number = await inventoryNumber(t, scope, type: 'STOCK_UPDATE', prefix: 'IA-', officeName: warehouse.officeName, date: input.date);
          final remarks = input.remarks.trim();
          await t(
            '''INSERT INTO inventory_documents (id, "businessUnitId", type, subtype, number, "docDate", "warehouseId", status, meta, remarks, "createdBy", "updatedAt")
               VALUES (@id::uuid, @unit::uuid, 'STOCK_UPDATE', @type, @number, @date::date, @wh::uuid, 'PENDING', @meta::text::jsonb, @remarks, @by, now())''',
            {
              'id': id,
              'unit': scope.unit.id,
              'type': input.dispose ? 'Damage' : 'Stock Adjustment',
              'number': number,
              'date': salesDay(input.date),
              'wh': warehouse.id,
              'meta': input.dispose ? jsonEncode({'disposeGlId': input.gl!.id, 'disposeGl': _cut(input.gl!.name, 200)}) : null,
              'remarks': remarks.isEmpty ? null : _cut(remarks, 500),
              'by': _cut(by, 150),
            },
          );
          await t(
            '''INSERT INTO inventory_document_lines (id, "documentId", "lineNo", "itemId", qty, remarks)
               SELECT gen_random_uuid(), @id::uuid, (l->>'no')::int, (l->>'item')::uuid, (l->>'qty')::numeric, l->>'remarks' FROM jsonb_array_elements(@lines::text::jsonb) l''',
            {
              'id': id,
              'lines': jsonEncode([for (final (i, l) in input.lines.indexed) {'no': i + 1, 'item': l.item.id, 'qty': l.change, 'remarks': l.remarks}]),
            },
          );
          return number;
        });
      });
}
