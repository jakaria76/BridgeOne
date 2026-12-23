import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_icons.dart';
import '../core/theme.dart';
import 'logo_refresh.dart';

/// List or grid, for every page of this kind (Menu, Sales, HR, Reports, Approvals); kept while
/// the app runs.
final menuGrid = ValueNotifier<bool>(false);

/// The canvas behind these pages.
const menuCanvas = Color(0xFFF2F5FA);

/// One entry: the app's icon for [icon] (or [fallback]), its name, and what tapping does.
class MenuEntry {
  const MenuEntry({required this.title, required this.onTap, String? icon, this.fallback = Icons.description_rounded, this.color = AppColors.accent, this.gridTitle, this.caption, this.count, this.countLabel, this.countKey}) : icon = icon ?? title;

  final String title;

  /// The name the icon goes by in assets/app_icons/; [title] when not given.
  final String icon;
  final IconData fallback;
  final Color color;
  final VoidCallback onTap;

  /// A shorter name under the icon in the grid.
  final String? gridTitle;

  /// A second line in the list.
  final String? caption;

  /// A number to show (pending documents): a pill in the list, a badge in the grid.
  final int? count;

  /// How [count] reads, when not just the number ("99+").
  final String? countLabel;

  /// The key of the number's Text.
  final Key? countKey;
}

/// A page in the Sales tab's style: a white title band with back, the title, the list/grid
/// toggle and [trailing]; [below] under it (a search box, a switch); then [children] on the canvas.
class MenuPage extends StatelessWidget {
  const MenuPage({super.key, required this.title, required this.children, this.trailing, this.below, this.onRefresh, this.loading, this.toggle = true});
  final String title;
  final Widget? trailing;
  final Widget? below;
  final List<Widget> children;

  /// Pull to refresh, when given.
  final Future<void> Function()? onRefresh;

  /// Shown instead of [children] while they load.
  final Widget? loading;
  final bool toggle;

  @override
  Widget build(BuildContext context) {
    final list = ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(16, 16, 16, 32 + MediaQuery.paddingOf(context).bottom),
      children: children,
    );
    return Scaffold(
      backgroundColor: menuCanvas,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              decoration: const BoxDecoration(color: Colors.white, border: Border(bottom: BorderSide(color: Color(0xFFE9EEF4)))),
              padding: EdgeInsets.fromLTRB(6, MediaQuery.paddingOf(context).top + 10, 16, below == null ? 12 : 14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  IconButton(
                    tooltip: 'Back',
                    onPressed: () => Navigator.of(context).maybePop(),
                    style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
                    icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink),
                  ),
                  const SizedBox(width: 2),
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(title, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: AppColors.ink)),
                    ),
                  ),
                  if (trailing != null) ...[const SizedBox(width: 8), trailing!],
                  if (toggle) ...[
                    const SizedBox(width: 8),
                    ValueListenableBuilder<bool>(valueListenable: menuGrid, builder: (_, grid, _) => MenuViewToggle(grid: grid, onChanged: (g) => menuGrid.value = g)),
                  ],
                ]),
                if (below != null) Padding(padding: const EdgeInsets.fromLTRB(10, 12, 0, 0), child: below),
              ]),
            ),
            Expanded(child: loading ?? (onRefresh == null ? list : LogoRefresh(onRefresh: onRefresh!, child: list))),
          ],
        ),
      ),
    );
  }
}

/// List or grid, as two buttons in a pill.
class MenuViewToggle extends StatelessWidget {
  const MenuViewToggle({super.key, required this.grid, required this.onChanged});
  final bool grid;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget button(bool isGrid, IconData icon, String tip) {
      final on = grid == isGrid;
      return Tooltip(
        message: tip,
        child: Semantics(
          button: true,
          selected: on,
          label: tip,
          child: GestureDetector(
            onTap: () => onChanged(isGrid),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 42,
              height: 38,
              decoration: BoxDecoration(
                color: on ? Colors.white : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                boxShadow: on ? const [BoxShadow(color: Color(0x1A0F172A), blurRadius: 8, offset: Offset(0, 2))] : null,
              ),
              child: Icon(icon, size: 23, color: on ? AppColors.accent : AppColors.inkSoft),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: AppColors.control, borderRadius: BorderRadius.circular(15), border: Border.all(color: AppColors.line)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [button(true, Icons.grid_view_rounded, 'Grid'), button(false, Icons.view_list_rounded, 'List')]),
    );
  }
}

/// The entries in one white rounded card: rows with a chevron (or a count), or three tiles a row.
class MenuGroupCard extends StatelessWidget {
  const MenuGroupCard({super.key, required this.entries, this.grid});
  final List<MenuEntry> entries;

