import '../core/database.dart';

class DirectoryException implements Exception {
  DirectoryException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// How senior a designation is, 0 for the top: the ERP keeps designations as free text, so
/// the usual titles are ranked by their words (an "Asst. Manager" is an Assistant Manager,
/// "Sr." is Senior). Unknown titles come after the known ones, and no designation last.
int designationRank(String? designation) {
  final d = ' ${(designation ?? '').toLowerCase().replaceAll(RegExp(r'[^a-z]+'), ' ').trim()} ';
  if (d.trim().isEmpty) return _ranks.length + 1;
  // The longest title found decides, so "Assistant Manager" is not taken for "Manager".
  var best = _ranks.length, length = 0;
  for (final (i, tier) in _ranks.indexed) {
    for (final title in tier) {
      if (title.length > length && d.contains(' $title ')) {
        best = i;
        length = title.length;
      }
    }
  }
  return best;
}

/// Titles from the top down.
const _ranks = [
  ['chairman', 'chairperson', 'vice chairman'],
  ['managing director', 'md'],
  ['chief executive officer', 'ceo', 'chief operating officer', 'coo', 'chief financial officer', 'cfo', 'executive director', 'deputy managing director', 'director'],
  ['general manager', 'gm', 'head', 'chief', 'nsm', 'national sales manager'],
  ['deputy general manager', 'dgm', 'assistant general manager', 'asst general manager', 'agm', 'zsm', 'zonal sales manager'],
  ['senior manager', 'sr manager', 'rsm', 'regional sales manager'],
  ['manager', 'asm', 'area sales manager', 'dsm', 'divisional sales manager'],
  ['deputy manager', 'dy manager'],
  ['assistant manager', 'asst manager'],
  ['senior executive', 'sr executive', 'senior officer', 'sr officer', 'tsm', 'territory sales manager'],
  ['executive', 'officer', 'developer', 'engineer', 'accountant', 'mto', 'management trainee'],
  ['sr', 'sales representative', 'incharge', 'in charge', 'supervisor', 'operator', 'technician'],
  ['office assistant', 'assistant', 'driver', 'security', 'guard'],
  ['cleaner', 'helper', 'helpar', 'peon', 'messenger'],
];

/// A colleague in the Contact Book.
class Colleague {
  const Colleague({
    required this.id,
    required this.name,
    required this.code,
    this.designation,
    this.department,
    this.office,
    this.phone,
    this.email,
    this.supervisor,
    this.isSelf = false,
  });
  final String id;
  final String name;
  final String code;
  final String? designation;
  final String? department;
  final String? office;

  /// The mobile number, else the official contact; null when HR has none.
  final String? phone;
  final String? email;

  /// Who they report to.
  final String? supervisor;

  /// The signed-in employee.
  final bool isSelf;

  /// How senior they are, 0 for the top ([designationRank]).
  int get rank => designationRank(designation);

  /// "MU" for "Md. Usuf Ali": the first letters of the first two words.
  String get initials {
    final words = name.split(RegExp(r'[\s.]+')).where((w) => w.isNotEmpty && RegExp(r'[A-Za-z]').hasMatch(w[0])).toList();
    return words.take(2).map((w) => w[0].toUpperCase()).join();
  }

  /// Whether every word of [query] is found in the name, code, role, department, office or number.
  bool matches(String query) {
    final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    if (words.isEmpty) return true;
    final text = [name, code, designation, department, office, email].whereType<String>().join(' ').toLowerCase();
    final digits = (phone ?? '').replaceAll(RegExp(r'\D'), '');
    return words.every((w) {
      if (text.contains(w)) return true;
      final d = w.replaceAll(RegExp(r'\D'), '');
      return d.length >= 3 && d.length == w.length && digits.contains(d);
    });
  }
}

/// The Contact Book: every active employee with their role and how to reach them, as the
/// ERP's Connect › Employee Directory finds them (mobile, else official contact), listed by
/// position: the most senior first, then by name.
class DirectoryApi {
  DirectoryApi(this.db, {required this.userId});
  final Database db;
  final String userId;

  Future<List<Colleague>> load() async {
    try {
      final rows = await db.query('''
        SELECT e.id, e.name, e."employeeCode", NULLIF(e.designation, '') AS designation, NULLIF(e.department, '') AS department, o.name AS office,
               NULLIF(btrim(COALESCE(NULLIF(e.mobile, ''), e."officialContact")), '') AS phone, NULLIF(btrim(e.email), '') AS email,
               COALESCE(NULLIF(e.supervisor, ''), NULLIF(e."lineManager", '')) AS supervisor, e."userId" = @user AS self
          FROM employees e LEFT JOIN offices o ON o.id = e."officeId"
         WHERE e."isActive" AND (e."terminationDate" IS NULL OR e."terminationDate" >= current_date)
         ORDER BY lower(e.name), e."employeeCode" LIMIT 1000''', {'user': userId});
      return [
        for (final r in rows)
          Colleague(
            id: r['id'] as String,
            name: (r['name'] as String).trim(),
            code: r['employeeCode'] as String,
            designation: r['designation'] as String?,
            department: r['department'] as String?,
            office: r['office'] as String?,
            phone: r['phone'] as String?,
            email: r['email'] as String?,
            supervisor: r['supervisor'] as String?,
            isSelf: r['self'] == true,
          ),
      ]..sort((a, b) {
          final byRank = a.rank.compareTo(b.rank);
          return byRank != 0 ? byRank : a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
    } on DbException catch (e) {
      throw DirectoryException(e.message);
    }
  }
}
