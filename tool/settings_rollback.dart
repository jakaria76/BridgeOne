// Change Branch and Company profile on the live database; every save is inside a transaction that
// is always rolled back, and the logo goes to a pretend Cloudinary:
//   dart run tool/settings_rollback.dart <phone>
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bridge_one/core/cloudinary.dart';
import 'package:bridge_one/core/database.dart';
import 'package:bridge_one/sales/sales_access.dart';
import 'package:bridge_one/settings/company_api.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Rollback implements Exception {}

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  Future<String> state() async => jsonEncode(await db.query('''
      SELECT (SELECT md5(string_agg(c::text, '' ORDER BY id)) FROM companies c) AS c, (SELECT md5(string_agg(b::text, '' ORDER BY id)) FROM business_units b) AS b,
             (SELECT md5(string_agg(o::text, '' ORDER BY id)) FROM offices o) AS o, (SELECT count(*)::int FROM office_assets) AS a'''));
  try {
    final user = (await db.one('SELECT id::text AS id, name FROM users WHERE phone = @p', {'p': args.first}))!;
    final id = user['id'] as String;
    final name = user['name'] as String;
    final before = await state();
    final live = CompanyApi(db, userId: id, userName: name);
    final b = await live.branches();
    stdout.writeln('branches ${[for (final u in b.units) u.name]}, now ${b.current.name}');
    for (final u in b.units) {
      SalesAccess.chosenUnit = (_) => u.id;
      final p = await live.load();
      final scope = await SalesAccess(db, userId: id).scope(page: '/sales/orders', title: 'Sales Order');
      stdout.writeln('picked ${u.name}: profile ${p.unit.name} (${p.unit.dateFormat}), ${p.offices.length} offices; Sales opens in ${scope.unit.name} with ${scope.offices.length} offices; edit company ${p.mayEditCompany} unit ${p.mayEditUnit}');
    }
    SalesAccess.chosenUnit = (_) => '00000000-0000-0000-0000-000000000000';
    stdout.writeln('unknown unit falls back to ${(await live.branches()).current.name}');
    SalesAccess.chosenUnit = null;
    try {
      await db.inTransaction((q) async {
        final store = CloudinaryStore(cloudName: 'test', uploadPreset: 'test', client: MockClient((_) async => http.Response('{}', 200)));
        final api = CompanyApi(db, userId: id, userName: name, store: store, query: q);
        final p = await api.load();
        final office = p.offices.first;
        for (final (label, save) in <(String, Future<void> Function())>[
          ('bad mail', () => api.save(company: (id: p.company.id, address: 'A', email: 'N/A'))),
          ('empty address', () => api.save(unit: (id: p.unit.id, address: ' ', contact: '01840484845', email: 'a@b.com'))),
          ('bad contact', () => api.save(unit: (id: p.unit.id, address: 'A', contact: 'abc', email: 'a@b.com'))),
          ('bad bin', () => api.save(office: (id: office.id, address: 'A', phone: '', email: '', bin: '12 3'))),
          ('not a picture', () => api.setLogo(office.id, Uint8List.fromList([1, 2, 3, 4]))),
        ]) {
          try {
            await save();
            stdout.writeln('NOT refused: $label');
          } on CompanyException catch (e) {
            stdout.writeln('refused $label: ${e.message}');
          }
        }
        await api.save(
          company: (id: p.company.id, address: 'Test company address', email: 'test@example.com'),
          unit: (id: p.unit.id, address: 'Test unit', contact: '+880 1800-000000', email: 'unit@example.com'),
          office: (id: office.id, address: 'Test office', phone: '01800000000', email: '', bin: 'BIN-1'),
        );
        final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0]);
        await api.setLogo(office.id, png);
        final first = (await api.load()).offices.first.logoKey;
        await api.setLogo(office.id, png);
        final s = await api.load();
        final o = s.offices.first;
        stdout.writeln('saved: ${s.company.address}, ${s.company.email} | ${s.unit.address}, ${s.unit.contact}, ${s.unit.email} | ${o.address}, ${o.phone}, ${o.email}, ${o.bin}; names kept ${s.company.name == p.company.name && s.unit.name == p.unit.name}');
        stdout.writeln('logo replaced ${first != null && o.logoKey != null && o.logoKey != first}');
        for (final r in await q('SELECT feature, "actionType", path, "entityId" FROM audit_logs WHERE "userId" = @u AND "createdAt" >= now()', {'u': id})) {
          stdout.writeln('audit ${r['feature']} ${r['actionType']} ${(r['path'] as String).replaceAll(RegExp(r'[0-9a-f]{8}-[0-9a-f-]{27}'), '<id>')} entity ${r['entityId'] != null}');
        }
        throw _Rollback();
      });
    } on _Rollback {
      stdout.writeln('rolled back; unchanged ${await state() == before}');
    }
  } finally {
    await db.close();
  }
}
