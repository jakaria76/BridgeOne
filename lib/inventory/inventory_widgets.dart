import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, salesFieldDecoration;
import '../sales/quotation_screen.dart' show QuotationHeader, QuotationProblem, quotationQty;
import '../sales/sales_pricing.dart' show round3;
import '../widgets/animated_logo.dart';
import 'transfer_request_api.dart';

/// A stock figure: "1,234.50".
String transferQty(double v) => taka(v).replaceFirst('৳ ', '');

/// A quantity as it is stored: at least 2 decimals, the 3rd only when there is one.
String inventoryFigure(double v) {
  final [whole, part] = v.abs().toStringAsFixed(3).split('.');
  final grouped = whole.replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');
  return '${v < -0.0005 ? '-' : ''}$grouped.${part.endsWith('0') ? part.substring(0, 2) : part}';
}

/// A message over a form, above its save bar so that Save stays within reach.
void inventoryToast(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating, margin: const EdgeInsets.fromLTRB(12, 0, 12, 84)));

/// A white card with a pale blue inside.
class InventorySurface extends StatelessWidget {
  const InventorySurface({super.key, required this.child, this.padding = const EdgeInsets.all(10)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20), boxShadow: const [BoxShadow(color: Color(0x1F1E1B4B), blurRadius: 10, offset: Offset(0, 4))]),
        child: Container(
          width: double.infinity,
          padding: padding,
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), gradient: const LinearGradient(colors: [Colors.white, Color(0xFFDDE8FD)], begin: Alignment.topCenter, end: Alignment.bottomCenter)),
          child: child,
        ),
      );
}

/// Labelled figures on a light panel, at most three in a row.
class InventoryFigures extends StatelessWidget {
  const InventoryFigures(this.figures, {super.key, this.highlight});
  final List<(String, String)> figures;

  /// The label of the figure that stands out.
  final String? highlight;

  @override
  Widget build(BuildContext context) {
    final columns = figures.length < 3 ? figures.length : 3;
    return Container(
      decoration: BoxDecoration(color: const Color(0xFFF0F4FF), borderRadius: BorderRadius.circular(12)),
      child: Column(children: [
        for (var at = 0; at < figures.length; at += columns)
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (var i = at; i < at + columns; i++)
              Expanded(
                child: i >= figures.length
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(figures[i].$1, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(figures[i].$2, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: figures[i].$1 == highlight ? const Color(0xFFB45309) : AppColors.ink))),
                        ]),
                      ),
              ),
          ]),
      ]),
    );
  }
}

/// A titled card of a form.
class InventoryCard extends StatelessWidget {
  const InventoryCard({super.key, required this.title, required this.children, this.trailing});
  final String title;
  final Widget? trailing;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => InventorySurface(
        padding: const EdgeInsets.fromLTRB(10, 12, 10, 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [Expanded(child: Text(title, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600, color: AppColors.ink))), ?trailing]),
          const Divider(height: 18, color: Color(0xFFE6EAF4)),
          for (final c in children) Padding(padding: const EdgeInsets.only(bottom: 12), child: c),
        ]),
      );
}

/// A document in full: its cards one under another.
class InventoryDetailsPage extends StatelessWidget {
  const InventoryDetailsPage({super.key, required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.dark,
          child: SoftBackground(
            child: SafeArea(
              bottom: false,
              child: Column(children: [
                QuotationHeader(title: title),
                Expanded(
                  child: ListView.separated(
                    padding: EdgeInsets.fromLTRB(12, 18, 12, 24 + MediaQuery.paddingOf(context).bottom),
                    itemCount: children.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (_, i) => children[i],
                  ),
                ),
              ]),
            ),
          ),
        ),
      );
}

/// A label at the left and its value at the right.
class InventoryInfo extends StatelessWidget {
  const InventoryInfo(this.label, this.value, {super.key});
  final String label, value;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (_, box) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // The label takes what it needs, up to 60%; a longer one wraps.
        ConstrainedBox(constraints: BoxConstraints(maxWidth: box.maxWidth * 0.6), child: Text(label, style: const TextStyle(fontSize: 14, color: AppColors.inkSoft))),
        const SizedBox(width: 12),
        Expanded(child: Text(value, textAlign: TextAlign.right, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500, color: AppColors.ink))),
      ]));
}

/// A quiet button inside a card.
class InventoryLightButton extends StatelessWidget {
  const InventoryLightButton({super.key, required this.label, required this.icon, required this.onPressed});
  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Material(
        color: const Color(0xFFEFF4FF),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onPressed,
          child: SizedBox(
            height: 48,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, size: 20, color: AppColors.ink),
              const SizedBox(width: 8),
              Text(label, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w500, color: AppColors.ink)),
            ]),
          ),
        ),
      );
}

