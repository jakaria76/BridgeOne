import '../approvals/approval_engine.dart';
import '../core/database.dart';
import '../rtm/order_api.dart' show officeSerialCode;
import '../sales/sales_access.dart' show SalesAccess;
import '../sales/sales_pricing.dart' show salesDay;

class ExpenseException implements Exception {
  ExpenseException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The signed-in employee the records are for.
typedef ExpenseSelf = ({String id, String name, String? code, String? department, String officeId, String office, String unit});

class ExpenseLineInput {
  const ExpenseLineInput({required this.accountId, required this.accountLabel, required this.amount, required this.date, this.remarks = ''});
  final String accountId, accountLabel;
  final double amount;
  final DateTime date;
  final String remarks;
}

class ExpenseRow {
  const ExpenseRow({required this.id, required this.number, required this.kind, required this.type, required this.account, required this.amount, required this.settled, required this.date, required this.status, this.stage, this.description, required this.lines});
  final String id, number, kind, type, account, status;
  final String? stage, description;
  final double amount, settled;
  final DateTime date;
  final List<({String account, double amount, DateTime date, String? remarks})> lines;

  String get statusLabel => switch (status.toUpperCase()) {
        'PENDING' => 'Pending',
        'APPROVED' => 'Approved',
        'PAID' => 'Paid',
        'REJECTED' => 'Rejected',
        'CANCELLED' => 'Cancelled',
        'SETTLED' => 'Settled',
        _ => status,
      };
}

/// Accounts › Expense and Advance for the signed-in employee, ported from the ERP's
/// expense.service.ts createExpenseRecord (the /api/accounts/expenses POST the ERP's
/// Expense/Advance page uses): an expense with one or more GL lines (its amount is their total) or
/// an advance request, numbered `EXP-` / `ADV-<office><YY><MM><00001>`, PENDING while an "Expense"
/// (or "Advance") approval stage applies to it, otherwise APPROVED. Nothing is posted to the books
/// until accounts pays it.
class ExpenseApi {
  ExpenseApi(this.db, {required this.userId, Query? query, this.now}) : _q = query ?? db.query, _tx = query;
  final Database db;
  final String userId;
  final Query _q;
  final Query? _tx;
  final DateTime? now;

  DateTime get today {
    final n = now ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DbException catch (e) {
      throw ExpenseException(e.message);
    } on ApprovalException catch (e) {
      throw ExpenseException(e.message);
    }
  }

  /// The ERP's page for it, as Permission Groups key it.
  static const page = '/accounts/expenses';

  Future<bool> may(String action) => _guard(() => SalesAccess(db, userId: userId, query: _q).may(page, action));

  Future<void> _need(String action) async {
    if (await may(action)) return;
    throw ExpenseException(action == 'view' ? 'You do not have access to Expense & Advance. Ask your administrator for it.' : 'You do not have the Create permission on Expense & Advance. Ask your administrator for it.');
  }

  Future<ExpenseSelf> self() => _guard(() async {
    final r = (await _q(
      '''SELECT e.id::text AS id, e.name, e."employeeCode" AS code, e.department, e."officeId"::text AS "officeId", o.name AS office, o."businessUnitId"::text AS unit
           FROM employees e JOIN offices o ON o.id = e."officeId" WHERE e."userId" = @u ORDER BY e."isActive" DESC LIMIT 1''',
      {'u': userId},
    ))
        .firstOrNull;
    if (r == null) throw ExpenseException('Your login is not linked to an employee. Ask HR to link it.');
    return (id: r['id'] as String, name: r['name'] as String, code: r['code'] as String?, department: r['department'] as String?, officeId: r['officeId'] as String, office: r['office'] as String, unit: r['unit'] as String);
  });

  /// The employee's expenses or advances, newest first, with the approval stage they wait at.
  Future<List<ExpenseRow>> list(ExpenseSelf me, {required String kind}) => _guard(() async {
    await _need('view');
    final rows = await _q(
      '''SELECT id::text AS id, "expenseNumber" AS number, "recordKind" AS kind, "expenseType" AS type, "accountName" AS account, amount::float8 AS amount,
                "settledAmount"::float8 AS settled, date, status, description
           FROM expense_records WHERE "employeeId" = @e::uuid AND "recordKind" = @kind ORDER BY date DESC, "createdAt" DESC LIMIT 500''',
      {'e': me.id, 'kind': kind},
    );
    final ids = [for (final r in rows) r['id'] as String];
    final lines = ids.isEmpty
        ? const <Map<String, dynamic>>[]
        : await _q('SELECT "expenseId"::text AS e, "accountName" AS account, amount::float8 AS amount, date, remarks FROM expense_lines WHERE "expenseId"::text = ANY(@ids::text[]) ORDER BY "lineNo"', {'ids': ids});
    final pending = [for (final r in rows) if ((r['status'] as String).toUpperCase() == 'PENDING') r];
    final pipeline = pending.isEmpty ? null : (await loadPipelines(_q, ['Expense']))['Expense'];
    final stored = await storedStages(_q, 'Expense', [for (final r in pending) r['id'] as String]);
    return [
      for (final r in rows)
        ExpenseRow(
          id: r['id'] as String,
          number: r['number'] as String,
          kind: r['kind'] as String,
          type: r['type'] as String,
          account: r['account'] as String,
          amount: (r['amount'] as num).toDouble(),
          settled: (r['settled'] as num).toDouble(),
          date: r['date'] as DateTime,
          status: r['status'] as String,
          description: r['description'] as String?,
          stage: (r['status'] as String).toUpperCase() == 'PENDING' ? waitingStage(pipeline, stored[r['id']] ?? const [], amount: (r['amount'] as num).toDouble(), businessUnitId: me.unit).stageName : null,
          lines: [
            for (final l in lines)
              if (l['e'] == r['id']) (account: l['account'] as String, amount: (l['amount'] as num).toDouble(), date: l['date'] as DateTime, remarks: l['remarks'] as String?),
          ],
        ),
    ];
  });

