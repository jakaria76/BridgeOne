import 'dart:async';
import 'dart:math' as math;

import 'package:curved_labeled_navigation_bar/curved_navigation_bar.dart';
import 'package:curved_labeled_navigation_bar/curved_navigation_bar_item.dart';
import 'package:flutter/material.dart';

import '../attendance/attendance_calendar_screen.dart';
import '../attendance/attendance_details_screen.dart';
import '../attendance/attendance_view.dart';
import '../auth/auth_service.dart';
import '../core/config.dart';
import '../core/theme.dart';
import '../hr/directory_screen.dart';
import '../hr/leave_screen.dart';
import '../hr/movement_screen.dart';
import 'coming_soon_screen.dart';

/// The tabs in the bottom bar.
enum _Tab { home, attendance, rtm, profile }

/// What a feature that isn't built yet will do.
const _about = {
  'Attendance': 'Check in and out with your location, and see your attendance.',
  'Retail Order': "Take orders at your route's outlets.",
  'Collection': 'Collect money from outlets against their dues.',
  'Route to Market': "Today's route, outlets, visits, orders, deliveries and collections.",
  'HR': 'Leave, payslips and your HR records.',
  'Approvals': 'Approve or reject requests waiting for you.',
  'Change password': 'Change the password you sign in with.',
  'Company': 'Switch between the companies you work for.',
  'Settings': 'Language, notifications and app preferences.',
  'Notifications': 'Alerts about your orders, approvals and routes.',
  'Visit Tracker': 'Your outlet visits and where they were made.',
  'Notice Board': 'Notices from HR and management.',
  'Location & Device': 'The places and devices you may check in from.',
  'HR & Payroll': 'Payslips, salary and deductions.',
  'Holidays & Policy': "The year's holidays and the HR policies that apply to you.",
};

/// HR in the sidebar, in order. Those with an action here are built; the rest say what is coming.
const _hrOptions = [
  ('Attendance', Icons.event_available_outlined),
  ('Attendance Calendar', Icons.calendar_month_outlined),
  ('Remote Attendance', Icons.share_location_outlined),
  ('Leave Application', Icons.beach_access_outlined),
  ('Movement Application', Icons.directions_walk_rounded),
  ('Employee Directory', Icons.contacts_outlined),
  ('Visit Tracker', Icons.storefront_outlined),
  ('Notice Board', Icons.campaign_outlined),
  ('Location & Device', Icons.devices_outlined),
  ('HR & Payroll', Icons.payments_outlined),
  ('My Profile', Icons.person_outline),
  ('Holidays & Policy', Icons.policy_outlined),
];

/// Home after sign-in: a sidebar, the selected tab, and a curved bottom bar with a centre button.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.auth});
  final AuthService auth;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _scaffold = GlobalKey<ScaffoldState>();
  _Tab _tab = _Tab.home;

  void _go(_Tab tab) => setState(() => _tab = tab);
  void _openDrawer() => _scaffold.currentState?.openDrawer();
  void _soon(String title, IconData icon) => ComingSoonScreen.open(context, title: title, icon: icon, about: _about[title]!);

  /// An option of HR in the sidebar.
  void _openHr(String title, IconData icon) => switch (title) {
        'Attendance' => AttendanceDetailsScreen.open(context, widget.auth),
        'Attendance Calendar' => AttendanceCalendarScreen.open(context, widget.auth),
        'Remote Attendance' => CheckInScreen.open(context, widget.auth),
        'Leave Application' => LeaveApplicationScreen.open(context, widget.auth),
        'Movement Application' => MovementApplicationScreen.open(context, widget.auth),
        'Employee Directory' => DirectoryScreen.open(context, widget.auth),
        'My Profile' => _go(_Tab.profile),
        _ => _soon(title, icon),
      };

  Widget _body() => switch (_tab) {
        _Tab.home => _Home(key: const ValueKey(_Tab.home), auth: widget.auth, onMenu: _openDrawer, onProfile: () => _go(_Tab.profile), onTab: _go, onSoon: _soon),
        _Tab.attendance => SafeArea(
            key: const ValueKey(_Tab.attendance),
            bottom: false,
            child: AttendanceView(
              auth: widget.auth,
              header: _TabHeader(onMenu: _openDrawer, child: const Text('Attendance', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
            ),
          ),
        _Tab.rtm => _SoonTab(key: const ValueKey(_Tab.rtm), title: 'Route to Market', icon: Icons.local_shipping_outlined, onMenu: _openDrawer),
        _Tab.profile => _Profile(key: const ValueKey(_Tab.profile), auth: widget.auth, onMenu: _openDrawer, onSignOut: () => _confirmSignOut(context, widget.auth)),
      };

  /// The + button: the screen dims and quick actions rise above a close (×) button.
  Future<void> _create() async {
    final action = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: const Color(0x990F172A),
      transitionDuration: const Duration(milliseconds: 280),
      pageBuilder: (dialog, _, _) => const _QuickActions(),
      transitionBuilder: (_, animation, _, child) => FadeTransition(opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut), child: child),
    );
    if (!mounted) return;
    if (action == 'check-in') await CheckInScreen.open(context, widget.auth);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffold,
      drawer: _SideMenu(
        auth: widget.auth,
        onTab: _go,
        onSoon: _soon,
        onHr: _openHr,
        onSignOut: () => _confirmSignOut(context, widget.auth),
      ),
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 260),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: _body(),
      ),
      bottomNavigationBar: _CurvedBar(tab: _tab, onTab: _go, onCreate: _create),
    );
  }
}

