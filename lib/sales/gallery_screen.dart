import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'gallery_api.dart';
import 'quotation_screen.dart';

String _price(double v) => '${taka(v).replaceFirst('৳ ', '').replaceFirst(RegExp(r'\.00$'), '')}৳';

String _qty(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

/// Sales › Product Gallery: the products that can be sold with their picture, price and stock,
/// as a grid or a list, searchable; pick some to share, tap one for its details.
class ProductGalleryScreen extends StatefulWidget {
  const ProductGalleryScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProductGalleryScreen(auth: auth)));

  @override
  State<ProductGalleryScreen> createState() => _ProductGalleryScreenState();
}

class _ProductGalleryScreenState extends State<ProductGalleryScreen> {
  late final _api = ProductGalleryApi(widget.auth.db, userId: widget.auth.user!.id);
  SalesScope? _scope;
  List<GalleryItem>? _items;
  String? _error;
  var _term = '';
  var _grid = true;
  final _picked = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final scope = _scope ?? await _api.scope();
      final items = await _api.items(scope);
      if (mounted) {
        setState(() {
          _scope = scope;
          _items = items;
          _picked.removeWhere((id) => !items.any((i) => i.id == id));
        });
      }
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  List<GalleryItem> get _shown {
    final t = _term.toLowerCase();
    return [for (final i in _items ?? const <GalleryItem>[]) if (t.isEmpty || i.name.toLowerCase().contains(t) || i.code.toLowerCase().contains(t) || (i.brand ?? '').toLowerCase().contains(t)) i];
  }

  void _toggle(GalleryItem i) => setState(() => _picked.contains(i.id) ? _picked.remove(i.id) : _picked.add(i.id));

  Future<void> _share() async {
    final items = [for (final i in _items ?? const <GalleryItem>[]) if (_picked.contains(i.id)) i];
    if (items.isEmpty) return;
    final text = [
      'Products (${items.length})',
      for (final (n, i) in items.indexed)
        [
          '${n + 1}. ${i.name} (${i.code})',
          '   Price: ${_price(i.rate)}${i.mrp != null && i.mrp! > 0 ? ' · MRP ${_price(i.mrp!)}' : ''}',
          if (i.imageUrl != null) '   ${i.imageUrl}',
        ].join('\n'),
    ].join('\n');
    await SharePlus.instance.share(ShareParams(text: text, subject: 'Products'));
  }

