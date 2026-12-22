import '../core/database.dart';

/// Who may do what in Sales, ported from the ERP's actor and scope code (lib/auth/actor.ts,
/// lib/auth/business-unit-scope.ts, features/sales/lib/scope.ts): the active business unit,
/// the offices a login may see (userOfficeAccess), its sales area (salesAreaScope) and its
/// page permissions. Shared by every Sales screen so they all apply the same rules.
class SalesAccess {
  SalesAccess(this.db, {required this.userId, Query? query}) : _query = query ?? db.query;
  final Database db;
  final String userId;
  final Query _query;

  /// Who is asking and what they may see, for the Sales page [page] (as the ERP keys it,
  /// e.g. "/sales/quotations"), checked for View. [title] names the page in messages;
  /// [module] is the ERP module that must be in use in the business unit.
  Future<SalesScope> scope({required String page, required String title, String module = 'sales', String moduleName = 'Sales'}) => guard(() async {
    final user = await one('SELECT "isMaster", "allBusinessUnits", "allOffices", "allWarehouses", "hideStockInSales" FROM users WHERE id = @id', {'id': userId});
    if (user == null) throw SalesException('Your login was not found. Sign in again.');
    final isMaster = user['isMaster'] == true;

    final unit = active(await _units(user));
    if (unit == null) throw SalesException('Your login has no business unit. Ask your administrator to give you one.');
    final disabled = ((await one('SELECT "disabledModules" FROM business_units WHERE id = @id::uuid', {'id': unit.id}))?['disabledModules'] as List?) ?? const [];
    if (disabled.contains(module)) throw SalesException('$moduleName is not used in ${unit.name}.');
    final grants = isMaster ? null : await _grants(page);
    if (grants != null && !grants.contains('view')) throw SalesException('You do not have access to $title. Ask your administrator for it.');

    final officeAccess = isMaster ? null : await _officeAccess(user);
    final offices = [
      for (final o in await q(
        'SELECT id::text AS id, name FROM offices WHERE "businessUnitId" = @unit::uuid ${officeAccess == null ? '' : 'AND id::text = ANY(@allowed::text[])'} ORDER BY name',
        {'unit': unit.id, 'allowed': ?officeAccess},
      ))
        (id: o['id'] as String, name: o['name'] as String),
    ];
    return SalesScope(
      unit: unit,
      offices: offices,
      officeAccess: officeAccess,
      area: isMaster ? null : await _area(),
      actions: grants,
      hideStock: user['hideStockInSales'] == true,
    );
  });

  /// The branch a login picked in Settings (set in main.dart); null = none picked.
  static String? Function(String userId)? chosenUnit;

  /// The ERP's resolveBusinessUnitScope: the branch picked in Settings while this login may use
  /// it, else Mariners Group, else its first unit (in the switcher's order).
  ({String id, String name})? active(List<({String id, String name})> units) {
    final chosen = chosenUnit?.call(userId);
    return units.where((u) => u.id == chosen).firstOrNull ?? units.firstOrNull;
  }

  /// The business units this login may switch to, in the ERP switcher's order.
  Future<List<({String id, String name})>> units() async {
    final user = await one('SELECT "isMaster", "allBusinessUnits", "allOffices", "allWarehouses" FROM users WHERE id = @id', {'id': userId});
    return user == null ? const [] : _units(user);
  }

  /// Whether the login has [action] on the ERP page [page]; the master account always does.
  Future<bool> may(String page, String action) async {
    final user = await one('SELECT "isMaster" FROM users WHERE id = @id', {'id': userId});
    return user != null && (user['isMaster'] == true || (await _grants(page)).contains(action));
  }

