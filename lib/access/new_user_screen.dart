import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField;
import '../settings/settings_widgets.dart';
import 'access_api.dart';
import 'access_widgets.dart';
import 'person_screen.dart';

/// Add a new user: the person (new, or an employee without a login), their job and personal
/// details, the login and the branches, on numbered cards with what is still missing at the foot.
class NewUserScreen extends StatefulWidget {
  const NewUserScreen({super.key, required this.api});
  final AccessApi api;

  @override
  State<NewUserScreen> createState() => _NewUserScreenState();
}

class _NewUserScreenState extends State<NewUserScreen> with AccessLoader<NewUserScreen, NewUserOptions> {
  final _name = TextEditingController(), _phone = TextEditingController(), _nid = TextEditingController(), _email = TextEditingController(), _gross = TextEditingController(text: '0');
  final _address = TextEditingController(), _password = TextEditingController(), _confirm = TextEditingController();
  late final _all = [_name, _phone, _nid, _email, _gross, _address, _password, _confirm];
  var _isNew = true, _signsIn = true, _hideStock = false, _master = false, _done = false, _personalOpen = false;
  String? _employee, _designation, _department, _type, _office, _supervisor, _manager, _role, _group, _gender, _religion, _blood;
  DateTime _joining = DateUtils.dateOnly(DateTime.now());
  DateTime? _birth;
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

  bool get _dirty =>
      !_done &&
      (_all.any((c) => c.text.isNotEmpty && c != _gross) ||
          [_employee, _office, _designation, _department, _type, _supervisor, _manager, _gender, _religion, _blood, _birth].any((v) => v != null) ||
          !_org.isEmpty);

  String get _personName => _isNew ? _name.text.trim() : data?.withoutLogin.where((e) => e.id == _employee).firstOrNull?.name ?? '';
  bool get _phoneOk => AccessApi.validPhone(_phone.text);
  bool get _longEnough => _password.text.length >= 6;
  bool get _matches => _password.text.isNotEmpty && _password.text == _confirm.text;
  double? get _grossValue => _gross.text.trim().isEmpty ? 0 : double.tryParse(_gross.text.trim().replaceAll(',', ''));

  bool get _personDone => (_isNew ? _name.text.trim().isNotEmpty : _employee != null) && _phoneOk;
  bool get _jobDone => _office != null && (_grossValue ?? -1) >= 0;
  bool get _personalDone => _gender != null || _religion != null || _blood != null || _birth != null || _address.text.trim().isNotEmpty;
  bool get _loginDone => _longEnough && _matches;

  /// What must still be filled before the login can be made.
  List<String> get _missing => [
        if (_isNew && _name.text.trim().isEmpty) 'name',
        if (!_isNew && _employee == null) 'employee',
        if (!_phoneOk) 'mobile no',
        if (_isNew && _office == null) 'office',
        if (_isNew && _grossValue == null) 'gross salary',
        if (!_longEnough) 'password',
        if (_longEnough && !_matches) 'matching passwords',
      ];

  Future<DateTime?> _date(DateTime initial, DateTime first, DateTime last) => showDatePicker(context: context, initialDate: initial, firstDate: first, lastDate: last);

  Future<void> _pickJoining() async {
    final d = await _date(_joining, DateTime(1990), DateTime.now().add(const Duration(days: 365)));
    if (d != null) setState(() => _joining = d);
  }

