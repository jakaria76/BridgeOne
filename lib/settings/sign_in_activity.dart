import 'package:flutter/material.dart';

import '../auth/auth_service.dart';
import '../core/database.dart';
import '../core/theme.dart';
import '../hr/leave_screen.dart' show HrProblem, leaveDate;
import '../profile/profile_screen.dart' show ChangePasswordScreen;
import '../widgets/animated_logo.dart';
import 'settings_widgets.dart';

/// One sign-in, refused sign-in or sign-out of this login.
class SignInEvent {
  const SignInEvent({required this.action, required this.status, required this.agent, required this.ip, required this.at});
  final String action;
  final int status;
  final String? agent, ip;
  final DateTime at;

  bool get failed => action == 'LOGIN_FAILED';

  String get title => switch (action) {
        'LOGIN' => 'Signed in',
        'LOGOUT' => 'Signed out',
        _ => status == 401 ? 'Wrong password' : 'Sign-in refused',
      };

  /// "Chrome on Windows", "Bridge One app".
  String get where {
    final a = agent ?? '';
    final app = RegExp(r'^Bridge One Mobile [\d.]+(?: \((.+)\))?$').firstMatch(a);
    if (app != null) return app.group(1) == null ? 'Bridge One app' : 'Bridge One app on ${app.group(1)}';
    if (a.startsWith('Dart/')) return 'Bridge One app';
    final browser = [('Edg', 'Edge'), ('OPR/', 'Opera'), ('SamsungBrowser', 'Samsung Internet'), ('Firefox', 'Firefox'), ('FxiOS', 'Firefox'), ('CriOS', 'Chrome'), ('Chrome', 'Chrome'), ('Safari', 'Safari')].where((b) => a.contains(b.$1)).firstOrNull?.$2;
    final system = [('Windows', 'Windows'), ('Android', 'Android'), ('iPhone', 'iPhone'), ('iPad', 'iPad'), ('Mac OS X', 'Mac'), ('Linux', 'Linux')].where((s) => a.contains(s.$1)).firstOrNull?.$2;
    if (browser == null && system == null) return 'Unknown device';
    return [?browser, ?system].join(' on ');
  }
}

/// The login's own rows of the ERP's audit log (Configuration › System Logs), newest first.
Future<List<SignInEvent>> signInEvents(Database db, String userId) async => [
      for (final r in await db.query(
        '''
        SELECT "actionType", status, "userAgent", "ipAddress", "createdAt" FROM audit_logs
         WHERE "userId" = @id AND feature = 'Authentication' AND "createdAt" > now() - interval '90 days'
         ORDER BY "createdAt" DESC LIMIT 100''',
        {'id': userId},
      ))
        SignInEvent(action: r['actionType'] as String, status: r['status'] as int, agent: r['userAgent'] as String?, ip: r['ipAddress'] as String?, at: r['createdAt'] as DateTime),
    ];

/// Settings › Sign-in activity: when and from where this login was used, on the app and the website.
class SignInActivityScreen extends StatefulWidget {
  const SignInActivityScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SignInActivityScreen(auth: auth)));

  @override
  State<SignInActivityScreen> createState() => _SignInActivityScreenState();
}

class _SignInActivityScreenState extends State<SignInActivityScreen> {
  List<SignInEvent>? _events;
  String? _error;
  bool _failedOnly = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final e = await signInEvents(widget.auth.db, widget.auth.user!.id);
      if (mounted) setState(() => _events = e);
    } on DbException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  static DateTime _dhaka(DateTime t) => t.toUtc().add(const Duration(hours: 6));

  static String _clock(DateTime d) => '${d.hour % 12 == 0 ? 12 : d.hour % 12}:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';

  @override
  Widget build(BuildContext context) {
    final events = _events;
    final week = DateTime.now().subtract(const Duration(days: 7));
    final recentFails = events?.where((e) => e.failed && e.at.isAfter(week)).length ?? 0;
    final days = <String, List<SignInEvent>>{};
    for (final e in events ?? const <SignInEvent>[]) {
      if (_failedOnly && !e.failed) continue;
      (days[leaveDate(_dhaka(e.at))] ??= []).add(e);
    }
    return SettingsPage(title: 'Sign-in activity', children: [
      if (_error != null) HrProblem(text: _error!, onRetry: _load),
      if (events == null && _error == null) const Padding(padding: EdgeInsets.all(48), child: Center(child: LogoLoader())),
      if (events != null) ...[
        if (recentFails > 0) ...[
          SettingsNote('$recentFails refused ${recentFails == 1 ? 'sign-in' : 'sign-ins'} in the last 7 days. If it was not you, change your password.'),
          const SizedBox(height: 10),
          SettingsGroup(children: [SettingsRow(icon: Icons.lock_rounded, color: const Color(0xFF6366F1), text: 'Change password', onTap: () => ChangePasswordScreen.open(context, widget.auth))]),
          const SizedBox(height: 16),
        ],
        SettingsChoice<bool>(options: const [(false, 'All'), (true, 'Refused only')], value: _failedOnly, onPick: (v) => setState(() => _failedOnly = v)),
        if (days.isEmpty) Padding(padding: const EdgeInsets.all(36), child: Text(_failedOnly ? 'No refused sign-ins.' : 'Nothing in the last 90 days.', textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, color: AppColors.inkMuted))),
        for (final MapEntry(key: day, value: list) in days.entries) ...[
          SettingsLabel(day.toUpperCase()),
          SettingsGroup(children: [
            for (final e in list)
              SettingsRow(
                icon: e.failed ? Icons.gpp_bad_rounded : (e.action == 'LOGOUT' ? Icons.logout_rounded : Icons.verified_user_rounded),
                color: e.failed ? AppColors.danger : (e.action == 'LOGOUT' ? const Color(0xFF64748B) : const Color(0xFF22A06B)),
                text: e.title,
                caption: [e.where, if (e.ip != null && e.ip != '::1') 'IP ${e.ip}'].join('\n'),
                value: _clock(_dhaka(e.at)),
              ),
          ]),
        ],
        const SizedBox(height: 16),
        const Text('The last 90 days, at most 100 entries, Bangladesh time.', textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: AppColors.inkMuted)),
      ],
    ]);
  }
}
