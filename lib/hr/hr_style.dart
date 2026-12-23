import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme.dart';
import '../widgets/page_style.dart';

/// HR pages in the app's style (as the Sales, RTM and Menu pages): the light grey page, a white
/// band with the back button and a bold title, and white cards with a fine line.

/// The page behind everything.
const hrCanvas = pageCanvas;

/// The fine line round a card and under the title band.
const hrLine = pageLine;

/// A page title in the band.
const hrTitleStyle = pageTitleStyle;

/// A white card.
BoxDecoration hrCard([double radius = 20]) => pageCard(radius);

/// The light grey page.
typedef HrCanvas = PageCanvas;

/// The title band in a page's body.
typedef HrHeader = PageHeader;

/// The same band as a Scaffold's app bar.
class HrAppBar extends StatelessWidget implements PreferredSizeWidget {
  const HrAppBar(this.title, {super.key, this.actions, this.bottom});
  final String title;
  final List<Widget>? actions;
  final PreferredSizeWidget? bottom;

  @override
  Size get preferredSize => Size.fromHeight(66 + (bottom?.preferredSize.height ?? 0));

  @override
  Widget build(BuildContext context) => AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        foregroundColor: AppColors.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        toolbarHeight: 66,
        titleSpacing: 2,
        systemOverlayStyle: SystemUiOverlayStyle.dark,
        shape: const Border(bottom: BorderSide(color: hrLine)),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: hrTitleStyle),
        actions: actions == null ? null : [...actions!, const SizedBox(width: 6)],
        bottom: bottom,
      );
}
