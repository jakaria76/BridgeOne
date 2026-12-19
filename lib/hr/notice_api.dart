import '../core/database.dart';

class NoticeException implements Exception {
  NoticeException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A Notice Board notice.
class Notice {
  const Notice({required this.id, required this.title, required this.priority, required this.message, this.publishedOn, this.expiresOn, this.office, this.postedBy, required this.current});
  final String id;
  final String title;

  /// Urgent, Important or Normal.
  final String priority;
  final String message;
  final DateTime? publishedOn;
  final DateTime? expiresOn;

  /// The office it is for; null = every office.
  final String? office;
  final String? postedBy;

  /// In force today (published, not expired); false for an earlier notice.
  final bool current;
}

/// Notices for the employee: those in force today first (Urgent, Important, then Normal;
/// newest first within each), then the earlier ones of the past year.
class NoticeBoard {
  const NoticeBoard({required this.linked, required this.current, required this.earlier});
  final bool linked;
  final List<Notice> current;
  final List<Notice> earlier;
}

/// HR › Notice Board: the notices HR publishes in the ERP under HR › Governance ›
/// Policies › Notice Board (hr_policy_records, tab "notice-board"), with the rules of the
/// ERP's Employee Self Service: notices for the employee's office or for every office,
/// shown from the Publish Date until the Expiry Date.
class NoticeApi {
  NoticeApi(this.db, {required this.userId, this.now});
  final Database db;
  final String userId;
  final DateTime? now;

  static const _rank = {'Urgent': 0, 'Important': 1, 'Normal': 2};

  DateTime get _today {
    final d = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 6));
    return DateTime.utc(d.year, d.month, d.day);
  }

  Future<NoticeBoard> load() async {
    try {
      final self = (await db.query('SELECT "officeId" FROM employees WHERE "userId" = @user ORDER BY "isActive" DESC LIMIT 1', {'user': userId})).firstOrNull;
      if (self == null) return const NoticeBoard(linked: false, current: [], earlier: []);
      final today = _today;
      final rows = await db.query('''
        SELECT r.id, r.data, r."effectiveFrom", r."effectiveTo", o.name AS office, r."createdByName", r."createdAt"
          FROM hr_policy_records r LEFT JOIN offices o ON o.id = r."officeId"
         WHERE r.tab = 'notice-board' AND r."employeeId" IS NULL AND (r."officeId" = @office OR r."officeId" IS NULL)
           AND (r."effectiveFrom" IS NULL OR r."effectiveFrom" <= @today)
           AND (r."effectiveTo" IS NULL OR r."effectiveTo" >= @yearAgo)
         ORDER BY r."effectiveFrom" DESC NULLS LAST, r."createdAt" DESC LIMIT 100''', {'office': self['officeId'], 'today': today, 'yearAgo': DateTime.utc(today.year - 1, today.month, today.day)});
      final notices = [
        for (final r in rows)
          () {
            final d = r['data'] is Map ? r['data'] as Map : const {};
            final to = r['effectiveTo'] as DateTime?;
            String? text(String k) => d[k] is String && (d[k] as String).trim().isNotEmpty ? (d[k] as String).trim() : null;
            return Notice(
              id: r['id'] as String,
              title: text('name') ?? 'Notice',
              priority: text('priority') ?? 'Normal',
              message: text('message') ?? '',
              publishedOn: r['effectiveFrom'] as DateTime?,
              expiresOn: to,
              office: r['office'] as String?,
              postedBy: r['createdByName'] as String?,
              current: to == null || !to.isBefore(today),
            );
          }(),
      ];
      // Urgent first, then Important, then Normal; within each the database's newest-first
      // order is kept (the position breaks ties, as Dart's sort is not stable).
      final current = [for (final (i, n) in notices.where((n) => n.current).indexed) (i, n)];
      int rank(Notice n) => _rank[n.priority] ?? 3;
      current.sort((a, b) => rank(a.$2) != rank(b.$2) ? rank(a.$2) - rank(b.$2) : a.$1 - b.$1);
      return NoticeBoard(linked: true, current: [for (final (_, n) in current) n], earlier: notices.where((n) => !n.current).toList());
    } on DbException catch (e) {
      throw NoticeException(e.message);
    }
  }
}
