import '../core/database.dart';

/// The sales roles that come with a Permission Group of their own, by the group's name.
const designationGroups = ['SR', 'TSM', 'DSM/RSM', 'NSM'];

/// The Permission Group a designation names, as the ERP's designationGroup
/// (src/lib/permissions/designation-group.ts): "SR" or "Sales Representative" → SR, "TSM" or
/// "Territory Sales Manager" → TSM, "DSM", "RSM" or a Divisional/Regional/District Sales Manager
/// → DSM/RSM, "NSM" or "National Sales Manager" → NSM; anything else → null.
/// "Sr." in "Sr. Executive" means Senior, so only a bare "SR" is an SR.
String? designationGroup(String? designation) {
  final d = (designation ?? '').toLowerCase().replaceAll(RegExp(r'[^a-z]+'), ' ').trim();
  if (d.isEmpty) return null;
  final words = d.split(' ').toSet();
  if (words.contains('nsm') || d.contains('national sales')) return 'NSM';
  if (words.contains('dsm') || words.contains('rsm') || RegExp(r'\b(divisional|regional|district) sales\b').hasMatch(d)) return 'DSM/RSM';
  if (words.contains('tsm') || d.contains('territory sales') || d.contains('territory manager')) return 'TSM';
  if (d == 'sr' || d == 'dsr' || d.contains('sales representative') || d.contains('sales officer')) return 'SR';
  return null;
}

/// Puts the login [userId] in the Permission Group its [designation] names, as the ERP does
/// when it makes a login or changes a designation (syncDesignationGroup). When the designation
/// changed from [previous], the old role's group is taken away; other groups are never touched.
/// Returns the id of the group the login is in now for its role, or null.
Future<String?> syncDesignationGroup(Query q, String userId, String? designation, {String? previous, bool changed = false}) async {
  final target = designationGroup(designation);
  final before = changed ? designationGroup(previous) : null;
  if (target == null && before == null) return null;
  final groups = await q('SELECT id::text AS id, upper(name) AS name FROM permission_groups WHERE upper(name) = ANY(@names::text[])', {'names': designationGroups});
  String? idOf(String? name) => name == null ? null : groups.where((g) => g['name'] == name).firstOrNull?['id'] as String?;
  final oldId = before != null && before != target ? idOf(before) : null;
  if (oldId != null) await q('DELETE FROM user_permission_groups WHERE "userId" = @user::uuid AND "groupId" = @group::uuid', {'user': userId, 'group': oldId});
  final newId = idOf(target);
  if (newId != null) await q('INSERT INTO user_permission_groups ("userId", "groupId") VALUES (@user::uuid, @group::uuid) ON CONFLICT DO NOTHING', {'user': userId, 'group': newId});
  return newId;
}
