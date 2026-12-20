import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../hr/leave_screen.dart' show HrProblem;
import '../sales/quotation_form_screen.dart' show SalesTapField;
import '../sales/report_screen.dart' show SalesPickSheet;
import '../settings/settings_widgets.dart';
import '../widgets/animated_logo.dart';
import 'access_api.dart';
import 'access_pages.dart';
import 'app_pages.dart';

/// Loads something when the page opens and after each change: loader, problem with Retry, or [builder].
mixin AccessLoader<T extends StatefulWidget, D> on State<T> {
  D? data;
  String? problem;
  bool busy = false;

  Future<D> fetch();

  /// After [data] is there (again).
  void loaded() {}

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (problem != null) setState(() => problem = null);
    try {
      final d = await fetch();
      if (!mounted) return;
      setState(() {
        data = d;
        loaded();
      });
    } on AccessException catch (e) {
      if (mounted) setState(() => problem = e.message);
    }
  }

  /// Runs a save with the button busy; true when it worked, else the reason is shown.
  Future<bool> attempt(Future<void> Function() fn, {String? done}) async {
    if (busy) return false;
    FocusScope.of(context).unfocus();
    setState(() => busy = true);
    try {
      await fn();
      if (mounted && done != null) settingsToast(context, done);
      return true;
    } on AccessException catch (e) {
      if (mounted) settingsToast(context, e.message, error: true);
      return false;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  List<Widget> get waiting => [
        if (problem != null) HrProblem(text: problem!, onRetry: load),
        if (data == null && problem == null) const Padding(padding: EdgeInsets.all(48), child: Center(child: LogoLoader())),
      ];
}

/// Asks before a page with unsaved changes closes.
class AccessLeave extends StatelessWidget {
  const AccessLeave({super.key, required this.dirty, required this.child});
  final bool dirty;
  final Widget child;

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !dirty,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop) return;
          final navigator = Navigator.of(context);
          if (await settingsConfirm(context, title: 'Leave without saving?', text: 'What you changed is not saved.', action: 'Leave')) navigator.pop();
        },
        child: child,
      );
}

class AccessTag extends StatelessWidget {
  const AccessTag(this.text, this.color, {super.key});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.1), border: Border.all(color: color.withValues(alpha: 0.35)), borderRadius: BorderRadius.circular(20)),
        child: Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: Color.lerp(color, Colors.black, 0.2))),
      );
}

/// The tags that say what a login is at a glance.
List<Widget> personTags(AccessPerson p) => [
      if (p.master) const AccessTag('Master User', AppColors.success),
      if (p.blocked) AccessTag(switch (p.status) { 'SUSPENDED' => 'Suspended', 'INACTIVE' => 'Inactive', _ => 'Sign-in off' }, AppColors.danger),
      for (final g in p.groups) AccessTag('Group: $g', AppColors.warning),
      if (!p.master && p.groups.isEmpty) const AccessTag('No group', AppColors.inkMuted),
      if (p.overrides > 0) AccessTag('${p.overrides} own ${p.overrides == 1 ? 'change' : 'changes'}', AppColors.violet),
    ];

String personLine(AccessPerson p) => [?p.role ?? p.designation, p.phone, ?p.office].join(' · ');

class PersonAvatar extends StatelessWidget {
  const PersonAvatar(this.name, {super.key});
  final String name;

  @override
  Widget build(BuildContext context) {
    final words = name.split(RegExp(r'[\s\-]+')).where((w) => w.isNotEmpty && RegExp(r'[A-Za-z0-9]').hasMatch(w[0])).toList();
    return CircleAvatar(
      radius: 23,
      backgroundColor: AppColors.accent.withValues(alpha: 0.12),
      child: Text(words.take(2).map((w) => w[0]).join().toUpperCase(), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.accentStrong)),
    );
  }
}

