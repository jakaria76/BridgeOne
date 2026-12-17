// Checks Expense / Advance inside a transaction that is always rolled back:
//   dart run tool/expense_rollback.dart <phone>
import 'dart:convert';
import 'dart:io';

import 'package:bridge_one/accounts/expense_api.dart';
import 'package:bridge_one/core/database.dart';

class _Rollback implements Exception {}

Future<void> main(List<String> args) async {
  final url = (jsonDecode(File('env/db.env.json').readAsStringSync()) as Map)['DATABASE_URL'] as String;
  final db = Database(url: url);
  try {
    final user = await db.one('SELECT id::text AS id FROM users WHERE phone = @p', {'p': args.first});
    final userId = user!['id'] as String;
    try {
      await db.inTransaction((q) async {
        final api = ExpenseApi(db, userId: userId, query: q);
        final me = await api.self();
        stdout.writeln('me ${me.name} (${me.code}) office ${me.office} dept ${me.department}');
        final accounts = await api.expenseAccounts();
        stdout.writeln('expense accounts ${accounts.length}: ${accounts.take(2).map((a) => a.label).join(' | ')} · movements ${(await api.movements(me)).length}');
        for (final (label, f) in [
          ('no lines', () => api.createExpense(me, category: 'Employee', date: api.today, lines: const [])),
          ('zero', () => api.createExpense(me, category: 'Employee', date: api.today, lines: [ExpenseLineInput(accountId: accounts[0].id, accountLabel: '', amount: 0, date: api.today)])),
          ('no project', () => api.createExpense(me, category: 'Project', date: api.today, lines: [ExpenseLineInput(accountId: accounts[0].id, accountLabel: '', amount: 5, date: api.today)])),
          ('advance 0', () => api.createAdvance(me, amount: 0, date: api.today)),
        ]) {
          try {
            await f();
            stdout.writeln('NOT refused: $label');
          } on ExpenseException catch (e) {
            stdout.writeln('refused $label: ${e.message}');
          }
        }
        final e1 = await api.createExpense(me, category: 'Employee', date: api.today, description: 'Rollback test', lines: [
          ExpenseLineInput(accountId: accounts[0].id, accountLabel: accounts[0].label, amount: 250.5, date: api.today, remarks: 'Taxi'),
          ExpenseLineInput(accountId: accounts[1].id, accountLabel: accounts[1].label, amount: 100, date: api.today.subtract(const Duration(days: 1))),
        ]);
        final e2 = await api.createExpense(me, category: 'Project', project: 'Site A', date: api.today, lines: [ExpenseLineInput(accountId: accounts[0].id, accountLabel: '', amount: 40, date: api.today)]);
        final a1 = await api.createAdvance(me, amount: 5000, date: api.today, remarks: 'Trip advance');
        stdout.writeln('saved ${e1.number}/${e1.status}, ${e2.number}/${e2.status}, ${a1.number}/${a1.status}');
        for (final r in await api.list(me, kind: 'EXPENSE')) {
          stdout.writeln('  ${r.number} ${r.type} ${r.account} ${r.amount} ${r.statusLabel} stage ${r.stage} lines ${r.lines.map((l) => '${l.amount}').join('+')} desc ${r.description}');
        }
        for (final r in await api.list(me, kind: 'ADVANCE')) {
          stdout.writeln('  ${r.number} ${r.type} ${r.account} ${r.amount} ${r.statusLabel} stage ${r.stage} desc ${r.description}');
        }
        stdout.writeln('approval inbox source sees them: ${(await q("SELECT count(*)::int AS n FROM expense_records WHERE upper(status) = 'PENDING'")).single['n']}');
        throw _Rollback();
      });
    } on _Rollback {
      stdout.writeln('rolled back');
    }
    stdout.writeln('after rollback: ${await db.one('SELECT count(*)::int AS n FROM expense_records')}');
  } finally {
    await db.close();
  }
}