  Future<void> _pickBirth() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final d = await _date(_birth ?? DateTime(today.year - 25), DateTime(1940), today);
    if (d != null) setState(() => _birth = d);
  }

  Future<void> _create() async {
    if (!_isNew && _employee == null) return settingsToast(context, 'Choose the employee.', error: true);
    if (_master && !await settingsConfirm(context, title: 'Make a master user?', text: 'A master user can open and change everything in the ERP, and give it to others.', action: 'Make master')) return;
    if (!mounted) return;
    var id = '';
    final name = _personName;
    final ok = await attempt(() async {
      id = await widget.api.createUser(NewUser(
        employeeId: _isNew ? null : _employee,
        name: _name.text,
        phone: _phone.text,
        nid: _nid.text,
        email: _email.text,
        designation: _designation,
        department: _department,
        employeeType: _type,
        officeId: _office,
        supervisor: _supervisor,
        lineManager: _manager,
        joining: _joining,
        gross: _gross.text,
        gender: _gender,
        religion: _religion,
        bloodGroup: _blood,
        birth: _birth,
        address: _address.text,
        password: _password.text,
        confirm: _confirm.text,
        roleId: _role,
        groupId: _master ? null : _group,
        signsIn: _signsIn,
        hideStock: _hideStock,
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
  String _day(DateTime d) => MaterialLocalizations.of(context).formatMediumDate(d);

  @override
  Widget build(BuildContext context) {
    final o = data;
    final missing = _missing;
    return AccessLeave(
      dirty: _dirty && !busy,
      child: SettingsPage(
        title: 'Add a new user',
        subtitle: 'Employee, login and branches in one go',
        bottom: o == null
            ? null
            : _Foot(
                missing: missing,
                button: SalesPrimaryButton(label: 'Create user', icon: Icons.person_add_alt_1_rounded, busy: busy, onPressed: missing.isEmpty ? _create : null),
              ),
        children: [
          ...waiting,
          if (o != null) ..._form(o),
        ],
      ),
    );
  }

  List<Widget> _form(NewUserOptions o) {
    final officeName = o.offices.where((f) => f.id == _office).firstOrNull?.name;
    final steps = _isNew ? [_personDone, _jobDone, _loginDone] : [_personDone, _loginDone];
    var n = 0;
    String step() => '${++n}';
    return [
      _Hero(
        name: _personName,
        line: _isNew ? [?_designation, ?officeName].join(' · ') : 'Gets a login to the app and the ERP',
        badge: _isNew ? (o.nextCode == null ? null : 'ID ${o.nextCode}') : 'No login yet',
        done: steps.where((s) => s).length,
        of: steps.length,
      ),
      const SizedBox(height: 14),
      SettingsChoice(options: const [(true, 'New person'), (false, 'Employee without a login')], value: _isNew, onPick: (v) => setState(() => _isNew = v)),
      const SizedBox(height: 14),
      _Section(
        step: step(),
        icon: Icons.badge_rounded,
        color: AppColors.accent,
        title: 'Person',
        caption: _isNew ? 'Who they are and how to reach them' : 'Pick the employee who needs a login',
        done: _personDone,
        children: [
          if (!_isNew)
            AccessPick(
              key: const Key('new-employee'),
              label: 'Employee',
              required: true,
              hint: o.withoutLogin.isEmpty ? 'Every employee has a login' : 'Choose',
              enabled: o.withoutLogin.isNotEmpty,
              options: [for (final e in o.withoutLogin) (id: e.id, name: e.name)],
              value: _employee,
              onPick: (v) => setState(() {
                _employee = v;
                final mobile = o.withoutLogin.where((e) => e.id == v).firstOrNull?.mobile ?? '';
                if (mobile.isNotEmpty) _phone.text = mobile;
              }),
            )
          else
            SettingsField(label: 'Name', controller: _name, max: 150, hint: 'Full name'),
          SettingsField(label: 'Mobile no (used to log in)', controller: _phone, keyboard: TextInputType.phone, max: 30, hint: '01XXXXXXXXX'),
          if (_phone.text.trim().isNotEmpty) _Hint(ok: _phoneOk, text: _phoneOk ? 'They sign in with this number.' : 'Use 6 to 15 digits, like 01712345678.'),
          if (_isNew) ...[
            _Pair(
              SettingsField(label: 'NID (optional)', controller: _nid, keyboard: TextInputType.number, max: 30),
              SettingsField(label: 'Email (optional)', controller: _email, keyboard: TextInputType.emailAddress, max: 254),
            ),
          ],
        ],
      ),
      if (_isNew) ...[
        _Section(
          step: step(),
          icon: Icons.work_rounded,
          color: AppColors.violet,
          title: 'Job',
          caption: 'Position, office, reporting and salary',
          done: _jobDone,
          children: [
            _TextPick(key: const Key('new-designation'), label: 'Designation', options: o.designations, value: _designation, onPick: (v) => setState(() => _designation = v)),
            _TextPick(key: const Key('new-department'), label: 'Department', options: o.departments, value: _department, onPick: (v) => setState(() => _department = v)),
            AccessPick(label: 'Employee type', options: _texts(o.types), value: _type, none: 'None', onPick: (v) => setState(() => _type = v)),
            AccessPick(key: const Key('new-office'), label: 'Office', required: true, options: o.offices, value: _office, onPick: (v) => setState(() => _office = v)),
            AccessPick(label: 'Supervisor', options: _texts(o.people), value: _supervisor, none: 'None', onPick: (v) => setState(() => _supervisor = v)),
            AccessPick(label: 'Line manager', options: _texts(o.people), value: _manager, none: 'None', onPick: (v) => setState(() => _manager = v)),
            SalesTapField(label: 'Joining date', required: true, value: _day(_joining), icon: Icons.calendar_month_rounded, onTap: _pickJoining),
            const SizedBox(height: 14),
            SettingsField(label: 'Gross salary', controller: _gross, keyboard: const TextInputType.numberWithOptions(decimal: true), max: 14, suffix: const Padding(padding: EdgeInsets.all(16), child: Text('৳', style: TextStyle(fontSize: 17, color: AppColors.inkMuted)))),
            if (_grossValue == null)
              const _Hint(ok: false, text: 'Enter the gross salary as a number.')
            else if (_grossValue! > 0)
              _Split(AccessApi.splitGross(_grossValue!)),
          ],
        ),
        _Section(
          key: const Key('section-personal'),
          step: step(),
          icon: Icons.person_rounded,
          color: AppColors.teal,
          title: 'Personal',
          caption: _personalOpen ? 'Can also be filled later in the ERP' : 'Gender, religion, blood group, birth, address',
          done: _personalDone,
          optional: true,
          open: _personalOpen,
          onToggle: () => setState(() => _personalOpen = !_personalOpen),
          children: [
            _Chips(label: 'Gender', keyName: 'gender', options: AccessApi.genders, value: _gender, onPick: (v) => setState(() => _gender = v)),
            _Chips(label: 'Religion', keyName: 'religion', options: AccessApi.religions, value: _religion, onPick: (v) => setState(() => _religion = v)),
            _Chips(label: 'Blood group', keyName: 'blood', options: AccessApi.bloodGroups, value: _blood, onPick: (v) => setState(() => _blood = v)),
            SalesTapField(label: 'Date of birth', value: _birth == null ? null : _day(_birth!), placeholder: 'Choose', showPlaceholder: true, icon: Icons.cake_rounded, onTap: _pickBirth),
            const SizedBox(height: 14),
            SettingsField(label: 'Present address', controller: _address, max: 500, lines: 2),
          ],
        ),
      ],
      _Section(
        step: step(),
        icon: Icons.key_rounded,
        color: AppColors.orange,
        title: 'Login & access',
        caption: 'Password, role and what they can open',
        done: _loginDone,
        children: [
          AccessPassword(label: 'Password', controller: _password),
          AccessPassword(label: 'Confirm password', controller: _confirm),
          _Rule(ok: _longEnough, text: 'At least 6 characters'),
          _Rule(ok: _matches, text: 'Both passwords match'),
          const SizedBox(height: 16),
          AccessPick(label: 'Role (reports & tabs)', options: o.roles, value: _role, none: 'No role', onPick: (v) => setState(() => _role = v)),
          if (!_master)
            AccessPick(key: const Key('new-group'), label: 'Permission group', hint: 'Choose, or give pages after saving', options: [for (final g in o.groups) (id: g.id, name: g.name)], value: _group, none: 'No group', onPick: (v) => setState(() => _group = v)),
          _Card(children: [
            SettingsSwitch(icon: Icons.login_rounded, color: AppColors.success, text: 'Can sign in', caption: 'On this app and the ERP website. Without this, both refuse to log in.', value: _signsIn, onChanged: (v) => setState(() => _signsIn = v)),
            SettingsSwitch(icon: Icons.inventory_2_rounded, color: AppColors.warning, text: 'Hide stock in sales', caption: 'Stock quantities are not shown to them on sales pages.', value: _hideStock, onChanged: (v) => setState(() => _hideStock = v)),
            if (o.actor.master) SettingsSwitch(icon: Icons.shield_rounded, color: AppColors.danger, text: 'Master User', caption: 'Full access to everything. Give it only to owners.', value: _master, onChanged: (v) => setState(() => _master = v)),
          ]),
        ],
      ),
      _Section(
        step: step(),
        icon: Icons.account_tree_rounded,
        color: AppColors.success,
        title: 'Branches & offices',
        caption: _org.isEmpty ? 'Which branches, offices and stores they work in' : 'Chosen',
        done: !_org.isEmpty,
        optional: true,
        children: [OrgEditor(options: o.options, value: _org, onChanged: (v) => setState(() => _org = v))],
      ),
      if (_isNew) const SettingsNote('The Employee ID and Attendance ID are the next free ones, and the person is added to the attendance machine.'),
    ];
  }
}

/// The person being made: initials, name, what they will be and how far the form is.
class _Hero extends StatelessWidget {
  const _Hero({required this.name, required this.line, required this.badge, required this.done, required this.of});
  final String name, line;
  final String? badge;
  final int done, of;

  @override
  Widget build(BuildContext context) {
    final words = name.split(RegExp(r'[\s\-]+')).where((w) => w.isNotEmpty && RegExp(r'[A-Za-z0-9]').hasMatch(w[0])).toList();
    final initials = words.take(2).map((w) => w[0]).join().toUpperCase();
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [AppColors.accent, AppColors.accentStrong]),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [BoxShadow(color: AppColors.accent.withValues(alpha: 0.28), blurRadius: 18, offset: const Offset(0, 8))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 56,
            height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.18), shape: BoxShape.circle, border: Border.all(color: Colors.white.withValues(alpha: 0.5), width: 1.5)),
            child: initials.isEmpty ? const Icon(Icons.person_add_alt_1_rounded, color: Colors.white, size: 26) : Text(initials, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: Colors.white)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name.isEmpty ? 'New user' : name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: Colors.white)),
              if (line.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(line, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: Colors.white.withValues(alpha: 0.85))),
              ],
            ]),
          ),
          if (badge != null) ...[
            const SizedBox(width: 8),
            Container(
              key: const Key('new-badge'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(20)),
              child: Text(badge!, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Colors.white)),
            ),
          ],
        ]),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(value: of == 0 ? 0 : done / of, minHeight: 6, backgroundColor: Colors.white.withValues(alpha: 0.22), valueColor: const AlwaysStoppedAnimation(Colors.white)),
            ),
          ),
          const SizedBox(width: 12),
          Text(done == of ? 'Ready' : '$done of $of steps', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Colors.white)),
        ]),
      ]),
    );
  }
}

