import '../core/database.dart';
import '../sales/sales_access.dart';

export '../sales/sales_access.dart' show SalesException, SalesScope;

typedef Named = ({String id, String name});

/// A customer in the list.
class CustomerRow {
  const CustomerRow({required this.id, required this.code, required this.name, this.office, this.group, this.subGroup, this.mobile, this.billingName, this.billingContact, this.address, this.territory, this.salesPerson, this.creditLimit, this.isForeign = false, required this.isActive, required this.createdAt});
  final String id, code, name;
  final String? office, group, subGroup, mobile, billingName, billingContact, address, territory, salesPerson;
  final double? creditLimit;
  final bool isForeign, isActive;
  final DateTime createdAt;

  /// The number to call: the mobile, else the billing contact.
  String? get phone => (mobile ?? '').trim().isNotEmpty ? mobile : billingContact;
}

/// A shipping address (an outlet of the customer).
class ShippingAddress {
  const ShippingAddress({this.id, this.code = '', this.outlet = '', required this.address, this.gps = '', this.contactPerson = '', this.contactNo = '', this.vatRegNo = '', this.districtId, this.thanaId, this.sectionId});
  final String? id, thanaId, sectionId;
  final String code, outlet, address, gps, contactPerson, contactNo, vatRegNo;
  final int? districtId;

  ShippingAddress copyWith({String? address, String? gps}) => ShippingAddress(id: id, code: code, outlet: outlet, address: address ?? this.address, gps: gps ?? this.gps, contactPerson: contactPerson, contactNo: contactNo, vatRegNo: vatRegNo, districtId: districtId, thanaId: thanaId, sectionId: sectionId);
}

/// The ERP's "Other Flags" of a customer.
const customerFlags = [
  ('isMonthly', 'Is Monthly'),
  ('creditLimitAllOutlets', 'Credit Limit for All Outlets'),
  ('isForeign', 'Is Foreign Customer'),
  ('isDistributor', 'Is Distributor'),
  ('isEmployeeCustomer', 'Employee Convert as Customer'),
  ('isAnonymous', 'Is Anonymous'),
  ('vatAccountingNotApplicable', 'Is VAT Accounting Not Applicable'),
  ('availableBalanceCheck', 'Is Available Balance Check'),
  ('onlyBusinessUnitWise', 'Is Only BU Wise Applicable'),
  ('isUser', 'User'),
];

/// Everything of a customer the form edits; text fields are '' when not set, as in the ERP.
class CustomerInput {
  CustomerInput({
    this.id,
    this.officeId,
    this.name = '',
    this.code = '',
    this.mobile = '',
    this.email = '',
    this.groupId,
    this.subGroupId,
    this.creditDays = '',
    this.creditLimit = '',
    this.territoryId,
    this.basePointId,
    this.salesPersonId,
    this.tolerancePercent = '',
    this.binNumber = '',
    this.priceListId,
    this.tcsPercent = '',
    this.vatRegistrationNo = '',
    this.tinNumber = '',
    this.tradeLicenseNo = '',
    this.maritalStatus,
    this.marriageDate,
    this.birthDate,
    this.gender,
    this.nidNumber = '',
    Map<String, bool>? flags,
    this.billingName = '',
    this.billingAddress = '',
    this.districtId,
    this.thanaId,
    this.contactPerson = '',
    this.contactNo = '',
    this.taxBracketId,
    this.remarks = '',
    this.bankType = '',
    this.bankAccountNo = '',
    this.bankBranch = '',
    this.bankName = '',
    this.bankRoutingNo = '',
    this.shipping = const [],
    this.isActive = true,
  }) : flags = flags ?? {for (final (k, _) in customerFlags) k: false};

  final String? id, officeId, groupId, subGroupId, territoryId, basePointId, salesPersonId, priceListId, maritalStatus, gender, thanaId, taxBracketId;
  final String name, code, mobile, email, creditDays, creditLimit, tolerancePercent, binNumber, tcsPercent, vatRegistrationNo, tinNumber, tradeLicenseNo, nidNumber;
  final String billingName, billingAddress, contactPerson, contactNo, remarks, bankType, bankAccountNo, bankBranch, bankName, bankRoutingNo;
  final DateTime? marriageDate, birthDate;
  final int? districtId;
  final Map<String, bool> flags;
  final List<ShippingAddress> shipping;
  final bool isActive;
}

typedef SalesRep = ({String id, String name, String code, String? designation, List<String> chain});

