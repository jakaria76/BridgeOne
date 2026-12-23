import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../auth/auth_service.dart';
import '../core/app_settings.dart';
import '../core/config.dart';
import '../core/database.dart';
import '../hr/workspace_access.dart';
import '../screens/erp_menu.dart' show seesAny;
import '../core/theme.dart';
import '../hr/registration_screen.dart';
import '../notifications/notification_screen.dart';
import '../profile/profile_photo.dart';
import '../profile/profile_screen.dart' show ChangePasswordScreen, showActiveSessions;
import '../security/app_lock.dart';
import '../security/lock_screen.dart';
import '../widgets/animated_logo.dart';
import 'company_api.dart';
import 'company_screen.dart';
import 'reminders.dart';
import 'settings_widgets.dart';
import 'sign_in_activity.dart';

/// Settings: how the app looks, where it opens, the branch it works in, notifications,
/// security, and help when something does not work.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.auth, required this.pinCount, required this.onEditPins, required this.onProfile, required this.onSignOut});
  final AuthService auth;
  final int Function() pinCount;
  final Future<void> Function() onEditPins;
  final VoidCallback onProfile;
  final VoidCallback onSignOut;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _settings = AppSettings.instance;
  String? _branch, _company;
  int? _cache;
  bool _testing = false, _opening = false;
  var _search = '';

  @override
  void initState() {
    super.initState();
    unawaited(_loadNames());
    unawaited(_measure());
  }

  /// The branch and company beside their rows; offline they stay empty.
  Future<void> _loadNames() async {
    final user = widget.auth.user!;
    final api = CompanyApi(widget.auth.db, userId: user.id, userName: user.name);
    try {
      final p = await api.load();
      if (mounted) {
        setState(() {
          _branch = p.unit.name;
          _company = p.company.name;
        });
      }
    } on CompanyException {
      // The pages themselves say what is wrong.
    }
  }

  Future<void> _then(Future<void> page) async {
    await page;
    if (!mounted) return;
    setState(() {});
    unawaited(_loadNames());
  }

  // ── Temporary files ──

  /// The app's own temporary folder; only on a phone (elsewhere it is shared with other programs).
  static Future<Directory?> _tempFolder() async => !kIsWeb && (Platform.isAndroid || Platform.isIOS) ? getTemporaryDirectory() : null;

  Future<void> _measure() async {
    var bytes = 0;
    try {
      final dir = await _tempFolder();
      if (dir == null) return;
      await for (final f in dir.list(recursive: true, followLinks: false)) {
        if (f is File) bytes += await f.length();
      }
    } catch (_) {
      // A file went away meanwhile: what was counted is close enough.
    }
    if (mounted) setState(() => _cache = bytes);
  }

  Future<void> _clear() async {
    try {
      final dir = await _tempFolder();
      if (dir != null) {
        await for (final f in dir.list(followLinks: false)) {
          try {
            await f.delete(recursive: true);
          } catch (_) {
            // In use: left for next time.
          }
        }
      }
    } catch (_) {}
    imageCache
      ..clear()
      ..clearLiveImages();
    await _measure();
    if (mounted) settingsToast(context, 'Temporary files cleared.');
  }

  Future<void> _sessions() async {
    setState(() => _opening = true);
    await showActiveSessions(context, widget.auth);
    if (mounted) setState(() => _opening = false);
  }

  // ── Support ──

  /// What a support person asks first. No password, PIN or database link.
  Future<void> _support() async {
    final phone = await widget.auth.thisDevice();
    final user = widget.auth.user;
    if (!mounted || user == null) return;
    final text = [
      'Bridge One ${AppConfig.version}',
      'User: ${user.name}${user.employeeCode == null ? '' : ' (${user.employeeCode})'}',
      'Branch: ${_branch ?? 'could not be read'}',
      'Phone: ${phone?.name ?? 'unknown'}',
      if (!kIsWeb) 'System: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      'Screen: ${MediaQuery.sizeOf(context).width.round()} x ${MediaQuery.sizeOf(context).height.round()}, text ${_settings.textSize.label}',
      'App lock: ${AppLock.instance.enabled ? 'on' : 'off'}, screenshots ${_settings.blockScreenshots ? 'blocked' : 'allowed'}',
      'Time: ${DateTime.now().toString().split('.').first}',
    ].join('\n');
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Support details', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(height: 4),
            const Text('Send this to the person who helps you. It has no password or PIN.', style: TextStyle(fontSize: 14, color: AppColors.inkMuted)),
            const SizedBox(height: 12),
            Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: AppColors.control, borderRadius: BorderRadius.circular(14)), child: Text(text, style: const TextStyle(fontSize: 14.5, height: 1.5, color: AppColors.ink))),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 50)),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: text));
                    if (!sheet.mounted) return;
                    Navigator.pop(sheet);
                    if (mounted) settingsToast(context, 'Copied.');
                  },
                  icon: const Icon(Icons.copy_rounded),
                  label: const Text('Copy'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 50)),
                  onPressed: () => SharePlus.instance.share(ShareParams(text: text, subject: 'Bridge One support details')),
                  icon: const Icon(Icons.share_rounded),
                  label: const Text('Share'),
                ),
              ),
            ]),
          ]),
        ),
      ),
    );
  }

  // ── Connection ──

  Future<void> _test() async {
    setState(() => _testing = true);
    final watch = Stopwatch();
    try {
      // The first answer may include opening the connection; the second is the real speed.
      await widget.auth.db.query('SELECT 1 AS ok');
      watch.start();
      await widget.auth.db.query('SELECT 1 AS ok');
      final ms = (watch..stop()).elapsedMilliseconds;
      if (mounted) settingsToast(context, 'Connected to the ERP: $ms ms${ms < 400 ? ', good' : ms < 1200 ? ', a little slow' : ', slow internet'}.');
    } on DbException catch (e) {
      if (mounted) settingsToast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _pickStart() async {
    final picked = await showModalBottomSheet<StartPage>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Open the app on', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
          const SizedBox(height: 8),
          for (final s in StartPage.values)
            ListTile(title: Text(s.label), trailing: s == _settings.startPage ? const Icon(Icons.check_rounded, color: AppColors.accent) : null, onTap: () => Navigator.pop(sheet, s)),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (picked != null) _settings.setStartPage(picked);
  }

  Future<void> _reset() async {
    final ok = await settingsConfirm(context, title: 'Reset settings?', text: 'Text size, motion, start page, branch, notifications, reminders and screenshot blocking go back to how the app came. Your pinned functions and App lock stay.', action: 'Reset');
    if (!ok || !mounted) return;
    _settings.reset(widget.auth.user!.id);
    unawaited(_loadNames());
    settingsToast(context, 'Settings are back to the defaults.');
  }

  static String _size(int b) => b < 1024 * 1024 ? '${(b / 1024).ceil()} KB' : '${(b / 1024 / 1024).toStringAsFixed(1)} MB';

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([_settings, widget.auth, AppLock.instance]),
        builder: (context, _) {
          final auth = widget.auth;
          final user = auth.user;
          if (user == null) return const SettingsPage(title: 'Settings', children: []);
          final off = _settings.muted.length;
          const slate = Color(0xFF64748B), indigo = Color(0xFF6366F1), green = Color(0xFF22A06B), sky = Color(0xFF0EA5E9);
          final reminders = [if (_settings.remindIn) 'In', if (_settings.remindOut) 'Out'].join(' and ');
          // Each row with other words people may search it by.
          final sections = <(String, List<(String, Widget)>)>[
            ('APPEARANCE', [
              (
                'text size font letter big small',
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Text size', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w500, color: AppColors.ink)),
                    const SizedBox(height: 4),
                    const Text("Makes the app's text bigger, on top of your phone's own text size.", style: TextStyle(fontSize: 14, color: AppColors.inkMuted)),
                    const SizedBox(height: 12),
                    SettingsChoice<AppTextSize>(options: [for (final t in AppTextSize.values) (t, t.label)], value: _settings.textSize, onPick: _settings.setTextSize),
                  ]),
                ),
              ),
              ('reduce motion animation', SettingsSwitch(key: const Key('reduce-motion'), icon: Icons.animation_rounded, color: slate, text: 'Reduce motion', caption: 'Pages change with a short fade', value: _settings.reduceMotion, onChanged: _settings.setReduceMotion)),
            ]),
            ('APP', [
              ('pinned functions home shortcut', SettingsRow(icon: Icons.push_pin_rounded, color: const Color(0xFF3B82F6), text: 'Pinned functions', value: '${widget.pinCount()}', onTap: () => _then(widget.onEditPins()))),
              ('start page open first tab dashboard', SettingsRow(icon: Icons.rocket_launch_rounded, color: indigo, text: 'Start page', value: _settings.startPage.label, onTap: _pickStart)),
              ('default branch business unit change office', SettingsRow(icon: Icons.apartment_rounded, color: AppColors.teal, text: 'Default branch', value: _branch ?? '', onTap: () => _then(ChangeBranchScreen.open(context, auth)))),
              ('company profile logo address contact', SettingsRow(icon: Icons.domain_rounded, color: const Color(0xFF8B5CF6), text: 'Company profile', value: _company ?? '', onTap: () => _then(CompanyProfileScreen.open(context, auth)))),
              ('notifications alerts bell', SettingsRow(icon: Icons.notifications_rounded, color: AppColors.orange, text: 'Notifications', value: off == 0 ? 'All on' : '$off off', onTap: () => _then(NotificationSettingsScreen.open(context, auth)))),
              ('attendance reminders alarm day in day out check in check out time', SettingsRow(icon: Icons.alarm_rounded, color: green, text: 'Attendance reminders', value: reminders.isEmpty ? 'Off' : reminders, onTap: () => _then(ReminderSettingsScreen.open(context)))),
            ]),
            ('SECURITY', [
              ('app lock pin fingerprint face biometric', SettingsRow(icon: Icons.lock_person_rounded, color: indigo, text: 'App lock', caption: 'PIN, fingerprint or face', value: AppLock.instance.enabled ? 'On' : 'Off', onTap: () => _then(AppLockSettingsScreen.open(context)))),
              ('block screenshots screen recording privacy', SettingsSwitch(key: const Key('block-screenshots'), icon: Icons.screenshot_rounded, color: const Color(0xFFDB2777), text: 'Block screenshots', caption: 'Also hides the app in recent apps', value: _settings.blockScreenshots, onChanged: _settings.setBlockScreenshots)),
              ('sign-in activity login history', SettingsRow(icon: Icons.history_rounded, color: green, text: 'Sign-in activity', caption: 'When and where your login was used', onTap: () => SignInActivityScreen.open(context, auth))),
              ('active sessions sign out website other devices', SettingsRow(icon: Icons.devices_rounded, color: sky, text: 'Active sessions', caption: 'Sign out of the ERP website from here', onTap: _opening ? null : _sessions, trailing: _opening ? const SizedBox(width: 24, height: 24, child: LogoLoader()) : null)),
              ('change password', SettingsRow(icon: Icons.lock_rounded, color: indigo, text: 'Change password', onTap: () => ChangePasswordScreen.open(context, auth))),
              if (seesAny(auth.user?.opens, attendancePages)) ('location & device phone register attendance', SettingsRow(icon: Icons.phone_android_rounded, color: green, text: 'Location & device', caption: 'The phone and places you give Day In from', onTap: () => RegistrationScreen.open(context, auth))),
              ('phone permissions location camera photos', SettingsRow(icon: Icons.admin_panel_settings_rounded, color: sky, text: 'Phone permissions', caption: 'Location, camera and photos', onTap: _permissions)),
              if (auth.expiresAt != null) ('signed in until session', SettingsRow(icon: Icons.timer_rounded, color: slate, text: 'Signed in until', value: _time(auth.expiresAt!))),
            ]),
            ('HELP', [
              (
                'test the connection internet speed server',
                SettingsRow(
                  icon: Icons.wifi_tethering_rounded,
                  color: green,
                  text: 'Test the connection',
                  caption: 'Checks the internet and the ERP',
                  onTap: _testing ? null : _test,
                  trailing: _testing ? const SizedBox(width: 24, height: 24, child: LogoLoader()) : null,
                ),
              ),
              ('support details help share copy information', SettingsRow(icon: Icons.support_agent_rounded, color: indigo, text: 'Support details', caption: 'Send your app and phone details for help', onTap: _support)),
              ('clear temporary files cache storage', SettingsRow(icon: Icons.cleaning_services_rounded, color: sky, text: 'Clear temporary files', caption: 'Your data in the ERP is not touched', value: _cache == null ? null : _size(_cache!), onTap: _clear)),
              ('reset settings default', SettingsRow(icon: Icons.restart_alt_rounded, color: slate, text: 'Reset settings', onTap: _reset)),
              ('version about', const SettingsRow(icon: Icons.info_rounded, color: slate, text: 'Version', value: 'Bridge One ${AppConfig.version}')),
            ]),
            ('ACCOUNT', [('sign out logout', SettingsRow(icon: Icons.logout_rounded, color: AppColors.danger, text: 'Sign out', danger: true, onTap: widget.onSignOut))]),
          ];
          final words = _search.toLowerCase().split(' ').where((w) => w.isNotEmpty);
          final found = [
            for (final (label, rows) in sections)
              if ([for (final (keys, row) in rows) if (words.every(keys.contains)) row] case final shown when shown.isNotEmpty) (label, shown),
          ];
          return SettingsPage(title: 'Settings', children: [
            if (words.isEmpty) ...[_ProfileCard(user: user, company: _company ?? user.company ?? user.businessUnit, onTap: widget.onProfile), const SizedBox(height: 16)],
            TextField(
              key: const Key('settings-search'),
              onChanged: (v) => setState(() => _search = v.trim()),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Search settings',
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
                prefixIcon: const Icon(Icons.search_rounded, color: AppColors.inkMuted),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(32), borderSide: const BorderSide(color: Color(0xFFCBD5E1), width: 1.2)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(32), borderSide: const BorderSide(color: Color(0xFFCBD5E1), width: 1.2)),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(32), borderSide: const BorderSide(color: AppColors.accent, width: 1.6)),
              ),
            ),
            for (final (label, rows) in found) ...[SettingsLabel(label), SettingsGroup(children: rows)],
            if (found.isEmpty) const Padding(padding: EdgeInsets.all(36), child: Text('No setting found.', textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: AppColors.inkMuted))),
          ]);
        },
      );

  Future<void> _permissions() async {
    var opened = false;
    try {
      opened = await Geolocator.openAppSettings();
    } catch (_) {}
    if (!opened && mounted) settingsToast(context, "Open your phone's Settings, then Apps, then Bridge One.", error: true);
  }

  static String _time(DateTime t) {
    final l = t.toLocal();
    final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
    final today = DateUtils.isSameDay(l, DateTime.now());
    return '${today ? 'Today' : 'Tomorrow'}, $h:${l.minute.toString().padLeft(2, '0')} ${l.hour < 12 ? 'AM' : 'PM'}';
  }
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({required this.user, required this.company, required this.onTap});
  final AppUser user;
  final String? company;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF3346DB), Color(0xFF5B3BE0)]),
          borderRadius: BorderRadius.circular(22),
          boxShadow: const [BoxShadow(color: Color(0x404338CA), blurRadius: 18, offset: Offset(0, 8))],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(children: [
                ProfileAvatar(
                  userId: user.id,
                  initials: user.initials,
                  gender: user.gender,
                  size: 58,
                  background: LinearGradient(colors: [Colors.white.withValues(alpha: 0.85), Colors.white.withValues(alpha: 0.45)]),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.5), width: 2),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(user.name, style: const TextStyle(fontSize: 18.5, fontWeight: FontWeight.w600, color: Colors.white)),
                    if (company != null) Text(company!, style: TextStyle(fontSize: 14.5, color: Colors.white.withValues(alpha: 0.88))),
                  ]),
                ),
                const Icon(Icons.chevron_right_rounded, color: Colors.white),
              ]),
            ),
          ),
        ),
      );
}

