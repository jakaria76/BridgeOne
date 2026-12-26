import 'dart:math';
import 'dart:typed_data';

import '../core/cloudinary.dart';
import '../core/database.dart';
import '../hr/approvals.dart';
import 'outlet_geofence.dart';
import 'rtm_access.dart';

/// Outlet Setup could not be read or saved, with the message to show.
class OutletException implements Exception {
  OutletException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Approval Setup feature that decides new outlets.
const outletApprovalFeature = 'Outlet Setup Approval';

const maritalStatuses = ['Single', 'Married', 'Divorced', 'Widowed'];

/// The ERP's base lists; values already used on outlets are added to them.
const baseCategories = ['Grocery', 'Pharmacy', 'Confectionery', 'Cosmetics', 'Super shop', 'Tea stall', 'Hotel / Restaurant', 'Hardware', 'Other'];
const baseBusinessTypes = ['Retail', 'Wholesale', 'Retail & Wholesale'];

/// Kinds of "Other Document" an SR can attach.
const outletDocumentTypes = ['Trade License', 'NID', 'Agreement', 'Bank Document', 'Other'];

/// As the ERP's validateAttachment: up to 5 MB.
const maxAttachmentBytes = 5 * 1024 * 1024;

/// An outlet can have at most 20 files.
const maxAttachments = 20;

class District {
  const District(this.id, this.name, this.division);
  final int id;
  final String name;
  final String division;
}

class Thana {
  const Thana(this.id, this.districtId, this.name);
  final String id;
  final int districtId;
  final String name;
}

/// A node of Sales Setup (Base Point, Route or Market).
class AreaNode {
  const AreaNode({required this.id, required this.name, required this.code, required this.parentId});
  final String id;
  final String name;
  final String code;
  final String? parentId;
}

class Distributor {
  const Distributor(this.id, this.code, this.name);
  final String id;
  final String code;
  final String name;
  String get label => '$code · $name';
}

/// What the Create Outlet form offers.
class OutletForm {
  const OutletForm({
    required this.districts,
    required this.thanas,
    required this.categories,
    required this.businessTypes,
    required this.basePoints,
    required this.children,
    required this.approvalRequired,
    this.dayRoute,
  });
  final List<District> districts;
  final List<Thana> thanas;
  final List<String> categories;
  final List<String> businessTypes;

  /// The Base Points the employee may add outlets to.
  final List<AreaNode> basePoints;

  /// Routes under a Base Point and Markets under a Route, by parent id.
  final Map<String, List<AreaNode>> children;

  /// New outlets wait for Outlet Setup Approval.
  final bool approvalRequired;

  /// The employee's Route today in SR Calendar Setup: outlets are added only there, and the
  /// form starts on it (Base Point and Route fixed). Null when none is set.
  final AreaNode? dayRoute;

  /// The Base Point a node is under (itself for a Base Point).
  String? baseOf(String id) {
    final parent = <String, String>{for (final MapEntry(key: p, value: kids) in children.entries) for (final k in kids) k.id: p};
    final bases = {for (final b in basePoints) b.id};
    final seen = <String>{};
    for (String? at = id; at != null && seen.add(at); at = parent[at]) {
      if (bases.contains(at)) return at;
    }
    return null;
  }

  /// The division, district and thana of the form's lists that a place's names match (the
  /// phone's geocoder: "Dhaka Division", "Dhaka", "Gulshan"); null where nothing matches.
  ({String? division, int? districtId, String? thanaId}) matchPlace({String? division, String? district, List<String?> localities = const []}) {
    String norm(String? v) => (v ?? '').toLowerCase().replaceAll(RegExp(r'\b(division|district|zila|zilla|thana|upazila|city corporation|sadar)\b'), '').replaceAll(RegExp(r'[^a-z]'), '');
    final div = norm(division).isEmpty ? null : divisions.where((d) => norm(d) == norm(division)).firstOrNull;
    final names = [district, ...localities].map(norm).where((n) => n.isNotEmpty).toList();
    final dist = names.isEmpty ? null : districtsOf(div).where((d) => norm(d.name) == norm(district)).firstOrNull ?? districtsOf(div).where((d) => names.contains(norm(d.name))).firstOrNull;
    final local = [for (final l in localities) norm(l)].where((n) => n.isNotEmpty).toList();
    final thana = dist == null ? null : thanasOf(dist.id).where((t) => local.contains(norm(t.name))).firstOrNull;
    return (division: div ?? dist?.division, districtId: dist?.id, thanaId: thana?.id);
  }

  List<String> get divisions => {for (final d in districts) d.division}.toList()..sort();
  List<District> districtsOf(String? division) => [for (final d in districts) if (division == null || d.division == division) d];
  List<Thana> thanasOf(int? districtId) => [for (final t in thanas) if (t.districtId == districtId) t];
  List<AreaNode> under(String? id) => id == null ? const [] : children[id] ?? const [];
}

/// A file to attach: the outlet's picture or another document.
class OutletFile {
  const OutletFile({required this.kind, required this.name, required this.bytes, required this.mimeType});

  /// IMAGE or DOCUMENT.
  final String kind;
  final String name;
  final Uint8List bytes;
  final String mimeType;

