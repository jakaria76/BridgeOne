import 'package:flutter/material.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../hr/leave_screen.dart' show HrProblem, leaveDate;
import 'approval_api.dart';
import 'approval_engine.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';

BoxDecoration _glass([double radius = 20]) => BoxDecoration(
  borderRadius: BorderRadius.circular(radius),
  gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFF9FAFE), Color(0xFFE9EEFA)]),
  border: Border.all(color: Colors.white.withValues(alpha: 0.9)),
  boxShadow: const [BoxShadow(color: Color(0x1A1E1B4B), blurRadius: 10, offset: Offset(0, 4))],
);

const _gradient = LinearGradient(colors: [Color(0xFF3B4FD8), Color(0xFF6D3FE0)]);

/// Approvals › Multi-layer approvals. Private lists what waits for this login's decision; Public
/// lists everything the login's approval layers hold. Leave, movement, attendance and outlet
/// setup are approved or rejected here; the rest open in the ERP.
class MultiLayerApprovalScreen extends StatefulWidget {
  const MultiLayerApprovalScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => MultiLayerApprovalScreen(auth: auth)));

  @override
  State<MultiLayerApprovalScreen> createState() => _MultiLayerApprovalScreenState();
}

class _MultiLayerApprovalScreenState extends State<MultiLayerApprovalScreen> {
  late final _api = ApprovalApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name);
  ApprovalView _view = ApprovalView.private;
  List<ApprovalItem>? _items;
  String? _error;
  bool _loading = false;
  int _ticket = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ticket = ++_ticket;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await _api.list(_view);
      if (!mounted || ticket != _ticket) return;
      setState(() => _items = items);
    } on ApprovalException catch (e) {
      if (!mounted || ticket != _ticket) return;
      setState(() => _error = e.message);
    } catch (_) {
      if (!mounted || ticket != _ticket) return;
      setState(() => _error = 'Could not load approvals. Check your connection.');
    } finally {
      if (mounted && ticket == _ticket) setState(() => _loading = false);
    }
  }

  void _switch(ApprovalView v) {
    if (v == _view) return;
    setState(() {
      _view = v;
      _items = null;
    });
    _load();
  }

  Future<void> _openItem(ApprovalItem item) async {
    final done = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.canvas,
      builder: (_) => ApprovalSheet(api: _api, item: item),
    );
    if (done == null || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(done)));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final groups = <String, List<ApprovalItem>>{};
    for (final i in items ?? const <ApprovalItem>[]) {
      (groups[i.source.module] ??= []).add(i);
    }
    return Scaffold(
      body: SoftBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Container(
                color: Colors.white.withValues(alpha: 0.5),
                padding: const EdgeInsets.all(8),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Back',
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink),
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Multi Layer Approval',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 19, fontWeight: FontWeight.w500, color: AppColors.ink),
                      ),
                    ),
                    _ViewToggle(view: _view, onChanged: _switch),
                    const SizedBox(width: 6),
                  ],
                ),
              ),
              if (_loading) const LinearProgressIndicator(minHeight: 2),
              Expanded(
                child: items == null && _error == null
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _load,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(16, 16, 16, 32 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) HrProblem(text: _error!, onRetry: _load),
                            if (items != null && items.isEmpty) _Empty(view: _view),
                            if (items != null && items.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 10, left: 4),
                                child: Text('${items.length} ${items.length == 1 ? 'document' : 'documents'} ${_view == ApprovalView.private ? 'waiting for you' : 'pending in your layers'}', style: const TextStyle(color: AppColors.inkMuted, fontSize: 13.5)),
                              ),
                            for (final g in groups.entries) ...[
                              Padding(
                                padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
                                child: Text(
                                  g.key,
                                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.inkSoft),
                                ),
                              ),
                              for (final i in g.value)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: ApprovalCard(item: i, public: _view == ApprovalView.public, onTap: () => _openItem(i)),
                                ),
                            ],
                          ],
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

