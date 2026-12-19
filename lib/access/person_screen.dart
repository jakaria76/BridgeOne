import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../profile/profile_forms.dart' show PillButton;
import '../settings/settings_widgets.dart';
import 'access_api.dart';
import 'access_widgets.dart';

enum _Part { access, pages, branches, login }

/// One person: their groups, pages, branches and login. One Save writes everything that changed.
class PersonScreen extends StatefulWidget {
  const PersonScreen({super.key, required this.api, required this.id, required this.name});
  final AccessApi api;
  final String id, name;

  @override
  State<PersonScreen> createState() => _PersonScreenState();
}

class _PersonScreenState extends State<PersonScreen> with AccessLoader<PersonScreen, PersonAccess> {
  var _part = _Part.access;
  late bool _signsIn, _master, _hideStock;
  late String _status;
  String? _roleId;
  late Set<String> _groups;
  late Map<(String, String), bool> _own;
  late OrgAccess _org;
  final _phone = TextEditingController(), _password = TextEditingController(), _confirm = TextEditingController();

  @override
  Future<PersonAccess> fetch() => widget.api.person(widget.id);

  @override
  void loaded() {
    final p = data!;
    _signsIn = p.person.signsIn;
    _master = p.person.master;
    _status = p.person.status;
    _groups = {...p.groupIds};
    _own = {...p.overrides};
    _org = p.org;
    _roleId = p.roleId;
    _hideStock = p.hideStock;
    _phone.text = p.person.phone;
    _password.clear();
    _confirm.clear();
  }

