import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../inventory/inventory_widgets.dart' show InventoryChoice, pickInventory;
import '../sales/quotation_dialogs.dart' show SalesDialog;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart' show QuotationProblem;
import '../widgets/animated_logo.dart';
import 'customer_api.dart';

/// A territory of the sales area, or one of its bases when the login works only at that base.
typedef _Place = ({String territoryId, String? basePointId, String name, String path});

/// Add Customer from a sales form: the few fields needed to sell to someone new, saved as a
/// full Customer Profile of [officeId]. Pops the saved customer.
class AddCustomerDialog extends StatefulWidget {
  const AddCustomerDialog({super.key, required this.api, required this.scope, required this.officeId});
  final CustomerApi api;
  final SalesScope scope;
  final String officeId;

  static Future<({String id, String code})?> open(BuildContext context, {required CustomerApi api, required SalesScope scope, required String officeId}) =>
      showDialog(context: context, barrierDismissible: false, builder: (_) => AddCustomerDialog(api: api, scope: scope, officeId: officeId));

  @override
  State<AddCustomerDialog> createState() => _AddCustomerDialogState();
}

class _AddCustomerDialogState extends State<AddCustomerDialog> {
  final _name = TextEditingController(), _billing = TextEditingController(), _mobile = TextEditingController(), _address = TextEditingController();
  final _shipName = TextEditingController(), _shipAddress = TextEditingController();
  late final _all = [_name, _billing, _mobile, _address, _shipName, _shipAddress];
  CustomerFormOptions? _options;
  String? _loadError, _error;
  String? _groupId, _subGroupId, _priceId, _repId;
  _Place? _place;
  var _busy = false, _billingTouched = false;

  static final _phone = RegExp(r'^\+?[0-9()\-\s]{5,30}$');

  @override
  void initState() {
    super.initState();
    for (final c in _all) {
      c.addListener(() => setState(() => _error = null));
    }
    _load();
  }