/// A numbered card: a tick in the circle once its part is filled.
class _Section extends StatelessWidget {
  const _Section({super.key, required this.step, required this.icon, required this.color, required this.title, required this.caption, required this.done, required this.children, this.optional = false, this.open = true, this.onToggle});
  final String step, title, caption;
  final IconData icon;
  final Color color;
  final bool done, optional, open;
  final VoidCallback? onToggle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final head = Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
      child: Row(children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: done ? AppColors.success : color.withValues(alpha: 0.12), shape: BoxShape.circle),
          child: done ? const Icon(Icons.check_rounded, color: Colors.white, size: 22) : Icon(icon, color: color, size: 21),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text('$step · ', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color)),
              Flexible(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink))),
              if (optional) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: AppColors.control, borderRadius: BorderRadius.circular(10)),
                  child: const Text('Optional', style: TextStyle(fontSize: 11.5, color: AppColors.inkMuted)),
                ),
              ],
            ]),
            const SizedBox(height: 2),
            Text(caption, style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted)),
          ]),
        ),
        if (onToggle != null) AnimatedRotation(turns: open ? 0.5 : 0, duration: const Duration(milliseconds: 200), child: const Icon(Icons.expand_more_rounded, color: AppColors.inkSoft)),
      ]),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: DecoratedBox(
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(22), boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 5))]),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: Material(
            color: Colors.transparent,
            child: Ink(
              decoration: BoxDecoration(
                gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFFF8F9FE), Color(0xFFEDF1FB)]),
                border: Border.all(color: Colors.white.withValues(alpha: 0.9)),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (onToggle != null) InkWell(onTap: onToggle, child: head) else head,
                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  alignment: Alignment.topCenter,
                  child: open
                      ? Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 4), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children))
                      : const SizedBox(width: double.infinity),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Two fields side by side when there is room, one under the other when not.
