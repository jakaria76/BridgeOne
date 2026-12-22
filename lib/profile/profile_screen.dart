import 'dart:async';

import 'package:flutter/material.dart';

import '../auth/auth_service.dart';
import '../hr/workspace_access.dart';
import '../screens/erp_menu.dart' show seesAny;
import '../core/config.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../hr/leave_screen.dart' show HrProblem, leaveDate;
import '../hr/registration_screen.dart';
import 'profile_api.dart';
import 'profile_forms.dart';
import 'profile_photo.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';

export 'profile_forms.dart' show ChangePasswordScreen, EditProfileScreen;

void _toast(BuildContext context, String text, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), backgroundColor: error ? AppColors.danger : null));
}

/// A time in Dhaka (UTC+6), e.g. "13 Dec 2026, 9:05 AM".
String _dhaka(DateTime t) {
  final d = t.toUtc().add(const Duration(hours: 6));
  final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '${leaveDate(d)}, $hour:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
}

/// My profile as its own page (from the sidebar), with a back button.
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key, required this.auth, required this.onSignOut});
  final AuthService auth;
  final VoidCallback onSignOut;

  static Future<void> open(BuildContext context, AuthService auth, {required VoidCallback onSignOut}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfileScreen(auth: auth, onSignOut: onSignOut)));

  @override
  Widget build(BuildContext context) => Scaffold(
        body: ProfileView(
          auth: auth,
          onSignOut: () {
            Navigator.of(context).pop();
            onSignOut();
          },
          leading: IconButton(tooltip: 'Back', onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink)),
        ),
      );
}

/// My profile: who I am in the ERP, my details, and my password and sign-ins.
class ProfileView extends StatefulWidget {
  const ProfileView({super.key, required this.auth, required this.leading, required this.onSignOut, this.api});
  final AuthService auth;

  /// The back button on its own page, the sidebar button in the Profile tab.
  final Widget leading;
  final VoidCallback onSignOut;
  final ProfileApi? api;