  /// PDF, PNG, JPEG or WebP, by its first bytes (as the ERP checks); null for anything else.
  static String? sniff(Uint8List b) {
    bool starts(List<int> sig, [int at = 0]) => b.length >= at + sig.length && [for (var i = 0; i < sig.length; i++) b[at + i] == sig[i]].every((x) => x);
    if (starts([0x25, 0x50, 0x44, 0x46])) return 'application/pdf';
    if (starts([0x89, 0x50, 0x4E, 0x47])) return 'image/png';
    if (starts([0xFF, 0xD8, 0xFF])) return 'image/jpeg';
    if (starts([0x52, 0x49, 0x46, 0x46]) && starts([0x57, 0x45, 0x42, 0x50], 8)) return 'image/webp';
    return null;
  }

  /// Checks a picked file as the ERP does; throws [OutletException] with the reason.
  static OutletFile of({required String kind, required String name, required Uint8List bytes}) {
    if (bytes.isEmpty) throw OutletException('The selected file is empty.');
    if (bytes.length > maxAttachmentBytes) throw OutletException('Files must be 5 MB or smaller.');
    final type = sniff(bytes);
    if (type == null) throw OutletException('Only PDF, PNG, JPEG or WebP files are allowed.');
    if (kind == 'IMAGE' && !type.startsWith('image/')) throw OutletException('The outlet picture must be a PNG, JPEG or WebP picture.');
    final clean = name.replaceAll(RegExp(r'[\x00-\x1f\x7f"\\/]'), '_').trim();
    final named = clean.isEmpty ? 'attachment' : clean;
    return OutletFile(kind: kind, name: named.length > 255 ? named.substring(0, 255) : named, bytes: bytes, mimeType: type);
  }
}

/// The Create Outlet form's values.
class OutletInput {
  OutletInput({
    this.name = '',
    this.nameBn = '',
    this.partnerCode = '',
    this.creditLimit = '',
    this.category,
    this.businessType,
    this.districtId,
    this.thanaId,
    this.phone = '',
    this.ownerName = '',
    this.contactPerson = '',
    this.address = '',
    this.tradeLicense = '',
    this.nid = '',
    this.email = '',
    this.dateOfBirth,
    this.maritalStatus,
    this.latitude,
    this.longitude,
    this.locationAccuracy,
    this.distributorId,
    List<String>? areaNodeIds,
  }) : areaNodeIds = areaNodeIds ?? [];
  String name, nameBn, partnerCode, creditLimit, phone, ownerName, contactPerson, address, tradeLicense, nid, email;
  String? category, businessType, thanaId, maritalStatus, distributorId;
  int? districtId;
  DateTime? dateOfBirth;
  double? latitude, longitude;

  /// GPS accuracy (m) when the location was taken; it must be within [outletPinAccuracyM].
  double? locationAccuracy;

  /// Market (or Route / Base Point) of each area; the first is the main one.
  List<String> areaNodeIds;
}

/// An outlet in the list.
class OutletRow {
  const OutletRow({
    required this.id,
    required this.code,
    required this.name,
    required this.status,
    required this.createdAt,
    required this.distributor,
    required this.mine,
    this.nameBn,
    this.phone,
    this.ownerName,
    this.address,
    this.area,
    this.approvedBy,
    this.files = 0,
    this.latitude,
    this.longitude,
  });
  final String id;
  final String code;
  final String name;
  final String? nameBn;

  /// PENDING, APPROVED, REJECTED (or CANCELLED / COMPLETED).
  final String status;
  final DateTime createdAt;
  final String distributor;
  final String? phone;
  final String? ownerName;
  final String? address;

  /// "Bogura Sadar › Colony › Niscintopur".
  final String? area;
  final String? approvedBy;
  final int files;

  /// Where the outlet is; null when it was made without a location (bulk upload).
  final double? latitude;
  final double? longitude;

  /// Created by this login.
  final bool mine;
}

/// Where an outlet is served: Base Point › Route › Market.
class OutletArea {
  const OutletArea({required this.basePoint, this.route, this.market});
  final String basePoint;
  final String? route;
  final String? market;
  String get label => [basePoint, ?route, ?market].join(' › ');
}

/// A file of an outlet: its picture (IMAGE) or another document.
class OutletAttachment {
  const OutletAttachment({required this.id, required this.kind, required this.key, required this.name, required this.mimeType, required this.size});
  final String id;
  final String kind;
  final String key;
  final String name;
  final String mimeType;
  final int size;
  bool get isImage => kind == 'IMAGE';
}

/// An outlet as Outlet Details shows it.
class OutletDetails {
  const OutletDetails({
    required this.id,
    required this.code,
    required this.name,
    required this.distributor,
    required this.status,
    required this.active,
    required this.createdBy,
    required this.createdAt,
    this.nameBn,
    this.partnerCode,
    this.category,
    this.businessType,
    this.tradeLicense,
    this.ownerName,
    this.contactPerson,
    this.phone,
    this.ownerPhone,
    this.email,
    this.nid,
    this.dateOfBirth,
    this.maritalStatus,
    this.address,
    this.district,
    this.division,
    this.thana,
    this.latitude,
    this.longitude,
    this.creditLimit,
    this.channel,
    this.office,
    this.approvedBy,
    this.areas = const [],
    this.files = const [],
  });
  final String id, code, name, distributor, status, createdBy;
  final bool active;
  final DateTime createdAt;
  final String? nameBn, partnerCode, category, businessType, tradeLicense, ownerName, contactPerson, phone, ownerPhone, email, nid, maritalStatus, address;
  final String? district, division, thana, channel, office, approvedBy;
  final DateTime? dateOfBirth;
  final double? latitude, longitude, creditLimit;
  final List<OutletArea> areas;
  final List<OutletAttachment> files;

