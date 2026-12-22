import 'package:flutter/material.dart';

import '../auth/auth_service.dart';
import '../core/theme.dart';
import '../hr/leave_screen.dart' show HrProblem;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton;
import '../settings/settings_widgets.dart';
import '../widgets/animated_logo.dart';
import 'access_api.dart' show AccessException;
import 'access_widgets.dart';
import 'data_api.dart';

DataApi dataApi(AuthService auth) => DataApi(auth.db, userId: auth.user!.id, userName: auth.user!.name);

/// Every table of the ERP database, to open one and change its rows.
class DataTablesScreen extends StatefulWidget {
  const DataTablesScreen({super.key, required this.api});
  final DataApi api;

  @override
  State<DataTablesScreen> createState() => _DataTablesScreenState();
}

class _DataTablesScreenState extends State<DataTablesScreen> with AccessLoader<DataTablesScreen, List<DbTable>> {
  var _search = '';

  /// What developers open most.
  static const _often = ['users', 'employees', 'offices', 'business_units', 'customers', 'items', 'warehouses', 'rtm_outlets', 'permission_groups', 'approval_pipelines'];

  @override
  Future<List<DbTable>> fetch() => widget.api.tables();

  void _open(String name) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => DataRowsScreen(api: widget.api, table: name)));

  @override
  Widget build(BuildContext context) {
    final all = data;
    final words = _search.toLowerCase().split(RegExp(r'[\s_]+')).where((w) => w.isNotEmpty);
    final found = [for (final t in all ?? const <DbTable>[]) if (words.every(t.name.toLowerCase().contains)) t];
    final names = {for (final t in all ?? const <DbTable>[]) t.name};
    return SettingsPage(title: 'Data editor', subtitle: all == null ? 'The ERP database' : '${all.length} tables of the ERP database', children: [
      const _Warning('Changes here go straight to the live ERP database, with no approval. Each one is written to System Logs. Rows other rows point to cannot be deleted.'),
      const SizedBox(height: 14),
      TextField(
        key: const Key('data-search'),
        onChanged: (v) => setState(() => _search = v.trim()),
        decoration: InputDecoration(
          hintText: 'Search tables',
          prefixIcon: const Icon(Icons.search_rounded, color: AppColors.inkMuted),
          filled: true,
          fillColor: Colors.white.withValues(alpha: 0.85),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
        ),
      ),
      ...waiting,
      if (all != null) ...[
        if (_search.isEmpty) ...[
          const SettingsLabel('OFTEN USED'),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final n in _often)
              if (names.contains(n)) ActionChip(key: Key('often-$n'), avatar: const Icon(Icons.table_chart_rounded, size: 18, color: AppColors.accent), label: Text(n), backgroundColor: Colors.white.withValues(alpha: 0.85), side: BorderSide.none, onPressed: () => _open(n)),
          ]),
        ],
        SettingsLabel(_search.isEmpty ? 'ALL TABLES' : '${found.length} FOUND'),
        if (found.isEmpty)
          const SettingsNote('No table has that name.')
        else
          SettingsGroup(children: [
            for (final t in found)
              SettingsRow(
                key: Key('table-${t.name}'),
                icon: DataApi.readOnly.contains(t.name) ? Icons.lock_rounded : Icons.table_chart_rounded,
                color: DataApi.readOnly.contains(t.name) ? AppColors.inkMuted : AppColors.accent,
                text: t.name,
                caption: DataApi.readOnly.contains(t.name) ? 'Read only' : null,
                value: '~${t.rows}',
                onTap: () => _open(t.name),
              ),
          ]),
      ],
    ]);
  }
}

class _Warning extends StatelessWidget {
  const _Warning(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: const Color(0xFFFFF7ED), border: Border.all(color: AppColors.warning.withValues(alpha: 0.4)), borderRadius: BorderRadius.circular(16)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.warning_amber_rounded, color: AppColors.warning),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 14, height: 1.4, color: Color(0xFF9A3412)))),
        ]),
      );
}

/// The rows of a table, the last changed first, 50 at a time.
class DataRowsScreen extends StatefulWidget {
  const DataRowsScreen({super.key, required this.api, required this.table});
  final DataApi api;
  final String table;

  @override
  State<DataRowsScreen> createState() => _DataRowsScreenState();
}

class _DataRowsScreenState extends State<DataRowsScreen> {
  final _search = TextEditingController();
  List<DbColumn>? _columns;
  final _rows = <Map<String, String?>>[];
  var _more = false, _busy = false;
  String? _problem;

