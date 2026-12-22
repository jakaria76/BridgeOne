import 'package:flutter/material.dart';

import '../auth/auth_service.dart';
import '../core/theme.dart';
import '../profile/profile_forms.dart' show PillButton;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton;
import '../settings/settings_widgets.dart';
import 'access_api.dart';
import 'access_widgets.dart';
import 'developer_screen.dart';
import 'group_screen.dart';
import 'new_user_screen.dart';
import 'person_screen.dart';
import 'role_screen.dart';

AccessApi accessApi(AuthService auth) => AccessApi(auth.db, userId: auth.user!.id);

/// Configuration › Team Access: people and what they can do, groups, roles and the modules of
/// each branch, all of it the ERP's own access records.
class TeamAccessScreen extends StatefulWidget {
  const TeamAccessScreen({super.key, required this.auth, this.api});
  final AuthService auth;
  final AccessApi? api;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TeamAccessScreen(auth: auth)));

  @override
  State<TeamAccessScreen> createState() => _TeamAccessScreenState();
}

class _TeamAccessScreenState extends State<TeamAccessScreen> with AccessLoader<TeamAccessScreen, AccessActor> {
  late final _api = widget.api ?? accessApi(widget.auth);

  @override
  Future<AccessActor> fetch() => _api.me();

  void _go(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  static const _steps = ['Put a person in a group that fits their job, or choose pages for them one by one.', 'Give the branches, offices and warehouses they work in.', 'They sign in on the ERP website or this app with the same access. A change works at once.'];

  @override
  Widget build(BuildContext context) {
    final me = data;
    return SettingsPage(title: 'Team Access', children: [
      ...waiting,
      if (me != null) ...[
        SettingsGroup(children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Who can do what, in one place', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w500, color: AppColors.ink)),
              const SizedBox(height: 2),
              Text([me.name, ?widget.auth.user?.company ?? widget.auth.user?.businessUnit].join(' · '), style: const TextStyle(fontSize: 14.5, color: AppColors.inkSoft)),
              const SizedBox(height: 8),
              Align(alignment: Alignment.centerLeft, child: me.master ? const AccessTag('Master User', AppColors.success) : AccessTag(me.manages ? 'Manages permissions' : 'Can look only', AppColors.accent)),
            ]),
          ),
        ]),
        if (!me.opens && !me.setsModules)
          const Padding(padding: EdgeInsets.only(top: 18), child: SettingsNote('Your login cannot manage access. Ask the master account for "Manage" on Permission Group.'))
        else ...[
          const SettingsLabel('MANAGE'),
          for (final (icon, color, text, caption, ok, page) in <(IconData, Color, String, String, bool, Widget Function())>[
            (Icons.manage_accounts_rounded, const Color(0xFF3B82F6), 'People & their access', 'Pick a person, then choose what they can do and where.', me.manages, () => PeopleScreen(auth: widget.auth, api: _api, actor: me)),
            (Icons.person_add_alt_1_rounded, AppColors.success, 'Add a new user', 'Create a login, choose branches, then give access.', me.addsPeople, () => NewUserScreen(api: _api)),
            (Icons.groups_rounded, const Color(0xFFA855F7), 'Permission groups', 'Ready-made access for people who do the same job.', me.seesGroups, () => GroupsScreen(api: _api, company: widget.auth.user?.company ?? widget.auth.user?.businessUnit)),
            (Icons.assessment_rounded, AppColors.violet, 'Roles: reports & tabs', 'Who has each role, and the reports and dashboards they can open.', me.opens, () => RolesScreen(api: _api)),
          ])
            if (ok)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: SettingsGroup(children: [SettingsRow(icon: icon, color: color, text: text, caption: caption, onTap: () => _go(page()))]),
              ),
          SettingsGroup(children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Text('How access works', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w500, color: AppColors.ink)),
                for (final (i, s) in _steps.indexed)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      CircleAvatar(radius: 14, backgroundColor: AppColors.accent.withValues(alpha: 0.12), child: Text('${i + 1}', style: const TextStyle(fontSize: 14, color: AppColors.accentStrong))),
                      const SizedBox(width: 12),
                      Expanded(child: Text(s, style: const TextStyle(fontSize: 15, height: 1.4, color: AppColors.inkSoft))),
                    ]),
                  ),
              ]),
            ),
          ]),
          if (me.setsModules) ...[
            const SettingsLabel('BUSINESS'),
            SettingsGroup(children: [SettingsRow(icon: Icons.domain_verification_rounded, color: AppColors.teal, text: 'Business setup', caption: 'The modules each branch uses.', onTap: () => _go(BranchModulesScreen(api: _api)))]),
          ],
        ],
      ],
      // Only for master logins: no one else sees that the CPanel is there.
      if (me != null && (me.master || widget.auth.developer)) ...[
        const SettingsLabel('BRIDGE ONE DEVELOPERS'),
        SettingsGroup(children: [
          SettingsRow(
            key: const Key('cpanel'),
            icon: Icons.developer_mode_rounded,
            color: const Color(0xFF312E81),
            text: 'Business setup (CPanel)',
            caption: widget.auth.developer ? 'Developer mode is on: open the CPanel' : 'Developers sign in to open everything in the app',
            onTap: () => openCpanel(context, widget.auth),
          ),
        ]),
      ],
    ]);
  }
}

/// Every login, to find one by name, mobile, group or state.
class PeopleScreen extends StatefulWidget {
  const PeopleScreen({super.key, required this.auth, required this.api, required this.actor});
  final AuthService auth;
  final AccessApi api;
  final AccessActor actor;