/// "Reset", beside a filter's main button.
class InventoryResetButton extends StatelessWidget {
  const InventoryResetButton({super.key, required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52), foregroundColor: AppColors.inkSoft, side: const BorderSide(color: AppColors.line), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
        child: const Text('Reset'),
      );
}

/// An added item of a form, with its [stock] (null = not known).
class InventoryLineTile extends StatelessWidget {
  const InventoryLineTile({super.key, required this.line, required this.stock, required this.onQty, required this.onRemove});
  final TransferRequestLine line;
  final double? stock;
  final VoidCallback onQty, onRemove;

  @override
  Widget build(BuildContext context) {
    final l = line, have = stock;
    final short = have != null && have + 1e-9 < l.qty;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 0, 8),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
            Text([l.code, ?l.remarks].join(' · '), style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
            if (have != null) Text(short ? 'Only ${transferQty(have)} in stock' : 'Stock ${transferQty(have)}', style: TextStyle(fontSize: 12.5, color: short ? AppColors.danger : AppColors.inkMuted)),
          ]),
        ),
        TextButton(onPressed: onQty, child: Text('${quotationQty(l.qty)} ${l.uom}', style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700))),
        IconButton(tooltip: 'Remove', onPressed: onRemove, icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger)),
      ]),
    );
  }
}

/// A page's tabs, which scroll sideways when they do not fit.
class InventoryTabs extends StatelessWidget {
  const InventoryTabs({super.key, required this.labels, required this.selected, required this.onSelect});
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.5), border: const Border(top: BorderSide(color: Colors.white), bottom: BorderSide(color: Colors.white))),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.only(left: 6),
          child: Row(children: [
            for (final (i, label) in labels.indexed)
              InkWell(
                onTap: () => onSelect(i),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: i == selected ? AppColors.accent : Colors.transparent, width: 2.5))),
                  child: Text(label, style: TextStyle(fontSize: 14.5, fontWeight: i == selected ? FontWeight.w600 : FontWeight.w500, color: i == selected ? AppColors.accent : AppColors.inkSoft)),
                ),
              ),
          ]),
        ),
      );
}

/// A list's search field, with its filter button when it has filters.
class InventorySearchBar extends StatelessWidget {
  const InventorySearchBar({super.key, required this.controller, required this.hint, required this.onChanged, this.onFilter, this.filtered = false});
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;
  final VoidCallback? onFilter;

  /// A dot on the button shows that the list is narrowed.
  final bool filtered;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        child: Row(children: [
          Expanded(
            child: TextField(
              controller: controller,
              onChanged: onChanged,
              decoration: InputDecoration(
                hintText: hint,
                prefixIcon: const Icon(Icons.search_rounded),
                fillColor: Colors.white.withValues(alpha: 0.85),
                contentPadding: const EdgeInsets.symmetric(vertical: 16),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: Colors.white)),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: AppColors.accent)),
              ),
            ),
          ),
          if (onFilter != null) ...[
            const SizedBox(width: 10),
            Material(
              color: Colors.white.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(18),
              child: InkWell(
                onTap: onFilter,
                borderRadius: BorderRadius.circular(18),
                child: SizedBox(
                  width: 56,
                  height: 56,
                  child: Tooltip(message: 'Filter', child: Center(child: Badge(isLabelVisible: filtered, child: const Icon(Icons.tune_rounded, color: AppColors.accent)))),
                ),
              ),
            ),
          ],
        ]),
      );
}

/// A requisition or issue in a list, with its [links] at the bottom right.
class InventoryDocumentCard extends StatelessWidget {
  const InventoryDocumentCard({super.key, required this.number, this.pill, required this.subtitle, required this.party, required this.notes, required this.links});
  final String number, subtitle, party;
  final Widget? pill;

  /// Remarks and the like; empty ones are left out.
  final List<String> notes;
  final List<Widget> links;

  @override
  Widget build(BuildContext context) {
    const soft = TextStyle(fontSize: 13.5, color: AppColors.inkSoft);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 10, 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white),
        gradient: const LinearGradient(colors: [Colors.white, Color(0xFFDDE8FD)], begin: Alignment.topLeft, end: Alignment.bottomRight),
        boxShadow: const [BoxShadow(color: Color(0x1F1E1B4B), blurRadius: 10, offset: Offset(0, 4))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(number, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink))),
          ?pill,
        ]),
        Text(subtitle, style: soft),
        const SizedBox(height: 10),
        Text(party, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.ink)),
        for (final n in notes)
          if (n.isNotEmpty) Text(n, style: soft),
        const SizedBox(height: 10),
        Wrap(alignment: WrapAlignment.end, children: links),
      ]),
    );
  }
}

