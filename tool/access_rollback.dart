// Team Access on the live database; every save is inside a transaction that is always rolled back:
//   dart run tool/access_rollback.dart <phone of a master account>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/access/access_api.dart';
import 'package:bridge_one/core/database.dart';

class _Rollback implements Exception {}

Future<void> main(List<String> args) async {
  final db = Database(url: (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String);
  const tables = ['users', 'roles', 'permission_groups', 'permission_group_entries', 'user_permission_groups', 'user_permission_overrides', 'permission_audit_logs', 'user_business_unit_access', 'user_office_access', 'user_warehouse_access', 'employees', 'employee_salaries', 'attendance_device_commands', 'business_units'];
  // "lastLoginAt" and sessions move while people work.
  Future<String> state() async => jsonEncode(await db.query('SELECT ${tables.map((t) => '(SELECT md5(coalesce(string_agg(x, \'\' ORDER BY x), \'\')) FROM (SELECT (to_jsonb(t) - \'lastLoginAt\' - \'updatedAt\')::text AS x FROM $t t) s) AS $t').join(', ')}'));
  Future<void> refused(String label, Future<Object?> Function() fn) async {
    try {
      await fn();
      stdout.writeln('NOT refused: $label');
    } on AccessException catch (e) {
      stdout.writeln('refused $label: ${e.message}');
    }
  }

  try {
    final boss = (await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first}))!['id'] as String;
    final before = await state();
    final live = AccessApi(db, userId: boss);
    final watch = Stopwatch()..start();
    final people = await live.people();
    stdout.writeln('people ${people.length} (${watch.elapsedMilliseconds} ms), blocked ${people.where((p) => p.blocked).length}, with own changes ${people.where((p) => p.overrides > 0).length}');
    final groups = (await live.groups()).groups;
    stdout.writeln('groups ${[for (final g in groups) '${g.code}:${countGrants(g.grants)}p/${g.users}u']}');
    final unknown = await db.query('SELECT DISTINCT "activityKey" AS k FROM permission_group_entries UNION SELECT DISTINCT "activityKey" FROM user_permission_overrides');
    stdout.writeln('stored pages this app does not know: ${[for (final r in unknown) if (!accessPageModule.containsKey(r['k'])) r['k']]}');
    final roles = (await live.roles()).roles;
    stdout.writeln('roles ${[for (final r in roles) '${r.name}:${r.users}']}');
    watch.reset();
    final biggest = roles.reduce((a, b) => a.users > b.users ? a : b);
    final role = await live.role(biggest.id);
    stdout.writeln('role ${biggest.name}: ${role.members.length} people, ${role.reports.where((r) => r.open > 0).length} of ${role.reports.length} reports open to some (${watch.elapsedMilliseconds} ms)');
    final o = await live.newUserOptions();
    stdout.writeln('new user: ${o.offices.length} offices, ${o.designations.length} designations, ${o.types.length} types, ${o.withoutLogin.length} without login, ${o.options.warehouses.length} warehouses');

    try {
      await db.inTransaction((q) async {
        final api = AccessApi(db, userId: boss, query: q, hash: (p) async => 'test-hash');
        final unit = o.options.units.firstWhere((u) => o.options.offices.any((x) => x.unit == u.id));
        final office = o.options.offices.firstWhere((x) => x.unit == unit.id);
        NewUser person({String phone = '01000000001', String? employee, String? office_, String password = 'secret1', String nid = ''}) =>
            NewUser(employeeId: employee, name: 'Test Person', phone: phone, nid: nid, officeId: office_ ?? office.id, joining: DateTime(2026, 12, 19), gross: '25,001', designation: 'Tester', employeeType: 'Full Time', password: password, confirm: 'secret1', roleId: roles.first.id, groupId: groups.firstWhere((g) => g.code == 'SALES-REPRESENTATIVE').id, org: const OrgAccess().add(o.options, unit: unit.id, office: office.id, allWarehouse: true));
        await refused('password mismatch', () => api.createUser(person(password: 'secret2')));
        await refused('used phone', () => api.createUser(person(phone: people.first.phone)));
        final id = await api.createUser(person());
        final e = (await q('SELECT e."employeeCode", e."attendanceId", e."isUser", e."joiningDate"::text AS j, s."sgGross"::text AS g, s."sgBasic"::text AS b, s."sgConveyance"::text AS c, (SELECT count(*) FROM attendance_device_commands d WHERE d."employeeId" = e.id)::int AS cmd FROM employees e LEFT JOIN employee_salaries s ON s."employeeId" = e.id WHERE e."userId" = @id::uuid', {'id': id})).single;
        stdout.writeln('created: $e');
        await refused('same phone again', () => api.createUser(person()));
        var p = await api.person(id);
        stdout.writeln('opened: ${p.person.groups}, role ${p.person.role}, signs in ${p.person.signsIn}, rows ${p.org.rows(p.options)}');
        await api.savePerson(id,
            access: (signsIn: true, status: 'SUSPENDED', master: null, groupIds: p.groupIds, overrides: {('/sales/reports', 'view'): true, ('/sales/orders', 'create'): false}),
            org: const OrgAccess().add(p.options, allOffice: true, allWarehouse: true),
            login: (phone: '01000000002', roleId: null, hideStock: true, password: 'secret9', confirm: 'secret9'));
        p = await api.person(id);
        stdout.writeln('saved: ${p.person.status}, blocked ${p.person.blocked}, ${p.person.phone}, role ${p.roleId}, hide ${p.hideStock}, ${p.overrides}, ${p.org.rows(p.options)}, units ${p.org.units.length} offices ${p.org.offices.length} stores ${p.org.warehouses.length}');
        if (o.withoutLogin.isNotEmpty) {
          final second = await api.createUser(person(phone: '01000000003', employee: o.withoutLogin.first.id));
          stdout.writeln('login for an employee: ${(await api.person(second)).person.employeeCode != null}');
        }

        final actor = AccessApi(db, userId: id, query: q);
        await refused('suspended tester opens people', actor.people);
        await api.savePerson(id, access: (signsIn: true, status: 'ACTIVE', master: null, groupIds: p.groupIds, overrides: p.overrides));
        await refused('tester without Manage opens people', actor.people);
        final g = await api.saveGroup(name: 'Test group', code: 'test_group', description: '', active: true, grants: {AccessApi.groupPage: {'view', 'manage'}, '/sales/orders': {'view'}});
        await refused('same code', () => api.saveGroup(name: 'Other', code: 'TEST_GROUP', description: '', active: true, grants: {}));
        await refused('same name', () => api.saveGroup(name: 'test GROUP', code: 'XX', description: '', active: true, grants: {}));
        await api.setGroupPeople(g, add: {id}, remove: {});
        await refused('delete with people', () => api.deleteGroup(g));
        final me = await actor.me();
        stdout.writeln('manager now: manages ${me.manages}, adds people ${me.addsPeople}');
        await refused('manager on own access', () => actor.savePerson(id, org: const OrgAccess()));
        await refused('manager on the master', () => actor.savePerson(boss, org: const OrgAccess()));
        final other = people.firstWhere((x) => !x.master).id;
        final big = groups.firstWhere((x) => x.code == 'SALES-HEAD').id;
        await refused('manager gives more than he has', () => actor.setGroupPeople(big, add: {other}, remove: {}));
        await refused('manager allows more than he has', () => actor.savePerson(other, access: (signsIn: true, status: 'ACTIVE', master: null, groupIds: {}, overrides: {('/accounts', 'view'): true})));
        await refused('manager makes a master', () => actor.savePerson(other, access: (signsIn: true, status: 'ACTIVE', master: true, groupIds: {}, overrides: {})));
        await refused('manager edits a group', () => actor.saveGroup(id: g, name: 'X', code: 'XX', description: '', active: true, grants: {}));

        final sr = groups.firstWhere((x) => x.code == 'SALES-REPRESENTATIVE');
        final entries = (await q('SELECT count(*)::int AS n FROM permission_group_entries WHERE "groupId" = @g::uuid', {'g': sr.id})).single['n'];
        await api.saveGroup(id: sr.id, name: sr.name, code: sr.code, description: sr.description, active: sr.active, grants: sr.grants);
        final again = (await api.groups()).groups.firstWhere((x) => x.id == sr.id);
        stdout.writeln('group saved unchanged: ${sameGrants(sr.grants, again.grants)}, rows $entries → ${(await q('SELECT count(*)::int AS n FROM permission_group_entries WHERE "groupId" = @g::uuid', {'g': sr.id})).single['n']}');
        final copy = await api.copyGroup(sr.id);
        final copied = (await api.groups()).groups.firstWhere((x) => x.id == copy);
        stdout.writeln('copy: ${copied.name} ${copied.code} active ${copied.active} same ${sameGrants(copied.grants, sr.grants)}');
        await api.deleteGroup(copy);

        await api.addRole('Test role');
        await refused('role twice', () => api.addRole('test ROLE'));
        watch.reset();
        final changed = await api.setRoleReports(biggest.id, {'/accounts/financial-reports': true});
        stdout.writeln('saved in ${watch.elapsedMilliseconds} ms');
        int open(({Set<String> members, List<AccessPerson> people, List<RoleReport> reports, int counted}) r) => r.reports.firstWhere((x) => x.page.key == '/accounts/financial-reports').open;
        final opened = await api.role(biggest.id);
        stdout.writeln('report opened for $changed: ${open(opened)} of ${opened.counted}');
        await api.setRoleReports(biggest.id, {'/accounts/financial-reports': false});
        stdout.writeln('closed again: ${open(await api.role(biggest.id))}, own changes left ${(await api.people()).fold(0, (n, x) => n + x.overrides) - people.fold(0, (n, x) => n + x.overrides)} more');
        await api.setRolePeople(biggest.id, add: {id}, remove: {});
        stdout.writeln('in the role: ${(await api.role(biggest.id)).members.contains(id)}');

        final b = (await api.branches()).first;
        await api.setModule(b.id, 'quality', on: false);
        await api.setModule(b.id, 'quality', on: false);
        final off = (await api.branches()).first.off;
        await api.setModule(b.id, 'quality', on: true);
        stdout.writeln('module off: $off; on again: ${(await api.branches()).first.off}');
        stdout.writeln('history ${await q('SELECT operation, count(*)::int AS n FROM permission_audit_logs WHERE "createdAt" >= now() - interval \'1 second\' GROUP BY 1 ORDER BY 1')}');
        stdout.writeln('logs ${await q('SELECT feature, "actionType", count(*)::int AS n FROM audit_logs WHERE "createdAt" >= now() - interval \'1 second\' AND "userId" = @u GROUP BY 1, 2 ORDER BY 1, 2', {'u': boss})}');
        throw _Rollback();
      });
    } on _Rollback {
      stdout.writeln('rolled back; unchanged ${await state() == before}');
    }
  } finally {
    await db.close();
  }
}