  bool get _editable => !DataApi.readOnly.contains(widget.table);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool next = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final r = await widget.api.rows(widget.table, search: _search.text, offset: next ? _rows.length : 0);
      if (!mounted) return;
      setState(() {
        _columns = r.columns;
        if (!next) _rows.clear();
        _rows.addAll(r.rows);
        _more = r.more;
      });
    } on AccessException catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open([Map<String, String?>? row]) async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => DataRowScreen(api: widget.api, table: widget.table, columns: _columns!, row: row)));
    if (changed == true && mounted) await _load();
  }

  static const _titles = ['name', 'title', 'number', 'code', 'employeeCode', 'phone', 'email', 'feature'];

  @override
  Widget build(BuildContext context) {
    final columns = _columns;
    return SettingsPage(
      title: widget.table,
      subtitle: columns == null ? null : '${columns.length} columns${_editable ? '' : ' · read only'}',
      action: columns != null && _editable ? IconButton(key: const Key('data-add'), tooltip: 'Add a row', onPressed: () => _open(), icon: const Icon(Icons.add_circle_rounded, color: AppColors.accent, size: 30)) : null,
      children: [
        TextField(
          key: const Key('rows-search'),
          controller: _search,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _load(),
          decoration: InputDecoration(
            hintText: 'Search in every column',
            prefixIcon: const Icon(Icons.search_rounded, color: AppColors.inkMuted),
            suffixIcon: IconButton(tooltip: 'Search', onPressed: _load, icon: const Icon(Icons.arrow_forward_rounded)),
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.85),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
          ),
        ),
        const SizedBox(height: 14),
        if (_problem != null) HrProblem(text: _problem!, onRetry: _load),
        if (columns == null && _problem == null) const Padding(padding: EdgeInsets.all(48), child: Center(child: LogoLoader())),
        if (columns != null) ...[
          if (_rows.isEmpty) SettingsNote(_search.text.isEmpty ? 'This table has no rows yet.' : 'No row has that.'),
          for (final r in _rows) _rowCard(columns, r),
          if (_more)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: _busy ? const Center(child: SizedBox(width: 36, height: 36, child: LogoLoader())) : OutlinedButton(key: const Key('rows-more'), onPressed: () => _load(next: true), child: const Text('Show more')),
            ),
        ],
      ],
    );
  }

  Widget _rowCard(List<DbColumn> columns, Map<String, String?> r) {
    final keyText = [for (final c in columns) if (c.key) r[c.name] ?? ''].join('/');
    final titleCol = _titles.where((t) => columns.any((c) => c.name == t) && (r[t] ?? '').isNotEmpty).firstOrNull;
    final title = titleCol == null ? keyText : r[titleCol]!;
    final facts = [
      for (final c in columns)
        if (!c.key && c.name != titleCol && !c.secret && (r[c.name] ?? '').isNotEmpty && !c.isUuid) '${c.name}: ${r[c.name]}',
    ].take(3);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.white.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          key: Key('row-$keyText'),
          borderRadius: BorderRadius.circular(16),
          onTap: () => _open(r),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink)),
                  for (final f in facts) Text(f, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                ]),
              ),
              const Icon(Icons.chevron_right_rounded, color: AppColors.inkSoft),
            ]),
          ),
        ),
      ),
    );
  }
}

/// One row: every column as a field by its type. A new row when [row] is null.
class DataRowScreen extends StatefulWidget {
  const DataRowScreen({super.key, required this.api, required this.table, required this.columns, this.row});
  final DataApi api;
  final String table;
  final List<DbColumn> columns;
  final Map<String, String?>? row;

  @override
  State<DataRowScreen> createState() => _DataRowScreenState();
}

class _DataRowScreenState extends State<DataRowScreen> {
  late final _isNew = widget.row == null;
  late final Map<String, TextEditingController> _text = {
    for (final c in widget.columns)
      if (!c.isBool && c.options == null) c.name: TextEditingController(text: widget.row?[c.name] ?? '')..addListener(() => setState(() {})),
  };

  /// Booleans and enums: the value picked (null: NULL / empty).
  late final Map<String, String?> _picked = {
    for (final c in widget.columns)
      if (c.isBool || c.options != null) c.name: widget.row?[c.name],
  };
  var _busy = false, _done = false;

  bool get _editable => !DataApi.readOnly.contains(widget.table) && widget.columns.any((c) => c.key);

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// Whether the field is shown only: keys of a saved row, generated columns and secrets.
  bool _locked(DbColumn c) => !_editable || c.auto || c.secret || (!_isNew && c.key);

  String? _value(DbColumn c) {
    if (_picked.containsKey(c.name)) return _picked[c.name];
    final t = _text[c.name]!.text;
    return t.isEmpty ? null : t;
  }

  Map<String, String?> get _changes => {
        for (final c in widget.columns)
          if (!_locked(c) && _value(c) != widget.row?[c.name]) c.name: _value(c),
      };

