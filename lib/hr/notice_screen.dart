import 'package:flutter/material.dart';

import '../auth/auth_service.dart';
import '../core/theme.dart';
import 'leave_screen.dart' show HrEmpty, HrProblem, leaveDate;
import 'notice_api.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'hr_style.dart';

const _short = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

Color _priorityColor(String p) => switch (p) {
      'Urgent' => AppColors.danger,
      'Important' => AppColors.warning,
      _ => AppColors.accent,
    };

/// HR › Notice Board: HR's notices for the employee's office, as the ERP publishes them.
class NoticeBoardScreen extends StatefulWidget {
  const NoticeBoardScreen({super.key, required this.auth, this.now});
  final AuthService auth;
  final DateTime? now;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => NoticeBoardScreen(auth: auth)));

  @override
  State<NoticeBoardScreen> createState() => _NoticeBoardScreenState();
}

class _NoticeBoardScreenState extends State<NoticeBoardScreen> {
  late final _api = NoticeApi(widget.auth.db, userId: widget.auth.user!.id, now: widget.now);
  NoticeBoard? _data;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _api.load();
      if (mounted) setState(() => _data = data);
    } on NoticeException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _open(Notice n) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => NoticeScreen(notice: n)));

  @override
  Widget build(BuildContext context) {
    final data = _data;
    Widget section(String title) => Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
          child: Text(title, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, letterSpacing: 0.6, color: AppColors.inkMuted)),
        );
    return Scaffold(
      backgroundColor: hrCanvas,
      appBar: AppBar(
        backgroundColor: Colors.white, surfaceTintColor: Colors.transparent, toolbarHeight: 66, titleSpacing: 2, shape: const Border(bottom: BorderSide(color: hrLine)), titleTextStyle: hrTitleStyle,title: const Text('Notice Board')),
      body: SafeArea(
        top: false,
        child: data == null && _loading
            ? const Center(child: LogoLoader())
            : LogoRefresh(
                onRefresh: _load,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                  children: [
                    if (_error != null) HrProblem(text: _error!, onRetry: _load),
                    if (data != null && !data.linked) const HrProblem(text: "This login isn't linked to an employee in the ERP, so there are no notices to show. Ask HR to link it."),
                    if (data != null && data.linked && data.current.isEmpty && data.earlier.isEmpty)
                      const HrEmpty(icon: Icons.campaign_outlined, title: 'No notices', text: 'Notices HR publishes for your office appear here'),
                    if (data != null && data.current.isNotEmpty) ...[
                      if (data.earlier.isNotEmpty) section('CURRENT'),
                      for (final (i, n) in data.current.indexed) FadeIn(delay: Duration(milliseconds: 30 * (i < 8 ? i : 8)), child: NoticeTile(notice: n, onTap: () => _open(n))),
                    ],
                    if (data != null && data.earlier.isNotEmpty) ...[
                      section('EARLIER'),
                      for (final n in data.earlier) NoticeTile(notice: n, onTap: () => _open(n)),
                    ],
                  ],
                ),
              ),
      ),
    );
  }
}

/// One notice in the list: its publish date, title and priority.
class NoticeTile extends StatelessWidget {
  const NoticeTile({super.key, required this.notice, this.onTap});
  final Notice notice;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final n = notice;
    final d = n.publishedOn;
    final color = _priorityColor(n.priority);
    return Opacity(
      opacity: n.current ? 1 : 0.7,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(children: [
            Container(
              width: 64,
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(18)),
              child: d == null
                  ? const Icon(Icons.campaign_outlined, color: AppColors.accentStrong)
                  : Column(children: [
                      Text('${_short[d.month - 1]} ${d.day}', style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.accentStrong, fontSize: 13.5)),
                      Text('${d.year}', style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.accentStrong, fontSize: 12.5)),
                    ]),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(n.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink)),
                if (n.priority != 'Normal' || n.message.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Row(children: [
                    if (n.priority != 'Normal') ...[
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                        child: Text(n.priority, style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w700)),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Expanded(child: Text(n.message.replaceAll(RegExp(r'\s+'), ' '), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.inkMuted, fontSize: 13))),
                  ]),
                ],
              ]),
            ),
            const Icon(Icons.chevron_right_rounded, color: AppColors.inkMuted),
          ]),
        ),
      ),
    );
  }
}

/// A notice in full.
class NoticeScreen extends StatelessWidget {
  const NoticeScreen({super.key, required this.notice});
  final Notice notice;

  @override
  Widget build(BuildContext context) {
    final n = notice;
    final color = _priorityColor(n.priority);
    final facts = [
      if (n.publishedOn != null) ('Published', leaveDate(n.publishedOn!)),
      ('Until', n.expiresOn == null ? 'Further notice' : leaveDate(n.expiresOn!)),
      ('For', n.office ?? 'All offices'),
      if (n.postedBy != null) ('From', n.postedBy!),
    ];
    return Scaffold(
      backgroundColor: hrCanvas,
      appBar: AppBar(
        backgroundColor: Colors.white, surfaceTintColor: Colors.transparent, toolbarHeight: 66, titleSpacing: 2, shape: const Border(bottom: BorderSide(color: hrLine)), titleTextStyle: hrTitleStyle,title: const Text('Notice')),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
              decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(20), boxShadow: softShadow),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(spacing: 8, children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                      child: Text(n.priority, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12.5)),
                    ),
                    if (!n.current)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(color: AppColors.control, borderRadius: BorderRadius.circular(12)),
                        child: const Text('Expired', style: TextStyle(color: AppColors.inkMuted, fontWeight: FontWeight.w700, fontSize: 12.5)),
                      ),
                  ]),
                  const SizedBox(height: 12),
                  SelectableText(n.title, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.25)),
                  const SizedBox(height: 14),
                  for (final (label, value) in facts)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        SizedBox(width: 80, child: Text(label, style: const TextStyle(color: AppColors.inkMuted))),
                        Expanded(child: Text(value, style: const TextStyle(color: AppColors.inkSoft, fontWeight: FontWeight.w500))),
                      ]),
                    ),
                  const SizedBox(height: 10),
                  const Divider(),
                  const SizedBox(height: 14),
                  SelectableText(n.message.isEmpty ? 'No message.' : n.message, style: const TextStyle(fontSize: 15.5, height: 1.55, color: AppColors.ink)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
