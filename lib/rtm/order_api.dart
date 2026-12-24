import 'dart:math';

import '../attendance/field_day.dart';
import '../core/database.dart';
import 'outlet_api.dart';
import 'outlet_geofence.dart';
import 'retail_order_api.dart';
import 'rtm_access.dart';

/// Rounds to paisa, as the ERP's r2.
double r2(double n) => (n * 100).round() / 100;

/// Rounds a quantity, as the ERP's r3.
double r3(double n) => (n * 1000).round() / 1000;

/// Undelivered orders older than this many days no longer hold stock (the ERP's ORDER_HOLD_DAYS).
const orderHoldDays = 6;

/// An item with its price in Standard Price Setup on the order date.
class PricedItem {
  const PricedItem({required this.id, required this.code, required this.name, required this.uom, required this.tp, required this.mrp, this.itemType, this.category, this.subCategory, this.imageUrl, this.stock = 0, this.available, this.offer, this.minQty = 0});
  final String id;
  final String code;
  final String name;
  final String uom;

  /// Trade price: what the outlet pays.
  final double tp;
  final double mrp;
  final String? itemType;

  /// The top category, and the item's own category below it.
  final String? category;
  final String? subCategory;
  final String? imageUrl;

  /// The distributor's stock.
  final double stock;

  /// With Stock Check in Secondary Sales: what can still be ordered (stock less open orders).
  final double? available;

  /// "Eid offer: buy 10 get 1 free · Summer: 5%".
  final String? offer;

  /// The least quantity for an Offer (buy N get M).
  final double minQty;
}

/// A line of an offer for one item.
class OfferLine {
  const OfferLine({required this.itemId, required this.discountBy, required this.discountValue, required this.freeItemId, this.maxQty, this.buyQty = 0, this.freeQty = 0});
  final String itemId;

  /// PERCENT or AMOUNT.
  final String discountBy;
  final double discountValue;
  final double? maxQty;
  final double buyQty;
  final String freeItemId;
  final double freeQty;
}

/// An offer running for the outlet today (the ERP's ActiveOffer).
class ActiveOffer {
  const ActiveOffer({required this.id, required this.kind, required this.name, this.minAmount = 0, this.maxAmount, this.discountBy = 'PERCENT', this.discountValue = 0, this.isOnlyDiscount = false, this.isAutoApplied = false, this.items = const []});
  final String id;

  /// SPECIAL (whole order), PRODUCT (item discount) or OFFER (free goods).
  final String kind;
  final String name;
  final double minAmount;
  final double? maxAmount;
  final String discountBy;
  final double discountValue;
  final bool isOnlyDiscount;
  final bool isAutoApplied;
  final List<OfferLine> items;
}

String _fmt(double n) => n == n.roundToDouble() ? n.toStringAsFixed(0) : n.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');

/// "Eid Special (5% on 1000–5000 Tk, auto)", as the ERP's specialText.
String specialText(ActiveOffer o) =>
    '${o.name} (${o.discountBy == 'PERCENT' ? '${_fmt(o.discountValue)}%' : '${_fmt(o.discountValue)} Tk'} on ${_fmt(o.minAmount)}${o.maxAmount != null ? '–${_fmt(o.maxAmount!)}' : '+'} Tk${o.isAutoApplied ? ', auto' : ''}${o.isOnlyDiscount ? ', no item discount' : ''})';

/// Product Discount of [qty] units at trade price [tp].
double productDiscount(OfferLine line, double qty, double tp) {
  final units = line.maxQty != null && line.maxQty! > 0 ? min(qty, line.maxQty!) : qty;
  final perUnit = line.discountBy == 'PERCENT' ? (tp * line.discountValue) / 100 : line.discountValue;
  return min(r2(qty * tp), r2(perUnit * units));
}

/// Free units an Offer line gives for [qty] units bought.
double freeUnits(OfferLine line, double qty) {
  if (!(line.buyQty > 0) || qty < line.buyQty) return 0;
  final free = (qty / line.buyQty + 1e-9).floor() * line.freeQty;
  return line.maxQty != null && line.maxQty! > 0 ? min(free, line.maxQty!) : free;
}

/// Special Discount on an order amount (0 when the amount is outside From–To).
double specialDiscount(ActiveOffer o, double amount) {
  if (amount < o.minAmount || (o.maxAmount != null && amount > o.maxAmount!)) return 0;
  return min(amount, o.discountBy == 'PERCENT' ? r2((amount * o.discountValue) / 100) : o.discountValue);
}

/// A priced line: an item bought, or free goods from an Offer.
class PricedLine {
  PricedLine({required this.itemId, required this.qty, required this.rate, required this.amount, this.discount = 0, this.offerId, this.isFree = false, this.name});
  final String itemId;
  final double qty;
  final double rate;
  final double amount;
  double discount;
  String? offerId;
  final bool isFree;
  String? name;
}

/// The order priced with its offers (the ERP's priceLines).
class PricedOrder {
  const PricedOrder({required this.lines, required this.subtotal, required this.itemDiscount, required this.discount, required this.total, this.special, this.specialDiscount = 0, this.specialAuto = false});
  final List<PricedLine> lines;
  final double subtotal;
  final double itemDiscount;
  final ActiveOffer? special;
  final double specialDiscount;
  final bool specialAuto;
  final double discount;
  final double total;

  List<PricedLine> get bought => [
    for (final l in lines)
      if (!l.isFree) l,
  ];
  List<PricedLine> get free => [
    for (final l in lines)
      if (l.isFree) l,
  ];
  double get quantity => bought.fold(0, (t, l) => t + l.qty);
}

