import 'dart:convert';

import '../core/config.dart';
import '../core/database.dart';
import '../core/password.dart';
import '../sales/sales_access.dart';
import 'access_pages.dart';
import 'designation_group.dart';

class AccessException implements Exception {
  AccessException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// What can be given on a page, in the ERP's order, with its name.
const accessActions = {'view': 'View', 'create': 'Create', 'edit': 'Edit', 'delete': 'Delete', 'approve': 'Approve', 'manage': 'Manage'};

/// Given actions per page: {"/sales/orders": {view, create}}.
typedef Grants = Map<String, Set<String>>;

final accessPageModule = {for (final m in accessModules) for (final p in m.pages) p.key: (module: m, page: p)};

Grants copyGrants(Grants g) => {for (final e in g.entries) if (e.value.isNotEmpty) e.key: {...e.value}};
int countGrants(Grants g) => g.values.fold(0, (n, a) => n + a.length);
bool sameGrants(Grants a, Grants b) => countGrants(a) == countGrants(b) && a.entries.every((e) => e.value.every((x) => b[e.key]?.contains(x) ?? false));

bool _has(Grants g, String page, String action) => g[page]?.contains(action) ?? false;

/// A permission group: ready-made access for people who do the same job.
class AccessGroup {
  const AccessGroup({required this.id, required this.name, required this.code, this.description = '', this.active = true, this.fullAccess = false, this.grants = const {}, this.users = 0, this.updatedBy, this.updatedAt});
  final String id, name, code, description;
  final bool active, fullAccess;
  final Grants grants;
  final int users;
  final String? updatedBy;
  final DateTime? updatedAt;

  /// What it gives: nothing while inactive, every page with full access.
  Grants get gives => !active ? const {} : (fullAccess ? _everything : grants);
}

final Grants _everything = {for (final key in accessPageModule.keys) key: accessActions.keys.toSet()};

/// My Workspace comes with every login unless it is taken away.
final Grants _defaults = {
  for (final m in accessModules)
    if (m.id == 'ess') for (final p in m.pages) p.key: {'view', 'create', 'edit', 'delete'},
};

/// What a person has from the default pages and their groups, before their own changes.
Grants baseGrants(Iterable<AccessGroup> groups) {
  final out = copyGrants(_defaults);
  for (final g in groups) {
    for (final e in g.gives.entries) {
      (out[e.key] ??= {}).addAll(e.value);
    }
  }
  return out;
}

/// [base] with the person's own changes ("page action": allowed or not); a change always wins.
Grants withOverrides(Grants base, Map<(String, String), bool> overrides) {
  final out = copyGrants(base);
  for (final MapEntry(key: (page, action), value: allow) in overrides.entries) {
    allow ? (out[page] ??= {}).add(action) : out[page]?.remove(action);
  }
  return out;
}

/// The login using Team Access and what it may hand out: only what it has itself.
class AccessActor {
  const AccessActor({required this.id, required this.name, required this.master, required this.grants});
  final String id, name;
  final bool master;
  final Grants grants;

  bool may(String page, String action) => master || _has(grants, page, action);
  bool holds(Grants wanted) => master || wanted.entries.every((e) => e.value.every((a) => _has(grants, e.key, a)));
  bool mayGive(AccessGroup g) => master || (!g.fullAccess && holds(g.grants));

  /// Opening logins, their access and branches.
  bool get manages => may(AccessApi.groupPage, 'manage');
  bool get seesGroups => may(AccessApi.groupPage, 'view');
  bool get addsPeople => manages && may(AccessApi.employeePage, 'create');
  bool get addsRoles => may(AccessApi.employeePage, 'create');
  bool get setsModules => may(AccessApi.unitPage, 'edit');
  bool get opens => manages || seesGroups;

  /// Why this login may not change [id]'s access, or null.
  String? blockOn(String id, {required bool master}) {
    if (id == this.id) return 'You cannot change your own access.';
    if (master && !this.master) return 'Only the master account can change a master account.';
    return null;
  }
}

/// A login in the list.
class AccessPerson {
  const AccessPerson({required this.id, required this.name, required this.phone, this.master = false, this.signsIn = true, this.status = 'ACTIVE', this.employeeCode, this.designation, this.office, this.role, this.groups = const [], this.overrides = 0, this.lastLogin});
  final String id, name, phone, status;
  final bool master, signsIn;
  final String? employeeCode, designation, office, role;
  final List<String> groups;
  final int overrides;
  final DateTime? lastLogin;

  bool get blocked => !master && (!signsIn || status != 'ACTIVE');
}

typedef Named = ({String id, String name});

/// The branches, offices and warehouses there are.
class OrgOptions {
  const OrgOptions({required this.units, required this.offices, required this.warehouses});
  final List<Named> units;
  final List<({String id, String name, String unit})> offices;
  final List<({String id, String name, String office})> warehouses;
}

/// Where a person works; an "all" also covers the ones made later.
class OrgAccess {
  const OrgAccess({this.units = const {}, this.offices = const {}, this.warehouses = const {}, this.allUnits = false, this.allOffices = false, this.allWarehouses = false});
  final Set<String> units, offices, warehouses;
  final bool allUnits, allOffices, allWarehouses;

  bool get isEmpty => units.isEmpty && offices.isEmpty && warehouses.isEmpty && !allUnits && !allOffices && !allWarehouses;

  bool same(OrgAccess o) {
    bool eq(Set<String> a, Set<String> b) => a.length == b.length && a.containsAll(b);
    return allUnits == o.allUnits && allOffices == o.allOffices && allWarehouses == o.allWarehouses && (allUnits || eq(units, o.units)) && (allOffices || eq(offices, o.offices)) && (allWarehouses || eq(warehouses, o.warehouses));
  }

  /// Adds a branch ([unit] null = all), its [office] (null with [allOffice] = all of them) and
  /// a warehouse the same way, as the ERP's User Permission does.
  OrgAccess add(OrgOptions o, {String? unit, String? office, bool allOffice = false, String? warehouse, bool allWarehouse = false}) {
    final choices = [for (final x in o.offices) if (unit == null || x.unit == unit) x.id];
    final picked = allOffice ? choices : [?office];
    final stores = [for (final w in o.warehouses) if (picked.contains(w.office) && (allWarehouse || w.id == warehouse)) w.id];
    return OrgAccess(
      units: {...units, if (unit == null) for (final u in o.units) u.id else unit},
      offices: {...offices, ...picked},
      warehouses: {...warehouses, ...stores},
      allUnits: allUnits || unit == null,
      allOffices: allOffices || (unit == null && allOffice),
      allWarehouses: allWarehouses || (unit == null && allOffice && allWarehouse),
    );
  }

  /// What is given, as rows: everything, a branch, or an office with its warehouses.
  List<({String key, String unit, String office, String warehouses})> rows(OrgOptions o) {
    if (allUnits && allOffices && allWarehouses) return const [(key: 'all', unit: 'All branches', office: 'All offices', warehouses: 'All warehouses')];
    final stores = {for (final w in o.warehouses) if (allWarehouses || warehouses.contains(w.id)) w.id};
    final shown = {for (final x in o.offices) if (allOffices || offices.contains(x.id)) x.id, for (final w in o.warehouses) if (stores.contains(w.id)) w.office};
    return [
      for (final u in o.units)
        if (o.offices.any((x) => x.unit == u.id && shown.contains(x.id)))
          for (final x in o.offices.where((x) => x.unit == u.id && shown.contains(x.id)))
            (
              key: x.id,
              unit: u.name,
              office: x.name,
              warehouses: () {
                final all = o.warehouses.where((w) => w.office == x.id).toList();
                final got = all.where((w) => stores.contains(w.id)).toList();
                return got.isEmpty ? 'No warehouse' : (got.length == all.length && all.length > 1 ? 'All ${all.length} warehouses' : got.map((w) => w.name).join(', '));
              }(),
            )
        else if (allUnits || units.contains(u.id))
          (key: u.id, unit: u.name, office: 'All offices of the branch', warehouses: ''),
    ];
  }

