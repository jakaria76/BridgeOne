import 'dart:typed_data';

import '../core/cloudinary.dart';
import '../core/database.dart';
import '../rtm/outlet_api.dart' show OutletFile;
import '../sales/sales_access.dart';

export '../sales/sales_access.dart' show SalesException, SalesScope;

/// Configuration › Entity Master Data › Item Profile, ported from the ERP's item.service.ts and
/// item.schema.ts: the item list (newest first, with the stock ledger's current stock) and
/// creating or editing an item of the active business unit (code unique in the unit; division
/// and category chain of the unit; a generated EAN-13 barcode with Auto Barcode).
class ItemApi {
  ItemApi(this.db, {required this.userId, Query? query, this.store})
      : _access = SalesAccess(db, userId: userId, query: query),
        _tx = query;
  final Database db;
  final String userId;

  /// Where item photos go; null when uploads are not set up in this app.
  final CloudinaryStore? store;
  final SalesAccess _access;
  final Query? _tx;

  static const page = '/configuration/entity-master-data/item-profile';
  static const listLimit = 2000;
  static const maxPhotoBytes = 5 * 1024 * 1024;

  static const itemTypes = ['Raw Material', 'Packaging Material', 'Semi-Finished Goods', 'Finished Goods', 'Trading Goods', 'Consumables', 'Spare Parts', 'Asset', 'Service'];

  static const taxItemTypes = ['Standard Rated', 'Zero Rated', 'Exempted'];

  /// Pre-selected on a new item, as in Managerium ("Finished/Trading Goods").
  static const defaultItemType = 'Finished Goods';

  /// Code prefixes this unit's items use per type; the next code is suggested with them.
  static const codePrefixes = {'Raw Material': 'RM', 'Packaging Material': 'PM', 'Semi-Finished Goods': 'SFG'};

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Item Profile');

  // ── List ───────────────────────────────────────────────────────────────────

  Future<List<ItemRow>> list(SalesScope scope, {String search = '', String? itemType, bool? active}) => SalesAccess.guard(() async {
    final term = search.trim();
    final rows = await _access.q(
      '''
      WITH RECURSIVE chain AS (SELECT id, id AS leaf, name, level, "parentId" FROM item_categories WHERE "businessUnitId" = @unit::uuid
                                UNION ALL SELECT c.id, ch.leaf, c.name, c.level, c."parentId" FROM item_categories c JOIN chain ch ON c.id = ch."parentId")
      SELECT i.id::text AS id, i.code, i.name, i."printedCode", i."itemType", i.uom, i.brand, i.barcode, i."isActive", i."createdAt", i."salesRate"::float8 AS rate,
             i."purchasePrice"::float8 AS cost, i.mrp::float8 AS mrp, i."vatPercent"::float8 AS vat, d.name AS division,
             (SELECT name FROM chain WHERE leaf = i."categoryId" AND level = 1 LIMIT 1) AS category,
             (SELECT COALESCE(SUM(s.qty), 0) FROM stock_entries s WHERE s."itemId" = i.id)::float8 AS stock
        FROM items i LEFT JOIN item_divisions d ON d.id = i."divisionId"
       WHERE i."businessUnitId" = @unit::uuid
             ${term.isEmpty ? '' : 'AND (i.code ILIKE @term OR i.name ILIKE @term OR i."printedCode" ILIKE @term OR i."printedName" ILIKE @term OR i.barcode ILIKE @term OR i.brand ILIKE @term)'}
             ${itemType == null ? '' : 'AND i."itemType" = @type'} ${active == null ? '' : 'AND i."isActive" = @active'}
       ORDER BY i."createdAt" DESC, i.code
       LIMIT $listLimit''',
      {'unit': scope.unit.id, 'term': '%$term%', 'type': itemType, 'active': active},
    );
    return [
      for (final r in rows)
        ItemRow(
          id: r['id'] as String,
          code: r['code'] as String,
          name: r['name'] as String,
          itemType: r['itemType'] as String?,
          uom: r['uom'] as String,
          brand: r['brand'] as String?,
          division: r['division'] as String?,
          category: r['category'] as String?,
          isActive: r['isActive'] == true,
          createdAt: (r['createdAt'] as DateTime).toLocal(),
          salesRate: (r['rate'] as num).toDouble(),
          purchasePrice: (r['cost'] as num?)?.toDouble(),
          mrp: (r['mrp'] as num?)?.toDouble(),
          stock: (r['stock'] as num).toDouble(),
        ),
    ];
  });

