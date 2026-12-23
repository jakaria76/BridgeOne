import 'dart:async';

import 'package:flutter/material.dart';

import '../auth/auth_service.dart';
import '../hr/workspace_access.dart';
import '../screens/erp_menu.dart' show seesAny;
import '../core/app_icons.dart';
import '../core/config.dart';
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
    return ColoredBox(
      color: const Color(0xFFF2F5FA),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The title band, as on the Sales tab.
          Container(
            color: Colors.white,
            padding: EdgeInsets.fromLTRB(8, MediaQuery.paddingOf(context).top + 12, 16, 12),
            child: Row(children: [
              widget.leading,
              const SizedBox(width: 6),
              const Expanded(child: Text('My profile', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: AppColors.ink))),
              TextButton.icon(
                onPressed: p == null ? null : _edit,
                icon: const Icon(Icons.edit_rounded, size: 18),
                label: const Text('Edit'),
                style: TextButton.styleFrom(
                  backgroundColor: AppColors.accent.withValues(alpha: 0.1),
                  foregroundColor: AppColors.accentStrong,
                  side: BorderSide(color: AppColors.accent.withValues(alpha: 0.18)),
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  minimumSize: const Size(0, 40),
                  textStyle: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
                ),
              ),
            ]),
          ),
          Expanded(
            child: LogoRefresh(
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(16, 16, 16, 40 + MediaQuery.paddingOf(context).bottom),
                children: [
                  if (_error != null) ...[HrProblem(text: _error!, onRetry: _load), const SizedBox(height: 12)],
                  _PersonCard(
                    userId: user?.id ?? '',
                    initials: user?.initials ?? '',
                    gender: user?.gender,
                    name: p?.name ?? user?.employeeName ?? user?.name ?? '',
                    title: p?.title ?? user?.designation,
                    code: p?.employeeCode ?? user?.employeeCode,
                    phone: user?.phone ?? '',
                    place: p?.officeAddress ?? p?.office ?? user?.officeAddress ?? user?.office,
                    branches: p == null ? null : (p.branches == null ? 'All branches' : '${p.branches} ${p.branches == 1 ? 'branch' : 'branches'}'),
                  ),
                  if (p == null && _error == null) const Padding(padding: EdgeInsets.all(32), child: Center(child: LogoLoader())),
                  if (p != null) ...[
                    const _Label('Details'),
                    _Group(children: [
                      _Row(icon: 'Email', fallback: Icons.mail_rounded, text: p.email ?? '—', caption: 'Email'),
                      _Row(icon: 'Phone', fallback: Icons.phone_rounded, text: p.phone, caption: p.officialContact == null ? 'Phone · used to sign in' : 'Phone · official ${p.officialContact}'),
                      if (p.designation != null || p.department != null)
                        _Row(icon: 'Designation', fallback: Icons.work_rounded, text: p.designation ?? p.department!, caption: p.designation != null && p.department != null ? p.department : 'Designation'),
                      if (p.company != null || p.businessUnit != null)
                        _Row(icon: 'Company', fallback: Icons.apartment_rounded, text: p.company ?? p.businessUnit!, caption: p.company != null && p.businessUnit != null && p.businessUnit != p.company ? p.businessUnit : 'Company'),
                      if (p.office != null) _Row(icon: 'Office', fallback: Icons.location_on_rounded, text: p.office!, caption: p.officeAddress ?? 'Office'),
                      if (p.lineManager != null || p.supervisor != null)
                        _Row(icon: 'Line manager', fallback: Icons.supervisor_account_rounded, text: p.lineManager ?? p.supervisor!, caption: p.lineManager != null ? 'Line manager' : 'Supervisor'),
                      _Row(
                        icon: 'Joined',
                        fallback: Icons.calendar_month_rounded,
                        text: p.joiningDate == null ? 'Member since ${leaveDate(p.memberSince.toUtc().add(const Duration(hours: 6)))}' : 'Joined ${leaveDate(p.joiningDate!)}',
                      ),
                      if (p.dateOfBirth != null || p.bloodGroup != null)
                        _Row(
                          icon: 'Birthday & Blood',
                          fallback: Icons.favorite_rounded,
                          text: [if (p.dateOfBirth != null) 'Born ${leaveDate(p.dateOfBirth!)}', if (p.bloodGroup != null) 'Blood ${p.bloodGroup}'].join(' · '),
                        ),
                    ]),
                    const _Label('Security'),
                    _Group(children: [
                      _Row(icon: 'Change password', fallback: Icons.lock_rounded, text: 'Change password', onTap: _changePassword),
                      _Row(
                        icon: 'Active sessions',
                        fallback: Icons.devices_rounded,
                        text: 'Active sessions',
                        caption: 'This phone${p.webSessions.isEmpty ? '' : ' and ${p.webSessions.length} on the ERP website'}',
                        onTap: _sessions,
                      ),
                      if (seesAny(widget.auth.user?.opens, attendancePages))
                        _Row(
                          icon: 'Attendance phone',
                          fallback: Icons.phone_android_rounded,
                          text: 'Attendance phone',
                          caption: p.phoneName == null ? 'Not registered yet' : '${p.phoneName} · ${p.phoneStatus}',
                          onTap: () => RegistrationScreen.open(context, widget.auth).then((_) => _load()),
                        ),
                    ]),
                    const _Label('App'),
                    _Group(children: [
                      if (p.lastLoginAt != null) _Row(icon: 'Last sign-in', fallback: Icons.history_rounded, text: _dhaka(p.lastLoginAt!), caption: 'Last sign-in on the ERP website'),
                      _Row(icon: 'Version', fallback: Icons.info_rounded, text: 'Bridge One Mobile ${AppConfig.version}', caption: 'Version'),
                      _Row(icon: 'Sign out', fallback: Icons.logout_rounded, text: 'Sign out', danger: true, onTap: widget.onSignOut),
                    ]),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _greeting(DateTime t) => t.hour < 12 ? 'Good morning' : (t.hour < 17 ? 'Good afternoon' : 'Good evening');

/// Who I am, on the blue card the home page used to show: greeting, name, designation, ID and office.
class _PersonCard extends StatelessWidget {
  const _PersonCard({required this.userId, required this.initials, required this.name, required this.title, required this.code, required this.phone, required this.place, this.branches, this.gender});
  final String userId, initials, name, phone;
  final String? title, code, place, branches, gender;

  @override
  Widget build(BuildContext context) {
    final soft = Colors.white.withValues(alpha: 0.85);
    Widget chip(IconData? icon, String text) => Container(
          constraints: const BoxConstraints(maxWidth: 210),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), border: Border.all(color: Colors.white.withValues(alpha: 0.55))),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 13, color: Colors.white), const SizedBox(width: 3)],
            Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Colors.white))),
          ]),
        );
    return Container(
      key: const Key('profile-card'),
      padding: const EdgeInsets.fromLTRB(16, 16, 14, 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF60A5FA), Color(0xFF2563EB), Color(0xFF1E40AF)]),
        boxShadow: [BoxShadow(color: const Color(0xFF2563EB).withValues(alpha: 0.30), blurRadius: 22, offset: const Offset(0, 10))],
      ),
      child: Row(children: [
        Container(
          padding: const EdgeInsets.all(2.5),
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white.withValues(alpha: 0.9), width: 2)),
          child: ProfileAvatar(
            userId: userId,
            initials: initials,
            gender: gender,
            size: 62,
            background: const LinearGradient(colors: [AppColors.accentSoft, AppColors.accentSoft]),
            foreground: AppColors.accentStrong,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${_greeting(DateTime.now())},', style: TextStyle(fontSize: 13.5, color: soft)),
            const SizedBox(height: 2),
            Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: Colors.white, height: 1.2)),
            if (title case final t? when t.isNotEmpty) Text(t, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: soft)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(code != null ? 'ID : $code' : phone, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white)),
              if (branches != null) chip(Icons.account_tree_outlined, branches!),
              if (place case final a? when a.isNotEmpty) chip(Icons.location_on_outlined, a),
            ]),
          ]),
        ),
      ]),
    );
  }
}

