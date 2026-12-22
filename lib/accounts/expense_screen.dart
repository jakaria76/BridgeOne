import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'expense_api.dart';

String _fmtDate(DateTime d) => '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}-${d.year}';

Color _statusColor(String label) => switch (label) {
      'Approved' || 'Paid' || 'Settled' => AppColors.success,
      'Rejected' || 'Cancelled' => AppColors.danger,
      _ => AppColors.warning,
    };

/// Expense › Expense / Advance: the signed-in employee's records with their approval status,
/// and "+ Expense" / "+ Advance".
class ExpenseListScreen extends StatefulWidget {
  const ExpenseListScreen({super.key, required this.auth, required this.advance});
  final AuthService auth;
  final bool advance;

  static Future<void> open(BuildContext context, AuthService auth, {bool advance = false}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ExpenseListScreen(auth: auth, advance: advance)));

  @override
  State<ExpenseListScreen> createState() => _ExpenseListScreenState();
}

class _ExpenseListScreenState extends State<ExpenseListScreen> {
  late final _api = ExpenseApi(widget.auth.db, userId: widget.auth.user!.id);
  ExpenseSelf? _me;
  List<ExpenseRow>? _rows;
  bool _mayCreate = false;
  String? _error;

  String get _noun => widget.advance ? 'Advance' : 'Expense';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final me = _me ?? await _api.self();
      final rows = await _api.list(me, kind: widget.advance ? 'ADVANCE' : 'EXPENSE');
      final mayCreate = await _api.may('create');
      if (mounted) {
        setState(() {
          _me = me;
          _rows = rows;
          _mayCreate = mayCreate;
        });
      }
    } on ExpenseException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _create() async {
    final me = _me;
    if (me == null) return;
    final saved = await Navigator.of(context).push<({String id, String number, String status})>(
      MaterialPageRoute(builder: (_) => widget.advance ? AdvanceRequestScreen(api: _api, me: me) : ExpenseFormScreen(api: _api, me: me)),
    );
    if (saved == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${saved.number} saved${saved.status == 'PENDING' ? ' and sent for approval' : ''}.')));
    await _load();
  }

  void _details(ExpenseRow r) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        builder: (c) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(4)))),
              const SizedBox(height: 12),
              Text(r.number, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
              const SizedBox(height: 8),
              for (final (label, value) in [
                ('Status', r.stage == null ? r.statusLabel : '${r.statusLabel} · waiting at ${r.stage}'),
                ('Date', orderDate(r.date)),
                ('Type', r.type),
                ('Account', r.account),
                ('Amount', taka(r.amount)),
                if (widget.advance && r.settled > 0) ('Settled', taka(r.settled)),
                ('Description', r.description),
              ])
                if (value != null && value.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      SizedBox(width: 100, child: Text(label, style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted))),
                      Expanded(child: Text(value, style: const TextStyle(fontSize: 14, color: AppColors.ink))),
                    ]),
                  ),
              if (r.lines.isNotEmpty) ...[
                const Divider(height: 20, color: AppColors.line),
                for (final l in r.lines)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(l.account, style: const TextStyle(fontSize: 14, color: AppColors.ink)),
                          Text([orderDate(l.date), if (l.remarks != null) l.remarks!].join(' · '), style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                        ]),
                      ),
                      Text(taka(l.amount), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.ink)),
                    ]),
                  ),
              ],
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return Scaffold(
      floatingActionButton: !_mayCreate ? null : SalesGradientFab(label: _noun, onPressed: _create),
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              QuotationHeader(title: _noun),
              Expanded(
                child: rows == null && _error == null
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _load,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(16, 14, 16, 100 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
                            if (rows != null && rows.isEmpty)
                              QuotationEmpty(
                                icon: Icons.inbox_rounded,
                                title: widget.advance ? 'No advances' : 'No expenses',
                                text: widget.advance ? 'Advance requests you submit appear here with their approval status.' : 'Expenses you submit appear here with their approval status.',
                              ),
                            for (final r in rows ?? const <ExpenseRow>[]) ...[
                              Material(
                                color: Colors.white.withValues(alpha: 0.92),
                                borderRadius: BorderRadius.circular(16),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: () => _details(r),
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                                    child: Row(children: [
                                      Container(width: 4, height: 34, decoration: BoxDecoration(color: _statusColor(r.statusLabel), borderRadius: BorderRadius.circular(4))),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                          Row(children: [
                                            Expanded(child: Text(r.number, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink))),
                                            Text(orderDate(r.date), style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
                                          ]),
                                          const SizedBox(height: 3),
                                          Text(
                                            [r.type, r.account, if (r.lines.length > 1) '${r.lines.length} lines'].join(' · '),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft),
                                          ),
                                          const SizedBox(height: 5),
                                          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                                            Expanded(child: Text(taka(r.amount), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
                                            Text(r.stage == null ? r.statusLabel : '${r.statusLabel} · ${r.stage}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _statusColor(r.statusLabel))),
                                          ]),
                                        ]),
                                      ),
                                    ]),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                            ],
                          ],
                        ),
                      ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