// ── Curved bottom bar ───────────────────────────────────────────────────────

/// One slot in the curved bar. [tab] is null for "Create", which opens a sheet instead.
class _Slot {
  const _Slot(this.label, this.icon, this.selectedIcon, [this.tab]);
  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final _Tab? tab;
}

const _slots = [
  _Slot('Home', Icons.home_outlined, Icons.home_rounded, _Tab.home),
  _Slot('Attendance', Icons.fingerprint_outlined, Icons.fingerprint, _Tab.attendance),
  _Slot('Create', Icons.add_rounded, Icons.add_rounded),
  _Slot('RTM', Icons.local_shipping_outlined, Icons.local_shipping_rounded, _Tab.rtm),
  _Slot('Profile', Icons.person_outline, Icons.person_rounded, _Tab.profile),
];

/// The curved, labelled bottom bar (curved_labeled_navigation_bar): the selected tab's icon
/// rises into a blue circle in the curve. The package has a fixed height, so the phone's own
/// navigation inset (3-button bar or gesture bar) is added below it here.
class _CurvedBar extends StatelessWidget {
  const _CurvedBar({required this.tab, required this.onTab, required this.onCreate});
  final _Tab tab;
  final ValueChanged<_Tab> onTab;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final index = _slots.indexWhere((s) => s.tab == tab);
    final inset = MediaQuery.viewPaddingOf(context).bottom;
    return DecoratedBox(
      decoration: const BoxDecoration(color: AppColors.surface, boxShadow: [BoxShadow(color: Color(0x140F172A), blurRadius: 20, offset: Offset(0, -4))]),
      child: Padding(
        padding: EdgeInsets.only(bottom: inset),
        child: CurvedNavigationBar(
          index: index,
          height: 72,
          color: AppColors.surface,
          backgroundColor: AppColors.canvas,
          buttonBackgroundColor: AppColors.accent,
          animationCurve: Curves.easeOutCubic,
          animationDuration: const Duration(milliseconds: 420),
          iconPadding: 13,
          // "Create" opens its sheet and leaves the selected tab where it is.
          letIndexChange: (i) {
            final slot = _slots[i];
            if (slot.tab == null) {
              onCreate();
              return false;
            }
            return true;
          },
          onTap: (i) => onTab(_slots[i].tab!),
          items: [
            for (final (i, s) in _slots.indexed)
              CurvedNavigationBarItem(
                child: Semantics(
                  label: s.label,
                  selected: i == index,
                  button: true,
                  child: Icon(
                    i == index ? s.selectedIcon : s.icon,
                    size: s.tab == null ? 28 : 24,
                    color: i == index ? Colors.white : (s.tab == null ? AppColors.accent : AppColors.inkMuted),
                  ),
                ),
                label: s.label,
                labelStyle: TextStyle(
                  fontSize: 12,
                  fontWeight: i == index ? FontWeight.w700 : FontWeight.w500,
                  color: i == index ? AppColors.accent : AppColors.inkMuted,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// What the + button offers, over a dimmed screen. The × sits where the + was;
/// a tap anywhere else closes it too. Pops the chosen action's id.
class _QuickActions extends StatelessWidget {
  const _QuickActions();

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewPaddingOf(context).bottom;
    return Stack(
      children: [
        Positioned(
          left: 0,
          right: 0,
          bottom: inset + 23,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 380),
                curve: Curves.easeOutBack,
                builder: (_, t, child) => Opacity(opacity: t.clamp(0, 1), child: Transform.translate(offset: Offset(0, 40 * (1 - t)), child: Transform.scale(scale: 0.7 + 0.3 * t, child: child))),
                child: Semantics(
                  button: true,
                  label: 'Check In',
                  child: GestureDetector(
                    onTap: () => Navigator.pop(context, 'check-in'),
                    child: Column(
                      children: [
                        Container(
                          width: 72,
                          height: 72,
                          decoration: BoxDecoration(
                            color: AppColors.orange,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white.withValues(alpha: 0.9), width: 3),
                            boxShadow: [BoxShadow(color: AppColors.orange.withValues(alpha: 0.45), blurRadius: 22, offset: const Offset(0, 8))],
                          ),
                          child: const Icon(Icons.location_on_rounded, color: Colors.white, size: 34),
                        ),
                        const SizedBox(height: 10),
                        const Text('Check In', style: TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w600, decoration: TextDecoration.none)),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 34),
              Material(
                color: AppColors.accent,
                shape: const CircleBorder(),
                elevation: 4,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => Navigator.pop(context),
                  child: const SizedBox(width: 56, height: 56, child: Icon(Icons.close_rounded, color: Colors.white, size: 28, semanticLabel: 'Close')),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ── Sidebar ─────────────────────────────────────────────────────────────────

class _SideMenu extends StatelessWidget {
  const _SideMenu({required this.auth, required this.onTab, required this.onSoon, required this.onHr, required this.onSignOut});
  final AuthService auth;
  final ValueChanged<_Tab> onTab;
  final void Function(String title, IconData icon) onSoon;
  final void Function(String title, IconData icon) onHr;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final user = auth.user!;
    final width = math.min(340.0, MediaQuery.sizeOf(context).width * 0.86);
    final company = user.company ?? user.businessUnit;
    final subtitle = [user.designation, user.employeeCode].whereType<String>().where((s) => s.isNotEmpty).join('  ·  ');

    // Close the sidebar first, then act.
    VoidCallback then(VoidCallback action) => () {
          Navigator.pop(context);
          action();
        };

    return Drawer(
      width: width,
      backgroundColor: AppColors.canvas,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.horizontal(right: Radius.circular(24))),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Who is signed in.
          Container(
            color: AppColors.surface,
            padding: EdgeInsets.fromLTRB(20, MediaQuery.paddingOf(context).top + 16, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: AppColors.accent, borderRadius: BorderRadius.circular(16)),
                      child: Text(user.initials, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(user.employeeName ?? user.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.25)),
                          if (subtitle.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(subtitle, style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted)),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                if (company != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(color: AppColors.canvas, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
                    child: Row(
                      children: [
                        const Icon(Icons.apartment_rounded, color: AppColors.accent, size: 22),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Company', style: TextStyle(fontSize: 12, color: AppColors.inkMuted)),
                              Text(company, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const Divider(),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
              children: [
                const _Section('Modules'),
                _MenuGroup(
                  icon: Icons.badge_outlined,
                  color: AppColors.violet,
                  title: 'HR',
                  options: [for (final (title, icon) in _hrOptions) (title, icon, then(() => onHr(title, icon)))],
                ),
                _MenuTile(icon: Icons.local_shipping_outlined, color: AppColors.accent, title: 'Route to Market', onTap: then(() => onTab(_Tab.rtm))),
                _MenuTile(icon: Icons.task_alt_rounded, color: AppColors.teal, title: 'Approvals', onTap: then(() => onSoon('Approvals', Icons.task_alt_rounded))),
                const _Section('Account'),
                _MenuTile(icon: Icons.person_outline, title: 'My profile', onTap: then(() => onTab(_Tab.profile))),
                _MenuTile(icon: Icons.lock_outline, title: 'Change password', onTap: then(() => onSoon('Change password', Icons.lock_outline))),
                _MenuTile(icon: Icons.account_tree_outlined, title: 'Company', trailing: company, onTap: then(() => onSoon('Company', Icons.account_tree_outlined))),
                const _Section('App'),
                _MenuTile(icon: Icons.settings_outlined, title: 'Settings', onTap: then(() => onSoon('Settings', Icons.settings_outlined))),
                _MenuTile(icon: Icons.notifications_none_rounded, title: 'Notifications', onTap: then(() => onSoon('Notifications', Icons.notifications_none_rounded))),
              ],
            ),
          ),
          const Divider(),
          // Sign out sits above the phone's own navigation bar.
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 20, 6),
              child: Row(
                children: [
                  TextButton.icon(
                    onPressed: then(onSignOut),
                    style: TextButton.styleFrom(foregroundColor: AppColors.danger, minimumSize: const Size(44, 44), textStyle: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
                    icon: const Icon(Icons.logout_rounded, size: 22),
                    label: const Text('Sign out'),
                  ),
                  const Spacer(),
                  const Text('v${AppConfig.version}', style: TextStyle(color: AppColors.inkMuted, fontSize: 12.5)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(6, 12, 6, 6),
        child: Text(text.toUpperCase(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 0.8, color: AppColors.inkMuted)),
      );
}

/// A row in the sidebar or the create sheet. With [color] the icon sits on a tinted tile.
class _MenuTile extends StatelessWidget {
  const _MenuTile({required this.icon, required this.title, required this.onTap, this.color, this.trailing});
  final IconData icon;
  final String title;
  final VoidCallback onTap;
  final Color? color;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 50),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
            child: Row(
              children: [
                if (color != null)
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(color: color!.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(11)),
                    child: Icon(icon, color: color, size: 21),
                  )
                else
                  SizedBox(width: 36, child: Icon(icon, color: AppColors.inkSoft, size: 22)),
                const SizedBox(width: 12),
                Expanded(child: Text(title, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w500, color: AppColors.ink))),
                if (trailing != null)
                  Flexible(child: Text(trailing!, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.end, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted))),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right_rounded, color: AppColors.inkMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A module in the sidebar that opens in place to show its options.
class _MenuGroup extends StatefulWidget {
  const _MenuGroup({required this.icon, required this.color, required this.title, required this.options});
  final IconData icon;
  final Color color;
  final String title;
  final List<(String title, IconData icon, VoidCallback onTap)> options;

  @override
  State<_MenuGroup> createState() => _MenuGroupState();
}

class _MenuGroupState extends State<_MenuGroup> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Container(
        decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                expanded: _open,
                child: InkWell(
                  onTap: () => setState(() => _open = !_open),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 50),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(color: widget.color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(11)),
                          child: Icon(widget.icon, color: widget.color, size: 21),
                        ),
                        const SizedBox(width: 12),
                        Expanded(child: Text(widget.title, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink))),
                        AnimatedRotation(
                          turns: _open ? 0.5 : 0,
                          duration: const Duration(milliseconds: 200),
                          child: const Icon(Icons.expand_more_rounded, color: AppColors.inkMuted),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: !_open
                    ? const SizedBox(width: double.infinity)
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (title, icon, onTap) in widget.options) ...[
                            const Divider(height: 1, indent: 12, endIndent: 12),
                            InkWell(
                              onTap: onTap,
                              child: Container(
                                constraints: const BoxConstraints(minHeight: 48),
                                padding: const EdgeInsets.fromLTRB(20, 6, 12, 6),
                                child: Row(
                                  children: [
                                    Icon(icon, size: 20, color: AppColors.inkMuted),
                                    const SizedBox(width: 14),
                                    Expanded(child: Text(title, style: const TextStyle(fontSize: 15, color: AppColors.inkSoft))),
                                    const Icon(Icons.chevron_right_rounded, color: AppColors.inkMuted, size: 22),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Top row of a tab: the sidebar button and a title.
class _TabHeader extends StatelessWidget {
  const _TabHeader({required this.onMenu, required this.child});
  final VoidCallback onMenu;
  final Widget child;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          IconButton(
            tooltip: 'Menu',
            onPressed: onMenu,
            style: IconButton.styleFrom(minimumSize: const Size(44, 44), backgroundColor: AppColors.surface, side: const BorderSide(color: AppColors.line)),
            icon: const Icon(Icons.menu_rounded, color: AppColors.ink),
          ),
          const SizedBox(width: 12),
          Expanded(child: child),
        ],
      );
}

// ── Home ─────────────────────────────────────────────────────────────────────

class _Feature {
  const _Feature(this.title, this.about, this.icon, this.color, {this.tab});
  final String title;
  final String about;
  final IconData icon;
  final Color color;
  final _Tab? tab;
}

const _features = [
  _Feature('Attendance', 'Check in and out', Icons.fingerprint, AppColors.accent, tab: _Tab.attendance),
  _Feature('Retail Order', 'Orders at outlets', Icons.shopping_bag_outlined, AppColors.teal),
  _Feature('Collection', 'Money from outlets', Icons.account_balance_wallet_outlined, AppColors.success),
  _Feature('Route to Market', 'Route, visits & deliveries', Icons.local_shipping_outlined, AppColors.violet, tab: _Tab.rtm),
];

class _Home extends StatefulWidget {
  const _Home({super.key, required this.auth, required this.onMenu, required this.onProfile, required this.onTab, required this.onSoon});
  final AuthService auth;
  final VoidCallback onMenu;
  final VoidCallback onProfile;
  final ValueChanged<_Tab> onTab;
  final void Function(String title, IconData icon) onSoon;

  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  late DateTime _now = DateTime.now();
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 30), (_) => setState(() => _now = DateTime.now()));
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  void _open(_Feature f) => f.tab != null ? widget.onTab(f.tab!) : widget.onSoon(f.title, f.icon);

  @override
  Widget build(BuildContext context) {
    final user = widget.auth.user!;
    final company = user.company ?? user.businessUnit ?? 'Bridge One';
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          FadeIn(
            child: _TabHeader(
              onMenu: widget.onMenu,
              child: Row(
                children: [
                  Expanded(child: Text(company, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink))),
                  Semantics(
                    button: true,
                    label: 'Profile',
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: widget.onProfile,
                      child: Padding(padding: const EdgeInsets.all(2), child: _Avatar(initials: user.initials, size: 42)),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 28),
          FadeIn(
            delay: const Duration(milliseconds: 60),
            child: Text('${_greeting(_now)},', style: const TextStyle(fontSize: 16, color: AppColors.inkMuted)),
          ),
          const SizedBox(height: 4),
          FadeIn(
            delay: const Duration(milliseconds: 90),
            child: Text(user.employeeName ?? user.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, letterSpacing: -0.5, height: 1.2, color: AppColors.ink)),
          ),
          const SizedBox(height: 18),
          FadeIn(delay: const Duration(milliseconds: 130), child: _TodayCard(user: user, now: _now)),
          const SizedBox(height: 30),
          const FadeIn(
            delay: Duration(milliseconds: 170),
            child: Text('Your work', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
          ),
          const SizedBox(height: 14),
          GridView.count(
            crossAxisCount: 2,
            mainAxisSpacing: 14,
            crossAxisSpacing: 14,
            childAspectRatio: 1.08,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            children: [
              for (final (i, f) in _features.indexed) FadeIn(delay: Duration(milliseconds: 210 + i * 50), child: _FeatureTile(feature: f, onTap: () => _open(f))),
            ],
          ),
        ],
      ),
    );
  }
}

/// Today's date and time with where the employee works.
class _TodayCard extends StatelessWidget {
  const _TodayCard({required this.user, required this.now});
  final AppUser user;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(18), boxShadow: softShadow),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(12)),
                child: const Icon(Icons.calendar_today_outlined, color: AppColors.accent, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_longDate(now), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink)),
                    const SizedBox(height: 2),
                    Text(_time(now), style: const TextStyle(color: AppColors.inkMuted)),
                  ],
                ),
              ),
            ],
          ),
          if (user.employeeCode != null || user.designation != null || user.office != null) ...[
            const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: Divider()),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (user.employeeCode != null) _Chip(icon: Icons.badge_outlined, text: user.employeeCode!),
                if (user.designation != null) _Chip(icon: Icons.work_outline, text: user.designation!),
                if (user.office != null) _Chip(icon: Icons.apartment_outlined, text: user.office!),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(color: AppColors.control, borderRadius: BorderRadius.circular(20)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: AppColors.inkMuted),
            const SizedBox(width: 6),
            Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: AppColors.inkSoft, fontWeight: FontWeight.w500))),
          ],
        ),
      );
}

class _FeatureTile extends StatelessWidget {
  const _FeatureTile({required this.feature, required this.onTap});
  final _Feature feature;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), boxShadow: softShadow),
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(color: feature.color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(13)),
                  child: Icon(feature.icon, color: feature.color, size: 24),
                ),
                const Spacer(),
                Text(feature.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink)),
                const SizedBox(height: 2),
                Text(feature.about, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.initials, required this.size});
  final String initials;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: const BoxDecoration(color: AppColors.accentSoft, shape: BoxShape.circle),
        child: Text(initials, style: TextStyle(color: AppColors.accentStrong, fontWeight: FontWeight.w700, fontSize: size * 0.36)),
      );
}

