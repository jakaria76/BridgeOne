import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../core/cloudinary.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../hr/leave_screen.dart' show HrProblem;
import '../hr/registration_screen.dart' show PlaceMap;
import '../profile/profile_photo.dart' show ProfilePhotos;
import '../widgets/animated_logo.dart';
import 'approval_api.dart';
import 'approval_details.dart';
import 'approval_engine.dart';

const _amber = Color(0xFFB45309);

/// "In Sequence" or "Any One", as the stage asks for its approvers.
String? approvalOrderText(String? order) => switch (order) {
  null => null,
  'SEQUENTIAL' => 'In Sequence',
  _ => 'Any One',
};

/// The ERP's timestamps on the Dhaka clock.
DateTime dhaka(DateTime at) => at.toUtc().add(const Duration(hours: 6));

/// A pending document in full, with Review, Approve and Reject when it is this login's to decide.
/// Pops with what happened once it is decided.
class ApprovalDetailsScreen extends StatefulWidget {
  const ApprovalDetailsScreen({super.key, required this.api, required this.item, required this.title});
  final ApprovalApi api;
  final ApprovalItem item;
  final String title;

  @override
  State<ApprovalDetailsScreen> createState() => _ApprovalDetailsScreenState();
}

enum _Act { review, approve, reject }