  @override
  State<ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends State<ProfileView> {
  late final ProfileApi _api = widget.api ?? ProfileApi(widget.auth.db, userId: widget.auth.user!.id);
  Profile? _profile;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final p = await _api.load();
      unawaited(ProfilePhotos.sync(widget.auth.db, widget.auth.user!.id));
      if (mounted) setState(() => _profile = p);
    } on ProfileException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _edit() async {
    final p = _profile;
    if (p == null) return;
    final message = await Navigator.of(context).push<String>(
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => EditProfileScreen(auth: widget.auth, api: _api, profile: p)),
    );
    if (message == null || !mounted) return;
    _toast(context, message);
    await _load();
  }

  Future<void> _changePassword() async {
    final done = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ChangePasswordScreen(auth: widget.auth, api: _api)));
    if (done == true && mounted) {
      _toast(context, 'Password changed. You stay signed in here; other devices are signed out.');
      _load();
    }
  }

  Future<void> _sessions() async {
    final p = _profile;
    if (p == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _SessionsSheet(auth: widget.auth, api: _api, sessions: p.webSessions),
    );
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = _profile;
    final user = widget.auth.user;
    return SoftBackground(
      child: SafeArea(
        bottom: false,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 16, 4),
            child: Row(children: [
              widget.leading,
              const SizedBox(width: 12),
              const Expanded(child: Text('My profile', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w500, color: AppColors.ink))),
              TextButton(
                onPressed: p == null ? null : _edit,
                style: TextButton.styleFrom(
                  backgroundColor: AppColors.accent.withValues(alpha: 0.1),
                  foregroundColor: AppColors.accentStrong,
                  side: BorderSide(color: AppColors.accent.withValues(alpha: 0.18)),
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  minimumSize: const Size(0, 40),
                  textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
                ),
                child: const Text('Edit'),
              ),
            ]),
          ),
          Expanded(
            child: LogoRefresh(
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                children: [
                  if (_error != null) ...[HrProblem(text: _error!, onRetry: _load), const SizedBox(height: 12)],
                  _Hero(
                    userId: user?.id ?? '',
                    initials: user?.initials ?? '',
                    name: p?.name ?? user?.name ?? '',
                    line: [p?.title ?? (user?.designation ?? ''), if ((p?.employeeCode ?? user?.employeeCode) != null) 'ID ${p?.employeeCode ?? user?.employeeCode}'].where((s) => s.isNotEmpty).join(' · '),
                    chip: p == null ? null : (p.branches == null ? 'ALL BRANCHES' : '${p.branches} ${p.branches == 1 ? 'BRANCH' : 'BRANCHES'}'),
                  ),
                  if (p == null && _error == null) const Padding(padding: EdgeInsets.all(32), child: Center(child: LogoLoader())),
                  if (p != null) ...[
                    const _Label('DETAILS'),
                    _Group(children: [
                      _Row(icon: Icons.mail_rounded, color: const Color(0xFF3B82F6), text: p.email ?? '—', caption: 'Email'),
                      _Row(icon: Icons.phone_rounded, color: const Color(0xFF22A06B), text: p.phone, caption: p.officialContact == null ? 'Phone · used to sign in' : 'Phone · official ${p.officialContact}'),
                      if (p.designation != null || p.department != null)
                        _Row(icon: Icons.work_rounded, color: const Color(0xFF6366F1), text: p.designation ?? p.department!, caption: p.designation != null && p.department != null ? p.department : 'Designation'),
                      if (p.company != null || p.businessUnit != null)
                        _Row(icon: Icons.apartment_rounded, color: const Color(0xFF8B5CF6), text: p.company ?? p.businessUnit!, caption: p.company != null && p.businessUnit != null && p.businessUnit != p.company ? p.businessUnit : 'Company'),
                      if (p.office != null) _Row(icon: Icons.location_on_rounded, color: const Color(0xFF0D9488), text: p.office!, caption: p.officeAddress ?? 'Office'),
                      if (p.lineManager != null || p.supervisor != null)
                        _Row(icon: Icons.supervisor_account_rounded, color: const Color(0xFFDB2777), text: p.lineManager ?? p.supervisor!, caption: p.lineManager != null ? 'Line manager' : 'Supervisor'),
                      _Row(icon: Icons.calendar_month_rounded, color: const Color(0xFFEA580C), text: p.joiningDate == null ? 'Member since ${leaveDate(p.memberSince.toUtc().add(const Duration(hours: 6)))}' : 'Joined ${leaveDate(p.joiningDate!)}'),
                      if (p.dateOfBirth != null || p.bloodGroup != null)
                        _Row(
                          icon: Icons.favorite_rounded,
                          color: const Color(0xFFE11D48),
                          text: [if (p.dateOfBirth != null) 'Born ${leaveDate(p.dateOfBirth!)}', if (p.bloodGroup != null) 'Blood ${p.bloodGroup}'].join(' · '),
                        ),
                    ]),
                    const _Label('SECURITY'),
                    _Group(children: [
                      _Row(icon: Icons.lock_rounded, color: const Color(0xFF6366F1), text: 'Change password', onTap: _changePassword),
                      _Row(
                        icon: Icons.devices_rounded,
                        color: const Color(0xFF0EA5E9),
                        text: 'Active sessions',
                        caption: 'This phone${p.webSessions.isEmpty ? '' : ' and ${p.webSessions.length} on the ERP website'}',
                        onTap: _sessions,
                      ),
                      if (seesAny(widget.auth.user?.opens, attendancePages)) _Row(
                        icon: Icons.phone_android_rounded,
                        color: const Color(0xFF22A06B),
                        text: 'Attendance phone',
                        caption: p.phoneName == null ? 'Not registered yet' : '${p.phoneName} · ${p.phoneStatus}',
                        onTap: () => RegistrationScreen.open(context, widget.auth).then((_) => _load()),
                      ),
                    ]),
                    const _Label('APP'),
                    _Group(children: [
                      if (p.lastLoginAt != null) _Row(icon: Icons.history_rounded, color: const Color(0xFF64748B), text: _dhaka(p.lastLoginAt!), caption: 'Last sign-in on the ERP website'),
                      _Row(icon: Icons.info_rounded, color: const Color(0xFF64748B), text: 'Bridge One Mobile ${AppConfig.version}', caption: 'Version'),
                      _Row(icon: Icons.logout_rounded, color: AppColors.danger, text: 'Sign out', danger: true, onTap: widget.onSignOut),
                    ]),
                  ],
                ],
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.userId, required this.initials, required this.name, required this.line, this.chip});
  final String userId;
  final String initials;
  final String name;
  final String line;
  final String? chip;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
        decoration: BoxDecoration(
          gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF3346DB), Color(0xFF5B3BE0)]),
          borderRadius: BorderRadius.circular(24),
          boxShadow: const [BoxShadow(color: Color(0x404338CA), blurRadius: 18, offset: Offset(0, 8))],
        ),
        child: Column(children: [
          ProfileAvatar(
            userId: userId,
            initials: initials,
            background: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Colors.white.withValues(alpha: 0.85), Colors.white.withValues(alpha: 0.45)]),
            border: Border.all(color: Colors.white.withValues(alpha: 0.35), width: 4),
          ),
          const SizedBox(height: 14),
          Text(name, textAlign: TextAlign.center, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: Colors.white)),
          if (line.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(line, textAlign: TextAlign.center, style: TextStyle(fontSize: 15, color: Colors.white.withValues(alpha: 0.85))),
          ],
          if (chip != null) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white.withValues(alpha: 0.4)),
              ),
              child: Text(chip!, style: const TextStyle(fontSize: 13, letterSpacing: 0.8, fontWeight: FontWeight.w600, color: Colors.white)),
            ),
          ],
        ]),
      );
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 22, 4, 8),
        child: Text(text, style: const TextStyle(fontSize: 14, letterSpacing: 1, fontWeight: FontWeight.w500, color: AppColors.inkSoft)),
      );
}