/// A group's name over its card, as the Sales tab's groups.
class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 22, 4, 8),
        child: Text(text, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
      );
}

/// A white rounded card of rows, as on the Sales tab.
class _Group extends StatelessWidget {
  const _Group({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          boxShadow: const [BoxShadow(color: Color(0x0A0F172A), blurRadius: 14, offset: Offset(0, 4))],
        ),
        child: Material(
          color: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: Color(0xFFEDF1F6))),
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            for (final (i, c) in children.indexed) ...[
              if (i > 0) const Divider(height: 1, thickness: 1, color: Color(0xFFF0F3F7)),
              c,
            ],
          ]),
        ),
      );
}

/// One row: the app's own icon for [icon], the value, and what it is.
class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.fallback, required this.text, this.caption, this.onTap, this.danger = false});
  final String icon;
  final IconData fallback;
  final String text;
  final String? caption;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 64),
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
          child: Row(children: [
            AppIcon(icon, fallback: fallback, color: danger ? AppColors.danger : AppColors.accent, size: 40),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(text, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w500, color: danger ? AppColors.danger : AppColors.ink)),
                if (caption != null) ...[
                  const SizedBox(height: 2),
                  Text(caption!, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                ],
              ]),
            ),
            if (onTap != null && !danger) const Icon(Icons.chevron_right_rounded, color: AppColors.inkMuted, size: 24),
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