Widget _card(Widget child) => Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22), boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))]),
      child: child,
    );

Widget _photoRow(BuildContext context) => Row(children: [
      const Expanded(child: Text('No file attached.', textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: AppColors.inkSoft))),
      Expanded(
        child: OutlinedButton.icon(
          onPressed: () => ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Receipts are attached on the website for now: the ERP keeps them in its file storage.'))),
          icon: const Icon(Icons.camera_rounded),
          label: const Text('Upload Photo'),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50), backgroundColor: const Color(0xFFDCE6FB), side: BorderSide.none, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
        ),
      ),
    ]);

/// Create Expense: Employee or Project, the expense date, description, "Create from Movement?",
/// and one or more expense lines (Chart Of Accounts, Amount, Date, Remarks).
class ExpenseFormScreen extends StatefulWidget {
  const ExpenseFormScreen({super.key, required this.api, required this.me});
  final ExpenseApi api;
  final ExpenseSelf me;

  @override
  State<ExpenseFormScreen> createState() => _ExpenseFormScreenState();
}

class _ExpenseFormScreenState extends State<ExpenseFormScreen> {
  var _project = false;
  var _fromMovement = false;
  late DateTime _date = widget.api.today;
  final _description = TextEditingController();
  final _projectName = TextEditingController();
  final _lines = <ExpenseLineInput>[];
  List<({String id, String label})>? _accounts;
  var _busy = false;

