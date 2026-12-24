import 'package:flutter/material.dart';

import '../core/theme.dart';
import 'page_style.dart';

/// The parts the dashboards (Accounts, Inventory, Payroll) are built from: a deep blue headline
/// card, white figure tiles and white sections with a fine line. The figures carry the colour;
/// the cards stay plain.

const dashNavy = Color(0xFF0F2A5F);
const dashBlue = Color(0xFF1D4ED8);
const dashGreen = Color(0xFF059669);
const dashRed = Color(0xFFDC2626);
const dashAmber = Color(0xFFD97706);
const dashViolet = Color(0xFF7C3AED);
const dashTeal = Color(0xFF0E7490);
const dashMuted = Color(0xFF64748B);
const dashTrack = Color(0xFFEDF1F7);

const _shadow = [BoxShadow(color: Color(0x0F0F172A), blurRadius: 14, offset: Offset(0, 4))];

/// The headline: a label, one big figure and up to three smaller ones under a line.
class DashHero extends StatelessWidget {
  const DashHero({super.key, required this.label, required this.value, this.caption, this.icon = Icons.insights_rounded, this.stats = const [], this.onTap});
  final String label, value;
  final String? caption;
  final IconData icon;
  final List<(String, String)> stats;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [dashNavy, Color(0xFF1E3A8A)]),
          boxShadow: const [BoxShadow(color: Color(0x330F2A5F), blurRadius: 18, offset: Offset(0, 8))],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Color(0xFFC7D2FE))),
                      if (caption != null) Text(caption!, style: const TextStyle(fontSize: 12.5, color: Color(0xFF93A4D6))),
                    ]),
                  ),
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                    child: Icon(icon, color: Colors.white, size: 22),
                  ),
                ]),
                const SizedBox(height: 8),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(value, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: -0.5)),
                ),
                if (stats.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Container(height: 1, color: Colors.white.withValues(alpha: 0.14)),
                  const SizedBox(height: 12),
                  IntrinsicHeight(
                    child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      for (final (i, (l, v)) in stats.indexed) ...[
                        if (i > 0) Container(width: 1, margin: const EdgeInsets.symmetric(horizontal: 10), color: Colors.white.withValues(alpha: 0.14)),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(l, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xFF93A4D6))),
                            const SizedBox(height: 2),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(v, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white)),
                            ),
                          ]),
                        ),
                      ],
                    ]),
                  ),
                ],
              ]),
            ),
          ),
        ),
      );
}

/// A white tile: a label, its figure, a tinted icon and a line under it.
class DashStat extends StatelessWidget {
  const DashStat({super.key, required this.label, required this.value, required this.icon, required this.color, this.note, this.valueColor});
  final String label, value;
  final IconData icon;
  final Color color;
  final String? note;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18), border: Border.all(color: pageLine), boxShadow: _shadow),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: dashMuted))),
            const SizedBox(width: 6),
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(color: color.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, size: 18, color: color),
            ),
          ]),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: valueColor ?? AppColors.ink)),
          ),
          if (note != null) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: color.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(20)),
              child: Text(note!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color)),
            ),
          ],
        ]),
      );
}

/// Tiles two to a row, each row as tall as its tallest tile.
class DashGrid extends StatelessWidget {
  const DashGrid({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(children: [
          for (var i = 0; i < children.length; i += 2) ...[
            if (i > 0) const SizedBox(height: 10),
            IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: children[i]),
                const SizedBox(width: 10),
                Expanded(child: i + 1 < children.length ? children[i + 1] : const SizedBox()),
              ]),
            ),
          ],
        ]),
      );
}

/// A small heading over a group of tiles.
class DashHeading extends StatelessWidget {
  const DashHeading(this.title, {super.key, this.caption});
  final String title;
  final String? caption;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 2, 2, 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(child: Text(title, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: AppColors.ink))),
          if (caption != null) Flexible(child: Text(caption!, textAlign: TextAlign.end, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: dashMuted))),
        ]),
      );
}

/// A white section: a title, a line under it, then its content.
class DashSection extends StatelessWidget {
  const DashSection({super.key, required this.title, this.subtitle, this.icon, this.color = dashBlue, this.trailing, required this.child});
  final String title;
  final String? subtitle;
  final IconData? icon;
  final Color color;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 14),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20), border: Border.all(color: pageLine), boxShadow: _shadow),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
            child: Row(children: [
              if (icon != null) ...[
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(color: color.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(10)),
                  child: Icon(icon, size: 19, color: color),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                  if (subtitle != null) Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: dashMuted)),
                ]),
              ),
              ?trailing,
            ]),
          ),
          const Divider(height: 1, color: pageLine),
          Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 14), child: child),
        ]),
      );
}

/// A rounded bar of [share] (0–1) in [color].
class DashBar extends StatelessWidget {
  const DashBar({super.key, required this.share, required this.color, this.height = 8});
  final double share, height;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        height: height,
        width: double.infinity,
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(color: dashTrack, borderRadius: BorderRadius.circular(height)),
        child: share <= 0
            ? null
            : FractionallySizedBox(
                widthFactor: share.clamp(0.02, 1).toDouble(),
                child: DecoratedBox(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(height)), child: const SizedBox.expand()),
              ),
      );
}

/// Parts of one whole in a single bar, each in its colour.
class DashStackBar extends StatelessWidget {
  const DashStackBar({super.key, required this.parts, this.height = 12});
  final List<(double, Color)> parts;
  final double height;

  @override
  Widget build(BuildContext context) {
    final shown = [for (final p in parts) if (p.$1 > 0) p];
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: SizedBox(
        height: height,
        child: shown.isEmpty
            ? const ColoredBox(color: dashTrack)
            : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final (i, (v, c)) in shown.indexed) ...[
                  if (i > 0) const SizedBox(width: 2),
                  Expanded(flex: (v * 1000).round().clamp(1, 1 << 30), child: ColoredBox(color: c)),
                ],
              ]),
      ),
    );
  }
}

/// A coloured dot and its label.
class DashDot extends StatelessWidget {
  const DashDot(this.color, this.text, {super.key});
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 6),
        Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: dashMuted))),
      ]);
}

/// The period and office over a dashboard, as a tappable chip that opens the filter.
class DashFilterChip extends StatelessWidget {
  const DashFilterChip({super.key, required this.text, required this.onTap});
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Material(
            color: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30), side: const BorderSide(color: pageLine)),
            child: InkWell(
              borderRadius: BorderRadius.circular(30),
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 40),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.calendar_today_rounded, size: 16, color: dashBlue),
                    const SizedBox(width: 8),
                    Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.ink))),
                    const SizedBox(width: 6),
                    const Icon(Icons.expand_more_rounded, size: 18, color: dashMuted),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
}

/// Nothing to show in a section.
class DashEmpty extends StatelessWidget {
  const DashEmpty(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 22),
        child: Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13.5, color: dashMuted)),
      );
}