  /// Without the row [key] of [rows]; the branch goes too once none of its offices is left.
  OrgAccess remove(OrgOptions o, String key) {
    if (key == 'all') return const OrgAccess();
    final nowUnits = allUnits ? {for (final u in o.units) u.id} : units;
    final office = o.offices.where((x) => x.id == key).firstOrNull;
    if (office == null) return OrgAccess(units: {...nowUnits}..remove(key), offices: offices, warehouses: warehouses, allOffices: allOffices, allWarehouses: allWarehouses);
    final gone = {for (final w in o.warehouses) if (w.office == key) w.id};
    final left = {...(allOffices ? {for (final x in o.offices) x.id} : offices)}..remove(key);
    final stays = o.offices.any((x) => x.unit == office.unit && left.contains(x.id));
    final stores = allWarehouses ? {for (final w in o.warehouses) w.id} : warehouses;
    return OrgAccess(units: stays ? nowUnits : ({...nowUnits}..remove(office.unit)), offices: left, warehouses: {...stores}..removeAll(gone), allUnits: allUnits && stays);
  }
}

/// Everything Team Access can change about one login.
class PersonAccess {
  const PersonAccess({required this.person, required this.active, required this.roleId, required this.hideStock, required this.groupIds, required this.overrides, required this.org, required this.groups, required this.roles, required this.options, required this.actor, this.block});
  final AccessPerson person;

  /// The ERP's separate "active" switch of the account (off = inactive whatever the status).
  final bool active;
  final String? roleId;
  final bool hideStock;
  final Set<String> groupIds;
  final Map<(String, String), bool> overrides;
  final OrgAccess org;
  final List<AccessGroup> groups;
  final List<Named> roles;
  final OrgOptions options;
  final AccessActor actor;

  /// Why it cannot be changed, or null.
  final String? block;
}

/// Choices for a new user, and the employees who have no login yet.
class NewUserOptions {
  const NewUserOptions({required this.offices, required this.designations, this.departments = const [], required this.types, required this.people, required this.withoutLogin, required this.roles, required this.groups, required this.options, required this.actor, this.nextCode});
  final List<Named> offices;
  final List<String> designations, departments, types, people;

  /// The Employee ID a new person would get now; another save first may take it.
  final String? nextCode;
  final List<({String id, String name, String mobile})> withoutLogin;
  final List<Named> roles;
  final List<AccessGroup> groups;
  final OrgOptions options;
  final AccessActor actor;
}

/// A new person, or ([employeeId]) a login for an employee who has none.
class NewUser {
  const NewUser({this.employeeId, this.name = '', required this.phone, this.nid = '', this.email = '', this.designation, this.department, this.employeeType, this.officeId, this.supervisor, this.lineManager, this.joining, this.gross = '', this.gender, this.religion, this.bloodGroup, this.birth, this.address = '', required this.password, required this.confirm, this.roleId, this.groupId, this.signsIn = true, this.hideStock = false, this.master = false, this.org = const OrgAccess()});
  final String? employeeId, designation, department, employeeType, officeId, supervisor, lineManager, roleId, groupId, gender, religion, bloodGroup;
  final String name, phone, nid, email, gross, address, password, confirm;
  final DateTime? joining, birth;
  final bool signsIn, hideStock, master;
  final OrgAccess org;
}

typedef AccessRole = ({String id, String name, int users});

/// A report or dashboard, and how many of the role's people can open it.
typedef RoleReport = ({AccessPage page, String module, int open});

typedef BranchModules = ({String id, String name, Set<String> off});

/// Modules a branch can switch off (the ERP's lib/navigation/business-unit-modules.ts).
const branchModules = {'hrm': 'HRM', 'inventory': 'Inventory', 'assets': 'Assets', 'quality': 'Quality Management', 'purchase': 'Purchase', 'account': 'Accounts', 'production': 'Production', 'sales': 'Sales', 'rtm': 'RTM', 'crm': 'CRM', 'pos': 'POS'};

/// The pages a role's "reports & tabs" lists: reports, dashboards and analytics of every module.
final reportPages = [
  for (final m in accessModules)
    if (m.id != 'ess')
      for (final p in m.pages)
        if (RegExp(r'report|dashboard|analytics|ledger|command center', caseSensitive: false).hasMatch('${p.label} ${p.card ?? ''}')) (module: m.label, page: p),
];

/// Configuration › Team Access, ported from the ERP's access.service, personal-info.service
/// (login, User Permission, roles) and employee.service. Nobody but the master account can give
/// what they do not have, or touch a master account; nobody changes their own access. Each
/// change is written to the ERP's permission history and its System Logs.
class AccessApi {
  AccessApi(this.db, {required this.userId, this._query, this.hash = hashPassword});
  final Database db;
  final String userId;
  final Query? _query;

  /// Makes a password hash; replaced in tests, as the real one takes seconds.
  final Future<String> Function(String password) hash;

  static const groupPage = '/configuration/security/permission-group';
  static const employeePage = '/configuration/entity-master-data/employee';
  static const unitPage = '/configuration/business-config/business-units';

  static final _phone = RegExp(r'^\+?[0-9]{6,15}$');
  static final _email = RegExp(r"^[A-Za-z0-9_+'-]+(\.[A-Za-z0-9_+'-]+)*@([A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?\.)+[A-Za-z]{2,}$");
  static final _code = RegExp(r'^[A-Za-z0-9_-]+$');
  static const _types = ['Full Time', 'Part Time', 'Contractual', 'Probation', 'Intern'];

  /// The ERP's lists for an employee.
  static const genders = ['Male', 'Female', 'Other'];
  static const religions = ['Islam', 'Hinduism', 'Christianity', 'Buddhism', 'Others'];
  static const bloodGroups = ['A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-'];

  /// Whether [value] can be a mobile number to sign in with.
  static bool validPhone(String value) => _phone.hasMatch(value.replaceAll(RegExp(r'[\s()-]'), ''));

  // Every group shares one Employee ID series, 10000–19999: the first free one.
  static const _nextCodeSql = '''
      SELECT (SELECT s.c FROM generate_series((SELECT coalesce(max("employeeCode"::bigint) + 1, 10000) FROM employees WHERE "employeeCode" ~ '^[0-9]{5}\$' AND "employeeCode"::bigint BETWEEN 10000 AND 19999), 99999) AS s(c)
               WHERE NOT EXISTS (SELECT 1 FROM employees e WHERE e."employeeCode" = s.c::text) ORDER BY 1 LIMIT 1)::text AS code''';

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DbException catch (e) {
      throw AccessException(e.message);
    } on SalesException catch (e) {
      throw AccessException(e.message);
    }
  }

  Query get _read => _query ?? db.query;
  Future<T> _transaction<T>(Future<T> Function(Query q) fn) => _guard(() => _query == null ? db.inTransaction(fn) : fn(_query));

  // ── Who is asking ──

  Future<AccessActor> me() => _guard(() => _actor(_read));

  Future<AccessActor> _actor(Query q) async {
    final u = (await q('SELECT name, "isMaster", "isActive" AND "erpAccess" AND status::text = \'ACTIVE\' AS open FROM users WHERE id = @id', {'id': userId})).firstOrNull;
    if (u == null) throw AccessException('Your login was not found. Sign in again.');
    final master = u['isMaster'] == true;
    if (!master && u['open'] != true) throw AccessException('Your login can no longer be used. Contact your administrator.');
    if (master) return AccessActor(id: userId, name: u['name'] as String, master: true, grants: const {});
    final (groups, overrides) = await _accessOf(q, userId);
    final all = await _groups(q, ids: groups);
    return AccessActor(id: userId, name: u['name'] as String, master: false, grants: withOverrides(baseGrants(all), overrides));
  }

  Future<AccessActor> _needs(Query q, bool Function(AccessActor a) ok, String what) async {
    final a = await _actor(q);
    if (!ok(a)) throw AccessException('You may not $what. Ask the master account for it.');
    return a;
  }