  // ── Form ───────────────────────────────────────────────────────────────────

  /// Divisions, categories, units and Sales Tax Setup choices of the unit (the ERP's getFormOptions).
  Future<ItemFormOptions> options(SalesScope scope) => SalesAccess.guard(() async {
    final p = {'unit': scope.unit.id};
    final divisions = await _access.q('SELECT id::text AS id, name FROM item_divisions WHERE "businessUnitId" = @unit::uuid ORDER BY name', p);
    final categories = await _access.q('SELECT id::text AS id, name, "parentId"::text AS parent, level FROM item_categories WHERE "businessUnitId" = @unit::uuid ORDER BY level, name', p);
    final uoms = await _access.q('SELECT name FROM item_uoms WHERE "businessUnitId" = @unit::uuid UNION SELECT DISTINCT uom FROM items WHERE "businessUnitId" = @unit::uuid', p);
    final taxes = await _access.q(
      '''SELECT DISTINCT "vatPercent"::float8 AS vat, "sdPercent"::float8 AS sd, "aitPercent"::float8 AS ait FROM item_tax_setups WHERE "businessUnitId" = @unit::uuid
         UNION SELECT DISTINCT "vatPercent"::float8, "sdPercent"::float8, "aitPercent"::float8 FROM items WHERE "businessUnitId" = @unit::uuid''',
      p,
    );
    final suppliers = await _access.q('SELECT id::text AS id, code, name, phone, "isActive" AS active FROM suppliers WHERE "businessUnitId" = @unit::uuid ORDER BY lower(name), code', p);
    final used = await _access.q(
      '''SELECT DISTINCT 'tag' AS kind, tag AS v FROM items WHERE "businessUnitId" = @unit::uuid AND tag <> ''
         UNION SELECT DISTINCT 'setup', "salesSetup" FROM items WHERE "businessUnitId" = @unit::uuid AND "salesSetup" <> '' ORDER BY 2''',
      p,
    );
    final seen = <String>{};
    final units = [
      for (final u in uoms)
        if (seen.add((u['name'] as String).toLowerCase())) u['name'] as String,
    ]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final taxList = [for (final t in taxes) (vat: (t['vat'] as num).toDouble(), sd: (t['sd'] as num).toDouble(), ait: (t['ait'] as num).toDouble())]
      ..sort((a, b) => a.vat != b.vat ? a.vat.compareTo(b.vat) : (a.sd != b.sd ? a.sd.compareTo(b.sd) : a.ait.compareTo(b.ait)));
    return ItemFormOptions(
      divisions: [for (final d in divisions) (id: d['id'] as String, name: d['name'] as String)],
      categories: [for (final c in categories) (id: c['id'] as String, name: c['name'] as String, parentId: c['parent'] as String?, level: c['level'] as int)],
      uoms: units,
      taxSetups: taxList,
      suppliers: [for (final s in suppliers) (id: s['id'] as String, code: s['code'] as String, name: s['name'] as String, phone: s['phone'] as String?, active: s['active'] == true)],
      tags: [for (final u in used) if (u['kind'] == 'tag') u['v'] as String],
      salesSetups: [for (final u in used) if (u['kind'] == 'setup') u['v'] as String],
    );
  });

  /// Adds a department (the ERP's division) to the unit and gives its id.
  Future<String> addDivision(SalesScope scope, String name) => SalesAccess.guard(() async {
    final clean = _newName(scope, name);
    final p = {'unit': scope.unit.id, 'name': clean};
    if (await _access.one('SELECT 1 AS x FROM item_divisions WHERE "businessUnitId" = @unit::uuid AND lower(name) = lower(@name)', p) != null) throw SalesException('"$clean" already exists.');
    return (await _access.one('INSERT INTO item_divisions (id, "businessUnitId", name) VALUES (gen_random_uuid(), @unit::uuid, @name) RETURNING id::text AS id', p))!['id'] as String;
  });