class _ViewToggle extends StatelessWidget {
  const _ViewToggle({required this.view, required this.onChanged});
  final ApprovalView view;
  final ValueChanged<ApprovalView> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget pill(ApprovalView v, String label) {
      final on = v == view;
      return Semantics(
        button: true,
        selected: on,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => onChanged(v),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), gradient: on ? _gradient : null),
            child: Text(
              label,
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: on ? Colors.white : AppColors.inkSoft),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [pill(ApprovalView.private, 'Private'), pill(ApprovalView.public, 'Public')]),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.view});
  final ApprovalView view;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 12),
    child: Column(
      children: [
        Container(
          width: 74,
          height: 74,
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(22), gradient: _gradient),
          child: const Icon(Icons.verified_outlined, size: 36, color: Colors.white),
        ),
        const SizedBox(height: 14),
        Text(
          view == ApprovalView.private ? 'No approvals assigned to you' : 'Nothing pending in your layers',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.ink),
        ),
        const SizedBox(height: 6),
        Text(
          view == ApprovalView.private ? 'Documents that reach your approval layer will be listed here. Switch to Public to see what the whole layer is holding.' : 'Documents waiting in the approval layers you belong to will be listed here.',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 14, color: AppColors.inkMuted, height: 1.4),
        ),
      ],
    ),
  );
}

/// A pending document: reference, category, date, stage, and who it waits for.
class ApprovalCard extends StatelessWidget {
  const ApprovalCard({super.key, required this.item, required this.public, this.onTap});
  final ApprovalItem item;
  final bool public;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final i = item;
    final tone = i.canDecide ? AppColors.accent : AppColors.inkMuted;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          decoration: _glass(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      i.reference,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: tone.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
                    child: Text(
                      i.canDecide ? 'Your turn' : (i.source.decidable && !i.myTurn ? 'Waiting' : 'In ERP'),
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: tone),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text('${i.source.label} · ${leaveDate(i.createdAt.toLocal())}${i.amount == null ? '' : ' · ${taka(i.amount!)}'}', style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
              if (i.stageText != null) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(Icons.layers_outlined, size: 16, color: AppColors.violet),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(i.stageText!, style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
                    ),
                  ],
                ),
              ],
              if (public && i.waitingNames.isNotEmpty) ...[const SizedBox(height: 4), Text('Waiting for ${i.waitingNames.join(', ')}', style: const TextStyle(fontSize: 13, color: AppColors.inkMuted))],
            ],
          ),
        ),
      ),
    );
  }
}

/// The document's stages, and Approve / Reject with remarks when the app can decide it.
class ApprovalSheet extends StatefulWidget {
  const ApprovalSheet({super.key, required this.api, required this.item});
  final ApprovalApi api;
  final ApprovalItem item;

  @override
  State<ApprovalSheet> createState() => _ApprovalSheetState();
}