class _Pair extends StatelessWidget {
  const _Pair(this.a, this.b);
  final Widget a, b;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => box.maxWidth < 520 || MediaQuery.textScalerOf(context).scale(1) > 1.15
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [a, b])
            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: a), const SizedBox(width: 12), Expanded(child: b)]),
      );
}

/// A small green or red line under a field.
class _Hint extends StatelessWidget {
  const _Hint({required this.ok, required this.text});
  final bool ok;
  final String text;

  @override
  Widget build(BuildContext context) => Transform.translate(
        offset: const Offset(0, -6),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 0, 6, 10),
          child: Row(children: [
            Icon(ok ? Icons.check_circle_rounded : Icons.error_rounded, size: 16, color: ok ? AppColors.success : AppColors.danger),
            const SizedBox(width: 6),
            Expanded(child: Text(text, style: TextStyle(fontSize: 13, color: ok ? AppColors.success : AppColors.danger))),
          ]),
        ),
      );
}

/// One rule of the password, ticked once it holds.
class _Rule extends StatelessWidget {
  const _Rule({required this.ok, required this.text});
  final bool ok;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
        child: Row(children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: Icon(ok ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, key: ValueKey(ok), size: 18, color: ok ? AppColors.success : AppColors.inkMuted),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: TextStyle(fontSize: 14, color: ok ? AppColors.success : AppColors.inkSoft))),
        ]),
      );
}