  /// Stored keys of pages the app knows, with actions that still apply; the rest give nothing.
  static bool _applies(String page, String action) => accessPageModule.containsKey(page) && accessActions.containsKey(action);

  static Future<(List<String>, Map<(String, String), bool>)> _accessOf(Query q, String id) async {
    final rows = await q('''
      SELECT "groupId"::text AS id, NULL AS "activityKey", NULL AS action, NULL AS effect FROM user_permission_groups WHERE "userId" = @id::uuid
      UNION ALL SELECT NULL, "activityKey", action, effect::text FROM user_permission_overrides WHERE "userId" = @id::uuid''', {'id': id});
    return (
      [for (final g in rows) ?g['id'] as String?],
      {for (final o in rows) if (o['id'] == null && _applies(o['activityKey'] as String, o['action'] as String)) (o['activityKey'] as String, o['action'] as String): o['effect'] == 'ALLOW'},
    );
  }

  static Future<List<AccessGroup>> _groups(Query q, {List<String>? ids}) async {
    if (ids != null && ids.isEmpty) return const [];
    final only = ids == null ? '' : 'WHERE g.id::text = ANY(@ids::text[])';
    final params = {'ids': ?ids};
    final groups = await q('''
      SELECT g.id::text AS id, g.name, g.code, g.description, g.status::text AS status, g."fullAccess", g."updatedByName", g."updatedAt",
             (SELECT count(*) FROM user_permission_groups u WHERE u."groupId" = g.id)::int AS users
        FROM permission_groups g $only ORDER BY g.name''', params);
    final entries = await q('''
      SELECT g."groupId"::text AS id, g."activityKey", g."canView", g."canCreate", g."canEdit", g."canDelete", g."canApprove", g."canManage"
        FROM permission_group_entries g ${ids == null ? '' : 'WHERE g."groupId"::text = ANY(@ids::text[])'}''', params);
    final grants = <String, Grants>{};
    for (final e in entries) {
      final page = e['activityKey'] as String;
      final given = {for (final a in accessActions.keys) if (e[_column(a)] == true && _applies(page, a)) a};
      if (given.isNotEmpty) (grants[e['id'] as String] ??= {})[page] = given;
    }
    return [
      for (final g in groups)
        AccessGroup(
          id: g['id'] as String,
          name: g['name'] as String,
          code: g['code'] as String,
          description: g['description'] as String? ?? '',
          active: g['status'] == 'ACTIVE',
          fullAccess: g['fullAccess'] == true,
          grants: g['fullAccess'] == true ? const {} : (grants[g['id']] ?? const {}),
          users: g['users'] as int,
          updatedBy: g['updatedByName'] as String?,
          updatedAt: g['updatedAt'] as DateTime?,
        ),
    ];
  }

  static String _column(String action) => 'can${action[0].toUpperCase()}${action.substring(1)}';

  // ── People ──

  static const _personSql = '''
      SELECT u.id::text AS id, u.name, u.phone, u."isMaster", u."erpAccess", u."isActive", u.status::text AS status, u."lastLoginAt", u."roleId"::text AS "roleId", u."hideStockInSales",
             u."allBusinessUnits", u."allOffices", u."allWarehouses", r.name AS role, e."employeeCode", e.designation, o.name AS office,
             (SELECT array_agg(g.name ORDER BY g.name) FROM user_permission_groups ug JOIN permission_groups g ON g.id = ug."groupId" WHERE ug."userId" = u.id) AS groups,
             (SELECT count(*) FROM user_permission_overrides x WHERE x."userId" = u.id)::int AS overrides
        FROM users u LEFT JOIN roles r ON r.id = u."roleId" LEFT JOIN employees e ON e."userId" = u.id LEFT JOIN offices o ON o.id = e."officeId"''';

  static AccessPerson _person(Map<String, dynamic> r) => AccessPerson(
        id: r['id'] as String,
        name: r['name'] as String,
        phone: r['phone'] as String,
        master: r['isMaster'] == true,
        signsIn: r['erpAccess'] == true,
        status: r['isActive'] == true ? r['status'] as String : 'INACTIVE',
        employeeCode: r['employeeCode'] as String?,
        designation: r['designation'] as String?,
        office: r['office'] as String?,
        role: r['role'] as String?,
        groups: [for (final g in (r['groups'] as List?) ?? const []) g as String],
        overrides: r['overrides'] as int,
        lastLogin: r['lastLoginAt'] as DateTime?,
      );

  Future<List<AccessPerson>> people() => _guard(() async {
        await _needs(_read, (a) => a.manages, 'see people and their access');
        return [for (final r in await _read('$_personSql ORDER BY u.name')) _person(r)];
      });

  Future<PersonAccess> person(String id) => _guard(() async {
        final actor = await _needs(_read, (a) => a.manages, "see people's access");
        final r = (await _read('$_personSql WHERE u.id = @id::uuid', {'id': id})).firstOrNull;
        if (r == null) throw AccessException('This login was deleted in the ERP.');
        final (groupIds, overrides) = await _accessOf(_read, id);
        final person = _person(r);
        final lists = await _options(_read);
        return PersonAccess(
          person: person,
          active: r['isActive'] == true,
          roleId: r['roleId'] as String?,
          hideStock: r['hideStockInSales'] == true,
          groupIds: groupIds.toSet(),
          overrides: overrides,
          org: await _orgOf(_read, id, r),
          groups: await _groups(_read),
          roles: lists.roles,
          options: lists.options,
          actor: actor,
          block: actor.blockOn(id, master: person.master),
        );
      });

  static Future<OrgAccess> _orgOf(Query q, String id, Map<String, dynamic> user) async {
    final rows = await q('''
      SELECT 'u' AS kind, "businessUnitId"::text AS id FROM user_business_unit_access WHERE "userId" = @id::uuid
      UNION ALL SELECT 'o', "officeId"::text FROM user_office_access WHERE "userId" = @id::uuid
      UNION ALL SELECT 'w', "warehouseId"::text FROM user_warehouse_access WHERE "userId" = @id::uuid''', {'id': id});
    Set<String> ids(String kind) => {for (final r in rows) if (r['kind'] == kind) r['id'] as String};
    return OrgAccess(
      units: ids('u'),
      offices: ids('o'),
      warehouses: ids('w'),
      allUnits: user['allBusinessUnits'] == true,
      allOffices: user['allOffices'] == true,
      allWarehouses: user['allWarehouses'] == true,
    );
  }

  static Future<({OrgOptions options, List<Named> roles})> _options(Query q) async {
    final rows = await q('''
      SELECT 'u' AS kind, id::text AS id, name, NULL AS parent FROM business_units
      UNION ALL SELECT 'o', id::text, name, "businessUnitId"::text FROM offices
      UNION ALL SELECT 'w', id::text, name, "officeId"::text FROM warehouses
      UNION ALL SELECT 'r', id::text, name, NULL FROM roles ORDER BY name''');
    Iterable<Map<String, dynamic>> of(String kind) => rows.where((r) => r['kind'] == kind);
    Named named(Map<String, dynamic> r) => (id: r['id'] as String, name: r['name'] as String);
    return (
      options: OrgOptions(
        units: [for (final r in of('u')) named(r)],
        offices: [for (final r in of('o')) (id: r['id'] as String, name: r['name'] as String, unit: r['parent'] as String)],
        warehouses: [for (final r in of('w')) (id: r['id'] as String, name: r['name'] as String, office: r['parent'] as String)],
      ),
      roles: [for (final r in of('r')) named(r)],
    );
  }