/// A field that picks one of [options]; [none] adds a first choice that clears it.
class AccessPick extends StatelessWidget {
  const AccessPick({super.key, required this.label, required this.options, required this.value, required this.onPick, this.none, this.required = false, this.enabled = true, this.hint = 'Choose'});
  final String label, hint;
  final List<Named> options;
  final String? value, none;
  final ValueChanged<String?> onPick;
  final bool required, enabled;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: SalesTapField(
          label: label,
          required: required,
          value: options.where((o) => o.id == value).firstOrNull?.name,
          placeholder: hint,
          showPlaceholder: true,
          greyed: !enabled,
          icon: Icons.expand_more_rounded,
          onTap: !enabled
              ? null
              : () async {
                  FocusScope.of(context).unfocus();
                  final id = await showModalBottomSheet<String>(context: context, isScrollControlled: true, builder: (_) => SalesPickSheet(title: label, options: [if (none != null && value != null) (id: '', name: none!), ...options]));
                  if (id != null) onPick(id.isEmpty ? null : id);
                },
        ),
      );
}

/// Every page of the ERP by module, with a chip for each thing that can be done on it. Tapping a
/// chip gives or takes it through [onSet]; a module's pages show when it is opened.
class AccessMatrix extends StatefulWidget {
  const AccessMatrix({super.key, required this.grants, required this.mayGive, required this.onSet, this.base = const {}, this.overrides, this.enabled = true});

  /// What is given now.
  final Grants grants;

  /// What was given before any change here; 'Changed' shows the pages that differ from it.
  final Grants base;

  /// Whether this login may give it: only what it has itself.
  final bool Function(String page, String action) mayGive;
  final void Function(Iterable<(String, String)> keys, bool on) onSet;

  /// For a person: their own changes over the groups, drawn green (allowed) or red (taken away).
  final Map<(String, String), bool>? overrides;
  final bool enabled;

  @override
  State<AccessMatrix> createState() => _AccessMatrixState();
}

class _AccessMatrixState extends State<AccessMatrix> {
  final _open = <String>{};
  final _search = TextEditingController();
  var _term = '', _show = 'All';

  /// The pages under 'Given' or 'Changed' when it was picked, so a page does not vanish as it is
  /// being changed.
  Set<String>? _only;

  bool _changed(String page) => !setEquals(widget.grants[page] ?? const <String>{}, widget.base[page] ?? const <String>{}) || (widget.overrides?.keys.any((k) => k.$1 == page) ?? false);

  void _pick(String show) => setState(() {
        _show = show;
        _only = switch (show) {
          'Given' => {for (final MapEntry(:key, :value) in widget.grants.entries) if (value.isNotEmpty) key},
          'Changed' => {for (final m in appModules) for (final p in m.pages) if (_changed(p.key)) p.key},
          _ => null,
        };
        if (show == 'Changed') _open.addAll([for (final m in appModules) if (m.pages.any((p) => _only!.contains(p.key))) m.id]);
      });

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// How many given pages of [m] are only on the website, so not listed here.
  int _onWebsite(AccessModule m) => websitePages[m.id]!.where((k) => widget.grants[k]?.isNotEmpty ?? false).length;

  bool _on(String page, String action) => widget.grants[page]?.contains(action) ?? false;

