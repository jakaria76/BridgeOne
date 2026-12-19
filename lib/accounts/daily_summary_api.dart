import 'dart:math' as math;

import '../core/database.dart';
import '../sales/sales_access.dart';
import '../sales/sales_pricing.dart' show salesDay;

export '../sales/sales_access.dart' show SalesException, SalesScope;

typedef Balances = ({double balance, double receivable, double payable, double bank, double stockQty});

class DailySummary {
  const DailySummary({required this.from, required this.to, required this.opening, required this.closing, required this.purchaseCash, required this.purchaseCredit, required this.purchaseReturn, required this.salesCash, required this.salesCredit, required this.salesReturn, required this.salesCollection, required this.otherCollection, required this.purchasePayment, required this.otherPayment});
  final DateTime from, to;
  final Balances opening, closing;
  final double purchaseCash, purchaseCredit, purchaseReturn, salesCash, salesCredit, salesReturn, salesCollection, otherCollection, purchasePayment, otherPayment;
}

/// Accounts › Other Reports › Daily Summary Report, ported from the ERP's
/// /api/accounts/other-reports DAILY_SUMMARY: opening and closing balances (cash, receivable,
/// payable, bank, stock quantity) from the accounts' opening balances and posted / approved
/// journal vouchers, and the period's sales, purchases, collections and payments.
class DailySummaryApi {
  DailySummaryApi(this.db, {required this.userId, Query? query, this.now}) : _access = SalesAccess(db, userId: userId, query: query);
  final Database db;
  final String userId;
  final SalesAccess _access;
  final DateTime? now;

  static const page = '/accounts/other-reports';