class _ApprovalDetailsScreenState extends State<ApprovalDetailsScreen> {
  ApprovalDetails? _details;
  List<TrailStage> _trail = const [];
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final details = widget.api.details(widget.item), trail = widget.api.trail(widget.item);
      await Future.wait([details, trail]);
      final d = await details, t = await trail;
      if (!mounted) return;
      setState(() {
        _details = d;
        _trail = t;
      });
    } on ApprovalException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load the document. Check your connection.');
    }
  }

  Future<void> _act(_Act act) async {
    final remarks = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.surface,
      builder: (_) => _RemarksSheet(act: act, reference: widget.item.reference),
    );
    if (remarks == null || !mounted) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      if (act == _Act.review) {
        final done = await widget.api.review(widget.item, remarks);
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(done)));
      } else {
        final done = await widget.api.decide(widget.item, approve: act == _Act.approve, comment: remarks);
        if (mounted) Navigator.of(context).pop(done);
        return;
      }
    } on ApprovalException catch (e) {
      _toast(messenger, e.message);
    } catch (_) {
      _toast(messenger, 'Could not save. Check your connection, then reload the list before trying again.');
    }
    if (mounted) setState(() => _busy = false);
  }

  void _toast(ScaffoldMessengerState messenger, String text) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), backgroundColor: AppColors.danger));

  @override
  Widget build(BuildContext context) {
    final i = widget.item, d = _details;
    return Scaffold(
      body: SoftBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 14, 8),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Back',
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '${widget.title} Details',
                          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w500, color: AppColors.ink),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    const _Pill(text: 'Pending', color: _amber, dot: true),
                  ],
                ),
              ),
              Expanded(
                child: _error != null
                    ? ListView(
                        padding: const EdgeInsets.all(16),
                        children: [HrProblem(text: _error!, onRetry: _load)],
                      )
                    : d == null
                    ? const Center(child: LogoLoader())
                    : ListView(padding: const EdgeInsets.fromLTRB(16, 6, 16, 24), children: _body(i, d)),
              ),
              if (d != null) _bar(i),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _body(ApprovalItem i, ApprovalDetails d) {
    final order = approvalOrderText(i.stage.approvalOrder);
    final pair = d.fields.length > 1 ? 2 : 0;
    final people = _people();
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(6, 2, 6, 14),
        child: Text(
          i.reference,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.inkSoft),
        ),
      ),
      if (d.createdBy != null) _Card(child: _Value(label: 'Created By', value: d.createdBy!, big: true)),
      _Card(
        child: _Pair(
          _Value(label: 'Create Date', value: dayMonthYear(dhaka(d.createdAt))),
          order == null ? null : _Value(label: 'Approved Order', value: order),
        ),
      ),
      if (d.fields.isNotEmpty)
        _Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (pair == 2) _Pair(_Value(label: d.fields[0].label, value: d.fields[0].value), _Value(label: d.fields[1].label, value: d.fields[1].value)),
              for (final (n, f) in d.fields.skip(pair).indexed)
                Padding(
                  padding: EdgeInsets.only(top: n == 0 && pair == 0 ? 0 : 14),
                  child: _Value(label: f.label, value: f.value),
                ),
            ],
          ),
        ),
      if (d.amounts.isNotEmpty)
        _Card(
          child: _Pair(
            _Value(label: d.amounts[0].label, value: d.amounts[0].value),
            d.amounts.length < 2 ? null : _Value(label: d.amounts[1].label, value: d.amounts[1].value),
          ),
        ),
      if (d.place case final p?)
        _Card(
          child: PlaceMap(point: LatLng(p.latitude, p.longitude), radiusM: p.radiusM),
        ),
      if (d.lines.isNotEmpty) _Card(title: d.linesTitle, child: _lines(d)),
      _Card(
        title: 'Approval User List',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (people.isEmpty) const Text('No approval stages: anyone with Approve on this page decides it.', style: TextStyle(color: AppColors.inkMuted)),
            for (final (n, p) in people.indexed) Padding(padding: EdgeInsets.only(top: n == 0 ? 0 : 16), child: p),
          ],
        ),
      ),
      if (d.files.isNotEmpty)
        _Card(
          title: 'Attachment',
          child: Column(children: [for (final f in d.files) _FileView(file: f)]),
        ),
    ];
  }

  Widget _lines(ApprovalDetails d) {
    final hasAmounts = d.lines.any((l) => l.amount != null);
    const strong = TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (n, l) in d.lines.indexed)
          Padding(
            padding: EdgeInsets.only(top: n == 0 ? 0 : 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l.title,
                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500, color: AppColors.ink),
                ),
                if (l.sub != null && l.sub!.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(l.sub!, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                  ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Expanded(
                      child: Text(l.label ?? '', style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                    ),
                    if (l.amount != null) Text(taka(l.amount!), style: strong),
                  ],
                ),
              ],
            ),
          ),
        if (hasAmounts) ...[
          const Divider(height: 28),
          Row(
            children: [
              const Expanded(child: Text('Total', style: strong)),
              if (d.isJournal)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('Debit: ${taka(d.totalOf('Debit'))}', style: strong),
                    Text('Credit: ${taka(d.totalOf('Credit'))}', style: strong),
                  ],
                )
              else
                Text(taka(d.total), style: strong),
            ],
          ),
        ],
      ],
    );
  }

  /// Everyone on the trail in the order they approve, with where each stands.
  List<Widget> _people() {
    final current = _trail.where((s) => s.status == 'PENDING').firstOrNull;
    // Whose turn it is in the current stage; everyone after is upcoming.
    bool upcoming(TrailStage s, String name) => s != current || (s.approvalOrder == 'SEQUENTIAL' && name != s.approverNames.where((n) => !s.approvedNames.contains(n)).firstOrNull);
    return [
      for (final s in _trail) ...[
        for (final name in {...s.approverNames, ...s.approvedNames})
          _Person(
            name: name,
            stage: 'Stage ${s.stageNo}: ${s.name}',
            at: s.approvedNames.contains(name) || s.status == 'REJECTED' ? s.actedAt : null,
            status: s.approvedNames.contains(name)
                ? 'Approved'
                : switch (s.status) {
                    'APPROVED' => 'Not needed',
                    'REJECTED' => 'Rejected',
                    'SKIPPED' => 'Skipped',
                    _ => upcoming(s, name) ? 'Upcoming' : 'Pending',
                  },
            comment: s.approvedNames.contains(name) || s.status == 'REJECTED' ? s.comment : null,
          ),
        if (s.approverNames.isEmpty && s.approvedNames.isEmpty) _Person(name: 'Anyone with Approve', stage: 'Stage ${s.stageNo}: ${s.name}', status: s.status == 'APPROVED' ? 'Approved' : s == current ? 'Pending' : 'Upcoming', at: s.actedAt),
      ],
    ];
  }

  Widget _bar(ApprovalItem i) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final note = !i.source.decidable
        ? 'Approve this in the ERP: ${i.source.module} › ${i.source.label}.'
        : i.waitingNames.isEmpty
        ? 'It is not your turn on this document.'
        : 'It is waiting for ${i.waitingNames.join(', ')}, not you.';
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + bottom),
      decoration: const BoxDecoration(
        color: Colors.white,
        boxShadow: [BoxShadow(color: Color(0x1A1E1B4B), blurRadius: 12, offset: Offset(0, -4))],
      ),
      child: !i.canDecide
          ? HrProblem(text: note)
          : _busy
          ? const SizedBox(height: 108, child: Center(child: LogoLoader()))
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: OutlinedButton(
                        key: const Key('approval-review'),
                        onPressed: () => _act(_Act.review),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(50),
                          backgroundColor: AppColors.canvas,
                          foregroundColor: AppColors.inkSoft,
                          side: const BorderSide(color: AppColors.line),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        child: const Text('Review'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 4,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          gradient: const LinearGradient(colors: [Color(0xFF2F55E8), Color(0xFF5B3DE8)]),
                        ),
                        child: FilledButton(
                          key: const Key('approval-approve'),
                          onPressed: () => _act(_Act.approve),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(50),
                            backgroundColor: Colors.transparent,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          child: const Text('Approve'),
                        ),
                      ),
                    ),
                  ],
                ),
                // The ERP has no reject for a purchase order.
                if (i.source.id != 'purchase-order') ...[
                  const SizedBox(height: 8),
                  OutlinedButton(
                    key: const Key('approval-reject'),
                    onPressed: () => _act(_Act.reject),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(50),
                      backgroundColor: AppColors.danger.withValues(alpha: 0.07),
                      foregroundColor: AppColors.danger,
                      side: BorderSide(color: AppColors.danger.withValues(alpha: 0.3)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    child: const Text('Reject'),
                  ),
                ],
              ],
            ),
    );
  }
}

