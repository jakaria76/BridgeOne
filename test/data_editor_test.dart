import 'package:bridge_one/access/access_api.dart' show AccessException;
import 'package:bridge_one/access/data_api.dart';
import 'package:bridge_one/access/data_screen.dart';
import 'package:bridge_one/core/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

const offices = [
  DbColumn(name: 'id', type: 'uuid', category: 'U', required: true, key: true),
  DbColumn(name: 'name', type: 'character varying(150)', category: 'S', required: true),
  DbColumn(name: 'phone', type: 'character varying(30)', category: 'S'),
  DbColumn(name: 'isActive', type: 'boolean', category: 'B', required: true, defaultSql: 'true'),
  DbColumn(name: 'passwordHash', type: 'character varying(500)', category: 'S'),
  DbColumn(name: 'createdAt', type: 'timestamp(3) with time zone', category: 'D', required: true, defaultSql: 'CURRENT_TIMESTAMP'),
  DbColumn(name: 'updatedAt', type: 'timestamp(3) with time zone', category: 'D', required: true),
];

/// The ERP with one table, offices; [master] says whether the login is a master.
FakeAnswer erp({bool master = true}) => (sql, p) {
      if (sql.contains('AS ok FROM users')) return [{'ok': master}];
      if (sql.contains('FROM pg_class c')) return [{'name': 'offices', 'rows': 5, 'keyed': true}, {'name': 'audit_logs', 'rows': 900, 'keyed': true}];
      if (sql.contains('FROM pg_attribute a')) {
        return [
          for (final c in offices) {'name': c.name, 'type': c.type, 'cat': c.category, 'required': c.required, 'def': c.defaultSql, 'auto': false, 'options': null, 'key': c.key},
        ];
      }
      if (sql.startsWith('SELECT "id"::text')) return [{'id': 'o1', 'name': 'Head Office', 'phone': '017', 'isActive': 'true', 'passwordHash': 'x', 'createdAt': '2026-01-01', 'updatedAt': '2026-01-01'}];
      if (sql.startsWith('UPDATE') || sql.startsWith('DELETE')) return [{'hit': 1}];
      if (sql.startsWith('INSERT INTO public.')) return [{'id': 'new'}];
      return const [];
    };

void main() {
  test('an update sets only what changed, by the key, with the column types; keys and secrets stay', () {
    final (sql, params) = DataApi.updateSql('offices', offices, {'id': 'o1'}, {'name': 'HO', 'phone': null});
    expect(sql, 'UPDATE public."offices" SET "name" = @v0::text::character varying(150), "phone" = NULL, "updatedAt" = now() WHERE "id" = @k0::text::uuid');
    expect(params, {'v0': 'HO', 'k0': 'o1'});
    expect(() => DataApi.updateSql('offices', offices, {'id': 'o1'}, {'id': 'o2'}), throwsA(isA<AccessException>()));
    expect(() => DataApi.updateSql('offices', offices, {'id': 'o1'}, {'passwordHash': 'x'}), throwsA(isA<AccessException>()));
    expect(DataApi.ident('a"b'), '"a""b"');
  });

  test('an insert leaves defaults to the database and fills a new id and updatedAt', () {
    final (sql, params) = DataApi.insertSql('offices', offices, {'name': 'Depot', 'phone': null, 'isActive': null});
    expect(sql, 'INSERT INTO public."offices" ("id", "name", "updatedAt") VALUES (gen_random_uuid(), @v0::text::character varying(150), now()) RETURNING "id"::text AS "id"');
    expect(params, {'v0': 'Depot'});
    expect(() => DataApi.insertSql('offices', offices, {'name': null}), throwsA(isA<AccessException>().having((e) => e.message, 'message', contains('Fill name'))));
  });

  test('only a master changes data; the ERP history is never changed; each change is logged', () async {
    final notMaster = DataApi(FakeDb(erp(master: false)), userId: 'u', userName: 'U');
    await expectLater(notMaster.update('offices', {'id': 'o1'}, {'name': 'X'}), throwsA(isA<AccessException>().having((e) => e.message, 'message', contains('CPanel'))));
    final db = FakeDb(erp());
    final api = DataApi(db, userId: 'dev', userName: 'Dev');
    await expectLater(api.update('audit_logs', {'id': 'a'}, {'name': 'X'}), throwsA(isA<AccessException>()));
    await api.update('offices', {'id': 'o1'}, {'name': 'X'});
    expect(await api.insert('offices', {'name': 'Depot'}), 'new');
    await api.delete('offices', {'id': 'o1'});
    final logs = db.queries.where((q) => q.contains('INSERT INTO audit_logs')).length;
    expect(logs, 3);
  });

  testWidgets('a table, a row, a change and Save', (tester) async {
    tester.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final db = FakeDb(erp());
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: DataTablesScreen(api: DataApi(db, userId: 'dev', userName: 'Dev'))));
    await tester.pumpAndSettle();
    expect(find.text('2 tables of the ERP database'), findsOneWidget);
    await tester.tap(find.byKey(const Key('table-offices')));
    await tester.pumpAndSettle();
    expect(find.text('Head Office'), findsOneWidget);
    await tester.tap(find.byKey(const Key('row-o1')));
    await tester.pumpAndSettle();
    expect(find.text('Nothing changed'), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('id'))).enabled, isFalse, reason: 'the key of a saved row stays');
    await tester.enterText(find.byKey(const ValueKey('name')), 'Head Office 2');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save 1 change'));
    await tester.pumpAndSettle();
    expect(db.queries.where((q) => q.startsWith('UPDATE public."offices" SET "name"')), hasLength(1));
    expect(find.text('Head Office'), findsOneWidget, reason: 'back on the list, read again');
  });
}
