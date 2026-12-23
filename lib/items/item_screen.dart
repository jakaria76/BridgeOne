import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/theme.dart';
import '../profile/profile_photo.dart' show ProfilePhotos;
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show salesFieldDecoration;
import '../sales/quotation_screen.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'item_api.dart';
import 'item_form_screen.dart';
import '../widgets/page_style.dart';

String _qty(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '');

/// Item List: every item of the business unit, newest first, with its type and price; search,
/// a filter by type and status, "+ Item" to create one and a tap to edit.
class ItemListScreen extends StatefulWidget {
  const ItemListScreen({super.key, required this.api});
  final ItemApi api;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ItemListScreen(api: ItemApi(auth.db, userId: auth.user!.id, store: ProfilePhotos.store))));

  @override
  State<ItemListScreen> createState() => _ItemListScreenState();
}

class _ItemListScreenState extends State<ItemListScreen> {
  ItemApi get _api => widget.api;
  final _search = TextEditingController();
  Timer? _debounce;
  SalesScope? _scope;
  List<ItemRow>? _rows;
  String? _type;
  bool? _active;
  String? _error;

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
      final rows = await _api.list(scope, search: _search.text, itemType: _type, active: _active);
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

  Future<void> _filter() async {
    final picked = await showModalBottomSheet<(String?, bool?)>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (c) {
        var type = _type;
        var active = _active;
        return StatefulBuilder(
          builder: (c, set) => Padding(
            padding: EdgeInsets.fromLTRB(18, 16, 18, 18 + MediaQuery.paddingOf(c).bottom),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Filter', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
              const SizedBox(height: 14),
              DropdownButtonFormField<String?>(
                initialValue: type,
                isExpanded: true,
                decoration: salesFieldDecoration('Item Type'),
                items: [const DropdownMenuItem<String?>(value: null, child: Text('All types')), for (final t in ItemApi.itemTypes) DropdownMenuItem<String?>(value: t, child: Text(t))],
                onChanged: (v) => set(() => type = v),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<bool?>(
                initialValue: active,
                isExpanded: true,
                decoration: salesFieldDecoration('Status'),
                items: const [DropdownMenuItem<bool?>(value: null, child: Text('All')), DropdownMenuItem<bool?>(value: true, child: Text('Active')), DropdownMenuItem<bool?>(value: false, child: Text('Inactive'))],
                onChanged: (v) => set(() => active = v),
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
                    onPressed: () => Navigator.pop(c, (type, active)),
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
      _type = picked.$1;
      _active = picked.$2;
      _rows = null;
    });
    await _load();
  }

  Future<void> _open([String? id]) async {
    final scope = _scope;
    if (scope == null) return;
    final saved = await ItemFormScreen.open(context, api: _api, scope: scope, id: id);
    if (saved == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Item ${saved.code} saved.')));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final canCreate = _scope?.may('create') ?? false;
    final filtered = _type != null || _active != null;
    return Scaffold(
      floatingActionButton: canCreate ? SalesGradientFab(label: 'Item', onPressed: _open) : null,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: PageCanvas(
          child: SafeArea(
            top: false,
            bottom: false,
            child: Column(children: [
              const PageHeader(title: 'Item List'),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _search,
                      onChanged: (_) {
                        _debounce?.cancel();
                        _debounce = Timer(const Duration(milliseconds: 350), _load);
                      },
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: 'Search items...',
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
                              QuotationEmpty(icon: Icons.inventory_2_rounded, title: _search.text.isEmpty && !filtered ? 'No items' : 'Nothing found', text: _search.text.isEmpty && !filtered ? 'Items you add appear here.' : 'Try another search or filter.'),
                            if (rows != null && rows.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('${rows.length} item${rows.length == 1 ? '' : 's'}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft))),
                            for (final r in rows ?? const <ItemRow>[]) ...[_ItemCard(row: r, onTap: () => _open(r.id)), const SizedBox(height: 12)],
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

class _ItemCard extends StatelessWidget {
  const _ItemCard({required this.row, required this.onTap});
  final ItemRow row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = row;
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
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 14, 12),
            child: Row(children: [
              Container(width: 5, height: 46, decoration: BoxDecoration(color: r.isActive ? const Color(0xFF60A5FA) : AppColors.inkMuted, borderRadius: BorderRadius.circular(4))),
              const SizedBox(width: 13),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text(r.code, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500, color: AppColors.ink))),
                    const SizedBox(width: 8),
                    Text(orderDate(r.createdAt), style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
                  ]),
                  const SizedBox(height: 3),
                  Text([r.name.trim(), ?r.itemType].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, color: AppColors.inkSoft)),
                  const SizedBox(height: 4),
                  Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Expanded(child: Text(taka(r.salesRate), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink))),
                    if (!r.isActive)
                      const Text('Inactive', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.danger))
                    else
                      Text('Stock ${_qty(r.stock)} ${r.uom}', style: TextStyle(fontSize: 12.5, color: r.stock < 0 ? AppColors.danger : AppColors.inkSoft)),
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