/// Remarks before the decision: optional to approve, needed to reject or review.
class _RemarksSheet extends StatefulWidget {
  const _RemarksSheet({required this.act, required this.reference});
  final _Act act;
  final String reference;

  @override
  State<_RemarksSheet> createState() => _RemarksSheetState();
}

class _RemarksSheetState extends State<_RemarksSheet> {
  final _remarks = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _remarks.dispose();
    super.dispose();
  }

  void _done() {
    final text = _remarks.text.trim();
    if (text.isEmpty && widget.act != _Act.approve) {
      setState(() => _problem = widget.act == _Act.reject ? 'Give a reason for the rejection.' : 'Enter the review note.');
      return;
    }
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    final (title, hint, color) = switch (widget.act) {
      _Act.review => ('Review', 'Note to whoever made it (it stays pending)', AppColors.accent),
      _Act.approve => ('Approve', 'Remarks (optional)', AppColors.accent),
      _Act.reject => ('Reject', 'Reason', AppColors.danger),
    };
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom + MediaQuery.paddingOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$title ${widget.reference}?',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('approval-remarks'),
            controller: _remarks,
            minLines: 2,
            maxLines: 4,
            maxLength: 400,
            onChanged: (_) {
              if (_problem != null) setState(() => _problem = null);
            },
            decoration: InputDecoration(labelText: hint, errorText: _problem),
          ),
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('approval-confirm'),
            onPressed: _done,
            style: FilledButton.styleFrom(backgroundColor: color),
            child: Text(widget.act == _Act.review ? 'Send review' : title),
          ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child, this.title});
  final String? title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 10, offset: Offset(0, 4))],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Text(
              title!,
              style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600, color: AppColors.ink),
            ),
          ),
        child,
      ],
    ),
  );
}