  Future<List<({String id, String name})>> _units(Map<String, dynamic> user) async {
    List<String>? restrictTo;
    if (user['isMaster'] != true) {
      final a = (await one(
        '''
        SELECT (SELECT array_agg("businessUnitId"::text) FROM user_business_unit_access WHERE "userId" = @id) AS units,
               (SELECT count(*) FROM user_office_access WHERE "userId" = @id)::int AS offices,
               (SELECT count(*) FROM user_warehouse_access WHERE "userId" = @id)::int AS warehouses''',
        {'id': userId},
      ))!;
      final units = [for (final u in (a['units'] as List?) ?? const []) u as String];
      final configured = user['allBusinessUnits'] == true || user['allOffices'] == true || user['allWarehouses'] == true || units.isNotEmpty || (a['offices'] as int) > 0 || (a['warehouses'] as int) > 0;
      if (configured && user['allBusinessUnits'] != true) restrictTo = units;
    }
    final rows = await q(
      'SELECT id::text AS id, name FROM business_units ${restrictTo == null ? '' : 'WHERE id::text = ANY(@ids::text[])'} ORDER BY name',
      {'ids': ?restrictTo},
    );
    const preferred = ['mariners group', 'mohs group', 'marinozz group'];
    int rank(String name) {
      final i = preferred.indexOf(name.trim().toLowerCase());
      return i == -1 ? preferred.length : i;
    }

    final units = [for (final r in rows) (id: r['id'] as String, name: r['name'] as String)]
      ..sort((a, b) {
        final byRank = rank(a.name) - rank(b.name);
        return byRank != 0 ? byRank : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return units;
  }

  /// The offices this login may see; null = every office.
  Future<List<String>?> officeAccess() async {
    final user = await one('SELECT "isMaster", "allBusinessUnits", "allOffices", "allWarehouses" FROM users WHERE id = @id', {'id': userId});
    return user == null || user['isMaster'] == true ? null : _officeAccess(user);
  }

  /// Offices this login may see (the ERP's userOfficeAccess); null = not limited.
  Future<List<String>?> _officeAccess(Map<String, dynamic> user) async {
    if (user['allOffices'] == true) return null;
    final units = [for (final r in await q('SELECT "businessUnitId"::text AS id FROM user_business_unit_access WHERE "userId" = @id', {'id': userId})) r['id'] as String];
    final offices = await q(
      'SELECT a."officeId"::text AS id, o."businessUnitId"::text AS unit FROM user_office_access a JOIN offices o ON o.id = a."officeId" WHERE a."userId" = @id',
      {'id': userId},
    );
    final warehouses = (await one('SELECT count(*)::int AS n FROM user_warehouse_access WHERE "userId" = @id', {'id': userId}))!['n'] as int;
    final configured = user['allBusinessUnits'] == true || user['allWarehouses'] == true || units.isNotEmpty || offices.isNotEmpty || warehouses > 0;
    if (!configured) return null;

    final picked = {for (final o in offices) o['id'] as String};
    final unitsWithPicks = {for (final o in offices) o['unit'] as String};
    final unitWide = user['allBusinessUnits'] == true ? [for (final r in await q('SELECT id::text AS id FROM business_units')) r['id'] as String] : units;
    final open = unitWide.where((u) => !unitsWithPicks.contains(u)).toList();
    if (open.isNotEmpty) {
      for (final r in await q('SELECT id::text AS id FROM offices WHERE "businessUnitId"::text = ANY(@units::text[])', {'units': open})) {
        picked.add(r['id'] as String);
      }
    }
    return picked.toList();
  }

  /// The customers of this login's sales area (the ERP's salesAreaScope), from the places
  /// its employee holds in Sales Setup's Employee List; null = not limited.
  Future<SalesArea?> _area() async {
    final assigned = await q(
      '''
      SELECT n.id::text AS id, n."businessUnitId"::text AS unit, n."parentId"::text AS parent
        FROM sales_territory_employees te
        JOIN employees e ON e.id = te."employeeId"
        JOIN sales_territory_nodes n ON n.id = te."nodeId"
       WHERE e."userId" = @id AND e."isActive" AND n."isActive"''',
      {'id': userId},
    );
    if (assigned.isEmpty) return null;
    // A top-layer place (National) is the whole business unit.
    final wholeUnits = {for (final a in assigned) if (a['parent'] == null) a['unit'] as String};
    final roots = [for (final a in assigned) if (!wholeUnits.contains(a['unit'])) a];
    final rootUnits = {for (final r in roots) r['unit'] as String};
    final below = <String>{};
    final areas = <String>{};
    if (roots.isNotEmpty) {
      final nodes = await q(
        'SELECT id::text AS id, "parentId"::text AS parent, "salesAreaId"::text AS area FROM sales_territory_nodes WHERE "businessUnitId"::text = ANY(@units::text[])',
        {'units': rootUnits.toList()},
      );
      final children = <String, List<String>>{};
      for (final n in nodes) {
        final parent = n['parent'] as String?;
        if (parent != null) (children[parent] ??= []).add(n['id'] as String);
      }
      final stack = [for (final r in roots) r['id'] as String];
      while (stack.isNotEmpty) {
        final id = stack.removeLast();
        if (!below.add(id)) continue;
        stack.addAll(children[id] ?? const []);
      }
      for (final n in nodes) {
        if (below.contains(n['id']) && n['area'] != null) areas.add(n['area'] as String);
      }
    }
    return SalesArea(wholeUnits: wholeUnits.toList(), points: below.toList(), areas: areas.toList(), openUnits: rootUnits.toList());
  }

  /// The actions (view, create, edit, delete, approve, …) the login has on [page]: Permission
  /// Groups first, then its overrides, where a Deny wins. A full-access group gives every action.
  Future<Set<String>> _grants(String page) async => (await actionsOn([page]))[page]!;

  /// The same for several [pages] at once, in two queries.
  Future<Map<String, Set<String>>> actionsOn(Iterable<String> pages) async {
    final groups = await q(
      '''
      SELECT g."fullAccess", e."activityKey", e."canCreate", e."canEdit", e."canView", e."canDelete", e."canApprove", e."canExport", e."canImport", e."canAssign", e."canManage"
        FROM user_permission_groups ug JOIN permission_groups g ON g.id = ug."groupId" LEFT JOIN permission_group_entries e ON e."groupId" = g.id
       WHERE ug."userId" = @id AND g.status::text = 'ACTIVE' ''',
      {'id': userId},
    );
    final overrides = await q('SELECT "activityKey", action, effect::text AS effect FROM user_permission_overrides WHERE "userId" = @id', {'id': userId});
    return {for (final p in pages) p: _actionsOf(_page(p), groups, overrides)};
  }

  static Set<String> _actionsOf(String? key, List<Map<String, dynamic>> groups, List<Map<String, dynamic>> overrides) {
    const all = {'create', 'edit', 'view', 'delete', 'approve', 'export', 'import', 'assign', 'manage'};
    // The ERP gives its My Workspace pages to every login; a Deny takes one away.
    final allowed = <String>{if (key?.startsWith('employee.') ?? false) ...const ['view', 'create', 'edit', 'delete']};
    for (final g in groups) {
      if (g['fullAccess'] == true) {
        allowed.addAll(all);
        continue;
      }
      if (_page(g['activityKey'] as String?) != key) continue;
      for (final a in all) {
        if (g['can${a[0].toUpperCase()}${a.substring(1)}'] == true) allowed.add(a);
      }
    }
    final denied = <String>{};
    for (final o in overrides) {
      if (_page(o['activityKey'] as String?) != key) continue;
      final action = o['action'] as String;
      if (o['effect'] == 'DENY') denied.add(action);
      if (o['effect'] == 'ALLOW') allowed.add(action);
    }
    return allowed.difference(denied);
  }

  /// "/sales/dashboard" → "sales.dashboard", as the ERP keys its pages.
  static String? _page(String? path) => path?.replaceFirst(RegExp(r'^/+'), '').replaceAll('/', '.');

  /// [Database.query] with only the parameters [sql] names (the driver refuses the rest).
  Future<List<Map<String, dynamic>>> q(String sql, [Map<String, Object?> params = const {}]) =>
      _query(sql, {for (final e in params.entries) if (RegExp('@${e.key}\\b').hasMatch(sql)) e.key: e.value});

  Future<Map<String, dynamic>?> one(String sql, [Map<String, Object?> params = const {}]) async {
    final rows = await q(sql, params);
    return rows.isEmpty ? null : rows.first;
  }

  /// Database errors as [SalesException]s, so screens show one kind of message.
  static Future<T> guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DbException catch (e) {
      throw SalesException(e.message);
    }
  }
}

class SalesException implements Exception {
  SalesException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The customers a sales area covers: whole units, places at or below the login's places
/// (as Base Points), their territories, and not-yet-placed customers of those units.
class SalesArea {
  const SalesArea({required this.wholeUnits, required this.points, required this.areas, required this.openUnits});
  final List<String> wholeUnits, points, areas, openUnits;
}

/// What this login sees: its business unit, the offices it may pick, and its limits.
class SalesScope {
  const SalesScope({required this.unit, required this.offices, required this.officeAccess, required this.area, this.actions, this.hideStock = false});
  final ({String id, String name}) unit;
  final List<({String id, String name})> offices;

  /// Offices this login may see; null = every office.
  final List<String>? officeAccess;

  /// Its sales area; null = every customer.
  final SalesArea? area;

  /// What it may do on the page; null = everything (master).
  final Set<String>? actions;

  /// ERP Login "Hide Stock In Sales".
  final bool hideStock;

  bool may(String action) => actions == null || actions!.contains(action);

  bool canSeeOffice(String officeId) => officeAccess == null || officeAccess!.contains(officeId);

  Map<String, Object?> get areaParams => area == null
      ? const {}
      : {'areaUnits': area!.wholeUnits, 'areaPoints': area!.points, 'areaTerritories': area!.areas, 'areaOpenUnits': area!.openUnits};

  /// SQL condition "customer [c] is in this login's sales area".
  String areaSql(String c) {
    final a = area;
    if (a == null) return 'TRUE';
    return '''($c."businessUnitId"::text = ANY(@areaUnits::text[]) OR $c."basePointId"::text = ANY(@areaPoints::text[]) OR $c."territoryId"::text = ANY(@areaTerritories::text[])
               OR ($c."businessUnitId"::text = ANY(@areaOpenUnits::text[]) AND $c."basePointId" IS NULL AND $c."territoryId" IS NULL))''';
  }
}
