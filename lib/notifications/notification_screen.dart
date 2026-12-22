import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../approvals/approval_api.dart';
import '../approvals/approval_details_screen.dart';
import '../approvals/approval_screen.dart';
import '../approvals/approval_sources.dart';
import '../auth/auth_service.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../hr/notice_screen.dart';
import '../sales/quotation_screen.dart' show QuotationHeader, QuotationProblem;
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'notification_api.dart';

/// Notifications: All, Approvals, Stock and System. A tap marks a notification read; anything
/// waiting for this login's approval opens straight on that document (Multi Layer Approval's
/// details, with Approve and Reject), a notice the Notice Board.
class NotificationScreen extends StatefulWidget {
  const NotificationScreen({super.key, required this.auth, this.openKey});
  final AuthService auth;

  /// A tapped push's key (`n:id` or `a:user:source:document:stage`): that one
  /// opens as soon as the page has loaded.
  final String? openKey;

  static Future<void> open(BuildContext context, AuthService auth, {String? openKey}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => NotificationScreen(auth: auth, openKey: openKey)));

  @override
  State<NotificationScreen> createState() => _NotificationScreenState();
}

class _NotificationScreenState extends State<NotificationScreen> {
  late final _api = NotificationApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name);
  static const _tabs = [('all', 'All'), ('approvals', 'Approvals'), ('stock', 'Stock'), ('system', 'System')];
  var _tab = 'all';
  NotificationFeed? _feed;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  late final _approvals = ApprovalApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name);
  late String? _openKey = widget.openKey;

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final feed = await _api.load();
      if (!mounted) return;
      setState(() => _feed = feed);
      _openPushed(feed);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  /// The tapped push's notification, once.
  void _openPushed(NotificationFeed feed) {
    final key = _openKey;
    if (key == null) return;
    _openKey = null;
    final parts = key.split(':');
    final id = switch (parts.first) {
      'n' when parts.length == 2 => parts[1],
      'a' when parts.length >= 4 => 'approval:${parts[2]}:${parts[3]}',
      'notice' when parts.length >= 3 => 'notice:${parts[2]}',
      _ => null,
    };
    final n = feed.items.where((n) => n.id == id).firstOrNull;
    if (n != null) WidgetsBinding.instance.addPostFrameCallback((_) => _open(n));
  }

  /// The waiting document a stored "… to approve" notification is about, read fresh (it may have
  /// been decided since). A logo shows while it is looked up.
  Future<ApprovalItem?> _waitingFor(AppNotification n) async {
    final source = approvalSources.where((s) => s.id == approvalSourceOf(n)).firstOrNull;
    if (source == null) return null;
    final inbox = feedApprovals(source.id);
    if (inbox.isNotEmpty) return approvalFor(n, inbox);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(canPop: false, child: Center(child: SizedBox(width: 56, height: 56, child: LogoLoader()))),
    );
    try {
      return approvalFor(n, await _approvals.list(ApprovalView.private, only: source));
    } catch (_) {
      return null;
    } finally {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
    }
  }

  /// The inbox documents of [source] already on the page.
  List<ApprovalItem> feedApprovals(String source) => [
        for (final n in _feed?.items ?? const <AppNotification>[])
          if (n.approval case final a? when a.source.id == source) a,
      ];

  /// Opens [item] with Approve and Reject; after a decision the page and the bell count again.
  Future<void> _decide(ApprovalItem item) async {
    final done = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => ApprovalDetailsScreen(api: _approvals, item: item, title: approvalTitle(item.source))));
    if (!mounted) return;
    if (done != null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(done)));
      NotificationApi.changed.value++;
    }
    await _load();
  }

  Future<void> _open(AppNotification n) async {
    if (n.stored && !n.read) {
      await _api.markRead(n.id);
      _load();
    }
    if (!mounted) return;
    // Anything to approve opens on its document: one tap, then Approve.
    final item = n.approval ?? (approvalSourceOf(n) != null ? await _waitingFor(n) : null);
    if (!mounted) return;
    if (item != null) {
      await _decide(item);
    } else if (n.kind == 'approval') {
      await MultiLayerApprovalScreen.open(context, widget.auth);
      _load();
    } else if (approvalSourceOf(n) != null) {
      await showDialog<void>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(n.title),
          content: Text([if (n.body != null && n.body!.trim().isNotEmpty) n.body!.trim(), 'It is no longer waiting for you: it has been decided, or it is with someone else now.'].join('\n\n')),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(d);
                MultiLayerApprovalScreen.open(context, widget.auth);
              },
              child: const Text('Multi Layer Approval'),
            ),
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Close')),
          ],
        ),
      );
    } else if (n.kind == 'notice') {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => NoticeScreen(notice: n.notice!)));
    } else {
      await showDialog<void>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(n.title),
          content: n.body == null || n.body!.trim().isEmpty ? null : Text(n.body!),
          actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Close'))],
        ),
      );
    }
  }

  Future<void> _markAll() async {
    await _api.markRead();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final feed = _feed;
    final shown = [for (final n in feed?.items ?? const <AppNotification>[]) if (_tab == 'all' || n.tab == _tab) n];
    final unread = feed?.unread ?? 0;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              QuotationHeader(
                title: 'Notifications',
                trailing: unread > 0 ? TextButton(onPressed: _markAll, child: const Text('Mark all read')) : null,
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.5), border: const Border(bottom: BorderSide(color: Colors.white))),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    for (final (id, label) in _tabs) ...[
                      _Chip(
                        label: label,
                        count: feed == null ? 0 : feed.items.where((n) => (id == 'all' || n.tab == id) && !n.read).length,
                        selected: _tab == id,
                        onTap: () => setState(() => _tab = id),
                      ),
                      const SizedBox(width: 10),
                    ],
                  ]),
                ),
              ),
              Expanded(
                child: feed == null && _error == null
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _load,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(16, 14, 16, 32 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
                            if (feed != null && shown.isEmpty) const _Empty(),
                            for (final n in shown) ...[_Tile(n: n, onTap: () => _open(n)), const SizedBox(height: 10)],
                          ],
                        ),
                      ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.count, required this.selected, required this.onTap});
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: selected ? const Color(0xFFDCE6FB) : Colors.white,
        shape: StadiumBorder(side: BorderSide(color: selected ? const Color(0xFF93A9E8) : AppColors.line)),
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(label, style: TextStyle(fontSize: 16, fontWeight: selected ? FontWeight.w600 : FontWeight.w500, color: selected ? AppColors.accent : AppColors.inkSoft)),
              if (count > 0) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                  decoration: BoxDecoration(color: AppColors.danger, borderRadius: BorderRadius.circular(10)),
                  child: Text('$count', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.white)),
                ),
              ],
            ]),
          ),
        ),
      );
}

