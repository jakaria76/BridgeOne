import '../core/database.dart';
import '../sales/sales_access.dart';
import '../sales/sales_pricing.dart' show salesDay;

export '../sales/sales_access.dart' show SalesException, SalesScope;

double _r2(double v) => (v * 100).roundToDouble() / 100;

/// A row of Financial Ratio Analysis.
class RatioRow {
  const RatioRow(this.sl, this.name, this.std, this.value, this.metric, {this.header = false, this.added = false});
  final String sl, name, std, metric;
  final double value;
  final bool header;

  /// Not in the ERP's ratio list (worked out here with the usual formula from the same figures).
  final bool added;
}

class AccountsDashboard {
  const AccountsDashboard({
    required this.from,
    required this.to,
    required this.year,
    required this.payable,
    required this.receivable,
    required this.cashInHand,
    required this.cashAtBank,
    required this.income,
    required this.expense,
    required this.periodCashInHand,
    required this.periodCashAtBank,
    required this.opening,
    required this.receive,
    required this.payments,
    required this.closing,
    required this.ratios,
    required this.monthly,
    this.cogs = 0,
    this.inventory = 0,
    this.trend = const [],
    this.topExpenses = const [],
  });
  final DateTime from, to;
  final int year;
  final double payable, receivable, cashInHand, cashAtBank, income, expense, periodCashInHand, periodCashAtBank, opening, receive, payments, closing;
  final List<RatioRow> ratios;
  final List<({String month, double income, double expense})> monthly;

  /// The period's cost of sales, and the inventory balance as on the To Date.
  final double cogs, inventory;

  /// The 12 months up to the To Date's month, oldest first ("Jan 2026"): ledger income and
  /// expense, and (as the ERP's home) submitted sales deliveries and purchase orders.
  final List<({String month, double income, double expense, double sales, double purchase})> trend;

  /// The period's expense accounts, biggest first (cost of sales left out).
  final List<({String name, double amount})> topExpenses;

  double get revenue => income;
  double get grossProfit => income - cogs;
  double get netProfit => income - expense;
}

class _Acc {
  _Acc(this.r)
    : id = r['id'] as String,
      code = r['code'] as String,
      name = r['name'] as String,
      type = (r['type'] as String? ?? '').toUpperCase(),
      sub = (r['sub'] as String? ?? '').toUpperCase(),
      debitNormal = (r['normal'] as String? ?? '').toUpperCase() == 'DEBIT',
      isGroup = r['isGroup'] == true,
      officeId = r['officeId'] as String?,
      opening = (r['opening'] as num?)?.toDouble() ?? 0,
      current = (r['current'] as num?)?.toDouble() ?? 0;
  final Map<String, dynamic> r;
  final String id, code, name, type, sub;
  final bool debitNormal, isGroup;
  final String? officeId;
  final double opening, current;

  late final String _n = name.toLowerCase();
  // The ERP's classifyGlAccount.
  late final bool cashInHand = sub == 'CASH_IN_HAND' || code == '1110' || code.startsWith('10101') || (type == 'ASSET' && _n.contains('cash in hand'));
  late final bool cashAtBank = sub == 'CASH_AT_BANK' || code == '1120' || code.startsWith('10102') || (type == 'ASSET' && (_n.contains('cash at bank') || _n.contains('bank')));
  late final bool receivable = sub == 'ACCOUNTS_RECEIVABLE' || code == '1210' || code.startsWith('102') || (type == 'ASSET' && _n.contains('receivable'));
  late final bool payable = sub == 'ACCOUNTS_PAYABLE' || code == '2110' || code.startsWith('301') || (type == 'LIABILITY' && _n.contains('payable'));
  late final bool inventory = sub == 'INVENTORY' || code == '1310' || code.startsWith('103') || (type == 'ASSET' && (_n.contains('inventory') || _n.contains('stock')));
  late final bool cogs = sub == 'COGS' || code == '5100' || code.startsWith('7') || _n.contains('cost of goods') || _n.contains('cost of sales');
  late final bool currentAsset = type == 'ASSET' && (sub.contains('CURRENT_ASSET') || const {'CASH_IN_HAND', 'CASH_AT_BANK', 'ACCOUNTS_RECEIVABLE', 'INVENTORY', 'ADVANCE_PREPAYMENT'}.contains(sub) || code.startsWith('1')) && !code.startsWith('2');
  late final bool currentLiability = type == 'LIABILITY' && (sub.contains('CURRENT_LIABILITY') || const {'ACCOUNTS_PAYABLE', 'TAX_PAYABLE', 'ACCRUED_LIABILITY'}.contains(sub) || code.startsWith('3') || code == '2110');
  late final bool interest = type == 'EXPENSE' && _n.contains('interest');
}