  /// Chart Of Accounts for expense lines: active expense GLs (not groups).
  Future<List<({String id, String label})>> expenseAccounts() => _guard(() async => [
        for (final r in await _q('''SELECT id::text AS id, code, name FROM accounts WHERE "accountType" = 'EXPENSE' AND NOT "isGroup" AND status = 'ACTIVE' ORDER BY code'''))
          (id: r['id'] as String, label: '${r['code']} - ${r['name']}'),
      ]);

  /// The employee's approved movements of the last 60 days ("Create from Movement?").
  Future<List<({String id, DateTime date, String text})>> movements(ExpenseSelf me) => _guard(() async => [
        for (final r in await _q(
          '''SELECT id::text AS id, "movementType" AS type, "fromDate", "toDate", location, reason FROM movement_applications
              WHERE "employeeId" = @e AND status = 'Approved' AND "fromDate" >= @since::date ORDER BY "fromDate" DESC''',
          {'e': me.id, 'since': salesDay(today.subtract(const Duration(days: 60)))},
        ))
          (
            id: r['id'] as String,
            date: r['fromDate'] as DateTime,
            text: [r['type'], r['location'], r['reason']].whereType<String>().where((s) => s.trim().isNotEmpty).join(' · '),
          ),
      ]);

  /// Whether an approval stage of [features] applies to this amount (the ERP's hasApprovalPipeline).
  Future<bool> _needsApproval(Query q, List<String> features, String unit, double amount) async {
    final pipelines = await loadPipelines(q, features);
    return pipelines.values.any((p) => p.plan(amount: amount, businessUnitId: unit).isNotEmpty);
  }

  /// `<PREFIX>-<office><YY><MM><00001>` after the highest such number (the ERP's nextMonthlyDocNo).
  Future<String> _number(Query q, String prefix, String office, DateTime date) async {
    final stem = '$prefix-${officeSerialCode(office)}${(date.year % 100).toString().padLeft(2, '0')}${date.month.toString().padLeft(2, '0')}';
    final last = (await q('SELECT "expenseNumber" AS n FROM expense_records WHERE "expenseNumber" LIKE @s ORDER BY "expenseNumber" DESC LIMIT 1', {'s': '$stem%'})).firstOrNull?['n'] as String?;
    final suffix = last != null && last.startsWith(stem) ? last.substring(stem.length) : '';
    return '$stem${((int.tryParse(suffix) ?? 0) + 1).toString().padLeft(5, '0')}';
  }

  Future<T> _inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);