  @override
  State<PeopleScreen> createState() => _PeopleScreenState();
}

class _PeopleScreenState extends State<PeopleScreen> with AccessLoader<PeopleScreen, List<AccessPerson>> {
  final _search = TextEditingController();
  var _show = 'All';

  @override
  Future<List<AccessPerson>> fetch() => widget.api.people();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _fits(AccessPerson p) => switch (_show) { 'All' => true, 'No group' => !p.master && p.groups.isEmpty, 'Cannot sign in' => p.blocked, _ => p.groups.contains(_show) };

  Future<void> _open(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    if (mounted) await load();
  }

  @override
  Widget build(BuildContext context) {
    final all = data;
    if (all == null) return SettingsPage(title: 'People & access', children: waiting);
    final term = _search.text.trim().toLowerCase();
    final found = [for (final p in all) if (_fits(p) && (term.isEmpty || '${p.name} ${p.phone} ${p.employeeCode ?? ''} ${p.role ?? ''} ${p.designation ?? ''} ${p.office ?? ''}'.toLowerCase().contains(term))) p];
    final groups = {for (final p in all) ...p.groups}.toList()..sort();
    return AccessListPage(
      title: 'People & access',
      subtitle: found.length == all.length ? '${all.length} people' : '${found.length} of ${all.length} people',
      count: found.length,
      empty: 'No one matches. Change the search or the filter.',
      header: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          key: const Key('people-search'),
          controller: _search,
          onChanged: (_) => setState(() {}),
          decoration: accessSearch('Search name or mobile', term.isEmpty ? null : () => setState(_search.clear)),
        ),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final f in ['All', ...groups, 'No group', if (all.any((p) => p.blocked)) 'Cannot sign in'])
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(f),
                  selected: _show == f,
                  showCheckmark: false,
                  selectedColor: AppColors.accent,
                  backgroundColor: Colors.white,
                  side: BorderSide.none,
                  labelStyle: TextStyle(fontSize: 14, color: _show == f ? Colors.white : AppColors.inkSoft),
                  onSelected: (_) => setState(() => _show = f),
                ),
              ),
          ]),
        ),
        if (widget.actor.addsPeople) ...[
          const SizedBox(height: 10),
          SalesPrimaryButton(label: 'Add a new user', icon: Icons.person_add_alt_1_rounded, onPressed: () => _open(NewUserScreen(api: widget.api))),
        ],
      ]),
      itemBuilder: (_, i) {
        final p = found[i];
        return SettingsGroup(children: [
          InkWell(
            key: Key('person-${p.id}'),
            onTap: () => _open(PersonScreen(api: widget.api, id: p.id, name: p.name)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
              child: Row(children: [
                PersonAvatar(p.name),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, color: AppColors.ink)),
                    Text(personLine(p), style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted)),
                    const SizedBox(height: 6),
                    Wrap(spacing: 6, runSpacing: 5, children: personTags(p)),
                  ]),
                ),
                const Icon(Icons.chevron_right_rounded, color: AppColors.inkSoft),
              ]),
            ),
          ),
        ]);
      },
    );
  }
}

/// The modules each branch uses; one switched off is closed there for everyone, on the website too.
class BranchModulesScreen extends StatefulWidget {
  const BranchModulesScreen({super.key, required this.api});
  final AccessApi api;

  @override
  State<BranchModulesScreen> createState() => _BranchModulesScreenState();
}

class _BranchModulesScreenState extends State<BranchModulesScreen> with AccessLoader<BranchModulesScreen, List<BranchModules>> {
  String? _unit;

  @override
  Future<List<BranchModules>> fetch() => widget.api.branches();

  @override
  void loaded() => _unit ??= data!.firstOrNull?.id;

  Future<void> _set(BranchModules b, String id, String name, bool on) async {
    final sure = await settingsConfirm(
      context,
      title: on ? 'Turn on $name?' : 'Turn off $name?',
      text: on ? 'Everyone with access to $name can use it in ${b.name} again.' : '$name closes for everyone in ${b.name}, on the ERP website and in this app, the master account too. Nothing is deleted.',
      action: on ? 'Turn on' : 'Turn off',
    );
    if (!sure || !mounted) return;
    if (await attempt(() => widget.api.setModule(b.id, id, on: on), done: '$name is ${on ? 'on' : 'off'} in ${b.name}.')) await load();
  }

  @override
  Widget build(BuildContext context) {
    final units = data;
    final b = units?.where((u) => u.id == _unit).firstOrNull;
    return SettingsPage(title: 'Business setup', action: busy ? const PillButton(label: '', busy: true, onPressed: null) : null, children: [
      ...waiting,
      if (b != null) ...[
        const SettingsNote('Choose which modules a branch uses. A module that is off is closed there for everyone.'),
        const SizedBox(height: 16),
        AccessPick(label: 'Branch', options: [for (final u in units!) (id: u.id, name: u.name)], value: _unit, onPick: (id) => setState(() => _unit = id)),
        SettingsGroup(children: [
          for (final m in branchModules.entries)
            SwitchListTile(
              key: Key('module-${m.key}'),
              value: !b.off.contains(m.key),
              activeTrackColor: AppColors.accent,
              title: Text(m.value, style: const TextStyle(fontSize: 16, color: AppColors.ink)),
              onChanged: busy ? null : (on) => _set(b, m.key, m.value, on),
            ),
        ]),
      ],
    ]);
  }
}
