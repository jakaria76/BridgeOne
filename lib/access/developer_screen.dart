import 'dart:async';

import 'package:flutter/material.dart';

import '../auth/auth_service.dart';
import '../core/theme.dart';
import '../hr/leave_screen.dart' show HrProblem;
import '../screens/erp_menu.dart';
import '../screens/home_screen.dart' show HomeScreen;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton;
import '../settings/settings_widgets.dart';
import '../widgets/animated_logo.dart';
import 'access_screen.dart';
import 'data_screen.dart';
import 'developer_api.dart';
import 'person_screen.dart' show AccessPassword;

/// Opens the CPanel when a developer is signed in, else its sign-in; only for a master login.
Future<void> openCpanel(BuildContext context, AuthService auth, {DeveloperApi? api}) async {
  if (!auth.developer && auth.user?.master != true) return settingsToast(context, 'The CPanel is only for master users.', error: true);
  await Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => auth.developer ? DeveloperPanelScreen(auth: auth, api: api) : DeveloperSignInScreen(auth: auth, api: api)),
  );
}

/// Bridge One developers sign in with their master login, its password and a code sent to its
/// email; the app then runs as that master login until it is closed.
class DeveloperSignInScreen extends StatefulWidget {
  const DeveloperSignInScreen({super.key, required this.auth, this.api});
  final AuthService auth;
  final DeveloperApi? api;

  @override
  State<DeveloperSignInScreen> createState() => _DeveloperSignInScreenState();
}

class _DeveloperSignInScreenState extends State<DeveloperSignInScreen> {
  late final _api = widget.api ?? DeveloperApi(widget.auth.db);
  final _id = TextEditingController(), _password = TextEditingController(), _email = TextEditingController(), _code = TextEditingController();
  late final _all = [_id, _password, _email, _code];
  var _busy = false;
  String? _sentTo, _error;
  var _wait = 0;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    for (final c in _all) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    for (final c in _all) {
      c.dispose();
    }
    super.dispose();
  }

  void _countDown() {
    _tick?.cancel();
    setState(() => _wait = DeveloperApi.resendSeconds);
    _tick = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _wait--);
      if (_wait <= 0) t.cancel();
    });
  }

  Future<void> _run(Future<void> Function() fn) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await fn();
    } on DeveloperException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on AuthException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() => _run(() async {
    final to = await _api.sendCode(id: _id.text, password: _password.text, email: _email.text);
    if (!mounted) return;
    setState(() => _sentTo = to);
    _code.clear();
    _countDown();
  });

  Future<void> _signIn() => _run(() async {
    final nav = Navigator.of(context);
    final id = await _api.verify(_code.text);
    await widget.auth.startDeveloper(id);
    nav.popUntil((r) => r.isFirst);
    unawaited(
      nav.push(
        MaterialPageRoute(
          builder: (_) => DeveloperPanelScreen(auth: widget.auth, api: _api),
        ),
      ),
    );
  });

  @override
  Widget build(BuildContext context) {
    final sent = _sentTo != null;
    return SettingsPage(
      title: 'Developer sign-in',
      subtitle: 'CPanel · Bridge One developers',
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppColors.accentSoft,
            border: Border.all(color: AppColors.accent.withValues(alpha: 0.35)),
            borderRadius: BorderRadius.circular(18),
          ),
          child: const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.verified_user_rounded, color: AppColors.accent),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'For Bridge One developers only',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.accentStrong),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Sign in with your master login. The app then opens everything as a master user: every module, page and setting. It lasts until you close the app, at most 4 hours. The login on this phone comes back after.',
                      style: TextStyle(fontSize: 14.5, height: 1.4, color: AppColors.inkSoft),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _Steps(step: sent ? 2 : 1),
        const SizedBox(height: 16),
        _Panel(
          children: [
            if (!sent) ...[
              SettingsField(label: 'CPanel ID', controller: _id, max: 30, keyboard: TextInputType.phone, hint: 'Your master login (phone)'),
              AccessPassword(label: 'Password', controller: _password),
              SettingsField(label: 'Email for the code', controller: _email, max: 254, keyboard: TextInputType.emailAddress, hint: 'The email of your employee profile'),
            ] else ...[
              Row(
                children: [
                  const Icon(Icons.mark_email_read_rounded, color: AppColors.success),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text('A 6-digit code was sent to $_sentTo. It works for ${DeveloperApi.codeMinutes} minutes.', style: const TextStyle(fontSize: 14.5, height: 1.4, color: AppColors.inkSoft)),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              SettingsField(label: 'Code', controller: _code, max: 6, keyboard: TextInputType.number, hint: '6 digits'),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.error_rounded, size: 18, color: AppColors.danger),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _error!,
                        key: const Key('cpanel-error'),
                        style: const TextStyle(fontSize: 14, color: AppColors.danger),
                      ),
                    ),
                  ],
                ),
              ),
            if (!sent)
              SalesPrimaryButton(key: const Key('cpanel-send'), label: 'Send code', icon: Icons.send_rounded, busy: _busy, onPressed: _id.text.trim().isEmpty || _password.text.isEmpty || _email.text.trim().isEmpty ? null : _send)
            else ...[
              SalesPrimaryButton(key: const Key('cpanel-sign-in'), label: 'Sign in', icon: Icons.login_rounded, busy: _busy, onPressed: _code.text.trim().length == 6 ? _signIn : null),
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _sentTo = null;
                            _error = null;
                          }),
                    child: const Text('Change details'),
                  ),
                  TextButton(key: const Key('cpanel-resend'), onPressed: _busy || _wait > 0 ? null : _send, child: Text(_wait > 0 ? 'Send again in ${_wait}s' : 'Send again')),
                ],
              ),
            ],
          ],
        ),
        const SizedBox(height: 18),
        Text(
          _api.mailReady ? 'Checked against the Bridge One ERP database. Every try is written to System Logs.' : 'The email server is not set up in env/db.env.json, so no code can be sent yet.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: _api.mailReady ? AppColors.inkMuted : AppColors.danger),
        ),
      ],
    );
  }
}