  /// Saves what changed about the login [id], all or nothing; parts left null are not touched.
  /// Taking sign-in away, suspending or a new password ends its sessions on the ERP website.
  Future<void> savePerson(
    String id, {
    ({bool signsIn, String status, bool? master, Set<String> groupIds, Map<(String, String), bool> overrides})? access,
    OrgAccess? org,
    ({String phone, String? roleId, bool hideStock, String password, String confirm})? login,
  }) async {
    String? hashed;
    var phone = '';
    if (login != null) {
      phone = _cleanPhone(login.phone);
      if (login.password.isNotEmpty) {
        _checkPassword(login.password, login.confirm);
        hashed = await hash(login.password);
      }
    }
    await _transaction((q) async {
      final actor = await _needs(q, (a) => a.manages, "change people's access");
      final u = (await q('SELECT id::text AS id, "isMaster", "erpAccess", status::text AS status, phone FROM users WHERE id = @id::uuid FOR UPDATE', {'id': id})).firstOrNull;
      if (u == null) throw AccessException('This login was deleted in the ERP.');
      final block = actor.blockOn(id, master: u['isMaster'] == true);
      if (block != null) throw AccessException(block);

      if (access != null) await _saveAccess(q, actor, id, u, access);
      if (org != null) {
        await _saveOrg(q, id, org);
        await _log(q, actor, 'Employee', 'UPDATE', '/api/configuration/security/users/$id/org-access');
      }
      if (login != null) {
        if ((await q('SELECT 1 AS hit FROM users WHERE phone = @phone AND id <> @id::uuid', {'phone': phone, 'id': id})).isNotEmpty) throw AccessException('This phone number is already used by another account.');
        await q(
          'UPDATE users SET phone = @phone, "roleId" = @role::uuid, "hideStockInSales" = @hide ${hashed == null ? '' : ', "passwordHash" = @hash'}, "updatedAt" = now() WHERE id = @id::uuid',
          {'id': id, 'phone': phone, 'role': login.roleId, 'hide': login.hideStock, 'hash': ?hashed},
        );
        if (hashed != null) await q('DELETE FROM user_sessions WHERE "userId" = @id::uuid', {'id': id});
        await _log(q, actor, 'Employee', 'UPDATE', '/api/configuration/security/users/$id/credentials');
      }
    });
  }

  Future<void> _saveAccess(Query q, AccessActor actor, String id, Map<String, dynamic> u, ({bool signsIn, String status, bool? master, Set<String> groupIds, Map<(String, String), bool> overrides}) to) async {
    final master = to.master ?? (u['isMaster'] == true);
    if (master != (u['isMaster'] == true) && !actor.master) throw AccessException('Only the master account can make or remove master accounts.');
    if (!const {'ACTIVE', 'INACTIVE', 'SUSPENDED'}.contains(to.status)) throw AccessException('Choose a status.');
    final (groupsWere, were) = await _accessOf(q, id);
    final added = to.groupIds.difference(groupsWere.toSet()).toList();
    await _checkGroups(q, actor, added);
    final allows = <String, Set<String>>{};
    for (final MapEntry(key: (page, action), value: allow) in to.overrides.entries) {
      if (!_applies(page, action)) throw AccessException('Unknown permission $page · $action.');
      if (allow && were[(page, action)] != true) (allows[page] ??= {}).add(action);
    }
    if (!actor.holds(allows)) throw AccessException('You can only allow permissions you have yourself.');

    await q(
      'UPDATE users SET "erpAccess" = @access, status = @status::text::"UserStatus", "isActive" = @active, "isMaster" = @master, "updatedAt" = now() WHERE id = @id::uuid',
      {'id': id, 'access': to.signsIn, 'status': to.status, 'active': to.status != 'INACTIVE', 'master': master},
    );
    await q('DELETE FROM user_permission_groups WHERE "userId" = @id::uuid AND NOT ("groupId"::text = ANY(@keep::text[]))', {'id': id, 'keep': to.groupIds.toList()});
    await _addGroups(q, id, added);
    // Changes on pages this app does not know (newer in the ERP) are left alone.
    await q('DELETE FROM user_permission_overrides WHERE "userId" = @id::uuid AND "activityKey" = ANY(@known::text[])', {'id': id, 'known': accessPageModule.keys.toList()});
    await _addOverrides(q, id, to.overrides);
    if (!to.signsIn || to.status != 'ACTIVE') await q('DELETE FROM user_sessions WHERE "userId" = @id::uuid', {'id': id});

    Object overrides(Map<(String, String), bool> m) => [for (final MapEntry(key: (page, action), value: allow) in m.entries) {'featureKey': page, 'action': action, 'effect': allow ? 'ALLOW' : 'DENY'}];
    await _history(
      q,
      actor,
      'USER_ACCESS_UPDATE',
      user: id,
      before: {'erpAccess': u['erpAccess'], 'status': u['status'], 'isMaster': u['isMaster'], 'groupIds': groupsWere, 'overrides': overrides(were)},
      after: {'erpAccess': to.signsIn, 'status': to.status, 'isMaster': master, 'groupIds': to.groupIds.toList(), 'overrides': overrides(to.overrides)},
    );
    await _log(q, actor, 'Security Access', 'UPDATE', '/api/configuration/security/users/$id/access', method: 'PATCH');
  }

  static Future<void> _checkGroups(Query q, AccessActor actor, List<String> ids) async {
    final groups = await _groups(q, ids: ids);
    if (groups.length != ids.length) throw AccessException('A group was deleted in the ERP. Open the page again.');
    final refused = groups.where((g) => !actor.mayGive(g)).firstOrNull;
    if (refused != null) throw AccessException(refused.fullAccess ? 'Only the master account can give a full-access group.' : 'You can only give groups whose permissions you have yourself (${refused.name}).');
  }

  static Future<void> _addGroups(Query q, String id, List<String> groups) async {
    if (groups.isEmpty) return;
    await q('INSERT INTO user_permission_groups ("userId", "groupId") SELECT @id::uuid, g::uuid FROM unnest(@groups::text[]) AS g ON CONFLICT DO NOTHING', {'id': id, 'groups': groups});
  }

  static Future<void> _addOverrides(Query q, String id, Map<(String, String), bool> overrides) async {
    if (overrides.isEmpty) return;
    await q(
      '''
      INSERT INTO user_permission_overrides ("userId", "activityKey", action, effect)
      SELECT @id::uuid, x->>'p', x->>'a', (x->>'e')::"PermissionEffect" FROM jsonb_array_elements(@rows::text::jsonb) AS x
      ON CONFLICT ("userId", "activityKey", action) DO UPDATE SET effect = EXCLUDED.effect''',
      {'id': id, 'rows': jsonEncode([for (final MapEntry(key: (page, action), value: allow) in overrides.entries) {'p': page, 'a': action, 'e': allow ? 'ALLOW' : 'DENY'}])},
    );
  }

  /// "All" also stores a row for each one there is now, as the ERP does.
  static Future<void> _saveOrg(Query q, String id, OrgAccess org) async {
    await q('UPDATE users SET "allBusinessUnits" = @units, "allOffices" = @offices, "allWarehouses" = @warehouses, "updatedAt" = now() WHERE id = @id::uuid', {'id': id, 'units': org.allUnits, 'offices': org.allOffices, 'warehouses': org.allWarehouses});
    for (final (table, column, source, all, ids) in [
      ('user_business_unit_access', 'businessUnitId', 'business_units', org.allUnits, org.units),
      ('user_office_access', 'officeId', 'offices', org.allOffices, org.offices),
      ('user_warehouse_access', 'warehouseId', 'warehouses', org.allWarehouses, org.warehouses),
    ]) {
      await q('DELETE FROM $table WHERE "userId" = @id::uuid', {'id': id});
      if (!all && ids.isEmpty) continue;
      await q('INSERT INTO $table ("userId", "$column") SELECT @id::uuid, s.id FROM $source s ${all ? '' : 'WHERE s.id::text = ANY(@ids::text[])'}', {'id': id, if (!all) 'ids': ids.toList()});
    }
  }

  // ── A new user ──

  static String _cleanPhone(String value) {
    final phone = value.replaceAll(RegExp(r'[\s()-]'), '');
    if (phone.isEmpty) throw AccessException('Enter the mobile number used to sign in.');
    if (!_phone.hasMatch(phone)) throw AccessException('Enter a valid mobile number.');
    return phone;
  }

