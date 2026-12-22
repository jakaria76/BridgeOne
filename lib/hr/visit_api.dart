import '../core/database.dart';
import 'workspace_access.dart';
import '../core/device.dart';
import '../core/device_rules.dart';

class VisitException implements Exception {
  VisitException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// One visit: where the employee was, when, and why.
class Visit {
  const Visit({required this.id, required this.at, required this.name, this.address, this.reason, this.outlet, this.latitude, this.longitude, this.accuracyM});
  final String id;
  final DateTime at;

  /// The place or person visited (an outlet's "code · name" for an outlet visit).
  final String name;
  final String? address;
  final String? reason;

  /// Set for a visit to an outlet (logged by the ERP with an order); null for a visit made here.
  final String? outlet;
  final double? latitude;
  final double? longitude;
  final int? accuracyM;

  bool get located => latitude != null && longitude != null;
}

/// The year's visits, newest first, and whether a visit can be logged now.
class VisitOverview {
  const VisitOverview({required this.linked, required this.year, required this.visits, required this.blocked});
  final bool linked;
  final int year;
  final List<Visit> visits;

  /// Why a visit cannot be logged right now (not checked in, already checked out), or null.
  final String? blocked;
}

/// Visit Tracker: the employee logs each place they visit during the working day (a
/// distributor, a market, a client) with the phone's position. Each visit is a VISIT in
/// rtm_visits, the table the ERP's RTM › Employee Tracking draws the day's trail from,
/// so managers see these visits on that map with their remarks.
///
/// The ERP's field-day rule applies: visits fall between the day's check in and check out.
/// The ERP keeps a visit's details in one remarks text ("name · address · reason").
class VisitApi {
  VisitApi(this.db, {required this.userId, required this.userName, required this.device, this.now});
  final Database db;
  final String userId;

  /// The signed-in name, kept as who logged the visit (as the ERP does).
  final String userName;

  /// This phone: visits are logged only from the employee's approved phone.
  final Future<ThisDevice?> Function() device;

  /// For tests: the moment taken as "now".
  final DateTime? now;

  static const _dhaka = Duration(hours: 6);
  static const separator = ' · ';
  static const maxRemarks = 300;

  DateTime get _now => (now ?? DateTime.now()).toUtc();

  /// The Dhaka day of [at] as UTC bounds.
  static ({DateTime start, DateTime end}) _day(DateTime at) {
    final d = at.toUtc().add(_dhaka);
    final start = DateTime.utc(d.year, d.month, d.day).subtract(_dhaka);
    return (start: start, end: start.add(const Duration(days: 1)));
  }

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DbException catch (e) {
      throw VisitException(e.message);
    }
  }

  Future<Map<String, dynamic>?> _self(Query q) async => (await q('''
        SELECT e.id, e.name, e."isActive", e."terminationDate", o."businessUnitId"
          FROM employees e JOIN offices o ON o.id = e."officeId"
         WHERE e."userId" = @user ORDER BY e."isActive" DESC LIMIT 1''', {'user': userId})).firstOrNull;

  /// The remarks text for a visit: its parts joined by " · " (kept out of the parts), cut to fit.
  static String remarksOf(String name, String address, String reason) {
    String clean(String s) => s.trim().replaceAll(RegExp(r'\s+'), ' ').replaceAll('·', '-');
    final text = [clean(name), clean(address), clean(reason)].join(separator);
    return text.length > maxRemarks ? text.substring(0, maxRemarks) : text;
  }

  /// A visit's parts back from its remarks.
  static (String name, String? address, String? reason) partsOf(String? remarks) {
    final parts = (remarks ?? '').split(separator);
    String? at(int i) => i < parts.length && parts[i].trim().isNotEmpty ? parts.sublist(i, i == 2 ? parts.length : i + 1).join(separator).trim() : null;
    return (at(0) ?? 'Visit', at(1), at(2));
  }

  /// Why a visit cannot be logged now, from today's check in and check out.
  Future<String?> _blocked(Query q, String employeeId) async {
    final day = _day(_now);
    final kinds = {
      for (final r in await q('SELECT kind::text AS kind FROM rtm_visits WHERE "employeeId" = @id AND "visitedAt" >= @start AND "visitedAt" < @end', {'id': employeeId, 'start': day.start, 'end': day.end}))
        r['kind'] as String,
    };
    if (kinds.contains('CHECK_OUT')) return 'You have given Day Out for today. Visits are logged between Day In and Day Out.';
    if (!kinds.contains('CHECK_IN')) return 'Give Day In first: visits are logged between Day In and Day Out.';
    return null;
  }