/// Which kinds of notification show on the Notifications page and count on its badge.
class NotificationSettingsScreen extends StatelessWidget {
  const NotificationSettingsScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => NotificationSettingsScreen(auth: auth)));

  @override
  Widget build(BuildContext context) {
    final settings = AppSettings.instance;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => SettingsPage(title: 'Notifications', children: [
        SettingsGroup(children: [SettingsRow(icon: Icons.notifications_rounded, color: AppColors.orange, text: 'See my notifications', onTap: () => NotificationScreen.open(context, auth))]),
        const SettingsLabel('SHOW'),
        SettingsGroup(children: [
          for (final (key, name, about, icon, color) in notificationKinds)
            SwitchListTile(
              key: ValueKey('notify-$key'),
              value: !settings.muted.contains(key),
              onChanged: (on) => settings.setMuted(key, !on),
              activeTrackColor: AppColors.accent,
              contentPadding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
              secondary: SettingsIcon(icon, color),
              title: Text(name, style: const TextStyle(fontSize: 16, color: AppColors.ink)),
              subtitle: Text(about, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
            ),
        ]),
        const SizedBox(height: 16),
        const SettingsNote('A kind that is off is hidden in the app on this phone only. Nothing is deleted: switch it on to see it again.'),
      ]),
    );
  }
}
