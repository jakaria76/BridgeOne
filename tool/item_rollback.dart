// Checks Item List / Create Item inside a transaction that is always rolled back:
//   dart run tool/item_rollback.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/items/item_api.dart';

class _Rollback implements Exception {}

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final user = await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first});
    final userId = user!['id'] as String;
    try {
      await db.inTransaction((q) async {
        final api = ItemApi(db, userId: userId, query: q);
        final scope = await api.scope();
        final rows = await api.list(scope);
        stdout.writeln('unit ${scope.unit.name} · may create ${scope.may('create')} · items ${rows.length}: ${rows.take(3).map((r) => '${r.code} ${r.name} ${r.itemType} ${r.createdAt.toIso8601String().substring(0, 10)} ${r.salesRate} stock ${r.stock}').join(' | ')}');
        stdout.writeln('search "milk" ${(await api.list(scope, search: 'milk')).length} · raw materials ${(await api.list(scope, itemType: 'Raw Material')).length} · inactive ${(await api.list(scope, active: false)).length}');
        final o = await api.options(scope);
        stdout.writeln('divisions ${o.divisions.length} · categories ${o.under(1, null).length} top · uoms ${o.uoms} · taxes ${o.taxSetups}');
        final code = await api.suggestCode(scope, 'Raw Material');
        stdout.writeln('suggested $code (FG: ${await api.suggestCode(scope, 'Finished Goods')})');
        final top = o.under(1, null).firstOrNull;
        final sub = top == null ? null : o.under(2, top.id).firstOrNull;
        final saved = await api.save(scope, ItemInput(code: code!, printedCode: code, name: 'Rollback Test Item', printedName: 'Rollback Test Item', itemType: 'Raw Material', uom: 'Kg', categoryId: top?.id, subCategoryId: sub?.id, autoBarcode: true, sellingPrice: '125.5', purchasePrice: '100', vatPercent: '15', altUom: 'Bag', altUnit: '50'));
        final back = await api.get(scope, saved.id);
        stdout.writeln('saved ${saved.code}: barcode ${back!.barcode} category ${back.categoryId == top?.id} sub ${back.subCategoryId == sub?.id} price ${back.sellingPrice} cost ${back.purchasePrice} vat ${back.vatPercent} alt ${back.altUom}/${back.altUnit}');
        stdout.writeln('next suggestion ${await api.suggestCode(scope, 'Packaging Material')}');
        for (final (label, input) in [
          ('duplicate', ItemInput(code: code, printedCode: code, name: 'X', printedName: 'X', uom: 'Pcs')),
          ('sub without category', ItemInput(code: 'T-1', printedCode: 'T-1', name: 'X', printedName: 'X', uom: 'Pcs', subCategoryId: sub?.id ?? '00000000-0000-0000-0000-000000000000')),
          ('alt unit without uom', ItemInput(code: 'T-2', printedCode: 'T-2', name: 'X', printedName: 'X', uom: 'Pcs', altUnit: '12')),
          ('bad vat', ItemInput(code: 'T-3', printedCode: 'T-3', name: 'X', printedName: 'X', uom: 'Pcs', vatPercent: '150')),
        ]) {
          try {
            await api.save(scope, input);
            stdout.writeln('NOT refused: $label');
          } on SalesException catch (e) {
            stdout.writeln('refused $label: ${e.message}');
          }
        }
        await api.save(scope, ItemInput(id: saved.id, code: saved.code, printedCode: saved.code, name: 'Rollback Test Item 2', printedName: 'RTI 2', itemType: 'Raw Material', uom: 'Kg', isActive: false, barcode: back.barcode, sellingPrice: '130'));
        final edited = await api.get(scope, saved.id);
        stdout.writeln('edited: ${edited!.name} active ${edited.isActive} price ${edited.sellingPrice} barcode kept ${edited.barcode == back.barcode} category cleared ${edited.categoryId == null}');
        // Net weight, photo, and departments / categories added on the spot.
        final top2 = await api.addCategory(scope, 'Rollback Category');
        final sub2 = await api.addCategory(scope, 'Rollback Sub', parentId: top2);
        final minor2 = await api.addCategory(scope, 'Rollback Minor', parentId: sub2);
        final dept = await api.addDivision(scope, 'Rollback Department');
        ItemInput full({({String? url})? photo}) => ItemInput(id: saved.id, code: saved.code, printedCode: saved.code, name: 'Rollback Test Item 3', printedName: 'RTI 3', itemType: 'Raw Material', uom: 'Kg', divisionId: dept, categoryId: top2, subCategoryId: sub2, minorCategoryId: minor2, netWeight: '150', netWeightUnit: 'gm', photo: photo);
        await api.save(scope, full(photo: (url: 'https://photos.test/1')));
        await api.save(scope, full());
        final kept = await api.get(scope, saved.id);
        stdout.writeln('added: department ${kept!.divisionId == dept} · chain ${kept.categoryId == top2 && kept.subCategoryId == sub2 && kept.minorCategoryId == minor2} · net weight ${kept.netWeight} ${kept.netWeightUnit} · photo kept ${kept.imageUrl}');
        await api.save(scope, full(photo: (url: null)));
        final s = o.suppliers.first;
        stdout.writeln('suppliers ${o.suppliers.length}, first ${s.code}');
        await api.save(scope, ItemInput(id: saved.id, code: saved.code, printedCode: saved.code, name: 'Rollback Test Item 4', printedName: 'RTI 4', itemType: 'Raw Material', uom: 'Kg', supplierId: s.id, tag: 'Rollback Tag', maxDiscount: '7.5', reorderQty: '20.125', salesSetup: 'Rollback Setup', taxItemType: 'Zero Rated'));
        final six = (await api.get(scope, saved.id))!;
        final after = await api.options(scope);
        stdout.writeln('supplier ${six.supplierId == s.id} · ${six.tag} · ${six.maxDiscount} · ${six.reorderQty} · ${six.salesSetup} · ${six.taxItemType} · offered next ${after.tags} ${after.salesSetups}');
        stdout.writeln('photo removed ${(await api.get(scope, saved.id))!.imageUrl == null}');
        for (final (label, run) in [
          ('same department', () => api.addDivision(scope, 'rollback department')),
          ('same category', () => api.addCategory(scope, 'ROLLBACK SUB', parentId: top2)),
          ('child of a minor category', () => api.addCategory(scope, 'X', parentId: minor2)),
        ]) {
          try {
            await run();
            stdout.writeln('NOT refused: $label');
          } on SalesException catch (e) {
            stdout.writeln('refused $label: ${e.message}');
          }
        }
        throw _Rollback();
      });
    } on _Rollback {
      stdout.writeln('rolled back');
    }
    stdout.writeln('after rollback: ${await db.one("SELECT (SELECT count(*) FROM items WHERE name LIKE 'Rollback%')::int AS items, (SELECT count(*) FROM item_categories WHERE name LIKE 'Rollback%')::int AS categories, (SELECT count(*) FROM item_divisions WHERE name LIKE 'Rollback%')::int AS departments, (SELECT count(*) FROM items)::int AS all")}');
  } finally {
    await db.close();
  }
}
