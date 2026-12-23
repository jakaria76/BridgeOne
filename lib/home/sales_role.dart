import '../core/database.dart';
import '../screens/erp_menu.dart';

/// Where a login stands in the sales team: SR, TSM, DSM or NSM.
enum SalesRole { sr, tsm, dsm, nsm }

/// How many pages Quick Access starts with.
const startPinCount = 4;

/// The pages each role needs most, most needed first. The first [startPinCount] the login may
/// open are its Quick Access until the user picks their own.
const rolePins = <SalesRole, List<String>>{
  SalesRole.sr: [
    'Route to Market|Retail Order',
    'Route to Market|Retail Collection',
    'HR|Attendance',
    'Route to Market|Outlet Setup',
    'Route to Market|Retail Delivery',
    'HR|Visit Tracker',
  ],
  SalesRole.tsm: [
    'Route to Market|RTM Dashboard',
    'Route to Market|Retail Order',
    'HR|Daily Attendance',
    'Route to Market|RTM Sales Analytics',
    'Sales|Sales Target',
    'HR|Attendance',
  ],
  SalesRole.dsm: [
    'Route to Market|RTM Dashboard',
    'Route to Market|RTM Sales Analytics',
    'Sales|Sales Target',
    'HR|Daily Attendance',
    'Sales|Sales Dashboard',
    'Approvals|Multi-layer approvals',
  ],
  SalesRole.nsm: [
    'Sales|Sales Dashboard',
    'Route to Market|RTM Sales Analytics',
    'Sales|Sales Target',
    'Approvals|Multi-layer approvals',
    'Route to Market|RTM Dashboard',
    'Sales|Sales Report',
  ],
};

/// Quick Access before the user picks their own: the role's pages this login may open, then the
/// general defaults, [startPinCount] in all. Without a role, the general defaults.
List<String> startPins(SalesRole? role, Set<String>? opens) {
  if (role == null) return defaultPins;
  final wanted = {...rolePins[role]!, ...defaultPins};
  return pinsFor([...wanted], opens).take(startPinCount).toList();
}

/// The role a designation names ("SR", "Territory Sales Manager", "NSM" …), or null.
SalesRole? roleOfDesignation(String? designation) {
  final d = (designation ?? '').toLowerCase().replaceAll(RegExp(r'[^a-z]+'), ' ').trim();
  if (d.isEmpty) return null;
  final words = d.split(' ').toSet();
  if (words.contains('nsm') || d.contains('national sales')) return SalesRole.nsm;
  if (words.contains('dsm') || words.contains('rsm') || d.contains('divisional sales') || d.contains('district sales') || d.contains('regional sales')) return SalesRole.dsm;
  if (words.contains('tsm') || d.contains('territory sales') || d.contains('territory manager')) return SalesRole.tsm;
  // "Sr." alone is SR; in "Sr. Executive" it means Senior.
  if (d == 'sr' || d == 'dsr' || d.contains('sales representative') || d.contains('sales officer')) return SalesRole.sr;
  return null;
}

/// The role of the Sales Setup layer a person is placed in: National → NSM, Division (or a
/// region or district) → DSM, the territory layer → TSM, the SR level, Base Point or below → SR.
SalesRole? roleOfLayer(Map<String, dynamic> layer) {
  final code = (layer['code'] as String? ?? '').toUpperCase();
  final name = (layer['name'] as String? ?? '').trim().toLowerCase();
  if (layer['isSrLevel'] == true) return SalesRole.sr;
  if (code == 'NAT' || name.contains('national')) return SalesRole.nsm;
  if (code == 'DIV' || name.contains('division') || name.contains('region') || name.contains('district') || name.contains('zone')) return SalesRole.dsm;
  if (layer['isTerritory'] == true || code == 'TER' || name.contains('territory')) return SalesRole.tsm;
  if (code == 'BP' || code == 'RTE' || code == 'MKT' || name.contains('base point') || name.contains('route') || name.contains('market')) return SalesRole.sr;
  return null;
}

/// The sales role of the login [userId]: from the employee's designation, else the highest
/// Sales Setup layer they are placed in, else SR when the employee is marked as an SR.
Future<SalesRole?> loadSalesRole(Database db, String userId) async {
  final rows = await db.query(
    '''
    SELECT e.designation, e."isSR", l.code, l.name, l.level, l."isTerritory", r."isSrLevel"
      FROM employees e
      LEFT JOIN sales_territory_employees te ON te."employeeId" = e.id
      LEFT JOIN sales_territory_nodes n ON n.id = te."nodeId" AND n."isActive"
      LEFT JOIN sales_territory_layers l ON l.id = n."layerId"
      LEFT JOIN rtm_layer_roles r ON r."layerId" = l.id
     WHERE e."userId" = @id
     ORDER BY l.level NULLS LAST''',
    {'id': userId},
  );
  if (rows.isEmpty) return null;
  final named = roleOfDesignation(rows.first['designation'] as String?);
  if (named != null) return named;
  for (final r in rows) {
    if (r['level'] == null) continue;
    final role = roleOfLayer(r);
    if (role != null) return role;
  }
  return rows.first['isSR'] == true ? SalesRole.sr : null;
}
