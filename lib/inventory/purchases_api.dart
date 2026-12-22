import '../core/database.dart';
import '../purchase/return_api.dart';
import '../sales/sales_access.dart';
import '../sales/sales_pricing.dart' show round3;
import 'transfer_request_api.dart' show TransferRequestApi, TransferWarehouse;

export '../purchase/receive_api.dart' show GoodsReceipt, ReceiptLine;
export '../sales/sales_access.dart' show SalesException, SalesScope;

double _r2(double v) => (v * 100).roundToDouble() / 100;
double _num(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;

/// What a purchase line is of, as Direct Receive offers it.
const purchaseItemTypes = ['Inventory Item', 'Asset Item', 'Service Item'];

class PurchaseItem {
  const PurchaseItem({
    required this.id,
    required this.code,
    required this.name,
    required this.uom,
    this.barcode = '',
    this.type = 'Inventory Item',
    this.categoryId,
    this.category = '',
    this.caseUom,
    this.unitsPerCase = 1,
    this.cost = 0,
    this.retail = 0,
    this.vatPercent = 0,
    this.sellable = false,
  });
  final String id, code, name, uom, barcode, category;

  /// One of [purchaseItemTypes].
  final String type;
  final String? categoryId;

  /// The larger pack it comes in (Alternative UoM) and how many [uom] that holds; 1 without one.
  final String? caseUom;
  final double unitsPerCase;

  /// The item's purchase price (its average cost) and retail price (MRP); 0 = none yet.
  final double cost, retail;
  final double vatPercent;

  /// Sold to customers, so it needs a retail price.
  final bool sellable;

  static String typeOf(String? itemType) {
    final t = (itemType ?? '').toLowerCase();
    if (t.contains('asset')) return 'Asset Item';
    return t.startsWith('service') ? 'Service Item' : 'Inventory Item';
  }

  /// A code without its spaces, dashes and case: "CFF- 00005" is "cff00005".
  static String plain(String code) => code.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');

  bool hasCode(String scanned) {
    final s = plain(scanned);
    return s.isNotEmpty && (plain(code) == s || plain(barcode) == s);
  }
}

/// An item bought (or returned): [cases] of [unitsPerCase] units at [caseCost] each, VAT
/// included, less [caseDiscount] on each case.
class PurchaseLine {
  const PurchaseLine({required this.item, required this.cases, this.unitsPerCase = 1, required this.caseCost, this.caseDiscount = 0, this.retail, this.chosenType, this.desc = ''});
  final PurchaseItem item;
  final String? chosenType;

  /// One of [purchaseItemTypes]; the item's own type unless one was chosen.
  String get type => chosenType ?? item.type;

  /// The description typed for the line.
  final String desc;
  final double cases, unitsPerCase, caseCost, caseDiscount;

  /// The retail price entered for a unit; null = not entered.
  final double? retail;

  /// In the item's own unit, as it goes into stock.
  double get qty => round3(cases * unitsPerCase);
  double get unitCost => unitsPerCase > 0 ? (caseCost - caseDiscount) / unitsPerCase : 0;

  /// As the ERP books it: rates have 2 decimals, first on the order (without VAT) and again on
  /// the receipt, so the amount can differ a little from cases × cost.
  ({double baseRate, double vatPercent, double vat, double total}) get _booked =>
      vatLine(qty: qty, rate: unitCost, amount: 0, vatPercent: item.vatPercent, includesVat: true, amountDriven: false);
  double get rate => _booked.baseRate;
  double get total => qty > 0 ? _r2(qty * _r2(_booked.total / qty)) : 0;

  /// On a return the ERP keeps a rate and no VAT, so VAT stays inside the rate.
  double get returnRate => _r2(unitCost);
  double get returnTotal => _r2(qty * returnRate);

  bool get newRetail => retail != null && retail! > 0 && _r2(retail!) != _r2(item.retail);

  /// How the cases make up the quantity; null when bought by the unit at its price.
  String? get note {
    if (unitsPerCase == 1 && caseDiscount == 0) return null;
    String n(double v) => v == v.roundToDouble() ? v.toInt().toString() : _r2(v).toString();
    return '${n(cases)} ${item.caseUom ?? 'case'} × ${n(unitsPerCase)} ${item.uom} @ ${n(caseCost)}${caseDiscount > 0 ? ' less ${n(caseDiscount)}' : ''}';
  }

  /// What goes on the line's remarks: the type (unless an inventory item), the description and [note].
  String? get remarks {
    final parts = [if (type != purchaseItemTypes.first) 'Type: $type', if (desc.trim().isNotEmpty) desc.trim(), ?note];
    return parts.isEmpty ? null : parts.join(' | ');
  }

  PurchaseLine copy({PurchaseItem? item, double? cases, double? caseCost}) =>
      PurchaseLine(item: item ?? this.item, cases: cases ?? this.cases, unitsPerCase: unitsPerCase, caseCost: caseCost ?? this.caseCost, caseDiscount: caseDiscount, retail: retail, chosenType: chosenType, desc: desc);

  /// Margin % of the retail price over the cost of a unit.
  static double margin(double retail, double unitCost) => retail > 0 ? _r2((retail - unitCost) / retail * 100) : 0;

  /// Why it cannot be added; null when it can.
  String? get problem {
    if (!(cases > 0)) return 'Enter a quantity greater than 0.';
    if (!(unitsPerCase > 0)) return 'Enter how many ${item.uom} a case holds.';
    if (!(qty > 0)) return 'Enter a quantity greater than 0.';
    if (caseCost < 0 || caseDiscount < 0) return 'The cost and discount cannot be negative.';
    if (caseDiscount > caseCost) return 'The case discount cannot be more than the case cost.';
    return null;
  }
}

class PurchaseInput {
  const PurchaseInput({required this.supplierId, required this.warehouseId, required this.date, this.invoice = '', this.challan = '', this.remarks = '', this.lines = const [], this.returns = const []});
  final String? supplierId, warehouseId;
  final DateTime date;
  final String invoice, challan, remarks;
  final List<PurchaseLine> lines, returns;

  double get total => _r2(lines.fold(0.0, (s, l) => s + l.total));
  double get returnTotal => _r2(returns.fold(0.0, (s, l) => s + l.returnTotal));
}

/// The numbers a saved purchase got, and which of them wait for approval.
typedef SavedPurchase = ({String? receipt, bool receiptWaits, String? returned, bool returnWaits});

class PurchaseOptions {
  const PurchaseOptions({required this.suppliers, required this.warehouses, required this.warehouseId, required this.items, required this.categories, required this.mayReturn, required this.mayPrice});
  final List<({String id, String code, String name, String? phone})> suppliers;
  final List<TransferWarehouse> warehouses;

  /// The warehouse goods were last received into; null when nothing was received yet.
  final String? warehouseId;
  final List<PurchaseItem> items;

  /// The departments: every item category with its path ("Food › Biscuit").
  final List<({String id, String name, String? parentId})> categories;

  /// This login may make purchase returns, and may change an item's price.
  final bool mayReturn, mayPrice;

  List<String> get types => purchaseItemTypes;

  /// The category and all below it.
  Set<String> under(String categoryId) {
    final out = {categoryId};
    for (var grew = true; grew;) {
      grew = false;
      for (final c in categories) {
        if (c.parentId != null && out.contains(c.parentId) && out.add(c.id)) grew = true;
      }
    }
    return out;
  }

  PurchaseItem? byCode(String code) => items.where((i) => i.hasCode(code)).firstOrNull;
}

/// An item's retail price, and whether it is sold at all.
typedef RetailPrice = ({double price, bool sellable});

class Purchases {
  const Purchases(this.all, this.prices, this.today);

  /// Newest first.
  final List<GoodsReceipt> all;
  final Map<String, RetailPrice> prices;
  final DateTime today;

  bool needsRetail(String? itemId) {
    final p = prices[itemId];
    return p != null && p.sellable && !(p.price > 0);
  }

  /// Received today with something to sell that has no retail price yet.
  List<GoodsReceipt> get unretailed => [
        for (final g in all)
          if (g.date.year == today.year && g.date.month == today.month && g.date.day == today.day && g.status != 'CANCELLED' && g.lines.any((l) => l.accepted > 0 && needsRetail(l.itemId))) g,
      ];
}

/// Inventory › Purchase Receive ("Purchases"): goods bought without an order. A purchase is the
/// ERP's Direct Receive (an order approved at once and received in full) and the goods sent
/// back with it a purchase return without a receipt, both by the rules of their own APIs and
/// saved together or not at all. The retail price is the item's MRP of the Item Profile.
class PurchasesApi {
  PurchasesApi(this.db, {required this.userId, Query? query, this.now})
      : _access = SalesAccess(db, userId: userId, query: query),
        _tx = query,
        receipts = GoodsReceiptApi(db, userId: userId, query: query, now: now);
  final Database db;
  final String userId;
  final SalesAccess _access;
  final Query? _tx;
  final DateTime? now;
  final GoodsReceiptApi receipts;

  static const _itemPage = '/configuration/entity-master-data/item-profile';

  DateTime get today => receipts.today;

  Future<SalesScope> scope() => _access.scope(page: GoodsReceiptApi.page, title: 'Purchase Receive', module: 'inventory', moduleName: 'Inventory');

  /// The scope of another page; null when this login may not open it.
  Future<SalesScope?> _scopeOf(String page) async {
    try {
      return await _access.scope(page: page, title: page);
    } on SalesException {
      return null;
    }
  }

  Future<List<TransferWarehouse>> _warehouses(Query q, SalesScope scope) => TransferRequestApi(db, userId: userId, query: _tx).warehouses(q, scope);

  Future<Purchases> list(SalesScope scope) => SalesAccess.guard(() async {
        final all = await receipts.list(scope);
        final ids = {for (final g in all) for (final l in g.lines) ?l.itemId}.toList();
        final rows = ids.isEmpty ? const <Map<String, dynamic>>[] : await _access.q('SELECT id::text AS id, mrp::float8 AS mrp, "canBeSold" AS sold FROM items WHERE id::text = ANY(@ids::text[])', {'ids': ids});
        return Purchases(all, {for (final r in rows) r['id'] as String: (price: _num(r['mrp']), sellable: r['sold'] == true)}, today);
      });

  Future<PurchaseOptions> options(SalesScope scope) => SalesAccess.guard(() async {
        final p = {'unit': scope.unit.id};
        final found = await Future.wait<Object?>([
          _access.q('SELECT id::text AS id, code, name, phone FROM suppliers WHERE "businessUnitId" = @unit::uuid AND "isActive" ORDER BY name', p),
          _warehouses(_access.q, scope),
          _access.q(
            '''SELECT id::text AS id, code, name, uom, barcode, "itemType" AS type, "categoryId"::text AS category, "altUom" AS alt, "altUomFactor"::float8 AS factor, "purchasePrice"::float8 AS cost,
                      mrp::float8 AS mrp, "vatPercent"::float8 AS vat, "canBeSold" AS sold
                 FROM items WHERE "businessUnitId" = @unit::uuid AND "isActive" AND "canBePurchased" IS NOT FALSE ORDER BY name''',
            p,
          ),
          _access.q('SELECT id::text AS id, name, "parentId"::text AS parent FROM item_categories WHERE "businessUnitId" = @unit::uuid ORDER BY level, name', p),
          _access.q(
            '''SELECT "warehouseId"::text AS id FROM goods_receipts WHERE "businessUnitId" = @unit::uuid AND "warehouseId" IS NOT NULL AND status::text <> 'CANCELLED' ORDER BY "receiveDate" DESC, "createdAt" DESC LIMIT 1''',
            p,
          ),
          _scopeOf(PurchaseReturnApi.page),
          _scopeOf(_itemPage),
        ]);
        final suppliers = found[0] as List<Map<String, dynamic>>, items = found[2] as List<Map<String, dynamic>>, categories = found[3] as List<Map<String, dynamic>>;
        final warehouses = found[1] as List<TransferWarehouse>;
        final last = (found[4] as List<Map<String, dynamic>>).firstOrNull?['id'] as String?;
        final names = {for (final c in categories) c['id'] as String: (name: c['name'] as String, parent: c['parent'] as String?)};
        String path(String? id) {
          final out = <String>[];
          for (var at = names[id]; at != null && out.length < 5; at = names[at.parent]) {
            out.insert(0, at.name);
          }
          return out.join(' › ');
        }

        return PurchaseOptions(
          suppliers: [for (final s in suppliers) (id: s['id'] as String, code: s['code'] as String? ?? '', name: s['name'] as String, phone: s['phone'] as String?)],
          warehouses: warehouses,
          warehouseId: warehouses.any((w) => w.id == last) ? last : (warehouses.length == 1 ? warehouses.single.id : null),
          items: [
            for (final i in items)
              PurchaseItem(
                id: i['id'] as String,
                code: i['code'] as String,
                name: i['name'] as String,
                uom: i['uom'] as String? ?? 'PCS',
                barcode: i['barcode'] as String? ?? '',
                type: PurchaseItem.typeOf(i['type'] as String?),
                categoryId: i['category'] as String?,
                category: path(i['category'] as String?),
                caseUom: i['alt'] as String?,
                unitsPerCase: _num(i['factor']) > 0 ? _num(i['factor']) : 1,
                cost: _num(i['cost']),
                retail: _num(i['mrp']),
                vatPercent: _num(i['vat']),
                sellable: i['sold'] == true,
              ),
          ],
          categories: [for (final c in categories) (id: c['id'] as String, name: path(c['id'] as String), parentId: c['parent'] as String?)],
          mayReturn: (found[5] as SalesScope?)?.may('create') ?? false,
          mayPrice: (found[6] as SalesScope?)?.may('edit') ?? false,
        );
      });

  /// Why the purchase cannot be saved; null when it can.
  String? validate(PurchaseInput i) {
    if (i.lines.isEmpty && i.returns.isEmpty) return 'Add at least one item.';
    if ((i.supplierId ?? '').isEmpty) return 'Select the payee.';
    if ((i.warehouseId ?? '').isEmpty) return 'Select the warehouse the goods go into.';
    if (DateTime(i.date.year, i.date.month, i.date.day).isAfter(today)) return 'The purchase date cannot be in the future.';
    for (final l in [...i.lines, ...i.returns]) {
      final p = l.problem;
      if (p != null) return '${l.item.name}: $p';
    }
    return null;
  }

  /// Receives [PurchaseInput.lines], sends [PurchaseInput.returns] back and sets the retail
  /// prices entered.
  Future<SavedPurchase> save(SalesScope scope, PurchaseInput input) => SalesAccess.guard(() async {
        if (!scope.may('create')) throw SalesException('You do not have permission to receive goods. Ask your administrator for it.');
        final invalid = validate(input);
        if (invalid != null) throw SalesException(invalid);
        // Settled first: when the connection drops and the transaction runs again, a purchase
        // that was already saved is found, so its goods never come in twice.
        final ids = (await _access.one('SELECT gen_random_uuid()::text AS receipt, gen_random_uuid()::text AS ret'))!;
        final receiptId = ids['receipt'] as String, returnId = ids['ret'] as String;

        Future<SavedPurchase> run(Query t) async {
          final done = await t(
            '''SELECT 'receipt' AS kind, number, status::text AS status FROM goods_receipts WHERE id = @receipt::uuid
               UNION ALL SELECT 'return', number, status::text FROM purchase_returns WHERE id = @ret::uuid''',
            {'receipt': receiptId, 'ret': returnId},
          );
          if (done.isNotEmpty) {
            final g = done.where((d) => d['kind'] == 'receipt').firstOrNull, r = done.where((d) => d['kind'] == 'return').firstOrNull;
            return (receipt: g?['number'] as String?, receiptWaits: g?['status'] == 'DRAFT', returned: r?['number'] as String?, returnWaits: r?['status'] == 'SUBMITTED');
          }
          final wh = (await _warehouses(t, scope)).where((w) => w.id == input.warehouseId).firstOrNull;
          if (wh == null) throw SalesException('The selected warehouse does not exist.');

          ({String id, String number, String status, String order})? receipt;
          if (input.lines.isNotEmpty) {
            receipt = await GoodsReceiptApi(db, userId: userId, query: t, now: now).directReceive(
              scope,
              PoInput(
                officeId: wh.officeId,
                warehouseId: wh.id,
                supplierId: input.supplierId!,
                date: input.date,
                expected: input.date,
                reference: input.challan,
                // Owed to the supplier until it is paid, as the ERP's own direct receipts are.
                paymentDays: 30,
                notes: [if (input.remarks.trim().isEmpty) 'Direct receive without a purchase order' else input.remarks.trim()],
                lines: [for (final l in input.lines) PoLine(itemId: l.item.id, code: l.item.code, name: l.item.name, uom: l.item.uom, qty: l.qty, rate: l.rate, vatPercent: l.item.vatPercent, remarks: l.remarks)],
              ),
              ReceiveInput(id: receiptId, date: input.date, challanNumber: input.challan, supplierInvoice: input.invoice, remarks: input.remarks, lines: const []),
            );
          }
          ({String id, String number, String status})? back;
          if (input.returns.isNotEmpty) {
            final returns = PurchaseReturnApi(db, userId: userId, query: t, now: now);
            back = await returns.create(
              await returns.scope(),
              id: returnId,
              warehouseId: wh.id,
              supplierId: input.supplierId,
              date: input.date,
              remarks: input.remarks,
              lines: [for (final l in input.returns) ReturnInputLine(itemId: l.item.id, code: l.item.code, qty: l.qty, rate: l.returnRate)],
            );
          }
          final prices = {for (final l in input.lines) if (l.newRetail) l.item.id: l.retail!};
          if (prices.isNotEmpty) await _setRetail(t, scope, prices);
          return (receipt: receipt?.number, receiptWaits: receipt?.status == 'DRAFT', returned: back?.number, returnWaits: back?.status == 'SUBMITTED');
        }

        return _tx != null ? run(_tx) : db.inTransaction(run);
      });

  Future<void> _setRetail(Query t, SalesScope scope, Map<String, double> prices) async {
    final items = await SalesAccess(db, userId: userId, query: t).scope(page: _itemPage, title: 'Item Profile');
    if (!items.may('edit')) throw SalesException('You do not have permission to change retail prices. Ask your administrator for it.');
    for (final e in prices.entries) {
      if (!(e.value > 0)) throw SalesException('Enter a retail price greater than 0.');
      final done = await t('UPDATE items SET mrp = @price::numeric, "updatedAt" = now() WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid RETURNING id::text AS id', {'price': _r2(e.value).toStringAsFixed(2), 'id': e.key, 'unit': scope.unit.id});
      if (done.isEmpty) throw SalesException('The item does not exist.');
    }
  }

  /// Sets an item's retail price (MRP).
  Future<void> setRetail(SalesScope scope, String itemId, double price) => SalesAccess.guard(() async {
        final tx = _tx;
        if (tx != null) return _setRetail(tx, scope, {itemId: price});
        await db.inTransaction((t) => _setRetail(t, scope, {itemId: price}));
      });

  Future<void> cancel(SalesScope scope, GoodsReceipt g) => receipts.reverse(scope, g.id);
}

/// What a line of a receipt cost with its VAT, per unit.
double receiptUnitCost(ReceiptLine l) => l.accepted > 0 ? _r2(l.total / l.accepted) : priceLine(1, l.unitPrice, l.discountPercent, l.vatPercent).total;