  @override
  void dispose() {
    _description.dispose();
    _projectName.dispose();
    super.dispose();
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  /// Approved movements of the last 60 days (loaded when "Create from Movement?" is ticked).
  List<({String id, DateTime date, String text})>? _moves;
  String? _movementId;
  var _movesLoading = false;

  Future<void> _toggleMovement(bool on) async {
    setState(() {
      _fromMovement = on;
      if (!on) _movementId = null;
    });
    if (!on || _moves != null) return;
    setState(() => _movesLoading = true);
    try {
      final moves = await widget.api.movements(widget.me);
      if (mounted) setState(() => _moves = moves);
    } on ExpenseException catch (e) {
      _toast(e.message);
    } finally {
      if (mounted) setState(() => _movesLoading = false);
    }
  }

  void _useMovement(String? id) {
    final m = _moves?.where((m) => m.id == id).firstOrNull;
    setState(() {
      _movementId = id;
      if (m != null) {
        _date = m.date;
        _description.text = 'Movement ${orderDate(m.date)}${m.text.isEmpty ? '' : ': ${m.text}'}';
      }
    });
  }

  Future<void> _addLine() async {
    try {
      _accounts ??= await widget.api.expenseAccounts();
    } on ExpenseException catch (e) {
      return _toast(e.message);
    }
    if (!mounted) return;
    final line = await showDialog<ExpenseLineInput>(context: context, builder: (_) => _LineDialog(accounts: _accounts!, date: _date, today: widget.api.today));
    if (line != null && mounted) setState(() => _lines.add(line));
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (_busy) return;
    if (_lines.isEmpty) return _toast('Add at least one expense.');
    if (_project && _projectName.text.trim().isEmpty) return _toast('Enter the project.');
    setState(() => _busy = true);
    try {
      final saved = await widget.api.createExpense(widget.me, category: _project ? 'Project' : 'Employee', date: _date, description: _description.text, project: _projectName.text, lines: _lines);
      if (mounted) Navigator.of(context).pop(saved);
    } on ExpenseException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast(e.message);
      }
    }
  }

  Widget _movementField() {
    final moves = _moves;
    if (_movesLoading || moves == null) {
      return InputDecorator(decoration: salesFieldDecoration('Movement'), child: const SizedBox(height: 22, child: Align(alignment: Alignment.centerLeft, child: LogoLoader(size: 22, wait: false))));
    }
    return DropdownButtonFormField<String?>(
      initialValue: _movementId,
      isExpanded: true,
      decoration: salesFieldDecoration('Movement'),
      hint: Text(moves.isEmpty ? 'No approved movement' : 'Movement', overflow: TextOverflow.ellipsis),
      items: [
        for (final m in moves)
          DropdownMenuItem<String?>(value: m.id, child: Text('${_fmtDate(m.date)}${m.text.isEmpty ? '' : ' · ${m.text}'}', overflow: TextOverflow.ellipsis)),
      ],
      onChanged: moves.isEmpty ? null : _useMovement,
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = _lines.fold(0.0, (s, l) => s + l.amount);
    final bottom = MediaQuery.paddingOf(context).bottom;
    final dateField = SalesTapField(
      label: 'Expense Date',
      value: _fmtDate(_date),
      icon: Icons.calendar_month_rounded,
      onTap: () async {
        final p = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(widget.api.today.year - 1), lastDate: widget.api.today, helpText: 'Expense Date');
        if (p != null) setState(() => _date = p);
      },
    );
    return Scaffold(
      floatingActionButton: Padding(padding: EdgeInsets.only(bottom: _lines.isEmpty ? 0 : 70), child: SalesGradientFab(label: 'Add Expense', onPressed: _addLine)),
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Create Expense'),
              Expanded(
                child: ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 120), children: [
                  _card(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
                      for (final (label, value) in [('Employee', false), ('Project', true)])
                        InkWell(
                          onTap: () => setState(() {
                            _project = value;
                            if (value) _fromMovement = false;
                          }),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Padding(padding: const EdgeInsets.all(10), child: Icon(_project == value ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: _project == value ? AppColors.accent : AppColors.inkSoft)),
                            Text(label, style: const TextStyle(fontSize: 16, color: AppColors.inkSoft)),
                            const SizedBox(width: 8),
                          ]),
                        ),
                      if (!_project)
                        InkWell(
                          onTap: () => _toggleMovement(!_fromMovement),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Checkbox(
                              value: _fromMovement,
                              onChanged: (v) => _toggleMovement(v ?? false),
                            ),
                            const Text('Create from\nMovement?', style: TextStyle(fontSize: 15, color: AppColors.inkSoft)),
                          ]),
                        ),
                    ]),
                    const SizedBox(height: 8),
                    if (_project || _fromMovement)
                      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Expanded(child: dateField),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _project
                              ? TextField(controller: _projectName, maxLength: 100, decoration: salesFieldDecoration('Project', required: true).copyWith(counterText: ''))
                              : _movementField(),
                        ),
                      ])
                    else
                      dateField,
                    const SizedBox(height: 12),
                    TextField(controller: _description, maxLength: 400, minLines: 1, maxLines: 3, decoration: salesFieldDecoration('Description', icon: Icons.notes_rounded).copyWith(counterText: '')),
                    const SizedBox(height: 12),
                    _photoRow(context),
                  ])),
                  const SizedBox(height: 16),
                  if (_lines.isEmpty)
                    const QuotationEmpty(icon: Icons.receipt_long_rounded, title: '', text: 'No expense entry yet. Please press the add button to add expenses.')
                  else
                    for (final (i, l) in _lines.indexed)
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.92), borderRadius: BorderRadius.circular(16)),
                        child: Row(children: [
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(l.accountLabel, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                              Text([orderDate(l.date), if (l.remarks.trim().isNotEmpty) l.remarks.trim()].join(' · '), style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                            ]),
                          ),
                          Text(taka(l.amount), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink)),
                          IconButton(tooltip: 'Remove', onPressed: () => setState(() => _lines.removeAt(i)), icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger)),
                        ]),
                      ),
                ]),
              ),
              if (_lines.isNotEmpty)
                Container(
                  padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + bottom),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), border: const Border(top: BorderSide(color: Colors.white))),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                        const Text('Total', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                        Text(taka(total), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
                      ]),
                    ),
                    SizedBox(width: 160, child: SalesPrimaryButton(label: 'Save', busy: _busy, onPressed: _save)),
                  ]),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _LineDialog extends StatefulWidget {
  const _LineDialog({required this.accounts, required this.date, required this.today});
  final List<({String id, String label})> accounts;
  final DateTime date, today;

  @override
  State<_LineDialog> createState() => _LineDialogState();
}

