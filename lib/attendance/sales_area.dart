import 'dart:convert';
import 'dart:math' as math;

import '../core/database.dart';

/// A circle on the map: a centre and the radius (m) around it.
class AreaCircle {
  const AreaCircle(this.lat, this.lng, this.radiusM);
  final double lat, lng;
  final double radiusM;

  /// Metres from (lat, lng) to the centre.
  double distanceTo(double lat, double lng) => meters(this.lat, this.lng, lat, lng);

  bool contains(double lat, double lng) => distanceTo(lat, lng) <= radiusM;

  @override
  String toString() => 'AreaCircle($lat, $lng, ${radiusM.round()} m)';
}

/// Great-circle distance in metres.
double meters(double lat1, double lng1, double lat2, double lng2) {
  double rad(double d) => d * math.pi / 180;
  final h = math.pow(math.sin(rad(lat2 - lat1) / 2), 2) + math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(rad(lng2 - lng1) / 2), 2);
  return 6371000 * 2 * math.asin(math.min(1, math.sqrt(h)));
}

/// The smallest-ish circle around [circles]: the centre of their bounding box, and a radius
/// reaching the far edge of each. Null when there are none.
AreaCircle? enclose(Iterable<AreaCircle> circles) {
  final list = circles.toList();
  if (list.isEmpty) return null;
  if (list.length == 1) return list.first;
  double south = 90, north = -90, west = 180, east = -180;
  for (final c in list) {
    final dLat = c.radiusM / 111320;
    final dLng = c.radiusM / (111320 * math.cos(c.lat * math.pi / 180));
    south = math.min(south, c.lat - dLat);
    north = math.max(north, c.lat + dLat);
    west = math.min(west, c.lng - dLng);
    east = math.max(east, c.lng + dLng);
  }
  final lat = (south + north) / 2, lng = (west + east) / 2;
  final r = list.map((c) => meters(lat, lng, c.lat, c.lng) + c.radiusM).reduce(math.max);
  return AreaCircle(lat, lng, (r / 100).ceil() * 100.0);
}

/// Bangladesh's districts and upazilas (thanas), each as the circle covering its boundary.
/// From geoBoundaries (CC BY 4.0), in assets/geo/bd_areas.json.
class BdPlaces {
  BdPlaces.fromJson(Map<String, dynamic> j)
      : districts = [
          for (final d in j['districts'] as List) (name: d[0] as String, circle: AreaCircle((d[1] as num).toDouble(), (d[2] as num).toDouble(), (d[3] as num).toDouble())),
        ],
        upazilas = [
          for (final u in j['upazilas'] as List)
            (name: u[0] as String, district: u[1] as String, circle: AreaCircle((u[2] as num).toDouble(), (u[3] as num).toDouble(), (u[4] as num).toDouble())),
        ] {
    for (final d in districts) {
      _districtByKey[placeKey(d.name)] = d;
    }
    for (final u in upazilas) {
      (_upazilasByKey[placeKey(u.name)] ??= []).add(u);
    }
  }

  final List<({String name, AreaCircle circle})> districts;
  final List<({String name, String district, AreaCircle circle})> upazilas;
  final _districtByKey = <String, ({String name, AreaCircle circle})>{};
  final _upazilasByKey = <String, List<({String name, String district, AreaCircle circle})>>{};

  static Future<BdPlaces>? _loading;

  /// The asset's path in the app.
  static const asset = 'assets/geo/bd_areas.json';

  /// Read once, with [read] giving the asset's text.
  static Future<BdPlaces> load(Future<String> Function() read) => _loading ??= read().then((s) => BdPlaces.fromJson(jsonDecode(s) as Map<String, dynamic>));

  /// The district named [name] (old or new spelling), if any.
  ({String name, AreaCircle circle})? district(String name) => _byKey(_districtByKey, placeKey(name));

  /// Upazilas named [name], in [within] districts when that is given and not empty.
  List<({String name, String district, AreaCircle circle})> upazila(String name, [Set<String> within = const {}]) {
    final key = placeKey(name);
    if (key.length < 3) return const [];
    var found = _upazilasByKey[key] ?? const [];
    if (found.isEmpty) {
      final near = _byKey(_upazilasByKey, key);
      found = near ?? const [];
    }
    return within.isEmpty ? found : found.where((u) => within.contains(u.district)).toList();
  }

  /// The upazila nearest to (lat, lng), for naming a centre.
  String nearestName(double lat, double lng) {
    final u = upazilas.reduce((a, b) => a.circle.distanceTo(lat, lng) <= b.circle.distanceTo(lat, lng) ? a : b);
    return u.name == u.district || u.name.contains(u.district) ? u.name : '${u.name}, ${u.district}';
  }

