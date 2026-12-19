// Runs every Transfer Report view on the live database; it only reads:
//   dart run tool/transfer_report_check.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/inventory/transfer_report_api.dart';

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final userId = (await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first}))!['id'] as String;
    final api = TransferReportApi(db, userId: userId);
    final scope = await api.scope(), o = await api.options(scope), w = o.warehouses.first;
    for (final view in transferReportViews) {
      for (final based in transferReportBases) {
        // With every filter, then with none.
        for (final full in [true, false]) {
          final r = await api.run(
            scope,
            TransferReportQuery(
              view: view,
              basedOn: based,
              from: DateTime(2026),
              to: api.today,
              code: full ? 'tr-' : '',
              fromOfficeId: full ? w.officeId : null,
              fromWarehouseId: full ? w.id : null,
              toOfficeId: full ? w.officeId : null,
              toWarehouseId: full ? w.id : null,
            ),
            o,
          );
          stdout.writeln('$view / $based${full ? ' (filtered)' : ''}: ${r.rows.length} rows');
        }
      }
    }
  } finally {
    await db.close();
  }
}