  static void _checkPassword(String password, String confirm) {
    if (password.length < 6) throw AccessException('The password needs at least 6 characters.');
    if (password.length > 128) throw AccessException('The password can have at most 128 characters.');
    if (password != confirm) throw AccessException('The passwords do not match.');
  }

  /// The ERP's salary structure from a gross: Basic 50%, House rent 30%, Medical 10% and the rest Conveyance.
  static ({double gross, double basic, double rent, double medical, double conveyance}) splitGross(double gross) {
    double cents(double v) => (v * 100).round() / 100;
    final basic = cents(gross * 0.5), rent = cents(gross * 0.3), medical = cents(gross * 0.1);
    return (gross: gross, basic: basic, rent: rent, medical: medical, conveyance: cents(gross - basic - rent - medical));
  }

  Future<NewUserOptions> newUserOptions() => _guard(() async {
        final q = _read;
        final actor = await _needs(q, (a) => a.addsPeople, 'add users');
        final allowed = await SalesAccess(db, userId: userId, query: q).officeAccess();
        Future<List<String>> used(String column) async => [for (final r in await q('SELECT DISTINCT btrim($column) AS v FROM employees WHERE btrim($column) <> \'\' ORDER BY 1')) r['v'] as String];
        final (:options, :roles) = await _options(q);
        final staff = await q('SELECT id::text AS id, btrim(name) AS name, "employeeCode", mobile, "userId" IS NOT NULL AS login, "officeId"::text AS office FROM employees WHERE "isActive" ORDER BY name');
        final types = await used('"employeeType"');
        return NewUserOptions(
          offices: [for (final o in options.offices) if (allowed == null || allowed.contains(o.id)) (id: o.id, name: o.name)],
          designations: await used('designation'),
          departments: await used('department'),
          nextCode: (await q(_nextCodeSql)).firstOrNull?['code'] as String?,
          types: {..._types, ...types}.toList(),
          people: [for (final e in staff) '${e['name']} (${e['employeeCode']})'],
          withoutLogin: [for (final e in staff) if (e['login'] != true && (allowed == null || allowed.contains(e['office']))) (id: e['id'] as String, name: '${e['name']} (${e['employeeCode']})', mobile: e['mobile'] as String? ?? '')],
          roles: roles,
          groups: [for (final g in await _groups(q)) if (g.active && actor.mayGive(g)) g],
          options: options,
          actor: actor,
        );
      });

  /// Creates the login, and the employee when the person is new (their Employee ID and Attendance
  /// ID are the next free ones, and they are sent to the attendance machine). Gives the login's id.
  Future<String> createUser(NewUser n) async {
    String cut(String label, String value, int max) {
      final v = value.trim();
      if (v.length > max) throw AccessException('$label can have at most $max characters.');
      return v;
    }

    final isNew = n.employeeId == null;
    final name = cut('Name', n.name, 150);
    final nid = cut('NID', n.nid, 30);
    final email = cut('Email', n.email, 254);
    if (isNew && name.isEmpty) throw AccessException('Enter the name.');
    final phone = _cleanPhone(n.phone);
    if (email.isNotEmpty && !_email.hasMatch(email)) throw AccessException('Enter a valid email address.');
    if (isNew && n.officeId == null) throw AccessException('Choose the office.');
    if (isNew && n.joining == null) throw AccessException('Choose the joining date.');
    final gross = n.gross.trim().isEmpty ? 0.0 : double.tryParse(n.gross.trim().replaceAll(',', ''));
    if (gross == null || !gross.isFinite || gross < 0 || gross > 99999999) throw AccessException('Enter a valid gross salary.');
    if (isNew) {
      cut('Designation', n.designation ?? '', 100);
      cut('Department', n.department ?? '', 100);
      cut('Present address', n.address, 500);
      if (n.gender != null && !genders.contains(n.gender)) throw AccessException('Choose the gender from the list.');
      if (n.religion != null && !religions.contains(n.religion)) throw AccessException('Choose the religion from the list.');
      if (n.bloodGroup != null && !bloodGroups.contains(n.bloodGroup)) throw AccessException('Choose the blood group from the list.');
      final born = n.birth;
      if (born != null && (born.isAfter(DateTime.now()) || born.year < 1900)) throw AccessException('Enter a valid date of birth.');
      if (born != null && n.joining != null && !born.isBefore(n.joining!)) throw AccessException('The date of birth must be before the joining date.');
    }
    _checkPassword(n.password, n.confirm);
    final hashed = await hash(n.password);

    return _transaction((q) async {
      final actor = await _needs(q, (a) => a.addsPeople, 'add users');
      if (n.master && !actor.master) throw AccessException('Only the master account can make a master account.');
      await _checkGroups(q, actor, [?n.groupId]);
      final allowed = await SalesAccess(db, userId: userId, query: q).officeAccess();
      // One at a time, so two people saving together cannot take the same Employee ID.
      await q('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@key))', {'key': 'employee-code'});
      if ((await q('SELECT 1 AS hit FROM users WHERE phone = @phone', {'phone': phone})).isNotEmpty) throw AccessException('This mobile number already has a login. Find it in People & their access.');

      var personName = name;
      String? employeeId = n.employeeId;
      if (employeeId != null) {
        final e = (await q('SELECT btrim(name) AS name, "userId"::text AS login, "isActive", "officeId"::text AS office FROM employees WHERE id = @id::uuid FOR UPDATE', {'id': employeeId})).firstOrNull;
        if (e == null || e['isActive'] != true || (allowed != null && !allowed.contains(e['office']))) throw AccessException('This employee was not found.');
        if (e['login'] != null) throw AccessException('${e['name']} already has a login.');
        personName = e['name'] as String;
      } else {
        if (allowed != null && !allowed.contains(n.officeId)) throw AccessException('You may not add people to this office.');
        // The same person twice would split their attendance and salary.
        final twin = (await q(
          '''SELECT btrim(name) AS name, "employeeCode" FROM employees WHERE "isActive" AND "userId" IS NULL
              AND (right(regexp_replace(coalesce(mobile, ''), '[^0-9]', '', 'g'), 10) = right(regexp_replace(@phone, '[^0-9]', '', 'g'), 10) OR (@nid <> '' AND "nidNumber" = @nid)) LIMIT 1''',
          {'phone': phone, 'nid': nid},
        )).firstOrNull;
        if (twin != null) throw AccessException('${twin['name']} (${twin['employeeCode']}) is already an employee with this mobile or NID. Choose "Employee without a login" and pick them.');
        employeeId = await _createEmployee(q, n, name: name, phone: phone, nid: nid, email: email, gross: gross);
        await _log(q, actor, 'Employee', 'CREATE', '/api/configuration/entity-master-data/employees/$employeeId', method: 'POST', status: 201);
      }

      final user = (await q(
        '''
        INSERT INTO users (id, name, phone, "passwordHash", "roleId", "isMaster", "isActive", "erpAccess", "hideStockInSales", "updatedAt")
        VALUES (gen_random_uuid(), @name, @phone, @hash, @role::uuid, @master, true, @access, @hide, now()) RETURNING id::text AS id''',
        {'name': personName, 'phone': phone, 'hash': hashed, 'role': n.roleId, 'master': n.master, 'access': n.signsIn, 'hide': n.hideStock},
      )).single['id'] as String;
      await q('UPDATE employees SET "userId" = @user::uuid, "isUser" = true, "updatedById" = @by::uuid, "updatedAt" = now() WHERE id = @id::uuid', {'id': employeeId, 'user': user, 'by': userId});
      await _addGroups(q, user, [?n.groupId]);
      // An SR, TSM, DSM/RSM or NSM gets the Permission Group of their designation at once.
      final designation = (await q('SELECT designation FROM employees WHERE id = @id::uuid', {'id': employeeId})).firstOrNull?['designation'] as String?;
      final roleGroup = await syncDesignationGroup(q, user, designation);
      if (!n.org.isEmpty) await _saveOrg(q, user, n.org);
      await _history(q, actor, 'USER_ACCESS_UPDATE', user: user, after: {'erpAccess': n.signsIn, 'status': 'ACTIVE', 'isMaster': n.master, 'groupIds': {?n.groupId, ?roleGroup}.toList(), 'overrides': const []});
      await _log(q, actor, 'Employee', 'UPDATE', '/api/configuration/entity-master-data/employees/$employeeId/credentials', method: 'PATCH');
      return user;
    });
  }

