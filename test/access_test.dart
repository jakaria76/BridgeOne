import 'package:bridge_one/access/access_api.dart';
import 'package:bridge_one/access/access_screen.dart';
import 'package:bridge_one/access/access_widgets.dart';
import 'package:bridge_one/access/access_pages.dart' show accessModules;
import 'package:bridge_one/access/app_pages.dart';
import 'package:bridge_one/approvals/approval_sources.dart';
import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/theme.dart';
import 'package:bridge_one/sales/quotation_form_screen.dart' show SalesPrimaryButton;
import 'package:bridge_one/screens/erp_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

const sr = AccessGroup(id: 'g1', name: 'SR', code: 'SR', users: 1, grants: {'/rtm/retail-order': {'view', 'create'}, '/sales/orders': {'view'}});
const heads = AccessGroup(id: 'g2', name: 'NSM', code: 'NSM', grants: {'/sales/reports': {'view'}});
const boss = AccessPerson(id: 'me', name: 'Md. Usuf Ali', phone: '01700000000', master: true);
const rahim = AccessPerson(id: 'p1', name: 'SR-Gaibandha-Md. Rahim', phone: '01711111111', role: 'SR', groups: ['SR']);
const karim = AccessPerson(id: 'p2', name: 'Karim', phone: '01722222222', designation: 'Officer', status: 'SUSPENDED');
const places = OrgOptions(
  units: [(id: 'u1', name: 'Mariners Group'), (id: 'u2', name: 'MOHS Group')],
  offices: [(id: 'o1', name: 'Head Office', unit: 'u1'), (id: 'o2', name: 'Nalka Factory', unit: 'u1'), (id: 'o3', name: 'MOHS-HO', unit: 'u2')],
  warehouses: [(id: 'w1', name: 'Main Store', office: 'o2'), (id: 'w2', name: 'Raw Store', office: 'o2')],
);

/// Team Access without a database: what is saved is kept in [calls].
class FakeAccess extends AccessApi {
  FakeAccess({this.actor = const AccessActor(id: 'me', name: 'Md. Usuf Ali', master: true, grants: {})}) : super(FakeDb(), userId: 'me');
  final AccessActor actor;
  final calls = <String>[];
  ({bool signsIn, String status, bool? master, Set<String> groupIds, Map<(String, String), bool> overrides})? access;
  OrgAccess? org;
  Map<String, bool>? reports;
  Grants? grants;
  NewUser? created;
  String? refusal;

  Future<T> _do<T>(String call, T value) async {
    calls.add(call);
    if (refusal != null) throw AccessException(refusal!);
    return value;
  }

  @override
  Future<AccessActor> me() async => actor;
  @override
  Future<List<AccessPerson>> people() async => const [boss, karim, rahim];
  @override
  Future<PersonAccess> person(String id) async {
    final p = (await people()).firstWhere((p) => p.id == id, orElse: () => rahim);
    return PersonAccess(person: p, active: true, roleId: null, hideStock: false, groupIds: p.groups.isEmpty ? {} : {'g1'}, overrides: const {}, org: const OrgAccess(), groups: const [sr, heads], roles: const [(id: 'r1', name: 'SR')], options: places, actor: actor, block: actor.blockOn(p.id, master: p.master));
  }

  @override
  Future<void> savePerson(String id, {({bool signsIn, String status, bool? master, Set<String> groupIds, Map<(String, String), bool> overrides})? access, OrgAccess? org, ({String phone, String? roleId, bool hideStock, String password, String confirm})? login}) {
    this.access = access;
    this.org = org;
    return _do('person $id ${login == null ? '' : 'login'}'.trim(), null);
  }

  @override
  Future<NewUserOptions> newUserOptions() async => NewUserOptions(offices: const [(id: 'o1', name: 'Head Office')], designations: const ['Officer'], departments: const ['Sales'], nextCode: '10234', types: const ['Full Time'], people: const ['Karim (10001)'], withoutLogin: const [(id: 'e9', name: 'Salma (10099)', mobile: '01733333333')], roles: const [(id: 'r1', name: 'SR')], groups: const [sr], options: places, actor: actor);
  @override
  Future<String> createUser(NewUser n) {
    created = n;
    return _do('create', 'p1');
  }

