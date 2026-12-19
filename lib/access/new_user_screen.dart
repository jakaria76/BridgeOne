import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField;
import '../settings/settings_widgets.dart';
import 'access_api.dart';
import 'access_widgets.dart';
import 'person_screen.dart';

/// Add a new user: the person (new, or an employee without a login), the login and the branches.
class NewUserScreen extends StatefulWidget {
  const NewUserScreen({super.key, required this.api});
  final AccessApi api;

  @override
  State<NewUserScreen> createState() => _NewUserScreenState();
}

class _NewUserScreenState extends State<NewUserScreen> with AccessLoader<NewUserScreen, NewUserOptions> {
  final _name = TextEditingController(), _phone = TextEditingController(), _nid = TextEditingController(), _email = TextEditingController(), _gross = TextEditingController(text: '0');
  final _password = TextEditingController(), _confirm = TextEditingController();
  late final _all = [_name, _phone, _nid, _email, _gross, _password, _confirm];
  var _isNew = true, _signsIn = true, _master = false, _done = false;
  String? _employee, _designation, _type, _office, _supervisor, _manager, _role, _group;
  DateTime _joining = DateUtils.dateOnly(DateTime.now());
  var _org = const OrgAccess();

  @override
  Future<NewUserOptions> fetch() => widget.api.newUserOptions();

  @override
  void initState() {
    super.initState();
    for (final c in _all) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in _all) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _dirty => !_done && (_all.any((c) => c.text.isNotEmpty && c != _gross) || _employee != null || _office != null || !_org.isEmpty);

  Future<void> _pickDate() async {
    final d = await showDatePicker(context: context, initialDate: _joining, firstDate: DateTime(1990), lastDate: DateTime.now().add(const Duration(days: 365)));
    if (d != null) setState(() => _joining = d);
  }

  Future<void> _create() async {
    if (!_isNew && _employee == null) return settingsToast(context, 'Choose the employee.', error: true);
    if (_master && !await settingsConfirm(context, title: 'Make a master user?', text: 'A master user can open and change everything in the ERP, and give it to others.', action: 'Make master')) return;
    if (!mounted) return;
    final o = data!;
    var id = '';
    final name = _isNew ? _name.text.trim() : o.withoutLogin.firstWhere((e) => e.id == _employee).name;
    final ok = await attempt(() async {
      id = await widget.api.createUser(NewUser(
        employeeId: _isNew ? null : _employee,
        name: _name.text,
        phone: _phone.text,
        nid: _nid.text,
        email: _email.text,
        designation: _designation,
        employeeType: _type,
        officeId: _office,
        supervisor: _supervisor,
        lineManager: _manager,
        joining: _joining,
        gross: _gross.text,
        password: _password.text,
        confirm: _confirm.text,
        roleId: _role,
        groupId: _master ? null : _group,
        signsIn: _signsIn,
        master: _master,
        org: _org,
      ));
    }, done: 'Login created for $name.');
    if (!ok || !mounted) return;
    setState(() => _done = true);
    // On to their access, with this form gone.
    await Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => PersonScreen(api: widget.api, id: id, name: name)));
  }

  static List<Named> _texts(List<String> l) => [for (final t in l) (id: t, name: t)];

  @override
  Widget build(BuildContext context) {
    final o = data;
    return AccessLeave(
      dirty: _dirty && !busy,
      child: SettingsPage(title: 'Add a new user', children: [
        ...waiting,
        if (o != null) ...[
          SettingsChoice(options: const [(true, 'New person'), (false, 'Employee without a login')], value: _isNew, onPick: (v) => setState(() => _isNew = v)),
          const SettingsLabel('1 · PERSON'),
          if (!_isNew)
            AccessPick(
              key: const Key('new-employee'),
              label: 'Employee',
              required: true,
              options: [for (final e in o.withoutLogin) (id: e.id, name: e.name)],
              value: _employee,
              onPick: (v) => setState(() {
                _employee = v;
                final mobile = o.withoutLogin.where((e) => e.id == v).firstOrNull?.mobile ?? '';
                if (mobile.isNotEmpty) _phone.text = mobile;
              }),
            )
          else
            SettingsField(label: 'Name', controller: _name, max: 150),
          SettingsField(label: 'Mobile no (used to log in)', controller: _phone, keyboard: TextInputType.phone, max: 30),
          if (_isNew) ...[
            SettingsField(label: 'NID (optional)', controller: _nid, keyboard: TextInputType.number, max: 30),
            SettingsField(label: 'Email (optional)', controller: _email, keyboard: TextInputType.emailAddress, max: 254),
            AccessPick(label: 'Designation', options: _texts(o.designations), value: _designation, none: 'None', onPick: (v) => setState(() => _designation = v)),
            AccessPick(label: 'Employee type', options: _texts(o.types), value: _type, none: 'None', onPick: (v) => setState(() => _type = v)),
            AccessPick(key: const Key('new-office'), label: 'Office', required: true, options: o.offices, value: _office, onPick: (v) => setState(() => _office = v)),
            AccessPick(label: 'Supervisor', options: _texts(o.people), value: _supervisor, none: 'None', onPick: (v) => setState(() => _supervisor = v)),
            AccessPick(label: 'Line manager', options: _texts(o.people), value: _manager, none: 'None', onPick: (v) => setState(() => _manager = v)),
            SalesTapField(label: 'Joining date', required: true, value: MaterialLocalizations.of(context).formatMediumDate(_joining), icon: Icons.calendar_month_rounded, onTap: _pickDate),
            const SizedBox(height: 14),
            SettingsField(label: 'Gross salary', controller: _gross, keyboard: const TextInputType.numberWithOptions(decimal: true), max: 14),
            const SettingsNote('The Employee ID and Attendance ID are the next free ones, and the person is added to the attendance machine.'),
          ],
          const SettingsLabel('2 · LOGIN'),
          AccessPassword(label: 'Password', controller: _password),
          AccessPassword(label: 'Confirm password', controller: _confirm),
          AccessPick(label: 'Role (reports & tabs)', options: o.roles, value: _role, none: 'No role', onPick: (v) => setState(() => _role = v)),
          if (!_master) AccessPick(key: const Key('new-group'), label: 'Permission group', hint: 'Choose, or give pages after saving', options: [for (final g in o.groups) (id: g.id, name: g.name)], value: _group, none: 'No group', onPick: (v) => setState(() => _group = v)),
          SettingsGroup(children: [
            SettingsSwitch(icon: Icons.login_rounded, color: AppColors.success, text: 'Can sign in', caption: 'On this app and the ERP website. Without this, both refuse to log in.', value: _signsIn, onChanged: (v) => setState(() => _signsIn = v)),
            if (o.actor.master) SettingsSwitch(icon: Icons.shield_rounded, color: AppColors.danger, text: 'Master User', caption: 'Full access to everything. Give it only to owners.', value: _master, onChanged: (v) => setState(() => _master = v)),
          ]),
          const SettingsLabel('3 · BRANCHES & OFFICES'),
          OrgEditor(options: o.options, value: _org, onChanged: (v) => setState(() => _org = v)),
          const SizedBox(height: 22),
          SalesPrimaryButton(label: 'Create user', busy: busy, onPressed: _phone.text.trim().isEmpty || _password.text.isEmpty ? null : _create),
        ],
      ]),
    );
  }
}