  /// Adds a category, or a sub / minor category under [parentId], and gives its id.
  Future<String> addCategory(SalesScope scope, String name, {String? parentId}) => SalesAccess.guard(() async {
    final clean = _newName(scope, name);
    var level = 1;
    if (parentId != null) {
      final parent = await _access.one('SELECT level FROM item_categories WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': parentId, 'unit': scope.unit.id});
      if (parent == null) throw SalesException('Select a valid parent category.');
      if ((parent['level'] as int) >= 3) throw SalesException('Minor categories cannot have children.');
      level = (parent['level'] as int) + 1;
    }
    final p = {'unit': scope.unit.id, 'name': clean, 'parent': parentId};
    if (await _access.one('SELECT 1 AS x FROM item_categories WHERE "businessUnitId" = @unit::uuid AND "parentId" IS NOT DISTINCT FROM @parent::uuid AND lower(name) = lower(@name)', p) != null) {
      throw SalesException('"$clean" already exists here.');
    }
    return (await _access.one(
      'INSERT INTO item_categories (id, "businessUnitId", "parentId", level, name, "updatedAt") VALUES (gen_random_uuid(), @unit::uuid, @parent::uuid, @level, @name, now()) RETURNING id::text AS id',
      {...p, 'level': level},
    ))!['id'] as String;
  });

  String _newName(SalesScope scope, String name) {
    if (!scope.may('create') && !scope.may('edit')) throw SalesException('You do not have permission to add this. Ask your administrator for it.');
    final clean = name.trim();
    if (clean.isEmpty) throw SalesException('Name is required.');
    if (clean.length > 100) throw SalesException('Names must be 100 characters or fewer.');
    return clean;
  }

  /// Uploads an item photo and gives its public address, for [ItemInput.photo].
  Future<String> uploadPhoto(Uint8List bytes) => SalesAccess.guard(() async {
    if (store == null) throw SalesException('Photo upload is not set up in this app. Save without the photo, or ask your administrator.');
    if (!(OutletFile.sniff(bytes) ?? '').startsWith('image/')) throw SalesException('The photo must be a PNG, JPEG or WebP picture.');
    if (bytes.length > maxPhotoBytes) throw SalesException('Photos must be 5 MB or smaller.');
    final key = 'items/${(await _access.one('SELECT gen_random_uuid()::text AS id'))!['id']}';
    try {
      await store!.put(key, bytes);
    } on CloudinaryException catch (e) {
      throw SalesException(e.message);
    }
    return store!.fileUrl(key).toString();
  });

  /// The next code for a type with a known prefix (RM-, PM-, SFG-): this unit numbers them on one
  /// running serial, so the next is the highest serial of those codes plus one. Null otherwise.
  Future<String?> suggestCode(SalesScope scope, String itemType) => SalesAccess.guard(() async {
    final prefix = codePrefixes[itemType];
    if (prefix == null) return null;
    final r = await _access.one(
      r'''SELECT COALESCE(MAX(substring(code from '^(?:RM|PM|SFG)-\s*(\d+)$')::int), 0) AS n FROM items WHERE "businessUnitId" = @unit::uuid''',
      {'unit': scope.unit.id},
    );
    return '$prefix-${((r?['n'] as int? ?? 0) + 1).toString().padLeft(5, '0')}';
  });

  Future<ItemInput?> get(SalesScope scope, String id) => SalesAccess.guard(() async {
    final r = await _access.one(
      '''
      SELECT i.*, i."salesRate"::float8 AS rate, i.mrp::float8 AS mrp_, i."dealerPrice"::float8 AS dealer, i."tradingPrice"::float8 AS trading, i."purchasePrice"::float8 AS cost,
             i."vatPercent"::float8 AS vat, i."sdPercent"::float8 AS sd, i."aitPercent"::float8 AS ait, i."altUomFactor"::float8 AS factor, i."netWeight"::float8 AS weight,
             i."maxDiscountPercent"::float8 AS discount, i."reorderQty"::float8 AS reorder, i."supplierId"::text AS supplier,
             i."divisionId"::text AS division, i."categoryId"::text AS category
        FROM items i WHERE i.id = @id::uuid AND i."businessUnitId" = @unit::uuid''',
      {'id': id, 'unit': scope.unit.id},
    );
    if (r == null) return null;
    // Category chain by level from the item's deepest category.
    final chain = <int, String>{};
    String? at = r['category'] as String?;
    for (var depth = 0; at != null && depth < 5; depth++) {
      final c = await _access.one('SELECT id::text AS id, level, "parentId"::text AS parent FROM item_categories WHERE id = @id::uuid', {'id': at});
      if (c == null) break;
      chain[c['level'] as int] = c['id'] as String;
      at = c['parent'] as String?;
    }
    String text(String k) => (r[k] as String?) ?? '';
    String num(String k) {
      final v = r[k] as double?;
      if (v == null) return '';
      return v == v.roundToDouble() ? v.toInt().toString() : v.toString();
    }

    return ItemInput(
      id: id,
      isActive: r['isActive'] == true,
      autoBarcode: r['autoBarcode'] == true,
      canBeSold: r['canBeSold'] == true,
      canBePurchased: r['canBePurchased'] == true,
      canBeProduced: r['canBeProduced'] == true,
      canBeRented: r['canBeRented'] == true,
      noDecimal: r['noDecimal'] == true,
      allowEbt: r['allowEbt'] == true,
      isDefault: r['isDefault'] == true,
      code: text('code'),
      printedCode: text('printedCode'),
      name: text('name'),
      printedName: text('printedName'),
      itemType: text('itemType'),
      uom: text('uom'),
      divisionId: r['division'] as String?,
      categoryId: chain[1],
      subCategoryId: chain[2],
      minorCategoryId: chain[3],
      altUom: text('altUom'),
      altUnit: num('factor'),
      netWeight: (r['weight'] as double? ?? 0) == 0 ? '' : num('weight'),
      netWeightUnit: text('netWeightUnit'),
      barcode: text('barcode'),
      brand: text('brand'),
      sellingPrice: num('rate'),
      retailPrice: num('mrp_'),
      dealerPrice: num('dealer'),
      tradingPrice: num('trading'),
      purchasePrice: num('cost'),
      vatPercent: num('vat'),
      sdPercent: num('sd'),
      aitPercent: num('ait'),
      tracking: text('tracking') == 'BATCH' ? 'BATCH' : 'NONE',
      imageUrl: r['imageUrl'] as String?,
      supplierId: r['supplier'] as String?,
      tag: text('tag'),
      maxDiscount: num('discount'),
      reorderQty: num('reorder'),
      salesSetup: text('salesSetup'),
      taxItemType: text('taxItemType'),
    );
  });

  /// The ERP's itemInputSchema checks.
  static String? validate(ItemInput d) {
    final amount = RegExp(r'^\d{1,12}(\.\d{1,2})?$'), qty3 = RegExp(r'^\d{1,11}(\.\d{1,3})?$'), pct = RegExp(r'^\d{1,3}(\.\d{1,2})?$');
    if (d.code.trim().isEmpty) return 'Master item code is required.';
    if (d.code.trim().length > 30) return 'Master item code must be 30 characters or fewer.';
    if (d.printedCode.trim().isEmpty) return 'Printed item code is required.';
    if (d.printedCode.trim().length > 30) return 'Printed item code must be 30 characters or fewer.';
    if (d.name.trim().isEmpty) return 'Master item name is required.';
    if (d.name.trim().length > 200 || d.printedName.trim().length > 200) return 'Item names must be 200 characters or fewer.';
    if (d.printedName.trim().isEmpty) return 'Printed / customer name is required.';
    if (!itemTypes.contains(d.itemType)) return 'Select an item type.';
    if (d.uom.trim().isEmpty) return 'UOM is required.';
    if (d.uom.trim().length > 20 || d.altUom.trim().length > 20) return 'Units must be 20 characters or fewer.';
    if (d.subCategoryId != null && d.categoryId == null) return 'Select a category first.';
    if (d.minorCategoryId != null && d.subCategoryId == null) return 'Select a sub category first.';
    final alt = d.altUnit.trim();
    if (alt.isNotEmpty && !(qty3.hasMatch(alt) && double.parse(alt) > 0)) return 'Alt. unit: enter a number above 0 (up to 3 decimals).';
    if (alt.isNotEmpty && d.altUom.trim().isEmpty) return 'Choose the alt. UOM for this unit.';
    final weight = d.netWeight.trim();
    if (weight.isNotEmpty && !(qty3.hasMatch(weight) && double.parse(weight) > 0)) return 'Net weight: enter a number above 0 (up to 3 decimals).';
    if (weight.isNotEmpty && d.netWeightUnit.trim().isEmpty) return 'Choose the net weight unit.';
    final reorder = d.reorderQty.trim();
    if (reorder.isNotEmpty && !(qty3.hasMatch(reorder) && double.parse(reorder) > 0)) return 'Re-order/minimum qty: enter a number above 0 (up to 3 decimals).';
    if (d.tag.trim().length > 100 || d.salesSetup.trim().length > 100) return 'Tag and sales setup must be 100 characters or fewer.';
    if (d.taxItemType.isNotEmpty && !taxItemTypes.contains(d.taxItemType)) return 'Select a valid tax item type.';
    if (d.barcode.trim().length > 60) return 'Barcode must be 60 characters or fewer.';
    if (d.brand.trim().length > 100) return 'Brand must be 100 characters or fewer.';
    for (final (label, v) in [('Standard sales price', d.sellingPrice), ('MRP', d.retailPrice), ('Dealer price', d.dealerPrice), ('Trading price', d.tradingPrice), ('Cost price', d.purchasePrice)]) {
      if (v.trim().isNotEmpty && !amount.hasMatch(v.trim())) return '$label: enter an amount (up to 2 decimals).';
    }
    for (final (label, v) in [('VAT', d.vatPercent), ('SD', d.sdPercent), ('AIT', d.aitPercent), ('Max discount', d.maxDiscount)]) {
      if (v.trim().isNotEmpty && !(pct.hasMatch(v.trim()) && double.parse(v.trim()) <= 100)) return '$label %: enter 0 to 100 (up to 2 decimals).';
    }
    return null;
  }

  /// Creates the item, or saves [ItemInput.id]. Returns its id and code.
  Future<({String id, String code})> save(SalesScope scope, ItemInput d) => SalesAccess.guard(() async {
    final editing = d.id != null;
    if (!scope.may(editing ? 'edit' : 'create')) throw SalesException('You do not have permission to ${editing ? 'edit' : 'create'} items. Ask your administrator for it.');
    final invalid = validate(d);
    if (invalid != null) throw SalesException(invalid);
    final unit = scope.unit.id;
    // Settled first: if the connection drops and the transaction runs again, an item that was
    // already saved is found instead of its own code being "already used".
    final newId = editing ? null : (await _access.one('SELECT gen_random_uuid()::text AS id'))!['id'] as String;
    Future<T> inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);
    return inTx((raw) async {
      Future<List<Map<String, dynamic>>> t(String sql, [Map<String, Object?> p = const {}]) => raw(sql, {for (final e in p.entries) if (RegExp('@${e.key}\\b').hasMatch(sql)) e.key: e.value});
      if (newId != null) {
        final saved = (await t('SELECT code FROM items WHERE id = @id::uuid', {'id': newId})).firstOrNull;
        if (saved != null) return (id: newId, code: saved['code'] as String);
      }
      String? existingCode;
      if (editing) {
        final e = (await t('SELECT code FROM items WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': d.id, 'unit': unit})).firstOrNull;
        if (e == null) throw SalesException('Item not found.');
        existingCode = e['code'] as String;
      }
      // The supplier, division and category chain must belong to the unit.
      if (d.supplierId != null && (await t('SELECT 1 FROM suppliers WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': d.supplierId, 'unit': unit})).isEmpty) {
        throw SalesException('Select a supplier of this business unit.');
      }
      if (d.divisionId != null && (await t('SELECT 1 FROM item_divisions WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': d.divisionId, 'unit': unit})).isEmpty) {
        throw SalesException('Select a division of this business unit.');
      }
      Future<void> level(String? id, int lvl, String? parent, String label) async {
        if (id == null) return;
        final c = (await t('SELECT level, "parentId"::text AS parent FROM item_categories WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': id, 'unit': unit})).firstOrNull;
        if (c == null || c['level'] != lvl || c['parent'] != parent) throw SalesException('Select a valid $label.');
      }

      await level(d.categoryId, 1, null, 'category');
      await level(d.subCategoryId, 2, d.categoryId, 'sub category of the selected category');
      await level(d.minorCategoryId, 3, d.subCategoryId, 'minor category of the selected sub category');
      final code = d.code.trim();
      if (code != existingCode) {
        final taken = await t('SELECT id::text AS id FROM items WHERE "businessUnitId" = @unit::uuid AND code = @code', {'unit': unit, 'code': code});
        if (taken.isNotEmpty && taken.first['id'] != d.id) throw SalesException('Item code "$code" is already used in this business unit.');
      }
      var barcode = d.barcode.trim();
      if (barcode.isEmpty && d.autoBarcode) {
        // EAN-13 in the in-store range (prefix 20) with a check digit.
        final seq = await t(
          '''INSERT INTO document_sequences ("businessUnitId", "docType", year, "lastNumber", "updatedAt") VALUES (@unit::uuid, 'ITEM_BARCODE', 0, 1, now())
             ON CONFLICT ("businessUnitId", "docType", year) DO UPDATE SET "lastNumber" = document_sequences."lastNumber" + 1, "updatedAt" = now() RETURNING "lastNumber"''',
          {'unit': unit},
        );
        barcode = ean13('20${(seq.single['lastNumber'] as int).toString().padLeft(10, '0')}');
      }
      String? orNull(String v) => v.trim().isEmpty ? null : v.trim();
      final values = {
        'code': code,
        'name': d.name.trim(),
        'printedCode': d.printedCode.trim(),
        'printedName': d.printedName.trim(),
        'itemType': d.itemType,
        'uom': d.uom.trim(),
        'division': d.divisionId,
        'category': d.minorCategoryId ?? d.subCategoryId ?? d.categoryId,
        'altUom': orNull(d.altUom),
        'altUnit': orNull(d.altUnit),
        'netWeight': orNull(d.netWeight),
        'netWeightUnit': orNull(d.netWeightUnit),
        'tracking': d.tracking,
        'barcode': orNull(barcode),
        'brand': orNull(d.brand),
        'rate': orNull(d.sellingPrice) ?? '0',
        'mrp': orNull(d.retailPrice),
        'dealer': orNull(d.dealerPrice),
        'trading': orNull(d.tradingPrice),
        'cost': orNull(d.purchasePrice),
        'vat': orNull(d.vatPercent) ?? '0',
        'sd': orNull(d.sdPercent) ?? '0',
        'ait': orNull(d.aitPercent) ?? '0',
        'autoBarcode': d.autoBarcode,
        'canBeSold': d.canBeSold,
        'canBePurchased': d.canBePurchased,
        'canBeProduced': d.canBeProduced,
        'canBeRented': d.canBeRented,
        'noDecimal': d.noDecimal,
        'allowEbt': d.allowEbt,
        'isDefault': d.isDefault,
        'isActive': d.isActive,
        'unit': unit,
        'id': d.id ?? newId,
        'image': d.photo?.url,
        'supplier': d.supplierId,
        'tag': orNull(d.tag),
        'discount': orNull(d.maxDiscount),
        'reorder': orNull(d.reorderQty),
        'setup': orNull(d.salesSetup),
        'taxItem': orNull(d.taxItemType),
      };
      final set = '''${d.photo == null ? '' : '"imageUrl" = @image, '}code = @code, name = @name, "printedCode" = @printedCode, "printedName" = @printedName, "itemType" = @itemType, uom = @uom, "divisionId" = @division::uuid,
               "categoryId" = @category::uuid, "altUom" = @altUom, "altUomFactor" = @altUnit::numeric, "netWeight" = @netWeight::numeric, "netWeightUnit" = @netWeightUnit, tracking = @tracking,
               barcode = @barcode, brand = @brand, "salesRate" = @rate::numeric, mrp = @mrp::numeric, "dealerPrice" = @dealer::numeric, "tradingPrice" = @trading::numeric,
               "purchasePrice" = @cost::numeric, "vatPercent" = @vat::numeric, "sdPercent" = @sd::numeric, "aitPercent" = @ait::numeric, "autoBarcode" = @autoBarcode, "canBeSold" = @canBeSold,
               "canBePurchased" = @canBePurchased, "canBeProduced" = @canBeProduced, "canBeRented" = @canBeRented, "noDecimal" = @noDecimal, "allowEbt" = @allowEbt, "isDefault" = @isDefault,
               "supplierId" = @supplier::uuid, tag = @tag, "maxDiscountPercent" = @discount::numeric, "reorderQty" = @reorder::numeric, "salesSetup" = @setup, "taxItemType" = @taxItem,
               "isActive" = @isActive, "updatedAt" = now()''';
      if (editing) {
        await t('UPDATE items SET $set WHERE id = @id::uuid', values);
        return (id: d.id!, code: code);
      }
      await t('INSERT INTO items (id, "businessUnitId", code, name, uom, "updatedAt") VALUES (@id::uuid, @unit::uuid, @code, @name, @uom, now())', values);
      await t('UPDATE items SET $set WHERE id = @id::uuid', values);
      return (id: newId!, code: code);
    });
  });
}

