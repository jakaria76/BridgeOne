// Reads the Product Gallery (read only): dart run tool/gallery_check.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/sales/gallery_api.dart';

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final user = await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first});
    final api = ProductGalleryApi(db, userId: user!['id'] as String);
    final scope = await api.scope();
    final items = await api.items(scope);
    stdout.writeln('items ${items.length} · with image ${items.where((i) => i.imageUrl != null).length} · hide stock ${scope.hideStock}');
    for (final i in items.take(6)) {
      stdout.writeln('  ${i.code} ${i.name} rate ${i.rate} mrp ${i.mrp} stock ${i.stock} pack ${i.altUom}/${i.altUomFactor}');
    }
    final withStock = items.where((i) => (i.stock ?? 0) != 0).firstOrNull;
    if (withStock != null) stdout.writeln('by warehouse ${withStock.code}: ${await api.stockByWarehouse(scope, withStock.id)}');
  } finally {
    await db.close();
  }
}