/// Prices an order: TP from Standard Price Setup; per line the best Product Discount and the
/// free goods of an Offer; then the Special Discount (the one picked, or the best auto-applied
/// one) when the amount is in its From–To range. "Only discount" replaces the item discounts.
PricedOrder priceOrder({required Map<String, PricedItem> items, required List<ActiveOffer> offers, required Map<String, double> quantities, String? specialOfferId, Map<String, String> names = const {}}) {
  final lines = <PricedLine>[];
  final free = <PricedLine>[];
  for (final MapEntry(key: itemId, value: qty) in quantities.entries) {
    if (!(qty > 0)) continue;
    final item = items[itemId];
    if (item == null) throw OutletException('Some items have no price in Standard Price Setup for today.');
    final amount = r2(qty * item.tp);
    ({String id, double discount})? best;
    ({String id, String itemId, double qty})? gift;
    for (final o in offers) {
      for (final ol in o.items) {
        if (ol.itemId != itemId) continue;
        if (o.kind == 'PRODUCT') {
          final d = productDiscount(ol, qty, item.tp);
          if (d > 0 && (best == null || d > best.discount)) best = (id: o.id, discount: d);
        } else if (o.kind == 'OFFER') {
          final units = freeUnits(ol, qty);
          if (units > 0 && (gift == null || units > gift.qty)) gift = (id: o.id, itemId: ol.freeItemId, qty: units);
        }
      }
    }
    lines.add(PricedLine(itemId: itemId, qty: r3(qty), rate: item.tp, amount: amount, discount: best?.discount ?? 0, offerId: best?.id, name: item.name));
    if (gift != null) free.add(PricedLine(itemId: gift.itemId, qty: r3(gift.qty), rate: 0, amount: 0, offerId: gift.id, isFree: true, name: items[gift.itemId]?.name ?? names[gift.itemId]));
  }
  if (lines.isEmpty) throw OutletException('Enter an order quantity for at least one item.');
  final subtotal = r2(lines.fold(0, (t, l) => t + l.amount));
  final lineDiscount = r2(lines.fold(0, (t, l) => t + l.discount));
  final specials = offers.where((o) => o.kind == 'SPECIAL').toList();
  double baseOf(ActiveOffer o) => o.isOnlyDiscount ? subtotal : r2(subtotal - lineDiscount);
  ActiveOffer? picked;
  if (specialOfferId != null) {
    picked = specials.where((o) => o.id == specialOfferId).firstOrNull;
    if (picked == null) throw OutletException('The special discount is not valid for this outlet today.');
    if (specialDiscount(picked, baseOf(picked)) <= 0) {
      throw OutletException('${picked.name} is for orders of ${_fmt(picked.minAmount)}${picked.maxAmount != null ? ' to ${_fmt(picked.maxAmount!)}' : '+'} Tk.');
    }
  } else {
    for (final o in specials.where((x) => x.isAutoApplied)) {
      if (specialDiscount(o, baseOf(o)) > (picked == null ? 0 : specialDiscount(picked, baseOf(picked)))) picked = o;
    }
  }
  if (picked?.isOnlyDiscount ?? false) {
    for (final l in lines) {
      l
        ..discount = 0
        ..offerId = null;
    }
  }
  final itemDiscount = r2(lines.fold(0, (t, l) => t + l.discount));
  final special = picked == null ? 0.0 : specialDiscount(picked, baseOf(picked));
  final discount = r2(itemDiscount + special);
  return PricedOrder(lines: [...lines, ...free], subtotal: subtotal, itemDiscount: itemDiscount, special: picked, specialDiscount: special, specialAuto: picked != null && specialOfferId == null, discount: discount, total: r2(subtotal - discount));
}

/// The outlet an order is taken for.
class OrderOutlet {
  const OrderOutlet({required this.id, required this.code, required this.name, required this.distributorId, required this.distributor, this.channelId, this.area, this.latitude, this.longitude, this.noOrder = false});
  final String id;
  final String code;
  final String name;
  final String distributorId;
  final String distributor;
  final String? channelId;
  final String? area;
  final double? latitude;
  final double? longitude;

  /// It was marked No Order today (saving an order clears that).
  final bool noOrder;
}

/// What Create Retail Order shows for one outlet today.
class OrderForm {
  const OrderForm({required this.outlet, required this.items, required this.offers, required this.stockChecked, this.names = const {}, this.ledger = 0, this.editing});
  final OrderOutlet outlet;

  /// What the outlet owes: deliveries less collections and returns (the ERP's outletBalances).
  final double ledger;

  /// Edit Order: the order being changed.
  final OrderEdit? editing;

  /// Items with a price, A–Z (with Stock Check on: only those the distributor can supply).
  final List<PricedItem> items;
  final List<ActiveOffer> offers;
  final bool stockChecked;

  /// Names of free-goods items that have no price.
  final Map<String, String> names;

  Map<String, PricedItem> get byId => {for (final i in items) i.id: i};
  List<ActiveOffer> get specials => [
    for (final o in offers)
      if (o.kind == 'SPECIAL') o,
  ];

  PricedOrder price(Map<String, double> quantities, {String? specialOfferId}) => priceOrder(items: byId, offers: offers, quantities: quantities, specialOfferId: specialOfferId, names: names);
}

/// Today's pending order opened in Edit Order.
class OrderEdit {
  const OrderEdit({required this.orderId, required this.number, required this.quantities, this.specialOfferId, this.remarks = ''});
  final String orderId;
  final String number;
  final Map<String, double> quantities;
  final String? specialOfferId;
  final String remarks;
}

/// Payment methods of a collection (the ERP's RtmPaymentMethod).
const paymentMethods = {'CASH': 'Cash', 'BANK': 'Bank', 'MFS': 'Mobile money', 'CHEQUE': 'Cheque'};

/// Money collected from the outlet with the order (the ERP's Retail Collection).
class CollectionInput {
  const CollectionInput({required this.amount, this.method = 'CASH', this.reference});
  final double amount;
  final String method;
  final String? reference;
}

/// A line of a saved order.
class OrderLineView {
  const OrderLineView({required this.itemId, required this.name, required this.uom, required this.qty, required this.rate, required this.amount, this.discount = 0, this.isFree = false, this.imageUrl});
  final String itemId;
  final String name;
  final String uom;
  final double qty;
  final double rate;
  final double amount;
  final double discount;
  final bool isFree;
  final String? imageUrl;
}

/// The signed-in SR, for the Pending Orders page and its PDF.
class SrProfile {
  const SrProfile({required this.name, required this.code, this.designation, this.basePoints = const [], this.routeToday});
  final String name;
  final String code;
  final String? designation;
  final List<String> basePoints;

  /// Today's Route in SR Calendar Setup.
  final String? routeToday;
}