  /// The visits of [year] (this year by default), newest first.
  Future<VisitOverview> overview({int? year}) => _guard(() async {
        final q = db.query;
        final y = year ?? _now.add(_dhaka).year;
        final self = await _self(q);
        if (self == null) return VisitOverview(linked: false, year: y, visits: const [], blocked: null);
        final from = DateTime.utc(y).subtract(_dhaka), to = DateTime.utc(y + 1).subtract(_dhaka);
        final rows = await q('''
          SELECT v.id, v."visitedAt", v.remarks, v.latitude::float8 AS latitude, v.longitude::float8 AS longitude, v."accuracyM",
                 CASE WHEN o.id IS NULL THEN NULL ELSE o.code || ' · ' || o.name END AS outlet
            FROM rtm_visits v LEFT JOIN rtm_outlets o ON o.id = v."outletId"
           WHERE v."employeeId" = @id AND v.kind = 'VISIT' AND v."visitedAt" >= @from AND v."visitedAt" < @to
           ORDER BY v."visitedAt" DESC LIMIT 1000''', {'id': self['id'], 'from': from, 'to': to});
        final visits = [
          for (final r in rows)
            () {
              final outlet = r['outlet'] as String?;
              final (name, address, reason) = outlet == null ? partsOf(r['remarks'] as String?) : (outlet, null, r['remarks'] as String?);
              return Visit(
                id: r['id'] as String,
                at: r['visitedAt'] as DateTime,
                name: name,
                address: address,
                reason: reason,
                outlet: outlet,
                latitude: (r['latitude'] as num?)?.toDouble(),
                longitude: (r['longitude'] as num?)?.toDouble(),
                accuracyM: r['accuracyM'] as int?,
              );
            }(),
        ];
        return VisitOverview(linked: true, year: y, visits: visits, blocked: await _blocked(q, self['id'] as String));
      });

  /// Logs a visit here and now at the phone's position.
  Future<void> create({required String name, required String address, required String reason, required double latitude, required double longitude, double? accuracy}) => _guard(() async {
        final refusal = await workspaceRefusal(db, userId, attendancePages, 'visits');
        if (refusal != null) throw VisitException(refusal);
        if (name.trim().isEmpty) throw VisitException('Enter the visit name.');
        if (address.trim().isEmpty) throw VisitException('Enter the address.');
        if (reason.trim().isEmpty) throw VisitException('Enter the reason for the visit.');
        final self = await _self(db.query);
        if (self == null) throw VisitException('No employee record is linked to your account. Ask HR to link it (Employee › ERP Access).');
        final leaving = self['terminationDate'] as DateTime?;
        if (self['isActive'] != true || (leaving != null && leaving.isBefore(_day(_now).start))) throw VisitException('Your employment record is inactive. Contact HR.');
        await db.inTransaction((t) async {
          // The same per-employee lock as check in and check out, so a visit never lands after a check out.
          await t('SELECT 1 AS locked FROM pg_advisory_xact_lock(hashtext(@id::text))', {'id': self['id']});
          final blocked = await _blocked(t, self['id'] as String);
          if (blocked != null) throw VisitException(blocked);
          final phone = await DeviceRules.punchProblem(t, self['id'] as String, (await device())?.id);
          if (phone != null) throw VisitException(phone);
          await t('''
            INSERT INTO rtm_visits (id, "businessUnitId", "employeeId", "outletId", kind, "visitedAt", latitude, longitude, remarks, "accuracyM", "createdBy")
            VALUES (gen_random_uuid(), @unit, @employee, NULL, 'VISIT'::"RtmVisitKind", now(), @lat, @lng, @remarks, @accuracy, @by)''', {
            'unit': self['businessUnitId'],
            'employee': self['id'],
            'lat': double.parse(latitude.toStringAsFixed(7)),
            'lng': double.parse(longitude.toStringAsFixed(7)),
            'remarks': remarksOf(name, address, reason),
            'accuracy': accuracy?.round(),
            'by': userName.length > 150 ? userName.substring(0, 150) : userName,
          });
        });
      });
}