class _LineDialogState extends State<_LineDialog> {
  ({String id, String label})? _account;
  final _amount = TextEditingController();
  final _remarks = TextEditingController();
  late DateTime _date = widget.date;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _remarks.dispose();
    super.dispose();
  }

  Future<void> _pickAccount() async {
    final picked = await showModalBottomSheet<({String id, String label})>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _AccountSheet(accounts: widget.accounts),
    );
    if (picked != null) setState(() => _account = picked);
  }

  void _add() {
    final amount = double.tryParse(_amount.text.trim());
    if (_account == null) return setState(() => _error = 'Select the account (GL).');
    if (amount == null || amount <= 0) return setState(() => _error = 'Enter an amount greater than zero.');
    Navigator.pop(context, ExpenseLineInput(accountId: _account!.id, accountLabel: _account!.label, amount: amount, date: _date, remarks: _remarks.text));
  }

  @override
  Widget build(BuildContext context) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 40),
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: Padding(
          padding: EdgeInsets.fromLTRB(22, 14, 22, 22 + MediaQuery.viewInsetsOf(context).bottom * 0),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                const Expanded(child: Text('Add Expense', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: AppColors.ink))),
                IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded, color: AppColors.accent, size: 28)),
              ]),
              const SizedBox(height: 8),
              SalesTapField(label: 'Chart Of Accounts', required: true, value: _account?.label, placeholder: 'Chart Of Accounts', icon: Icons.keyboard_arrow_down_rounded, onTap: _pickAccount),
              const SizedBox(height: 12),
              TextField(
                controller: _amount,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                decoration: salesFieldDecoration('Amount', required: true, icon: Icons.payments_rounded),
              ),
              const SizedBox(height: 12),
              SalesTapField(
                label: 'Date',
                value: _fmtDate(_date),
                icon: Icons.calendar_month_rounded,
                onTap: () async {
                  final p = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(widget.today.year - 1), lastDate: widget.today, helpText: 'Date');
                  if (p != null) setState(() => _date = p);
                },
              ),
              const SizedBox(height: 12),
              TextField(controller: _remarks, maxLength: 500, decoration: salesFieldDecoration('Remarks', icon: Icons.notes_rounded).copyWith(counterText: '')),
              if (_error != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(_error!, style: const TextStyle(color: AppColors.danger, fontSize: 13))),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _add,
                icon: const Icon(Icons.add_circle_rounded),
                label: const Text('Add Expense'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
              ),
            ]),
          ),
        ),
      );
}

class _AccountSheet extends StatefulWidget {
  const _AccountSheet({required this.accounts});
  final List<({String id, String label})> accounts;

  @override
  State<_AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends State<_AccountSheet> {
  var _term = '';

  @override
  Widget build(BuildContext context) {
    final t = _term.toLowerCase();
    final found = [for (final a in widget.accounts) if (t.isEmpty || a.label.toLowerCase().contains(t)) a];
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + MediaQuery.viewInsetsOf(context).bottom),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.65,
          child: Column(children: [
            const Text('Chart Of Accounts', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(height: 8),
            TextField(onChanged: (v) => setState(() => _term = v.trim()), decoration: InputDecoration(hintText: 'Search code or name', prefixIcon: const Icon(Icons.search_rounded), border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)))),
            const SizedBox(height: 6),
            Expanded(
              child: found.isEmpty
                  ? const Center(child: Text('No expense account found', style: TextStyle(color: AppColors.inkMuted)))
                  : ListView.separated(
                      itemCount: found.length,
                      separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.line),
                      itemBuilder: (_, i) => ListTile(title: Text(found[i].label), onTap: () => Navigator.pop(context, found[i])),
                    ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Create Advance: Amount, Advance Date and Remarks.
class AdvanceRequestScreen extends StatefulWidget {
  const AdvanceRequestScreen({super.key, required this.api, required this.me});
  final ExpenseApi api;
  final ExpenseSelf me;

  @override
  State<AdvanceRequestScreen> createState() => _AdvanceRequestScreenState();
}

class _AdvanceRequestScreenState extends State<AdvanceRequestScreen> {
  final _amount = TextEditingController();
  final _remarks = TextEditingController();
  late DateTime _date = widget.api.today;
  var _busy = false;

  @override
  void dispose() {
    _amount.dispose();
    _remarks.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (_busy) return;
    final amount = double.tryParse(_amount.text.trim());
    if (amount == null || amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Amount must be greater than zero.')));
      return;
    }
    setState(() => _busy = true);
    try {
      final saved = await widget.api.createAdvance(widget.me, amount: amount, date: _date, remarks: _remarks.text);
      if (mounted) Navigator.of(context).pop(saved);
    } on ExpenseException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Create Advance'),
              Expanded(
                child: ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
                  _card(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    TextField(
                      controller: _amount,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                      decoration: salesFieldDecoration('Amount', required: true, icon: Icons.payments_rounded),
                    ),
                    const SizedBox(height: 12),
                    SalesTapField(
                      label: 'Advance Date',
                      value: _fmtDate(_date),
                      icon: Icons.calendar_month_rounded,
                      onTap: () async {
                        final p = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(widget.api.today.year - 1), lastDate: widget.api.today.add(const Duration(days: 90)), helpText: 'Advance Date');
                        if (p != null) setState(() => _date = p);
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(controller: _remarks, maxLength: 500, minLines: 1, maxLines: 3, decoration: salesFieldDecoration('Remarks', icon: Icons.notes_rounded).copyWith(counterText: '')),
                  ])),
                ]),
              ),
              Container(
                padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + bottom),
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), border: const Border(top: BorderSide(color: Colors.white))),
                child: SalesPrimaryButton(label: 'Save', busy: _busy, onPressed: _save),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
