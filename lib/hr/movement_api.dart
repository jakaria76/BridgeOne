import '../core/database.dart';
import 'workspace_access.dart';
import 'approvals.dart';
import 'leave_api.dart' show LeaveApi, LeaveEmployee, isoDay;

/// A movement request that was refused, with the message to show.
class MovementException implements Exception {
  MovementException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The ERP's movement types (MOVEMENT_TYPES in leave-movement.schema.ts).
const movementTypes = ['Official', 'Personal', 'Client Visit', 'Field Work'];

/// Approval Setup feature of movement applications.
const movementApprovalFeature = 'Employee Movement';

/// The longest application.
const maxMovementDays = 31;

/// One of the employee's movement applications.
class MovementApplication {
  const MovementApplication({
    required this.id,
    required this.movementType,
    required this.fromDate,
    required this.toDate,
    required this.startTime,
    required this.endTime,
    required this.location,
    required this.reason,
    required this.status,
    required this.appliedAt,
    this.decidedBy,
    this.decidedAt,
    required this.stage,
  });
  final String id;
  final String movementType;
  final DateTime fromDate;
  final DateTime toDate;

  /// "HH:MM", 24-hour, Dhaka time.
  final String startTime;
  final String endTime;
  final String location;
  final String reason;

  /// Pending, Approved or Rejected.
  final String status;
  final DateTime appliedAt;
  final String? decidedBy;
  final DateTime? decidedAt;

  /// Where a pending application waits ("Stage 1 of 2: Employee Movement Approval"), else the status.
  final String stage;

  /// A pending application can be withdrawn; the ERP deletes it.
  bool get canDelete => status == 'Pending';
}

/// The employee's movement applications.
class MovementOverview {
  const MovementOverview({required this.linked, required this.applications, this.manages = false, this.self});
  final bool linked;

  /// HR who apply for anyone (Approve on Leave & Movement or on Pending Approval).
  final bool manages;

  /// The employee linked to the login; null when none is.
  final LeaveEmployee? self;
  final List<MovementApplication> applications;
}

/// "HH:MM" as minutes after midnight, or null when it is not a valid time.
int? minutesOf(String time) {
  final m = RegExp(r'^([01]\d|2[0-3]):([0-5]\d)$').firstMatch(time);
  return m == null ? null : int.parse(m[1]!) * 60 + int.parse(m[2]!);
}

/// Movement: working away from the usual post (a client visit, field work, an official
/// errand) for some hours of one or more days, with the approval of the Employee Movement
/// pipeline. Read and written straight in the ERP database with the rules of the ERP's
/// Leave & Movement (leave-movement.service.ts). An approved movement shows on the
/// attendance calendar as Movement.
class MovementApi {
  MovementApi(this.db, {required this.userId});
  final Database db;
  final String userId;

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DbException catch (e) {
      throw MovementException(e.message);
    }
  }

  /// Who may apply for whom, and the employee search: the same as for leave.
  late final _people = LeaveApi(db, userId: userId);

  /// Whether this login applies for anyone (HR).
  Future<bool> manages() => _people.manages();

  /// Active employees HR may apply for, by code or name (at most 20).
  Future<List<LeaveEmployee>> employees(String search) => _people.employees(search);

  Future<Map<String, dynamic>?> _self(Query q) async => (await q('''
        SELECT e.id, e."employeeCode", e.name, e."userId", o."businessUnitId"
          FROM employees e JOIN offices o ON o.id = e."officeId"
         WHERE e."userId" = @user ORDER BY e."isActive" DESC LIMIT 1''', {'user': userId})).firstOrNull;

  Future<Map<String, dynamic>> _requireSelf(Query q) async {
    final self = await _self(q);
    if (self == null) throw MovementException('No employee record is linked to your account. Ask HR to link it (Employee › ERP Access).');
    return self;
  }

  /// The employee's applications, newest first (as the ERP lists them, at most 200).
  Future<MovementOverview> overview() => _guard(() async {
        final q = db.query;
        final self = await _self(q);
        final manages = await this.manages();
        if (self == null) return MovementOverview(linked: false, applications: const [], manages: manages);
        final rows = await q('''
          SELECT id, "movementType", "fromDate", "toDate", "startTime", "endTime", location, reason, status, "createdAt", "decidedByName", "decidedAt"
            FROM movement_applications WHERE "employeeId" = @id
           ORDER BY "fromDate" DESC, "startTime" DESC, "createdAt" DESC LIMIT 200''', {'id': self['id']});
        final stageOf = await waitingStages(q, movementApprovalFeature, [for (final r in rows) if (r['status'] == 'Pending') r['id'] as String]);
        return MovementOverview(linked: true, manages: manages, self: LeaveEmployee(id: self['id'] as String, code: (self['employeeCode'] as String?) ?? '', name: self['name'] as String), applications: [
          for (final r in rows)
            MovementApplication(
              id: r['id'] as String,
              movementType: r['movementType'] as String,
              fromDate: r['fromDate'] as DateTime,
              toDate: r['toDate'] as DateTime,
              startTime: r['startTime'] as String,
              endTime: r['endTime'] as String,
              location: r['location'] as String,
              reason: r['reason'] as String,
              status: r['status'] as String,
              appliedAt: r['createdAt'] as DateTime,
              decidedBy: r['decidedByName'] as String?,
              decidedAt: r['decidedAt'] as DateTime?,
              stage: r['status'] == 'Pending' ? (stageOf[r['id']] ?? 'Waiting for approval') : r['status'] as String,
            ),
        ]);
      });