  @override
  Widget build(BuildContext context) {
    final found = {
      for (final m in [...appModules]..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase())))
        m: [for (final p in m.pages) if ((_only?.contains(p.key) ?? true) && (_term.isEmpty || '${m.label}\n${p.label}'.toLowerCase().contains(_term))) p],
    }..removeWhere((m, pages) => pages.isEmpty && !(_show == 'Given' && _term.isEmpty && _onWebsite(m) > 0));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
        key: const Key('matrix-search'),
        controller: _search,
        onChanged: (v) => setState(() => _term = v.trim().toLowerCase()),
        decoration: accessSearch('Search a feature or module', _term.isEmpty ? null : () => setState(() { _search.clear(); _term = ''; })),
      ),
      const SizedBox(height: 10),
      Wrap(spacing: 8, children: [
        for (final f in ['All', 'Given', 'Changed'])
          ChoiceChip(
            key: Key('show-$f'),
            label: Text(f),
            selected: _show == f,
            showCheckmark: false,
            shape: const StadiumBorder(),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            selectedColor: AppColors.accent,
            backgroundColor: Colors.white,
            side: BorderSide.none,
            labelStyle: TextStyle(fontSize: 14.5, color: _show == f ? Colors.white : AppColors.inkSoft),
            onSelected: (_) => _pick(f),
          ),
      ]),
      const SizedBox(height: 10),
      if (found.isEmpty) SettingsNote(_term.isNotEmpty ? 'No feature or module has this name.' : _show == 'Given' ? 'Nothing is given yet.' : 'Nothing is changed yet.'),
      for (final MapEntry(key: m, value: pages) in found.entries) Padding(padding: const EdgeInsets.only(bottom: 12), child: _module(m, pages)),
    ]);
  }

  Widget _module(AccessModule m, List<AccessPage> pages) {
    final open = _term.isNotEmpty || _open.contains(m.id);
    final can = m.pages.where((p) => widget.grants[p.key]?.isNotEmpty ?? false).length;
    return SettingsGroup(children: [
      InkWell(
        key: Key('module-${m.id}'),
        onTap: _term.isNotEmpty ? null : () => setState(() => open ? _open.remove(m.id) : _open.add(m.id)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Row(children: [
            const SettingsIcon(Icons.grid_view_rounded, Color(0xFF6366F1)),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(m.label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.ink)),
                Text('$can of ${m.pages.length} given', style: TextStyle(fontSize: 13, color: can == 0 ? AppColors.inkMuted : AppColors.accentStrong)),
              ]),
            ),
            Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: AppColors.inkSoft),
          ]),
        ),
      ),
      if (open) ...[
        if (widget.enabled && pages.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Wrap(alignment: WrapAlignment.spaceEvenly, children: [
              for (final (label, actions, on) in [('View all', ['view'], true), ('Give everything', [...accessActions.keys], true), ('Take all away', [...accessActions.keys], false)])
                TextButton(
                  onPressed: () => widget.onSet([for (final p in pages) for (final a in actions) if (!on || widget.mayGive(p.key, a)) (p.key, a)], on),
                  child: Text(label, style: TextStyle(color: on ? AppColors.accentStrong : AppColors.danger)),
                ),
            ]),
          ),
        for (final p in pages)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(p.label, style: const TextStyle(fontSize: 15.5, color: AppColors.ink)),
              if (p.card != null) Text(p.card!, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
              const SizedBox(height: 6),
              Wrap(spacing: 7, children: [for (final a in accessActions.entries) _chip(p, a.key, a.value)]),
            ]),
          ),
        if (_onWebsite(m) case final n when n > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
            child: Text('$n more ${n == 1 ? 'page' : 'pages'} given that ${n == 1 ? 'is' : 'are'} only on the website. Change ${n == 1 ? 'it' : 'them'} in the ERP.', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
          ),
      ],
    ]);
  }

  Widget _chip(AccessPage p, String action, String label) {
    final on = _on(p.key, action), own = widget.overrides?[(p.key, action)];
    final color = own == null ? AppColors.accent : (own ? AppColors.success : AppColors.danger);
    final allowed = widget.enabled && (on || widget.mayGive(p.key, action));
    return FilterChip(
      key: Key('${p.key}:$action'),
      label: Text(label),
      selected: on,
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      selectedColor: color,
      disabledColor: on ? color.withValues(alpha: 0.6) : Colors.white.withValues(alpha: 0.5),
      backgroundColor: own == false ? AppColors.danger.withValues(alpha: 0.08) : Colors.white,
      side: BorderSide(color: own == false ? AppColors.danger.withValues(alpha: 0.5) : (on ? color : AppColors.line)),
      labelStyle: TextStyle(fontSize: 13.5, color: on ? Colors.white : (own == false ? AppColors.danger : AppColors.inkSoft), decoration: own == false ? TextDecoration.lineThrough : null),
      onSelected: allowed ? (v) => widget.onSet([(p.key, action)], v) : null,
    );
  }
}

InputDecoration accessSearch(String hint, VoidCallback? onClear) {
  OutlineInputBorder border(Color c) => OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide(color: c));
  return InputDecoration(
    hintText: hint,
    prefixIcon: const Icon(Icons.search_rounded, color: AppColors.inkSoft),
    suffixIcon: onClear == null ? null : IconButton(tooltip: 'Clear', onPressed: onClear, icon: const Icon(Icons.close_rounded, size: 20)),
    filled: true,
    fillColor: Colors.white.withValues(alpha: 0.85),
    border: border(Colors.white),
    enabledBorder: border(Colors.white),
    focusedBorder: border(AppColors.accent),
  );
}

