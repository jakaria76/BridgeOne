import '../core/database.dart';
import 'order_api.dart';
import 'sales_access.dart';
import 'sales_pricing.dart';

export 'order_api.dart' show SalesException, SalesScope, round2;

/// Sales › Product Gallery. The ERP has no gallery page, so this reads the item master the way
/// the ERP's sales forms do: active items that can be sold, their picture (items.imageUrl),
/// the rate of the default price type (else the item's sales rate), MRP, and the stock in the
/// warehouses of the offices this login may see (hidden with "Hide Stock In Sales"). It is
/// opened with the Sales Order page's permission.
class ProductGalleryApi {
  ProductGalleryApi(this.db, {required this.userId, Query? query}) : _access = SalesAccess(db, userId: userId, query: query);
  final Database db;
  final String userId;
  final SalesAccess _access;

  static const page = '/sales/orders';

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Product Gallery');

  Future<List<GalleryItem>> items(SalesScope scope) => SalesAccess.guard(() async {
    final rows = await _access.q(
      '''
      WITH list AS (SELECT id FROM price_lists WHERE "businessUnitId" = @unit::uuid ORDER BY "isDefault" DESC, name LIMIT 1),
           wh AS (SELECT w.id FROM warehouses w JOIN offices o ON o.id = w."officeId"
                   WHERE o."businessUnitId" = @unit::uuid ${scope.officeAccess == null ? '' : 'AND o.id::text = ANY(@offices::text[])'})
      SELECT i.id::text AS id, i.code, i.name, i.uom, i."altUom", i."altUomFactor"::float8 AS factor, i."itemType", i.brand, i."imageUrl", c.name AS category,
             COALESCE((SELECT ip.rate FROM item_prices ip WHERE ip."itemId" = i.id AND ip."priceListId" = (SELECT id FROM list)), i."salesRate")::float8 AS rate,
             i.mrp::float8 AS mrp, i."vatPercent"::float8 AS vat,
             (SELECT COALESCE(SUM(s.qty), 0) FROM stock_entries s WHERE s."itemId" = i.id AND s."warehouseId" IN (SELECT id FROM wh))::float8 AS stock
        FROM items i LEFT JOIN item_categories c ON c.id = i."categoryId"
       WHERE i."businessUnitId" = @unit::uuid AND i."isActive" AND i."canBeSold"
       ORDER BY i.name''',
      {'unit': scope.unit.id, 'offices': scope.officeAccess},
    );
    return [
      for (final r in rows)
        () {
          final pack = packingOf(name: r['name'] as String, altUom: r['altUom'] as String?, altUomFactor: (r['factor'] as num?)?.toDouble());
          final url = (r['imageUrl'] as String?)?.trim();
          return GalleryItem(
            id: r['id'] as String,
            code: r['code'] as String,
            name: r['name'] as String,
            uom: r['uom'] as String,
            altUom: pack.altUom,
            altUomFactor: pack.altUomFactor,
            itemType: r['itemType'] as String?,
            brand: r['brand'] as String?,
            category: r['category'] as String?,
            imageUrl: url != null && RegExp(r'^https?://', caseSensitive: false).hasMatch(url) ? url : null,
            rate: (r['rate'] as num).toDouble(),
            mrp: (r['mrp'] as num?)?.toDouble(),
            vatPercent: (r['vat'] as num).toDouble(),
            stock: scope.hideStock ? null : round3((r['stock'] as num).toDouble()),
          );
        }(),
    ];
  });

  /// Stock of an item per warehouse this login may see (none with "Hide Stock In Sales").
  Future<List<({String warehouse, String office, double qty})>> stockByWarehouse(SalesScope scope, String itemId) => SalesAccess.guard(() async {
    if (scope.hideStock) return const [];
    final rows = await _access.q(
      '''
      SELECT w.name AS warehouse, o.name AS office, COALESCE(SUM(s.qty), 0)::float8 AS qty
        FROM stock_entries s JOIN warehouses w ON w.id = s."warehouseId" JOIN offices o ON o.id = w."officeId"
       WHERE s."itemId" = @item::uuid AND o."businessUnitId" = @unit::uuid ${scope.officeAccess == null ? '' : 'AND o.id::text = ANY(@offices::text[])'}
       GROUP BY w.name, o.name HAVING COALESCE(SUM(s.qty), 0) <> 0 ORDER BY o.name, w.name''',
      {'item': itemId, 'unit': scope.unit.id, 'offices': scope.officeAccess},
    );
    return [for (final r in rows) (warehouse: r['warehouse'] as String, office: r['office'] as String, qty: round3((r['qty'] as num).toDouble()))];
  });
}

class GalleryItem {
  const GalleryItem({
    required this.id,
    required this.code,
    required this.name,
    required this.uom,
    this.altUom,
    this.altUomFactor,
    this.itemType,
    this.brand,
    this.category,
    this.imageUrl,
    required this.rate,
    this.mrp,
    required this.vatPercent,
    this.stock,
  });
  final String id, code, name, uom;
  final String? altUom, itemType, brand, category, imageUrl;
  final double? altUomFactor, mrp, stock;
  final double rate, vatPercent;
}