  @override
  void initState() {
    super.initState();
    for (final c in [_phone, _password, _confirm]) {
      c.addListener(() {
        if (mounted && data != null) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    for (final c in [_phone, _password, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _accessChanged {
    final p = data!;
    return _signsIn != p.person.signsIn || _status != p.person.status || _master != p.person.master || _groups.length != p.groupIds.length || !_groups.containsAll(p.groupIds) || _own.length != p.overrides.length || _own.entries.any((e) => p.overrides[e.key] != e.value);
  }

  bool get _orgChanged => !_org.same(data!.org);
  bool get _loginChanged => _phone.text.trim() != data!.person.phone || _roleId != data!.roleId || _hideStock != data!.hideStock || _password.text.isNotEmpty || _confirm.text.isNotEmpty;
  bool get _dirty => data != null && (_accessChanged || _orgChanged || _loginChanged);

  Grants get _base => baseGrants([for (final g in data!.groups) if (_groups.contains(g.id)) g]);

  Future<void> _save() async {
    final p = data!;
    final name = p.person.name;
    if (_master && !p.person.master && !await settingsConfirm(context, title: 'Make $name a master?', text: 'A master user can open and change everything in the ERP, and give it to others.', action: 'Make master')) return;
    if (!mounted) return;
    final blocks = !_master && (!_signsIn || _status != 'ACTIVE');
    if (blocks && !p.person.blocked && !await settingsConfirm(context, title: 'Stop $name from signing in?', text: 'They are signed out of the ERP website now, and of this app when it is next opened. Their records stay.', action: 'Stop sign-in')) return;
    if (!mounted) return;
    final saved = await attempt(
      () => widget.api.savePerson(
        p.person.id,
        access: _accessChanged ? (signsIn: _signsIn, status: _status, master: _master == p.person.master ? null : _master, groupIds: _groups, overrides: _own) : null,
        org: _orgChanged ? _org : null,
        login: _loginChanged ? (phone: _phone.text, roleId: _roleId, hideStock: _hideStock, password: _password.text, confirm: _confirm.text) : null,
      ),
      done: 'Saved. $name has the new access now.',
    );
    if (saved && mounted) await load();
  }

  /// Gives or takes on top of the groups; a change that only repeats them is dropped.
  void _set(Iterable<(String, String)> keys, bool on) {
    final base = _base;
    setState(() {
      for (final k in keys) {
        (base[k.$1]?.contains(k.$2) ?? false) == on ? _own.remove(k) : _own[k] = on;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = data;
    if (p == null) return SettingsPage(title: widget.name, children: waiting);
    final may = p.block == null && !busy;
    return AccessLeave(
      dirty: _dirty && !busy,
      child: SettingsPage(
        title: p.person.name,
        action: p.block == null ? PillButton(label: 'Save', busy: busy, onPressed: _dirty ? _save : null) : null,
        children: [
          if (problem != null) ...waiting,
          SettingsGroup(children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(children: [
                PersonAvatar(p.person.name),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text([?p.person.employeeCode, personLine(p.person)].join(' · '), style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
                    Text(p.person.lastLogin == null ? 'Never signed in' : 'Last sign-in ${_when(p.person.lastLogin!)}', style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                    const SizedBox(height: 6),
                    Wrap(spacing: 6, runSpacing: 5, children: personTags(p.person)),
                  ]),
                ),
              ]),
            ),
          ]),
          const SizedBox(height: 14),
          if (p.block != null) ...[SettingsNote('${p.block} You can look, not change.'), const SizedBox(height: 14)],
          SettingsChoice(options: const [(_Part.access, 'Group'), (_Part.pages, 'Pages'), (_Part.branches, 'Branches'), (_Part.login, 'Login')], value: _part, onPick: (v) => setState(() => _part = v)),
          const SizedBox(height: 4),
          ...switch (_part) {
            _Part.access => _accessPart(p, may),
            _Part.pages => _pagesPart(p, may),
            _Part.branches => [const SizedBox(height: 14), OrgEditor(options: p.options, value: _org, enabled: may, onChanged: (v) => setState(() => _org = v))],
            _Part.login => _loginPart(p, may),
          },
        ],
      ),
    );
  }

  static String _when(DateTime at) {
    final d = at.toUtc().add(const Duration(hours: 6));
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day} ${months[d.month - 1]} ${d.year}, ${d.hour % 12 == 0 ? 12 : d.hour % 12}:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
  }

  List<Widget> _accessPart(PersonAccess p, bool may) => [
        const SettingsLabel('SIGN-IN'),
        SettingsGroup(children: [
          SettingsSwitch(key: const Key('signs-in'), icon: Icons.login_rounded, color: AppColors.success, text: 'Can sign in', caption: 'On the ERP website and in this app', value: _signsIn, onChanged: may ? (v) => setState(() => _signsIn = v) : null),
          if (p.actor.master) SettingsSwitch(key: const Key('master'), icon: Icons.shield_rounded, color: AppColors.danger, text: 'Master User', caption: 'Full access to everything. Give it only to owners.', value: _master, onChanged: may ? (v) => setState(() => _master = v) : null),
        ]),
        const SizedBox(height: 12),
        IgnorePointer(ignoring: !may, child: SettingsChoice(options: const [('ACTIVE', 'Active'), ('SUSPENDED', 'Suspended'), ('INACTIVE', 'Inactive')], value: _status, onPick: (v) => setState(() => _status = v))),
        const SettingsLabel('PERMISSION GROUPS'),
        if (_master)
          const SettingsNote('A master user has everything; groups change nothing for them.')
        else ...[
          if (p.groups.isEmpty) const SettingsNote('There is no permission group yet.'),
          SettingsGroup(children: [
            for (final g in p.groups)
              CheckboxListTile(
                key: Key('group-${g.id}'),
                value: _groups.contains(g.id),
                activeColor: AppColors.accent,
                // Taking a group away is always fine; giving it needs its permissions.
                onChanged: may && (_groups.contains(g.id) || p.actor.mayGive(g)) ? (on) => setState(() => on! ? _groups.add(g.id) : _groups.remove(g.id)) : null,
                title: Text(g.name, style: const TextStyle(fontSize: 16, color: AppColors.ink)),
                subtitle: Text(g.fullAccess ? 'Everything' : '${g.grants.length} ${g.grants.length == 1 ? 'page' : 'pages'}${g.active ? '' : ' · inactive, gives nothing'}', style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
              ),
          ]),
          const SizedBox(height: 12),
          const SettingsNote('Several groups add up. To give or take single pages for this person only, open Pages.'),
        ],
      ];

  List<Widget> _pagesPart(PersonAccess p, bool may) {
    if (_master) return const [SizedBox(height: 14), SettingsNote('A master user can open and do everything.')];
    return [
      const SizedBox(height: 14),
      const SettingsNote('Blue comes from the groups. Tap to change it for this person only: green is added, red is taken away.'),
      if (_own.isNotEmpty && may)
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(key: const Key('drop-own'), onPressed: () => setState(_own.clear), child: Text('Back to the groups only (${_own.length} own ${_own.length == 1 ? 'change' : 'changes'})')),
        )
      else
        const SizedBox(height: 14),
      AccessMatrix(grants: withOverrides(_base, _own), base: _base, overrides: _own, enabled: may, mayGive: p.actor.may, onSet: _set),
    ];
  }

  List<Widget> _loginPart(PersonAccess p, bool may) => [
        const SettingsLabel('LOGIN'),
        SettingsField(label: 'Mobile no (used to log in)', controller: _phone, enabled: may, keyboard: TextInputType.phone, max: 30),
        AccessPick(label: 'Role', options: p.roles, value: _roleId, none: 'No role', enabled: may, onPick: (v) => setState(() => _roleId = v)),
        SettingsGroup(children: [SettingsSwitch(icon: Icons.visibility_off_rounded, color: AppColors.orange, text: 'Hide stock in Sales', caption: 'Stock levels are not shown to this person', value: _hideStock, onChanged: may ? (v) => setState(() => _hideStock = v) : null)]),
        const SettingsLabel('NEW PASSWORD'),
        AccessPassword(label: 'New password', controller: _password, enabled: may),
        AccessPassword(label: 'Confirm new password', controller: _confirm, enabled: may),
        const SettingsNote('Leave both empty to keep the password. A new one signs the person out everywhere, so tell them.'),
      ];
}

/// The branches, offices and warehouses given, and the picker that adds more.
class OrgEditor extends StatefulWidget {
  const OrgEditor({super.key, required this.options, required this.value, required this.onChanged, this.enabled = true});
  final OrgOptions options;
  final OrgAccess value;
  final ValueChanged<OrgAccess> onChanged;
  final bool enabled;

  @override
  State<OrgEditor> createState() => _OrgEditorState();
}

class _OrgEditorState extends State<OrgEditor> {
  static const _all = '*';
  String? _unit, _office, _warehouse;

  void _add() {
    widget.onChanged(widget.value.add(widget.options, unit: _unit == _all ? null : _unit, office: _office == _all ? null : _office, allOffice: _office == _all, warehouse: _warehouse == _all ? null : _warehouse, allWarehouse: _warehouse == _all));
    setState(() => _unit = _office = _warehouse = null);
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.options;
    final rows = widget.value.rows(o);
    final offices = [for (final x in o.offices) if (_unit == _all || x.unit == _unit) (id: x.id, name: x.name)];
    final stores = [for (final w in o.warehouses) if (_office == _all ? offices.any((x) => x.id == w.office) : w.office == _office) (id: w.id, name: w.name)];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (rows.isEmpty) const SettingsNote('No branch is given, so this person is not limited: they see every branch, office and warehouse. Add a branch to limit them.'),
      for (final r in rows)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: SettingsGroup(children: [
            ListTile(
              contentPadding: const EdgeInsets.fromLTRB(16, 2, 4, 2),
              title: Text(r.office.isEmpty ? r.unit : '${r.unit} · ${r.office}', style: const TextStyle(fontSize: 15.5, color: AppColors.ink)),
              subtitle: r.warehouses.isEmpty ? null : Text(r.warehouses, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
              trailing: widget.enabled ? IconButton(tooltip: 'Remove', onPressed: () => widget.onChanged(widget.value.remove(o, r.key)), icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger)) : null,
            ),
          ]),
        ),
      if (widget.enabled && !(widget.value.allUnits && widget.value.allOffices && widget.value.allWarehouses)) ...[
        const SettingsLabel('ADD A BRANCH'),
        AccessPick(key: const Key('org-unit'), label: 'Branch', options: [(id: _all, name: 'All branches'), for (final u in o.units) u], value: _unit, onPick: (v) => setState(() { _unit = v; _office = _warehouse = null; })),
        AccessPick(key: const Key('org-office'), label: 'Office', hint: 'All offices of the branch', none: 'All offices of the branch', enabled: _unit != null, options: [if (offices.length > 1) (id: _all, name: 'Every office, with warehouses'), ...offices], value: _office, onPick: (v) => setState(() { _office = v; _warehouse = null; })),
        AccessPick(key: const Key('org-warehouse'), label: 'Warehouse (optional)', none: 'No warehouse', enabled: _office != null && stores.isNotEmpty, options: [if (stores.isNotEmpty) (id: _all, name: 'All warehouses'), ...stores], value: _warehouse, onPick: (v) => setState(() => _warehouse = v)),
        OutlinedButton.icon(
          key: const Key('org-add'),
          onPressed: _unit == null ? null : _add,
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50), foregroundColor: AppColors.accentStrong, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
          icon: const Icon(Icons.add_rounded),
          label: const Text('Add', style: TextStyle(fontSize: 16)),
        ),
      ],
    ]);
  }
}

class AccessPassword extends StatefulWidget {
  const AccessPassword({super.key, required this.label, required this.controller, this.enabled = true});
  final String label;
  final TextEditingController controller;
  final bool enabled;

  @override
  State<AccessPassword> createState() => _AccessPasswordState();
}

class _AccessPasswordState extends State<AccessPassword> {
  var _hidden = true;

  @override
  Widget build(BuildContext context) => SettingsField(
        label: widget.label,
        controller: widget.controller,
        enabled: widget.enabled,
        max: 128,
        hidden: _hidden,
        suffix: IconButton(tooltip: _hidden ? 'Show' : 'Hide', onPressed: () => setState(() => _hidden = !_hidden), icon: Icon(_hidden ? Icons.visibility_rounded : Icons.visibility_off_rounded, color: AppColors.inkSoft)),
      );
}