  void _details(GalleryItem i) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _DetailSheet(api: _api, scope: _scope!, item: i),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final shown = _shown;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              QuotationHeader(
                title: 'Product Gallery',
                trailing: IconButton(
                  tooltip: _grid ? 'List view' : 'Grid view',
                  onPressed: () => setState(() => _grid = !_grid),
                  icon: Icon(_grid ? Icons.view_list_rounded : Icons.grid_view_rounded, color: AppColors.ink, size: 28),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: TextField(
                  onChanged: (v) => setState(() => _term = v.trim()),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Search By Item',
                    prefixIcon: const Icon(Icons.search_rounded),
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.85),
                    contentPadding: const EdgeInsets.symmetric(vertical: 16),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: Colors.white)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: Colors.white)),
                  ),
                ),
              ),
              Expanded(
                child: items == null && _error == null
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _load,
                        child: CustomScrollView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          slivers: [
                            if (_error != null) SliverPadding(padding: const EdgeInsets.all(16), sliver: SliverToBoxAdapter(child: QuotationProblem(text: _error!, onRetry: _load))),
                            if (items != null && shown.isEmpty)
                              SliverToBoxAdapter(
                                child: QuotationEmpty(
                                  icon: Icons.photo_library_rounded,
                                  title: _term.isEmpty ? 'No products' : 'Nothing found',
                                  text: _term.isEmpty ? 'Items that can be sold appear here.' : 'Try another name or code.',
                                ),
                              ),
                            if (_grid)
                              SliverPadding(
                                padding: EdgeInsets.fromLTRB(10, 6, 10, 24 + bottom + (_picked.isEmpty ? 0 : 70)),
                                sliver: SliverGrid(
                                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 220, mainAxisSpacing: 10, crossAxisSpacing: 10, childAspectRatio: 0.62),
                                  delegate: SliverChildBuilderDelegate(
                                    (_, n) => _GridCard(item: shown[n], picked: _picked.contains(shown[n].id), onTap: () => _details(shown[n]), onPick: () => _toggle(shown[n])),
                                    childCount: shown.length,
                                  ),
                                ),
                              )
                            else
                              SliverPadding(
                                padding: EdgeInsets.fromLTRB(16, 6, 16, 24 + bottom + (_picked.isEmpty ? 0 : 70)),
                                sliver: SliverList.separated(
                                  itemCount: shown.length,
                                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                                  itemBuilder: (_, n) => _ListCard(item: shown[n], picked: _picked.contains(shown[n].id), onTap: () => _details(shown[n]), onPick: () => _toggle(shown[n])),
                                ),
                              ),
                          ],
                        ),
                      ),
              ),
              if (_picked.isNotEmpty)
                Container(
                  padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + bottom),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.9), border: const Border(top: BorderSide(color: Colors.white))),
                  child: Row(children: [
                    Expanded(child: Text('${_picked.length} selected', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink))),
                    TextButton(onPressed: () => setState(_picked.clear), child: const Text('Clear')),
                    const SizedBox(width: 6),
                    FilledButton.icon(
                      onPressed: _share,
                      icon: const Icon(Icons.share_rounded),
                      label: const Text('Share'),
                      style: FilledButton.styleFrom(minimumSize: const Size(110, 48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                    ),
                  ]),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The item's picture, or "NO IMAGE".
class _Picture extends StatelessWidget {
  const _Picture({required this.url, this.big = false});
  final String? url;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final none = Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('NO', style: TextStyle(fontSize: big ? 52 : 30, height: 1, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, color: const Color(0xFF1E4FA8), letterSpacing: 1)),
        Text('IMAGE', style: TextStyle(fontSize: big ? 22 : 13, fontWeight: FontWeight.w800, color: const Color(0xFF1E4FA8), letterSpacing: 1)),
      ]),
    );
    return Container(
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
      clipBehavior: Clip.antiAlias,
      child: url == null
          ? none
          : Image.network(
              url!,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => none,
              loadingBuilder: (_, child, progress) => progress == null ? child : Center(child: LogoLoader(size: big ? 48 : 28, wait: false)),
            ),
    );
  }
}

class _PickDot extends StatelessWidget {
  const _PickDot({required this.picked, required this.onTap});
  final bool picked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: picked ? AppColors.accent : Colors.white.withValues(alpha: 0.9),
              border: Border.all(color: picked ? AppColors.accent : AppColors.inkSoft, width: 1.4),
            ),
            child: picked ? const Icon(Icons.check_rounded, size: 18, color: Colors.white) : null,
          ),
        ),
      );
}

class _GridCard extends StatelessWidget {
  const _GridCard({required this.item, required this.picked, required this.onTap, required this.onPick});
  final GalleryItem item;
  final bool picked;
  final VoidCallback onTap, onPick;