  DateTime get today {
    final n = now ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Daily Summary Report');

  /// [officeId] narrows vouchers and documents to one office (null: the unit's offices this login may see).
  Future<DailySummary> load(SalesScope scope, {String? officeId, DateTime? from, DateTime? to}) => SalesAccess.guard(() async {
    final t = today;
    final toDate = to ?? t, fromDate = from ?? DateTime(t.year, t.month, 1);
    if (toDate.isBefore(fromDate)) throw SalesException('From Date must be on or before To Date.');
    if (officeId != null && !scope.offices.any((o) => o.id == officeId)) throw SalesException('You do not have access to this office.');
    final offices = officeId != null ? [officeId] : [for (final o in scope.offices) o.id];
    final p = {'unit': scope.unit.id, 'offices': offices, 'from': salesDay(fromDate), 'to': salesDay(toDate), 'office': officeId};
    final docOffice = officeId == null ? '' : 'AND "officeId" = @office::uuid';

    // Accounts shared by every unit (no office) or owned by one of these offices.
    final accounts = await _access.q(
      '''SELECT id::text AS id, name, "accountType" AS type, COALESCE("accountSubtype", '') AS sub, COALESCE("openingBalance", 0)::float8 AS opening, "officeId"::text AS office
           FROM accounts WHERE NOT "isGroup" AND status = 'ACTIVE' AND ("officeId" IS NULL OR "officeId"::text = ANY(@offices::text[]))''',
      p,
    );
    final allBanks = await _access.q('SELECT "glAccountId"::text AS gl, COALESCE("currentBalance", 0)::float8 AS current FROM bank_accounts WHERE "isActive" AND "businessUnitId" = @unit::uuid', p);
    Future<Map<String, double>> net(String cmp) async => {
          for (final r in await _access.q(
            '''SELECT l."accountId"::text AS id, SUM(l.debit - l.credit)::float8 AS net FROM journal_voucher_lines l JOIN journal_vouchers v ON v.id = l."voucherId"
                WHERE v.status IN ('POSTED', 'APPROVED') AND v."officeId"::text = ANY(@offices::text[]) AND v."transactionDate"::date $cmp AND l."accountId" IS NOT NULL GROUP BY 1''',
            p,
          ))
            r['id'] as String: (r['net'] as num).toDouble(),
        };
    final before = await net('< @from::date'), upTo = await net('<= @to::date');

    // One office: only the bank accounts whose GL belongs to it (as the Accounts Dashboard scopes banks).
    final banks = officeId == null ? allBanks : [for (final b in allBanks) if (b['gl'] != null && accounts.any((a) => a['id'] == b['gl'] && a['office'] == officeId)) b];
    final linked = {for (final b in allBanks) ?b['gl'] as String?};
    final byId = {for (final a in accounts) a['id'] as String: a};
    double balAt(Map<String, dynamic> a, Map<String, double> n) => (a['opening'] as num).toDouble() + (n[a['id']] ?? 0);
    bool has(Map<String, dynamic> a, String word) => RegExp(word, caseSensitive: false).hasMatch('${a['name']} ${a['sub']}');
    final cash = [for (final a in accounts) if (a['type'] == 'ASSET' && !linked.contains(a['id']) && has(a, 'cash') && !RegExp('bank', caseSensitive: false).hasMatch(a['sub'] as String)) a];
    final ar = [for (final a in accounts) if (a['type'] == 'ASSET' && has(a, 'receivable')) a];
    final ap = [for (final a in accounts) if (a['type'] == 'LIABILITY' && has(a, 'payable')) a];
    double sum(List<Map<String, dynamic>> list, Map<String, double> n) => list.fold(0.0, (s, a) => s + balAt(a, n));
    double bankAt(Map<String, double> n) => banks.fold(0.0, (s, b) {
          final gl = b['gl'] == null ? null : byId[b['gl']];
          return s + (gl != null ? balAt(gl, n) : (b['current'] as num).toDouble());
        });

    // Stock quantity of the unit (one office: its warehouses).
    Future<double> stock(String cmp) async => ((await _access.one(
          '''SELECT COALESCE(SUM(s.qty), 0)::float8 AS q FROM stock_entries s ${officeId == null ? '' : 'JOIN warehouses w ON w.id = s."warehouseId"'}
              WHERE s."businessUnitId" = @unit::uuid AND s."postingDate" $cmp ${officeId == null ? '' : 'AND w."officeId" = @office::uuid'}''',
          p,
        ))!['q'] as num)
            .toDouble();

    Balances balances(Map<String, double> n, double qty) => (balance: sum(cash, n), receivable: sum(ar, n), payable: sum(ap, n), bank: bankAt(n), stockQty: qty);

    var purchaseCash = 0.0, purchaseCredit = 0.0;
    for (final g in await _access.q(
      '''SELECT g."totalAmount"::float8 AS total, (SELECT COALESCE(SUM(sp.amount), 0) FROM supplier_payments sp WHERE sp."receiptId" = g.id AND sp.status::text = 'PAID')::float8 AS paid
           FROM goods_receipts g WHERE g."businessUnitId" = @unit::uuid AND g.status::text <> 'CANCELLED' AND g."receiveDate" BETWEEN @from::date AND @to::date ${officeId == null ? '' : 'AND g."officeId" = @office::uuid'}''',
      p,
    )) {
      final total = (g['total'] as num).toDouble(), paid = math.min(total, (g['paid'] as num).toDouble());
      purchaseCash += paid;
      purchaseCredit += math.max(0, total - paid);
    }
    var salesCash = 0.0, salesCredit = 0.0;
    for (final d in await _access.q(
      '''SELECT "totalAmount"::float8 AS total, "paidAmount"::float8 AS paid, "paymentMethod"::text AS method FROM sales_deliveries
          WHERE "businessUnitId" = @unit::uuid AND status::text = 'SUBMITTED' AND "deliveryDate" BETWEEN @from::date AND @to::date $docOffice''',
      p,
    )) {
      final total = (d['total'] as num).toDouble(), paidAmount = (d['paid'] as num).toDouble();
      final paid = d['method'] == 'CASH' && paidAmount == 0 ? total : math.min(total, paidAmount);
      salesCash += paid;
      salesCredit += math.max(0, total - paid);
    }
    Future<double> total(String sql) async => ((await _access.one(sql, p))!['s'] as num).toDouble();
    final purchaseReturn = await total(
      '''SELECT COALESCE(SUM("totalAmount"), 0)::float8 AS s FROM purchase_returns WHERE "businessUnitId" = @unit::uuid AND status::text <> 'CANCELLED' AND "returnDate" BETWEEN @from::date AND @to::date $docOffice''',
    );
    final salesReturn = await total(
      '''SELECT COALESCE(SUM("totalAmount"), 0)::float8 AS s FROM sales_returns WHERE "businessUnitId" = @unit::uuid AND status::text = 'SUBMITTED' AND "returnDate" BETWEEN @from::date AND @to::date $docOffice''',
    );
    final collection = await total(
      '''SELECT COALESCE(SUM(amount), 0)::float8 AS s FROM sales_collections WHERE "businessUnitId" = @unit::uuid AND status::text = 'SUBMITTED' AND "collectionDate" BETWEEN @from::date AND @to::date $docOffice''',
    );
    final purchasePayment = await total(
      '''SELECT COALESCE(SUM(amount), 0)::float8 AS s FROM supplier_payments WHERE "businessUnitId" = @unit::uuid AND status::text = 'PAID' AND "paymentDate" BETWEEN @from::date AND @to::date $docOffice''',
    );
    final otherPayment = await total(
      '''SELECT COALESCE(SUM(amount), 0)::float8 AS s FROM expense_records WHERE "officeId"::text = ANY(@offices::text[]) AND status = 'PAID' AND date BETWEEN @from::date AND @to::date''',
    );
    return DailySummary(
      from: fromDate,
      to: toDate,
      opening: balances(before, await stock('< @from::date')),
      closing: balances(upTo, await stock('<= @to::date')),
      purchaseCash: purchaseCash,
      purchaseCredit: purchaseCredit,
      purchaseReturn: purchaseReturn,
      salesCash: salesCash,
      salesCredit: salesCredit,
      salesReturn: salesReturn,
      salesCollection: collection,
      otherCollection: 0,
      purchasePayment: purchasePayment,
      otherPayment: otherPayment,
    );
  });
}