class _Group extends StatelessWidget {
  const _Group({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          boxShadow: const [BoxShadow(color: Color(0x1A1E1B4B), blurRadius: 10, offset: Offset(0, 4))],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Material(
            color: Colors.transparent,
            child: Ink(
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: [Color(0xFFF8F9FE), Color(0xFFE6EBFA)]),
                border: Border.all(color: Colors.white.withValues(alpha: 0.9)),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(children: [
                for (final (i, c) in children.indexed) ...[
                  if (i > 0) Divider(height: 1, color: AppColors.ink.withValues(alpha: 0.06)),
                  c,
                ],
              ]),
            ),
          ),
        ),
      );
}

class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.color, required this.text, this.caption, this.onTap, this.danger = false});
  final IconData icon;
  final Color color;
  final String text;
  final String? caption;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Row(children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color.lerp(color, Colors.white, 0.18)!, color]),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, color: Colors.white, size: 22),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(text, style: TextStyle(fontSize: 16, color: danger ? AppColors.danger : AppColors.ink, fontWeight: danger ? FontWeight.w600 : FontWeight.w400)),
                if (caption != null) ...[
                  const SizedBox(height: 2),
                  Text(caption!, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                ],
              ]),
            ),
            if (onTap != null && !danger) const Icon(Icons.chevron_right_rounded, color: AppColors.inkSoft, size: 22),
          ]),
        ),
      );
}

/// Opens Active sessions from outside My profile (Settings).
Future<void> showActiveSessions(BuildContext context, AuthService auth) async {
  final api = ProfileApi(auth.db, userId: auth.user!.id);
  try {
    final p = await api.load();
    if (!context.mounted) return;
    await showModalBottomSheet<void>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => _SessionsSheet(auth: auth, api: api, sessions: p.webSessions));
  } on ProfileException catch (e) {
    if (context.mounted) _toast(context, e.message, error: true);
  }
}

/// Active sessions: this phone, and the ERP website's sign-ins, which can be ended.
class _SessionsSheet extends StatefulWidget {
  const _SessionsSheet({required this.auth, required this.api, required this.sessions});
  final AuthService auth;
  final ProfileApi api;
  final List<WebSession> sessions;

  @override
  State<_SessionsSheet> createState() => _SessionsSheetState();
}

class _SessionsSheetState extends State<_SessionsSheet> {
  late var _sessions = widget.sessions;
  bool _busy = false;

  Future<void> _signOutWeb() async {
    setState(() => _busy = true);
    try {
      final n = await widget.api.signOutWeb();
      if (!mounted) return;
      setState(() => _sessions = const []);
      _toast(context, n == 0 ? 'No ERP website sign-ins to end.' : 'Signed out of the ERP website on $n ${n == 1 ? 'browser' : 'browsers'}.');
    } on ProfileException catch (e) {
      if (mounted) _toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ends = widget.auth.expiresAt;
    Widget tile(IconData icon, String title, String subtitle, {bool current = false}) => ListTile(
          contentPadding: EdgeInsets.zero,
          leading: CircleAvatar(backgroundColor: AppColors.accentSoft, child: Icon(icon, color: AppColors.accentStrong)),
          title: Row(children: [
            Flexible(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w600))),
            if (current) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: AppColors.success.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                child: const Text('This phone', style: TextStyle(fontSize: 11.5, color: AppColors.success, fontWeight: FontWeight.w700)),
              ),
            ],
          ]),
          subtitle: Text(subtitle),
        );
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            const Text('Active sessions', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(height: 8),
            tile(Icons.phone_android_rounded, widget.auth.device?.name ?? 'Bridge One app', ends == null ? 'Signed in' : 'Signed in until ${_dhaka(ends)}', current: true),
            const Divider(),
            Text('ERP WEBSITE (${_sessions.length})', style: const TextStyle(fontSize: 13, letterSpacing: 0.8, fontWeight: FontWeight.w600, color: AppColors.inkMuted)),
            if (_sessions.isEmpty)
              const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('Not signed in on the ERP website.', style: TextStyle(color: AppColors.inkMuted))),
            for (final s in _sessions) tile(Icons.language_rounded, 'Signed in ${_dhaka(s.startedAt)}', 'Until ${_dhaka(s.endsAt)}'),
            if (_sessions.isNotEmpty) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _busy ? null : _signOutWeb,
                icon: _busy ? const SizedBox(width: 18, height: 18, child: LogoLoader()) : const Icon(Icons.logout_rounded),
                label: const Text('Sign out of the ERP website'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  foregroundColor: AppColors.danger,
                  side: BorderSide(color: AppColors.danger.withValues(alpha: 0.35)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