/// A saved retail order with what the outlet owes and what was collected that day.
class OrderDetail {
  const OrderDetail({
    required this.id,
    required this.number,
    required this.orderDate,
    required this.createdAt,
    required this.status,
    required this.outlet,
    required this.lines,
    required this.subtotal,
    required this.discount,
    required this.total,
    this.sr,
    this.remarks,
    this.collected = 0,
    this.ledger = 0,
    this.delivered = false,
    this.editable = false,
  });
  final String id;
  final String number;
  final DateTime orderDate;
  final DateTime createdAt;
  final String status;
  final OrderOutlet outlet;
  final List<OrderLineView> lines;
  final double subtotal;
  final double discount;
  final double total;
  final String? sr;
  final String? remarks;

  /// Collected from the outlet on the order day.
  final double collected;

  /// What the outlet owes now.
  final double ledger;

  /// Some of it is delivered.
  final bool delivered;

  /// Today's pending order with nothing delivered: Edit Order may change it.
  final bool editable;

  List<OrderLineView> get bought => [
    for (final l in lines)
      if (!l.isFree) l,
  ];
  List<OrderLineView> get free => [
    for (final l in lines)
      if (l.isFree) l,
  ];
  double get quantity => bought.fold(0, (t, l) => t + l.qty);
  double get itemDiscount => r2(lines.fold(0, (t, l) => t + l.discount));

  /// The special discount on the whole order.
  double get invoiceDiscount => r2(max(0, discount - itemDiscount));
}

/// A past order of an item at the outlet.
class ItemHistory {
  const ItemHistory({required this.date, required this.number, required this.qty, required this.rate, required this.status});
  final DateTime date;
  final String number;
  final double qty;
  final double rate;
  final String status;
}

/// "HO-Sales and Marketing" → "1104", as the ERP's resolveOfficeSerialCode.
String officeSerialCode(String? officeName) {
  final raw = (officeName ?? '').trim();
  if (raw.isEmpty) return '1100';
  if (RegExp(r'^\d{4}$').hasMatch(raw)) return raw;
  final n = raw.toLowerCase();
  if (n.contains('bscic') || n.contains('saydabad')) return '1103';
  if ((n.contains('sales') && n.contains('marketing')) || n.contains('ho-sales') || n.contains('ho sales')) return '1104';
  if (n.contains('mbb')) return '1101';
  if (n.contains('sip') || n.contains('nalka')) return '1102';
  return '1100';
}

/// The SR level layer, as the ERP's layerRoles: the first layer saved as SR level in RTM
/// Configuration; with no roles saved, the Base Point layer, else the customer (territory) layer.
/// [layers] are ordered by level, with `code`, `name`, `isTerritory`, `saved` and `isSrLevel`.
String? srLevelLayer(List<Map<String, dynamic>> layers) {
  if (layers.any((l) => l['saved'] != null)) return layers.where((l) => l['isSrLevel'] == true).firstOrNull?['id'] as String?;
  bool basePoint(Map<String, dynamic> l) => (l['code'] as String? ?? '').toUpperCase() == 'BP' || (l['name'] as String? ?? '').trim().toLowerCase() == 'base point';
  return (layers.where(basePoint).firstOrNull ?? layers.where((l) => l['isTerritory'] == true).firstOrNull)?['id'] as String?;
}

/// RTM › Create Retail Order, ported from the ERP's retail-order.service.ts and
/// sales.service.ts createOrder: today's priced items (Standard Price Setup), the outlet's
/// offers, the distributor's stock, and saving the order (numbered `RO-<office><YY><MM><00001>`)
/// at the outlet only (within [orderRadiusM] of its location).
class OrderApi {
  OrderApi(this.db, {required this.userId, required this.userName, this.now});
  final Database db;
  final String userId;
  final String userName;
  final DateTime? now;

  late final _access = RtmAccess(db, userId);
  late final _outlets = OutletApi(db, userId: userId, userName: userName);
  late final _retail = RetailOrderApi(db, userId: userId, userName: userName, now: now);