  @override
  void dispose() {
    for (final c in _all) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final o = await widget.api.options(widget.scope);
      if (mounted) setState(() => _options = o);
    } on SalesException catch (e) {
      if (mounted) setState(() => _loadError = e.message);
    }
  }

  /// Only places of this login's sales area: a customer elsewhere could not be picked afterwards.
  List<_Place> get _places {
    final o = _options!;
    final area = widget.scope.area;
    final everywhere = area == null || area.wholeUnits.contains(widget.scope.unit.id);
    final inGroup = {for (final g in o.groups) if (_groupId != null && g.parentId == _groupId) ?g.territoryId};
    final names = {for (final t in o.territories) t.id: t.name};
    final all = <_Place>[
      for (final t in o.territories)
        if (everywhere || area.areas.contains(t.id)) (territoryId: t.id, basePointId: null, name: t.name, path: t.levels.map((l) => l.name).join(' › ')),
      if (!everywhere)
        for (final b in o.basePoints)
          if (area.points.contains(b.id) && !area.areas.contains(b.territoryId)) (territoryId: b.territoryId, basePointId: b.id, name: b.name, path: names[b.territoryId] ?? ''),
    ];
    final ofGroup = [for (final p in all) if (inGroup.contains(p.territoryId)) p];
    return ofGroup.isEmpty ? all : ofGroup;
  }

  ({bool filtered, List<SalesRep> reps}) get _reps => _options!.repsFor(_options!.chainOf(_place?.territoryId, _place?.basePointId), null);

  void _chooseGroup(String? id) => setState(() {
        _groupId = id;
        final sub = _options!.groups.where((g) => id != null && g.parentId == id && _place != null && g.territoryId == _place!.territoryId).firstOrNull;
        _subGroupId = sub?.id;
        if (sub == null) _place = null;
      });

  /// A territory brings the partner group and sub group that mirror it, as on the Customer Profile.
  void _choosePlace(_Place? p) => setState(() {
        _place = p;
        final subs = _options!.groups.where((g) => p != null && g.parentId != null && g.territoryId == p.territoryId);
        final sub = subs.where((g) => g.parentId == _groupId).firstOrNull ?? subs.firstOrNull;
        _subGroupId = sub?.id;
        if (sub != null) _groupId = sub.parentId;
        final next = _reps;
        if (next.filtered && !next.reps.any((r) => r.id == _repId)) _repId = null;
      });

  Future<void> _pick<T>(String title, List<InventoryChoice<T>> choices, bool picked, ValueChanged<T?> set) async {
    final got = await pickInventory<T>(context, title, choices, clearable: picked);
    if (got != null && mounted) set(got.value);
  }

  CustomerInput get _input => CustomerInput(
        officeId: widget.officeId,
        name: _name.text,
        billingName: _billing.text,
        mobile: _mobile.text,
        billingAddress: _address.text,
        groupId: _groupId,
        subGroupId: _subGroupId,
        priceListId: _priceId,
        territoryId: _place?.territoryId,
        basePointId: _place?.basePointId,
        salesPersonId: _repId,
        shipping: [if (_shipName.text.trim().isNotEmpty || _shipAddress.text.trim().isNotEmpty) ShippingAddress(outlet: _shipName.text, address: _shipAddress.text)],
      );

  bool get _mobileOk => _phone.hasMatch(_mobile.text.trim());
  bool get _valid => _mobileOk && CustomerApi.validate(_input) == null;

  Future<void> _save() async {
    if (_busy || !_valid) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final saved = await widget.api.save(widget.scope, _input);
      if (mounted) Navigator.of(context).pop(saved);
    } on SalesException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    }
  }

  Widget _text(TextEditingController c, String label, {bool required = false, int max = 150, int lines = 1, TextInputType? keyboard, String? error, ValueChanged<String>? onChanged}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          key: ValueKey('add-$label'),
          controller: c,
          maxLength: max,
          minLines: 1,
          maxLines: lines,
          keyboardType: keyboard,
          onChanged: onChanged,
          decoration: salesFieldDecoration(label, required: required).copyWith(counterText: '', errorText: error),
        ),
      );

  Widget _drop(String label, String? value, VoidCallback onTap) => KeyedSubtree(
        key: ValueKey('add-$label'),
        child: SalesTapField(label: label, value: value, icon: Icons.keyboard_arrow_down_rounded, onTap: onTap, compact: true),
      );

  Widget _pair(Widget a, Widget b) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: a), const SizedBox(width: 10), Expanded(child: b)]),
      );

  @override
  Widget build(BuildContext context) {
    final o = _options;
    return PopScope(
      canPop: !_busy,
      child: SalesDialog(
        title: 'Add Customer',
        footer: o == null ? null : SalesPrimaryButton(key: const Key('add-customer-save'), label: 'Add Customer', busy: _busy, onPressed: _valid ? _save : null),
        child: o == null
            ? SizedBox(height: 220, child: Center(child: _loadError == null ? const LogoLoader() : QuotationProblem(text: _loadError!, onRetry: _load)))
            : AbsorbPointer(absorbing: _busy, child: _form(o)),
      ),
    );
  }

  Widget _form(CustomerFormOptions o) {
    final rep = o.salesPersons.where((r) => r.id == _repId).firstOrNull;
    final mobile = _mobile.text.trim();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _text(_name, 'Partner Name', required: true, onChanged: (v) {
        if (!_billingTouched) _billing.text = v;
      }),
      _text(_billing, 'Partner Billing Name', required: true, onChanged: (v) => _billingTouched = v.isNotEmpty),
      _text(_mobile, 'Mobile Number', required: true, max: 30, keyboard: TextInputType.phone, error: mobile.length >= 5 && !_mobileOk ? 'Enter a valid mobile number.' : null),
      _text(_address, 'Address', max: 500, lines: 3),
      _pair(
        _drop('Select Partner Group', o.groupName(_groupId), () => _pick<String>('Partner Group', [for (final g in o.groups) if (g.parentId == null) (value: g.id, title: g.name, subtitle: null, search: '')], _groupId != null, _chooseGroup)),
        _drop('Select Price Type', o.priceLists.where((p) => p.id == _priceId).firstOrNull?.name,
            () => _pick<String>('Price Type', [for (final p in o.priceLists) (value: p.id, title: p.name, subtitle: null, search: '')], _priceId != null, (v) => setState(() => _priceId = v))),
      ),
      _pair(
        _drop('Select Territory', _place?.name, () => _pick<_Place>('Territory', [for (final p in _places) (value: p, title: p.name, subtitle: p.path.isEmpty ? null : p.path, search: '')], _place != null, _choosePlace)),
        _drop('Select Sales Rep', rep?.name,
            () => _pick<String>('Sales Rep', [for (final r in _reps.reps) (value: r.id, title: r.name, subtitle: [if (r.code.isNotEmpty) r.code, ?r.designation].join(' · '), search: r.code)], _repId != null, (v) => setState(() => _repId = v))),
      ),
      _text(_shipName, 'Shipping Name', max: 60),
      _text(_shipAddress, 'Shipping Address', max: 500, lines: 3, required: _shipName.text.trim().isNotEmpty),
      if (_error != null) Text(_error!, style: const TextStyle(color: AppColors.danger, height: 1.35)),
    ]);
  }
}
