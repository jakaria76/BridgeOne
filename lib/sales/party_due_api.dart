import 'dart:math' as math;

import '../core/database.dart';
import 'collection_api.dart';
import 'report_api.dart' show SalesReportApi;
import 'sales_access.dart';
import 'sales_pricing.dart' show salesDay;

export 'sales_access.dart' show SalesException, SalesScope;

/// One party (customer or supplier) with what it still owes us (sale) or we owe it (purchase).
class PartyDue {
  const PartyDue({required this.id, required this.code, required this.name, required this.isSupplier, required this.sale, required this.purchase});
  final String id, code, name;
  final bool isSupplier;
  final double sale, purchase;
}

/// Customer Wise Due Report: the sale due of each customer (the ERP's invoice dues: approved
/// invoices dated in the range, less approved returns and collections applied to them) and the
/// purchase due of each supplier (the ERP's listSupplierPayables: goods receipts and ad-hoc bills
/// in the range, less completed returns and paid payments).
class PartyDueApi {
  PartyDueApi(this.db, {required this.userId, Query? query, this.now})
      : _access = SalesAccess(db, userId: userId, query: query),
        _tx = query;
  final Database db;
  final String userId;
  final SalesAccess _access;
  final Query? _tx;
  final DateTime? now;

  DateTime get today {
    final n = now ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  Future<SalesScope> scope() => _access.scope(page: SalesReportApi.page, title: 'Sales Report');

  /// [category]: null (all), 'CUSTOMER' or 'SUPPLIER'.
  Future<List<PartyDue>> load(SalesScope scope, {String? officeId, String? category, required DateTime from, required DateTime to}) => SalesAccess.guard(() async {
    if (to.isBefore(from)) throw SalesException('From Date must be on or before To Date.');
    final out = <PartyDue>[];
    if (category != 'SUPPLIER') {
      final dues = await SalesCollectionApi(db, userId: userId, query: _tx).dues(scope, officeId: officeId, asOf: to);
      final byCustomer = <String, ({String code, String name, double due})>{};
      for (final d in dues) {
        if (d.date.isBefore(from) || d.date.isAfter(to)) continue;
        final c = byCustomer[d.customerId];
        byCustomer[d.customerId] = (code: d.customerCode, name: d.customer, due: (c?.due ?? 0) + d.due);
      }
      for (final e in byCustomer.entries) {
        out.add(PartyDue(id: e.key, code: e.value.code, name: e.value.name, isSupplier: false, sale: (e.value.due * 100).round() / 100, purchase: 0));
      }
    }
    if (category != 'CUSTOMER') {
      final p = {'unit': scope.unit.id, 'from': salesDay(from), 'to': salesDay(to), 'office': officeId};
      final office = officeId == null ? '' : 'AND "officeId" = @office::uuid';
      Future<Map<String, double>> sum(String sql) async => {for (final r in await _access.q(sql, p)) r['s'] as String: (r['a'] as num).toDouble()};
      final purchased = await sum(
        '''SELECT "supplierId"::text AS s, SUM("totalAmount")::float8 AS a FROM goods_receipts
            WHERE "businessUnitId" = @unit::uuid AND status::text IN ('RECEIVED', 'INSPECTED') AND "receiveDate" BETWEEN @from::date AND @to::date $office GROUP BY 1''',
      );
      final billed = await sum(
        '''SELECT "supplierId"::text AS s, SUM(amount)::float8 AS a FROM supplier_bills
            WHERE "businessUnitId" = @unit::uuid AND "receiptId" IS NULL AND status::text <> 'CANCELLED' AND "billDate" BETWEEN @from::date AND @to::date GROUP BY 1''',
      );
      final returned = await sum(
        '''SELECT "supplierId"::text AS s, SUM("totalAmount")::float8 AS a FROM purchase_returns
            WHERE "businessUnitId" = @unit::uuid AND status::text = 'COMPLETED' AND "returnDate" BETWEEN @from::date AND @to::date $office GROUP BY 1''',
      );
      final paid = await sum(
        '''SELECT "supplierId"::text AS s, SUM(amount)::float8 AS a FROM supplier_payments
            WHERE "businessUnitId" = @unit::uuid AND status::text = 'PAID' AND "paymentDate" BETWEEN @from::date AND @to::date $office GROUP BY 1''',
      );
      final ids = {...purchased.keys, ...billed.keys};
      if (ids.isNotEmpty) {
        for (final s in await _access.q('SELECT id::text AS id, code, name FROM suppliers WHERE id::text = ANY(@ids::text[]) AND "isActive" ORDER BY name', {'ids': ids.toList()})) {
          final id = s['id'] as String;
          final due = math.max(0.0, (purchased[id] ?? 0) + (billed[id] ?? 0) - (returned[id] ?? 0) - (paid[id] ?? 0));
          out.add(PartyDue(id: id, code: s['code'] as String? ?? '', name: s['name'] as String, isSupplier: true, sale: 0, purchase: (due * 100).round() / 100));
        }
      }
    }
    out.removeWhere((r) => r.sale <= 0 && r.purchase <= 0);
    out.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return out;
  });
}