  String get _by => userName.length > 150 ? userName.substring(0, 150) : userName;
  DateTime get today => _retail.today;

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DbException catch (e) {
      throw OutletException(e.message);
    }
  }

  Future<bool> _feature(Query q, Object? unit, String name, bool byDefault) async {
    final row = (await q('SELECT value FROM rtm_settings WHERE "businessUnitId" = @unit AND key = @key', {'unit': unit, 'key': 'feature.$name'})).firstOrNull;
    return row == null ? byDefault : row['value'] == 'true';
  }

  /// Items with a current Standard Price Setup row (the latest on or before [day]) and a TP.
  Future<List<Map<String, dynamic>>> _priced(Query q, Object? unit, DateTime day) => q(
    '''
      SELECT DISTINCT ON (sp."itemId") sp."itemId" AS id, i.code, i.name, i.uom, i."itemType", i."imageUrl",
             sp."tradingPrice"::float8 AS tp, sp.mrp::float8 AS mrp,
             c.name AS category, c.level, pc.name AS "parentCategory"
        FROM standard_prices sp JOIN items i ON i.id = sp."itemId"
        LEFT JOIN item_categories c ON c.id = i."categoryId"
        LEFT JOIN item_categories pc ON pc.id = c."parentId"
       WHERE sp."businessUnitId" = @unit AND sp."effectiveFrom" <= @day AND i."isActive"
       ORDER BY sp."itemId", sp."effectiveFrom" DESC''',
    {'unit': unit, 'day': day},
  );

  /// Offers running for the outlet on [day] (the ERP's activeOffersFor).
  Future<List<ActiveOffer>> _offers(Query q, Object? unit, DateTime day, String outletId, String? channelId) async {
    final rows = await q(
      '''
      SELECT o.id, o.kind, o.name, o."nodeId", o."isOpen", o."isOnlyDiscount", o."isAutoApplied",
             o."minAmount"::float8 AS "minAmount", o."maxAmount"::float8 AS "maxAmount", o."discountBy",
             o."discountPercent"::float8 AS "discountPercent", o."discountAmount"::float8 AS "discountAmount",
             EXISTS (SELECT 1 FROM rtm_offer_outlets x WHERE x."offerId" = o.id AND x."outletId" = @outlet) AS listed
        FROM rtm_offers o
       WHERE o."businessUnitId" = @unit AND o."isActive" AND o."validFrom" <= @day AND o."validTo" >= @day
         AND (o."channelId" IS NULL OR o."channelId"::text = @channel)
       ORDER BY o.name''',
      {'unit': unit, 'day': day, 'outlet': outletId, 'channel': channelId ?? ''},
    );
    if (rows.isEmpty) return const [];
    // The outlet's areas and every node above them.
    final nodes = {
      for (final n in await q(
        '''
          WITH RECURSIVE up AS (
            SELECT n.id, n."parentId", 0 AS depth FROM rtm_outlet_areas a JOIN sales_territory_nodes n ON n.id = a."nodeId" WHERE a."outletId" = @outlet
            UNION ALL SELECT n.id, n."parentId", up.depth + 1 FROM sales_territory_nodes n JOIN up ON n.id = up."parentId" WHERE up.depth < 20)
          SELECT DISTINCT id FROM up''',
        {'outlet': outletId},
      ))
        n['id'] as String,
    };
    final kept = [
      for (final o in rows)
        if ((o['nodeId'] == null || nodes.contains(o['nodeId'])) && (o['kind'] != 'SPECIAL' || o['isOpen'] == true || o['listed'] == true)) o,
    ];
    if (kept.isEmpty) return const [];
    final lines = await q(
      '''
      SELECT "offerId", "itemId", "discountBy", "discountValue"::float8 AS "discountValue", "maxQty"::float8 AS "maxQty",
             "buyQty"::float8 AS "buyQty", "freeItemId", "freeQty"::float8 AS "freeQty"
        FROM rtm_offer_items WHERE "offerId"::text = ANY(@ids::text[]) ORDER BY "lineNo"''',
      {
        'ids': [for (final o in kept) o['id'] as String],
      },
    );
    double n(Object? v) => (v as num?)?.toDouble() ?? 0;
    return [
      for (final o in kept)
        ActiveOffer(
          id: o['id'] as String,
          kind: o['kind'] as String,
          name: o['name'] as String,
          minAmount: n(o['minAmount']),
          maxAmount: (o['maxAmount'] as num?)?.toDouble(),
          discountBy: o['discountBy'] == 'AMOUNT' || (o['discountBy'] == null && n(o['discountAmount']) > 0 && n(o['discountPercent']) == 0) ? 'AMOUNT' : 'PERCENT',
          discountValue: o['discountBy'] == 'AMOUNT' ? n(o['discountAmount']) : (o['discountBy'] == 'PERCENT' ? n(o['discountPercent']) : (n(o['discountPercent']) == 0 ? n(o['discountAmount']) : n(o['discountPercent']))),
          isOnlyDiscount: o['isOnlyDiscount'] == true,
          isAutoApplied: o['isAutoApplied'] == true,
          items: [
            for (final l in lines)
              if (l['offerId'] == o['id'])
                OfferLine(
                  itemId: l['itemId'] as String,
                  discountBy: l['discountBy'] == 'AMOUNT' ? 'AMOUNT' : 'PERCENT',
                  discountValue: n(l['discountValue']),
                  maxQty: (l['maxQty'] as num?)?.toDouble(),
                  buyQty: n(l['buyQty']),
                  freeItemId: (l['freeItemId'] as String?) ?? l['itemId'] as String,
                  freeQty: n(l['freeQty']),
                ),
          ],
        ),
    ];
  }

  /// The distributor's stock by item.
  Future<Map<String, double>> _stock(Query q, String distributorId) async => {
    for (final r in await q('SELECT "itemId", sum(qty)::float8 AS qty FROM rtm_stock_entries WHERE "distributorId" = @d GROUP BY "itemId"', {'d': distributorId})) r['itemId'] as String: r3((r['qty'] as num).toDouble()),
  };

  /// Stock less what open orders of the last 6 days still wait for (the ERP's orderableStock).
  Future<Map<String, double>> _orderable(Query q, String distributorId, DateTime day, Map<String, double> stock) async {
    final held = <String, double>{};
    for (final l in await q(
      '''
        SELECT l."itemId", sum(GREATEST(0, l.qty - l."deliveredQty"))::float8 AS held
          FROM rtm_order_lines l JOIN rtm_orders o ON o.id = l."orderId"
         WHERE o."distributorId" = @d AND o.status::text IN ('PENDING', 'APPROVED') AND o."orderDate" >= @since
         GROUP BY l."itemId"''',
      {'d': distributorId, 'since': day.subtract(const Duration(days: orderHoldDays))},
    )) {
      held[l['itemId'] as String] = (l['held'] as num).toDouble();
    }
    return {for (final MapEntry(:key, :value) in stock.entries) key: r3(max(0, value - (held[key] ?? 0)))};
  }

  Future<OrderOutlet> _orderOutlet(Query q, Map<String, dynamic> self, String outletId) async {
    await _retail.checkOutlet(q, self, outletId);
    final o = (await q(
      '''
      SELECT o.id, o.code, o.name, o."distributorId", o."channelId", o.latitude::float8 AS latitude, o.longitude::float8 AS longitude,
             c.code || ' · ' || c.name AS distributor,
             (SELECT a."nodeId" FROM rtm_outlet_areas a WHERE a."outletId" = o.id ORDER BY a."lineNo" LIMIT 1) AS "mainNode",
             EXISTS (SELECT 1 FROM rtm_no_orders n WHERE n."outletId" = o.id AND n."orderDate" = @day) AS "noOrder"
        FROM rtm_outlets o JOIN customers c ON c.id = o."distributorId" WHERE o.id = @id''',
      {'id': outletId, 'day': today},
    )).single;
    String? area;
    if (o['mainNode'] != null) {
      final scope = await _outlets.areaScope(q, self);
      final byId = {for (final n in scope.nodes) n['id'] as String: n};
      final names = <String>[];
      for (var n = byId[o['mainNode']]; n != null && names.length < 3; n = n['parentId'] == null ? null : byId[n['parentId']]) {
        names.insert(0, n['name'] as String);
        if (scope.bases.contains(n['id'])) break;
      }
      area = names.join(', ');
    }
    return OrderOutlet(
      id: o['id'] as String,
      code: o['code'] as String,
      name: o['name'] as String,
      distributorId: o['distributorId'] as String,
      distributor: o['distributor'] as String,
      channelId: o['channelId'] as String?,
      area: area,
      latitude: o['latitude'] as double?,
      longitude: o['longitude'] as double?,
      noOrder: o['noOrder'] == true,
    );
  }

  Future<void> _assertNoOrderYet(Query q, String outletId, {String? except}) async {
    final existing = (await q('''SELECT number FROM rtm_orders WHERE "outletId" = @id AND "orderDate" = @day AND status::text <> 'CANCELLED' AND id::text <> @except LIMIT 1''', {'id': outletId, 'day': today, 'except': except ?? ''})).firstOrNull;
    if (existing != null) throw OutletException('This outlet already has order ${existing['number']} today. Cancel it to order again.');
  }

  /// What the outlet owes: deliveries less collections and posted returns (the ERP's outletBalances).
  Future<double> ledgerOf(Query q, String outletId) async {
    final row = (await q(
      '''
      SELECT ((SELECT coalesce(sum(total), 0) FROM rtm_deliveries WHERE "outletId" = @o AND status::text <> 'CANCELLED')
            - (SELECT coalesce(sum(amount), 0) FROM rtm_collections WHERE "outletId" = @o AND status::text <> 'CANCELLED')
            - (SELECT coalesce(sum(total), 0) FROM rtm_returns WHERE "outletId" = @o AND status::text = 'COMPLETED'))::float8 AS balance''',
      {'o': outletId},
    )).firstOrNull;
    return r2((row?['balance'] as num?)?.toDouble() ?? 0);
  }

  /// Today's order of the outlet that Edit Order may change: pending, nothing delivered.
  Future<Map<String, dynamic>> _editable(Query q, String outletId, String orderId) async {
    final o = (await q(
      '''
      SELECT o.id, o.number, o.status::text AS status, o."orderDate", o.remarks, o."offerId", f.kind AS "offerKind",
             EXISTS (SELECT 1 FROM rtm_order_lines l WHERE l."orderId" = o.id AND l."deliveredQty" > 0) AS delivered
        FROM rtm_orders o LEFT JOIN rtm_offers f ON f.id = o."offerId" WHERE o.id::text = @id AND o."outletId" = @outlet''',
      {'id': orderId, 'outlet': outletId},
    )).firstOrNull;
    if (o == null) throw OutletException('Order not found.');
    if (o['status'] != 'PENDING' || o['delivered'] == true) throw OutletException('${o['number']} is ${o['delivered'] == true ? 'partly delivered' : (o['status'] as String).toLowerCase()} and cannot be changed.');
    if (!_sameDay(o['orderDate'] as DateTime, today)) throw OutletException("Only today's order can be changed; ${o['number']} is of an earlier day.");
    return o;
  }

  static bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  /// What an order being edited already holds of the distributor's stock (it is given back).
  Future<Map<String, double>> _ownHeld(Query q, String orderId) async => {
    for (final r in await q('SELECT "itemId", sum(GREATEST(0, qty - "deliveredQty"))::float8 AS held FROM rtm_order_lines WHERE "orderId"::text = @id GROUP BY "itemId"', {'id': orderId})) r['itemId'] as String: (r['held'] as num).toDouble(),
  };

  /// Everything Create Retail Order needs for the outlet today; with [orderId], Edit Order
  /// of today's pending order.
  Future<OrderForm> form(String outletId, {String? orderId}) => _guard(() async {
    await _access.need(RtmPage.order, orderId == null ? 'create' : 'edit');
    final q = db.query;
    final self = await _outlets.selfRecord(q);
    final unit = self['businessUnitId'];
    final outlet = await _orderOutlet(q, self, outletId);
    await _retail.checkDayRoute(q, self, outletId, outlet.name);
    OrderEdit? editing;
    if (orderId == null) {
      // Day In first (Branch Config), said before the SR fills the order.
      await _assertFieldDay(q, self);
      await _assertNoOrderYet(q, outletId);
    } else {
      final o = await _editable(q, outletId, orderId);
      editing = OrderEdit(
        orderId: orderId,
        number: o['number'] as String,
        quantities: {
          for (final l in await q('SELECT "itemId", sum(qty)::float8 AS qty FROM rtm_order_lines WHERE "orderId"::text = @id AND NOT "isFree" GROUP BY "itemId"', {'id': orderId})) l['itemId'] as String: (l['qty'] as num).toDouble(),
        },
        specialOfferId: o['offerKind'] == 'SPECIAL' ? o['offerId'] as String? : null,
        remarks: (o['remarks'] as String?) ?? '',
      );
    }
    final day = today;
    final priced = await _priced(q, unit, day);
    final offers = await _offers(q, unit, day, outletId, outlet.channelId);
    final stock = await _stock(q, outlet.distributorId);
    final stockChecked = await _feature(q, unit, 'stockCheckInSecondarySales', false);
    var available = stockChecked ? await _orderable(q, outlet.distributorId, day, stock) : null;
    if (available != null && orderId != null) {
      final own = await _ownHeld(q, orderId);
      available = {
        for (final id in {...available.keys, ...own.keys}) id: r3((available[id] ?? 0) + (own[id] ?? 0)),
      };
    }
    final ledger = await ledgerOf(q, outletId);

    // Each item's offer text and least quantity.
    final itemNames = {for (final p in priced) p['id'] as String: p['name'] as String};
    final offerText = <String, List<String>>{};
    final minQty = <String, double>{};
    for (final o in offers) {
      for (final l in o.items) {
        if (o.kind == 'PRODUCT') {
          (offerText[l.itemId] ??= []).add('${o.name}: ${l.discountBy == 'PERCENT' ? '${_fmt(l.discountValue)}%' : '${_fmt(l.discountValue)} Tk/unit'}${l.maxQty != null && l.maxQty! > 0 ? ' (up to ${_fmt(l.maxQty!)})' : ''}');
        } else if (o.kind == 'OFFER') {
          final freeName = l.freeItemId == l.itemId ? 'free' : 'free ${itemNames[l.freeItemId] ?? 'item'}';
          (offerText[l.itemId] ??= []).add('${o.name}: buy ${_fmt(l.buyQty)} get ${_fmt(l.freeQty)} $freeName');
          minQty[l.itemId] = minQty[l.itemId] == null ? l.buyQty : min(minQty[l.itemId]!, l.buyQty);
        }
      }
    }
    final missing = {
      for (final o in offers)
        for (final l in o.items)
          if (!itemNames.containsKey(l.freeItemId)) l.freeItemId,
    };
    final names = missing.isEmpty
        ? const <String, String>{}
        : {
            for (final r in await q('SELECT id, name FROM items WHERE id::text = ANY(@ids::text[])', {'ids': missing.toList()})) r['id'] as String: r['name'] as String,
          };

    final items = [
      for (final p in priced)
        if (((p['tp'] as num?)?.toDouble() ?? 0) > 0 && (available == null || (available[p['id']] ?? 0) > 0))
          PricedItem(
            id: p['id'] as String,
            code: p['code'] as String,
            name: p['name'] as String,
            uom: p['uom'] as String,
            tp: (p['tp'] as num).toDouble(),
            mrp: (p['mrp'] as num?)?.toDouble() ?? 0,
            itemType: p['itemType'] as String?,
            category: p['parentCategory'] as String? ?? p['category'] as String?,
            subCategory: p['parentCategory'] == null ? null : p['category'] as String?,
            imageUrl: p['imageUrl'] as String?,
            stock: stock[p['id']] ?? 0,
            available: available == null ? null : available[p['id']] ?? 0,
            offer: offerText[p['id']]?.join(' · '),
            minQty: minQty[p['id']] ?? 0,
          ),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return OrderForm(outlet: outlet, items: items, offers: offers, stockChecked: stockChecked, names: names, ledger: ledger, editing: editing);
  });

  /// The outlet's last orders of an item.
  Future<List<ItemHistory>> history(String outletId, String itemId) => _guard(
    () async => [
      for (final r in await db.query(
        '''
            SELECT o."orderDate", o.number, o.status::text AS status, sum(l.qty)::float8 AS qty, max(l.rate)::float8 AS rate
              FROM rtm_order_lines l JOIN rtm_orders o ON o.id = l."orderId"
             WHERE o."outletId" = @outlet AND l."itemId" = @item AND NOT l."isFree" AND o.status::text <> 'CANCELLED'
             GROUP BY o.id ORDER BY o."orderDate" DESC, o."createdAt" DESC LIMIT 10''',
        {'outlet': outletId, 'item': itemId},
      ))
        ItemHistory(date: r['orderDate'] as DateTime, number: r['number'] as String, qty: (r['qty'] as num).toDouble(), rate: (r['rate'] as num).toDouble(), status: r['status'] as String),
    ],
  );

  /// Branch Config › Order Create Above SR Level off: only SR level users create orders and collections.
  Future<void> assertSrLevel(Query q, Map<String, dynamic> self, [String what = 'retail orders']) async {
    if (await _feature(q, self['businessUnitId'], 'orderCreateAboveSrLevel', true)) return;
    final roles = await q(
      '''
      SELECT l.id, l.code, l.name, l."isTerritory", r."layerId" AS saved, r."isSrLevel"
        FROM sales_territory_layers l LEFT JOIN rtm_layer_roles r ON r."layerId" = l.id
       WHERE l."businessUnitId" = @unit ORDER BY l.level''',
      {'unit': self['businessUnitId']},
    );
    final srLayers = [?srLevelLayer(roles)];
    final placed = srLayers.isEmpty
        ? false
        : (await q(
            '''
            SELECT 1 AS placed FROM sales_territory_employees s JOIN sales_territory_nodes n ON n.id = s."nodeId"
             WHERE s."employeeId" = @id AND n."isActive" AND n."layerId"::text = ANY(@layers::text[]) LIMIT 1''',
            {'id': self['id'], 'layers': srLayers},
          )).isNotEmpty;
    if (!placed) throw OutletException('Only sales people at the SR level can create $what in this branch (Branch Config › Order Create Above SR Level is off).');
  }

  /// Branch Config › Active Field Day Required for Order: checked in today and not checked out.
  Future<void> _assertFieldDay(Query q, Map<String, dynamic> self) async {
    if (!await _feature(q, self['businessUnitId'], 'activeFieldDayRequiredForOrder', false)) return;
    final placed = (await q(
      '''
        SELECT 1 AS placed FROM sales_territory_employees s JOIN sales_territory_nodes n ON n.id = s."nodeId" WHERE s."employeeId" = @id AND n."isActive" LIMIT 1''',
      {'id': self['id']},
    )).isNotEmpty;
    if (!placed) return;
    final start = today.subtract(const Duration(hours: 6));
    final kinds = {
      for (final v in await q(
        '''
          SELECT kind::text AS kind FROM rtm_visits WHERE "employeeId" = @id AND "visitedAt" >= @from AND "visitedAt" < @to AND kind::text IN ('CHECK_IN', 'CHECK_OUT')''',
        {'id': self['id'], 'from': start, 'to': start.add(const Duration(days: 1))},
      ))
        v['kind'] as String,
    };
    if (!kinds.contains('CHECK_IN')) throw OutletException('Give Day In on My Field Day first: this branch takes orders only during an active field day.');
    if (kinds.contains('CHECK_OUT')) throw OutletException('You have given Day Out for today: this branch takes orders only during an active field day.');
  }

  /// The next `RO-<office><YY><MM><00001>` (the ERP's documentNumber; RC- for a COLLECTION).
  Future<String> documentNumber(Query t, Object? unit, String distributorId, {String kind = 'ORDER', String prefix = 'RO-'}) async {
    final office = (await t('SELECT f.code, f.name FROM customers c LEFT JOIN offices f ON f.id = c."officeId" WHERE c.id = @id', {'id': distributorId})).firstOrNull;
    final code = (office?['code'] as String?)?.trim() ?? '';
    final String? name = office?['name'] as String?;
    final officeCode = officeSerialCode(code.isEmpty ? name : code);
    final day = today;
    final period = day.year * 100 + day.month;
    final seq = await t(
      '''
      INSERT INTO document_sequences ("businessUnitId", "docType", year, "lastNumber", "updatedAt") VALUES (@unit, @type, @period, 1, now())
      ON CONFLICT ("businessUnitId", "docType", year) DO UPDATE SET "lastNumber" = document_sequences."lastNumber" + 1, "updatedAt" = now()
      RETURNING "lastNumber"''',
      {'unit': unit, 'type': 'RTM_${kind}_$officeCode', 'period': period},
    );
    final yy = (day.year % 100).toString().padLeft(2, '0'), mm = day.month.toString().padLeft(2, '0');
    return '$prefix$officeCode$yy$mm${(seq.single['lastNumber'] as int).toString().padLeft(5, '0')}';
  }

  /// Saves the order at the outlet (or, with [orderId], today's pending order changed in Edit
  /// Order): prices, offers and stock are read again, so what is saved is what the ERP would
  /// save. A [collection] is posted with it as a Retail Collection, at most what the outlet owes.
  Future<OrderDetail> save(String outletId, Map<String, double> quantities, {required ({double lat, double lng, double accuracy}) at, String? specialOfferId, String remarks = '', String? orderId, CollectionInput? collection}) => _guard(() async {
    await _access.need(RtmPage.order, orderId == null ? 'create' : 'edit');
    final q = db.query;
    final self = await _outlets.selfRecord(q);
    if (self['isActive'] != true) throw OutletException('Your employment record is inactive. Contact HR.');
    final unit = self['businessUnitId'];
    final outlet = await _orderOutlet(q, self, outletId);
    await _retail.checkDayRoute(q, self, outletId, outlet.name);
    final distance = OutletGeofence.distance(outlet.name, outlet.latitude, outlet.longitude, at);
    await assertSrLevel(q, self);
    await _assertFieldDay(q, self);
    final reference = collection?.reference?.trim() ?? '';
    if (collection != null) {
      if (!(collection.amount > 0)) throw OutletException('Enter the amount collected.');
      if (!paymentMethods.containsKey(collection.method)) throw OutletException('Pick how the outlet paid.');
      if (collection.method != 'CASH' && reference.isEmpty) throw OutletException('Bank, mobile money and cheque collections need a reference (transaction or cheque no.).');
    }
    final checkStock = await _feature(q, unit, 'stockCheckInSecondarySales', false);
    final note = remarks.trim().length > 500 ? remarks.trim().substring(0, 500) : remarks.trim();
    final day = today;

    final saved = await db.inTransaction((t) async {
      await t('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@key))', {'key': 'rtm-order:$outletId:${day.toIso8601String().substring(0, 10)}'});
      if (orderId != null) await _editable(t, outletId, orderId);
      await _assertNoOrderYet(t, outletId, except: orderId);
      if (collection != null) {
        // One collection of an outlet at a time, so two cannot both take the same due; checked
        // before anything is written.
        await t('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@key))', {'key': 'rtm-collect:$outletId'});
        final due = await ledgerOf(t, outletId);
        if (due <= 0.005) throw OutletException('${outlet.name} owes nothing, so there is nothing to collect.');
        if (collection.amount > due + 0.005) throw OutletException('${outlet.name} owes ${_fmt(r2(max(0, due)))} Tk; collect at most that.');
      }
      final priced = await _priced(t, unit, day);
      final items = {
        for (final p in priced)
          if (((p['tp'] as num?)?.toDouble() ?? 0) > 0) p['id'] as String: PricedItem(id: p['id'] as String, code: p['code'] as String, name: p['name'] as String, uom: p['uom'] as String, tp: (p['tp'] as num).toDouble(), mrp: (p['mrp'] as num?)?.toDouble() ?? 0),
      };
      final offers = await _offers(t, unit, day, outletId, outlet.channelId);
      final order = priceOrder(items: items, offers: offers, quantities: quantities, specialOfferId: specialOfferId);
      if (checkStock) {
        await t('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@key))', {'key': 'rtm-stock:${outlet.distributorId}'});
        final available = await _orderable(t, outlet.distributorId, day, await _stock(t, outlet.distributorId));
        final own = orderId == null ? const <String, double>{} : await _ownHeld(t, orderId);
        final wanted = <String, double>{};
        for (final l in order.lines) {
          wanted[l.itemId] = (wanted[l.itemId] ?? 0) + l.qty;
        }
        for (final MapEntry(key: itemId, value: qty) in wanted.entries) {
          final have = (available[itemId] ?? 0) + (own[itemId] ?? 0);
          if (qty > have + 1e-9) {
            final name = items[itemId]?.name ?? order.lines.firstWhere((l) => l.itemId == itemId).name ?? 'An item';
            throw OutletException('$name: the distributor can supply only ${_fmt(r3(have))} (stock less open orders of the last $orderHoldDays days).');
          }
        }
      }
      final offerId = order.special?.id ?? order.lines.where((l) => l.offerId != null).firstOrNull?.offerId;
      final String id;
      if (orderId == null) {
        final number = await documentNumber(t, unit, outlet.distributorId);
        id =
            (await t(
                  '''
            INSERT INTO rtm_orders (id, "businessUnitId", number, "orderDate", "outletId", "distributorId", "srId", status, subtotal, discount, total, "offerId", remarks, "createdBy", "updatedAt")
            VALUES (gen_random_uuid(), @unit, @number, @day, @outlet, @distributor, @sr, 'PENDING'::"RtmDocStatus", @subtotal, @discount, @total, @offer::uuid, @remarks, @by, now())
            RETURNING id''',
                  {'unit': unit, 'number': number, 'day': day, 'outlet': outletId, 'distributor': outlet.distributorId, 'sr': self['id'], 'subtotal': order.subtotal, 'discount': order.discount, 'total': order.total, 'offer': offerId, 'remarks': note.isEmpty ? null : note, 'by': _by},
                )).single['id']
                as String;
      } else {
        id = orderId;
        await t(
          '''
            UPDATE rtm_orders SET subtotal = @subtotal, discount = @discount, total = @total, "offerId" = @offer::uuid, remarks = @remarks, "updatedAt" = now()
             WHERE id::text = @id''',
          {'id': orderId, 'subtotal': order.subtotal, 'discount': order.discount, 'total': order.total, 'offer': offerId, 'remarks': note.isEmpty ? null : note},
        );
        await t('DELETE FROM rtm_order_lines WHERE "orderId"::text = @id', {'id': orderId});
      }
      for (final (i, l) in order.lines.indexed) {
        await t(
          '''
              INSERT INTO rtm_order_lines (id, "orderId", "lineNo", "itemId", qty, rate, amount, discount, "isFree")
              VALUES (gen_random_uuid(), @order::uuid, @line, @item, @qty, @rate, @amount, @discount, @free)''',
          {'order': id, 'line': i + 1, 'item': l.itemId, 'qty': l.qty, 'rate': l.rate, 'amount': l.amount, 'discount': l.discount, 'free': l.isFree},
        );
      }
      // The outlet ordered after all: it is no longer "No Order" today.
      await t('DELETE FROM rtm_no_orders WHERE "outletId" = @outlet AND "orderDate" = @day', {'outlet': outletId, 'day': day});
      if (collection != null) {
        await t(
          '''
            INSERT INTO rtm_collections (id, "businessUnitId", number, "collectionDate", "outletId", "distributorId", "srId", amount, method, reference, remarks, "createdBy")
            VALUES (gen_random_uuid(), @unit, @number, @day, @outlet, @distributor, @sr, @amount, @method::"RtmPaymentMethod", @reference, @remarks, @by)''',
          {
            'unit': unit,
            'number': await documentNumber(t, unit, outlet.distributorId, kind: 'COLLECTION', prefix: 'RC-'),
            'day': day,
            'outlet': outletId,
            'distributor': outlet.distributorId,
            'sr': self['id'],
            'amount': r2(collection.amount),
            'method': collection.method,
            'reference': reference.isEmpty ? null : (reference.length > 100 ? reference.substring(0, 100) : reference),
            'remarks': 'With retail order',
            'by': _by,
          },
        );
      }
      await t(
        '''
            INSERT INTO rtm_visits (id, "businessUnitId", "employeeId", "outletId", kind, "visitedAt", latitude, longitude, remarks, "accuracyM", "distanceM", "createdBy")
            VALUES (gen_random_uuid(), @unit, @employee, @outlet, 'VISIT'::"RtmVisitKind", now(), @lat, @lng, @remarks, @accuracy, @distance, @by)''',
        {
          'unit': unit,
          'employee': self['id'],
          'outlet': outletId,
          'lat': double.parse(at.lat.toStringAsFixed(7)),
          'lng': double.parse(at.lng.toStringAsFixed(7)),
          'remarks': orderId == null ? 'Retail order' : 'Retail order changed',
          'accuracy': at.accuracy.round(),
          'distance': distance.meters,
          'by': _by,
        },
      );
      return _detail(t, id, outlet);
    });
    // Today's outlets covered changed (Attendance shows the count).
    FieldDayApi.outletsChanged.value++;
    return saved;
  });

  /// A retail order of an outlet in the SR's area, with the outlet's ledger and the day's collections.
  Future<OrderDetail> order(String orderId) => _guard(() async {
    final q = db.query;
    final self = await _outlets.selfRecord(q);
    final row = (await q('SELECT "outletId" FROM rtm_orders WHERE id::text = @id', {'id': orderId})).firstOrNull;
    if (row == null) throw OutletException('Order not found.');
    return _detail(q, orderId, await _orderOutlet(q, self, row['outletId'] as String));
  });

  /// The signed-in SR.
  Future<SrProfile> srProfile() => _guard(() async {
    final q = db.query;
    final self = await _outlets.selfRecord(q);
    final scope = await _outlets.areaScope(q, self);
    final route = await _retail.dayRoute(q, self, today);
    return SrProfile(
      name: self['name'] as String,
      code: self['employeeCode'] as String,
      designation: self['designation'] as String?,
      basePoints: [for (final n in scope.nodes) if (scope.bases.contains(n['id'])) n['name'] as String],
      routeToday: route?.name,
    );
  });

  /// The SR's own orders from [from] to [to] (order dates) that are not delivered yet
  /// (Pending or Approved), oldest first.
  Future<List<OrderDetail>> pendingOrders(DateTime from, DateTime to) => _guard(() async {
    await _access.need(RtmPage.order, 'view');
    final q = db.query;
    final self = await _outlets.selfRecord(q);
    final rows = await q('''
      SELECT id, "outletId" FROM rtm_orders
       WHERE "srId"::text = @sr AND "orderDate" >= @from AND "orderDate" <= @to AND status::text IN ('PENDING', 'APPROVED')
       ORDER BY "orderDate", "createdAt"''', {'sr': self['id'], 'from': from, 'to': to});
    final outlets = <String, OrderOutlet>{};
    return [
      for (final r in rows) await _detail(q, r['id'] as String, outlets[r['outletId'] as String] ??= await _orderOutlet(q, self, r['outletId'] as String)),
    ];
  });

  Future<OrderDetail> _detail(Query q, String orderId, OrderOutlet outlet) async {
    final o = (await q(
      '''
      SELECT o.id, o.number, o."orderDate", o."createdAt", o.status::text AS status, o.subtotal::float8 AS subtotal, o.discount::float8 AS discount,
             o.total::float8 AS total, o.remarks, e.name AS sr,
             EXISTS (SELECT 1 FROM rtm_order_lines l WHERE l."orderId" = o.id AND l."deliveredQty" > 0) AS delivered,
             (SELECT coalesce(sum(c.amount), 0) FROM rtm_collections c WHERE c."outletId" = o."outletId" AND c."collectionDate" = o."orderDate" AND c.status::text <> 'CANCELLED')::float8 AS collected
        FROM rtm_orders o LEFT JOIN employees e ON e.id = o."srId" WHERE o.id::text = @id''',
      {'id': orderId},
    )).single;
    final lines = [
      for (final l in await q(
        '''
          SELECT l."itemId", i.name, i.uom, i."imageUrl", l.qty::float8 AS qty, l.rate::float8 AS rate, l.amount::float8 AS amount, l.discount::float8 AS discount, l."isFree"
            FROM rtm_order_lines l JOIN items i ON i.id = l."itemId" WHERE l."orderId"::text = @id ORDER BY l."lineNo"''',
        {'id': orderId},
      ))
        OrderLineView(
          itemId: l['itemId'] as String,
          name: l['name'] as String,
          uom: l['uom'] as String,
          imageUrl: l['imageUrl'] as String?,
          qty: (l['qty'] as num).toDouble(),
          rate: (l['rate'] as num).toDouble(),
          amount: (l['amount'] as num).toDouble(),
          discount: (l['discount'] as num).toDouble(),
          isFree: l['isFree'] == true,
        ),
    ];
    final status = o['status'] as String, delivered = o['delivered'] == true, orderDate = o['orderDate'] as DateTime;
    return OrderDetail(
      id: o['id'] as String,
      number: o['number'] as String,
      orderDate: orderDate,
      createdAt: o['createdAt'] as DateTime,
      status: status,
      outlet: outlet,
      lines: lines,
      subtotal: (o['subtotal'] as num).toDouble(),
      discount: (o['discount'] as num).toDouble(),
      total: (o['total'] as num).toDouble(),
      sr: o['sr'] as String?,
      remarks: o['remarks'] as String?,
      collected: (o['collected'] as num).toDouble(),
      ledger: await ledgerOf(q, outlet.id),
      delivered: delivered,
      editable: status == 'PENDING' && !delivered && _sameDay(orderDate, today),
    );
  }
}