/// The form's choices in the active business unit, as the ERP's getFormOptions gives them.
class CustomerFormOptions {
  const CustomerFormOptions({
    required this.offices,
    required this.groups,
    required this.otherGroups,
    required this.territories,
    required this.basePoints,
    required this.layers,
    required this.salesPersons,
    required this.priceLists,
    required this.taxBrackets,
    required this.districts,
    required this.thanas,
    required this.sections,
  });
  final List<Named> offices, priceLists, taxBrackets, sections;

  /// Partner Groups (no parent) and Sub Groups (with [parentId]; [territoryId] is the Sales Setup territory they mirror).
  final List<({String id, String name, String? parentId, String? territoryId})> groups;

  /// Groups not linked to Sales Setup: only to name a customer's older value.
  final List<({String id, String name, String? parentId})> otherGroups;
  final List<({String id, String name, List<({String layerId, String name})> levels, List<String> chain})> territories;
  final List<({String id, String name, String code, String territoryId, List<String> chain})> basePoints;

  /// The Sales Setup layers above the territory, top first (National, Division …).
  final List<({String id, String name})> layers;
  final List<SalesRep> salesPersons;
  final List<({int id, String name})> districts;
  final List<({String id, String name, int districtId})> thanas;

  String? groupName(String? id) => id == null ? null : (groups.where((g) => g.id == id).firstOrNull?.name ?? otherGroups.where((g) => g.id == id).firstOrNull?.name);

  /// The deepest Sales Setup node picked (the base, else the territory) and those above it.
  List<String> chainOf(String? territoryId, String? basePointId) =>
      basePoints.where((b) => b.id == basePointId).firstOrNull?.chain ?? territories.where((t) => t.id == territoryId).firstOrNull?.chain ?? const [];

  /// The ERP's salesRepChoices: the reps of the picked base or territory and those above it; all when none is linked.
  ({bool filtered, List<SalesRep> reps}) repsFor(List<String> chain, String? current) {
    final linked = chain.isEmpty ? <SalesRep>[] : [for (final r in salesPersons) if (r.chain.isNotEmpty && (chain.contains(r.chain.first) || r.chain.contains(chain.first))) r];
    final list = linked.isNotEmpty ? linked : salesPersons;
    return (filtered: linked.isNotEmpty, reps: [...list, if (current != null && !list.any((r) => r.id == current)) ...salesPersons.where((r) => r.id == current)]);
  }
}

/// Configuration › Entity Master Data › Customer Profile, ported from the ERP's customer.service.ts
/// and customer.schema.ts: the list (newest first), a customer's full profile, creating one (code
/// CUST-00001… when left empty) and editing it with its shipping addresses, and Active / Inactive.
class CustomerApi {
  CustomerApi(this.db, {required this.userId, Query? query})
      : _access = SalesAccess(db, userId: userId, query: query),
        _tx = query;
  final Database db;
  final String userId;
  final SalesAccess _access;
  final Query? _tx;

  static const page = '/configuration/entity-master-data/customer-profile';
  static const listLimit = 2000;
  static const maritalStatuses = ['Single', 'Married', 'Divorced', 'Widowed'];
  static const genders = ['Male', 'Female', 'Other'];

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Customer Profile', module: 'configuration', moduleName: 'Configuration');

  // ── List ───────────────────────────────────────────────────────────────────

  Future<List<CustomerRow>> list(SalesScope scope, {String search = '', bool? active, String? groupId}) => SalesAccess.guard(() async {
        final term = search.trim();
        final rows = await _access.q('''
          SELECT c.id::text AS id, c.code, c.name, c.phone, c."billingName", c."billingContactNo", c.address, c."creditLimit"::float8 AS "creditLimit", c."isForeign", c."isActive", c."createdAt",
                 o.name AS office, g.name AS "group", sg.name AS "subGroup", t.name AS territory, sp.name AS rep
            FROM customers c
            LEFT JOIN offices o ON o.id = c."officeId"
            LEFT JOIN customer_groups g ON g.id = c."customerGroupId"
            LEFT JOIN customer_groups sg ON sg.id = c."subGroupId"
            LEFT JOIN sales_areas t ON t.id = c."territoryId"
            LEFT JOIN sales_persons sp ON sp.id = c."salesPersonId"
           WHERE c."businessUnitId" = @unit::uuid
             ${term.isEmpty ? '' : 'AND (c.code ILIKE @term OR c.name ILIKE @term OR c.phone ILIKE @term OR c.email ILIKE @term OR c."billingContactNo" ILIKE @term OR c."billingName" ILIKE @term OR c."nidNumber" ILIKE @term OR c."binNumber" ILIKE @term)'}
             ${active == null ? '' : 'AND c."isActive" = @active'} ${groupId == null ? '' : 'AND c."customerGroupId" = @group::uuid'}
           ORDER BY c."createdAt" DESC, c.id
           LIMIT $listLimit''', {'unit': scope.unit.id, 'term': '%${term.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')}%', 'active': active, 'group': groupId});
        return [
          for (final r in rows)
            CustomerRow(
              id: r['id'] as String,
              code: r['code'] as String,
              name: r['name'] as String,
              office: r['office'] as String?,
              group: r['group'] as String?,
              subGroup: r['subGroup'] as String?,
              mobile: r['phone'] as String?,
              billingName: r['billingName'] as String?,
              billingContact: r['billingContactNo'] as String?,
              address: r['address'] as String?,
              territory: r['territory'] as String?,
              salesPerson: r['rep'] as String?,
              creditLimit: (r['creditLimit'] as num?)?.toDouble(),
              isForeign: r['isForeign'] == true,
              isActive: r['isActive'] == true,
              createdAt: (r['createdAt'] as DateTime).toLocal(),
            ),
        ];
      });