/// How the gross is split, as the ERP splits it.
class _Split extends StatelessWidget {
  const _Split(this.s);
  final ({double gross, double basic, double rent, double medical, double conveyance}) s;

  static String _money(double v) {
    final whole = v.truncate().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
    final cents = ((v - v.truncate()) * 100).round();
    return cents == 0 ? whole : '$whole.${cents.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) => Container(
        key: const Key('gross-split'),
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(16)),
        child: Wrap(spacing: 10, runSpacing: 10, children: [
          for (final (label, v) in [('Basic 50%', s.basic), ('House rent 30%', s.rent), ('Medical 10%', s.medical), ('Conveyance', s.conveyance)])
            SizedBox(
              width: 130,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                const SizedBox(height: 2),
                Text('৳ ${_money(v)}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink)),
              ]),
            ),
        ]),
      );
}

/// A label over chips: one may be chosen, and tapping it again clears it.
class _Chips extends StatelessWidget {
  const _Chips({required this.label, required this.keyName, required this.options, required this.value, required this.onPick});
  final String label, keyName;
  final List<String> options;
  final String? value;
  final ValueChanged<String?> onPick;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(left: 2, bottom: 8), child: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.inkSoft))),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final o in options)
              ChoiceChip(
                key: Key('$keyName-$o'),
                label: Text(o),
                selected: value == o,
                showCheckmark: false,
                labelStyle: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500, color: value == o ? Colors.white : AppColors.inkSoft),
                selectedColor: AppColors.accent,
                backgroundColor: Colors.white.withValues(alpha: 0.85),
                side: BorderSide(color: value == o ? AppColors.accent : Colors.white),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                onSelected: (on) => onPick(on ? o : null),
              ),
          ]),
        ]),
      );
}