/// [body] (12 digits) with its EAN-13 check digit.
String ean13(String body) {
  var sum = 0;
  for (var i = 0; i < body.length; i++) {
    sum += int.parse(body[i]) * (i.isEven ? 1 : 3);
  }
  return '$body${(10 - sum % 10) % 10}';
}

// ── Types ────────────────────────────────────────────────────────────────────

class ItemRow {
  const ItemRow({
    required this.id,
    required this.code,
    required this.name,
    this.itemType,
    required this.uom,
    this.brand,
    this.division,
    this.category,
    required this.isActive,
    required this.createdAt,
    required this.salesRate,
    this.purchasePrice,
    this.mrp,
    required this.stock,
  });
  final String id, code, name, uom;
  final String? itemType, brand, division, category;
  final bool isActive;
  final DateTime createdAt;
  final double salesRate, stock;
  final double? purchasePrice, mrp;
}

typedef ItemSupplier = ({String id, String code, String name, String? phone, bool active});

class ItemFormOptions {
  const ItemFormOptions({required this.divisions, required this.categories, required this.uoms, required this.taxSetups, this.suppliers = const [], this.tags = const [], this.salesSetups = const []});
  final List<({String id, String name})> divisions;
  final List<({String id, String name, String? parentId, int level})> categories;
  final List<String> uoms;
  final List<({double vat, double sd, double ait})> taxSetups;
  final List<ItemSupplier> suppliers;