  static String? _blank(String? v) => v == null || v.trim().isEmpty ? null : v.trim();

  Future<String> _createEmployee(Query q, NewUser n, {required String name, required String phone, required String nid, required String email, required double gross}) async {
    final code = (await q(_nextCodeSql)).single['code'] as String;
    await q('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@key))', {'key': 'employee-attendance-id'});
    final pin = (await q('''SELECT (coalesce(max("attendanceId"::bigint), 0) + 1)::text AS pin FROM employees WHERE "attendanceId" ~ '^[0-9]{1,18}\$' ''')).single['pin'] as String;
    final day = n.joining!;
    final id = (await q(
      '''
      INSERT INTO employees (id, "officeId", "employeeCode", "attendanceId", name, designation, department, "employeeType", "joiningDate", mobile, email, "nidNumber", supervisor, "lineManager",
                             gender, religion, "bloodGroup", "dateOfBirth", "presentAddress", "updatedById", "updatedAt")
      VALUES (gen_random_uuid(), @office::uuid, @code, @pin, @name, @designation, @department, @type, @joining::date, @mobile, @email, @nid, @supervisor, @manager,
              @gender, @religion, @blood, @birth::date, @address, @by::uuid, now()) RETURNING id::text AS id''',
      {
        'office': n.officeId,
        'code': code,
        'pin': pin,
        'name': name,
        'designation': _blank(n.designation),
        'department': _blank(n.department),
        'gender': n.gender,
        'religion': n.religion,
        'blood': n.bloodGroup,
        'birth': n.birth == null ? null : DateTime.utc(n.birth!.year, n.birth!.month, n.birth!.day),
        'address': _blank(n.address),
        'type': n.employeeType,
        'joining': DateTime.utc(day.year, day.month, day.day),
        'mobile': phone,
        'email': email.isEmpty ? null : email,
        'nid': nid.isEmpty ? null : nid,
        'supervisor': n.supervisor,
        'manager': n.lineManager,
        'by': userId,
      },
    )).single['id'] as String;
    if (gross > 0) {
      final s = splitGross(gross);
      await q(
        '''
        INSERT INTO employee_salaries (id, "employeeId", "salaryType", "salaryOption", "sgGross", "sgBasic", "sgHouseRent", "sgMedical", "sgConveyance", "disbursementMode", "updatedAt")
        VALUES (gen_random_uuid(), @id::uuid, 'regular', 'structure-gross', @gross::text::numeric, @basic::text::numeric, @rent::text::numeric, @medical::text::numeric, @conveyance::text::numeric, 'cash', now())''',
        {'id': id, 'gross': '${s.gross}', 'basic': '${s.basic}', 'rent': '${s.rent}', 'medical': '${s.medical}', 'conveyance': '${s.conveyance}'},
      );
    }
    // The attendance machines of the office, or every one when it has none.
    final short = name.replaceAll(RegExp(r'[\t\r\n]+'), ' ').trim();
    await q(
      '''
      WITH push AS (SELECT id, "officeId" FROM attendance_devices WHERE "isActive" AND "serialNumber" IS NOT NULL)
      INSERT INTO attendance_device_commands (id, "deviceId", "employeeId", command)
      SELECT gen_random_uuid(), p.id, @id::uuid, @command FROM push p
       WHERE p."officeId" = @office::uuid OR NOT EXISTS (SELECT 1 FROM push x WHERE x."officeId" = @office::uuid)''',
      {'id': id, 'office': n.officeId, 'command': 'DATA UPDATE USERINFO PIN=$pin\tName=${short.length > 24 ? short.substring(0, 24) : short}\tPri=0\tPasswd=\tCard=\tGrp=1\tTZ=0000000000000000\tVerify=0'},
    );
    return id;
  }

  // ── Permission groups ──

  Future<({AccessActor actor, List<AccessGroup> groups})> groups() => _guard(() async {
        final actor = await _needs(_read, (a) => a.seesGroups, 'see permission groups');
        return (actor: actor, groups: await _groups(_read));
      });

  /// Creates the group, or ([id]) saves it; its people's access changes at once. Gives its id.
  Future<String> saveGroup({String? id, required String name, required String code, required String description, required bool active, required Grants grants}) {
    name = name.trim();
    code = code.trim().toUpperCase();
    description = description.trim();
    return _transaction((q) async {
      if (name.isEmpty) throw AccessException('Enter the group name.');
      if (name.length > 150) throw AccessException('The name can have at most 150 characters.');
      if (code.length < 2 || code.length > 60) throw AccessException('Enter a code of 2 to 60 characters.');
      if (!_code.hasMatch(code)) throw AccessException('The code can have letters, numbers, - and _ only.');
      if (description.length > 500) throw AccessException('The description can have at most 500 characters.');
      final actor = await _needs(q, (a) => a.may(groupPage, id == null ? 'create' : 'edit'), id == null ? 'create permission groups' : 'edit permission groups');
      final before = id == null ? null : await _group(q, id);
      if (before != null && before.fullAccess && !actor.master) throw AccessException('Only the master account can change a full-access group.');
      if (!actor.holds(grants)) throw AccessException('You can only give permissions you have yourself.');
      final taken = (await q('SELECT code FROM permission_groups WHERE (lower(name) = lower(@name) OR code = @code) AND id::text <> @id LIMIT 1', {'name': name, 'code': code, 'id': id ?? ''})).firstOrNull;
      if (taken != null) throw AccessException(taken['code'] == code ? 'Another group already uses this code.' : 'Another group already has this name.');
      final fields = {'name': name, 'code': code, 'description': description.isEmpty ? null : description, 'status': active ? 'ACTIVE' : 'INACTIVE', 'by': userId, 'byName': actor.name};
      final String groupId;
      if (id == null) {
        groupId = (await q(
          '''
          INSERT INTO permission_groups (id, name, code, description, status, "createdByName", "updatedById", "updatedByName", "updatedAt")
          VALUES (gen_random_uuid(), @name, @code, @description, @status::text::"PermissionGroupStatus", @byName, @by, @byName, now()) RETURNING id::text AS id''',
          fields,
        )).single['id'] as String;
      } else {
        groupId = id;
        await q('UPDATE permission_groups SET name = @name, code = @code, description = @description, status = @status::text::"PermissionGroupStatus", "updatedById" = @by, "updatedByName" = @byName, "updatedAt" = now() WHERE id = @id::uuid', {...fields, 'id': id});
        // Pages this app does not know (newer in the ERP) keep what the group had.
        await q('DELETE FROM permission_group_entries WHERE "groupId" = @id::uuid AND "activityKey" = ANY(@known::text[])', {'id': id, 'known': accessPageModule.keys.toList()});
      }
      await _addEntries(q, groupId, grants);
      Map<String, Object?> said(String name, String code, String? description, bool active, Grants g) => {'name': name, 'code': code, 'description': description, 'status': active ? 'ACTIVE' : 'INACTIVE', 'grants': _json(g)};
      await _history(q, actor, id == null ? 'GROUP_CREATE' : 'GROUP_UPDATE', group: groupId, before: before == null ? null : said(before.name, before.code, before.description, before.active, before.grants), after: said(name, code, description, active, grants));
      await _log(q, actor, 'Permission Group', id == null ? 'CREATE' : 'UPDATE', '/api/configuration/security/permission-groups${id == null ? '' : '/$id'}', method: id == null ? 'POST' : 'PUT', status: id == null ? 201 : 200);
      return groupId;
    });
  }

