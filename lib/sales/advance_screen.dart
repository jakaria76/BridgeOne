import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'advance_api.dart';
import 'advance_form_screen.dart';
import 'order_screen.dart' show orderDate;
import 'quotation_screen.dart';

String _plain(double v) => taka(v).replaceFirst('৳ ', '');

({Color fg, Color bg}) _statusColors(String label) => switch (label) {
      'Approved' => (fg: const Color(0xFF166534), bg: const Color(0xFFD7EFE0)),
      'In Progress' => (fg: const Color(0xFF1D4ED8), bg: const Color(0xFFDCE7FB)),
      'Pending' => (fg: const Color(0xFF9A3412), bg: const Color(0xFFF3DED3)),
      _ => (fg: AppColors.danger, bg: const Color(0xFFFBE0E0)),
    };

/// Sales › Advance Collection: advances taken before invoicing (approved and waiting for
/// approval), the pencil to change an advance's amount until its first approval, and
/// "+ Adv. Collection" for a new advance voucher.
class AdvanceListScreen extends StatefulWidget {
  const AdvanceListScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => AdvanceListScreen(auth: auth)));

  @override
  State<AdvanceListScreen> createState() => _AdvanceListScreenState();
}

class _AdvanceListScreenState extends State<AdvanceListScreen> {
  late final _api = AdvanceCollectionApi(widget.auth.db, userId: widget.auth.user!.id);
  final _search = TextEditingController();
  Timer? _debounce;
  SalesScope? _scope;
  List<AdvanceRow>? _rows;
  var _cancelled = false;
  String? _error;
  String? _editing;
  final _amount = TextEditingController();
  var _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final scope = _scope ?? await _api.scope();
      final rows = await _api.list(scope, search: _search.text, cancelled: _cancelled);
      if (mounted) {
        setState(() {
          _scope = scope;
          _rows = rows;
        });
      }
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  void _searchChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _load);
  }

  void _startEdit(AdvanceRow r) => setState(() {
        _editing = r.id;
        _amount.text = r.amount == r.amount.roundToDouble() ? r.amount.toInt().toString() : r.amount.toString();
      });

  Future<void> _saveAmount(AdvanceRow r) async {
    final amount = double.tryParse(_amount.text.trim());
    if (amount == null || amount <= 0) return _toast('Amount must be more than 0.');
    if (amount == r.amount) return setState(() => _editing = null);
    setState(() => _saving = true);
    try {
      await _api.updateAmount(_scope!, r.id, amount);
      if (!mounted) return;
      setState(() {
        _editing = null;
        _saving = false;
      });
      _toast('Advance ${r.number} updated. It goes through approval again from the first stage.');
      await _load();
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        _toast(e.message);
      }
    }
  }

  Future<void> _create() async {
    final scope = _scope;
    if (scope == null) return;
    final saved = await AdvanceFormScreen.open(context, api: _api, scope: scope);
    if (saved == null || !mounted) return;
    final pending = saved.any((s) => s.status == 'DRAFT');
    _toast(pending
        ? 'Advance saved: ${saved.map((s) => s.number).join(', ')}. Sent for approval; the customer\'s ledger is credited after the last approval.'
        : 'Advance saved: ${saved.map((s) => s.number).join(', ')}.');
    setState(() => _rows = null);
    await _load();
  }

  Future<void> _openFull(AdvanceRow r) async {
    final scope = _scope;
    if (scope == null) return;
    final saved = await AdvanceFormScreen.open(context, api: _api, scope: scope, editId: r.id);
    if (saved == null || !mounted) return;
    _toast('Advance ${r.number} updated. It goes through approval again from the first stage.');
    await _load();
  }

  void _details(AdvanceRow r) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(4)))),
            const SizedBox(height: 12),
            Text(r.number, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(height: 8),
            for (final (label, value) in [
              ('Status', r.waitingStage == null ? r.statusLabel : '${r.statusLabel} · waiting at ${r.waitingStage}'),
              ('Voucher', r.voucherNumber),
              ('Date', orderDate(r.date)),
              ('Customer', '${r.customerCode} - ${r.customer}'),
              ('Office', r.office),
              ('Employee', r.employee),
              ('Voucher Type', AdvanceCollectionApi.voucherTypeLabels[r.voucherType] ?? r.voucherType),
              ('Narration', r.narration),
              ('Advance', _plain(r.amount)),
              ('Adjust', _plain(r.allocated)),
              ('Remaining', _plain(r.remaining)),
              ('Reason', r.cancelReason),
            ])
              if (value != null && value.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SizedBox(width: 110, child: Text(label, style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted))),
                    Expanded(child: Text(value, style: const TextStyle(fontSize: 14, color: AppColors.ink))),
                  ]),
                ),
            if (r.canModify) ...[
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () {
                  Navigator.pop(c);
                  _openFull(r);
                },
                icon: const Icon(Icons.edit_rounded),
                label: const Text('Edit advance'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
              ),
            ],
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canCreate = _scope?.may('create') ?? false;
    final rows = _rows;
    return Scaffold(
      floatingActionButton: canCreate ? SalesGradientFab(label: 'Adv. Collection', onPressed: _create) : null,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Advance Collection'),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _search,
                      onChanged: _searchChanged,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: 'Search advance collections...',
                        prefixIcon: const Icon(Icons.search_rounded),
                        filled: true,
                        fillColor: Colors.white.withValues(alpha: 0.85),
                        contentPadding: const EdgeInsets.symmetric(vertical: 16),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Colors.white)),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Colors.white)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Material(
                    color: _cancelled ? AppColors.accent : Colors.white.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      onTap: () {
                        setState(() {
                          _cancelled = !_cancelled;
                          _rows = null;
                        });
                        _load();
                      },
                      borderRadius: BorderRadius.circular(16),
                      child: SizedBox(
                        width: 56,
                        height: 56,
                        child: Tooltip(message: _cancelled ? 'Show active' : 'Show cancelled', child: Icon(Icons.block_rounded, color: _cancelled ? Colors.white : AppColors.accent)),
                      ),
                    ),
                  ),
                ]),
              ),
              Expanded(
                child: rows == null && _error == null
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _load,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(16, 8, 16, 100 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) QuotationProblem(text: _error!, onRetry: _load),
                            if (_cancelled) const Padding(padding: EdgeInsets.only(bottom: 8), child: Text('Cancelled and rejected advances', style: TextStyle(fontSize: 13, color: AppColors.inkSoft))),
                            if (rows != null && rows.isEmpty)
                              QuotationEmpty(
                                icon: Icons.savings_rounded,
                                title: _search.text.isEmpty ? (_cancelled ? 'No cancelled advance' : 'No advance collection') : 'Nothing found',
                                text: _search.text.isEmpty ? 'Money customers pay before invoicing appears here.' : 'Try another search.',
                              ),
                            for (final r in rows ?? const <AdvanceRow>[]) ...[
                              _AdvanceCard(
                                row: r,
                                editing: _editing == r.id,
                                saving: _saving && _editing == r.id,
                                amount: _amount,
                                onTap: () => _details(r),
                                onEdit: r.canModify && _editing == null ? () => _startEdit(r) : null,
                                onSave: () => _saveAmount(r),
                                onCancel: () => setState(() => _editing = null),
                              ),
                              const SizedBox(height: 12),
                            ],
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

class _AdvanceCard extends StatelessWidget {
  const _AdvanceCard({required this.row, required this.editing, required this.saving, required this.amount, required this.onTap, required this.onEdit, required this.onSave, required this.onCancel});
  final AdvanceRow row;
  final bool editing, saving;
  final TextEditingController amount;
  final VoidCallback onTap, onSave, onCancel;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final r = row;
    final label = r.statusLabel;
    final colors = _statusColors(label);
    Widget line(String label, Widget value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [Expanded(child: Text(label, style: const TextStyle(fontSize: 14.5, color: AppColors.inkSoft))), value]),
        );
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      child: InkWell(
        onTap: editing ? null : onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: const LinearGradient(colors: [Color(0xFFF9FAFE), Color(0xFFE6ECFA)], begin: Alignment.topLeft, end: Alignment.bottomRight),
            boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))],
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Flexible(child: Text(r.voucherNumber ?? r.number, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink))),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(color: colors.bg, borderRadius: BorderRadius.circular(20)),
                child: Text(label, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: colors.fg)),
              ),
              const Spacer(),
              if (onEdit != null && !editing)
                Material(
                  color: const Color(0xFFDDE6FA),
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    onTap: onEdit,
                    borderRadius: BorderRadius.circular(14),
                    child: const SizedBox(width: 46, height: 46, child: Tooltip(message: 'Change amount', child: Icon(Icons.edit_rounded, color: AppColors.accent, size: 22))),
                  ),
                ),
            ]),
            if (r.voucherNumber != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text('${r.number} · ${orderDate(r.date)}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted))),
            const SizedBox(height: 10),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const SizedBox(width: 110, child: Text('Customer:', style: TextStyle(fontSize: 14.5, color: AppColors.inkSoft))),
              Expanded(child: Text(r.customer, style: const TextStyle(fontSize: 15.5, color: AppColors.ink))),
            ]),
            if (r.waitingStage != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('Waiting at ${r.waitingStage}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted))),
            const SizedBox(height: 12),
            if (editing)
              Row(children: [
                const Expanded(child: Text('Advance:', style: TextStyle(fontSize: 14.5, color: AppColors.inkSoft))),
                SizedBox(
                  width: 150,
                  child: TextField(
                    controller: amount,
                    autofocus: true,
                    enabled: !saving,
                    textAlign: TextAlign.right,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                    onSubmitted: (_) => onSave(),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: Colors.white,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: AppColors.line)),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                if (saving)
                  const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 24, height: 24, child: LogoLoader(size: 24)))
                else ...[
                  IconButton(tooltip: 'Save', onPressed: onSave, icon: const Icon(Icons.check_rounded, color: AppColors.accent)),
                  IconButton(tooltip: 'Cancel', onPressed: onCancel, icon: const Icon(Icons.close_rounded, color: AppColors.danger)),
                ],
              ])
            else
              line('Advance:', Text(_plain(r.amount), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink))),
            line('Adjust:', Text(_plain(r.allocated), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink))),
            line('Remaining:', Text(_plain(r.remaining), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: Color(0xFF1E40AF)))),
          ]),
        ),
      ),
    );
  }
}