/// Picks people for a group or a role; [blockOn] names why someone cannot be changed.
class PeoplePicker extends StatefulWidget {
  const PeoplePicker({super.key, required this.title, required this.people, required this.members, required this.actor, required this.onSave, this.note});
  final String title;
  final List<AccessPerson> people;
  final Set<String> members;
  final AccessActor actor;
  final Future<void> Function(Set<String> add, Set<String> remove) onSave;

  /// What else to know about a person, e.g. the role they would leave.
  final String? Function(AccessPerson p)? note;

  @override
  State<PeoplePicker> createState() => _PeoplePickerState();
}

class _PeoplePickerState extends State<PeoplePicker> {
  late final _picked = {...widget.members};

  /// Members first; they keep their place while being ticked.
  late final _order = [...widget.people.where((p) => widget.members.contains(p.id)), ...widget.people.where((p) => !widget.members.contains(p.id))];
  var _term = '';
  var _saving = false;

  bool get _dirty => _picked.length != widget.members.length || !_picked.containsAll(widget.members);

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await widget.onSave(_picked.difference(widget.members), widget.members.difference(_picked));
      if (!mounted) return;
      settingsToast(context, 'Saved. ${_picked.length} ${_picked.length == 1 ? 'person' : 'people'} in ${widget.title}.');
      Navigator.of(context).pop(true);
    } on AccessException catch (e) {
      if (mounted) settingsToast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final found = [for (final p in _order) if (_term.isEmpty || '${p.name} ${p.phone} ${p.employeeCode ?? ''}'.toLowerCase().contains(_term)) p];
    return AccessLeave(
      dirty: _dirty && !_saving,
      child: AccessListPage(
        title: widget.title,
        subtitle: '${_picked.length} picked',
        action: _dirty ? (label: 'Save', busy: _saving, onPressed: _save) : null,
        header: TextField(onChanged: (v) => setState(() => _term = v.trim().toLowerCase()), decoration: accessSearch('Search name or mobile', null)),
        count: found.length,
        empty: 'No one has this name or number.',
        itemBuilder: (_, i) {
          final p = found[i];
          final block = widget.actor.blockOn(p.id, master: p.master);
          return SettingsGroup(children: [
            CheckboxListTile(
              key: Key('person-${p.id}'),
              value: _picked.contains(p.id),
              onChanged: block != null || _saving ? null : (on) => setState(() => on! ? _picked.add(p.id) : _picked.remove(p.id)),
              activeColor: AppColors.accent,
              title: Text(p.name, style: const TextStyle(fontSize: 15.5, color: AppColors.ink)),
              subtitle: Text([personLine(p), ?block ?? widget.note?.call(p)].join('\n'), style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
            ),
          ]);
        },
      ),
    );
  }
}

/// A page with a long list: header over rows built as they scroll in.
class AccessListPage extends StatelessWidget {
  const AccessListPage({super.key, required this.title, this.subtitle, this.action, required this.header, required this.count, required this.empty, required this.itemBuilder, this.onRefresh});
  final String title, empty;
  final String? subtitle;
  final ({String label, bool busy, VoidCallback onPressed})? action;
  final Widget header;
  final int count;
  final IndexedWidgetBuilder itemBuilder;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) => SettingsPage.list(
        title: title,
        subtitle: subtitle,
        action: action == null
            ? null
            : TextButton(
                onPressed: action!.busy ? null : action!.onPressed,
                style: TextButton.styleFrom(backgroundColor: AppColors.accent.withValues(alpha: 0.1), foregroundColor: AppColors.accentStrong, shape: const StadiumBorder(), padding: const EdgeInsets.symmetric(horizontal: 20), textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
                child: action!.busy ? const SizedBox(width: 18, height: 18, child: LogoLoader()) : Text(action!.label),
              ),
        itemCount: count + 2,
        itemBuilder: (context, i) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: i == 0
              ? header
              : i <= count
                  ? itemBuilder(context, i - 1)
                  : count == 0
                      ? SettingsNote(empty)
                      : const SizedBox.shrink(),
        ),
      );
}
