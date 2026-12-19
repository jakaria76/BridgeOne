import 'package:flutter/material.dart';

import '../core/soft_background.dart';
import '../core/theme.dart';

void settingsToast(BuildContext context, String text, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), backgroundColor: error ? AppColors.danger : null));
}

Future<bool> settingsConfirm(BuildContext context, {required String title, required String text, required String action}) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(dialog, true), child: Text(action)),
        ],
      ),
    ) ??
    false;

/// A settings page: back button, title and an action over a list on the soft background.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.title, required this.children, this.subtitle, this.action, this.bottom}) : itemCount = 0, itemBuilder = null;

  /// For long lists: rows are built as they scroll in.
  const SettingsPage.list({super.key, required this.title, this.subtitle, this.action, required this.itemCount, required IndexedWidgetBuilder this.itemBuilder}) : children = const [], bottom = null;
  final String title;
  final String? subtitle;
  final Widget? action;

  /// A button that stays at the foot of the page.
  final Widget? bottom;
  final List<Widget> children;
  final int itemCount;
  final IndexedWidgetBuilder? itemBuilder;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              Container(
                color: Colors.white.withValues(alpha: 0.5),
                padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
                child: Row(children: [
                  IconButton(tooltip: 'Back', onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w500, color: AppColors.ink)),
                      if (subtitle != null) Text(subtitle!, style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted)),
                    ]),
                  ),
                  ?action,
                ]),
              ),
              Expanded(
                child: itemBuilder != null
                    ? ListView.builder(padding: EdgeInsets.fromLTRB(16, 16, 16, 20 + MediaQuery.paddingOf(context).bottom), itemCount: itemCount, itemBuilder: itemBuilder!)
                    // Not a lazy list: fields keep their place while the keyboard moves the page.
                    : SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(16, 16, 16, bottom == null ? 32 + MediaQuery.paddingOf(context).bottom : 16),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
                      ),
              ),
              if (bottom != null)
                Container(
                  color: Colors.white.withValues(alpha: 0.5),
                  padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + MediaQuery.paddingOf(context).bottom),
                  child: bottom,
                ),
            ]),
          ),
        ),
      );
}

class SettingsLabel extends StatelessWidget {
  const SettingsLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
        child: Text(text, style: const TextStyle(fontSize: 14, letterSpacing: 1, fontWeight: FontWeight.w500, color: AppColors.inkSoft)),
      );
}

/// Rows on one raised card, with a line between them.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), boxShadow: const [BoxShadow(color: Color(0x1A1E1B4B), blurRadius: 10, offset: Offset(0, 4))]),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Material(
            color: Colors.transparent,
            child: Ink(
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: [Color(0xFFF8F9FE), Color(0xFFE6EBFA)]),
                border: Border.all(color: Colors.white.withValues(alpha: 0.9)),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(children: [
                for (final (i, c) in children.indexed) ...[
                  if (i > 0) Divider(height: 1, color: AppColors.ink.withValues(alpha: 0.06)),
                  c,
                ],
              ]),
            ),
          ),
        ),
      );
}

class SettingsIcon extends StatelessWidget {
  const SettingsIcon(this.icon, this.color, {super.key});
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color.lerp(color, Colors.white, 0.18)!, color]),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Icon(icon, color: Colors.white, size: 22),
      );
}

/// A row: icon, name with what it is, its value, and an arrow or [trailing].
class SettingsRow extends StatelessWidget {
  const SettingsRow({super.key, required this.icon, required this.color, required this.text, this.caption, this.value, this.onTap, this.trailing, this.danger = false});
  final IconData icon;
  final Color color;
  final String text;
  final String? caption, value;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool danger;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Row(children: [
            SettingsIcon(icon, color),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(text, style: TextStyle(fontSize: 16, color: danger ? AppColors.danger : AppColors.ink, fontWeight: danger ? FontWeight.w600 : FontWeight.w400)),
                if (caption != null) Text(caption!, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
              ]),
            ),
            if (value != null) ...[
              const SizedBox(width: 8),
              ConstrainedBox(constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.36), child: Text(value!, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.end, style: const TextStyle(fontSize: 14.5, color: AppColors.inkSoft))),
            ],
            ?trailing,
            if (trailing == null && onTap != null && !danger) const Padding(padding: EdgeInsets.only(left: 4), child: Icon(Icons.chevron_right_rounded, color: AppColors.inkSoft, size: 22)),
          ]),
        ),
      );
}