  /// Exact key, or one a letter or two away (spellings vary: Ullapara / Ullah Para).
  static T? _byKey<T>(Map<String, T> map, String key) {
    if (key.length < 3) return null;
    final exact = map[key];
    if (exact != null) return exact;
    if (key.length < 6) return null;
    final most = key.length >= 9 ? 2 : 1;
    T? best;
    var bestCost = most + 1;
    for (final e in map.entries) {
      if ((e.key.length - key.length).abs() > most) continue;
      final cost = _distance(e.key, key, most);
      if (cost < bestCost) {
        best = e.value;
        bestCost = cost;
      }
    }
    return best;
  }

  /// Levenshtein distance, stopping once above [most].
  static int _distance(String a, String b, int most) {
    var prev = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
      var rowMin = i;
      for (var j = 1; j <= b.length; j++) {
        cur[j] = math.min(math.min(cur[j - 1] + 1, prev[j] + 1), prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1));
        rowMin = math.min(rowMin, cur[j]);
      }
      if (rowMin > most) return most + 1;
      prev = cur;
    }
    return prev[b.length];
  }
}

/// New and old spellings, and common variants, to one form.
const _spellings = {
  'barishal': 'barisal',
  'bogura': 'bogra',
  'chattogram': 'chittagong',
  'jashore': 'jessore',
  'cumilla': 'comilla',
  'chapainawabganj': 'nawabganj',
  'chapai': '',
  'moulavibazar': 'maulvibazar',
  'moulvibazar': 'maulvibazar',
  'narshingdi': 'narsingdi',
  'netrokona': 'netrakona',
  'jhalokathi': 'jhalokati',
  'brahmanbaria': 'brahamanbaria',
  'sodar': 'sadar',
  'thakur': 'thakurgaon',
};

/// Words that say what a place is, not which: dropped before matching.
const _noise = {'territory', 'teritorry', 'partial', 'metro', 'thana', 'pourashava', 'town', 'old', 'station', 'road', 'nil', 'upazila'};

/// A place name as one lowercase key: "Jamalpur Sodar" and "Jamalpur Sadar" → "jamalpursadar".
String placeKey(String name) {
  final words = name.toLowerCase().replaceAll(RegExp(r'\(.*?\)'), ' ').split(RegExp(r'[^a-z]+')).where((w) => w.isNotEmpty && !_noise.contains(w));
  return words.map((w) => _spellings[w] ?? w.replaceAll('gonj', 'ganj')).join();
}

/// The parts of a Sales Setup name that may each be a place: "Rajbari+Faridpur Territory",
/// "Battola Bazar, Muktagachha", "Monohordi/ Chalakchor".
List<String> nameParts(String name) => name.split(RegExp(r'[+,/&]| - |-(?=[A-Z])')).map((s) => s.trim()).where((s) => s.isNotEmpty).toList();

/// One node of Sales Setup.
class AreaNode {
  const AreaNode({required this.id, required this.parentId, required this.name, required this.level, required this.layer});
  final String id;
  final String? parentId;
  final String name;

  /// 1 = National, then Division, Territory, Base Point, Route, Market.
  final int level;
  final String layer;
}

/// Where Sales Setup's nodes are on the map, worked out from their names: a node named like an
/// upazila is that upazila; a node named after districts covers them; any node covers
/// everything located below it.
class AreaMap {
  AreaMap(this.places, List<AreaNode> nodes) {
    for (final n in nodes) {
      byId[n.id] = n;
      if (n.parentId != null) (_children[n.parentId!] ??= []).add(n);
    }
    for (final root in nodes.where((n) => n.parentId == null || !byId.containsKey(n.parentId))) {
      _place(root, const {});
    }
    for (final root in nodes.where((n) => n.parentId == null || !byId.containsKey(n.parentId))) {
      _cover(root);
    }
  }

  final BdPlaces places;
  final byId = <String, AreaNode>{};
  final _children = <String, List<AreaNode>>{};

  /// Districts each node's name points to, or its parent's.
  final _districts = <String, Set<String>>{};

  /// The upazila a node is named after.
  final own = <String, AreaCircle>{};

  /// The circle covering a node and everything below it (null when nothing could be located).
  final _area = <String, AreaCircle?>{};