  /// Saves an expense ([category] Employee or Project) with its lines. Returns its number and status.
  Future<({String id, String number, String status})> createExpense(ExpenseSelf me, {required String category, required DateTime date, String description = '', String project = '', required List<ExpenseLineInput> lines}) => _guard(() async {
    await _need('create');
    if (lines.isEmpty) throw ExpenseException('Add at least one expense.');
    for (final (i, l) in lines.indexed) {
      if (l.accountId.isEmpty) throw ExpenseException('Line ${i + 1}: select the account (GL).');
      if (!(l.amount > 0)) throw ExpenseException('Line ${i + 1}: enter an amount greater than zero.');
    }
    if (category == 'Project' && project.trim().isEmpty) throw ExpenseException('Enter the project.');
    final amount = (lines.fold(0.0, (s, l) => s + l.amount) * 100).round() / 100;
    final desc = [if (category == 'Project') 'Project: ${project.trim()}', if (description.trim().isNotEmpty) description.trim()].join(' — ');
    if (desc.length > 500) throw ExpenseException('Description must be 500 characters or fewer.');
    return _inTx((raw) async {
      Future<List<Map<String, dynamic>>> t(String sql, [Map<String, Object?> p = const {}]) => raw(sql, {for (final e in p.entries) if (RegExp('@${e.key}\\b').hasMatch(sql)) e.key: e.value});
      final accounts = {
        for (final a in await t('SELECT id::text AS id, code, name FROM accounts WHERE id::text = ANY(@ids::text[])', {'ids': [for (final l in lines) l.accountId]})) a['id'] as String: a,
      };
      for (final (i, l) in lines.indexed) {
        if (!accounts.containsKey(l.accountId)) throw ExpenseException('Line ${i + 1}: select the account (GL).');
      }
      final first = accounts[lines.first.accountId]!;
      final status = await _needsApproval(t, ['Expense'], me.unit, amount) ? 'PENDING' : 'APPROVED';
      final number = await _number(t, 'EXP', me.office, date);
      final id = (await t(
        '''INSERT INTO expense_records (id, "expenseNumber", "recordKind", "officeId", "officeName", "expenseType", "accountId", "accountCode", "accountName", "payeeName", "employeeId", "employeeName",
                  department, amount, date, "paymentMethod", description, status, "updatedAt")
           VALUES (gen_random_uuid(), @number, 'EXPENSE', @office::uuid, @officeName, @type, @account::uuid, @code, @name, @payee, @employee::uuid, @payee, @dept, @amount, @date::date, 'BANK', @desc, @status, now())
           RETURNING id::text AS id''',
        {
          'number': number,
          'office': me.officeId,
          'officeName': me.office,
          'type': category,
          'account': first['id'],
          'code': first['code'],
          'name': first['name'],
          'payee': me.name.length > 150 ? me.name.substring(0, 150) : me.name,
          'employee': me.id,
          'dept': me.department,
          'amount': amount,
          'date': salesDay(date),
          'desc': desc.isEmpty ? null : desc,
          'status': status,
        },
      ))
          .single['id'] as String;
      for (final (i, l) in lines.indexed) {
        final a = accounts[l.accountId]!;
        await t(
          '''INSERT INTO expense_lines (id, "expenseId", "lineNo", date, "accountId", "accountCode", "accountName", remarks, amount)
             VALUES (gen_random_uuid(), @e::uuid, @no, @date::date, @a::uuid, @code, @name, @remarks, @amount)''',
          {'e': id, 'no': i + 1, 'date': salesDay(l.date), 'a': a['id'], 'code': a['code'], 'name': a['name'], 'remarks': l.remarks.trim().isEmpty ? null : l.remarks.trim(), 'amount': (l.amount * 100).round() / 100},
        );
      }
      return (id: id, number: number, status: status);
    });
  });

  /// Saves an advance request. Returns its number and status.
  Future<({String id, String number, String status})> createAdvance(ExpenseSelf me, {required double amount, required DateTime date, String remarks = ''}) => _guard(() async {
    await _need('create');
    if (!(amount > 0)) throw ExpenseException('Amount must be greater than zero.');
    if (remarks.trim().length > 500) throw ExpenseException('Remarks must be 500 characters or fewer.');
    final value = (amount * 100).round() / 100;
    return _inTx((raw) async {
      Future<List<Map<String, dynamic>>> t(String sql, [Map<String, Object?> p = const {}]) => raw(sql, {for (final e in p.entries) if (RegExp('@${e.key}\\b').hasMatch(sql)) e.key: e.value});
      // The ERP books an advance to "Employee & Supplier Advances" (10501), else 105.
      final gl = (await t('''SELECT id::text AS id, code, name FROM accounts WHERE code IN ('10501', '105') AND NOT "isGroup" ORDER BY code DESC LIMIT 1''')).firstOrNull;
      final status = await _needsApproval(t, ['Advance', 'Expense'], me.unit, value) ? 'PENDING' : 'APPROVED';
      final number = await _number(t, 'ADV', me.office, date);
      final id = (await t(
        '''INSERT INTO expense_records (id, "expenseNumber", "recordKind", "officeId", "officeName", "expenseType", "accountId", "accountCode", "accountName", "payeeName", "employeeId", "employeeName",
                  department, amount, date, "paymentMethod", description, status, "updatedAt")
           VALUES (gen_random_uuid(), @number, 'ADVANCE', @office::uuid, @officeName, 'Employee/Supplier Advance', @account::uuid, @code, @name, @payee, @employee::uuid, @payee, @dept, @amount, @date::date, 'BANK', @desc, @status, now())
           RETURNING id::text AS id''',
        {
          'number': number,
          'office': me.officeId,
          'officeName': me.office,
          'account': gl?['id'],
          'code': gl?['code'],
          'name': gl?['name'] ?? 'Employee & Supplier Advances',
          'payee': me.name.length > 150 ? me.name.substring(0, 150) : me.name,
          'employee': me.id,
          'dept': me.department,
          'amount': value,
          'date': salesDay(date),
          'desc': remarks.trim().isEmpty ? null : remarks.trim(),
          'status': status,
        },
      ))
          .single['id'] as String;
      return (id: id, number: number, status: status);
    });
  });
}