/// A row with a switch.
class SettingsSwitch extends StatelessWidget {
  const SettingsSwitch({super.key, required this.icon, required this.color, required this.text, this.caption, required this.value, required this.onChanged});
  final IconData icon;
  final Color color;
  final String text;
  final String? caption;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => SwitchListTile(
        value: value,
        onChanged: onChanged,
        activeTrackColor: AppColors.accent,
        contentPadding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
        secondary: SettingsIcon(icon, color),
        title: Text(text, style: const TextStyle(fontSize: 16, color: AppColors.ink)),
        subtitle: caption == null ? null : Text(caption!, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
      );
}

/// A name and its value, nothing to press.
class SettingsFact extends StatelessWidget {
  const SettingsFact(this.label, this.value, {super.key});
  final String label, value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        child: Row(children: [
          Text(label, style: const TextStyle(fontSize: 15, color: AppColors.inkMuted)),
          const SizedBox(width: 12),
          Expanded(child: Text(value, textAlign: TextAlign.end, style: const TextStyle(fontSize: 15.5, color: AppColors.ink))),
        ]),
      );
}

/// Choices side by side; the picked one is filled.
class SettingsChoice<T> extends StatelessWidget {
  const SettingsChoice({super.key, required this.options, required this.value, required this.onPick});
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T> onPick;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(color: AppColors.accent.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(16)),
        child: Row(children: [
          for (final (v, label) in options)
            Expanded(
              child: Semantics(
                button: true,
                selected: v == value,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onPick(v),
                  child: Container(
                    height: 48,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: v != value
                        ? null
                        : BoxDecoration(
                            gradient: const LinearGradient(colors: [Color(0xFF3550E0), Color(0xFF5B3BE0)]),
                            borderRadius: BorderRadius.circular(13),
                            boxShadow: const [BoxShadow(color: Color(0x334338CA), blurRadius: 8, offset: Offset(0, 3))],
                          ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(label, style: TextStyle(fontSize: 15.5, fontWeight: v == value ? FontWeight.w600 : FontWeight.w400, color: v == value ? Colors.white : AppColors.inkSoft)),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      );
}

class SettingsNote extends StatelessWidget {
  const SettingsNote(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.75), borderRadius: BorderRadius.circular(18)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.info_rounded, size: 22, color: AppColors.inkSoft),
          const SizedBox(width: 14),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 15, height: 1.45, color: AppColors.inkSoft))),
        ]),
      );
}

/// A label above a rounded white field.
class SettingsField extends StatelessWidget {
  const SettingsField({super.key, required this.label, required this.controller, this.enabled = true, this.lines = 1, this.keyboard, required this.max, this.hidden = false, this.suffix, this.hint});
  final String label;
  final TextEditingController controller;
  final bool enabled;
  final int lines, max;
  final TextInputType? keyboard;

  /// Typed as dots, for passwords.
  final bool hidden;
  final Widget? suffix;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide(color: c, width: w));
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(left: 2, bottom: 8), child: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.inkSoft))),
        TextField(
          key: ValueKey(label),
          controller: controller,
          enabled: enabled,
          obscureText: hidden,
          enableSuggestions: !hidden,
          autocorrect: !hidden,
          minLines: lines == 1 ? 1 : 2,
          maxLines: lines == 1 ? 1 : lines + 1,
          maxLength: max,
          keyboardType: keyboard ?? (lines > 1 ? TextInputType.multiline : null),
          style: const TextStyle(fontSize: 16.5, color: AppColors.ink),
          decoration: InputDecoration(
            counterText: '',
            hintText: hint,
            suffixIcon: suffix,
            filled: true,
            fillColor: Colors.white.withValues(alpha: enabled ? 0.85 : 0.45),
            contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
            border: border(Colors.white),
            enabledBorder: border(Colors.white),
            disabledBorder: border(Colors.white),
            focusedBorder: border(AppColors.accent, 1.6),
          ),
        ),
      ]),
    );
  }
}