/// Accounts › Accounts Dashboard, ported from the ERP's computeAccountsDashboard
/// (lib/accounting/accounts-service.ts): balances as on the To Date from each account's opening
/// balance and the POSTED journal vouchers of the offices this login may see, the period's
/// income, expense and cash movement, the financial ratios and the monthly statistics.
class AccountsDashboardApi {
  AccountsDashboardApi(this.db, {required this.userId, Query? query, this.now}) : _access = SalesAccess(db, userId: userId, query: query);
  final Database db;
  final String userId;
  final SalesAccess _access;
  final DateTime? now;

  static const page = '/accounts';
  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  DateTime get today {
    final n = now ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Accounts Dashboard');

  /// [officeId] null = every office this login may see.
  Future<AccountsDashboard> load(SalesScope scope, {String? officeId, DateTime? from, DateTime? to, int? year}) => SalesAccess.guard(() async {
    final t = today;
    final toDate = to ?? t;
    final fromDate = from ?? DateTime(t.year, t.month, 1);
    if (toDate.isBefore(fromDate)) throw SalesException('From Date must be on or before To Date.');
    final y = year ?? toDate.year;
    if (officeId != null && !scope.offices.any((o) => o.id == officeId)) throw SalesException('You do not have access to this office.');
    // Office scoped as in the ERP: one office, or the offices of the active business unit this login may see.
    final allowed = officeId != null ? {officeId} : {for (final o in scope.offices) o.id};

    final accounts = [
      for (final r in await _access.q('''
      SELECT id::text AS id, code, name, "accountType" AS type, "accountSubtype" AS sub, "normalBalance" AS normal, "isGroup", "officeId"::text AS "officeId",
             "openingBalance"::float8 AS opening, "currentBalance"::float8 AS current
        FROM accounts WHERE lower(status) = 'active' ORDER BY code'''))
        _Acc(r),
    ];
    final byId = {for (final a in accounts) a.id: a};
    final byCode = {for (final a in accounts) a.code: a};
    final lines = await _access.q(
      '''
      SELECT v."transactionDate"::date::text AS date, l."accountId"::text AS account, l."accountCode" AS code, l.debit::float8 AS debit, l.credit::float8 AS credit
        FROM journal_vouchers v JOIN journal_voucher_lines l ON l."voucherId" = v.id
       WHERE v.status = 'POSTED' AND v."officeId"::text = ANY(@offices::text[])''',
      {'offices': allowed.toList()},
    );
    final voucherCount = (await _access.one("SELECT count(*)::int AS n FROM journal_vouchers WHERE status = 'POSTED' AND \"officeId\"::text = ANY(@offices::text[])", {'offices': allowed.toList()}))!['n'] as int;

    final leaf = [
      for (final a in accounts)
        if (!a.isGroup) a,
    ];
    final balance = <String, double>{}, openingBefore = <String, double>{};
    for (final a in leaf) {
      final inScope = a.officeId != null && allowed.contains(a.officeId);
      balance[a.id] = inScope ? a.opening : 0;
      openingBefore[a.id] = inScope ? a.opening : 0;
    }
    final fromKey = salesDay(fromDate), toKey = salesDay(toDate);
    var income = 0.0, expense = 0.0, cogs = 0.0, cashNet = 0.0, bankNet = 0.0, receive = 0.0, payments = 0.0;
    final monthlyIncome = List.filled(12, 0.0), monthlyExpense = List.filled(12, 0.0);
    // The last 12 months, by month number from year 0, up to the To Date's month.
    final lastMonth = toDate.year * 12 + toDate.month - 1;
    final trendIncome = List.filled(12, 0.0), trendExpense = List.filled(12, 0.0);
    final byExpense = <String, double>{};
    final trendSales = List.filled(12, 0.0), trendPurchase = List.filled(12, 0.0);
    final trendFrom = DateTime((lastMonth - 11) ~/ 12, (lastMonth - 11) % 12 + 1, 1);
    final unitIds = [for (final u in await _access.units()) u.id];
    if (unitIds.isNotEmpty) {
      for (final r in await _access.q(
        '''
        SELECT 's' AS kind, to_char("deliveryDate", 'YYYY-MM') AS month, sum("totalAmount")::float8 AS total FROM sales_deliveries
         WHERE status::text = 'SUBMITTED' AND "businessUnitId"::text = ANY(@units::text[]) AND "deliveryDate" >= @from::date AND "deliveryDate" < (@to::date + 1)
         GROUP BY 2
        UNION ALL
        SELECT 'p', to_char("orderDate", 'YYYY-MM'), sum("totalAmount")::float8 FROM purchase_orders
         WHERE status::text NOT IN ('DRAFT', 'CANCELLED') AND "businessUnitId"::text = ANY(@units::text[]) AND "orderDate" >= @from::date AND "orderDate" < (@to::date + 1)
         GROUP BY 2''',
        {'units': unitIds, 'from': salesDay(trendFrom), 'to': toKey},
      )) {
        final m = r['month'] as String;
        final slot = int.parse(m.substring(0, 4)) * 12 + int.parse(m.substring(5, 7)) - 1 - (lastMonth - 11);
        if (slot < 0 || slot > 11) continue;
        final total = (r['total'] as num?)?.toDouble() ?? 0;
        if (r['kind'] == 's') {
          trendSales[slot] += total;
        } else {
          trendPurchase[slot] += total;
        }
      }
    }
    for (final l in lines) {
      final a = (l['account'] == null ? null : byId[l['account']]) ?? byCode[l['code']];
      if (a == null) continue;
      final date = l['date'] as String;
      final debit = (l['debit'] as num).toDouble(), credit = (l['credit'] as num).toDouble();
      final signed = a.debitNormal ? debit - credit : credit - debit;
      if (date.compareTo(toKey) <= 0) balance[a.id] = (balance[a.id] ?? 0) + signed;
      if (date.compareTo(fromKey) < 0) openingBefore[a.id] = (openingBefore[a.id] ?? 0) + signed;
      if (date.compareTo(fromKey) >= 0 && date.compareTo(toKey) <= 0) {
        if (a.type == 'REVENUE') income += credit - debit;
        if (a.type == 'EXPENSE') {
          expense += debit - credit;
          if (a.cogs) {
            cogs += debit - credit;
          } else {
            byExpense[a.name] = (byExpense[a.name] ?? 0) + debit - credit;
          }
        }
        if (a.cashInHand) {
          cashNet += debit - credit;
          receive += debit;
          payments += credit;
        } else if (a.cashAtBank) {
          bankNet += debit - credit;
          receive += debit;
          payments += credit;
        }
      }
      final slot = int.parse(date.substring(0, 4)) * 12 + int.parse(date.substring(5, 7)) - 1 - (lastMonth - 11);
      if (slot >= 0 && slot < 12 && date.compareTo(toKey) <= 0) {
        if (a.type == 'REVENUE') trendIncome[slot] += credit - debit;
        if (a.type == 'EXPENSE') trendExpense[slot] += debit - credit;
      }
      if (int.parse(date.substring(0, 4)) == y) {
        final m = int.parse(date.substring(5, 7)) - 1;
        if (a.type == 'REVENUE') monthlyIncome[m] += credit - debit;
        if (a.type == 'EXPENSE') monthlyExpense[m] += debit - credit;
      }
    }

    var cash = 0.0, bank = 0.0, pay = 0.0, rec = 0.0, inv = 0.0, ca = 0.0, cl = 0.0, assets = 0.0, equity = 0.0, liabilities = 0.0, revenueAll = 0.0, cogsAll = 0.0, expenseAll = 0.0, openingCash = 0.0, interest = 0.0;
    for (final a in leaf) {
      final b = balance[a.id] ?? 0;
      if (a.cashInHand) cash += b;
      if (a.cashAtBank) bank += b;
      if (a.receivable) rec += b;
      if (a.payable) pay += b;
      if (a.inventory) inv += b;
      if (a.currentAsset) ca += b;
      if (a.currentLiability) cl += b;
      if (a.type == 'ASSET') assets += b;
      if (a.type == 'EQUITY') equity += b;
      if (a.type == 'LIABILITY') liabilities += b;
      if (a.type == 'REVENUE') revenueAll += b;
      if (a.type == 'EXPENSE') {
        expenseAll += b;
        if (a.cogs) cogsAll += b;
      }
      if (a.interest) interest += b;
      if (a.cashInHand || a.cashAtBank) openingCash += openingBefore[a.id] ?? 0;
    }
    final closing = _r2(cash + bank);
    final opening = voucherCount == 0 ? closing : _r2(openingCash);

    // Ratios (the ERP's list, then the rest of the usual set from the same figures).
    final rev = income != 0 ? income : revenueAll;
    final cogsR = cogs != 0 ? cogs : cogsAll;
    final exp = expense != 0 ? expense : expenseAll;
    final gross = rev - cogsR, net = rev - exp;
    double div(double a, double b) => b > 0 ? a / b : 0;
    final effEquity = equity > 0 ? equity : (assets - cl).clamp(0, double.infinity).toDouble();
    final days = toDate.difference(fromDate).inDays + 1;
    final arTurn = div(rev, rec), invTurn = div(cogsR, inv), apTurn = div(cogsR, pay);
    final dso = arTurn > 0 ? days / arTurn : 0.0, dio = invTurn > 0 ? days / invTurn : 0.0, dpo = apTurn > 0 ? days / apTurn : 0.0;
    final fixedAssets = assets - ca;
    final ratios = [
      const RatioRow('1', 'Liquidity Analysis Ratios:', '', 0, '', header: true),
      RatioRow('1.01', 'Quick Ratio', '1:1', div(ca - inv, cl), 'Times'),
      RatioRow('1.02', 'Current Ratio', '2:1', div(ca, cl), 'Times'),
      RatioRow('1.03', 'Net Working Capital Ratio', '1:1', div(ca - cl, cl), 'Times'),
      const RatioRow('2', 'Profitability Analysis Ratios:', '', 0, '', header: true),
      RatioRow('2.01', 'Gross Profit Ratio', '30', rev > 0 ? gross / rev * 100 : 0, 'Percent'),
      RatioRow('2.02', 'Net Profit Ratio/Return On Sales', '10-15', rev > 0 ? net / rev * 100 : 0, 'Percent'),
      RatioRow('2.03', 'Operating Cash Flow Ratio (OCF)', '', div(receive - payments, cl) * 100, 'Percent'),
      RatioRow('2.04', 'Operating Profit Ratio', '15-18', rev > 0 ? (rev - exp) / rev * 100 : 0, 'Percent'),
      RatioRow('2.05', 'Return on Assets (ROA)', '6', div(net, assets) * 100, 'Percent'),
      RatioRow('2.06', 'Return on Equity (ROE)', '15', div(net, effEquity) * 100, 'Percent'),
      const RatioRow('3', 'Activity Analysis Ratios/Management Efficiency Ratios:', '', 0, '', header: true),
      RatioRow('3.01', 'Asset Turnover Ratio', '2', div(rev, assets), 'Times'),
      RatioRow('3.02', 'Fixed Asset Turnover Ratio', '', div(rev, fixedAssets), 'Times', added: true),
      RatioRow('3.03', 'Inventory Turnover Ratio', '10-15', invTurn, 'Times', added: true),
      RatioRow('3.04', 'Accounts Receivable Turnover Ratio', '9', arTurn, 'Times', added: true),
      RatioRow('3.05', 'Accounts Payable Turnover Ratio', '6', apTurn, 'Times', added: true),
      RatioRow('3.06', 'Working Capital Turnover Ratio', '1.5-2.0', div(rev, ca - cl), 'Times', added: true),
      RatioRow('3.07', 'Days Sales Outstanding Ratio', '<45', dso, 'Days', added: true),
      RatioRow('3.08', 'Days Inventory Outstanding Ratio', '6-8', dio, 'Days', added: true),
      RatioRow('3.09', 'Days Payable Outstanding Ratio', '>60', dpo, 'Days', added: true),
      RatioRow('3.10', 'Operating Cycle Ratio', '', dso + dio, 'Days', added: true),
      RatioRow('3.11', 'Cash Conversion Cycle Ratio', '', dso + dio - dpo, 'Days', added: true),
      const RatioRow('4', 'Capital Structure Analysis / leverage Ratios:', '', 0, '', header: true),
      RatioRow('4.01', 'Debt to Asset Ratio', '', div(liabilities, assets), 'Times', added: true),
      RatioRow('4.02', 'Debt to Equity Ratio', '', div(liabilities, effEquity), 'Times', added: true),
      RatioRow('4.03', 'Debt to Capital Ratio', '', div(liabilities, liabilities + effEquity), 'Times', added: true),
      RatioRow('4.04', 'Debt to EBITDA Ratio', '', div(liabilities, rev - exp + interest), 'Times', added: true),
      RatioRow('4.05', 'Asset to Equity Ratio', '', div(assets, effEquity), 'Times', added: true),
      RatioRow('4.06', 'Interest Coverage Ratio', '>2', div(rev - exp + interest, interest), 'Times', added: true),
    ];
    return AccountsDashboard(
      from: fromDate,
      to: toDate,
      year: y,
      payable: _r2(pay),
      receivable: _r2(rec),
      cashInHand: _r2(cash),
      cashAtBank: _r2(bank),
      income: _r2(income),
      expense: _r2(expense),
      periodCashInHand: _r2(cashNet),
      periodCashAtBank: _r2(bankNet),
      opening: opening,
      receive: _r2(receive),
      payments: _r2(payments),
      closing: closing,
      ratios: [for (final r in ratios) r.header ? r : RatioRow(r.sl, r.name, r.std, r.value.isFinite ? _r2(r.value) : 0, r.metric, added: r.added)],
      monthly: [for (var m = 0; m < 12; m++) (month: _months[m], income: _r2(monthlyIncome[m]), expense: _r2(monthlyExpense[m]))],
      cogs: _r2(cogs),
      inventory: _r2(inv),
      trend: [for (var i = 0; i < 12; i++) (month: '${_months[(lastMonth - 11 + i) % 12]} ${(lastMonth - 11 + i) ~/ 12}', income: _r2(trendIncome[i]), expense: _r2(trendExpense[i]), sales: _r2(trendSales[i]), purchase: _r2(trendPurchase[i]))],
      topExpenses: [for (final e in (byExpense.entries.where((e) => e.value >= 0.005).toList()..sort((a, b) => b.value.compareTo(a.value)))) (name: e.key, amount: _r2(e.value))],
    );
  });

  /// Years with posted vouchers, for the Monthly Statistics year list.
  Future<List<int>> years(SalesScope scope) => SalesAccess.guard(() async {
    final rows = await _access.q("SELECT DISTINCT EXTRACT(YEAR FROM \"transactionDate\")::int AS y FROM journal_vouchers WHERE status = 'POSTED' AND \"officeId\"::text = ANY(@offices::text[]) ORDER BY 1 DESC", {
      'offices': [for (final o in scope.offices) o.id],
    });
    final out = {today.year, for (final r in rows) r['y'] as int}.toList()..sort((a, b) => b.compareTo(a));
    return out;
  });
}