/// A text link with an icon, as on [InventoryDocumentCard].
class InventoryLink extends StatelessWidget {
  const InventoryLink(this.label, this.icon, this.onPressed, {super.key, this.color = AppColors.accent});
  final String label;
  final IconData icon;

  /// Null greys it out.
  final VoidCallback? onPressed;
  final Color color;

  @override
  Widget build(BuildContext context) => TextButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 20),
        label: Text(label, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500)),
        style: TextButton.styleFrom(foregroundColor: color, disabledForegroundColor: AppColors.inkMuted),
      );
}

/// A quantity typed into a form.
class InventoryQtyField extends StatelessWidget {
  const InventoryQtyField({super.key, required this.controller, required this.uom, this.onChanged, this.hint = '0'});
  final String hint;
  final TextEditingController controller;
  final String? uom;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        onChanged: onChanged,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [inventoryQtyInput],
        decoration: InputDecoration(
          hintText: hint,
          suffixText: uom,
          fillColor: Colors.white.withValues(alpha: 0.85),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Color(0xFFDDE6F5))),
        ),
      );
}

/// The bar under a form: the total quantity and the save button.
class InventorySaveBar extends StatelessWidget {
  const InventorySaveBar({super.key, this.label = 'Total Qty', required this.total, required this.saving, required this.onSave, this.onSaveNew, this.savingNew = false});
  final String label;

  /// Null when nothing is entered yet.
  final double? total;
  final bool saving;

  /// Null while the form cannot be saved.
  final VoidCallback? onSave;

  /// Adds "Save & New"; [savingNew] when that is the button at work.
  final VoidCallback? onSaveNew;
  final bool savingNew;

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.fromLTRB(12, 10, 12, 10 + MediaQuery.paddingOf(context).bottom),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.75), border: const Border(top: BorderSide(color: Colors.white))),
        child: Row(children: [
          SizedBox(
            width: onSaveNew == null ? 104 : 76,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
              if (total != null)
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(inventoryFigure(total!), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink)),
                ),
            ]),
          ),
          const SizedBox(width: 10),
          if (onSaveNew != null) ...[
            Expanded(
              child: OutlinedButton(
                onPressed: saving ? null : onSaveNew,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  backgroundColor: Colors.white,
                  foregroundColor: AppColors.ink,
                  side: BorderSide.none,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                ),
                child: saving && savingNew ? const LogoLoader(size: 26) : const FittedBox(child: Text('Save & New', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500))),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(child: SalesPrimaryButton(label: 'Save', busy: saving && !savingNew, onPressed: saving ? null : onSave)),
        ]),
      );
}

/// A status in its colour.
class InventoryPill extends StatelessWidget {
  const InventoryPill(this.text, this.color, {super.key});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
        child: Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color)),
      );
}

/// One of [options]; a "None" row clears the field when [clearable].
Future<({T? value})?> pickInventory<T>(BuildContext context, String title, List<InventoryChoice<T>> options, {bool clearable = false}) {
  FocusScope.of(context).unfocus();
  return showModalBottomSheet<({T? value})>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (_) => _PickSheet<T>(title: title, options: options, clearable: clearable),
  );
}

/// Up to 11 digits and 3 decimals, as the quantity is stored.
final inventoryQtyInput = TextInputFormatter.withFunction((before, after) => RegExp(r'^\d{0,11}(\.\d{0,3})?$').hasMatch(after.text) ? after : before);

class InventoryQtyDialog extends StatefulWidget {
  const InventoryQtyDialog({super.key, required this.name, required this.uom, required this.qty});
  final String name, uom;
  final double qty;

  @override
  State<InventoryQtyDialog> createState() => _InventoryQtyDialogState();
}

class _InventoryQtyDialogState extends State<InventoryQtyDialog> {
  late final _qty = TextEditingController(text: quotationQty(widget.qty));

  @override
  void dispose() {
    _qty.dispose();
    super.dispose();
  }

  void _set() {
    final v = double.tryParse(_qty.text.trim()) ?? 0;
    if (v > 0) Navigator.pop(context, round3(v));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.name, style: const TextStyle(fontSize: 17)),
        content: TextField(
          controller: _qty,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [inventoryQtyInput],
          onSubmitted: (_) => _set(),
          decoration: salesFieldDecoration('Quantity').copyWith(suffixText: widget.uom),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')), FilledButton(onPressed: _set, child: const Text('Set'))],
      );
}

