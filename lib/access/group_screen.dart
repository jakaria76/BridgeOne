import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton;
import '../settings/settings_widgets.dart';
import 'access_api.dart';
import 'access_widgets.dart';

/// Permission groups: ready-made access for people who do the same job.
class GroupsScreen extends StatefulWidget {
  const GroupsScreen({super.key, required this.api, this.company});
  final AccessApi api;
  final String? company;

  @override
  State<GroupsScreen> createState() => _GroupsScreenState();
}

class _GroupsScreenState extends State<GroupsScreen> with AccessLoader<GroupsScreen, ({AccessActor actor, List<AccessGroup> groups})> {
  @override
  Future<({AccessActor actor, List<AccessGroup> groups})> fetch() => widget.api.groups();

  Future<void> _open(AccessGroup? g) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => GroupScreen(api: widget.api, actor: data!.actor, group: g, company: widget.company)));
    if (mounted) await load();
  }

  static String _day(DateTime at) {
    final d = at.toUtc().add(const Duration(hours: 6));
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[d.month - 1]} ${d.day.toString().padLeft(2, '0')}, ${d.year}';
  }

  @override
  Widget build(BuildContext context) => SettingsPage(title: 'Permission groups', subtitle: widget.company, children: [
        const SettingsNote('A group is ready-made access for people who do the same job. Apply it to a person from their Group tab. Editing a group updates everyone in it.'),
        const SizedBox(height: 14),
        ...waiting,
        if (data case (:final actor, :final groups)) ...[
          if (actor.may(AccessApi.groupPage, 'create')) ...[SalesPrimaryButton(label: 'New group', icon: Icons.add_rounded, onPressed: () => _open(null)), const SizedBox(height: 14)],
          if (groups.isEmpty) const SettingsNote('There is no group yet.'),
          for (final g in groups)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: SettingsGroup(children: [
                SettingsRow(
                  icon: Icons.groups_rounded,
                  color: g.active ? const Color(0xFFA855F7) : AppColors.inkMuted,
                  text: g.name,
                  caption: [if (!g.active) 'Inactive', ?g.updatedBy, if (g.updatedAt != null) _day(g.updatedAt!)].join(' · ').nullIfEmpty,
                  onTap: () => _open(g),
                ),
              ]),
            ),
        ],
      ]);
}

/// One group, or a new one: its name, what it gives and who is in it.
class GroupScreen extends StatefulWidget {
  const GroupScreen({super.key, required this.api, required this.actor, this.group, this.company});
  final AccessApi api;
  final AccessActor actor;
  final AccessGroup? group;
  final String? company;

  @override
  State<GroupScreen> createState() => _GroupScreenState();
}

class _GroupScreenState extends State<GroupScreen> {
  late final _name = TextEditingController(text: widget.group?.name), _code = TextEditingController(text: widget.group?.code), _about = TextEditingController(text: widget.group?.description);
  late bool _active = widget.group?.active ?? true;
  late final Grants _grants = copyGrants(widget.group?.grants ?? const {});
  late var _more = !_active;
  var _busy = false, _done = false, _people = -1;

  bool get _full => widget.group?.fullAccess ?? false;
  bool get _mayEdit => widget.group == null || (widget.actor.may(AccessApi.groupPage, 'edit') && (widget.actor.master || !_full));

  @override
  void initState() {
    super.initState();
    _people = widget.group?.users ?? 0;
    for (final c in [_name, _code, _about]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _code, _about]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _dirty {
    if (_done) return false;
    final g = widget.group;
    return _name.text.trim() != (g?.name ?? '') || _code.text.trim() != (g?.code ?? '') || _about.text.trim() != (g?.description ?? '') || _active != (g?.active ?? true) || !sameGrants(_grants, g?.grants ?? const {});
  }

  Future<void> _run(Future<void> Function() fn, String done) async {
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    try {
      await fn();
      if (!mounted) return;
      settingsToast(context, done);
      setState(() => _done = true);
      // After the page has seen it may close.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
    } on AccessException catch (e) {
      if (mounted) settingsToast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final g = widget.group;
    final name = _name.text.trim();
    if (g != null && _people > 0 && (!sameGrants(_grants, g.grants) || _active != g.active)) {
      final people = '$_people ${_people == 1 ? 'person' : 'people'}';
      if (!await settingsConfirm(context, title: 'Change the access of $people?', text: _active ? 'Everyone in $name gets the new access at once, on the website and in the app.' : 'An inactive group gives nothing: everyone in $name loses what it gave them.', action: 'Save')) return;
      if (!mounted) return;
    }
    // A code from the name when none is typed: "Sales Manager" → SALES_MANAGER.
    final code = _code.text.trim().isEmpty ? name.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '') : _code.text;
    await _run(() => widget.api.saveGroup(id: g?.id, name: name, code: code.length > 60 ? code.substring(0, 60) : code, description: _about.text, active: _active, grants: _grants), '$name saved.');
  }

  Future<void> _members() async {
    final g = widget.group!;
    setState(() => _busy = true);
    ({Set<String> members, List<AccessPerson> people})? all;
    try {
      all = await widget.api.groupPeople(g.id);
    } on AccessException catch (e) {
      if (mounted) settingsToast(context, e.message, error: true);
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (all == null) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PeoplePicker(
        title: g.name,
        people: all!.people,
        members: all.members,
        actor: widget.actor,
        onSave: (add, remove) async {
          await widget.api.setGroupPeople(g.id, add: add, remove: remove);
          if (mounted) setState(() => _people += add.length - remove.length);
        },
      ),
    ));
  }

