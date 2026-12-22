import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../inventory/inventory_widgets.dart' show pickInventory;
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show salesFieldDecoration;
import '../sales/quotation_screen.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'customer_api.dart';
import 'customer_form_screen.dart';

/// Opens a phone number in the dialer.
typedef PhoneOpener = Future<void> Function(String phone);
Future<void> _dial(String phone) => launchUrl(Uri(scheme: 'tel', path: phone.replaceAll(RegExp(r'[^\d+]'), '')));

/// Customer Profile: every customer of the business unit, newest first; search, a filter by status
/// and partner group, a call button, Active / Inactive, "+ Customer" and a tap to open one.
class CustomerListScreen extends StatefulWidget {
  const CustomerListScreen({super.key, required this.api, this.dial = _dial});
  final CustomerApi api;
  final PhoneOpener dial;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => CustomerListScreen(api: CustomerApi(auth.db, userId: auth.user!.id))));

  @override
  State<CustomerListScreen> createState() => _CustomerListScreenState();
}

class _CustomerListScreenState extends State<CustomerListScreen> {
  CustomerApi get _api => widget.api;
  final _search = TextEditingController();
  Timer? _debounce;
  SalesScope? _scope;
  CustomerFormOptions? _options;
  List<CustomerRow>? _rows;
  bool? _active;
  String? _groupId, _error;
  final _switching = <String>{};