class _Steps extends StatelessWidget {
  const _Steps({required this.step});
  final int step;

  @override
  Widget build(BuildContext context) {
    Widget dot(int n, String text) {
      final done = step > n, now = step == n;
      return Expanded(
        child: Row(
          children: [
            CircleAvatar(
              radius: 13,
              backgroundColor: done ? AppColors.success : (now ? AppColors.accent : AppColors.line),
              child: done
                  ? const Icon(Icons.check_rounded, size: 16, color: Colors.white)
                  : Text(
                      '$n',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: now ? Colors.white : AppColors.inkMuted),
                    ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                text,
                style: TextStyle(fontSize: 14, fontWeight: now ? FontWeight.w600 : FontWeight.w400, color: now ? AppColors.ink : AppColors.inkMuted),
              ),
            ),
          ],
        ),
      );
    }

    return Row(children: [dot(1, 'ID & password'), dot(2, 'Email code')]);
  }
}

/// A raised card for a form or a list.
class _Panel extends StatelessWidget {
  const _Panel({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFFF8F9FE), Color(0xFFEDF1FB)]),
      border: Border.all(color: Colors.white.withValues(alpha: 0.9)),
      borderRadius: BorderRadius.circular(22),
      boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 5))],
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
  );
}

/// The CPanel: who is in, the places to change the business, and how the system is doing.
class DeveloperPanelScreen extends StatefulWidget {
  const DeveloperPanelScreen({super.key, required this.auth, this.api});
  final AuthService auth;
  final DeveloperApi? api;

  @override
  State<DeveloperPanelScreen> createState() => _DeveloperPanelScreenState();
}