  static Map<String, List<String>> _json(Grants g) => {for (final e in g.entries) if (e.value.isNotEmpty) e.key: e.value.toList()};

  static Future<AccessGroup> _group(Query q, String id) async {
    await q('SELECT 1 AS locked FROM permission_groups WHERE id = @id::uuid FOR UPDATE', {'id': id});
    final g = (await _groups(q, ids: [id])).firstOrNull;
    if (g == null) throw AccessException('This group was deleted in the ERP.');
    return g;
  }

  static Future<void> _addEntries(Query q, String id, Grants grants) async {
    final rows = [
      for (final e in grants.entries)
        if (e.value.isNotEmpty && accessPageModule[e.key] != null) {'k': e.key, 'm': accessPageModule[e.key]!.module.label, 'n': accessPageModule[e.key]!.page.label, for (final a in accessActions.keys) a: e.value.contains(a)},
    ];
    if (rows.isEmpty) return;
    await q(
      '''
      INSERT INTO permission_group_entries ("groupId", "activityKey", "moduleName", "activityName", "canView", "canCreate", "canEdit", "canDelete", "canApprove", "canManage")
      SELECT @id::uuid, x->>'k', x->>'m', x->>'n', (x->>'view')::boolean, (x->>'create')::boolean, (x->>'edit')::boolean, (x->>'delete')::boolean, (x->>'approve')::boolean, (x->>'manage')::boolean
        FROM jsonb_array_elements(@rows::text::jsonb) AS x''',
      {'id': id, 'rows': jsonEncode(rows)},
    );
  }

  /// Copies the group's permissions into a new, inactive group without people.
  Future<String> copyGroup(String id) => _transaction((q) async {
        final actor = await _needs(q, (a) => a.may(groupPage, 'create'), 'create permission groups');
        final from = await _group(q, id);
        if (!actor.mayGive(from)) throw AccessException(from.fullAccess ? 'Only the master account can copy a full-access group.' : 'You can only copy groups whose permissions you have yourself.');
        final used = {for (final r in await q('SELECT lower(name) AS v FROM permission_groups UNION ALL SELECT code FROM permission_groups')) r['v'] as String};
        String clip(String s, int max, String tail) => '${s.length + tail.length > max ? s.substring(0, max - tail.length) : s}$tail';
        var n = 1;
        String name() => clip(from.name, 150, n == 1 ? ' (Copy)' : ' (Copy $n)');
        String code() => clip(from.code, 60, n == 1 ? '_COPY' : '_COPY$n');
        while (used.contains(name().toLowerCase()) || used.contains(code())) {
          n++;
        }
        final copy = (await q(
          '''
          INSERT INTO permission_groups (id, name, code, description, status, "fullAccess", "createdByName", "updatedById", "updatedByName", "updatedAt")
          SELECT gen_random_uuid(), @name, @code, description, 'INACTIVE', "fullAccess", @byName, @by, @byName, now() FROM permission_groups WHERE id = @id::uuid RETURNING id::text AS id''',
          {'id': id, 'name': name(), 'code': code(), 'by': userId, 'byName': actor.name},
        )).single['id'] as String;
        await _addEntries(q, copy, from.grants);
        await _history(q, actor, 'GROUP_DUPLICATE', group: copy, before: {'sourceGroupId': id, 'sourceCode': from.code}, after: {'name': name(), 'code': code()});
        await _log(q, actor, 'Permission Group', 'CREATE', '/api/configuration/security/permission-groups/$id/duplicate', method: 'POST', status: 201);
        return copy;
      });

  /// Only a group nobody is in can be deleted.
  Future<void> deleteGroup(String id) => _transaction((q) async {
        final actor = await _needs(q, (a) => a.may(groupPage, 'delete'), 'delete permission groups');
        final g = await _group(q, id);
        if (g.fullAccess && !actor.master) throw AccessException('Only the master account can delete a full-access group.');
        if (g.users > 0) throw AccessException('${g.users} ${g.users == 1 ? 'person is' : 'people are'} in ${g.name}. Take them out first, or make the group inactive.');
        await q('DELETE FROM permission_groups WHERE id = @id::uuid', {'id': id});
        await _history(q, actor, 'GROUP_DELETE', group: id, before: {'name': g.name, 'code': g.code, 'grants': _json(g.grants)});
        await _log(q, actor, 'Permission Group', 'DELETE', '/api/configuration/security/permission-groups/$id', method: 'DELETE', status: 204);
      });

  /// Who is in the group, and everyone who can be.
  Future<({Set<String> members, List<AccessPerson> people})> groupPeople(String id) => _guard(() async {
        final all = await people();
        final rows = await _read('SELECT "userId"::text AS id FROM user_permission_groups WHERE "groupId" = @id::uuid', {'id': id});
        return (members: {for (final r in rows) r['id'] as String}, people: all);
      });

  /// Puts [add] in the group and takes [remove] out.
  Future<void> setGroupPeople(String id, {required Set<String> add, required Set<String> remove}) => _transaction((q) async {
        final actor = await _needs(q, (a) => a.manages, "change people's access");
        final g = await _group(q, id);
        if (!actor.mayGive(g)) throw AccessException(g.fullAccess ? 'Only the master account can give a full-access group.' : 'You can only give groups whose permissions you have yourself.');
        await _checkPeople(q, actor, {...add, ...remove});
        final before = [for (final r in await q('SELECT "userId"::text AS id FROM user_permission_groups WHERE "groupId" = @id::uuid', {'id': id})) r['id'] as String];
        await q('DELETE FROM user_permission_groups WHERE "groupId" = @id::uuid AND "userId"::text = ANY(@out::text[])', {'id': id, 'out': remove.toList()});
        await q('INSERT INTO user_permission_groups ("userId", "groupId") SELECT u::uuid, @id::uuid FROM unnest(@into::text[]) AS u ON CONFLICT DO NOTHING', {'id': id, 'into': add.toList()});
        await _history(q, actor, 'GROUP_USERS_UPDATE', group: id, before: {'userIds': before}, after: {'userIds': ({...before, ...add}..removeAll(remove)).toList()});
        await _log(q, actor, 'Permission Group', 'UPDATE', '/api/configuration/security/permission-groups/$id/users');
      });

  static Future<void> _checkPeople(Query q, AccessActor actor, Set<String> ids) async {
    final rows = await q('SELECT id::text AS id, "isMaster" FROM users WHERE id::text = ANY(@ids::text[]) FOR UPDATE', {'ids': ids.toList()});
    if (rows.length != ids.length) throw AccessException('A login was deleted in the ERP. Open the page again.');
    for (final r in rows) {
      final block = actor.blockOn(r['id'] as String, master: r['isMaster'] == true);
      if (block != null) throw AccessException(block);
    }
  }

  // ── Roles ──

  Future<({AccessActor actor, List<AccessRole> roles})> roles() => _guard(() async {
        final actor = await _needs(_read, (a) => a.opens, 'see roles');
        final rows = await _read('SELECT r.id::text AS id, r.name, (SELECT count(*) FROM users u WHERE u."roleId" = r.id)::int AS users FROM roles r ORDER BY r.name');
        return (actor: actor, roles: [for (final r in rows) (id: r['id'] as String, name: r['name'] as String, users: r['users'] as int)]);
      });

  Future<void> addRole(String name) {
    name = name.trim();
    return _transaction((q) async {
      if (name.isEmpty) throw AccessException('Enter the role name.');
      if (name.length > 100) throw AccessException('The name can have at most 100 characters.');
      final actor = await _needs(q, (a) => a.addsRoles, 'add roles');
      if ((await q('SELECT 1 AS hit FROM roles WHERE lower(name) = lower(@name)', {'name': name})).isNotEmpty) throw AccessException('A role named "$name" already exists.');
      await q('INSERT INTO roles (id, name, "updatedAt") VALUES (gen_random_uuid(), @name, now())', {'name': name});
      await _log(q, actor, 'Roles', 'CREATE', '/api/configuration/roles', method: 'POST', status: 201);
    });
  }

