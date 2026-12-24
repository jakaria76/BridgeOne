import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/theme.dart';
import '../hr/leave_screen.dart' show HrEmpty, HrProblem, leaveDate;
import '../widgets/animated_logo.dart';
import 'order_api.dart';
import 'order_summary.dart';
import 'outlet_api.dart' show OutletException;
import 'rtm_style.dart';

/// RTM › Retail Order › Pending Orders: the SR's orders not delivered yet, taken between
/// two dates, with a PDF of them to download or share.
class PendingOrdersScreen extends StatefulWidget {
  const PendingOrdersScreen({super.key, required this.auth, this.now, this.shareFile});
  final AuthService auth;
  final DateTime? now;

  /// Hands the PDF to the phone (save to Downloads, WhatsApp, …).
  final FileSharer? shareFile;

  @override
  State<PendingOrdersScreen> createState() => _PendingOrdersScreenState();
}

class _PendingOrdersScreenState extends State<PendingOrdersScreen> {
  late final _api = OrderApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name, now: widget.now);
  late DateTime _from = _api.today;
  late DateTime _to = _api.today;
  SrProfile? _sr;
  List<OrderDetail>? _orders;
  String? _error;
  bool _loading = false;
  bool _making = false;

  @override
  void initState() {
    super.initState();
    _api.srProfile().then((p) {
      if (mounted) setState(() => _sr = p);
    }, onError: (Object _) {});
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final orders = await _api.pendingOrders(_from, _to);
      if (mounted) setState(() => _orders = orders);
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pick({required bool from}) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: from ? _from : _to,
      firstDate: DateTime.utc(2024),
      lastDate: _api.today,
      helpText: from ? 'From date' : 'To date',
    );
    if (picked == null || !mounted) return;
    final day = DateTime.utc(picked.year, picked.month, picked.day);
    setState(() {
      if (from) {
        _from = day;
        if (_to.isBefore(day)) _to = day;
      } else {
        _to = day;
        if (_from.isAfter(day)) _from = day;
      }
    });
    await _load();
  }

  String get _period => _from == _to ? leaveDate(_from) : '${leaveDate(_from)} to ${leaveDate(_to)}';

  Future<void> _download() async {
    final orders = _orders;
    if (orders == null) return;
    setState(() => _making = true);
    try {
      final sr = _sr;
      final value = orders.fold(0.0, (s, o) => s + o.total);
      final Uint8List bytes = await dayOrdersPdf(
        title: 'Pending Order Report',
        date: _period,
        place: [if (sr != null && sr.basePoints.isNotEmpty) sr.basePoints.join(', '), if (sr?.routeToday != null) 'Route today: ${sr!.routeToday}'].join('  |  '),
        sr: sr == null ? widget.auth.user!.name : '${sr.name} (${sr.code})',
        outlets: 0,
        orders: orders,
        showDates: true,
        pagePerOutlet: true,
        empty: 'No pending orders in these days.',
        summary: [
          ('Pending orders', '${orders.length}'),
          ('Outlets', '${orders.map((o) => o.outlet.id).toSet().length}'),
          ('Order value', taka(value).replaceFirst('৳', 'Tk')),
          ('Period', _from == _to ? leaveDate(_from) : '${orders.map((o) => o.orderDate).toSet().length} days'),
        ],
      );
      final name = 'Pending Orders ${leaveDate(_from).replaceAll(' ', '-')}${_from == _to ? '' : ' to ${leaveDate(_to).replaceAll(' ', '-')}'}.pdf';
      await (widget.shareFile ?? shareFile)(bytes, name, 'application/pdf');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('Could not make the PDF: $e')));
      }
    } finally {
      if (mounted) setState(() => _making = false);
    }
  }

  Widget _srCard() {
    final sr = _sr;
    final name = sr?.name ?? widget.auth.user!.name;
    final initials = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(2).map((w) => w[0].toUpperCase()).join();
    Widget info(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          Icon(icon, size: 15, color: Colors.white.withValues(alpha: 0.8)),
          const SizedBox(width: 6),
          Expanded(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.92)))),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF2B3FC7), Color(0xFF5B3FE0)]),
        boxShadow: const [BoxShadow(color: Color(0x332B3FC7), blurRadius: 16, offset: Offset(0, 6))],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 52,
            height: 52,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(16)),
            child: Text(initials, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: Colors.white)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Colors.white)),
                if (sr != null) info(Icons.badge_outlined, [sr.code, ?sr.designation].join(' · ')),
                if (widget.auth.user!.phone.isNotEmpty) info(Icons.phone_outlined, widget.auth.user!.phone),
                if (sr != null && sr.basePoints.isNotEmpty) info(Icons.location_on_outlined, sr.basePoints.join(', ')),
                if (sr?.routeToday != null) info(Icons.alt_route_rounded, 'Route today: ${sr!.routeToday}'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _dateBox(String label, DateTime day, VoidCallback onTap) => Expanded(
    child: InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: _loading || _making ? null : onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: rtmLine)),
        child: Row(
          children: [
            const Icon(Icons.calendar_month_rounded, size: 20, color: AppColors.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label, style: const TextStyle(fontSize: 11.5, color: AppColors.inkMuted)),
                  Text(leaveDate(day), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink)),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _orderCard(OrderDetail o) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: rtmLine),
      boxShadow: const [BoxShadow(color: Color(0x0F0F172A), blurRadius: 10, offset: Offset(0, 4))],
    ),
    child: Row(
      children: [
        Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: AppColors.warning.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(13)),
          child: const Icon(Icons.pending_actions_rounded, color: AppColors.warning),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(o.outlet.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
              const SizedBox(height: 2),
              Text(o.number, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontFamily: 'monospace', color: AppColors.inkMuted)),
              Text('${leaveDate(o.orderDate)} · ${o.bought.length} Items', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(taka(o.total), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(height: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: AppColors.warning.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
              child: Text(o.status == 'APPROVED' ? 'Approved' : 'Pending', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppColors.warning)),
            ),
          ],
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final orders = _orders;
    final value = (orders ?? const <OrderDetail>[]).fold(0.0, (s, o) => s + o.total);
    return Scaffold(
      body: RtmCanvas(
        child: SafeArea(
          child: Column(
            children: [
              Container(
                decoration: rtmHeaderDecoration,
                padding: rtmHeaderPadding,
                child: Row(
                  children: [
                    IconButton(tooltip: 'Back', onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink)),
                    const SizedBox(width: 12),
                    const Expanded(child: Text('Pending Orders', style: rtmTitleStyle)),
                  ],
                ),
              ),
              if (_loading && orders != null) const LinearProgressIndicator(minHeight: 2),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                  children: [
                    _srCard(),
                    const SizedBox(height: 16),
                    const Padding(
                      padding: EdgeInsets.only(left: 4, bottom: 8),
                      child: Text('ORDER DATE', style: TextStyle(fontSize: 12.5, letterSpacing: 1, fontWeight: FontWeight.w600, color: AppColors.inkMuted)),
                    ),
                    Row(
                      children: [
                        _dateBox('From', _from, () => _pick(from: true)),
                        const SizedBox(width: 10),
                        _dateBox('To', _to, () => _pick(from: false)),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (_error != null) HrProblem(text: _error!, onRetry: _load),
                    if (orders == null && _error == null)
                      const Padding(padding: EdgeInsets.all(32), child: Center(child: LogoLoader()))
                    else if (orders != null) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(16)),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${orders.length} pending ${orders.length == 1 ? 'order' : 'orders'}',
                                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink),
                              ),
                            ),
                            Text(taka(value), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.accent)),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (orders.isEmpty)
                        const HrEmpty(icon: Icons.task_alt_rounded, title: 'No pending orders', text: 'Every order of these days is delivered, or none was taken.')
                      else
                        for (final o in orders) Padding(padding: const EdgeInsets.only(bottom: 10), child: _orderCard(o)),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, 12 + MediaQuery.paddingOf(context).bottom),
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                  onPressed: orders == null || orders.isEmpty || _making || _loading ? null : _download,
                  icon: _making ? const SizedBox(width: 20, height: 20, child: LogoLoader(color: Colors.white)) : const Icon(Icons.download_rounded),
                  label: const Text('Download PDF', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