  void _place(AreaNode n, Set<String> above) {
    final mine = <String>{};
    final parts = nameParts(n.name);
    for (final part in parts) {
      final d = places.district(part);
      if (d != null) mine.add(d.name);
    }
    // A district's own name below the district level means its Sadar upazila.
    final atDistrict = mine.isNotEmpty && n.level <= 3;
    if (n.level > 1 && !atDistrict) {
      for (final part in parts) {
        final hit = _find(part, above.isEmpty ? mine : above, nearby: n.level <= 4);
        if (hit != null) {
          own[n.id] = hit.circle;
          mine.add(hit.district);
          break;
        }
      }
    } else if (n.level > 1) {
      // A territory named after districts may also name an upazila: "Savar+Manikganj".
      for (final part in parts) {
        if (places.district(part) != null) continue;
        final hit = _find(part, above, nearby: true);
        if (hit != null) mine.add(hit.district);
      }
    }
    final scope = atDistrict ? mine : (above.isEmpty ? mine : above);
    _districts[n.id] = scope;
    for (final c in _children[n.id] ?? const <AreaNode>[]) {
      _place(c, scope);
    }
  }

  /// The upazila [part] names: in [scope]'s districts first, then one just outside them
  /// (sales areas cross district lines; only when [nearby]: a Route or Market named like a far
  /// upazila is more likely a bazar), as named, without "Sadar", or as a district's Sadar.
  ({String name, String district, AreaCircle circle})? _find(String part, Set<String> scope, {required bool nearby}) {
    final bare = part.replaceAll(RegExp(r'\b(sadar|sodar)\b', caseSensitive: false), ' ').trim();
    final names = {part, if (bare.isNotEmpty) bare, if (bare.isNotEmpty) '$bare Sadar'};
    for (final name in names) {
      final hit = places.upazila(name, scope).firstOrNull;
      if (hit != null) return hit;
    }
    if (scope.isEmpty || !nearby) return null;
    final around = [for (final d in scope) ?places.district(d)?.circle];
    for (final name in names) {
      for (final u in places.upazila(name)) {
        if (around.any((d) => d.distanceTo(u.circle.lat, u.circle.lng) <= d.radiusM + 15000)) return u;
      }
    }
    return null;
  }

  AreaCircle? _cover(AreaNode n) {
    final parts = <AreaCircle>[
      if (own[n.id] != null) own[n.id]!,
      for (final c in _children[n.id] ?? const <AreaNode>[]) ?_cover(c),
    ];
    var area = enclose(parts);
    // Nothing located below a node named after districts: those districts.
    if (area == null && n.level <= 3) {
      area = enclose([
        for (final part in nameParts(n.name)) ?places.district(part)?.circle,
      ]);
    }
    return _area[n.id] = area;
  }

  /// The circle covering [id] and all below it; a node with nothing located takes its parent's.
  AreaCircle? areaOf(String id) {
    String? at = id;
    while (at != null) {
      final a = _area[at];
      if (a != null) return a;
      at = byId[at]?.parentId;
    }
    return null;
  }

  /// How many nodes below [id] (itself included) are located by name.
  ({int located, int total}) countBelow(String id) {
    var located = 0, total = 0;
    void walk(String at) {
      total++;
      if (own.containsKey(at)) located++;
      for (final c in _children[at] ?? const <AreaNode>[]) {
        walk(c.id);
      }
    }

    walk(id);
    return (located: located, total: total);
  }
}

/// The area an employee works in, from Sales Setup: what they are assigned and the circle that
/// covers it all.
class SalesArea {
  const SalesArea({required this.assigned, required this.minimum, required this.centre, required this.outlets, this.chosenM});

  /// "Territory: Bogura Territory", one per assigned node.
  final List<String> assigned;

  /// The circle that just covers it all: the least radius. Null when none of it could be put on
  /// the map.
  final AreaCircle? minimum;

  /// The bigger radius (m) the employee chose for themself, if any.
  final double? chosenM;

  /// Each wider choice adds this much (m) to the one before.
  static const extraStep = 2000.0;

  /// The radii the employee may choose: the minimum, 2 km more, 4 km more.
  List<double> get options => minimum == null ? const [] : [for (var i = 0; i < 3; i++) minimum!.radiusM + i * extraStep];

  /// The choice nearest [radiusM].
  double? nearestOption(double radiusM) => options.isEmpty ? null : options.reduce((a, b) => (a - radiusM).abs() <= (b - radiusM).abs() ? a : b);

  /// The circle in use: the minimum, or the wider choice the employee saved.
  AreaCircle? get circle {
    final m = minimum;
    final chosen = chosenM;
    if (m == null || chosen == null || chosen <= m.radiusM) return m;
    return AreaCircle(m.lat, m.lng, nearestOption(chosen)!);
  }

  /// Whether the employee widened it.
  bool get widened => circle != null && minimum != null && circle!.radiusM > minimum!.radiusM;