class _DeveloperPanelScreenState extends State<DeveloperPanelScreen> {
  late final _api = widget.api ?? DeveloperApi(widget.auth.db);
  SystemHealth? _health;
  String? _problem;
  var _loading = false;

  @override
  void initState() {
    super.initState();
    widget.auth.addListener(_authChanged);
    _load();
  }

  @override
  void dispose() {
    widget.auth.removeListener(_authChanged);
    super.dispose();
  }

  void _authChanged() {
    if (!widget.auth.developer && mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _problem = null;
    });
    try {
      final h = await _api.health();
      if (mounted) setState(() => _health = h);
    } on DeveloperException catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _end() async {
    if (!await settingsConfirm(context, title: 'End the developer session?', text: 'The app goes back to the login this phone had before.', action: 'End session')) return;
    await widget.auth.endDeveloper();
  }

  void _go(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  String _when(DateTime d) {
    final l = MaterialLocalizations.of(context);
    return '${l.formatShortDate(d)} ${l.formatTimeOfDay(TimeOfDay.fromDateTime(d))}';
  }

  @override
  Widget build(BuildContext context) {
    final auth = widget.auth;
    final user = auth.user;
    final h = _health;
    return SettingsPage(
      title: 'CPanel',
      subtitle: 'Bridge One developers',
      action: IconButton(
        tooltip: 'Refresh',
        onPressed: _loading ? null : _load,
        icon: const Icon(Icons.refresh_rounded, color: AppColors.ink),
      ),
      children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF0F172A), Color(0xFF312E81)]),
            borderRadius: BorderRadius.circular(22),
            boxShadow: const [BoxShadow(color: Color(0x331E1B4B), blurRadius: 18, offset: Offset(0, 8))],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 50,
                    height: 50,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), shape: BoxShape.circle),
                    child: const Icon(Icons.developer_mode_rounded, color: Colors.white),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          user?.name ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: Colors.white),
                        ),
                        const SizedBox(height: 2),
                        Text(auth.developer ? 'Developer mode · Master access' : 'Not signed in', style: TextStyle(fontSize: 13.5, color: Colors.white.withValues(alpha: 0.8))),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                [if (auth.developerSince != null) 'Since ${_when(auth.developerSince!)}', if (auth.expiresAt != null) 'ends by ${_when(auth.expiresAt!)} or when the app closes'].join(', '),
                style: TextStyle(fontSize: 13.5, height: 1.4, color: Colors.white.withValues(alpha: 0.85)),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      key: const Key('cpanel-open-app'),
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: AppColors.ink,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst),
                      icon: const Icon(Icons.apps_rounded),
                      label: const Text('Open the app'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    key: const Key('cpanel-end'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(color: Colors.white.withValues(alpha: 0.5)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: auth.developer ? _end : null,
                    icon: const Icon(Icons.logout_rounded),
                    label: const Text('End'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        const SettingsNote('Everything in the app is open to you now: every module on the home screen and the menu, every report, approval and setting. What you change is saved in the ERP as this master login.'),
        const SettingsLabel('THE WHOLE APP'),
        SettingsGroup(children: [
          for (final m in erpModules)
            SettingsRow(
              key: Key('cpanel-module-${m.title}'),
              icon: m.icon,
              color: m.color,
              text: m.title,
              caption: '${m.pages.length} ${m.pages.length == 1 ? 'page' : 'pages'}: ${m.pages.take(3).map((p) => p.title).join(', ')}${m.pages.length > 3 ? '…' : ''}',
              onTap: () => _go(_ModuleScreen(module: m)),
            ),
        ]),
        const SettingsLabel('DATA'),
        SettingsGroup(children: [
          SettingsRow(key: const Key('cpanel-data'), icon: Icons.table_chart_rounded, color: AppColors.orange, text: 'Data editor', caption: 'Any table of the ERP: add, change and delete rows', onTap: () => _go(DataTablesScreen(api: dataApi(auth)))),
        ]),
        const SettingsLabel('BUSINESS'),
        SettingsGroup(
          children: [
            SettingsRow(
              icon: Icons.domain_verification_rounded,
              color: AppColors.teal,
              text: 'Business setup',
              caption: 'Turn modules on or off for each branch',
              onTap: () => _go(BranchModulesScreen(api: accessApi(auth))),
            ),
            SettingsRow(
              icon: Icons.admin_panel_settings_rounded,
              color: AppColors.accent,
              text: 'Team Access',
              caption: 'People, new users, permission groups, roles',
              onTap: () => _go(TeamAccessScreen(auth: auth)),
            ),
          ],
        ),
        const SettingsLabel('SYSTEM'),
        if (_problem != null) HrProblem(text: _problem!, onRetry: _load),
        if (h == null && _problem == null)
          const Padding(
            padding: EdgeInsets.all(36),
            child: Center(child: LogoLoader()),
          ),
        if (h != null) ...[
          SettingsGroup(
            children: [
              SettingsRow(icon: Icons.storage_rounded, color: AppColors.success, text: 'Database', caption: h.database, value: '${h.pingMs} ms'),
              SettingsRow(icon: Icons.schedule_rounded, color: AppColors.inkSoft, text: 'Server time', value: _when(h.serverTime)),
              SettingsRow(icon: Icons.mail_rounded, color: h.mail ? AppColors.success : AppColors.danger, text: 'Email server', caption: 'Sends the CPanel codes', value: h.mail ? 'Set up' : 'Not set up'),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final (label, value, icon, color) in [
                ('Logins', h.users, Icons.people_alt_rounded, AppColors.accent),
                ('Can sign in', h.canSignIn, Icons.login_rounded, AppColors.success),
                ('Master users', h.masters, Icons.shield_rounded, AppColors.danger),
                ('Employees', h.employees, Icons.badge_rounded, AppColors.violet),
                ('Branches', h.branches, Icons.account_tree_rounded, AppColors.teal),
                ('Offices', h.offices, Icons.business_rounded, AppColors.orange),
              ])
                _Count(label: label, value: value, icon: icon, color: color),
            ],
          ),
          const SettingsLabel('LAST SIGN-INS'),
          if (h.signIns.isEmpty)
            const SettingsNote('No sign-in is logged yet.')
          else
            SettingsGroup(
              children: [
                for (final s in h.signIns)
                  SettingsRow(
                    icon: s.status < 300 ? Icons.check_circle_rounded : Icons.block_rounded,
                    color: s.status < 300 ? AppColors.success : AppColors.danger,
                    text: s.who,
                    caption: '${s.action.replaceAll('_', ' ').toLowerCase()} · ${s.agent.startsWith('Bridge One') ? s.agent : 'website'}',
                    value: _when(s.at),
                  ),
              ],
            ),
        ],
      ],
    );
  }
}

/// A module's pages, each opening as it does from the home's menu.
class _ModuleScreen extends StatelessWidget {
  const _ModuleScreen({required this.module});
  final ErpModule module;

  @override
  Widget build(BuildContext context) => SettingsPage(title: module.title, subtitle: 'Every page, with master access', children: [
        SettingsGroup(children: [
          for (final p in module.pages)
            SettingsRow(
              key: Key('cpanel-page-${p.title}'),
              icon: p.icon,
              color: module.color,
              text: p.title,
              caption: p.about,
              onTap: () {
                final open = HomeScreen.openPage;
                if (open == null) return settingsToast(context, 'Open the app first, then come back here.', error: true);
                open(module, p);
              },
            ),
        ]),
      ]);
}

class _Count extends StatelessWidget {
  const _Count({required this.label, required this.value, required this.icon, required this.color});
  final String label;
  final int value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, _) => SizedBox(
      width: (MediaQuery.sizeOf(context).width - 32 - 20) / 3,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(16)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(height: 6),
            Text(
              '$value',
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink),
            ),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted),
            ),
          ],
        ),
      ),
    ),
  );
}