  /// The role's people and, for each report page, how many of them can open it. Master accounts
  /// open everything and are left out of the count.
  Future<({Set<String> members, List<AccessPerson> people, List<RoleReport> reports, int counted})> role(String id) => _guard(() async {
        final all = await people();
        final members = {for (final r in await _read('SELECT id::text AS id FROM users WHERE "roleId" = @id::uuid', {'id': id})) r['id'] as String};
        final access = await _roleAccess(_read, id);
        return (
          members: members,
          people: all,
          counted: access.length,
          reports: [for (final r in reportPages) (page: r.page, module: r.module, open: access.where((a) => _has(withOverrides(a.base, a.own), r.page.key, 'view')).length)],
        );
      });

  static Future<List<({String id, Grants base, Map<(String, String), bool> own})>> _roleAccess(Query q, String role) async {
    final groups = {for (final g in await _groups(q)) g.id: g};
    final users = [for (final r in await q('SELECT id::text AS id FROM users WHERE "roleId" = @id::uuid AND NOT "isMaster" ORDER BY id', {'id': role})) r['id'] as String];
    final inGroups = await q('SELECT "userId"::text AS id, "groupId"::text AS g FROM user_permission_groups WHERE "userId"::text = ANY(@ids::text[])', {'ids': users});
    final own = await q('SELECT "userId"::text AS id, "activityKey", action, effect::text AS effect FROM user_permission_overrides WHERE "userId"::text = ANY(@ids::text[])', {'ids': users});
    return [
      for (final u in users)
        (
          id: u,
          base: baseGrants([for (final g in inGroups) if (g['id'] == u) ?groups[g['g']]]),
          own: {for (final o in own) if (o['id'] == u && _applies(o['activityKey'] as String, o['action'] as String)) (o['activityKey'] as String, o['action'] as String): o['effect'] == 'ALLOW'},
        ),
    ];
  }

  Future<void> setRolePeople(String id, {required Set<String> add, required Set<String> remove}) => _transaction((q) async {
        final actor = await _needs(q, (a) => a.manages, "change people's roles");
        await _checkPeople(q, actor, {...add, ...remove});
        await q('UPDATE users SET "roleId" = NULL, "updatedAt" = now() WHERE "roleId" = @id::uuid AND id::text = ANY(@out::text[])', {'id': id, 'out': remove.toList()});
        await q('UPDATE users SET "roleId" = @id::uuid, "updatedAt" = now() WHERE id::text = ANY(@into::text[])', {'id': id, 'into': add.toList()});
        await _log(q, actor, 'Roles', 'UPDATE', '/api/configuration/roles/$id/users');
      });

  /// Opens or closes report pages ([changes]: page → may open) for everyone in the role now.
  /// A person's own change is stored only where their groups say otherwise. Gives how many changed.
  Future<int> setRoleReports(String id, Map<String, bool> changes) => _transaction((q) async {
        final actor = await _needs(q, (a) => a.manages, "change people's access");
        if (!actor.holds({for (final e in changes.entries) if (e.value) e.key: {'view'}})) throw AccessException('You can only allow permissions you have yourself.');
        // One statement for all of them: a role can have dozens of people.
        final clear = <Map<String, Object?>>[], set = <Map<String, Object?>>[], said = <Map<String, Object?>>[];
        for (final p in await _roleAccess(q, id)) {
          if (p.id == actor.id) continue;
          final now = withOverrides(p.base, p.own);
          final touched = {for (final e in changes.entries) if (_has(now, e.key, 'view') != e.value) e.key: e.value};
          if (touched.isEmpty) continue;
          for (final e in touched.entries) {
            clear.add({'u': p.id, 'p': e.key});
            if (_has(p.base, e.key, 'view') != e.value) set.add({'u': p.id, 'p': e.key, 'e': e.value ? 'ALLOW' : 'DENY'});
          }
          said.add({'u': p.id, 'b': {'view': {for (final e in touched.entries) e.key: !e.value}}, 'a': {'view': touched, 'roleId': id}});
        }
        if (said.isEmpty) return 0;
        await q('''
          DELETE FROM user_permission_overrides o USING jsonb_array_elements(@rows::text::jsonb) AS x
           WHERE o."userId" = (x->>'u')::uuid AND o."activityKey" = x->>'p' AND o.action = 'view\'''', {'rows': jsonEncode(clear)});
        await q('''
          INSERT INTO user_permission_overrides ("userId", "activityKey", action, effect)
          SELECT (x->>'u')::uuid, x->>'p', 'view', (x->>'e')::"PermissionEffect" FROM jsonb_array_elements(@rows::text::jsonb) AS x''', {'rows': jsonEncode(set)});
        await q(
          '''
          INSERT INTO permission_audit_logs (id, "actorUserId", "actorName", "targetUserId", operation, "previousValue", "newValue", "userAgent")
          SELECT gen_random_uuid(), @by, @name, (x->>'u')::uuid, 'USER_ACCESS_UPDATE', x->'b', x->'a', @agent FROM jsonb_array_elements(@rows::text::jsonb) AS x''',
          {'by': actor.id, 'name': actor.name, 'agent': _agent, 'rows': jsonEncode(said)},
        );
        await _log(q, actor, 'Roles', 'UPDATE', '/api/configuration/roles/$id/reports');
        return said.length;
      });

  // ── Modules of a branch ──

  Future<List<BranchModules>> branches() => _guard(() async {
        await _needs(_read, (a) => a.setsModules, 'change the modules of a branch');
        return [
          for (final r in await _read('SELECT id::text AS id, name, "disabledModules" FROM business_units ORDER BY name')) (id: r['id'] as String, name: r['name'] as String, off: {for (final m in (r['disabledModules'] as List?) ?? const []) m as String}),
        ];
      });

  Future<void> setModule(String unit, String module, {required bool on}) => _transaction((q) async {
        if (!branchModules.containsKey(module)) throw AccessException('Unknown module.');
        final actor = await _needs(q, (a) => a.setsModules, 'change the modules of a branch');
        final done = await q(
          '''UPDATE business_units SET "disabledModules" = ${on ? '' : 'array_append('}array_remove("disabledModules", @module::text)${on ? '' : ', @module::text)'}, "updatedAt" = now() WHERE id = @id::uuid RETURNING id''',
          {'id': unit, 'module': module},
        );
        if (done.isEmpty) throw AccessException('This branch was deleted in the ERP.');
        await _log(q, actor, 'Business Units', 'UPDATE', '/api/configuration/business-units/$unit');
      });

  // ── The ERP's records of a change ──

  Future<void> _history(Query q, AccessActor by, String operation, {String? user, String? group, Object? before, Object? after}) => q(
        '''
        INSERT INTO permission_audit_logs (id, "actorUserId", "actorName", "targetUserId", "targetGroupId", operation, "previousValue", "newValue", "userAgent")
        VALUES (gen_random_uuid(), @by, @name, @user::uuid, @group::uuid, @operation, @before::text::jsonb, @after::text::jsonb, @agent)''',
        {'by': by.id, 'name': by.name, 'user': user, 'group': group, 'operation': operation, 'before': jsonEncode(before), 'after': jsonEncode(after), 'agent': _agent},
      );

  Future<void> _log(Query q, AccessActor by, String feature, String action, String path, {String method = 'PUT', int status = 200}) => q(
        '''
        INSERT INTO audit_logs (id, feature, "actionType", "userId", "userName", method, path, "entityId", status, "userAgent")
        VALUES (gen_random_uuid(), @feature, @action, @user, @name, @method, @path, @entity, @status, @agent)''',
        {
          'feature': feature,
          'action': action,
          'user': by.id,
          'name': by.name,
          'method': method,
          'path': path,
          'entity': RegExp(r'[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}').firstMatch(path)?.group(0),
          'status': status,
          'agent': _agent,
        },
      );

  static const _agent = 'Bridge One Mobile ${AppConfig.version}';
}
