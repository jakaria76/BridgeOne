import 'package:flutter/material.dart';

import '../core/theme.dart';
import 'sales_story.dart';

/// The app's bar over the sky.
const double storyBarHeight = 64;

/// The street under the bar when the page is at the top.
const double storyOpenHeight = 164;

/// The whole header once the page has scrolled: the bar and a short strip of the
/// story under it.
const double storyShortHeight = storyBarHeight + 112;

/// The page's rounded edge laid over the grass at the bottom.
const double _sheet = 16;

/// The top of the home page: the sales story playing under the app's bar (logo,
/// name and business unit; menu, search and notifications). Scrolling the page
/// shrinks the story into a short strip under the bar, so it can still be followed.
/// A sliver, for a [CustomScrollView].
class StoryHeader extends StatelessWidget {
  const StoryHeader({
    super.key,
    this.company,
    required this.onMenu,
    required this.onSearch,
    required this.onBell,
    this.unread = 0,
    this.page = AppColors.canvas,
    this.at,
  });

  final String? company;
  final VoidCallback onMenu, onSearch, onBell;
  final int unread;

  /// The colour of the page under the header, for its rounded edge.
  final Color page;

  /// Holds the story at one moment (for tests); null plays it.
  final double? at;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return SliverAppBar(
      pinned: true,
      expandedHeight: storyBarHeight + storyOpenHeight,
      collapsedHeight: storyShortHeight,
      toolbarHeight: storyBarHeight,
      backgroundColor: page,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      automaticallyImplyLeading: false,
      flexibleSpace: Stack(
        fit: StackFit.expand,
        children: [
          // The story under the bar; the bubbles may rise a little behind its lower edge.
          SalesStoryScene(at: at, top: top + storyBarHeight - 12, floor: _sheet),
          Positioned(
            left: 12,
            right: 12,
            top: top + 8,
            height: storyBarHeight - 12,
            child: StoryTopBar(company: company, onMenu: onMenu, onSearch: onSearch, onBell: onBell, unread: unread),
          ),
          // The page's rounded edge, over the grass.
          Positioned(
            left: 0,
            right: 0,
            bottom: -1,
            height: _sheet + 1,
            child: DecoratedBox(
              decoration: BoxDecoration(color: page, borderRadius: const BorderRadius.vertical(top: Radius.circular(_sheet))),
            ),
          ),
        ],
      ),
    );
  }
}

/// The app's bar: the logo with BridgeOne and the business unit in colour on a
/// frosted card, and menu, search and notifications in a frosted pill at the far right.
class StoryTopBar extends StatelessWidget {
  const StoryTopBar({super.key, this.company, required this.onMenu, required this.onSearch, required this.onBell, this.unread = 0});
  final String? company;
  final VoidCallback onMenu, onSearch, onBell;

  /// Unread notifications, counted in a red badge on the bell (99+ at most).
  final int unread;

  static const _frost = BoxDecoration(
    color: Color(0xE6FFFFFF),
    borderRadius: BorderRadius.all(Radius.circular(18)),
    border: Border.fromBorderSide(BorderSide(color: Color(0xCCFFFFFF), width: 1.2)),
    boxShadow: [BoxShadow(color: Color(0x1F0F172A), blurRadius: 16, offset: Offset(0, 6))],
  );

  @override
  Widget build(BuildContext context) {
    final unit = (company ?? '').trim();
    Widget gradientText(String text, List<Color> colours, TextStyle style) => ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (r) => LinearGradient(colors: colours).createShader(Offset.zero & r.size),
      child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style.copyWith(color: Colors.white)),
    );
    Widget button(Key key, IconData icon, String tip, Color colour, VoidCallback tap, {Widget? badge}) => Tooltip(
      message: tip,
      child: InkResponse(
        key: key,
        onTap: tap,
        radius: 22,
        child: Container(
          width: 38,
          height: 38,
          margin: const EdgeInsets.symmetric(horizontal: 2),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color.lerp(colour, Colors.white, 0.88)!, Color.lerp(colour, Colors.white, 0.74)!],
            ),
          ),
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              Icon(icon, size: 21, color: colour),
              if (badge != null) Positioned(top: -3, right: -4, child: badge),
            ],
          ),
        ),
      ),
    );
    final count = unread > 99 ? '99+' : '$unread';
    return Row(
      children: [
        // The name card on the left; the buttons pushed to the far right.
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.fromLTRB(5, 5, 14, 5),
              decoration: _frost,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(13), border: Border.all(color: AppColors.line)),
                    child: Image.asset(
                      'assets/brand/logo.png',
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const Icon(Icons.apartment_rounded, color: AppColors.accentStrong),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        gradientText('BridgeOne', const [Color(0xFF0EA5E9), Color(0xFF2563EB), Color(0xFF4F46E5)], const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, letterSpacing: 0.2, height: 1.15)),
                        if (unit.isNotEmpty && unit != 'Bridge One')
                          gradientText(unit, const [Color(0xFFF59E0B), Color(0xFFEA580C)], const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, letterSpacing: 0.2, height: 1.2)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Container(
          padding: const EdgeInsets.all(4),
          decoration: _frost.copyWith(borderRadius: BorderRadius.circular(30)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              button(const ValueKey('story-menu'), Icons.menu_rounded, 'Menu', const Color(0xFF4F46E5), onMenu),
              button(const ValueKey('story-search'), Icons.search_rounded, 'Search', const Color(0xFF0284C7), onSearch),
              button(
                const ValueKey('story-bell'),
                unread > 0 ? Icons.notifications_rounded : Icons.notifications_none_rounded,
                unread > 0 ? 'Notifications, $unread unread' : 'Notifications',
                const Color(0xFFEA580C),
                onBell,
                badge: unread > 0
                    ? Container(
                        key: const Key('unread-badge'),
                        constraints: const BoxConstraints(minWidth: 18),
                        height: 18,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: const Color(0xFFEF4444),
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: Colors.white, width: 1.5),
                        ),
                        child: Text(count, style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800, height: 1)),
                      )
                    : null,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