  /// The place at the circle's centre.
  final String? centre;

  /// Located outlets of the area that the circle includes.
  final int outlets;

  /// "38 km" or "850 m".
  static String size(double m) => m >= 10000 ? '${(m / 1000).round()} km' : (m >= 1000 ? '${(m / 1000).toStringAsFixed(1)} km' : '${m.round()} m');
}

class SalesAreaApi {
  /// The employee's own choice of radius, kept by the app.
  static const _table = 'app_sales_area_radius';

  static Future<double?> _chosen(Query q, String employeeId) async {
    final ready = (await q("SELECT to_regclass('public.$_table') IS NOT NULL AS ok")).firstOrNull?['ok'] == true;
    if (!ready) return null;
    final row = (await q('SELECT "radiusM" FROM $_table WHERE "employeeId" = @employee', {'employee': employeeId})).firstOrNull;
    return (row?['radiusM'] as num?)?.toDouble();
  }

  /// Saves the employee's radius; null (or the minimum) goes back to the minimum.
  static Future<void> choose(Query q, String employeeId, double? radiusM) async {
    if (radiusM == null) {
      if (await _chosen(q, employeeId) != null) await q('DELETE FROM $_table WHERE "employeeId" = @employee', {'employee': employeeId});
      return;
    }
    await q('''CREATE TABLE IF NOT EXISTS $_table (
      "employeeId" uuid PRIMARY KEY REFERENCES employees(id) ON DELETE CASCADE,
      "radiusM" integer NOT NULL CHECK ("radiusM" > 0),
      "updatedAt" timestamptz NOT NULL DEFAULT now())''');
    await q('''INSERT INTO $_table ("employeeId", "radiusM") VALUES (@employee, @radius)
      ON CONFLICT ("employeeId") DO UPDATE SET "radiusM" = EXCLUDED."radiusM", "updatedAt" = now()''', {'employee': employeeId, 'radius': radiusM.round()});
  }

  /// The employee's area: their Sales Setup nodes, with every node and located outlet below.
  /// Null when they are not assigned anywhere.
  static Future<SalesArea?> forEmployee(Query q, String employeeId, {required Future<BdPlaces> Function() places}) async {
    final assigned = await q('''
      SELECT n.id, n."businessUnitId" FROM sales_territory_employees te JOIN sales_territory_nodes n ON n.id = te."nodeId" AND n."isActive"
       WHERE te."employeeId" = @employee''', {'employee': employeeId});
    if (assigned.isEmpty) return null;
    final units = {for (final a in assigned) a['businessUnitId'] as String};
    final rows = await q('''
      SELECT n.id, n."parentId", n.name, l.level, l.name AS layer
        FROM sales_territory_nodes n JOIN sales_territory_layers l ON l.id = n."layerId"
       WHERE n."businessUnitId" = ANY(@units) AND n."isActive"''', {'units': units.toList()});
    final map = AreaMap(await places(), [
      for (final r in rows) AreaNode(id: r['id'] as String, parentId: r['parentId'] as String?, name: (r['name'] as String).trim(), level: r['level'] as int, layer: r['layer'] as String),
    ]);
    final ids = [for (final a in assigned) a['id'] as String];
    final outlets = await q('''
      WITH RECURSIVE covered AS (
        SELECT id FROM sales_territory_nodes WHERE id = ANY(@ids)
        UNION
        SELECT c.id FROM sales_territory_nodes c JOIN covered p ON c."parentId" = p.id WHERE c."isActive"
      )
      SELECT DISTINCT o.id, o.latitude::float8 AS latitude, o.longitude::float8 AS longitude
        FROM rtm_outlets o JOIN rtm_outlet_areas a ON a."outletId" = o.id
       WHERE a."nodeId" IN (SELECT id FROM covered) AND o."isActive" AND o."approvalStatus"::text = 'APPROVED'
         AND o.latitude IS NOT NULL AND o.longitude IS NOT NULL
       LIMIT 3000''', {'ids': ids});
    final circle = enclose([
      for (final id in ids) ?map.areaOf(id),
      // An outlet is a point; 300 m around it is where the SR stands to sell.
      for (final o in outlets) AreaCircle(o['latitude'] as double, o['longitude'] as double, 300),
    ]);
    return SalesArea(
      assigned: [
        for (final id in ids)
          if (map.byId[id] case final n?) '${n.layer}: ${n.name}',
      ],
      minimum: circle,
      chosenM: circle == null ? null : await _chosen(q, employeeId),
      centre: circle == null ? null : map.places.nearestName(circle.lat, circle.lng),
      outlets: outlets.length,
    );
  }
}
