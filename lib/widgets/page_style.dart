import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme.dart';
import 'menu_list.dart' show menuCanvas;

/// Pages in the app's style (Sales, HR, RTM and the Menu): the light grey page, a white band
/// with the back button and a bold title, and white cards with a fine line.

/// The page behind everything.
const pageCanvas = menuCanvas;

/// The fine line round a card and under the title band.
const pageLine = Color(0xFFEDF1F6);

/// A page title in the band.
const pageTitleStyle = TextStyle(fontSize: 23, fontWeight: FontWeight.w800, color: AppColors.ink, height: 1.2);

/// A white card.
BoxDecoration pageCard([double radius = 20]) => BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: pageLine),
      boxShadow: const [BoxShadow(color: Color(0x0F0F172A), blurRadius: 14, offset: Offset(0, 4))],
    );

/// The light grey page.
class PageCanvas extends StatelessWidget {
  const PageCanvas({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(value: SystemUiOverlayStyle.dark, child: Material(color: pageCanvas, child: child));
}

/// The title band in a page's body: back, the title and the page's actions. It reaches up under
/// the status bar when nothing above has taken that space.
class PageHeader extends StatelessWidget {
  const PageHeader({super.key, required this.title, this.trailing, this.onBack});
  final String title;
  final Widget? trailing;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(color: Colors.white, border: Border(bottom: BorderSide(color: pageLine))),
        padding: EdgeInsets.fromLTRB(6, MediaQuery.paddingOf(context).top + 10, 10, 10),
        child: Row(children: [
          IconButton(
            tooltip: 'Back',
            onPressed: onBack ?? () => Navigator.of(context).maybePop(),
            style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
            icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink),
          ),
          const SizedBox(width: 6),
          Expanded(child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: pageTitleStyle)),
          ?trailing,
        ]),
      );
}
