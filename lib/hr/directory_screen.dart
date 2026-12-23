import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../auth/auth_service.dart';
import '../core/theme.dart';
import 'directory_api.dart';
import 'leave_screen.dart' show HrEmpty, HrProblem;
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'hr_style.dart';
import '../core/app_icons.dart';

/// Opens a tel:, sms: or mailto: link; false when the phone has no app for it.
typedef Launcher = Future<bool> Function(Uri uri);

Future<bool> _launch(Uri uri) async {
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

/// HR › Employee Directory: the Contact Book. Every active colleague with their role and
/// number; search by name, ID, role, department, office or number, filter by department,
/// and call in one tap. A tap on a card shows the rest (office, e-mail, reporting to).
class DirectoryScreen extends StatefulWidget {
  const DirectoryScreen({super.key, required this.auth, this.launcher = _launch});
  final AuthService auth;
  final Launcher launcher;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => DirectoryScreen(auth: auth)));

  @override
  State<DirectoryScreen> createState() => _DirectoryScreenState();
}

class _DirectoryScreenState extends State<DirectoryScreen> {
  late final _api = DirectoryApi(widget.auth.db, userId: widget.auth.user!.id);
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  List<Colleague>? _all;
  String? _error;
  bool _loading = true;
  bool _searching = false;
  String? _department;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final all = await _api.load();
      if (mounted) setState(() => _all = all);
    } on DirectoryException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) _search.clear();
    });
    if (_searching) _searchFocus.requestFocus();
  }

  Future<void> _open(Uri uri, String what) async {
    if (await widget.launcher(uri)) return;
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('No app on this phone can $what.')));
  }

  void _call(Colleague c) => _open(Uri(scheme: 'tel', path: c.phone!.replaceAll(RegExp(r'[^\d+]'), '')), 'make calls');

  void _details(Colleague c) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ColleagueSheet(
        colleague: c,
        onCall: c.phone == null ? null : () => _call(c),
        onText: c.phone == null ? null : () => _open(Uri(scheme: 'sms', path: c.phone!.replaceAll(RegExp(r'[^\d+]'), '')), 'send messages'),
        onEmail: c.email == null ? null : () => _open(Uri(scheme: 'mailto', path: c.email), 'send e-mail'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = _all;
    final departments = {for (final c in all ?? const <Colleague>[]) if (c.department != null) c.department!}.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final shown = [
      for (final c in all ?? const <Colleague>[])
        if ((_department == null || c.department == _department) && c.matches(_search.text)) c,
    ];
    return Scaffold(
      backgroundColor: hrCanvas,
      appBar: AppBar(
        backgroundColor: Colors.white, surfaceTintColor: Colors.transparent, toolbarHeight: 66, titleSpacing: 2, shape: const Border(bottom: BorderSide(color: hrLine)), titleTextStyle: hrTitleStyle,
        title: _searching
            ? TextField(
                key: const ValueKey('directory-search'),
                controller: _search,
                focusNode: _searchFocus,
                onChanged: (_) => setState(() {}),
                textInputAction: TextInputAction.search,
                decoration: const InputDecoration(
                  hintText: 'Name, ID, role or number',
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                ),
              )
            : const Text('Contact Book'),
        actions: [
          IconButton(
            tooltip: _searching ? 'Close search' : 'Search',
            onPressed: _toggleSearch,
            icon: Icon(_searching ? Icons.close_rounded : Icons.search_rounded, color: AppColors.accent),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        top: false,
        child: all == null && _loading
            ? const Center(child: LogoLoader())
            : LogoRefresh(
                onRefresh: _load,
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    if (departments.length > 1)
                      SliverToBoxAdapter(
                        child: SizedBox(
                          height: 48,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                            children: [
                              for (final d in [null, ...departments])
                                Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: ChoiceChip(
                                    label: Text(d ?? 'All'),
                                    selected: _department == d,
                                    showCheckmark: false,
                                    onSelected: (_) => setState(() => _department = d),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                      sliver: SliverList.list(children: [
                        if (_error != null) HrProblem(text: _error!, onRetry: _load),
                        if (all != null)
                          Padding(
                            padding: const EdgeInsets.only(left: 4, bottom: 10),
                            child: Text(
                              shown.length == all.length ? '${all.length} colleagues' : '${shown.length} of ${all.length} colleagues',
                              style: const TextStyle(color: AppColors.inkMuted, fontSize: 13),
                            ),
                          ),
                        if (all != null && shown.isEmpty)
                          const HrEmpty(icon: Icons.person_search_rounded, title: 'No one found', text: 'Try another name, ID or number, or another department'),
                      ]),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                      sliver: SliverList.builder(
                        itemCount: shown.length,
                        itemBuilder: (context, i) => Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: ColleagueCard(colleague: shown[i], onTap: () => _details(shown[i]), onCall: shown[i].phone == null ? null : () => _call(shown[i])),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.initials, this.size = 56});
  final String initials;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: const BoxDecoration(color: AppColors.accentSoft, shape: BoxShape.circle),
        child: Text(initials, style: TextStyle(fontSize: size * 0.34, fontWeight: FontWeight.w700, color: AppColors.accentStrong)),
      );
}

/// One colleague: initials, name (ID), role and number, with a call button.
class ColleagueCard extends StatelessWidget {
  const ColleagueCard({super.key, required this.colleague, this.onTap, this.onCall});
  final Colleague colleague;
  final VoidCallback? onTap;
  final VoidCallback? onCall;

  @override
  Widget build(BuildContext context) {
    final c = colleague;
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Ink(
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), boxShadow: softShadow),
          padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
          child: Row(children: [
            _Avatar(initials: c.initials),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text.rich(
                  TextSpan(children: [
                    TextSpan(text: c.name, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                    TextSpan(text: ' (${c.code})', style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                    if (c.isSelf) const TextSpan(text: '  You', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.accent)),
                  ]),
                ),
                if (c.designation != null) ...[
                  const SizedBox(height: 2),
                  Text(c.designation!, style: const TextStyle(color: AppColors.inkSoft)),
                ],
                const SizedBox(height: 2),
                Text(c.phone ?? 'No number', style: TextStyle(color: c.phone == null ? AppColors.inkMuted : AppColors.inkSoft, fontStyle: c.phone == null ? FontStyle.italic : null)),
              ]),
            ),
            IconButton(
              tooltip: c.phone == null ? 'No number' : 'Call ${c.name}',
              onPressed: onCall,
              icon: Icon(Icons.call_rounded, color: onCall == null ? AppColors.line : AppColors.inkSoft, size: 26),
            ),
          ]),
        ),
      ),
    );
  }
}

class _ColleagueSheet extends StatelessWidget {
  const _ColleagueSheet({required this.colleague, this.onCall, this.onText, this.onEmail});
  final Colleague colleague;
  final VoidCallback? onCall;
  final VoidCallback? onText;
  final VoidCallback? onEmail;

  @override
  Widget build(BuildContext context) {
    final c = colleague;
    Widget action(String icon, IconData fallback, String label, VoidCallback? onPressed) => Expanded(
          child: Column(children: [
            Opacity(
              opacity: onPressed == null ? 0.4 : 1,
              child: Material(
                color: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: hrLine)),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: ValueKey('directory-${label.toLowerCase()}'),
                  onTap: onPressed,
                  child: Padding(padding: const EdgeInsets.all(12), child: AppIcon(icon, fallback: fallback, size: 34)),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(label, style: TextStyle(fontSize: 12.5, color: onPressed == null ? AppColors.inkMuted : AppColors.inkSoft)),
          ]),
        );
    final facts = [
      ('Employee ID', c.code),
      if (c.designation != null) ('Designation', c.designation!),
      if (c.department != null) ('Department', c.department!),
      if (c.office != null) ('Office', c.office!),
      if (c.phone != null) ('Phone', c.phone!),
      if (c.email != null) ('E-mail', c.email!),
      if (c.supervisor != null) ('Reports to', c.supervisor!),
    ];
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(child: _Avatar(initials: c.initials, size: 72)),
            const SizedBox(height: 12),
            Text(c.name, textAlign: TextAlign.center, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
            if (c.designation != null) Text(c.designation!, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.inkMuted)),
            const SizedBox(height: 18),
            Row(children: [action('Phone', Icons.call_rounded, 'Call', onCall), action('Message', Icons.sms_outlined, 'Message', onText), action('Email', Icons.mail_outline_rounded, 'E-mail', onEmail)]),
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              decoration: BoxDecoration(color: AppColors.canvas, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
              child: Column(children: [
                for (final (i, (label, value)) in facts.indexed) ...[
                  if (i > 0) const Divider(),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      SizedBox(width: 110, child: Text(label, style: const TextStyle(color: AppColors.inkMuted))),
                      Expanded(child: SelectableText(value, style: const TextStyle(fontWeight: FontWeight.w500, color: AppColors.ink))),
                    ]),
                  ),
                ],
              ]),
            ),
          ],
        ),
      ),
    );
  }
}