  /// Only the newest search or filter may fill the list.
  var _asked = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final asked = ++_asked;
    setState(() => _error = null);
    try {
      final scope = _scope ?? await _api.scope();
      final rows = await _api.list(scope, search: _search.text, active: _active, groupId: _groupId);
      if (mounted && asked == _asked) {
        setState(() {
          _scope = scope;
          _rows = rows;
        });
      }
    } on SalesException catch (e) {
      if (mounted && asked == _asked) setState(() => _error = e.message);
    }
  }

  void _toast(String text, {bool error = false}) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), backgroundColor: error ? AppColors.danger : null));

  Future<void> _filter() async {
    final scope = _scope;
    if (scope == null) return;
    try {
      _options ??= await _api.options(scope);
    } on SalesException catch (e) {
      return _toast(e.message, error: true);
    }
    if (!mounted) return;
    final groups = [for (final g in _options!.groups) if (g.parentId == null) g];
    final picked = await showModalBottomSheet<(bool?, String?)>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (c) {
        var active = _active;
        var group = _groupId;
        return StatefulBuilder(
          builder: (c, set) => Padding(
            padding: EdgeInsets.fromLTRB(18, 16, 18, 18 + MediaQuery.paddingOf(c).bottom),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Filter', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
              const SizedBox(height: 14),
              DropdownButtonFormField<bool?>(
                key: const Key('filter-status'),
                initialValue: active,
                isExpanded: true,
                decoration: salesFieldDecoration('Status'),
                items: const [DropdownMenuItem<bool?>(value: null, child: Text('All')), DropdownMenuItem<bool?>(value: true, child: Text('Active')), DropdownMenuItem<bool?>(value: false, child: Text('Inactive'))],
                onChanged: (v) => set(() => active = v),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                initialValue: groups.any((g) => g.id == group) ? group : null,
                isExpanded: true,
                decoration: salesFieldDecoration('Partner Group'),
                items: [const DropdownMenuItem<String?>(value: null, child: Text('All groups')), for (final g in groups) DropdownMenuItem<String?>(value: g.id, child: Text(g.name))],
                onChanged: (v) => set(() => group = v),
              ),
              const SizedBox(height: 18),
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(c, (null, null)),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                    child: const Text('Reset'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    key: const Key('filter-view'),
                    onPressed: () => Navigator.pop(c, (active, group)),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                    child: const Text('View'),
                  ),
                ),
              ]),
            ]),
          ),
        );
      },
    );
    if (picked == null || !mounted) return;
    setState(() {
      _active = picked.$1;
      _groupId = picked.$2;
      _rows = null;
    });
    await _load();
  }

  Future<void> _open([String? id]) async {
    final scope = _scope;
    if (scope == null) return;
    final saved = await CustomerFormScreen.open(context, api: _api, scope: scope, id: id);
    if (saved == null || !mounted) return;
    _toast('Customer ${saved.code} saved.');
    _options = null;
    await _load();
  }

  Future<void> _setActive(CustomerRow r, bool on) async {
    final scope = _scope!;
    if (!on) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Make inactive?'),
          content: Text('${r.name} can no longer be picked for new orders, deliveries and collections. Nothing is deleted.'),
          actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Make inactive'))],
        ),
      );
      if (sure != true || !mounted) return;
    }
    setState(() => _switching.add(r.id));
    try {
      await _api.setActive(scope, r.id, on);
      if (!mounted) return;
      _toast('${r.name} is ${on ? 'active' : 'inactive'}.');
      await _load();
    } on SalesException catch (e) {
      if (mounted) _toast(e.message, error: true);
    } finally {
      if (mounted) setState(() => _switching.remove(r.id));
    }
  }

  Future<void> _call(CustomerRow r) async {
    final numbers = {?r.mobile?.trim(), ?r.billingContact?.trim()}.where((p) => p.isNotEmpty).expand((p) => p.split(RegExp(r'[/,]'))).map((p) => p.trim()).where((p) => p.isNotEmpty).toSet().toList();
    if (numbers.isEmpty) return;
    var number = numbers.first;
    if (numbers.length > 1) {
      final picked = await pickInventory<String>(context, 'Call ${r.name}', [for (final n in numbers) (value: n, title: n, subtitle: null, search: '')]);
      if (picked?.value == null) return;
      number = picked!.value!;
    }
    try {
      await widget.dial(number);
    } catch (_) {
      if (mounted) _toast('The dialer could not be opened.', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final canCreate = _scope?.may('create') ?? false;
    final canEdit = _scope?.may('edit') ?? false;
    final filtered = _active != null || _groupId != null;
    final active = rows?.where((r) => r.isActive).length ?? 0;
    return Scaffold(
      floatingActionButton: canCreate ? SalesGradientFab(label: 'Customer', onPressed: _open) : null,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const QuotationHeader(title: 'Customer Profile'),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      key: const Key('customer-search'),
                      controller: _search,
                      onChanged: (_) {
                        _debounce?.cancel();
                        _debounce = Timer(const Duration(milliseconds: 350), _load);
                      },
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: 'Search name, code or mobile...',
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
                    color: filtered ? AppColors.accent : Colors.white.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      key: const Key('customer-filter'),
                      onTap: _filter,
                      borderRadius: BorderRadius.circular(16),
                      child: SizedBox(width: 56, height: 56, child: Icon(Icons.tune_rounded, color: filtered ? Colors.white : AppColors.accent)),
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
                            if (rows != null && rows.isEmpty)
                              QuotationEmpty(icon: Icons.storefront_rounded, title: _search.text.isEmpty && !filtered ? 'No customers' : 'Nothing found', text: _search.text.isEmpty && !filtered ? 'Customers you add appear here.' : 'Try another search or filter.'),
                            if (rows != null && rows.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Text('${rows.length} customer${rows.length == 1 ? '' : 's'} · $active active${rows.length >= CustomerApi.listLimit ? ' · showing the newest ${CustomerApi.listLimit}' : ''}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
                              ),
                            for (final r in rows ?? const <CustomerRow>[]) ...[
                              _CustomerCard(
                                row: r,
                                onTap: () => _open(r.id),
                                onCall: r.phone == null ? null : () => _call(r),
                                onActive: canEdit && !_switching.contains(r.id) ? (v) => _setActive(r, v) : null,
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

class _CustomerCard extends StatelessWidget {
  const _CustomerCard({required this.row, required this.onTap, required this.onCall, required this.onActive});
  final CustomerRow row;
  final VoidCallback onTap;
  final VoidCallback? onCall;
  final ValueChanged<bool>? onActive;

  @override
  Widget build(BuildContext context) {
    final r = row;
    final place = [?r.subGroup ?? r.territory, ?r.office].join(' · ');
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: const LinearGradient(begin: Alignment(-1, -0.4), end: Alignment(0.2, 0.4), colors: [Colors.white, Color(0xFFDFE9FD)]),
        border: Border.all(color: Colors.white),
        boxShadow: const [BoxShadow(color: Color(0x33445577), blurRadius: 5, offset: Offset(0, 2))],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: Key('customer-${r.code}'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 8, 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(width: 5, height: 56, margin: const EdgeInsets.only(top: 4), decoration: BoxDecoration(color: r.isActive ? const Color(0xFF60A5FA) : AppColors.inkMuted, borderRadius: BorderRadius.circular(4))),
              const SizedBox(width: 13),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text(r.name.trim(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600, color: AppColors.ink))),
                    const SizedBox(width: 8),
                    Text(orderDate(r.createdAt), style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                  ]),
                  const SizedBox(height: 2),
                  Text(r.code, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft, fontFeatures: [FontFeature.tabularFigures()])),
                  if (place.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Row(children: [
                      const Icon(Icons.place_outlined, size: 15, color: AppColors.inkMuted),
                      const SizedBox(width: 4),
                      Expanded(child: Text(place, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: AppColors.inkSoft))),
                    ]),
                  ],
                  if (r.salesPerson != null || r.creditLimit != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      [if (r.salesPerson != null) 'SR: ${r.salesPerson}', if (r.creditLimit != null) 'Limit ${taka(r.creditLimit!)}'].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
                    ),
                  ],
                  const SizedBox(height: 2),
                  Row(children: [
                    if (r.phone != null)
                      Expanded(child: Text(r.phone!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, color: AppColors.ink)))
                    else
                      const Expanded(child: Text('No phone', style: TextStyle(fontSize: 13, color: AppColors.inkMuted))),
                    if (onCall != null) IconButton(key: Key('call-${r.code}'), tooltip: 'Call', visualDensity: VisualDensity.compact, onPressed: onCall, icon: const Icon(Icons.call_rounded, color: AppColors.success)),
                    Text(r.isActive ? 'Active' : 'Inactive', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: r.isActive ? AppColors.success : AppColors.danger)),
                    Transform.scale(
                      scale: 0.8,
                      child: Switch(key: Key('active-${r.code}'), value: r.isActive, onChanged: onActive),
                    ),
                  ]),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
