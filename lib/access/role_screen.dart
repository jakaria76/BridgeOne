import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../profile/profile_forms.dart' show PillButton;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton;
import '../settings/settings_widgets.dart';
import 'access_api.dart';
import 'access_widgets.dart';

/// Roles: the ERP's names for jobs, each with its people and the reports they can open.
class RolesScreen extends StatefulWidget {
  const RolesScreen({super.key, required this.api});
  final AccessApi api;

  @override
  State<RolesScreen> createState() => _RolesScreenState();
}

class _RolesScreenState extends State<RolesScreen> with AccessLoader<RolesScreen, ({AccessActor actor, List<AccessRole> roles})> {
  final _name = TextEditingController();

  @override
  Future<({AccessActor actor, List<AccessRole> roles})> fetch() => widget.api.roles();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    if (await attempt(() => widget.api.addRole(_name.text), done: 'Role "${_name.text.trim()}" added.')) {
      _name.clear();
      await load();
    }
  }

  Future<void> _open(AccessRole r) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => RoleScreen(api: widget.api, actor: data!.actor, role: r)));
    if (mounted) await load();
  }

  @override
  Widget build(BuildContext context) => SettingsPage(title: 'Roles', children: [
        const SettingsNote('Open a role to choose its people and the reports and dashboards they can open.'),
        const SizedBox(height: 14),
        ...waiting,
        if (data case (:final actor, :final roles)) ...[
          if (actor.addsRoles) ...[
            SettingsField(label: 'New role', controller: _name, enabled: !busy, max: 100),
            SalesPrimaryButton(label: 'Add role', icon: Icons.add_rounded, busy: busy, onPressed: _add),
            const SizedBox(height: 18),
          ],
          if (roles.isEmpty) const SettingsNote('There is no role yet.'),
          for (final r in roles)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: SettingsGroup(children: [SettingsRow(icon: Icons.badge_rounded, color: const Color(0xFFA855F7), text: r.name, caption: '${r.users} ${r.users == 1 ? 'person' : 'people'}', onTap: actor.manages ? () => _open(r) : null)]),
            ),
        ],
      ]);
}

typedef _RoleData = ({Set<String> members, List<AccessPerson> people, List<RoleReport> reports, int counted});

class RoleScreen extends StatefulWidget {
  const RoleScreen({super.key, required this.api, required this.actor, required this.role});
  final AccessApi api;
  final AccessActor actor;
  final AccessRole role;

  @override
  State<RoleScreen> createState() => _RoleScreenState();
}

class _RoleScreenState extends State<RoleScreen> with AccessLoader<RoleScreen, _RoleData> {
  /// Reports switched here and not saved yet.
  final _changes = <String, bool>{};

  @override
  Future<_RoleData> fetch() => widget.api.role(widget.role.id);

  @override
  void loaded() => _changes.clear();

  Future<void> _people() async {
    final d = data!;
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => PeoplePicker(
        title: widget.role.name,
        people: d.people,
        members: d.members,
        actor: widget.actor,
        note: (p) => p.role == null || d.members.contains(p.id) ? null : 'Now ${p.role}; picking moves them here',
        onSave: (add, remove) => widget.api.setRolePeople(widget.role.id, add: add, remove: remove),
      ),
    ));
    if (changed == true && mounted) await load();
  }

  Future<void> _save() async {
    final d = data!;
    final n = '${d.counted} ${d.counted == 1 ? 'person' : 'people'}';
    if (!await settingsConfirm(context, title: 'Change reports for $n?', text: 'The ${_changes.length == 1 ? 'report' : '${_changes.length} reports'} you switched will open or close for everyone who has the role ${widget.role.name} now.', action: 'Save') || !mounted) return;
    var changed = 0;
    if (await attempt(() async => changed = await widget.api.setRoleReports(widget.role.id, _changes)) && mounted) {
      settingsToast(context, 'Saved. Access changed for $changed ${changed == 1 ? 'person' : 'people'}.');
      await load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = data;
    if (d == null) return SettingsPage(title: widget.role.name, children: waiting);
    final modules = {for (final r in d.reports) r.module};
    return AccessLeave(
      dirty: _changes.isNotEmpty && !busy,
      child: SettingsPage(
        title: widget.role.name,
        action: PillButton(label: 'Save', busy: busy, onPressed: _changes.isEmpty ? null : _save),
        children: [
          SettingsGroup(children: [SettingsRow(key: const Key('role-people'), icon: Icons.person_rounded, color: const Color(0xFF3B82F6), text: 'People with this role', value: '${d.members.length}', onTap: busy || _changes.isNotEmpty ? null : _people)]),
          const SizedBox(height: 14),
          SettingsNote(d.counted == 0 ? 'Give the role to people first; then you can open reports for them here.' : 'A switch works for the ${d.counted} who have this role now. Someone who gets the role later keeps their own access, so save here again for them.'),
          for (final m in modules) ...[
            SettingsLabel(m.toUpperCase()),
            SettingsGroup(children: [
              for (final r in d.reports.where((r) => r.module == m))
                SwitchListTile(
                  key: Key('report-${r.page.key}'),
                  value: _changes[r.page.key] ?? (d.counted > 0 && r.open == d.counted),
                  activeTrackColor: AppColors.accent,
                  title: Text(r.page.label, style: const TextStyle(fontSize: 15.5, color: AppColors.ink)),
                  subtitle: Text(
                    _changes.containsKey(r.page.key) ? 'Not saved yet' : (r.open == 0 ? 'No one can open it' : (r.open == d.counted ? 'Everyone can open it' : '${r.open} of ${d.counted} can open it')),
                    style: TextStyle(fontSize: 13, color: _changes.containsKey(r.page.key) ? AppColors.warning : AppColors.inkMuted),
                  ),
                  onChanged: busy || d.counted == 0 || !widget.actor.may(r.page.key, 'view')
                      ? null
                      : (on) => setState(() {
                            // Back to how it is now: nothing to save.
                            (on && r.open == d.counted) || (!on && r.open == 0) ? _changes.remove(r.page.key) : _changes[r.page.key] = on;
                          }),
                ),
            ]),
          ],
        ],
      ),
    );
  }
}