  /// The list's Active / Inactive switch.
  Future<void> setActive(SalesScope scope, String id, bool active) => SalesAccess.guard(() async {
        if (!scope.may('edit')) throw SalesException('You do not have permission to edit customers. Ask your administrator for it.');
        final hit = await _access.q('UPDATE customers SET "isActive" = @active, "updatedAt" = now() WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid RETURNING id', {'id': id, 'unit': scope.unit.id, 'active': active});
        if (hit.isEmpty) throw SalesException('This customer was not found.');
      });

  // ── Form ───────────────────────────────────────────────────────────────────

  Future<CustomerFormOptions> options(SalesScope scope) => SalesAccess.guard(() async {
        final p = {'unit': scope.unit.id};
        final all = await Future.wait([
          _access.q('SELECT id::text AS id, name FROM offices WHERE "businessUnitId" = @unit::uuid ORDER BY name', p),
          _access.q('''SELECT g.id::text AS id, g.name, g."parentId"::text AS "parentId", g."isActive", n.name AS "nodeName", n."salesAreaId"::text AS area
                         FROM customer_groups g LEFT JOIN sales_territory_nodes n ON n.id = g."salesTerritoryNodeId" WHERE g."businessUnitId" = @unit::uuid''', p),
          _access.q('SELECT id::text AS id, name, kind::text AS kind FROM sales_areas WHERE "businessUnitId" = @unit::uuid AND "isActive" AND kind::text IN (\'TERRITORY\', \'SECTION\') ORDER BY name', p),
          // The tree down to the layer below the territories (the base points): what the form needs.
          _access.q('''SELECT n.id::text AS id, n."parentId"::text AS "parentId", n.name, n.code, n."layerId"::text AS layer, n."salesAreaId"::text AS area, n."isActive", l."isTerritory"
                         FROM sales_territory_nodes n JOIN sales_territory_layers l ON l.id = n."layerId"
                        WHERE n."businessUnitId" = @unit::uuid
                          AND l.level <= coalesce((SELECT max(level) + 1 FROM sales_territory_layers WHERE "businessUnitId" = @unit::uuid AND "isTerritory"), 99)''', p),
          _access.q('SELECT id::text AS id, name, level, "isTerritory" FROM sales_territory_layers WHERE "businessUnitId" = @unit::uuid ORDER BY level', p),
          _access.q('SELECT id::text AS id, name, code, designation, "territoryNodeId"::text AS node FROM sales_persons WHERE "businessUnitId" = @unit::uuid AND "isActive" ORDER BY name', p),
          _access.q('SELECT id::text AS id, name FROM price_lists WHERE "businessUnitId" = @unit::uuid ORDER BY name', p),
          _access.q('SELECT id::text AS id, name, "ratePercent"::float8 AS rate FROM tax_brackets WHERE "businessUnitId" = @unit::uuid ORDER BY name', p),
          _access.q('SELECT id, name FROM districts ORDER BY name'),
          _access.q('SELECT id::text AS id, name, "districtId" FROM thanas ORDER BY name'),
        ]);
        final [offices, groups, areas, nodes, layers, reps, prices, taxes, districts, thanas] = all;
        final byId = {for (final n in nodes) n['id'] as String: n};
        List<String> chain(String? id) {
          final out = <String>[];
          for (var n = id == null ? null : byId[id]; n != null && !out.contains(n['id']); n = byId[n['parentId']]) {
            out.add(n['id'] as String);
          }
          return out;
        }

        final territoryLevel = layers.where((l) => l['isTerritory'] == true).map((l) => l['level'] as int).fold<int?>(null, (a, b) => a == null || b < a ? b : a);
        final layerNames = {for (final l in layers) l['id'] as String: l['name'] as String};
        final inTree = {for (final n in nodes) if (n['isTerritory'] == true && n['isActive'] == true && n['area'] != null) n['area'] as String: n};
        final territories = [
          for (final a in areas)
            if (a['kind'] == 'TERRITORY' ? inTree[a['id']] : null case final node?)
              (
                id: a['id'] as String,
                name: a['name'] as String,
                levels: [for (final id in chain(node['id'] as String).skip(1).toList().reversed) (layerId: byId[id]!['layer'] as String, name: byId[id]!['name'] as String)],
                chain: chain(node['id'] as String),
              ),
        ]..sort((a, b) => '${a.levels.map((l) => l.name).join(' › ')} › ${a.name}'.compareTo('${b.levels.map((l) => l.name).join(' › ')} › ${b.name}'));
        final basePoints = [
          for (final n in nodes)
            if (byId[n['parentId']] case final parent? when n['isActive'] == true && parent['isTerritory'] == true && parent['isActive'] == true && parent['area'] != null)
              (id: n['id'] as String, name: n['name'] as String, code: n['code'] as String? ?? '', territoryId: parent['area'] as String, chain: chain(n['id'] as String)),
        ]..sort((a, b) => a.name.compareTo(b.name));
        final linked = [
          for (final g in groups)
            if (g['isActive'] == true && g['nodeName'] != null) (id: g['id'] as String, name: g['nodeName'] as String, parentId: g['parentId'] as String?, territoryId: g['area'] as String?),
        ]..sort((a, b) => a.name.compareTo(b.name));
        return CustomerFormOptions(
          offices: [for (final o in offices) if (scope.canSeeOffice(o['id'] as String)) (id: o['id'] as String, name: o['name'] as String)],
          groups: linked,
          otherGroups: [for (final g in groups) if (!linked.any((l) => l.id == g['id'])) (id: g['id'] as String, name: g['name'] as String, parentId: g['parentId'] as String?)],
          territories: territories,
          basePoints: basePoints,
          layers: [for (final l in layers) if (territoryLevel != null && (l['level'] as int) < territoryLevel) (id: l['id'] as String, name: layerNames[l['id']]!)],
          salesPersons: [for (final r in reps) (id: r['id'] as String, name: r['name'] as String, code: r['code'] as String? ?? '', designation: r['designation'] as String?, chain: chain(r['node'] as String?))],
          priceLists: [for (final r in prices) (id: r['id'] as String, name: r['name'] as String)],
          taxBrackets: [for (final r in taxes) (id: r['id'] as String, name: r['rate'] == null ? r['name'] as String : '${r['name']} (${r['rate']}%)')],
          districts: [for (final r in districts) (id: r['id'] as int, name: r['name'] as String)],
          thanas: [for (final r in thanas) (id: r['id'] as String, name: r['name'] as String, districtId: r['districtId'] as int)],
          sections: [for (final a in areas) if (a['kind'] == 'SECTION') (id: a['id'] as String, name: a['name'] as String)],
        );
      });