  /// Grid or list; [menuGrid] when not given.
  final bool? grid;

  @override
  Widget build(BuildContext context) => grid != null ? _card(context, grid!) : ValueListenableBuilder<bool>(valueListenable: menuGrid, builder: (context, g, _) => _card(context, g));

  Widget _count(MenuEntry e, {bool badge = false}) {
    final n = e.count!;
    final on = n > 0;
    return Container(
      constraints: BoxConstraints(minWidth: badge ? 24 : 36, minHeight: badge ? 24 : 32),
      padding: EdgeInsets.symmetric(horizontal: badge ? 6 : 10),
      decoration: BoxDecoration(
        color: badge ? (on ? AppColors.danger : const Color(0xFFCBD5E1)) : (on ? AppColors.accentSoft : AppColors.control),
        borderRadius: BorderRadius.circular(20),
        border: badge ? Border.all(color: Colors.white, width: 2) : null,
      ),
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Text(
          e.countLabel ?? '$n',
          key: e.countKey,
          style: TextStyle(fontSize: badge ? 11.5 : 14.5, fontWeight: FontWeight.w700, color: badge ? Colors.white : (on ? AppColors.accentStrong : AppColors.inkMuted)),
        ),
      ),
    );
  }

  Widget _card(BuildContext context, bool grid) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [BoxShadow(color: Color(0x0A0F172A), blurRadius: 14, offset: Offset(0, 4))],
      ),
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: Color(0xFFEDF1F6))),
        clipBehavior: Clip.antiAlias,
        child: grid
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 16),
                child: GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: EdgeInsets.zero,
                  itemCount: entries.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 10, crossAxisSpacing: 4, mainAxisExtent: 74 + 46 * scale),
                  itemBuilder: (_, i) {
                    final e = entries[i];
                    return InkWell(
                      onTap: e.onTap,
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                        child: Column(children: [
                          SizedBox(
                            width: 60,
                            height: 54,
                            child: Stack(clipBehavior: Clip.none, children: [
                              Align(alignment: Alignment.bottomCenter, child: AppIcon(e.icon, fallback: e.fallback, color: e.color, size: 48)),
                              // Only a pending count marks a tile; an empty one stays plain.
                              if ((e.count ?? 0) > 0) Positioned(top: -6, right: -6, child: _count(e, badge: true)),
                            ]),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            e.gridTitle ?? e.title,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: AppColors.ink, height: 1.2),
                          ),
                        ]),
                      ),
                    );
                  },
                ),
              )
            : Column(children: [
                for (final (i, e) in entries.indexed) ...[
                  if (i > 0) const Divider(height: 1, thickness: 1, color: Color(0xFFF0F3F7)),
                  InkWell(
                    onTap: e.onTap,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 64),
                      padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
                      child: Row(children: [
                        AppIcon(e.icon, fallback: e.fallback, color: e.color, size: 40),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(e.title, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w500, color: AppColors.ink)),
                            if (e.caption != null) ...[
                              const SizedBox(height: 2),
                              Text(e.caption!, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                            ],
                          ]),
                        ),
                        const SizedBox(width: 8),
                        if (e.count != null) _count(e) else const Icon(Icons.chevron_right_rounded, color: AppColors.inkMuted, size: 24),
                      ]),
                    ),
                  ),
                ],
              ]),
      ),
    );
  }
}

/// The search box on these pages: a soft grey pill.
class MenuSearch extends StatelessWidget {
  const MenuSearch({super.key, required this.hint, required this.onChanged});
  final String hint;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => TextField(
        onChanged: onChanged,
        textInputAction: TextInputAction.search,
        style: const TextStyle(fontSize: 16, color: AppColors.ink),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(color: AppColors.inkMuted),
          prefixIcon: const Icon(Icons.search_rounded, color: AppColors.inkSoft),
          filled: true,
          fillColor: const Color(0xFFF4F7FB),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 14),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Color(0xFFE6ECF3))),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Color(0xFFE6ECF3))),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: AppColors.accent, width: 1.5)),
        ),
      );
}