  /// The outlet's picture, if it has one (the newest).
  OutletAttachment? get picture => files.where((f) => f.isImage).lastOrNull;
  List<OutletAttachment> get documents => [for (final f in files) if (!f.isImage) f];
}

/// RTM › Outlet Setup, ported from the ERP's features/rtm/server/outlet.service.ts and
/// sr-scope.ts: an SR adds outlets in the Base Points they are placed on in Sales Setup
/// (with every Route and Market under them); the distributor is the one on the area's
/// Base Point; new outlets are numbered with the RTM "Outlet code prefix" and wait for
/// Outlet Setup Approval when the business unit's "Outlet Approval Required" is on.
/// The picture and documents are stored like the ERP's (Cloudinary, rtm_outlet_attachments).
class OutletApi {
  OutletApi(this.db, {required this.userId, required this.userName, this.store, this.now});
  final Database db;
  final String userId;
  final String userName;

  /// The time now; tests fix it.
  final DateTime? now;

  /// Today in Dhaka, as a date.
  DateTime get today {
    final l = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 6));
    return DateTime.utc(l.year, l.month, l.day);
  }

  /// The Route set for the employee on [day] in SR Calendar Setup, with every node under it
  /// (Markets …); null when none is set. That day Retail Order and new outlets keep to it.
  Future<({String id, String name, Set<String> nodes})?> dayRoute(Query q, Map<String, dynamic> self, DateTime day) async {
    final rows = await q('''
      WITH RECURSIVE t AS (
        SELECT n.id, n.name::text AS name FROM rtm_sr_calendar_days c JOIN sales_territory_nodes n ON n.id = c."routeNodeId"
         WHERE c."employeeId" = @id AND c.day = @day::date
        UNION
        SELECT s.id, NULL::text FROM sales_territory_nodes s JOIN t ON s."parentId" = t.id)
      SELECT id::text AS id, name FROM t''', {'id': self['id'], 'day': day});
    final top = rows.where((r) => r['name'] != null).firstOrNull;
    if (top == null) return null;
    return (id: top['id'] as String, name: top['name'] as String, nodes: {for (final r in rows) r['id'] as String});
  }

  /// Where files go; null when the app has no Cloudinary settings.
  final CloudinaryStore? store;

  late final _access = RtmAccess(db, userId);

  String get _by => userName.length > 150 ? userName.substring(0, 150) : userName;

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DbException catch (e) {
      throw OutletException(e.message);
    } on CloudinaryException catch (e) {
      throw OutletException('The file could not be uploaded: ${e.message}');
    }
  }

  Future<Map<String, dynamic>> selfRecord(Query q) async {
    final self = (await q('''
      SELECT e.id, e."employeeCode", e.name, e.designation, e."isActive", e."officeId", o."businessUnitId"
        FROM employees e JOIN offices o ON o.id = e."officeId" WHERE e."userId" = @user ORDER BY e."isActive" DESC LIMIT 1''', {'user': userId})).firstOrNull;
    if (self == null) throw OutletException('No employee record is linked to your account. Ask HR to link your login to your employee record.');
    return self;
  }

  /// Whether [designation] is an SR's (SR, Sr., Senior SR, Sales Representative …), as the ERP.
  static bool isSrDesignation(String? designation) => _srDesignation.hasMatch(designation?.trim() ?? '');

  static final _srDesignation = RegExp(r'^(?:(?:senior|junior|sr\.|jr\.)\s+)?(?:s\.?r\.?|sales rep(?:resentative)?)$', caseSensitive: false);

  /// The business unit's Sales Setup and the nodes the employee may use (null = not limited).
  ///
  /// Everyone placed in Sales Setup (Employee List) sees only what is under their places, not
  /// only SRs: a place on or under a Base Point gives that Base Point and everything under it,
  /// a place above it (a TSM on a Territory, a DSM on a Division, the National head) every Base
  /// Point under that place. Not placed: an SR sees nothing, anyone else (office staff,
  /// management) is not limited. The ERP's srAreaScope left managers above the Base Point
  /// unlimited, so a TSM saw every Base Point of the business unit.
  Future<({List<Map<String, dynamic>> nodes, Set<String>? allowed, Set<String> bases})> areaScope(Query q, Map<String, dynamic> self) async {
    final unit = self['businessUnitId'];
    final nodes = await q('''
      SELECT n.id, n.name, n.code, n."parentId", n."officeId", l.code AS "layerCode", l.name AS "layerName"
        FROM sales_territory_nodes n JOIN sales_territory_layers l ON l.id = n."layerId"
       WHERE n."businessUnitId" = @unit AND n."isActive" ORDER BY n.name''', {'unit': unit});
    final byId = {for (final n in nodes) n['id'] as String: n};
    bool isBase(Map<String, dynamic> n) => (n['layerCode'] as String).toUpperCase() == 'BP' || (n['layerName'] as String).trim().toLowerCase() == 'base point';
    Map<String, dynamic>? baseOf(String id) {
      final seen = <String>{};
      for (var n = byId[id]; n != null && seen.add(n['id'] as String); n = n['parentId'] == null ? null : byId[n['parentId']]) {
        if (isBase(n)) return n;
      }
      return null;
    }

    final allBases = {for (final n in nodes) if (isBase(n)) n['id'] as String};
    // Places in this business unit's active Sales Setup.
    final assigned = [
      for (final a in await q('SELECT "nodeId" FROM sales_territory_employees WHERE "employeeId" = @id', {'id': self['id']}))
        if (byId.containsKey(a['nodeId'])) a['nodeId'] as String,
    ];
    final isSr = _srDesignation.hasMatch((self['designation'] as String?)?.trim() ?? '');
    if (assigned.isEmpty && !isSr) return (nodes: nodes, allowed: null, bases: allBases);
    final bases = {for (final id in assigned) ?baseOf(id)?['id'] as String?};
    // Placed above the Base Point layer: every Base Point under the place.
    final children = <String, List<String>>{};
    for (final n in nodes) {
      if (n['parentId'] != null) (children[n['parentId'] as String] ??= []).add(n['id'] as String);
    }
    final stack = [for (final id in assigned) if (baseOf(id) == null) id];
    final seen = <String>{};
    while (stack.isNotEmpty) {
      final id = stack.removeLast();
      if (!seen.add(id)) continue;
      final n = byId[id];
      if (n == null) continue;
      if (isBase(n)) {
        bases.add(id);
      } else {
        stack.addAll(children[id] ?? const []);
      }
    }
    if (self['isActive'] != true) return (nodes: nodes, allowed: <String>{}, bases: <String>{});
    final allowed = {for (final n in nodes) if (baseOf(n['id'] as String) case final b? when bases.contains(b['id'])) n['id'] as String};
    return (nodes: nodes, allowed: allowed, bases: bases);
  }

  Future<bool> _approvalRequired(Query q, Object? unit) async {
    final row = (await q('''SELECT value FROM rtm_settings WHERE "businessUnitId" = @unit AND key = 'feature.outletApprovalRequired' ''', {'unit': unit})).firstOrNull;
    return row == null ? true : row['value'] == 'true';
  }

  /// The form's lists.
  Future<OutletForm> form() => _guard(() async {
        await _access.need(RtmPage.outlet, 'create');
        final q = db.query;
        final self = await selfRecord(q);
        final scope = await areaScope(q, self);
        final used = await q('''SELECT DISTINCT category, "businessType" FROM rtm_outlets WHERE "businessUnitId" = @unit LIMIT 500''', {'unit': self['businessUnitId']});
        List<String> values(String key, List<String> base) => {...base, for (final u in used) if (u[key] is String && (u[key] as String).isNotEmpty) u[key] as String}.toList()..sort();
        AreaNode node(Map<String, dynamic> n) => AreaNode(id: n['id'] as String, name: n['name'] as String, code: n['code'] as String, parentId: n['parentId'] as String?);
        final children = <String, List<AreaNode>>{};
        for (final n in scope.nodes) {
          if (n['parentId'] != null && !scope.bases.contains(n['id']) && (scope.allowed == null || scope.allowed!.contains(n['id']))) (children[n['parentId'] as String] ??= []).add(node(n));
        }
        // Today's Route (SR Calendar Setup): only it, its Markets, and the way down to it.
        final route = await dayRoute(q, self, today);
        var bases = [for (final n in scope.nodes) if (scope.bases.contains(n['id'])) node(n)];
        AreaNode? routeNode;
        if (route != null) {
          final byId = {for (final n in scope.nodes) n['id'] as String: n};
          final keep = {...route.nodes};
          for (var at = byId[route.id]?['parentId'] as String?; at != null; at = byId[at]?['parentId'] as String?) {
            if (!keep.add(at)) break;
          }
          routeNode = byId[route.id] == null ? null : node(byId[route.id]!);
          if (routeNode != null) {
            bases = [for (final b in bases) if (keep.contains(b.id)) b];
            for (final k in children.keys.toList()) {
              if (!keep.contains(k)) {
                children.remove(k);
              } else {
                children[k] = [for (final c in children[k]!) if (keep.contains(c.id)) c];
              }
            }
          }
        }
        return OutletForm(
          dayRoute: routeNode,
          districts: [for (final d in await q('SELECT id, name, division FROM districts ORDER BY name')) District(d['id'] as int, d['name'] as String, d['division'] as String)],
          thanas: [for (final t in await q('SELECT id, "districtId", name FROM thanas ORDER BY name')) Thana(t['id'] as String, t['districtId'] as int, t['name'] as String)],
          categories: values('category', baseCategories),
          businessTypes: values('businessType', baseBusinessTypes),
          basePoints: bases,
          children: children,
          approvalRequired: await _approvalRequired(q, self['businessUnitId']),
        );
      });

  /// The distributors serving an area: those on the nearest Base Point (or node above) that has any.
  Future<List<Distributor>> distributorsFor(String nodeId) => _guard(() async {
        final self = await selfRecord(db.query);
        return _distributorsFor(db.query, self['businessUnitId'], nodeId);
      });

  Future<List<Distributor>> _distributorsFor(Query q, Object? unit, String nodeId) async {
    final path = await q('''
      WITH RECURSIVE up AS (
        SELECT id, "parentId", 0 AS depth FROM sales_territory_nodes WHERE id = @node AND "businessUnitId" = @unit
        UNION ALL SELECT n.id, n."parentId", up.depth + 1 FROM sales_territory_nodes n JOIN up ON n.id = up."parentId" WHERE up.depth < 20)
      SELECT c.id, c.code, c.name, up.depth FROM up JOIN customers c ON c."basePointId" = up.id
       WHERE c."businessUnitId" = @unit AND c."isActive" AND (c."customerType"::text = 'DISTRIBUTOR' OR c."isDistributor")
       ORDER BY up.depth, c.name''', {'node': nodeId, 'unit': unit});
    if (path.isEmpty) return const [];
    final nearest = path.first['depth'];
    return [for (final c in path) if (c['depth'] == nearest) Distributor(c['id'] as String, c['code'] as String, c['name'] as String)];
  }

  /// Outlets in the employee's area and those they created, newest first.
  /// The outlets of today's Route (SR Calendar Setup), and its name; every outlet of [list]
  /// when no Route is set for today.
  Future<({List<OutletRow> rows, String? route})> listToday() => _guard(() async {
        final rows = await list();
        final q = db.query;
        final route = await dayRoute(q, await selfRecord(q), today);
        if (route == null) return (rows: rows, route: null);
        final on = {
          for (final r in await q('SELECT DISTINCT "outletId"::text AS id FROM rtm_outlet_areas WHERE "nodeId"::text = ANY(@nodes::text[])', {'nodes': route.nodes.toList()})) r['id'] as String,
        };
        return (rows: [for (final r in rows) if (on.contains(r.id)) r], route: route.name);
      });

  Future<List<OutletRow>> list() => _guard(() async {
        await _access.need(RtmPage.outlet, 'view');
        final q = db.query;
        final self = await selfRecord(q);
        final scope = await areaScope(q, self);
        final byId = {for (final n in scope.nodes) n['id'] as String: n};
        String? pathOf(String? id) {
          final names = <String>[];
          for (var n = id == null ? null : byId[id]; n != null && names.length < 3; n = n['parentId'] == null ? null : byId[n['parentId']]) {
            names.insert(0, n['name'] as String);
            if (scope.bases.contains(n['id'])) break;
          }
          return names.isEmpty ? null : names.join(' › ');
        }

        final rows = await q('''
          SELECT o.id, o.code, o.name, o."nameBn", o."approvalStatus"::text AS status, o."createdAt", o.phone, o."ownerName", o.address, o."approvedBy", o."createdBy", o.latitude::float8 AS latitude, o.longitude::float8 AS longitude,
                 c.code || ' · ' || c.name AS distributor,
                 (SELECT a."nodeId" FROM rtm_outlet_areas a WHERE a."outletId" = o.id ORDER BY a."lineNo" LIMIT 1) AS "mainNode",
                 (SELECT count(*)::int FROM rtm_outlet_attachments f WHERE f."outletId" = o.id) AS files
            FROM rtm_outlets o JOIN customers c ON c.id = o."distributorId"
           WHERE o."businessUnitId" = @unit
             AND (o."createdBy" = @by OR @all OR EXISTS (SELECT 1 FROM rtm_outlet_areas a WHERE a."outletId" = o.id AND a."nodeId"::text = ANY(@nodes::text[])))
           ORDER BY o."createdAt" DESC LIMIT 500''', {'unit': self['businessUnitId'], 'by': _by, 'all': scope.allowed == null, 'nodes': (scope.allowed ?? const <String>{}).toList()});
        return [
          for (final r in rows)
            OutletRow(
              id: r['id'] as String,
              code: r['code'] as String,
              name: r['name'] as String,
              nameBn: r['nameBn'] as String?,
              status: r['status'] as String,
              createdAt: r['createdAt'] as DateTime,
              distributor: r['distributor'] as String,
              phone: r['phone'] as String?,
              ownerName: r['ownerName'] as String?,
              address: r['address'] as String?,
              area: pathOf(r['mainNode'] as String?),
              approvedBy: r['approvedBy'] as String?,
              files: r['files'] as int? ?? 0,
              latitude: r['latitude'] as double?,
              longitude: r['longitude'] as double?,
              mine: r['createdBy'] == _by,
            ),
        ];
      });

  static final _phone = RegExp(r'^[0-9+\-\s()]{6,30}$');
  static final _email = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

  /// An outlet needs a Route (or a Market under it), not a Base Point alone.
  static const routeRequired = 'Select the Route of the outlet. A Base Point alone is not enough.';

  /// Checks the form as the ERP's outletFormSchema; returns the first problem or null.
  static String? problemOf(OutletInput i) {
    if (i.phone.trim().isEmpty) return 'Enter the contact number.';
    if (!_phone.hasMatch(i.phone.trim())) return 'Enter a valid contact number.';
    if (i.name.trim().isEmpty) return 'Enter the outlet name.';
    if (i.name.trim().length > 150 || i.nameBn.trim().length > 150) return 'The outlet name can be at most 150 characters.';
    if (i.partnerCode.trim().length > 30) return 'The partner code can be at most 30 characters.';
    final limit = i.creditLimit.trim();
    if (limit.isNotEmpty && ((double.tryParse(limit) ?? -1) < 0)) return 'Enter the credit limit as a number, 0 or more.';
    if (i.ownerName.trim().isEmpty) return 'Enter the owner name.';
    if (i.contactPerson.trim().isEmpty) return 'Enter the contact person.';
    if (i.ownerName.trim().length > 150 || i.contactPerson.trim().length > 150) return 'Names can be at most 150 characters.';
    if (i.address.trim().length > 300) return 'The address can be at most 300 characters.';
    if (i.tradeLicense.trim().length > 60) return 'The trade license can be at most 60 characters.';
    if (i.nid.trim().isNotEmpty && !RegExp(r'^\d{10,17}$').hasMatch(i.nid.trim())) return 'An NID has 10, 13 or 17 digits.';
    if (i.email.trim().isNotEmpty && (!_email.hasMatch(i.email.trim()) || i.email.trim().length > 150)) return 'Enter a valid email address.';
    if (i.thanaId != null && i.districtId == null) return 'Select the district.';
    if (i.latitude == null || i.longitude == null) return 'Stand at the outlet and take its location.';
    if (i.locationAccuracy == null) return 'Refresh the location at the outlet.';
    if (i.locationAccuracy! > outletPinAccuracyM) {
      return 'Your GPS is ±${i.locationAccuracy!.round()} m. Refresh the location at the outlet until it is within $outletPinAccuracyM m.';
    }
    if (i.areaNodeIds.isEmpty) return "Select the outlet's Base Point, Route and Market.";
    if (i.areaNodeIds.toSet().length != i.areaNodeIds.length) return 'The same area is added twice.';
    if (i.areaNodeIds.length > 20) return 'An outlet can have at most 20 areas.';
    return null;
  }

  String? _text(String v, [int max = 300]) {
    final t = v.trim();
    return t.isEmpty ? null : (t.length > max ? t.substring(0, max) : t);
  }

  static String _uuid() {
    final r = Random.secure();
    final b = List<int>.generate(16, (_) => r.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  /// Creates the outlet (waiting for approval when the business unit asks for it) with its
  /// files, and returns its code.
  Future<String> create(OutletInput input, {List<OutletFile> files = const []}) => _guard(() async {
        await _access.need(RtmPage.outlet, 'create');
        final problem = problemOf(input);
        if (problem != null) throw OutletException(problem);
        if (files.length > maxAttachments) throw OutletException('An outlet can have at most $maxAttachments files.');
        if (files.isNotEmpty && store == null) throw OutletException('File upload is not set up in this app. Save without files, or ask the administrator.');
        final q = db.query;
        final self = await selfRecord(q);
        if (self['isActive'] != true) throw OutletException('Your employment record is inactive. Contact HR.');
        final unit = self['businessUnitId'];
        final scope = await areaScope(q, self);
        final known = {for (final n in scope.nodes) n['id']};
        for (final id in input.areaNodeIds) {
          if (!known.contains(id)) throw OutletException("Some areas are not in this business unit's sales base.");
          if (scope.allowed != null && !scope.allowed!.contains(id)) throw OutletException('You can only add outlets in your own Base Points.');
        }
        // A Route is required: an outlet on a Base Point alone is on no SR's route.
        if (input.areaNodeIds.any(scope.bases.contains)) throw OutletException(routeRequired);
        // Today's Route (SR Calendar Setup): new outlets go only there.
        final route = await dayRoute(q, self, today);
        if (route != null && input.areaNodeIds.any((id) => !route.nodes.contains(id))) {
          throw OutletException('You can add outlets only on your route today: ${route.name} (SR Calendar Setup).');
        }

        // The distributor of the main area's Base Point, or the one picked among several.
        final serving = await _distributorsFor(q, unit, input.areaNodeIds.first);
        final String distributorId;
        if (input.distributorId != null) {
          if (!serving.any((d) => d.id == input.distributorId)) throw OutletException("Select a distributor of the outlet's Base Point.");
          distributorId = input.distributorId!;
        } else if (serving.length == 1) {
          distributorId = serving.single.id;
        } else if (serving.isEmpty) {
          throw OutletException('No distributor is set for this Base Point. Ask the administrator to set it on the distributor\'s Customer Profile.');
        } else {
          throw OutletException('This Base Point has ${serving.length} distributors (${serving.map((d) => d.name).join(', ')}). Select the distributor.');
        }

        if (input.thanaId != null) {
          final thana = (await q('SELECT "districtId" FROM thanas WHERE id = @id', {'id': input.thanaId})).firstOrNull;
          if (thana == null) throw OutletException('Unknown thana / upazila.');
          if (thana['districtId'] != input.districtId) throw OutletException('The thana / upazila is in another district.');
        }
        final partner = _text(input.partnerCode, 30);
        final prefixRow = (await q('''SELECT value FROM rtm_settings WHERE "businessUnitId" = @unit AND key = 'outletCodePrefix' ''', {'unit': unit})).firstOrNull;
        final prefix = prefixRow?['value'] as String? ?? 'OUT-';
        final approval = await _approvalRequired(q, unit);

        // Files first, under the outlet's id, so the outlet is never saved with missing files.
        final id = _uuid();
        final stored = <({OutletFile file, String key})>[];
        for (final f in files) {
          final key = 'rtm-outlets/$id/${_uuid()}';
          await store!.put(key, f.bytes);
          stored.add((file: f, key: key));
        }

        final code = await db.inTransaction((t) async {
          await t('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@key))', {'key': 'rtm-outlet-code:$unit'});
          if (partner != null) {
            final clash = (await t('SELECT code FROM rtm_outlets WHERE "businessUnitId" = @unit AND "partnerCode" = @partner LIMIT 1', {'unit': unit, 'partner': partner})).firstOrNull;
            if (clash != null) throw OutletException('Partner code $partner is already used by outlet ${clash['code']}.');
          }
          var n = ((await t('SELECT count(*)::int AS n FROM rtm_outlets WHERE "businessUnitId" = @unit', {'unit': unit})).first['n'] as int) + 1;
          String code;
          while (true) {
            code = '$prefix${n.toString().padLeft(5, '0')}';
            if ((await t('SELECT 1 AS taken FROM rtm_outlets WHERE "businessUnitId" = @unit AND code = @code', {'unit': unit, 'code': code})).isEmpty) break;
            n++;
          }
          await t('''
            INSERT INTO rtm_outlets (id, "businessUnitId", code, name, "nameBn", "partnerCode", "creditLimit", category, "businessType", "districtId", "thanaId",
                                     phone, "ownerName", "contactPerson", address, "tradeLicense", nid, email, "dateOfBirth", "maritalStatus",
                                     latitude, longitude, "distributorId", "isActive", "approvalStatus", "approvedBy", "createdBy", "updatedAt")
            VALUES (@id::uuid, @unit, @code, @name, @nameBn, @partner, @limit, @category, @businessType, @district, @thana,
                    @phone, @owner, @contact, @address, @license, @nid, @email, @dob, @marital,
                    @lat, @lng, @distributor, true, @status::"RtmDocStatus", @approvedBy, @by, now())''', {
            'id': id,
            'unit': unit,
            'code': code,
            'name': _text(input.name, 150),
            'nameBn': _text(input.nameBn, 150),
            'partner': partner,
            'limit': double.tryParse(input.creditLimit.trim()),
            'category': _text(input.category ?? '', 60),
            'businessType': _text(input.businessType ?? '', 60),
            'district': input.districtId,
            'thana': input.thanaId,
            'phone': _text(input.phone, 30),
            'owner': _text(input.ownerName, 150),
            'contact': _text(input.contactPerson, 150),
            'address': _text(input.address),
            'license': _text(input.tradeLicense, 60),
            'nid': _text(input.nid, 30),
            'email': _text(input.email, 150),
            'dob': input.dateOfBirth == null ? null : DateTime.utc(input.dateOfBirth!.year, input.dateOfBirth!.month, input.dateOfBirth!.day),
            'marital': input.maritalStatus,
            'lat': input.latitude == null ? null : double.parse(input.latitude!.toStringAsFixed(7)),
            'lng': input.longitude == null ? null : double.parse(input.longitude!.toStringAsFixed(7)),
            'distributor': distributorId,
            'status': approval ? 'PENDING' : 'APPROVED',
            'approvedBy': approval ? null : 'Auto (no approval required)',
            'by': _by,
          });
          for (final (i, node) in input.areaNodeIds.indexed) {
            await t('INSERT INTO rtm_outlet_areas (id, "outletId", "nodeId", "lineNo") VALUES (gen_random_uuid(), @outlet::uuid, @node, @line)', {'outlet': id, 'node': node, 'line': i + 1});
          }
          for (final s in stored) {
            await t('''
              INSERT INTO rtm_outlet_attachments (id, "outletId", kind, "storageKey", "originalName", "mimeType", size)
              VALUES (gen_random_uuid(), @outlet::uuid, @kind, @key, @name, @mime, @size)''', {'outlet': id, 'kind': s.file.kind, 'key': s.key, 'name': s.file.name, 'mime': s.file.mimeType, 'size': s.file.bytes.length});
          }
          return code;
        });
        if (approval) {
          await notifyUsers(q, await firstApprovers(q, outletApprovalFeature, businessUnitId: unit, applicantUserId: userId, withSuper: false),
              kind: 'rtm', title: 'Outlet to approve', body: '$code · ${input.name.trim()} by ${self['name']} (${self['employeeCode']}).', link: '/rtm/outlet-setup');
        }
        return code;
      });

  /// Everything Outlet Details shows, for an outlet in the employee's area or made by them.
  Future<OutletDetails> details(String outletId) => _guard(() async {
        await _access.need(RtmPage.outlet, 'view', or: [RtmPage.order]);
        final q = db.query;
        final self = await selfRecord(q);
        final scope = await areaScope(q, self);
        final o = (await q('''
          SELECT o.id, o.code, o.name, o."nameBn", o."partnerCode", o.category, o."businessType", o."tradeLicense", o."ownerName", o."contactPerson",
                 o.phone, o."ownerPhone", o.email, o.nid, o."dateOfBirth", o."maritalStatus", o.address,
                 o.latitude::float8 AS latitude, o.longitude::float8 AS longitude, o."creditLimit"::float8 AS "creditLimit",
                 o."approvalStatus"::text AS status, o."approvedBy", o."isActive", o."createdBy", o."createdAt",
                 d.name AS district, d.division, t.name AS thana, ch.name AS channel,
                 c.code || ' · ' || c.name AS distributor, off.name AS office
            FROM rtm_outlets o JOIN customers c ON c.id = o."distributorId"
            LEFT JOIN offices off ON off.id = c."officeId"
            LEFT JOIN districts d ON d.id = o."districtId"
            LEFT JOIN thanas t ON t.id = o."thanaId"
            LEFT JOIN rtm_channels ch ON ch.id = o."channelId"
           WHERE o.id = @id AND o."businessUnitId" = @unit
             AND (o."createdBy" = @by OR @all OR EXISTS (SELECT 1 FROM rtm_outlet_areas a WHERE a."outletId" = o.id AND a."nodeId"::text = ANY(@nodes::text[])))''', {
          'id': outletId,
          'unit': self['businessUnitId'],
          'by': _by,
          'all': scope.allowed == null,
          'nodes': (scope.allowed ?? const <String>{}).toList(),
        })).firstOrNull;
        if (o == null) throw OutletException('Outlet not found in your area.');

        // The areas as Base Point › Route › Market (the first is the main one).
        final byId = {for (final n in scope.nodes) n['id'] as String: n};
        bool isBase(Map<String, dynamic> n) => scope.bases.contains(n['id']) || (n['layerCode'] as String).toUpperCase() == 'BP';
        final areas = <OutletArea>[];
        for (final a in await q('SELECT "nodeId" FROM rtm_outlet_areas WHERE "outletId" = @id ORDER BY "lineNo"', {'id': outletId})) {
          final chain = <Map<String, dynamic>>[];
          for (var n = byId[a['nodeId']]; n != null; n = n['parentId'] == null ? null : byId[n['parentId']]) {
            chain.insert(0, n);
            if (isBase(n)) break;
          }
          if (chain.isEmpty) continue;
          String? named(int i) => i < chain.length ? chain[i]['name'] as String : null;
          areas.add(OutletArea(basePoint: named(0)!, route: named(1), market: named(2)));
        }
        return OutletDetails(
          id: o['id'] as String,
          code: o['code'] as String,
          name: o['name'] as String,
          nameBn: o['nameBn'] as String?,
          partnerCode: o['partnerCode'] as String?,
          category: o['category'] as String?,
          businessType: o['businessType'] as String?,
          tradeLicense: o['tradeLicense'] as String?,
          ownerName: o['ownerName'] as String?,
          contactPerson: o['contactPerson'] as String?,
          phone: o['phone'] as String?,
          ownerPhone: o['ownerPhone'] as String?,
          email: o['email'] as String?,
          nid: o['nid'] as String?,
          dateOfBirth: o['dateOfBirth'] as DateTime?,
          maritalStatus: o['maritalStatus'] as String?,
          address: o['address'] as String?,
          district: o['district'] as String?,
          division: o['division'] as String?,
          thana: o['thana'] as String?,
          latitude: o['latitude'] as double?,
          longitude: o['longitude'] as double?,
          creditLimit: o['creditLimit'] as double?,
          channel: o['channel'] as String?,
          distributor: o['distributor'] as String,
          office: o['office'] as String?,
          status: o['status'] as String,
          approvedBy: o['approvedBy'] as String?,
          active: o['isActive'] == true,
          createdBy: o['createdBy'] as String,
          createdAt: o['createdAt'] as DateTime,
          areas: areas,
          files: [
            for (final f in await q('SELECT id, kind, "storageKey", "originalName", "mimeType", size FROM rtm_outlet_attachments WHERE "outletId" = @id ORDER BY "createdAt"', {'id': outletId}))
              OutletAttachment(id: f['id'] as String, kind: f['kind'] as String, key: f['storageKey'] as String, name: f['originalName'] as String, mimeType: f['mimeType'] as String, size: f['size'] as int),
          ],
        );
      });

  /// The bytes of an outlet file (its picture), or null when it cannot be read.
  Future<Uint8List?> fileBytes(OutletAttachment f) async {
    try {
      return await store?.get(f.key);
    } catch (_) {
      return null;
    }
  }

  /// Saves the location of an outlet that has none (made in the ERP or by bulk upload),
  /// taken at the outlet. A saved location is never moved from the app.
  Future<void> setLocation(String outletId, ({double lat, double lng, double accuracy}) at) => _guard(() async {
        await _access.need(RtmPage.outlet, 'edit');
        if (at.accuracy > outletPinAccuracyM) {
          throw OutletException('Your GPS is ±${at.accuracy.round()} m. Try again at the outlet until it is within $outletPinAccuracyM m.');
        }
        final q = db.query;
        final self = await selfRecord(q);
        final scope = await areaScope(q, self);
        final done = await q('''
          UPDATE rtm_outlets o SET latitude = @lat, longitude = @lng, "updatedAt" = now()
           WHERE o.id = @id AND o."businessUnitId" = @unit AND o.latitude IS NULL AND o.longitude IS NULL
             AND (o."createdBy" = @by OR @all OR EXISTS (SELECT 1 FROM rtm_outlet_areas a WHERE a."outletId" = o.id AND a."nodeId"::text = ANY(@nodes::text[])))
          RETURNING o.id''', {
          'id': outletId,
          'unit': self['businessUnitId'],
          'lat': double.parse(at.lat.toStringAsFixed(7)),
          'lng': double.parse(at.lng.toStringAsFixed(7)),
          'by': _by,
          'all': scope.allowed == null,
          'nodes': (scope.allowed ?? const <String>{}).toList(),
        });
        if (done.isEmpty) throw OutletException('This outlet already has a location, or it is not in your area.');
      });

  /// Sends a rejected outlet for approval again (as the ERP's resubmitOutlet).
  Future<void> resubmit(String outletId) => _guard(() async {
        await _access.need(RtmPage.outlet, 'edit');
        final self = await selfRecord(db.query);
        final done = await db.query('''
          UPDATE rtm_outlets SET "approvalStatus" = 'PENDING'::"RtmDocStatus", "approvedBy" = NULL, "updatedAt" = now()
           WHERE id = @id AND "businessUnitId" = @unit AND "approvalStatus"::text = 'REJECTED' AND "createdBy" = @by RETURNING code, name''', {'id': outletId, 'unit': self['businessUnitId'], 'by': _by});
        if (done.isEmpty) throw OutletException('Only a rejected outlet you created can be sent for approval again.');
        await db.query('DELETE FROM document_approvals WHERE feature = @feature AND "documentId" = @id', {'feature': outletApprovalFeature, 'id': outletId});
        await notifyUsers(db.query, await firstApprovers(db.query, outletApprovalFeature, businessUnitId: self['businessUnitId'], applicantUserId: userId, withSuper: false),
            kind: 'rtm', title: 'Outlet to approve', body: '${done.first['code']} · ${done.first['name']} was sent again by ${self['name']}.', link: '/rtm/outlet-setup');
      });
}