  @override
  Future<({AccessActor actor, List<AccessGroup> groups})> groups() async => (actor: actor, groups: const [sr, heads]);
  @override
  Future<String> saveGroup({String? id, required String name, required String code, required String description, required bool active, required Grants grants}) {
    this.grants = grants;
    return _do('group $id $name $code', 'g9');
  }

  @override
  Future<({Set<String> members, List<AccessPerson> people})> groupPeople(String id) async => (members: {'p1'}, people: await people());
  @override
  Future<void> setGroupPeople(String id, {required Set<String> add, required Set<String> remove}) => _do('members $id +$add -$remove', null);
  @override
  Future<({AccessActor actor, List<AccessRole> roles})> roles() async => (actor: actor, roles: const [(id: 'r1', name: 'SR', users: 2)]);
  @override
  Future<void> addRole(String name) => _do('role $name', null);
  @override
  Future<({Set<String> members, List<AccessPerson> people, List<RoleReport> reports, int counted})> role(String id) async =>
      (members: {'p1', 'p2'}, people: await people(), counted: 2, reports: [for (final r in reportPages) (page: r.page, module: r.module, open: r.page.key == '/sales/reports' ? 1 : 0)]);
  @override
  Future<int> setRoleReports(String id, Map<String, bool> changes) {
    reports = {...changes};
    return _do('reports $id', 2);
  }

  @override
  Future<List<BranchModules>> branches() async => [(id: 'u1', name: 'Mariners Group', off: {'pos'})];
  @override
  Future<void> setModule(String unit, String module, {required bool on}) => _do('module $unit $module $on', null);
}

Future<void> open(WidgetTester tester, FakeAccess api, {String? tile, double scale = 1}) async {
  tester.view
    ..physicalSize = const Size(1080, 2340)
    ..devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final auth = AuthService(FakeDb(), ApiClient(baseUrl: 'http://erp.test'))..user = AppUser(id: 'me', name: 'Md. Usuf Ali', phone: '01700000000', role: 'ADMIN', initials: 'MU', company: 'Mariners Group');
  addTearDown(auth.dispose);
  await tester.pumpWidget(MaterialApp(theme: buildTheme(), builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: child!), home: TeamAccessScreen(auth: auth, api: api)));
  await tester.pumpAndSettle();
  if (tile != null) await press(tester, find.text(tile));
}

Future<void> press(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f.first);
  await tester.pumpAndSettle();
  await tester.tap(f.first);
  await tester.pumpAndSettle();
}