  Future<void> _run(Future<void> Function() fn, String done) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    try {
      await fn();
      if (!mounted) return;
      _done = true;
      settingsToast(context, done);
      Navigator.of(context).pop(true);
    } on AccessException catch (e) {
      if (mounted) settingsToast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() => _isNew
      ? _run(() async {
          final key = await widget.api.insert(widget.table, {for (final c in widget.columns) if (!_locked(c)) c.name: _value(c)});
          debugPrint('Added ${widget.table} $key');
        }, 'Row added.')
      : _run(() => widget.api.update(widget.table, widget.row!, _changes), 'Saved.');

  Future<void> _delete() async {
    if (!await settingsConfirm(context, title: 'Delete this row?', text: 'It is removed from ${widget.table} in the live ERP database. This cannot be undone.', action: 'Delete')) return;
    await _run(() => widget.api.delete(widget.table, widget.row!), 'Row deleted.');
  }

  Future<void> _pickDate(DbColumn c) async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: DateTime.tryParse(_text[c.name]!.text) ?? now, firstDate: DateTime(1900), lastDate: DateTime(now.year + 20));
    if (d != null) _text[c.name]!.text = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  String _hint(DbColumn c) => [
        c.type,
        if (c.required && c.defaultSql == null && !(c.key && c.isUuid) && !(c.isTime && (c.name == 'createdAt' || c.name == 'updatedAt'))) 'needed',
        if (_isNew && c.defaultSql != null) 'empty: ${c.defaultSql}',
        if (_isNew && c.defaultSql == null && c.key && c.isUuid) 'empty: a new id',
        if (!c.required && !_isNew) 'empty: NULL',
      ].join(' · ');

  Widget _field(DbColumn c) {
    final locked = _locked(c);
    if (c.isBool || c.options != null) {
      final options = c.isBool ? const ['true', 'false'] : c.options!;
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _Label(c.name, _hint(c)),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final o in [...options, if (!c.required || (_isNew && c.defaultSql != null)) null])
              ChoiceChip(
                key: Key('pick-${c.name}-${o ?? 'null'}'),
                label: Text(o ?? (_isNew && c.defaultSql != null ? 'default' : 'NULL')),
                selected: _picked[c.name] == o,
                showCheckmark: false,
                selectedColor: AppColors.accent,
                labelStyle: TextStyle(color: _picked[c.name] == o ? Colors.white : AppColors.inkSoft),
                backgroundColor: Colors.white.withValues(alpha: 0.85),
                side: BorderSide.none,
                onSelected: locked ? null : (_) => setState(() => _picked[c.name] = o),
              ),
          ]),
        ]),
      );
    }
    if (c.secret) return SettingsField(label: c.name, controller: TextEditingController(text: '•••••• (change it in Team Access)'), enabled: false, max: 100);
    return SettingsField(
      label: c.name,
      controller: _text[c.name]!,
      enabled: !locked,
      max: 100000,
      lines: c.long ? 3 : 1,
      hint: _hint(c),
      keyboard: c.isNumber ? const TextInputType.numberWithOptions(decimal: true, signed: true) : null,
      suffix: c.isDate && !locked ? IconButton(tooltip: 'Pick a date', onPressed: () => _pickDate(c), icon: const Icon(Icons.calendar_month_rounded, color: AppColors.inkSoft)) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final changes = _isNew ? null : _changes;
    return AccessLeave(
      dirty: !_done && !_busy && (_isNew ? _text.values.any((t) => t.text.isNotEmpty) || _picked.values.any((v) => v != null) : changes!.isNotEmpty),
      child: SettingsPage(
        title: _isNew ? 'New row' : 'Row',
        subtitle: widget.table,
        action: !_isNew && _editable ? IconButton(key: const Key('data-delete'), tooltip: 'Delete', onPressed: _busy ? null : _delete, icon: const Icon(Icons.delete_rounded, color: AppColors.danger)) : null,
        bottom: _editable
            ? SalesPrimaryButton(
                key: const Key('data-save'),
                label: _isNew ? 'Add row' : (changes!.isEmpty ? 'Nothing changed' : 'Save ${changes.length} ${changes.length == 1 ? 'change' : 'changes'}'),
                icon: Icons.save_rounded,
                busy: _busy,
                onPressed: _isNew || changes!.isNotEmpty ? _save : null,
              )
            : null,
        children: [
          if (!_editable) const Padding(padding: EdgeInsets.only(bottom: 14), child: SettingsNote('This table is shown only: it is the ERP\'s own history, or has no primary key.')),
          for (final c in widget.columns) _field(c),
        ],
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.name, this.hint);
  final String name, hint;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 2, bottom: 8),
        child: Text.rich(TextSpan(children: [
          TextSpan(text: name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.inkSoft)),
          TextSpan(text: '  $hint', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
        ])),
      );
}
