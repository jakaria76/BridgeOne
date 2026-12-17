import '../core/database.dart';
import 'sales_access.dart';

/// Sales Config pricing, ported from the ERP's pricing service
/// (features/sales/pricing/services/pricing.service.ts and lib/offers.ts): the rate of each
/// item for a customer and price type, the offers that apply, and what they give. Shared by
/// Sales Quotation and Sales Order so both price exactly as the website does.
class SalesPricing {
  const SalesPricing(this.q);
  final Query q;

  /// The customer's groups and price type (the order's when one is chosen).
  Future<PricingCustomer> customer(String unit, String customerId, {String? priceListId}) async {
    final c = (await q('SELECT "customerGroupId"::text AS g, "subGroupId"::text AS s, "priceListId"::text AS p FROM customers WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': customerId, 'unit': unit})).firstOrNull;
    if (c == null) throw SalesException('Customer does not belong to the office\'s business unit.');
    final listId = priceListId ?? c['p'] as String?;
    final list = listId == null ? null : (await q('SELECT name FROM price_lists WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': listId, 'unit': unit})).firstOrNull;
    return PricingCustomer(groupIds: [?c['g'] as String?, ?c['s'] as String?], priceListId: list == null ? null : listId, tier: tierOf(list?['name'] as String?));
  }

  /// Rate of each item, most specific setup first: Customer Price Setup → Customer Group
  /// Price (running, this office, date and quantity in range) → Standard Price (latest on the
  /// date) → the price type's item price → the item's sales rate (the ERP's resolvePrices).
  Future<Map<String, ResolvedPrice>> prices({required String unit, required String officeId, required String customerId, required PricingCustomer cs, required DateTime date, required Map<String, double> qtyOf}) async {
    if (qtyOf.isEmpty) return const {};
    final p = {'ids': qtyOf.keys.toList(), 'unit': unit, 'customer': customerId, 'office': officeId, 'groups': cs.groupIds, 'day': salesDay(date), 'list': cs.priceListId};
    final items = await q('SELECT id::text AS id, "salesRate"::float8 AS rate, mrp::float8 AS mrp, "vatPercent"::float8 AS vat, "aitPercent"::float8 AS ait FROM items WHERE id::text = ANY(@ids::text[]) AND "businessUnitId" = @unit::uuid', p);
    final customerLines = await q(
      '''
      SELECT l."itemId"::text AS item, l."dpPrice"::float8 AS dp, l."tpPrice"::float8 AS tp
        FROM customer_price_lines l JOIN customer_price_setups s ON s.id = l."setupId"
       WHERE l."itemId"::text = ANY(@ids::text[]) AND s."customerId" = @customer::uuid AND s."businessUnitId" = @unit::uuid AND s."isActive"
       ORDER BY s."updatedAt" DESC''',
      p,
    );
    final groupLines = cs.groupIds.isEmpty
        ? const <Map<String, dynamic>>[]
        : await q(
            '''
            SELECT s."customerGroupId"::text AS "group", l."itemId"::text AS item, l."fromQty"::float8 AS "fromQty", l."toQty"::float8 AS "toQty", l."dpPrice"::float8 AS dp, l."tpPrice"::float8 AS tp
              FROM customer_group_price_setups s JOIN customer_group_price_lines l ON l."setupId" = s.id
             WHERE s."businessUnitId" = @unit::uuid AND s."officeId" = @office::uuid AND s."customerGroupId"::text = ANY(@groups::text[]) AND s."isRunning"
               AND l."itemId"::text = ANY(@ids::text[]) AND (l."fromDate" IS NULL OR l."fromDate" <= @day::date) AND (l."toDate" IS NULL OR l."toDate" >= @day::date)
             ORDER BY s."createDate" DESC, l."sortOrder"''',
            p,
          );
    final standards = await q(
      '''
      SELECT DISTINCT ON ("itemId") "itemId"::text AS item, "dealerPrice"::float8 AS "DP", "tradingPrice"::float8 AS "TP", mrp::float8 AS "RETAIL", "etpPrice"::float8 AS "ETP", "edpPrice"::float8 AS "EDP", "minSalesPrice"::float8 AS min, mrp::float8 AS mrp
        FROM standard_prices WHERE "itemId"::text = ANY(@ids::text[]) AND "businessUnitId" = @unit::uuid AND "effectiveFrom" <= @day::date
       ORDER BY "itemId", "effectiveFrom" DESC''',
      p,
    );
    final typePrices = cs.priceListId == null
        ? const <Map<String, dynamic>>[]
        : await q('SELECT "itemId"::text AS item, rate::float8 AS rate FROM item_prices WHERE "priceListId" = @list::uuid AND "itemId"::text = ANY(@ids::text[])', p);

    // Customer and group setups hold dealer and trading prices only; retail, ETP and EDP come from Standard Price.
    final setupTier = cs.tier == 'DP' || cs.tier == 'TP';
    double pick(Map<String, dynamic> r) => ((cs.tier == 'DP' ? r['dp'] : r['tp']) as num).toDouble();
    final customerPrice = <String, Map<String, dynamic>>{};
    for (final r in customerLines) {
      customerPrice.putIfAbsent(r['item'] as String, () => r);
    }
    final standard = {for (final r in standards) r['item'] as String: r};
    final typePrice = {for (final r in typePrices) r['item'] as String: (r['rate'] as num).toDouble()};
    // The customer's own sub group before its group.
    final groups = [...groupLines]..sort((a, b) => cs.groupIds.indexOf(b['group'] as String) - cs.groupIds.indexOf(a['group'] as String));

    return {
      for (final i in items)
        i['id'] as String: () {
          final id = i['id'] as String;
          final qty = qtyOf[id] ?? 0;
          final std = standard[id];
          final group = groups.where((l) => l['item'] == id && (l['fromQty'] == null || qty >= (l['fromQty'] as num)) && (l['toQty'] == null || qty <= (l['toQty'] as num))).firstOrNull;
          final candidates = <(String, double?)>[
            ('CUSTOMER', setupTier && customerPrice.containsKey(id) ? pick(customerPrice[id]!) : null),
            ('CUSTOMER_GROUP', setupTier && group != null ? pick(group) : null),
            ('STANDARD', (std?[cs.tier] as num?)?.toDouble()),
            ('PRICE_TYPE', typePrice[id]),
            ('ITEM', (i['rate'] as num).toDouble()),
          ];
          final hit = candidates.where((c) => c.$2 != null && c.$2! > 0).firstOrNull;
          return ResolvedPrice(
            rate: hit?.$2,
            source: hit?.$1,
            minSalesPrice: (std?['min'] as num?)?.toDouble(),
            mrp: (std?['mrp'] as num?)?.toDouble() ?? (i['mrp'] as num?)?.toDouble(),
            vatPercent: (i['vat'] as num).toDouble(),
            aitPercent: (i['ait'] as num).toDouble(),
          );
        }(),
    };
  }

  /// Active offers valid on the date for this customer's group and price type (the ERP's
  /// loadOfferRules): the rules to apply ([offerId] alone when a Custom Offer is chosen) and
  /// every offer that applies (the Custom Offer choices).
  Future<({List<OfferRule> rules, List<({String id, String name, String kind})> available})> offers(String unit, PricingCustomer cs, DateTime date, {String? offerId}) async {
    final p = {'unit': unit, 'day': salesDay(date)};
    final offers = await q(
      '''
      SELECT id::text AS id, kind, name, "basedOn", "priceListId"::text AS "priceListId", "customerGroupId"::text AS "groupId"
        FROM sales_offers WHERE "businessUnitId" = @unit::uuid AND "isActive" AND ("fromDate" IS NULL OR "fromDate" <= @day::date) AND ("toDate" IS NULL OR "toDate" >= @day::date)
       ORDER BY "createdAt"''',
      p,
    );
    bool inGroup(String? g) => g == null || cs.groupIds.contains(g);
    final applicable = [
      for (final o in offers)
        if (o['basedOn'] == 'Price Type' ? (o['priceListId'] != null && o['priceListId'] == cs.priceListId) : (o['basedOn'] == 'Customer Group' || o['kind'] == 'ITEM') ? inGroup(o['groupId'] as String?) : true) o,
    ];
    final available = [for (final o in applicable) (id: o['id'] as String, name: o['name'] as String, kind: o['kind'] as String)];
    final chosen = offerId == null ? applicable : [for (final o in applicable) if (o['id'] == offerId) o];
    if (chosen.isEmpty) return (rules: const <OfferRule>[], available: available);
    final ids = {'ids': [for (final o in chosen) o['id'] as String]};
    Future<Map<String, List<Map<String, dynamic>>>> linesOf(String sql) async {
      final out = <String, List<Map<String, dynamic>>>{};
      for (final r in await q(sql, ids)) {
        (out[r['offer'] as String] ??= []).add(r);
      }
      return out;
    }

    final itemLines = await linesOf('SELECT "offerId"::text AS offer, "sellingItemId"::text AS selling, "sellingQty"::float8 AS "sellingQty", "offerItemId"::text AS free, "offerQty"::float8 AS "offerQty" FROM sales_offer_item_lines WHERE "offerId"::text = ANY(@ids::text[]) ORDER BY "sortOrder"');
    final pairLines = await linesOf('SELECT "offerId"::text AS offer, "itemId"::text AS item, "categoryId"::text AS category, quantity::float8 AS quantity, "minQty"::float8 AS "minQty", "maxQty"::float8 AS "maxQty", "pairNo" FROM sales_offer_pair_lines WHERE "offerId"::text = ANY(@ids::text[]) ORDER BY "sortOrder"');
    final bonusLines = await linesOf('SELECT "offerId"::text AS offer, "itemId"::text AS item, quantity::float8 AS quantity, "pairNo" FROM sales_offer_bonus_lines WHERE "offerId"::text = ANY(@ids::text[]) ORDER BY "sortOrder"');
    final discountLines = await linesOf(
      'SELECT "offerId"::text AS offer, "itemId"::text AS item, "discountType" AS type, amount::float8 AS amount, quantity::float8 AS quantity, "minQty"::float8 AS "minQty", "maxQty"::float8 AS "maxQty", "isRecurrent" FROM sales_offer_discount_lines WHERE "offerId"::text = ANY(@ids::text[]) ORDER BY "sortOrder"',
    );
    final specialLines = await linesOf(
      'SELECT "offerId"::text AS offer, "customerGroupId"::text AS "groupId", "discountType" AS type, amount::float8 AS amount, "fromAmount"::float8 AS "fromAmount", "toAmount"::float8 AS "toAmount" FROM sales_offer_special_lines WHERE "offerId"::text = ANY(@ids::text[]) ORDER BY "sortOrder"',
    );

    // Item (Multiple) "All" pairs: every active item of the category and the ones below it.
    final roots = {for (final l in pairLines.values.expand((x) => x)) if (l['item'] == null && l['category'] != null) l['category'] as String};
    final itemsUnder = <String, List<String>>{};
    if (roots.isNotEmpty) {
      final categories = await q('SELECT id::text AS id, "parentId"::text AS parent FROM item_categories WHERE "businessUnitId" = @unit::uuid', p);
      final items = await q('SELECT id::text AS id, "categoryId"::text AS category FROM items WHERE "businessUnitId" = @unit::uuid AND "isActive" AND "categoryId" IS NOT NULL', p);
      for (final root in roots) {
        final under = {root};
        for (var grew = true; grew;) {
          grew = false;
          for (final c in categories) {
            if (c['parent'] != null && under.contains(c['parent']) && under.add(c['id'] as String)) grew = true;
          }
        }
        itemsUnder[root] = [for (final i in items) if (under.contains(i['category'])) i['id'] as String];
      }
    }
    double? n(Object? v) => (v as num?)?.toDouble();
    const none = <Map<String, dynamic>>[];
    final rules = [
      for (final o in chosen)
        switch (o['kind']) {
          'ITEM' => OfferRule.item(o['name'] as String, [
              for (final l in itemLines[o['id']] ?? none) (sellingItemId: l['selling'] as String, sellingQty: n(l['sellingQty'])!, offerItemId: l['free'] as String, offerQty: n(l['offerQty'])!),
            ]),
          'ITEM_MULTIPLE' => OfferRule.multiple(o['name'] as String, [
              for (final l in pairLines[o['id']] ?? none)
                (
                  itemIds: l['item'] != null ? [l['item'] as String] : itemsUnder[l['category']] ?? const <String>[],
                  quantity: n(l['quantity'])!,
                  minQty: n(l['minQty']),
                  maxQty: n(l['maxQty']),
                  bonus: [
                    for (final b in bonusLines[o['id']] ?? none)
                      if (b['pairNo'] == l['pairNo']) (itemId: b['item'] as String, quantity: n(b['quantity'])!),
                  ],
                ),
            ]),
          'DISCOUNT' => OfferRule.discount(o['name'] as String, [
              for (final l in discountLines[o['id']] ?? none)
                (itemId: l['item'] as String, discountType: l['type'] as String, amount: n(l['amount'])!, quantity: n(l['quantity']), minQty: n(l['minQty']), maxQty: n(l['maxQty']), isRecurrent: l['isRecurrent'] == true),
            ]),
          'SPECIAL_DISCOUNT' => OfferRule.special(o['name'] as String, [
              for (final l in specialLines[o['id']] ?? none)
                if (inGroup(l['groupId'] as String?)) (discountType: l['type'] as String, amount: n(l['amount'])!, fromAmount: n(l['fromAmount']), toAmount: n(l['toAmount'])),
            ]),
          _ => null,
        },
    ].nonNulls.toList();
    return (rules: rules, available: available);
  }
}