  @override
  Widget build(BuildContext context) {
    final i = item;
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onPick,
        child: Container(
          margin: const EdgeInsets.all(8),
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: picked ? Border.all(color: AppColors.accent, width: 1.6) : null,
            gradient: const LinearGradient(colors: [Color(0xFFF7F9FE), Color(0xFFDDE6FA)], begin: Alignment.topCenter, end: Alignment.bottomCenter),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: Stack(children: [
                Positioned.fill(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: _Picture(url: i.imageUrl))),
                Positioned(top: 0, right: 0, child: _PickDot(picked: picked, onTap: onPick)),
              ]),
            ),
            const SizedBox(height: 8),
            Text(i.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, height: 1.25, color: AppColors.ink)),
            Text(i.code, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
            const SizedBox(height: 4),
            Row(children: [
              Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: Text(_price(i.rate), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.ink)))),
              const Spacer(),
              if (i.stock != null)
                Flexible(
                  flex: 3,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('Qty: ${_qty(i.stock!)}', style: TextStyle(fontSize: 12.5, color: i.stock! < 0 ? AppColors.danger : AppColors.inkSoft)),
                  ),
                ),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _ListCard extends StatelessWidget {
  const _ListCard({required this.item, required this.picked, required this.onTap, required this.onPick});
  final GalleryItem item;
  final bool picked;
  final VoidCallback onTap, onPick;

  @override
  Widget build(BuildContext context) {
    final i = item;
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onPick,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: picked ? Border.all(color: AppColors.accent, width: 1.6) : null,
            gradient: const LinearGradient(colors: [Color(0xFFF7F9FE), Color(0xFFE6ECFA)]),
          ),
          child: Row(children: [
            SizedBox(width: 74, height: 74, child: _Picture(url: i.imageUrl)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(i.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink)),
                Text([i.code, ?i.category].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                const SizedBox(height: 4),
                Row(children: [
                  Text(_price(i.rate), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink)),
                  if (i.mrp != null && i.mrp! > 0) Text('  MRP ${_price(i.mrp!)}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                  const Spacer(),
                  if (i.stock != null) Text('Qty: ${_qty(i.stock!)}', style: TextStyle(fontSize: 13, color: i.stock! < 0 ? AppColors.danger : AppColors.inkSoft)),
                ]),
              ]),
            ),
            _PickDot(picked: picked, onTap: onPick),
          ]),
        ),
      ),
    );
  }
}

class _DetailSheet extends StatefulWidget {
  const _DetailSheet({required this.api, required this.scope, required this.item});
  final ProductGalleryApi api;
  final SalesScope scope;
  final GalleryItem item;

  @override
  State<_DetailSheet> createState() => _DetailSheetState();
}

class _DetailSheetState extends State<_DetailSheet> {
  List<({String warehouse, String office, double qty})>? _stock;

  @override
  void initState() {
    super.initState();
    if (!widget.scope.hideStock) {
      widget.api.stockByWarehouse(widget.scope, widget.item.id).then((s) {
        if (mounted) setState(() => _stock = s);
      }).catchError((Object _) {
        if (mounted) setState(() => _stock = const []);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final i = widget.item;
    Widget info(String label, String? value) => value == null || value.trim().isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 110, child: Text(label, style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted))),
              Expanded(child: Text(value, style: const TextStyle(fontSize: 14, color: AppColors.ink))),
            ]),
          );
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 12, 20, 20), children: [
          Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(4)))),
          const SizedBox(height: 14),
          AspectRatio(aspectRatio: 16 / 10, child: Container(padding: const EdgeInsets.all(6), decoration: BoxDecoration(color: const Color(0xFFEFF3FC), borderRadius: BorderRadius.circular(18)), child: _Picture(url: i.imageUrl, big: true))),
          const SizedBox(height: 14),
          Text(i.name, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
          const SizedBox(height: 2),
          Text(i.code, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
          const SizedBox(height: 10),
          Row(children: [
            Text(_price(i.rate), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.accent)),
            if (i.mrp != null && i.mrp! > 0) Text('   MRP ${_price(i.mrp!)}', style: const TextStyle(fontSize: 14, color: AppColors.inkMuted)),
          ]),
          const SizedBox(height: 10),
          info('Category', i.category),
          info('Type', i.itemType),
          info('Brand', i.brand),
          info('Unit', i.altUom != null && i.altUomFactor != null ? '${i.uom} · 1 ${i.altUom} = ${_qty(i.altUomFactor!)} ${i.uom}' : i.uom),
          info('VAT', i.vatPercent > 0 ? '${_qty(i.vatPercent)}%' : null),
          if (i.stock != null) ...[
            info('Stock', '${_qty(i.stock!)} ${i.uom}'),
            const SizedBox(height: 6),
            if (_stock == null)
              const Padding(padding: EdgeInsets.all(10), child: Center(child: LogoLoader(size: 32, wait: false)))
            else
              for (final s in _stock!)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [
                    Expanded(child: Text('${s.warehouse} · ${s.office}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft))),
                    Text(_qty(s.qty), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: s.qty < 0 ? AppColors.danger : AppColors.ink)),
                  ]),
                ),
          ],
        ]),
      ),
    );
  }
}
