import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../widgets/animated_logo.dart';
import 'quotation_api.dart';
import 'quotation_form_screen.dart' show salesFieldDecoration;

/// A white dialog with its title and an X, a body that scrolls, and an optional [footer] below it.
class SalesDialog extends StatelessWidget {
  const SalesDialog({super.key, required this.title, required this.child, this.footer});
  final String title;
  final Widget child;
  final Widget? footer;

  @override
  Widget build(BuildContext context) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 32),
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 8, 4),
            child: Row(children: [
              Expanded(child: Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: AppColors.ink))),
              IconButton(tooltip: 'Close', onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.close_rounded, color: AppColors.inkSoft)),
            ]),
          ),
          Flexible(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 12), child: child)),
          if (footer != null) Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), child: footer),
        ]),
      );
}

/// Shipping Details of the picked customer: who and where the quotation is billed to (typed over
/// for this quotation only) and, to read, the customer's saved shipping addresses.
class QuotationShippingDialog extends StatefulWidget {
  const QuotationShippingDialog({super.key, required this.api, required this.scope, required this.customerId, required this.address, required this.person, required this.contactNo, required this.mobile});
  final QuotationApi api;
  final SalesScope scope;
  final String customerId;
  final TextEditingController address, person, contactNo, mobile;

  @override
  State<QuotationShippingDialog> createState() => _QuotationShippingDialogState();
}

class _QuotationShippingDialogState extends State<QuotationShippingDialog> {
  List<QuotationShipping>? _shipping;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final list = await widget.api.shippingAddresses(widget.scope, widget.customerId);
      if (mounted) setState(() => _shipping = list);
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Widget _field(TextEditingController c, String label, int max, {TextInputType? keyboard, int lines = 1}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          key: ValueKey('ship-$label'),
          controller: c,
          maxLength: max,
          minLines: 1,
          maxLines: lines,
          keyboardType: keyboard,
          decoration: salesFieldDecoration(label).copyWith(counterText: ''),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final list = _shipping;
    return SalesDialog(
      title: 'Shipping Details',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _field(widget.address, 'Billing Address', 500, lines: 3),
        _field(widget.person, 'Billing Contact Person', 150),
        _field(widget.contactNo, 'Billing Contact No', 30, keyboard: TextInputType.phone),
        _field(widget.mobile, 'Contact To (Mobile no.)', 30, keyboard: TextInputType.phone),
        const Text('Shipping Address', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
        const SizedBox(height: 6),
        if (_error != null)
          Row(children: [
            Expanded(child: Text(_error!, style: const TextStyle(color: AppColors.danger))),
            TextButton(onPressed: _load, child: const Text('Retry')),
          ])
        else if (list == null)
          const SizedBox(height: 64, child: Center(child: LogoLoader()))
        else if (list.isEmpty)
          const Text('No shipping address on the Customer Profile.', style: TextStyle(fontSize: 14, color: AppColors.inkMuted))
        else
          for (final s in list)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.location_on_rounded, size: 19, color: AppColors.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (s.label.isNotEmpty) Text(s.label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.inkSoft)),
                    Text(s.address, style: const TextStyle(fontSize: 14.5, height: 1.35, color: AppColors.ink)),
                    if (s.contact.isNotEmpty) Text(s.contact, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                  ]),
                ),
              ]),
            ),
      ]),
    );
  }
}

/// Other Options of a quotation: subject, reference, type, the remarks printed above and below
/// the items, and its terms & conditions.
class QuotationOptionsDialog extends StatefulWidget {
  const QuotationOptionsDialog({super.key, required this.subject, required this.reference, required this.remarksBody, required this.remarksFooter, required this.type, required this.terms, required this.onType, required this.onTerms});
  final TextEditingController subject, reference, remarksBody, remarksFooter;
  final String type;
  final List<QuotationTerm> terms;
  final ValueChanged<String> onType;
  final ValueChanged<List<QuotationTerm>> onTerms;

  @override
  State<QuotationOptionsDialog> createState() => _QuotationOptionsDialogState();
}

class _QuotationOptionsDialogState extends State<QuotationOptionsDialog> {
  late final _terms = [for (final t in widget.terms) (text: TextEditingController(text: t.text), optional: ValueNotifier(t.optional))];
  final _removed = <({TextEditingController text, ValueNotifier<bool> optional})>[];

  @override
  void dispose() {
    for (final t in [..._terms, ..._removed]) {
      t.text.dispose();
      t.optional.dispose();
    }
    super.dispose();
  }

  /// Empty lines are left out, as in the ERP.
  void _changed() => widget.onTerms([
        for (final t in _terms)
          if (t.text.text.trim().isNotEmpty) QuotationTerm(text: t.text.text.trim(), optional: t.optional.value),
      ]);

  Widget _field(TextEditingController c, String label, int max, {int lines = 1}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          key: ValueKey('option-$label'),
          controller: c,
          maxLength: max,
          minLines: 1,
          maxLines: lines,
          decoration: salesFieldDecoration(label).copyWith(counterText: ''),
        ),
      );

  @override
  Widget build(BuildContext context) => SalesDialog(
        title: 'Other Options',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _field(widget.subject, 'Subject', 300, lines: 2),
          _field(widget.reference, 'Reference', 150),
          DropdownButtonFormField<String>(
            initialValue: widget.type,
            isExpanded: true,
            decoration: salesFieldDecoration('Quotation Type'),
            items: [for (final t in QuotationApi.types) DropdownMenuItem(value: t, child: Text(t))],
            onChanged: (v) => widget.onType(v!),
          ),
          const SizedBox(height: 12),
          _field(widget.remarksBody, 'Remarks above the items', 4000, lines: 5),
          _field(widget.remarksFooter, 'Remarks below the items', 4000, lines: 5),
          const Text('Terms & Conditions', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
          const SizedBox(height: 8),
          for (final (i, t) in _terms.indexed)
            Padding(
              key: ObjectKey(t.text),
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                SizedBox(width: 24, child: Text('${i + 1}.', style: const TextStyle(color: AppColors.inkMuted))),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    TextField(
                      controller: t.text,
                      maxLength: 1000,
                      minLines: 1,
                      maxLines: 4,
                      onChanged: (_) => _changed(),
                      style: const TextStyle(fontSize: 14.5),
                      decoration: const InputDecoration(hintText: 'Write a term or condition', counterText: '', isDense: true),
                    ),
                    InkWell(
                      onTap: () {
                        setState(() => t.optional.value = !t.optional.value);
                        _changed();
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(t.optional.value ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded, size: 19, color: t.optional.value ? AppColors.accent : AppColors.inkMuted),
                          const SizedBox(width: 6),
                          const Text('Optional', style: TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                        ]),
                      ),
                    ),
                  ]),
                ),
                IconButton(
                  tooltip: 'Remove term ${i + 1}',
                  onPressed: () {
                    setState(() => _removed.add(_terms.removeAt(i)));
                    _changed();
                  },
                  icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger, size: 20),
                ),
              ]),
            ),
          if (_terms.length < QuotationApi.maxTerms)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() => _terms.add((text: TextEditingController(), optional: ValueNotifier(false)))),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add Term'),
              ),
            ),
        ]),
      );
}