class _ApprovalSheetState extends State<ApprovalSheet> {
  final _remarks = TextEditingController();
  List<TrailStage>? _trail;
  String? _error, _remarksError;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    widget.api
        .trail(widget.item)
        .then(
          (t) {
            if (mounted) setState(() => _trail = t);
          },
          onError: (Object e) {
            if (mounted) setState(() => _trail = const []);
          },
        );
  }

  @override
  void dispose() {
    _remarks.dispose();
    super.dispose();
  }

  Future<void> _decide(bool approve) async {
    if (!approve && _remarks.text.trim().isEmpty) {
      setState(() => _remarksError = 'Give a reason for the rejection.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _remarksError = null;
    });
    try {
      final done = await widget.api.decide(widget.item, approve: approve, comment: _remarks.text);
      if (mounted) Navigator.of(context).pop(done);
    } on ApprovalException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not save. Check your connection and try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final i = widget.item;
    final trail = _trail;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom + MediaQuery.paddingOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                i.reference,
                style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: AppColors.ink),
              ),
              const SizedBox(height: 2),
              Text('${i.source.module} › ${i.source.label} · ${leaveDate(i.createdAt.toLocal())}${i.amount == null ? '' : ' · ${taka(i.amount!)}'}', style: const TextStyle(color: AppColors.inkMuted)),
              const SizedBox(height: 16),
              const Text(
                'Approval stages',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.inkSoft),
              ),
              const SizedBox(height: 8),
              if (trail == null)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Center(child: LogoLoader()),
                )
              else if (trail.isEmpty)
                const Text('No approval pipeline: anyone with Approve on this page decides it.', style: TextStyle(color: AppColors.inkMuted))
              else
                for (final s in trail) _StageTile(stage: s, current: s.stageNo == i.stage.stageNo),
              const SizedBox(height: 14),
              if (_error != null) HrProblem(text: _error!),
              if (i.canDecide) ...[
                TextField(
                  key: const Key('approval-remarks'),
                  controller: _remarks,
                  minLines: 2,
                  maxLines: 4,
                  maxLength: 500,
                  enabled: !_busy,
                  onChanged: (_) {
                    if (_remarksError != null) setState(() => _remarksError = null);
                  },
                  decoration: InputDecoration(
                    labelText: 'Remarks (required to reject)',
                    errorText: _remarksError,
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('approval-reject'),
                        onPressed: _busy ? null : () => _decide(false),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(50),
                          foregroundColor: AppColors.danger,
                          side: const BorderSide(color: AppColors.danger),
                        ),
                        icon: const Icon(Icons.close_rounded),
                        label: const Text('Reject'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        key: const Key('approval-approve'),
                        onPressed: _busy ? null : () => _decide(true),
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50), backgroundColor: AppColors.success),
                        icon: _busy ? const SizedBox.square(dimension: 18, child: LogoLoader(color: Colors.white)) : const Icon(Icons.check_rounded),
                        label: const Text('Approve'),
                      ),
                    ),
                  ],
                ),
              ] else
                HrProblem(
                  text: !i.source.decidable
                      ? 'Approve this in the ERP: ${i.source.module} › ${i.source.label}.'
                      : i.waitingNames.isEmpty
                      ? 'It is not your turn on this document.'
                      : 'It is waiting for ${i.waitingNames.join(', ')}, not you.',
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StageTile extends StatelessWidget {
  const _StageTile({required this.stage, required this.current});
  final TrailStage stage;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final s = stage;
    final (color, icon) = switch (s.status) {
      'APPROVED' => (AppColors.success, Icons.check_circle_rounded),
      'REJECTED' => (AppColors.danger, Icons.cancel_rounded),
      'SKIPPED' => (AppColors.inkMuted, Icons.remove_circle_outline),
      _ => (current ? AppColors.accent : AppColors.inkMuted, current ? Icons.radio_button_checked : Icons.radio_button_unchecked),
    };
    final rule = s.approvalOrder == 'SEQUENTIAL' ? 'in order' : (s.requiredCount > 1 ? 'any ${s.requiredCount}' : 'any one');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: current ? 0.95 : 0.7),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: current ? AppColors.accent.withValues(alpha: 0.35) : AppColors.line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Stage ${s.stageNo}: ${s.name}',
                  style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.ink),
                ),
                if (s.approverNames.isNotEmpty) Text('${s.approverNames.join(', ')} ($rule)', style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                if (s.approvedNames.isNotEmpty) Text('Approved by ${s.approvedNames.join(', ')}', style: const TextStyle(fontSize: 13, color: AppColors.success)),
                if (s.comment != null && s.comment!.isNotEmpty)
                  Text(
                    '“${s.comment}”',
                    style: const TextStyle(fontSize: 13, fontStyle: FontStyle.italic, color: AppColors.inkSoft),
                  ),
              ],
            ),
          ),
          Text(
            s.status[0] + s.status.substring(1).toLowerCase(),
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
          ),
        ],
      ),
    );
  }
}
