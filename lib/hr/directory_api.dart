import '../core/database.dart';

class DirectoryException implements Exception {
  DirectoryException(this.message);
  final String message;
  @override
  String toString() => message;
}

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
/// ERP's Connect › Employee Directory lists them (name order; mobile, else official contact).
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
      ];
    } on DbException catch (e) {
      throw DirectoryException(e.message);
    }
  }
}