// ── Tabs not built yet ───────────────────────────────────────────────────────

class _SoonTab extends StatelessWidget {
  const _SoonTab({super.key, required this.title, required this.icon, required this.onMenu});
  final String title;
  final IconData icon;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) => SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: _TabHeader(onMenu: onMenu, child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
            ),
            Expanded(child: ComingSoonBody(title: title, icon: icon, about: _about[title]!)),
          ],
        ),
      );
}

// ── Profile ──────────────────────────────────────────────────────────────────

class _Profile extends StatelessWidget {
  const _Profile({super.key, required this.auth, required this.onMenu, required this.onSignOut});
  final AuthService auth;
  final VoidCallback onMenu;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final user = auth.user!;
    final rows = <(IconData, String, String?)>[
      (Icons.badge_outlined, 'Enroll No', user.employeeCode),
      (Icons.work_outline, 'Designation', user.designation),
      (Icons.phone_outlined, 'Phone', user.phone),
      (Icons.apartment_outlined, 'Office', user.office),
      (Icons.location_on_outlined, 'Address', user.officeAddress),
      (Icons.business_outlined, 'Business Unit', user.businessUnit),
    ].where((r) => r.$3 != null && r.$3!.isNotEmpty).toList();
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          _TabHeader(onMenu: onMenu, child: const Text('Profile', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
          const SizedBox(height: 20),
          FadeIn(
            child: Column(
              children: [
                _Avatar(initials: user.initials, size: 76),
                const SizedBox(height: 14),
                Text(user.employeeName ?? user.name, textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink)),
                if (user.company != null) ...[
                  const SizedBox(height: 4),
                  Text(user.company!, style: const TextStyle(color: AppColors.inkMuted)),
                ],
              ],
            ),
          ),
          const SizedBox(height: 24),
          FadeIn(
            delay: const Duration(milliseconds: 60),
            child: _Card(children: [for (final (icon, label, value) in rows) _InfoRow(icon: icon, label: label, value: value!)]),
          ),
          const SizedBox(height: 16),
          FadeIn(
            delay: const Duration(milliseconds: 110),
            child: _Card(children: [
              if (auth.expiresAt != null) _InfoRow(icon: Icons.schedule, label: 'Signed in until', value: '${_shortDate(auth.expiresAt!)}, ${_time(auth.expiresAt!)}'),
              _InfoRow(icon: Icons.dns_outlined, label: 'Database', value: auth.db.host),
              const _InfoRow(icon: Icons.info_outline, label: 'Version', value: 'Bridge One Mobile ${AppConfig.version}'),
            ]),
          ),
          const SizedBox(height: 24),
          FadeIn(
            delay: const Duration(milliseconds: 160),
            child: OutlinedButton.icon(
              onPressed: onSignOut,
              icon: const Icon(Icons.logout),
              label: const Text('Sign out'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                foregroundColor: AppColors.danger,
                side: BorderSide(color: AppColors.danger.withValues(alpha: 0.35)),
                textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(18), boxShadow: softShadow),
        child: Column(
          children: [
            for (final (i, c) in children.indexed) ...[
              if (i > 0) const Divider(indent: 56),
              c,
            ],
          ],
        ),
      );
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.icon, required this.label, required this.value});
  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 22, color: AppColors.inkMuted),
            const SizedBox(width: 18),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                  const SizedBox(height: 2),
                  Text(value, style: const TextStyle(fontSize: 15.5, color: AppColors.ink, height: 1.3)),
                ],
              ),
            ),
          ],
        ),
      );
}

Future<void> _confirmSignOut(BuildContext context, AuthService auth) async {
  final yes = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Sign out?'),
      content: const Text('You will need your phone number and password to sign in again.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
        FilledButton(style: FilledButton.styleFrom(backgroundColor: AppColors.danger, minimumSize: const Size(96, 44)), onPressed: () => Navigator.pop(dialog, true), child: const Text('Sign out')),
      ],
    ),
  );
  if (yes == true) await auth.signOut();
}

String _greeting(DateTime t) => t.hour < 12 ? 'Good morning' : (t.hour < 17 ? 'Good afternoon' : 'Good evening');

const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

String _longDate(DateTime t) {
  final l = t.toLocal();
  return '${_days[l.weekday - 1]}, ${l.day} ${_months[l.month - 1]}';
}

String _shortDate(DateTime t) {
  final l = t.toLocal();
  return '${l.day} ${_months[l.month - 1].substring(0, 3)}';
}

String _time(DateTime t) {
  final l = t.toLocal();
  final hour = l.hour % 12 == 0 ? 12 : l.hour % 12;
  return '$hour:${l.minute.toString().padLeft(2, '0')} ${l.hour < 12 ? 'AM' : 'PM'}';
}