void main() {
  test('groups add up, My Workspace comes with every login, and a person\'s own change wins', () {
    final base = baseGrants([sr, heads, const AccessGroup(id: 'x', name: 'Off', code: 'X', active: false, grants: {'/accounts': {'view'}})]);
    expect(base['/sales/orders'], {'view'});
    expect(base['/sales/reports'], {'view'});
    expect(base['/accounts'], isNull, reason: 'an inactive group gives nothing');
    expect(base['/employee/profile'], contains('edit'));
    final own = withOverrides(base, {('/sales/orders', 'view'): false, ('/accounts', 'view'): true});
    expect(own['/sales/orders'], isEmpty);
    expect(own['/accounts'], {'view'});
    expect(base['/sales/orders'], {'view'}, reason: 'the base is not touched');
    expect(baseGrants([const AccessGroup(id: 'f', name: 'All', code: 'ALL', fullAccess: true)])['/pos/setup'], contains('manage'));
  });

  test('a manager gives only what they have, never to a master or to themselves', () {
    const a = AccessActor(id: 'a', name: 'A', master: false, grants: {AccessApi.groupPage: {'view', 'manage'}, '/sales/orders': {'view'}, '/rtm/retail-order': {'view', 'create'}});
    expect(a.manages, isTrue);
    expect(a.addsPeople, isFalse);
    expect(a.mayGive(sr), isTrue);
    expect(a.mayGive(heads), isFalse);
    expect(a.mayGive(const AccessGroup(id: 'f', name: 'All', code: 'ALL', fullAccess: true)), isFalse);
    expect(a.blockOn('a', master: false), contains('own access'));
    expect(a.blockOn('b', master: true), contains('master'));
    expect(a.blockOn('b', master: false), isNull);
  });

  test('branches: adding, the rows shown, and taking an office away', () {
    var v = const OrgAccess().add(places, unit: 'u1', office: 'o2', allWarehouse: true);
    expect(v.rows(places).single, (key: 'o2', unit: 'Mariners Group', office: 'Nalka Factory', warehouses: 'All 2 warehouses'));
    v = v.add(places, unit: 'u2');
    expect(v.rows(places), hasLength(2));
    final less = v.remove(places, 'o2');
    expect(less.units, {'u2'});
    expect(less.warehouses, isEmpty);
    final all = const OrgAccess().add(places, allOffice: true, allWarehouse: true);
    expect(all.rows(places).single.key, 'all');
    expect(all.remove(places, 'all').isEmpty, isTrue);
    final part = const OrgAccess().add(places, allOffice: true).remove(places, 'o3');
    expect((part.allUnits, part.allOffices), (false, false));
    expect(part.units, {'u1'});
    expect(part.offices, {'o1', 'o2'});
  });

  test('a gross salary splits as the ERP splits it', () {
    final s = AccessApi.splitGross(25001);
    expect((s.basic, s.rent, s.medical, s.conveyance), (12500.5, 7500.3, 2500.1, 2500.1));
    final odd = AccessApi.splitGross(10000.01);
    expect((odd.basic + odd.rent + odd.medical + odd.conveyance).toStringAsFixed(2), '10000.01');
  });

  test('wrong input for a new user is refused before anything is saved', () async {
    final db = FakeDb();
    final api = AccessApi(db, userId: 'me', hash: (_) async => 'h');
    Future<String> why(NewUser n) async {
      try {
        await api.createUser(n);
        return 'created';
      } on AccessException catch (e) {
        return e.message;
      }
    }

    final day = DateTime(2026, 12, 19);
    expect(await why(NewUser(phone: '017', password: 'secret', confirm: 'secret')), contains('name'));
    expect(await why(NewUser(name: 'A', phone: '017', officeId: 'o', joining: day, password: 'secret', confirm: 'secret')), contains('valid mobile'));
    expect(await why(NewUser(name: 'A', phone: '01700000001', joining: day, password: 'secret', confirm: 'secret')), contains('office'));
    expect(await why(NewUser(name: 'A', phone: '01700000001', officeId: 'o', joining: day, password: 'abc', confirm: 'abc')), contains('6 characters'));
    expect(await why(NewUser(name: 'A', phone: '01700000001', officeId: 'o', joining: day, password: 'secret', confirm: 'other1')), contains('do not match'));
    expect(await why(NewUser(name: 'A', phone: '01700000001', officeId: 'o', joining: day, gross: 'x', password: 'secret', confirm: 'secret')), contains('gross'));
    expect(await why(NewUser(name: 'A', phone: '01700000001', officeId: 'o', joining: day, gender: 'X', password: 'secret', confirm: 'secret')), contains('gender'));
    expect(await why(NewUser(name: 'A', phone: '01700000001', officeId: 'o', joining: day, birth: DateTime(2030), password: 'secret', confirm: 'secret')), contains('date of birth'));
    expect(await why(NewUser(name: 'A', phone: '01700000001', officeId: 'o', joining: day, birth: day, password: 'secret', confirm: 'secret')), contains('before the joining'));
    expect(db.queries, isEmpty);
    expect(AccessApi.validPhone('017 1234-5678'), isTrue);
    expect(AccessApi.validPhone('017'), isFalse);
  });

  testWidgets('a person: find, change group, pages and branch, and one Save writes it', (tester) async {
    final api = FakeAccess();
    await open(tester, api, tile: 'People & their access');
    expect(find.text('3 people'), findsOneWidget);
    expect(find.text('Suspended'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('people-search')), '0171111');
    await tester.pumpAndSettle();
    expect(find.text('Karim'), findsNothing);
    await press(tester, find.byKey(const Key('person-p1')));

    await press(tester, find.byKey(const Key('group-g2')));
    await press(tester, find.text('Pages'));
    await tester.enterText(find.byKey(const Key('matrix-search')), 'sales order');
    await tester.pumpAndSettle();
    await press(tester, find.byKey(const Key('/sales/orders:view')));
    await press(tester, find.byKey(const Key('/sales/orders:create')));
    await press(tester, find.byKey(const Key('/sales/orders:edit')));
    await press(tester, find.byKey(const Key('/sales/orders:edit')));
    expect(find.textContaining('2 own changes'), findsOneWidget);

    await press(tester, find.text('Branches'));
    expect(find.textContaining('they see every branch'), findsOneWidget);
    await press(tester, find.byKey(const Key('org-unit')));
    await press(tester, find.text('MOHS Group'));
    await press(tester, find.byKey(const Key('org-add')));
    expect(find.text('MOHS Group · All offices of the branch'), findsOneWidget);

    await press(tester, find.text('Save'));
    expect(api.calls, ['person p1']);
    expect(api.access!.groupIds, {'g1', 'g2'});
    expect(api.access!.overrides, {('/sales/orders', 'view'): false, ('/sales/orders', 'create'): true});
    expect(api.org!.units, {'u2'});
    expect(tester.takeException(), isNull);
  });

  testWidgets('stopping a sign-in asks first; leaving with changes asks too', (tester) async {
    final api = FakeAccess();
    await open(tester, api, tile: 'People & their access');
    await press(tester, find.byKey(const Key('person-p1')));
    await press(tester, find.byKey(const Key('signs-in')));
    await press(tester, find.text('Save'));
    expect(find.textContaining('from signing in?'), findsOneWidget);
    await press(tester, find.text('Cancel'));
    expect(api.calls, isEmpty);
    await press(tester, find.byTooltip('Back'));
    expect(find.text('Leave without saving?'), findsOneWidget);
    await press(tester, find.text('Cancel'));
    api.refusal = 'This login was deleted in the ERP.';
    await press(tester, find.text('Save'));
    await press(tester, find.text('Stop sign-in'));
    expect(find.text('This login was deleted in the ERP.'), findsOneWidget);
    expect(find.byKey(const Key('signs-in')), findsOneWidget, reason: 'what was changed is still there');
  });

  testWidgets('your own login can be looked at, not changed', (tester) async {
    await open(tester, FakeAccess(), tile: 'People & their access');
    await press(tester, find.byKey(const Key('person-me')));
    expect(find.textContaining('You cannot change your own access.'), findsOneWidget);
    expect(find.text('Save'), findsNothing);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile).first).onChanged, isNull);
  });

  testWidgets('a new person: the foot says what is missing, a new designation can be added, personal details are saved', (tester) async {
    final api = FakeAccess();
    await open(tester, api, tile: 'Add a new user');
    expect(find.text('ID 10234'), findsOneWidget);
    SalesPrimaryButton button() => tester.widget<SalesPrimaryButton>(find.byType(SalesPrimaryButton));
    expect(button().onPressed, isNull);
    expect(find.textContaining('Still needed: name, mobile no, office, password'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('Name')), 'Abdul Karim');
    await tester.enterText(find.byKey(const ValueKey('Mobile no (used to log in)')), '017');
    await tester.pumpAndSettle();
    expect(find.text('AK'), findsOneWidget, reason: 'the initials show at the top');
    expect(find.textContaining('Use 6 to 15 digits'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('Mobile no (used to log in)')), '01755555555');
    await tester.pumpAndSettle();
    expect(find.text('They sign in with this number.'), findsOneWidget);

    await press(tester, find.byKey(const Key('new-designation')));
    await tester.enterText(find.byKey(const Key('pick-search')), 'Area  Manager');
    await tester.pumpAndSettle();
    await press(tester, find.byKey(const Key('pick-add')));
    expect(find.descendant(of: find.byKey(const Key('new-designation')), matching: find.text('Area Manager')), findsOneWidget);
    await press(tester, find.byKey(const Key('new-department')));
    await press(tester, find.text('Sales'));
    await press(tester, find.byKey(const Key('new-office')));
    await press(tester, find.text('Head Office'));
    await tester.enterText(find.byKey(const ValueKey('Gross salary')), '25000');
    await tester.pumpAndSettle();
    expect(find.text('৳ 12,500'), findsOneWidget);

    expect(find.byKey(const Key('gender-Male')), findsNothing, reason: 'Personal is closed at first');
    await press(tester, find.byKey(const Key('section-personal')));
    await press(tester, find.byKey(const Key('gender-Male')));
    await press(tester, find.byKey(const Key('religion-Islam')));
    await press(tester, find.byKey(const Key('blood-O+')));
    await tester.enterText(find.byKey(const ValueKey('Present address')), 'Gaibandha');

    await tester.enterText(find.byKey(const ValueKey('Password')), 'secret1');
    await tester.enterText(find.byKey(const ValueKey('Confirm password')), 'secret2');
    await tester.pumpAndSettle();
    expect(find.textContaining('Still needed: matching passwords'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('Confirm password')), 'secret1');
    await tester.pumpAndSettle();
    expect(find.text('Everything needed is filled'), findsOneWidget);
    await press(tester, find.text('Hide stock in sales'));
    await press(tester, find.text('Create user'));

    final n = api.created!;
    expect((n.employeeId, n.name, n.phone, n.designation, n.department, n.officeId, n.gross), (null, 'Abdul Karim', '01755555555', 'Area Manager', 'Sales', 'o1', '25000'));
    expect((n.gender, n.religion, n.bloodGroup, n.address, n.hideStock), ('Male', 'Islam', 'O+', 'Gaibandha', true));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a new login for an employee fills their mobile and opens their access', (tester) async {
    final api = FakeAccess();
    await open(tester, api, tile: 'Add a new user', scale: 1.2);
    await press(tester, find.text('Employee without a login'));
    await press(tester, find.byKey(const Key('new-employee')));
    await press(tester, find.text('Salma (10099)'));
    expect(find.text('01733333333'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('Password')), 'secret1');
    await tester.enterText(find.byKey(const ValueKey('Confirm password')), 'secret1');
    await press(tester, find.byKey(const Key('new-group')));
    await press(tester, find.text('SR'));
    await press(tester, find.text('Create user'));
    expect(api.created!.employeeId, 'e9');
    expect(api.created!.phone, '01733333333');
    expect(api.created!.groupId, 'g1');
    expect(find.text('PERMISSION GROUPS'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a group: changing what it gives warns how many people it touches; people in and out', (tester) async {
    final api = FakeAccess();
    await open(tester, api, tile: 'Permission groups');
    await press(tester, find.text('SR'));
    await press(tester, find.byKey(const Key('module-purchase')));
    await press(tester, find.text('View all'));
    await press(tester, find.byKey(const Key('show-Changed')));
    expect(find.byKey(const Key('module-purchase')), findsOneWidget);
    expect(find.byKey(const Key('module-sales')), findsNothing);
    await press(tester, find.byKey(const Key('show-Given')));
    expect(find.byKey(const Key('module-sales')), findsOneWidget);
    expect(find.byKey(const Key('module-quality')), findsNothing);
    await press(tester, find.text('Save changes'));
    expect(find.text('Change the access of 1 person?'), findsOneWidget);
    await press(tester, find.widgetWithText(TextButton, 'Save').last);
    expect(api.calls, ['group g1 SR SR']);
    expect(api.grants!['/purchase/orders'], {'view'});
    expect(api.grants!['/rtm/retail-order'], {'view', 'create'});
    expect(sr.grants['/purchase/orders'], isNull);

    await press(tester, find.text('SR'));
    await press(tester, find.byKey(const Key('group-people')));
    await press(tester, find.byKey(const Key('person-p2')));
    await press(tester, find.byKey(const Key('person-p1')));
    expect(tester.widget<CheckboxListTile>(find.byKey(const Key('person-me'))).onChanged, isNull);
    await press(tester, find.text('Save'));
    expect(api.calls.last, 'members g1 +{p2} -{p1}');
  });

  test('every module offers every page the ERP has', () {
    for (final m in accessModules) {
      expect(websitePages[m.id], isEmpty, reason: m.id);
    }
  });

  testWidgets('Account lists every page of the ERP', (tester) async {
    for (final p in [...appAccountPages, ...appSalesPages, ...appRtmPages, ...appPurchasePages, ...appProductionPages, ...appInventoryPages, ...appHrmPages, ...appConfigurationPages]) {
      expect(accessPageModule, contains(p.key), reason: 'the ERP must know the key');
    }
    tester.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final grants = <String, Set<String>>{'/accounts/banking': {'view'}, '/accounts': {'view'}};
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: StatefulBuilder(
            builder: (_, setState) => AccessMatrix(
              grants: grants,
              mayGive: (_, _) => true,
              onSet: (keys, on) => setState(() {
                for (final (page, action) in keys) {
                  on ? (grants[page] ??= {}).add(action) : grants[page]?.remove(action);
                }
              }),
            ),
          ),
        ),
      ),
    ));
    expect(find.text('2 of 14 given'), findsOneWidget);
    await press(tester, find.byKey(const Key('module-account')));
    for (final p in appAccountPages) {
      expect(find.text(p.label), findsOneWidget);
    }
    expect(find.textContaining('more page'), findsNothing);
    await press(tester, find.byKey(const Key('/sales/reports:view')));
    expect(grants['/sales/reports'], {'view'});
    await press(tester, find.text('Take all away'));
    expect(grants['/accounts'], isEmpty);
    expect(grants['/accounts/banking'], isEmpty);
    await press(tester, find.byKey(const Key('show-Given')));
    expect(find.byKey(const Key('module-account')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Sales lists what the app has, Item List included', (tester) async {
    expect(websitePages['sales'], isEmpty, reason: 'every Sales page of the ERP is in the app');
    final api = FakeAccess();
    await open(tester, api, tile: 'Permission groups');
    await press(tester, find.text('SR'));
    await press(tester, find.byKey(const Key('module-sales')));
    expect(find.descendant(of: find.byKey(const Key('module-sales')), matching: find.text('1 of 9 given')), findsOneWidget);
    for (final p in appSalesPages) {
      expect(find.text(p.label), findsOneWidget);
    }
    await press(tester, find.byKey(const Key('/configuration/entity-master-data/item-profile:view')));
    await press(tester, find.text('Save changes'));
    await press(tester, find.widgetWithText(TextButton, 'Save').last);
    expect(api.grants!['/configuration/entity-master-data/item-profile'], {'view'});
    expect(api.grants!['/sales/orders'], {'view'});
    expect(tester.takeException(), isNull);
  });

  testWidgets('RTM lists every page, approvals included', (tester) async {
    final asked = {for (final s in approvalSources) if (s.module == 'RTM') s.href};
    expect({for (final p in appRtmPages) p.key}, containsAll(asked), reason: 'Approve must be givable for every RTM approval');
    await open(tester, FakeAccess(), tile: 'Permission groups');
    await press(tester, find.text('SR'));
    await press(tester, find.byKey(const Key('module-rtm')));
    expect(find.descendant(of: find.byKey(const Key('module-rtm')), matching: find.text('1 of 24 given')), findsOneWidget);
    for (final p in appRtmPages) {
      expect(find.text(p.label), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Purchase lists every page, approvals included', (tester) async {
    final asked = {for (final s in approvalSources) if (s.module == 'Purchase') s.href};
    expect({for (final p in appPurchasePages) p.key}, containsAll(asked), reason: 'Approve must be givable for every Purchase approval');
    await open(tester, FakeAccess(), tile: 'Permission groups');
    await press(tester, find.text('SR'));
    await press(tester, find.byKey(const Key('module-purchase')));
    expect(find.descendant(of: find.byKey(const Key('module-purchase')), matching: find.text('0 of 8 given')), findsOneWidget);
    for (final p in appPurchasePages) {
      expect(find.text(p.label), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Production lists all its pages, though the app has none', (tester) async {
    expect(websitePages['production'], isEmpty, reason: 'every Production page of the ERP can be given');
    await open(tester, FakeAccess(), tile: 'Permission groups');
    await press(tester, find.text('SR'));
    await press(tester, find.byKey(const Key('module-production')));
    expect(find.descendant(of: find.byKey(const Key('module-production')), matching: find.text('0 of 6 given')), findsOneWidget);
    for (final p in appProductionPages) {
      expect(find.text(p.label), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Inventory lists all its pages and what else its menu opens', (tester) async {
    expect(websitePages['inventory'], isEmpty, reason: 'every Inventory page of the ERP can be given');
    final menu = {for (final p in erpInventory.pages) ...?p.access};
    expect({for (final p in appInventoryPages) p.key}, containsAll(menu), reason: 'all of the Inventory menu can be given here');
    await open(tester, FakeAccess(), tile: 'Permission groups');
    await press(tester, find.text('SR'));
    await press(tester, find.byKey(const Key('module-inventory')));
    expect(find.descendant(of: find.byKey(const Key('module-inventory')), matching: find.text('0 of 12 given')), findsOneWidget);
    for (final p in appInventoryPages) {
      expect(find.text(p.label), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('HRM lists all its pages and says which decide approvals', (tester) async {
    expect(websitePages['hrm'], isEmpty, reason: 'every HRM page of the ERP can be given');
    final asked = {for (final s in approvalSources) if (s.module == 'HR & Payroll' && !s.pipelineOnly) ...s.approvePages};
    expect({for (final p in appHrmPages) if (p.card!.contains('approvals')) p.key}, asked);
    await open(tester, FakeAccess(), tile: 'Permission groups');
    await press(tester, find.text('SR'));
    await press(tester, find.byKey(const Key('module-hrm')));
    expect(find.descendant(of: find.byKey(const Key('module-hrm')), matching: find.text('0 of 13 given')), findsOneWidget);
    for (final p in appHrmPages) {
      expect(find.text(p.label), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Configuration lists all its pages', (tester) async {
    expect(websitePages['configuration'], isEmpty, reason: 'every Configuration page of the ERP can be given');
    await open(tester, FakeAccess(), tile: 'Permission groups');
    await press(tester, find.text('SR'));
    await press(tester, find.byKey(const Key('module-configuration')));
    expect(find.descendant(of: find.byKey(const Key('module-configuration')), matching: find.text('0 of 19 given')), findsOneWidget);
    for (final p in appConfigurationPages) {
      expect(find.text(p.label), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('a new group gets a code from its name', (tester) async {
    final api = FakeAccess();
    await open(tester, api, tile: 'Permission groups');
    await press(tester, find.text('New group'));
    await tester.enterText(find.byKey(const ValueKey('Group name')), 'Sales Manager (Dhaka)');
    await tester.pumpAndSettle();
    await press(tester, find.byKey(const Key('show-Given')));
    expect(find.text('Nothing is given yet.'), findsOneWidget);
    await press(tester, find.text('Create group'));
    expect(api.calls, ['group null Sales Manager (Dhaka) SALES_MANAGER_DHAKA']);
  });

  testWidgets('a role: only switched reports are saved, after asking', (tester) async {
    final api = FakeAccess();
    await open(tester, api, tile: 'Roles: reports & tabs');
    await press(tester, find.text('SR'));
    expect(find.text('1 of 2 can open it'), findsOneWidget);
    await press(tester, find.byKey(const Key('report-/sales/reports')));
    await press(tester, find.byKey(const Key('report-/accounts')));
    await press(tester, find.byKey(const Key('report-/accounts')));
    await press(tester, find.text('Save'));
    expect(find.text('Change reports for 2 people?'), findsOneWidget);
    await press(tester, find.widgetWithText(TextButton, 'Save').last);
    expect(api.reports, {'/sales/reports': true});
  });

  testWidgets('a module of a branch closes only after a yes', (tester) async {
    final api = FakeAccess();
    await open(tester, api, tile: 'Business setup');
    await press(tester, find.byKey(const Key('module-quality')));
    await press(tester, find.text('Cancel'));
    expect(api.calls, isEmpty);
    await press(tester, find.byKey(const Key('module-quality')));
    await press(tester, find.text('Turn off'));
    expect(api.calls, ['module u1 quality false']);
  });

  testWidgets('a login without Manage is told so', (tester) async {
    await open(tester, FakeAccess(actor: const AccessActor(id: 'me', name: 'A', master: false, grants: {})));
    expect(find.textContaining('cannot manage access'), findsOneWidget);
    expect(find.text('People & their access'), findsNothing);
    expect(find.text('Business setup (CPanel)'), findsNothing, reason: 'only master logins see the CPanel');
  });

  testWidgets('a master sees the CPanel in Team Access', (tester) async {
    await open(tester, FakeAccess());
    await tester.scrollUntilVisible(find.text('Business setup (CPanel)'), 200);
    expect(find.text('Business setup (CPanel)'), findsOneWidget);
  });
}