  /// Those the items already have.
  final List<String> tags, salesSetups;

  ItemFormOptions copyWith({List<({String id, String name})>? divisions, List<({String id, String name, String? parentId, int level})>? categories}) => ItemFormOptions(
        divisions: divisions ?? this.divisions,
        categories: categories ?? this.categories,
        uoms: uoms,
        taxSetups: taxSetups,
        suppliers: suppliers,
        tags: tags,
        salesSetups: salesSetups,
      );

  List<({String id, String name, String? parentId, int level})> under(int level, String? parentId) => [for (final c in categories) if (c.level == level && (level == 1 || c.parentId == parentId)) c];
}

/// An item as the form edits it (the ERP's ItemInput: text fields where '' means "not set").
class ItemInput {
  const ItemInput({
    this.id,
    this.isActive = true,
    this.autoBarcode = false,
    this.canBeSold = true,
    this.canBePurchased = true,
    this.canBeProduced = false,
    this.canBeRented = false,
    this.noDecimal = false,
    this.allowEbt = false,
    this.isDefault = false,
    this.code = '',
    this.printedCode = '',
    this.name = '',
    this.printedName = '',
    this.itemType = ItemApi.defaultItemType,
    this.uom = '',
    this.divisionId,
    this.categoryId,
    this.subCategoryId,
    this.minorCategoryId,
    this.altUom = '',
    this.altUnit = '',
    this.netWeight = '',
    this.netWeightUnit = '',
    this.barcode = '',
    this.brand = '',
    this.sellingPrice = '',
    this.retailPrice = '',
    this.dealerPrice = '',
    this.tradingPrice = '',
    this.purchasePrice = '',
    this.vatPercent = '',
    this.sdPercent = '',
    this.aitPercent = '',
    this.tracking = 'NONE',
    this.supplierId,
    this.tag = '',
    this.maxDiscount = '',
    this.reorderQty = '',
    this.salesSetup = '',
    this.taxItemType = '',
    this.imageUrl,
    this.photo,
  });
  final String? id;
  final bool isActive, autoBarcode, canBeSold, canBePurchased, canBeProduced, canBeRented, noDecimal, allowEbt, isDefault;
  final String code, printedCode, name, printedName, itemType, uom, altUom, altUnit, netWeight, netWeightUnit, barcode, brand;
  final String sellingPrice, retailPrice, dealerPrice, tradingPrice, purchasePrice, vatPercent, sdPercent, aitPercent, tracking;
  final String tag, maxDiscount, reorderQty, salesSetup, taxItemType;
  final String? supplierId, divisionId, categoryId, subCategoryId, minorCategoryId;

  /// The stored photo, as read. [photo] is what to store: null leaves it as it is, a null url takes it away.
  final String? imageUrl;
  final ({String? url})? photo;
}
