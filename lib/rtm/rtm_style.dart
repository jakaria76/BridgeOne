import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../settings/settings_widgets.dart' show settingsCanvas;

/// RTM pages in the app's style (as the Sales, HR and Menu tabs and Settings): the light grey
/// page, a white band with the back button and a bold title, and white cards with a fine line.

/// The page behind everything.
const rtmCanvas = settingsCanvas;

/// The fine line round a card and under the title band.
const rtmLine = Color(0xFFEDF1F6);

/// A card's soft shadow.
const rtmShadow = BoxShadow(color: Color(0x0F0F172A), blurRadius: 14, offset: Offset(0, 4));

/// A page title in the band.
const rtmTitleStyle = TextStyle(fontSize: 23, fontWeight: FontWeight.w800, color: AppColors.ink, height: 1.2);

/// The title band.
const rtmHeaderDecoration = BoxDecoration(color: Colors.white, border: Border(bottom: BorderSide(color: rtmLine)));
const rtmHeaderPadding = EdgeInsets.fromLTRB(6, 10, 10, 10);

/// A white card.
BoxDecoration rtmCard([double radius = 20]) => BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: rtmLine),
      boxShadow: const [rtmShadow],
    );

/// The light grey page.
class RtmCanvas extends StatelessWidget {
  const RtmCanvas({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(color: rtmCanvas, child: child);
}

/// The title band: back, the title and the page's actions.
class RtmHeader extends StatelessWidget {
  const RtmHeader({super.key, required this.title, this.trailing, this.onBack});
  final String title;
  final Widget? trailing;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) => Container(
        decoration: rtmHeaderDecoration,
        padding: rtmHeaderPadding,
        child: Row(children: [
          IconButton(
            tooltip: 'Back',
            onPressed: onBack ?? () => Navigator.of(context).maybePop(),
            style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
            icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink),
          ),
          const SizedBox(width: 6),
          Expanded(child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: rtmTitleStyle)),
          ?trailing,
        ]),
      );
}