// ── Pure rules ───────────────────────────────────────────────────────────────

/// Rounds to paisa (2 decimals) the way the database stores amounts.
double round2(double v) => ((v + 2.220446049250313e-16) * 100).roundToDouble() / 100;
double round3(double v) => (v * 1000).roundToDouble() / 1000;

String salesDay(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Standard Price column of a price type: EDP, ETP, retail (MRP), dealer, else trading.
String tierOf(String? priceListName) {
  final name = priceListName ?? '';
  bool has(String p) => RegExp(p, caseSensitive: false).hasMatch(name);
  if (has(r'\bedp\b')) return 'EDP';
  if (has(r'\betp\b')) return 'ETP';
  if (has(r'retail|\bmrp\b')) return 'RETAIL';
  if (has(r'dealer|\bdp\b|d\.p')) return 'DP';
  return 'TP';
}

/// The Standard Price types an order may be priced at, in the ERP's order.
const standardPriceTypes = ['Dealer Price', 'Trade Price', 'Retail Price', 'ETP Price', 'EDP Price'];

typedef PaidLine = ({String itemId, double qty, double unitPrice, double discountPercent});

/// An Offer Setup rule (the ERP's OfferRule).
class OfferRule {
  const OfferRule._(this.kind, this.name, {this.itemLines = const [], this.pairs = const [], this.discountLines = const [], this.specialLines = const []});
  OfferRule.item(String name, List<({String sellingItemId, double sellingQty, String offerItemId, double offerQty})> lines) : this._('ITEM', name, itemLines: lines);
  OfferRule.multiple(String name, List<({List<String> itemIds, double quantity, double? minQty, double? maxQty, List<({String itemId, double quantity})> bonus})> pairs)
      : this._('ITEM_MULTIPLE', name, pairs: pairs);
  OfferRule.discount(String name, List<({String itemId, String discountType, double amount, double? quantity, double? minQty, double? maxQty, bool isRecurrent})> lines)
      : this._('DISCOUNT', name, discountLines: lines);
  OfferRule.special(String name, List<({String discountType, double amount, double? fromAmount, double? toAmount})> lines) : this._('SPECIAL_DISCOUNT', name, specialLines: lines);
  final String kind, name;
  final List<({String sellingItemId, double sellingQty, String offerItemId, double offerQty})> itemLines;
  final List<({List<String> itemIds, double quantity, double? minQty, double? maxQty, List<({String itemId, double quantity})> bonus})> pairs;
  final List<({String itemId, String discountType, double amount, double? quantity, double? minQty, double? maxQty, bool isRecurrent})> discountLines;
  final List<({String discountType, double amount, double? fromAmount, double? toAmount})> specialLines;
}

class ComputedOffers {
  const ComputedOffers({required this.free, required this.discounts, required this.freeItemIds, this.invoiceDiscount = 0, this.invoiceOfferName});
  final List<({String itemId, double qty, String offerName})> free;
  final List<({String itemId, double percent, String offerName})> discounts;
  final Set<String> freeItemIds;

  /// Special Discount on the whole invoice (orders only).
  final double invoiceDiscount;
  final String? invoiceOfferName;
}

/// Offer Setup rules applied to the paid lines (the ERP's computeOffers): free goods of Item
/// and Item (Multiple) offers, the best item discount of Discount offers, and the best
/// Special Discount on the items total.
ComputedOffers computeOffers(List<OfferRule> rules, List<PaidLine> lines) {
  const eps = 1e-9;
  bool within(double qty, double? min, double? max) => (min == null || qty >= min - eps) && (max == null || qty <= max + eps);
  int sets(double qty, double step) => step > 0 ? (qty / step + eps).floor() : 0;
  double r2(double v) => (v * 100).roundToDouble() / 100;

  final qtyOf = <String, double>{};
  final priceOf = <String, double>{};
  for (final l in lines) {
    qtyOf[l.itemId] = (qtyOf[l.itemId] ?? 0) + l.qty;
    priceOf.putIfAbsent(l.itemId, () => l.unitPrice);
  }
  final free = <String, ({double qty, String offerName})>{};
  void addFree(String itemId, double qty, String offerName) {
    if (qty <= 0) return;
    final current = free[itemId];
    final names = current != null && !current.offerName.split(', ').contains(offerName) ? '${current.offerName}, $offerName' : current?.offerName ?? offerName;
    free[itemId] = (qty: round3((current?.qty ?? 0) + qty), offerName: names);
  }

  final freeItemIds = <String>{};
  final best = <String, ({double percent, String offerName})>{};
  for (final rule in rules) {
    switch (rule.kind) {
      case 'ITEM':
        for (final row in rule.itemLines) {
          freeItemIds.add(row.offerItemId);
          addFree(row.offerItemId, sets(qtyOf[row.sellingItemId] ?? 0, row.sellingQty) * row.offerQty, rule.name);
        }
      case 'ITEM_MULTIPLE':
        for (final pair in rule.pairs) {
          for (final b in pair.bonus) {
            freeItemIds.add(b.itemId);
          }
          final qty = pair.itemIds.fold(0.0, (s, id) => s + (qtyOf[id] ?? 0));
          final times = within(qty, pair.minQty, pair.maxQty) ? sets(qty, pair.quantity) : 0;
          for (final b in pair.bonus) {
            addFree(b.itemId, times * b.quantity, rule.name);
          }
        }
      case 'DISCOUNT':
        for (final row in rule.discountLines) {
          final qty = qtyOf[row.itemId] ?? 0;
          final unitPrice = priceOf[row.itemId] ?? 0;
          final gross = qty * unitPrice;
          if (gross <= 0) continue;
          double discount;
          if (!within(qty, row.minQty, row.maxQty)) {
            discount = 0;
          } else if (row.discountType == 'PERCENT') {
            discount = qty * unitPrice * row.amount / 100;
          } else if (row.quantity == null) {
            discount = qty * row.amount;
          } else {
            final times = row.isRecurrent ? sets(qty, row.quantity!) : (qty >= row.quantity! - eps ? 1 : 0);
            discount = times * row.amount;
          }
          final percent = r2(discount / gross * 100).clamp(0.0, 100.0);
          if (percent > (best[row.itemId]?.percent ?? 0)) best[row.itemId] = (percent: percent, offerName: rule.name);
        }
    }
  }

  // Invoice discount on the items total after line discounts (user's or offer's, whichever is larger).
  final itemsTotal = lines.fold(0.0, (s, l) {
    final offer = best[l.itemId]?.percent ?? 0;
    final percent = l.discountPercent > offer ? l.discountPercent : offer;
    return s + l.qty * l.unitPrice * (1 - percent / 100);
  });
  var invoiceDiscount = 0.0;
  String? invoiceOfferName;
  for (final rule in rules) {
    if (rule.kind != 'SPECIAL_DISCOUNT') continue;
    for (final row in rule.specialLines) {
      if (!within(itemsTotal, row.fromAmount, row.toAmount)) continue;
      final raw = r2(row.discountType == 'PERCENT' ? itemsTotal * row.amount / 100 : row.amount);
      final amount = raw < r2(itemsTotal) ? raw : r2(itemsTotal);
      if (amount > invoiceDiscount) {
        invoiceDiscount = amount;
        invoiceOfferName = rule.name;
      }
    }
  }
  return ComputedOffers(
    free: [for (final e in free.entries) (itemId: e.key, qty: e.value.qty, offerName: e.value.offerName)],
    discounts: [for (final e in best.entries) (itemId: e.key, percent: e.value.percent, offerName: e.value.offerName)],
    freeItemIds: freeItemIds,
    invoiceDiscount: invoiceDiscount,
    invoiceOfferName: invoiceOfferName,
  );
}

class PricingCustomer {
  const PricingCustomer({required this.groupIds, required this.priceListId, required this.tier});
  final List<String> groupIds;
  final String? priceListId;

  /// DP, TP, RETAIL, ETP or EDP: the Standard Price column read.
  final String tier;
}

class ResolvedPrice {
  const ResolvedPrice({this.rate, this.source, this.minSalesPrice, this.mrp, required this.vatPercent, required this.aitPercent});
  final double? rate;

  /// CUSTOMER, CUSTOMER_GROUP, STANDARD, PRICE_TYPE or ITEM.
  final String? source;
  final double? minSalesPrice, mrp;
  final double vatPercent, aitPercent;
}