/// [search] is also looked in, but not shown.
typedef InventoryChoice<T> = ({T value, String title, String? subtitle, String search});

class _PickSheet<T> extends StatefulWidget {
  const _PickSheet({required this.title, required this.options, required this.clearable});
  final String title;
  final List<InventoryChoice<T>> options;
  final bool clearable;

  @override
  State<_PickSheet<T>> createState() => _PickSheetState<T>();
}

class _PickSheetState<T> extends State<_PickSheet<T>> {
  var _term = '';

  @override
  Widget build(BuildContext context) {
    final searchable = widget.options.length > 8;
    final shown = _term.isEmpty ? widget.options : widget.options.where((o) => '${o.title}\n${o.subtitle ?? ''}\n${o.search}'.toLowerCase().contains(_term)).toList();
    final none = widget.clearable && _term.isEmpty ? 1 : 0;
    final list = shown.isEmpty && none == 0
        ? const Padding(padding: EdgeInsets.all(24), child: Text('Nothing found', textAlign: TextAlign.center, style: TextStyle(color: AppColors.inkMuted)))
        : ListView.separated(
            shrinkWrap: !searchable,
            itemCount: shown.length + none,
            separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.line),
            itemBuilder: (_, i) {
              if (i < none) return ListTile(title: const Text('None', style: TextStyle(color: AppColors.inkMuted)), onTap: () => Navigator.pop<({T? value})>(context, (value: null)));
              final o = shown[i - none];
              return ListTile(title: Text(o.title), subtitle: o.subtitle == null ? null : Text(o.subtitle!), onTap: () => Navigator.pop<({T? value})>(context, (value: o.value)));
            },
          );
    final height = MediaQuery.sizeOf(context).height;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 12 + MediaQuery.viewInsetsOf(context).bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: height * 0.7),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(widget.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(height: 10),
            if (searchable) ...[
              TextField(onChanged: (v) => setState(() => _term = v.trim().toLowerCase()), decoration: const InputDecoration(hintText: 'Search', prefixIcon: Icon(Icons.search_rounded))),
              const SizedBox(height: 6),
              Expanded(child: list),
            ] else
              Flexible(child: list),
          ]),
        ),
      ),
    );
  }
}

/// The employees, A–Z; from 3 letters only those whose name or phone matches.
class InventoryPersonDialog extends StatefulWidget {
  const InventoryPersonDialog({super.key, required this.load, required this.clearable});
  final Future<List<TransferPerson>> Function() load;

  /// Someone is chosen already: "All Persons" clears that.
  final bool clearable;

  @override
  State<InventoryPersonDialog> createState() => _InventoryPersonDialogState();
}

class _InventoryPersonDialogState extends State<InventoryPersonDialog> {
  final _scroll = ScrollController();
  List<TransferPerson>? _people;
  String? _error;
  var _term = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final people = await widget.load();
      if (mounted) setState(() => _people = people);
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Widget _row(String text, TransferPerson? person) => InkWell(
        onTap: () => Navigator.pop<({TransferPerson? person})>(context, (person: person)),
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 15), child: Text(text, style: const TextStyle(fontSize: 15.5, color: AppColors.ink))),
      );

  Widget _list(List<TransferPerson> people) {
    final searching = _term.length >= 3;
    final shown = searching ? people.where((p) => p.label.toLowerCase().contains(_term)).toList() : people;
    final all = widget.clearable && !searching ? 1 : 0;
    if (shown.length + all == 0) return const Center(child: Text('No person found', style: TextStyle(color: AppColors.inkMuted)));
    return Scrollbar(
      controller: _scroll,
      thumbVisibility: true,
      child: ListView.separated(
        controller: _scroll,
        itemCount: shown.length + all,
        separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.line),
        itemBuilder: (_, i) => i < all ? _row('All Persons', null) : _row(shown[i - all].label, shown[i - all]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final people = _people;
    return Dialog(
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(children: [
          TextField(
            onChanged: (v) => setState(() => _term = v.trim().toLowerCase()),
            decoration: InputDecoration(
              hintText: 'Type minimum 3 characters',
              prefixIcon: const Icon(Icons.search_rounded),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: AppColors.line)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: AppColors.accent)),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _error != null
                ? Center(child: QuotationProblem(text: _error!, onRetry: _load))
                : people == null
                    ? const Center(child: LogoLoader())
                    : _list(people),
          ),
        ]),
      ),
    );
  }
}
