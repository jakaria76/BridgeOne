import '../core/database.dart';
import 'order_api.dart';
import 'sales_access.dart';
import 'sales_pricing.dart';

export 'order_api.dart' show SalesException, SalesScope, round2;

/// Sales › Sales Target Report, ported from the ERP's target.service.ts planReport: each sales
/// force assigned to a live Sales target (domain SALES) whose period overlaps the dates, with
/// its target, what it achieved in the target's period (approved deliveries less approved
/// returns, only the target's customers / groups / items), its collection, and the commission
/// it earns when both the target and the minimum collection are reached.
class SalesTargetReportApi {
  SalesTargetReportApi(this.db, {required this.userId, Query? query, this.now}) : _access = SalesAccess(db, userId: userId, query: query);
  final Database db;
  final String userId;
  final SalesAccess _access;
  final DateTime? now;

  static const page = '/sales/targets';
  static const basisLabels = {'AMOUNT': 'Amount', 'QUANTITY': 'Quantity', 'COLLECTION': 'Collection'};
  static const commissionLabels = {'PERCENT': 'Percent', 'AMOUNT': 'Amount'};

  DateTime get today {
    final n = now ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Sales Target');

  /// Target names, sales forces and their designations for the filters.
  Future<TargetFilters> filters(SalesScope scope) => SalesAccess.guard(() async {
    final p = {'unit': scope.unit.id};
    final plans = await _access.q(
      '''SELECT id::text AS id, name, number FROM sales_target_plans WHERE "businessUnitId" = @unit::uuid AND COALESCE(domain, 'SALES') = 'SALES' ORDER BY "startDate" DESC, number DESC''',
      p,
    );
    final persons = await _access.q('SELECT id::text AS id, name, designation FROM sales_persons WHERE "businessUnitId" = @unit::uuid AND "isActive" ORDER BY name', p);
    return TargetFilters(
      plans: [for (final r in plans) (id: r['id'] as String, name: r['name'] as String)],
      salesPersons: [for (final r in persons) (id: r['id'] as String, name: r['name'] as String, designation: r['designation'] as String?)],
      designations: ({for (final r in persons) if ((r['designation'] as String?)?.trim().isNotEmpty == true) (r['designation'] as String).trim()}.toList()..sort()),
    );
  });

  /// The report (the ERP's planReport, domain SALES).
  Future<List<TargetReportRow>> report(SalesScope scope, {String? officeId, String? planId, String? salesPersonId, String? designation, DateTime? from, DateTime? to, bool byCustomerGroup = false}) =>
      SalesAccess.guard(() async {
    if (from != null && to != null && to.isBefore(from)) throw SalesException('From Date must be on or before To Date.');
    final plans = await _access.q(
      '''
      SELECT id::text AS id, "businessUnitId"::text AS unit, number, name, basis::text AS basis, "startDate"::text AS start, "endDate"::text AS "end"
        FROM sales_target_plans
       WHERE "businessUnitId" = @unit::uuid AND status::text = 'SUBMITTED' AND COALESCE(domain, 'SALES') = 'SALES'
             ${planId == null ? '' : 'AND id = @plan::uuid'} ${officeId == null ? '' : 'AND "officeId" = @office::uuid'}
             ${to == null ? '' : 'AND "startDate" <= @to::date'} ${from == null ? '' : 'AND "endDate" >= @from::date'}
       ORDER BY "startDate" DESC, number DESC''',
      {'unit': scope.unit.id, 'plan': planId, 'office': officeId, 'to': to == null ? null : salesDay(to), 'from': from == null ? null : salesDay(from)},
    );
    if (plans.isEmpty) return const [];
    final planIds = [for (final p in plans) p['id'] as String];
    final lines = await _access.q(
      'SELECT "planId"::text AS plan, "customerId"::text AS customer, "customerGroupId"::text AS "group", "itemId"::text AS item FROM sales_target_plan_lines WHERE "planId"::text = ANY(@ids::text[])',
      {'ids': planIds},
    );
    final assignments = await _access.q(
      '''
      SELECT a.id::text AS id, a."planId"::text AS plan, a."salesPersonId"::text AS person, sp.name, sp.designation, a."customerGroupId"::text AS "group", g.name AS "groupName",
             a."targetAmount"::float8 AS target, a."commissionBasis"::text AS "commissionBasis", a."commissionRate"::float8 AS rate, a."minimumCollection"::float8 AS minimum
        FROM sales_target_assignments a JOIN sales_persons sp ON sp.id = a."salesPersonId" LEFT JOIN customer_groups g ON g.id = a."customerGroupId"
       WHERE a."planId"::text = ANY(@ids::text[]) ORDER BY a."createdAt"''',
      {'ids': planIds},
    );
    final groupNames = {
      for (final g in await _access.q('SELECT id::text AS id, name FROM customer_groups WHERE "businessUnitId" = @unit::uuid', {'unit': scope.unit.id})) g['id'] as String: g['name'] as String,
    };

    final rows = <TargetReportRow>[];
    for (final plan in plans) {
      final id = plan['id'] as String;
      final own = [for (final l in lines) if (l['plan'] == id) l];
      final customerIds = {for (final l in own) ?l['customer'] as String?}.toList();
      final groupIds = {for (final l in own) ?l['group'] as String?}.toList();
      final itemIds = {for (final l in own) ?l['item'] as String?}.toList();
      final basis = plan['basis'] as String;
      for (final a in assignments.where((a) => a['plan'] == id)) {
        if (salesPersonId != null && a['person'] != salesPersonId) continue;
        final d = designation?.trim().toLowerCase() ?? '';
        if (d.isNotEmpty && !((a['designation'] as String?) ?? '').toLowerCase().contains(d)) continue;
        final params = {
          'unit': plan['unit'],
          'person': a['person'],
          'start': plan['start'],
          'end': plan['end'],
          'customers': customerIds,
          'groups': groupIds,
          'agroup': a['group'],
          'items': itemIds,
        };
        final customer = [
          if (customerIds.isNotEmpty) 'c.id::text = ANY(@customers::text[])',
          if (groupIds.isNotEmpty) 'c."customerGroupId"::text = ANY(@groups::text[])',
          if (a['group'] != null) 'c."customerGroupId" = @agroup::uuid',
        ].map((f) => 'AND $f').join(' ');
        // Sales value and quantity, only of the target's items when it names items.
        String value(String doc, String lineTable, String key) => itemIds.isEmpty
            ? 'SUM($doc."totalAmount")::float8 AS amount, SUM($doc."totalQty")::float8 AS qty'
            : '''SUM((SELECT COALESCE(SUM(l.amount), 0) FROM $lineTable l WHERE l."$key" = $doc.id AND l."itemId"::text = ANY(@items::text[])))::float8 AS amount,
                 SUM((SELECT COALESCE(SUM(l.qty), 0) FROM $lineTable l WHERE l."$key" = $doc.id AND l."itemId"::text = ANY(@items::text[])))::float8 AS qty''';
        final delivered = await _access.q(
          '''SELECT c."customerGroupId"::text AS "group", ${value('d', 'sales_delivery_lines', 'deliveryId')}
               FROM sales_deliveries d JOIN customers c ON c.id = d."customerId"
              WHERE d."businessUnitId" = @unit::uuid AND d.status::text = 'SUBMITTED' AND d."salesPersonId" = @person::uuid
                AND d."deliveryDate" BETWEEN @start::date AND @end::date $customer GROUP BY c."customerGroupId"''',
          params,
        );
        final returned = await _access.q(
          '''SELECT c."customerGroupId"::text AS "group", ${value('r', 'sales_return_lines', 'returnId')}
               FROM sales_returns r JOIN customers c ON c.id = r."customerId"
              WHERE r."businessUnitId" = @unit::uuid AND r.status::text = 'SUBMITTED' AND r."salesPersonId" = @person::uuid
                AND r."returnDate" BETWEEN @start::date AND @end::date $customer GROUP BY c."customerGroupId"''',
          params,
        );
        final collected = await _access.q(
          '''SELECT c."customerGroupId"::text AS "group", SUM(sc.amount)::float8 AS amount
               FROM sales_collections sc JOIN customers c ON c.id = sc."customerId"
              WHERE sc."businessUnitId" = @unit::uuid AND sc.status::text = 'SUBMITTED' AND sc."salesPersonId" = @person::uuid
                AND sc."collectionDate" BETWEEN @start::date AND @end::date $customer GROUP BY c."customerGroupId"''',
          params,
        );
        final buckets = <String, ({double amount, double qty, double collection})>{};
        void add(String? group, {double amount = 0, double qty = 0, double collection = 0}) {
          final key = byCustomerGroup ? (group ?? '') : '';
          final b = buckets[key] ?? (amount: 0.0, qty: 0.0, collection: 0.0);
          buckets[key] = (amount: b.amount + amount, qty: b.qty + qty, collection: b.collection + collection);
        }

        double n(Object? v) => (v as num?)?.toDouble() ?? 0;
        for (final r in delivered) {
          add(r['group'] as String?, amount: n(r['amount']), qty: n(r['qty']));
        }
        for (final r in returned) {
          add(r['group'] as String?, amount: -n(r['amount']), qty: -n(r['qty']));
        }
        for (final r in collected) {
          add(r['group'] as String?, collection: n(r['amount']));
        }
        if (buckets.isEmpty) add(null);

        final target = n(a['target']), rate = n(a['rate']), minimum = n(a['minimum']);
        for (final MapEntry(:key, value: v) in buckets.entries) {
          final achievedAmount = round2(v.amount);
          // A Collection target is met by the money collected; a sales target by sales (taka or quantity).
          final achieved = basis == 'COLLECTION' ? round2(v.collection) : (basis == 'QUANTITY' ? round3(v.qty) : achievedAmount);
          final collection = round2(v.collection);
          final earned = !byCustomerGroup && achieved >= target && collection >= minimum;
          rows.add(TargetReportRow(
            key: '${a['id']}:$key',
            planId: id,
            planNumber: plan['number'] as String,
            planName: plan['name'] as String,
            basis: basis,
            start: DateTime.parse(plan['start'] as String),
            end: DateTime.parse(plan['end'] as String),
            salesPersonId: a['person'] as String,
            salesPerson: a['name'] as String,
            designation: a['designation'] as String?,
            customerGroup: byCustomerGroup ? (key.isEmpty ? 'No group' : (groupNames[key] ?? 'Unknown')) : a['groupName'] as String?,
            target: target,
            achieved: achieved,
            achievedAmount: achievedAmount,
            percent: target > 0 ? (achieved / target * 10000).round() / 100 : 0,
            collection: collection,
            minimumCollection: minimum,
            commissionBasis: a['commissionBasis'] as String,
            commissionRate: rate,
            commission: earned ? (a['commissionBasis'] == 'AMOUNT' ? round2(rate) : round2(achievedAmount * rate / 100)) : 0,
            earned: earned,
            split: byCustomerGroup,
          ));
        }
      }
    }
    return rows;
  });
}

class TargetFilters {
  const TargetFilters({required this.plans, required this.salesPersons, required this.designations});
  final List<({String id, String name})> plans;
  final List<({String id, String name, String? designation})> salesPersons;
  final List<String> designations;
}

class TargetReportRow {
  const TargetReportRow({
    required this.key,
    required this.planId,
    required this.planNumber,
    required this.planName,
    required this.basis,
    required this.start,
    required this.end,
    required this.salesPersonId,
    required this.salesPerson,
    this.designation,
    this.customerGroup,
    required this.target,
    required this.achieved,
    required this.achievedAmount,
    required this.percent,
    required this.collection,
    required this.minimumCollection,
    required this.commissionBasis,
    required this.commissionRate,
    required this.commission,
    required this.earned,
    required this.split,
  });
  final String key, planId, planNumber, planName, basis, salesPersonId, salesPerson, commissionBasis;
  final String? designation, customerGroup;
  final DateTime start, end;
  final double target, achieved, achievedAmount, percent, collection, minimumCollection, commissionRate, commission;
  final bool earned;

  /// Broken down by customer group: no commission per row.
  final bool split;
}