  /// What stops these details, or null when they can be sent (the ERP's checks, in its order).
  static String? problemWith({required String? type, required DateTime? from, required DateTime? to, required String? startTime, required String? endTime, required String location, required String reason}) {
    if (type == null || !movementTypes.contains(type)) return 'Select a movement type.';
    if (from == null || to == null) return 'Choose the From and To dates.';
    if (to.isBefore(from)) return 'To Date cannot be before From Date.';
    if (to.difference(from).inDays + 1 > maxMovementDays) return 'An application can cover at most $maxMovementDays days.';
    final start = startTime == null ? null : minutesOf(startTime);
    final end = endTime == null ? null : minutesOf(endTime);
    if (start == null || end == null) return 'Choose the From and To times.';
    if (end <= start) return 'To Time must be after From Time.';
    if (location.trim().isEmpty) return 'Enter a location.';
    if (location.trim().length > 150) return 'Keep the location to 150 characters.';
    if (reason.trim().isEmpty) return 'Enter a reason.';
    if (reason.trim().length > 500) return 'Keep the reason to 500 characters.';
    return null;
  }

  /// Applies for movement and tells the first approvers, as the ERP does. HR may name another
  /// employee in [employeeId] (leave-movement.service.ts `resolveEmployee`); everyone else
  /// applies for themselves.
  Future<void> apply({required String type, required DateTime from, required DateTime to, required String startTime, required String endTime, required String location, required String reason, String? employeeId}) => _guard(() async {
        final q = db.query;
        final own = await _self(q);
        final forSelf = employeeId == null || employeeId == own?['id'];
        // HR apply for others from Leave & Movement; for oneself My Workspace › Leave is needed.
        if (forSelf) {
          final refusal = await workspaceRefusal(db, userId, leavePages, 'movement');
          if (refusal != null) throw MovementException(refusal);
        }
        final problem = problemWith(type: type, from: from, to: to, startTime: startTime, endTime: endTime, location: location, reason: reason);
        if (problem != null) throw MovementException(problem);
        final Map<String, dynamic> self;
        if (forSelf) {
          if (own == null) throw MovementException(await manages() ? 'Select an employee.' : 'No employee record is linked to your account. Ask HR to link it (Employee › ERP Access).');
          self = own;
        } else {
          if (!await manages()) throw MovementException('You can only apply for yourself.');
          self = await _people.employeeRow(q, employeeId) ?? (throw MovementException('This employee was not found.'));
        }
        final row = (await q('''
          INSERT INTO movement_applications (id, "employeeId", "movementType", "fromDate", "toDate", "startTime", "endTime", location, reason, "createdById", "updatedAt")
          VALUES (gen_random_uuid(), @employee, @type, @from, @to, @start, @end, @location, @reason, @user, now())
          RETURNING id''', {
          'employee': self['id'],
          'type': type,
          'from': from,
          'to': to,
          'start': startTime,
          'end': endTime,
          'location': location.trim(),
          'reason': reason.trim(),
          'user': userId,
        }))
            .first;
        final days = from == to ? isoDay(from) : '${isoDay(from)} to ${isoDay(to)}';
        await notifyUsers(
          q,
          await firstApprovers(q, movementApprovalFeature, businessUnitId: self['businessUnitId'], applicantUserId: (self['userId'] as String?) ?? userId, withSuper: false),
          kind: 'movement',
          title: 'Movement application to approve: $type',
          body: '${self['name']} (${self['employeeCode']}): $type, $days, $startTime–$endTime, ${location.trim()}.',
          link: '/hrm/self-service/leave-movement?movement=${row['id']}',
        );
      });

  /// Withdraws a pending application. The ERP deletes it; any approval already given on it goes too.
  Future<void> delete(String id) => _guard(() async {
        final q = db.query;
        final self = await _requireSelf(q);
        final row = (await q('SELECT status FROM movement_applications WHERE id = @id AND "employeeId" = @employee', {'id': id, 'employee': self['id']})).firstOrNull;
        if (row == null) throw MovementException('This movement application was not found.');
        if (row['status'] != 'Pending') throw MovementException('Only pending applications can be deleted.');
        await db.inTransaction((t) async {
          final gone = await t('''DELETE FROM movement_applications WHERE id = @id AND status = 'Pending' RETURNING id''', {'id': id});
          if (gone.isEmpty) throw MovementException('This application was decided in the meantime.');
          await t('DELETE FROM document_approvals WHERE feature = @feature AND "documentId" = @id', {'feature': movementApprovalFeature, 'id': id});
        });
      });
}