  static String _s(Object? v) => v == null ? '' : '$v';
  static String _n(Object? v) {
    if (v == null) return '';
    final d = (v as num).toDouble();
    return d == d.roundToDouble() ? d.toInt().toString() : d.toString();
  }

  /// The customer's whole profile, or null when it is not in this business unit.
  Future<CustomerInput?> get(SalesScope scope, String id) => SalesAccess.guard(() async {
        final c = (await _access.q('''
          SELECT c.*, c."creditLimit"::float8 AS "limitN", c."tolerancePercent"::float8 AS "tolN", c."tcsPercent"::float8 AS "tcsN",
                 c.id::text AS "idT", c."officeId"::text AS "officeT", c."customerGroupId"::text AS "groupT", c."subGroupId"::text AS "subT", c."territoryId"::text AS "terrT",
                 c."basePointId"::text AS "baseT", c."salesPersonId"::text AS "repT", c."priceListId"::text AS "priceT", c."thanaId"::text AS "thanaT", c."taxBracketId"::text AS "taxT"
            FROM customers c WHERE c.id = @id::uuid AND c."businessUnitId" = @unit::uuid''', {'id': id, 'unit': scope.unit.id})).firstOrNull;
        if (c == null) return null;
        final addresses = await _access.q('''
          SELECT id::text AS id, code, label, address, gps, "contactPerson", "contactNo", "vatRegNo", "districtId", "thanaId"::text AS thana, "sectionId"::text AS section
            FROM customer_addresses WHERE "customerId" = @id::uuid ORDER BY "sortOrder", "createdAt"''', {'id': id});
        DateTime? day(Object? v) => v is DateTime ? DateTime(v.year, v.month, v.day) : null;
        return CustomerInput(
          id: c['idT'] as String,
          officeId: c['officeT'] as String?,
          name: c['name'] as String,
          code: c['code'] as String,
          mobile: _s(c['phone']),
          email: _s(c['email']),
          groupId: c['groupT'] as String?,
          subGroupId: c['subT'] as String?,
          creditDays: _s(c['creditDays']),
          creditLimit: _n(c['limitN']),
          territoryId: c['terrT'] as String?,
          basePointId: c['baseT'] as String?,
          salesPersonId: c['repT'] as String?,
          tolerancePercent: _n(c['tolN']),
          binNumber: _s(c['binNumber']),
          priceListId: c['priceT'] as String?,
          tcsPercent: _n(c['tcsN']),
          vatRegistrationNo: _s(c['vatRegistrationNo']),
          tinNumber: _s(c['tinNumber']),
          tradeLicenseNo: _s(c['tradeLicenseNo']),
          maritalStatus: c['maritalStatus'] as String?,
          marriageDate: day(c['marriageDate']),
          birthDate: day(c['birthDate']),
          gender: c['gender'] as String?,
          nidNumber: _s(c['nidNumber']),
          flags: {for (final (k, _) in customerFlags) k: c[k] == true},
          // Customers saved before the billing name was required fall back to the partner name.
          billingName: _s(c['billingName']).isEmpty ? c['name'] as String : _s(c['billingName']),
          billingAddress: _s(c['address']),
          districtId: c['districtId'] as int?,
          thanaId: c['thanaT'] as String?,
          contactPerson: _s(c['contactPerson']),
          contactNo: _s(c['billingContactNo']),
          taxBracketId: c['taxT'] as String?,
          remarks: _s(c['remarks']),
          bankType: _s(c['bankAccountType']),
          bankAccountNo: _s(c['bankAccountNo']),
          bankBranch: _s(c['bankBranch']),
          bankName: _s(c['bankName']),
          bankRoutingNo: _s(c['bankRoutingNo']),
          isActive: c['isActive'] == true,
          shipping: [
            for (final a in addresses)
              ShippingAddress(
                id: a['id'] as String,
                code: _s(a['code']),
                outlet: _s(a['label']),
                address: a['address'] as String,
                gps: _s(a['gps']),
                contactPerson: _s(a['contactPerson']),
                contactNo: _s(a['contactNo']),
                vatRegNo: _s(a['vatRegNo']),
                districtId: a['districtId'] as int?,
                thanaId: a['thana'] as String?,
                sectionId: a['section'] as String?,
              ),
          ],
        );
      });