class _Tile extends StatelessWidget {
  const _Tile({required this.n, required this.onTap});
  final AppNotification n;
  final VoidCallback onTap;

  static (IconData, Color) _look(String kind) => switch (kind) {
        'approval' => (Icons.fact_check_rounded, const Color(0xFF6D3FE0)),
        'leave' => (Icons.beach_access_rounded, const Color(0xFF0EA5E9)),
        'movement' => (Icons.directions_walk_rounded, const Color(0xFF14B8A6)),
        'attendance' => (Icons.fingerprint_rounded, const Color(0xFF3B82F6)),
        'payslip' => (Icons.receipt_long_rounded, const Color(0xFF16A34A)),
        'calendar' => (Icons.event_rounded, const Color(0xFFF59E0B)),
        'notice' => (Icons.campaign_rounded, const Color(0xFFEF4444)),
        _ => (Icons.notifications_rounded, AppColors.accent),
      };

  static String _ago(DateTime at) {
    final d = DateTime.now().difference(at);
    if (d.inMinutes < 1) return 'now';
    if (d.inHours < 1) return '${d.inMinutes}m ago';
    if (d.inDays < 1) return '${d.inHours}h ago';
    if (d.inDays < 7) return '${d.inDays}d ago';
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${m[at.month - 1]} ${at.day.toString().padLeft(2, '0')}, ${at.year}';
  }

  @override
  Widget build(BuildContext context) {
    final (icon, color) = _look(n.kind);
    return Material(
      color: n.read ? Colors.white.withValues(alpha: 0.75) : Colors.white,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(width: 42, height: 42, decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(14)), child: Icon(icon, color: color)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: Text(n.title, style: TextStyle(fontSize: 15, fontWeight: n.read ? FontWeight.w500 : FontWeight.w700, color: AppColors.ink))),
                  const SizedBox(width: 8),
                  Text(_ago(n.at), style: const TextStyle(fontSize: 12, color: AppColors.inkMuted)),
                ]),
                if (n.body != null && n.body!.trim().isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(n.body!.trim(), maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, height: 1.35, color: AppColors.inkSoft)),
                ],
              ]),
            ),
            if (!n.read) Container(margin: const EdgeInsets.only(left: 8, top: 6), width: 9, height: 9, decoration: const BoxDecoration(color: AppColors.accent, shape: BoxShape.circle)),
          ]),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 60),
        child: Column(children: [
          Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFFB57BFF), Color(0xFF7B3FE4)], begin: Alignment.topLeft, end: Alignment.bottomRight), borderRadius: BorderRadius.circular(24)),
            child: const Icon(Icons.inbox_rounded, color: Colors.white, size: 40),
          ),
          const SizedBox(height: 18),
          const Text('You are all caught up', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: AppColors.ink)),
          const SizedBox(height: 8),
          const Text('Approvals, stock alerts and system messages will appear here.', textAlign: TextAlign.center, style: TextStyle(fontSize: 14.5, color: AppColors.inkSoft)),
        ]),
      );
}