class _Value extends StatelessWidget {
  const _Value({required this.label, required this.value, this.big = false});
  final String label;
  final String value;
  final bool big;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
      const SizedBox(height: 3),
      Text(
        value,
        style: TextStyle(fontSize: big ? 17 : 15, fontWeight: FontWeight.w500, color: AppColors.ink),
      ),
    ],
  );
}

/// Two values with a line between them.
class _Pair extends StatelessWidget {
  const _Pair(this.left, this.right);
  final Widget left;
  final Widget? right;

  @override
  Widget build(BuildContext context) => right == null
      ? left
      : IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: left),
              const VerticalDivider(width: 28, color: AppColors.line),
              Expanded(child: right!),
            ],
          ),
        );
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.color, this.dot = false});
  final String text;
  final Color color;
  final bool dot;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (dot) ...[Icon(Icons.circle, size: 8, color: color), const SizedBox(width: 6)],
        Text(
          text,
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color),
        ),
      ],
    ),
  );
}

class _Person extends StatelessWidget {
  const _Person({required this.name, required this.stage, required this.status, this.at, this.comment});
  final String name;
  final String stage;
  final String status;
  final DateTime? at;
  final String? comment;

  @override
  Widget build(BuildContext context) {
    const small = TextStyle(fontSize: 13, color: AppColors.inkMuted);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: AppColors.ink),
              ),
              const SizedBox(height: 2),
              Text(stage, style: small),
              if (at != null) Text(dayMonthYear(dhaka(at!)), style: small),
              if (comment != null && comment!.isNotEmpty) Text('“$comment”', style: small.copyWith(fontStyle: FontStyle.italic)),
            ],
          ),
        ),
        const SizedBox(width: 8),
        _Pill(
          text: status,
          color: switch (status) {
            'Approved' => AppColors.accent,
            'Rejected' => AppColors.danger,
            'Pending' => _amber,
            _ => AppColors.inkMuted,
          },
        ),
      ],
    );
  }
}

/// An attached picture, or the name of a file the app cannot show.
class _FileView extends StatefulWidget {
  const _FileView({required this.file});
  final DocFile file;

  @override
  State<_FileView> createState() => _FileViewState();
}

class _FileViewState extends State<_FileView> {
  late final Future<Uint8List?> _bytes = _read();

  Future<Uint8List?> _read() async {
    final store = ProfilePhotos.store;
    if (store == null || !widget.file.mime.startsWith('image/')) return null;
    try {
      return await store.get(widget.file.key);
    } on CloudinaryException {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: FutureBuilder(
      future: _bytes,
      builder: (context, s) {
        if (s.connectionState != ConnectionState.done) return const SizedBox(height: 160, child: Center(child: LogoLoader()));
        final bytes = s.data;
        if (bytes == null) {
          return Row(
            children: [
              const Icon(Icons.attach_file_rounded, color: AppColors.inkMuted),
              const SizedBox(width: 8),
              Expanded(child: Text('${widget.file.name}\nOpen this file in the ERP.', style: const TextStyle(color: AppColors.inkSoft))),
            ],
          );
        }
        final picture = Image.memory(bytes, fit: BoxFit.contain, semanticLabel: widget.file.name);
        return GestureDetector(
          onTap: () => showDialog<void>(
            context: context,
            builder: (_) => Dialog(clipBehavior: Clip.antiAlias, child: InteractiveViewer(maxScale: 6, child: picture)),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Container(height: 300, width: double.infinity, color: AppColors.canvas, child: picture),
          ),
        );
      },
    ),
  );
}