  // ── Rules (customer.schema.ts) ─────────────────────────────────────────────

  static final _email = RegExp(r"^[A-Za-z0-9_+'.-]+@([A-Za-z0-9-]+\.)+[A-Za-z]{2,}$");
  static final _percent = RegExp(r'^\d{1,3}(\.\d{1,2})?$');

  /// What is wrong with [d], or null.
  static String? validate(CustomerInput d) {
    String? max(String label, String v, int n) => v.trim().length > n ? '$label must be $n characters or fewer.' : null;
    if (d.officeId == null) return 'Select an office.';
    if (d.name.trim().isEmpty) return 'Partner name is required.';
    if (d.billingName.trim().isEmpty) return 'Partner billing name is required.';
    for (final (label, v, n) in [
      ('Partner name', d.name, 150), ('Partner code', d.code, 30), ('Mobile number', d.mobile, 30), ('Billing name', d.billingName, 150), ('BIN number', d.binNumber, 30),
      ('VAT reg no', d.vatRegistrationNo, 50), ('TIN number', d.tinNumber, 50), ('Trade license number', d.tradeLicenseNo, 50), ('NID number', d.nidNumber, 30),
      ('Billing address', d.billingAddress, 500), ('Contact person', d.contactPerson, 150), ('Contact no', d.contactNo, 30), ('Remarks', d.remarks, 1000),
      ('Bank type', d.bankType, 50), ('Account no', d.bankAccountNo, 50), ('Branch', d.bankBranch, 100), ('Bank', d.bankName, 100), ('Routing no', d.bankRoutingNo, 30),
    ]) {
      if (max(label, v, n) case final m?) return m;
    }
    if (d.mobile.trim().isEmpty && d.contactNo.trim().isEmpty) return 'Enter a Mobile Number or a Billing Contact No.';
    if (d.email.trim().isNotEmpty && (!_email.hasMatch(d.email.trim()) || d.email.trim().length > 254)) return 'Enter a valid email address.';
    if (d.subGroupId != null && d.groupId == null) return 'Select a partner group first.';
    final days = d.creditDays.trim();
    if (days.isNotEmpty && !(RegExp(r'^\d{1,4}$').hasMatch(days) && int.parse(days) <= 3650)) return 'Credit days: enter whole days between 0 and 3650.';
    if (d.creditLimit.trim().isNotEmpty && !RegExp(r'^\d{1,12}(\.\d{1,2})?$').hasMatch(d.creditLimit.trim())) return 'Credit limit: enter an amount (up to 2 decimals).';
    for (final (label, v) in [('Tolerance', d.tolerancePercent), ('TCS', d.tcsPercent)]) {
      if (v.trim().isNotEmpty && !(_percent.hasMatch(v.trim()) && double.parse(v.trim()) <= 100)) return '$label: enter a percentage between 0 and 100 (up to 2 decimals).';
    }
    if (d.maritalStatus != null && !maritalStatuses.contains(d.maritalStatus)) return 'Select a marital status from the list.';
    if (d.gender != null && !genders.contains(d.gender)) return 'Select a gender from the list.';
    if (d.marriageDate != null && (d.maritalStatus == null || d.maritalStatus == 'Single')) return 'A marriage date needs a marital status other than Single.';
    if (d.thanaId != null && d.districtId == null) return 'Billing: select the district of the thana.';
    if (d.shipping.length > 200) return 'Up to 200 shipping addresses per customer.';
    for (final (i, s) in d.shipping.indexed) {
      if (s.address.trim().isEmpty) return 'Shipping row ${i + 1}: address is required.';
      for (final (label, v, n) in [('code', s.code, 30), ('outlet', s.outlet, 60), ('address', s.address, 500), ('GPS', s.gps, 100), ('contact person', s.contactPerson, 150), ('contact no', s.contactNo, 30), ('VAT reg no', s.vatRegNo, 50)]) {
        if (v.trim().length > n) return 'Shipping row ${i + 1}: $label must be $n characters or fewer.';
      }
      if (s.thanaId != null && s.districtId == null) return 'Shipping row ${i + 1}: select the district of the thana.';
    }
    return null;
  }