/// Switches on one white card.
class _Card extends StatelessWidget {
  const _Card({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(18)),
        child: Material(
          color: Colors.transparent,
          child: Column(children: [
            for (final (i, c) in children.indexed) ...[
              if (i > 0) Divider(height: 1, color: AppColors.ink.withValues(alpha: 0.06)),
              c,
            ],
          ]),
        ),
      );
}

/// A field for a word the ERP keeps as text (designation, department): pick one in use, or add a new one.
class _TextPick extends StatelessWidget {
  const _TextPick({super.key, required this.label, required this.options, required this.value, required this.onPick});
  final String label;
  final List<String> options;
  final String? value;
  final ValueChanged<String?> onPick;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: SalesTapField(
          label: label,
          value: value,
          placeholder: 'Choose or add',
          showPlaceholder: true,
          icon: Icons.expand_more_rounded,
          onTap: () async {
            FocusScope.of(context).unfocus();
            final v = await showModalBottomSheet<String>(context: context, isScrollControlled: true, builder: (_) => _AddSheet(title: label, options: options, value: value));
            if (v != null) onPick(v.isEmpty ? null : v);
          },
        ),
      );
}

class _AddSheet extends StatefulWidget {
  const _AddSheet({required this.title, required this.options, required this.value});
  final String title;
  final List<String> options;
  final String? value;

  @override
  State<_AddSheet> createState() => _AddSheetState();
}

class _AddSheetState extends State<_AddSheet> {
  var _term = '';

  @override
  Widget build(BuildContext context) {
    final t = _term.toLowerCase();
    final found = [for (final o in widget.options) if (t.isEmpty || o.toLowerCase().contains(t)) o];
    final isNew = _term.isNotEmpty && !widget.options.any((o) => o.toLowerCase() == t);
    Widget tile(String text, String result, {IconData? icon, Key? key, bool chosen = false}) => ListTile(
          key: key,
          leading: icon == null ? null : Icon(icon, color: AppColors.accent),
          title: Text(text, style: TextStyle(fontSize: 16, color: AppColors.ink, fontWeight: chosen ? FontWeight.w600 : FontWeight.w400)),
          trailing: chosen ? const Icon(Icons.check_rounded, color: AppColors.accent) : null,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          onTap: () => Navigator.pop(context, result),
        );
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + MediaQuery.viewInsetsOf(context).bottom),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.6,
          child: Column(children: [
            Text(widget.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(height: 8),
            TextField(
              key: const Key('pick-search'),
              maxLength: 100,
              onChanged: (v) => setState(() => _term = v.trim().replaceAll(RegExp(r'\s+'), ' ')),
              decoration: InputDecoration(counterText: '', hintText: 'Search or type a new one', prefixIcon: const Icon(Icons.search_rounded), border: OutlineInputBorder(borderRadius: BorderRadius.circular(16))),
            ),
            const SizedBox(height: 6),
            Expanded(
              child: ListView(children: [
                if (isNew) tile('Add “$_term”', _term, icon: Icons.add_circle_rounded, key: const Key('pick-add')),
                if (widget.value != null && _term.isEmpty) tile('None', '', icon: Icons.block_rounded),
                for (final o in found) tile(o, o, chosen: o == widget.value),
                if (found.isEmpty && !isNew) const Padding(padding: EdgeInsets.all(24), child: Text('None in use yet. Type one to add it.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.inkMuted))),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// The foot of the page: what is still missing, and the button.
class _Foot extends StatelessWidget {
  const _Foot({required this.missing, required this.button});
  final List<String> missing;
  final Widget button;

  @override
  Widget build(BuildContext context) {
    final ready = missing.isEmpty;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.only(bottom: 10, left: 4, right: 4),
        child: Row(children: [
          Icon(ready ? Icons.check_circle_rounded : Icons.pending_rounded, size: 18, color: ready ? AppColors.success : AppColors.warning),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              ready ? 'Everything needed is filled' : 'Still needed: ${missing.join(', ')}',
              key: const Key('new-missing'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13.5, color: ready ? AppColors.success : AppColors.inkSoft),
            ),
          ),
        ]),
      ),
      button,
    ]);
  }
}