  Future<void> _delete() async {
    final g = widget.group!;
    if (await settingsConfirm(context, title: 'Delete ${g.name}?', text: 'The group and its permissions are removed. This cannot be undone.', action: 'Delete') && mounted) await _run(() => widget.api.deleteGroup(g.id), '${g.name} deleted.');
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.group;
    final may = _mayEdit && !_busy;
    return AccessLeave(
      dirty: _dirty && !_busy,
      child: SettingsPage(
        title: g?.name ?? 'New group',
        subtitle: widget.company,
        bottom: _mayEdit ? SalesPrimaryButton(label: g == null ? 'Create group' : 'Save changes', busy: _busy, onPressed: _dirty && _name.text.trim().isNotEmpty ? _save : null) : null,
        children: [
          SettingsField(label: 'Group name', controller: _name, enabled: may, max: 150, hint: 'e.g. Sales Officers'),
          if (g != null && widget.actor.manages) ...[
            SettingsGroup(children: [SettingsRow(key: const Key('group-people'), icon: Icons.person_rounded, color: const Color(0xFF3B82F6), text: 'People in this group', value: '$_people', onTap: _busy ? null : _members)]),
            const SizedBox(height: 14),
          ],
          if (_full)
            const SettingsNote('This group gives every page and action.')
          else
            AccessMatrix(
              grants: _grants,
              base: g?.grants ?? const {},
              enabled: may,
              mayGive: widget.actor.may,
              onSet: (keys, on) => setState(() {
                for (final (page, action) in keys) {
                  on ? (_grants[page] ??= {}).add(action) : _grants[page]?.remove(action);
                }
                _grants.removeWhere((_, a) => a.isEmpty);
              }),
            ),
          SettingsGroup(children: [
            SettingsRow(
              key: const Key('group-more'),
              icon: Icons.tune_rounded,
              color: AppColors.inkMuted,
              text: 'More details',
              caption: 'Code, description, active or not',
              trailing: Icon(_more ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: AppColors.inkSoft),
              onTap: () => setState(() => _more = !_more),
            ),
            if (_more) SettingsSwitch(icon: Icons.toggle_on_rounded, color: AppColors.success, text: 'Active', caption: 'An inactive group gives nothing', value: _active, onChanged: may ? (v) => setState(() => _active = v) : null),
          ]),
          if (_more) ...[
            const SizedBox(height: 14),
            SettingsField(label: 'Code (made from the name when empty)', controller: _code, enabled: may, max: 60),
            SettingsField(label: 'Description (optional)', controller: _about, enabled: may, lines: 2, max: 500),
          ],
          if (g != null) ...[
            const SizedBox(height: 12),
            SettingsGroup(children: [
              if (widget.actor.may(AccessApi.groupPage, 'create') && widget.actor.mayGive(g)) SettingsRow(icon: Icons.copy_rounded, color: AppColors.teal, text: 'Make a copy', caption: 'A new inactive group with the same access and no one in it', onTap: _busy || _dirty ? null : () => _run(() => widget.api.copyGroup(g.id), '${g.name} copied. The copy is inactive until you turn it on.')),
              if (widget.actor.may(AccessApi.groupPage, 'delete') && (widget.actor.master || !_full)) SettingsRow(icon: Icons.delete_outline_rounded, color: AppColors.danger, text: 'Delete group', danger: true, caption: _people > 0 ? 'Take everyone out of it first' : null, onTap: _busy || _people > 0 ? null : _delete),
            ]),
          ],
        ],
      ),
    );
  }
}

extension on String {
  String? get nullIfEmpty => isEmpty ? null : this;
}