  // ── Save ───────────────────────────────────────────────────────────────────

  static String? _t(String v) => v.trim().isEmpty ? null : v.trim();
  static String? _date(DateTime? d) => d == null ? null : '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Creates or updates the customer; gives its id and code.
  Future<({String id, String code})> save(SalesScope scope, CustomerInput d) => SalesAccess.guard(() async {
        final editing = d.id != null;
        if (!scope.may(editing ? 'edit' : 'create')) throw SalesException('You do not have permission to ${editing ? 'edit' : 'create'} customers. Ask your administrator for it.');
        final invalid = validate(d);
        if (invalid != null) throw SalesException(invalid);
        Future<T> inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);
        return inTx((raw) async {
          Future<List<Map<String, dynamic>>> t(String sql, [Map<String, Object?> p = const {}]) => raw(sql, {for (final e in p.entries) if (RegExp('@${e.key}\\b').hasMatch(sql)) e.key: e.value});
          final unit = scope.unit.id;
          final office = (await t('SELECT "businessUnitId"::text AS unit FROM offices WHERE id = @id::uuid', {'id': d.officeId})).firstOrNull;
          if (office == null || !scope.canSeeOffice(d.officeId!)) throw SalesException('Office was not found.');
          if (office['unit'] != unit) throw SalesException('The office must belong to ${scope.unit.name}.');
          Map<String, dynamic>? existing;
          if (editing) {
            existing = (await t('SELECT code FROM customers WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid FOR UPDATE', {'id': d.id, 'unit': unit})).firstOrNull;
            if (existing == null) throw SalesException('This customer was not found.');
          }
          await _checkReferences(t, unit, d);

          // The code: as typed, else kept, else the next CUST-00001 of the unit.
          var code = d.code.trim();
          if (code.isEmpty && existing != null) code = existing['code'] as String;
          if (code.isEmpty) {
            while (true) {
              final n = (await t('''
                INSERT INTO document_sequences ("businessUnitId", "docType", year, "lastNumber", "updatedAt") VALUES (@unit::uuid, 'CUSTOMER', 0, 1, now())
                ON CONFLICT ("businessUnitId", "docType", year) DO UPDATE SET "lastNumber" = document_sequences."lastNumber" + 1, "updatedAt" = now()
                RETURNING "lastNumber"''', {'unit': unit})).single['lastNumber'] as int;
              code = 'CUST-${n.toString().padLeft(5, '0')}';
              if ((await t('SELECT 1 AS hit FROM customers WHERE "businessUnitId" = @unit::uuid AND code = @code', {'unit': unit, 'code': code})).isEmpty) break;
            }
          } else if ((await t('SELECT 1 AS hit FROM customers WHERE "businessUnitId" = @unit::uuid AND code = @code AND id::text <> coalesce(@id, \'\')', {'unit': unit, 'code': code, 'id': d.id})).isNotEmpty) {
            throw SalesException('Partner code "$code" is already used in this business unit.');
          }

          final values = <String, Object?>{
            'officeId': d.officeId, 'name': d.name.trim(), 'phone': _t(d.mobile), 'email': _t(d.email), 'customerGroupId': d.groupId, 'subGroupId': d.subGroupId,
            'creditDays': d.creditDays.trim().isEmpty ? 0 : int.parse(d.creditDays.trim()), 'creditLimit': _t(d.creditLimit), 'territoryId': d.territoryId, 'basePointId': d.basePointId,
            'salesPersonId': d.salesPersonId, 'tolerancePercent': _t(d.tolerancePercent), 'binNumber': _t(d.binNumber), 'priceListId': d.priceListId, 'tcsPercent': _t(d.tcsPercent),
            'vatRegistrationNo': _t(d.vatRegistrationNo), 'tinNumber': _t(d.tinNumber), 'tradeLicenseNo': _t(d.tradeLicenseNo), 'maritalStatus': d.maritalStatus,
            'marriageDate': _date(d.marriageDate), 'birthDate': _date(d.birthDate), 'gender': d.gender, 'nidNumber': _t(d.nidNumber),
            for (final (k, _) in customerFlags) k: d.flags[k] ?? false,
            'billingName': _t(d.billingName), 'address': _t(d.billingAddress), 'districtId': d.districtId, 'thanaId': d.thanaId, 'contactPerson': _t(d.contactPerson),
            'billingContactNo': _t(d.contactNo), 'taxBracketId': d.taxBracketId, 'remarks': _t(d.remarks), 'bankAccountType': _t(d.bankType), 'bankAccountNo': _t(d.bankAccountNo),
            'bankBranch': _t(d.bankBranch), 'bankName': _t(d.bankName), 'bankRoutingNo': _t(d.bankRoutingNo), 'isActive': d.isActive, 'code': code,
          };
          const casts = {
            'officeId': 'uuid', 'customerGroupId': 'uuid', 'subGroupId': 'uuid', 'territoryId': 'uuid', 'basePointId': 'uuid', 'salesPersonId': 'uuid', 'priceListId': 'uuid', 'thanaId': 'uuid', 'taxBracketId': 'uuid',
            'creditLimit': 'numeric', 'tolerancePercent': 'numeric', 'tcsPercent': 'numeric', 'marriageDate': 'date', 'birthDate': 'date', 'districtId': 'int', 'creditDays': 'int',
          };
          String param(String k) => '@$k${casts[k] == null ? '' : '::text::${casts[k]}'}';
          final params = {for (final e in values.entries) e.key: e.value is int || e.value is bool || e.value == null ? e.value : '${e.value}'};
          final String id;
          if (editing) {
            id = d.id!;
            await t('UPDATE customers SET ${[for (final k in values.keys) '"$k" = ${param(k)}'].join(', ')}, "updatedAt" = now() WHERE id = @id::uuid', {...params, 'id': id});
          } else {
            id = (await t(
              'INSERT INTO customers (id, "businessUnitId", ${[for (final k in values.keys) '"$k"'].join(', ')}, "updatedAt") '
              'VALUES (gen_random_uuid(), @unit::uuid, ${[for (final k in values.keys) param(k)].join(', ')}, now()) RETURNING id::text AS id',
              {...params, 'unit': unit},
            )).single['id'] as String;
          }
          await _saveAddresses(t, id, d.shipping);
          return (id: id, code: code);
        });
      });

  /// Every picked option belongs to the office's business unit (validateReferences).
  Future<void> _checkReferences(Query t, String unit, CustomerInput d) async {
    Future<bool> exists(String sql, Map<String, Object?> p) async => (await t(sql, p)).isNotEmpty;
    if (d.groupId != null && !await exists('SELECT 1 AS hit FROM customer_groups WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid AND "parentId" IS NULL', {'id': d.groupId, 'unit': unit})) {
      throw SalesException("Select a partner group of this office's business unit.");
    }
    if (d.subGroupId != null && !await exists('SELECT 1 AS hit FROM customer_groups WHERE id = @id::uuid AND "parentId" = @parent::uuid', {'id': d.subGroupId, 'parent': d.groupId})) {
      throw SalesException('Select a sub group of the selected partner group.');
    }
    if (d.territoryId != null && !await exists("SELECT 1 AS hit FROM sales_areas WHERE id = @id::uuid AND \"businessUnitId\" = @unit::uuid AND kind::text = 'TERRITORY'", {'id': d.territoryId, 'unit': unit})) {
      throw SalesException("Select a territory of this office's business unit.");
    }
    if (d.basePointId != null) {
      final point = (await t('SELECT n."businessUnitId"::text AS unit, p."salesAreaId"::text AS area FROM sales_territory_nodes n LEFT JOIN sales_territory_nodes p ON p.id = n."parentId" WHERE n.id = @id::uuid', {'id': d.basePointId})).firstOrNull;
      if (point == null || point['unit'] != unit) throw SalesException("Select a base of this office's business unit.");
      if (d.territoryId != null && point['area'] != d.territoryId) throw SalesException('Select a base under the selected sub group.');
    }
    for (final (id, table, what) in [(d.salesPersonId, 'sales_persons', 'a sales representative'), (d.priceListId, 'price_lists', 'a price type'), (d.taxBracketId, 'tax_brackets', 'a tax bracket')]) {
      if (id != null && !await exists('SELECT 1 AS hit FROM $table WHERE id = @id::uuid AND "businessUnitId" = @unit::uuid', {'id': id, 'unit': unit})) {
        throw SalesException("Select $what of this office's business unit.");
      }
    }
    Future<void> place(int? district, String? thana, String where) async {
      if (district != null && !await exists('SELECT 1 AS hit FROM districts WHERE id = @id', {'id': district})) throw SalesException('$where: select a valid district.');
      if (thana != null && !await exists('SELECT 1 AS hit FROM thanas WHERE id = @id::uuid AND "districtId" = @district', {'id': thana, 'district': district})) {
        throw SalesException('$where: select a thana of the selected district.');
      }
    }

    await place(d.districtId, d.thanaId, 'Billing');
    for (final (i, s) in d.shipping.indexed) {
      await place(s.districtId, s.thanaId, 'Shipping row ${i + 1}');
      if (s.sectionId != null && !await exists("SELECT 1 AS hit FROM sales_areas WHERE id = @id::uuid AND \"businessUnitId\" = @unit::uuid AND kind::text = 'SECTION'", {'id': s.sectionId, 'unit': unit})) {
        throw SalesException('Shipping row ${i + 1}: select a section of this business unit.');
      }
    }
  }

  /// Updates kept rows in place (sales orders may point at them), adds new ones, drops removed ones.
  Future<void> _saveAddresses(Query t, String customerId, List<ShippingAddress> rows) async {
    final keep = [for (final r in rows) ?r.id];
    await t('DELETE FROM customer_addresses WHERE "customerId" = @id::uuid AND NOT (id::text = ANY(@keep::text[]))', {'id': customerId, 'keep': keep});
    // Defaults off first, so the one-default index never sees two at once.
    await t('UPDATE customer_addresses SET "isDefault" = false WHERE "customerId" = @id::uuid', {'id': customerId});
    for (final (i, r) in rows.indexed) {
      final p = {
        'customer': customerId,
        'row': r.id,
        'label': r.outlet.trim().isNotEmpty ? r.outlet.trim() : (r.code.trim().isNotEmpty ? r.code.trim() : 'Outlet ${i + 1}'),
        'address': r.address.trim(),
        'default': i == 0,
        'sort': i,
        'code': _t(r.code),
        'gps': _t(r.gps),
        'person': _t(r.contactPerson),
        'phone': _t(r.contactNo),
        'vat': _t(r.vatRegNo),
        'district': r.districtId,
        'thana': r.thanaId,
        'section': r.sectionId,
      };
      if (r.id != null) {
        final hit = await t('''
          UPDATE customer_addresses SET label = @label, address = @address, "isDefault" = @default, "sortOrder" = @sort, code = @code, gps = @gps, "contactPerson" = @person,
                 "contactNo" = @phone, "vatRegNo" = @vat, "districtId" = @district, "thanaId" = @thana::uuid, "sectionId" = @section::uuid, "updatedAt" = now()
           WHERE id = @row::uuid AND "customerId" = @customer::uuid RETURNING id''', p);
        if (hit.isEmpty) throw SalesException('A shipping address does not belong to this customer.');
      } else {
        await t('''
          INSERT INTO customer_addresses (id, "customerId", label, address, "isDefault", "sortOrder", code, gps, "contactPerson", "contactNo", "vatRegNo", "districtId", "thanaId", "sectionId", "updatedAt")
          VALUES (gen_random_uuid(), @customer::uuid, @label, @address, @default, @sort, @code, @gps, @person, @phone, @vat, @district, @thana::uuid, @section::uuid, now())''', p);
      }
    }
  }
}
