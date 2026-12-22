import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/place.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../inventory/inventory_widgets.dart' show InventoryChoice, pickInventory;
import '../inventory/purchase_form_screen.dart' show purchaseMoneyInput;
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart' show QuotationHeader, QuotationProblem;
import '../widgets/animated_logo.dart';
import 'customer_api.dart';

/// "23.781060,90.401349", or a message.
typedef GpsReader = Future<String> Function();
Future<String> _readGps() async {
  final p = await locateMe();
  return '${p.lat.toStringAsFixed(6)},${p.lng.toStringAsFixed(6)}';
}

final _percentInput = TextInputFormatter.withFunction((before, after) => RegExp(r'^\d{0,3}(\.\d{0,2})?$').hasMatch(after.text) && (double.tryParse(after.text) ?? 0) <= 100 ? after : before);
final _daysInput = TextInputFormatter.withFunction((before, after) => RegExp(r'^\d{0,4}$').hasMatch(after.text) ? after : before);

/// Create Customer / Edit Customer with the ERP's Customer Profile fields: partner, sales, billing,
/// shipping addresses (with GPS), tax, personal, bank and the other flags. Pops the saved customer.
class CustomerFormScreen extends StatefulWidget {
  const CustomerFormScreen({super.key, required this.api, required this.scope, this.id, this.gps = _readGps});
  final CustomerApi api;
  final SalesScope scope;
  final String? id;
  final GpsReader gps;

  static Future<({String id, String code})?> open(BuildContext context, {required CustomerApi api, required SalesScope scope, String? id}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => CustomerFormScreen(api: api, scope: scope, id: id)));

  @override
  State<CustomerFormScreen> createState() => _CustomerFormScreenState();
}

class _CustomerFormScreenState extends State<CustomerFormScreen> {
  CustomerFormOptions? _options;
  String? _error;
  var _busy = false, _dirty = false, _billingTouched = false;

  String? _officeId, _groupId, _subGroupId, _territoryId, _basePointId, _repId, _priceId, _taxId, _thanaId, _marital, _gender;
  int? _districtId;
  DateTime? _marriage, _birth;
  var _active = true;
  final _flags = {for (final (k, _) in customerFlags) k: false};
  var _shipping = <ShippingAddress>[];
  String _savedCode = '';

  final _name = TextEditingController(), _billingName = TextEditingController(), _code = TextEditingController(), _mobile = TextEditingController(), _email = TextEditingController();
  final _days = TextEditingController(), _limit = TextEditingController(), _tolerance = TextEditingController(), _tcs = TextEditingController();
  final _bin = TextEditingController(), _vat = TextEditingController(), _tin = TextEditingController(), _trade = TextEditingController(), _nid = TextEditingController();
  final _address = TextEditingController(), _person = TextEditingController(), _contact = TextEditingController(), _remarks = TextEditingController();
  final _bankType = TextEditingController(), _account = TextEditingController(), _branch = TextEditingController(), _bank = TextEditingController(), _routing = TextEditingController();
  late final _all = [_name, _billingName, _code, _mobile, _email, _days, _limit, _tolerance, _tcs, _bin, _vat, _tin, _trade, _nid, _address, _person, _contact, _remarks, _bankType, _account, _branch, _bank, _routing];

  /// Which folded sections are open.
  final _open = <String>{};

  bool get _editing => widget.id != null;
  bool get _maySave => widget.scope.may(_editing ? 'edit' : 'create');

  @override
  void initState() {
    super.initState();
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
    setState(() => _error = null);
    try {
      final o = await widget.api.options(widget.scope);
      final d = _editing ? await widget.api.get(widget.scope, widget.id!) : null;
      if (_editing && d == null) throw SalesException('This customer was not found.');
      if (!mounted) return;
      setState(() {
        _options = o;
        if (d != null) {
          _fill(d);
        } else if (o.offices.length == 1) {
          _officeId = o.offices.single.id;
        }
      });
      for (final c in _all) {
        c.addListener(_changed);
      }
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _changed() => _dirty = true;

  void _fill(CustomerInput d) {
    _billingTouched = true;
    _savedCode = d.code;
    _officeId = d.officeId;
    _groupId = d.groupId;
    _subGroupId = d.subGroupId;
    _territoryId = d.territoryId;
    _basePointId = d.basePointId;
    _repId = d.salesPersonId;
    _priceId = d.priceListId;
    _taxId = d.taxBracketId;
    _districtId = d.districtId;
    _thanaId = d.thanaId;
    _marital = d.maritalStatus;
    _gender = d.gender;
    _marriage = d.marriageDate;
    _birth = d.birthDate;
    _active = d.isActive;
    _flags.addAll(d.flags);
    _shipping = [...d.shipping];
    for (final (c, v) in [
      (_name, d.name), (_billingName, d.billingName), (_code, d.code), (_mobile, d.mobile), (_email, d.email), (_days, d.creditDays == '0' ? '' : d.creditDays), (_limit, d.creditLimit),
      (_tolerance, d.tolerancePercent), (_tcs, d.tcsPercent), (_bin, d.binNumber), (_vat, d.vatRegistrationNo), (_tin, d.tinNumber), (_trade, d.tradeLicenseNo), (_nid, d.nidNumber),
      (_address, d.billingAddress), (_person, d.contactPerson), (_contact, d.contactNo), (_remarks, d.remarks), (_bankType, d.bankType), (_account, d.bankAccountNo),
      (_branch, d.bankBranch), (_bank, d.bankName), (_routing, d.bankRoutingNo),
    ]) {
      c.text = v;
    }
  }

  void _set(VoidCallback fn) => setState(() {
        fn();
        _dirty = true;
      });

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  CustomerInput _input() => CustomerInput(
        id: widget.id,
        officeId: _officeId,
        name: _name.text,
        code: _code.text,
        mobile: _mobile.text,
        email: _email.text,
        groupId: _groupId,
        subGroupId: _subGroupId,
        creditDays: _days.text,
        creditLimit: _limit.text.trim().replaceFirst(RegExp(r'\.$'), ''),
        territoryId: _territoryId,
        basePointId: _basePointId,
        salesPersonId: _repId,
        tolerancePercent: _tolerance.text.trim().replaceFirst(RegExp(r'\.$'), ''),
        binNumber: _bin.text,
        priceListId: _priceId,
        tcsPercent: _tcs.text.trim().replaceFirst(RegExp(r'\.$'), ''),
        vatRegistrationNo: _vat.text,
        tinNumber: _tin.text,
        tradeLicenseNo: _trade.text,
        maritalStatus: _marital,
        marriageDate: _marriage,
        birthDate: _birth,
        gender: _gender,
        nidNumber: _nid.text,
        flags: {..._flags},
        billingName: _billingName.text,
        billingAddress: _address.text,
        districtId: _districtId,
        thanaId: _thanaId,
        contactPerson: _person.text,
        contactNo: _contact.text,
        taxBracketId: _taxId,
        remarks: _remarks.text,
        bankType: _bankType.text,
        bankAccountNo: _account.text,
        bankBranch: _branch.text,
        bankName: _bank.text,
        bankRoutingNo: _routing.text,
        shipping: _shipping,
        isActive: _active,
      );

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (_busy) return;
    final input = _input();
    final invalid = CustomerApi.validate(input);
    if (invalid != null) return _toast(invalid);
    setState(() => _busy = true);
    try {
      final saved = await widget.api.save(widget.scope, input);
      if (!mounted) return;
      _dirty = false;
      Navigator.of(context).pop(saved);
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast(e.message);
      }
    }
  }

  // ── Sales Setup: Partner Group › Sub Group › Base kept in step (CustomerFormView) ──

  void _chooseGroup(String? id) {
    final o = _options!;
    final keeps = id != null && _territoryId != null && o.groups.any((g) => g.parentId == id && g.territoryId == _territoryId);
    _set(() {
      _groupId = id;
      if (keeps) {
        _subGroupId = o.groups.where((g) => g.parentId == id && g.territoryId == _territoryId).firstOrNull?.id;
      } else {
        _subGroupId = _territoryId = _basePointId = null;
      }
    });
  }

  void _keepRep(List<String> chain) {
    final next = _options!.repsFor(chain, null);
    if (next.filtered && !next.reps.any((r) => r.id == _repId)) _repId = null;
  }

  void _chooseSubGroup(String? id) {
    final o = _options!;
    final territory = o.groups.where((g) => g.id == id).firstOrNull?.territoryId;
    final point = o.basePoints.where((b) => b.id == _basePointId).firstOrNull;
    _set(() {
      _subGroupId = id;
      _territoryId = territory;
      if (point == null || point.territoryId != territory) _basePointId = null;
      _keepRep(o.chainOf(_territoryId, _basePointId));
    });
  }

  void _chooseBase(String? id) {
    final o = _options!;
    final point = o.basePoints.where((b) => b.id == id).firstOrNull;
    final sub = point == null ? null : o.groups.where((g) => g.parentId != null && g.territoryId == point.territoryId).firstOrNull;
    _set(() {
      _basePointId = id;
      if (point != null) _territoryId = point.territoryId;
      if (sub != null) {
        _groupId = sub.parentId;
        _subGroupId = sub.id;
      }
      _keepRep(o.chainOf(_territoryId, _basePointId));
    });
  }

  Future<void> _pick<T>(String title, List<InventoryChoice<T>> options, T? current, ValueChanged<T?> set, {bool clearable = true}) async {
    final picked = await pickInventory<T>(context, title, options, clearable: clearable && current != null);
    if (picked != null && mounted) set(picked.value);
  }

  List<InventoryChoice<String>> _named(Iterable<({String id, String name})> list) => [for (final n in list) (value: n.id, title: n.name, subtitle: null, search: '')];

  Future<void> _date(DateTime? current, DateTime last, ValueChanged<DateTime?> set) async {
    final d = await showDatePicker(context: context, initialDate: current ?? DateTime(2000), firstDate: DateTime(1900), lastDate: last);
    if (d != null) _set(() => set(d));
  }

  Future<void> _editShipping([int? index]) async {
    final row = await showModalBottomSheet<ShippingAddress>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _ShippingSheet(options: _options!, row: index == null ? null : _shipping[index], gps: widget.gps),
    );
    if (row == null || !mounted) return;
    _set(() {
      if (index == null) {
        _shipping = [..._shipping, row];
      } else {
        _shipping = [..._shipping]..[index] = row;
      }
    });
  }

  Future<bool> _leave() async {
    if (!_dirty || _busy) return !_busy;
    return await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Leave without saving?'),
            content: const Text('What you changed is not saved.'),
            actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Stay')), TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Leave'))],
          ),
        ) ??
        false;
  }

  // ── Page ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final o = _options;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final nav = Navigator.of(context);
        if (await _leave()) nav.pop();
      },
      child: Scaffold(
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.dark,
          child: SoftBackground(
            child: SafeArea(
              bottom: false,
              child: Column(children: [
                QuotationHeader(title: !_editing ? 'Create Customer' : (_maySave ? 'Edit Customer' : 'Customer Details')),
                Expanded(
                  child: o == null
                      ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                      : AbsorbPointer(absorbing: _busy || !_maySave, child: ListView(padding: const EdgeInsets.fromLTRB(12, 10, 12, 24), children: _form(o))),
                ),
                if (_maySave)
                  Container(
                    padding: EdgeInsets.fromLTRB(12, 10, 12, 10 + bottom),
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.75), border: const Border(top: BorderSide(color: Colors.white))),
                    child: SalesPrimaryButton(key: const Key('customer-save'), label: _editing ? 'Save changes' : 'Save', icon: Icons.save_rounded, busy: _busy, onPressed: o == null ? null : _save),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(Widget a, [Widget? b]) => Padding(
        padding: const EdgeInsets.only(bottom: 11),
        child: b == null ? a : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: a), const SizedBox(width: 12), Expanded(child: b)]),
      );

  Widget _text(TextEditingController c, String label, {bool required = false, int max = 150, TextInputFormatter? format, TextInputType? keyboard, int lines = 1, String? hint, ValueChanged<String>? onChanged}) => TextField(
        key: ValueKey('field-$label'),
        controller: c,
        maxLength: format == null ? max : null,
        minLines: lines,
        maxLines: lines,
        keyboardType: format != null ? const TextInputType.numberWithOptions(decimal: true) : keyboard,
        inputFormatters: [?format],
        onChanged: onChanged,
        decoration: salesFieldDecoration(label, required: required).copyWith(counterText: '', hintText: hint, contentPadding: const EdgeInsets.fromLTRB(14, 16, 8, 16)),
      );

  Widget _drop(String label, String? value, VoidCallback? onTap, {bool required = false, Key? key}) => KeyedSubtree(
        key: key ?? ValueKey('pick-$label'),
        child: SalesTapField(label: label, value: value, required: required, icon: Icons.keyboard_arrow_down_rounded, greyed: onTap == null, onTap: onTap, compact: true),
      );

  Widget _card(String title, IconData icon, List<Widget> children, {String? fold, String? note}) {
    final open = fold == null || _open.contains(fold);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.62),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white),
          boxShadow: const [BoxShadow(color: Color(0x22445577), blurRadius: 8, offset: Offset(0, 3))],
        ),
        child: Material(type: MaterialType.transparency, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InkWell(
            key: ValueKey('section-$title'),
            onTap: fold == null ? null : () => setState(() => open ? _open.remove(fold) : _open.add(fold)),
            borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 12, 12),
              child: Row(children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(color: AppColors.accent.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10)),
                  child: Icon(icon, size: 19, color: AppColors.accent),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                    if (note != null) Text(note, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                  ]),
                ),
                if (fold != null) Icon(open ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded, color: AppColors.inkSoft),
              ]),
            ),
          ),
          if (open) Padding(padding: const EdgeInsets.fromLTRB(12, 2, 12, 4), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)),
        ])),
      ),
    );
  }

  List<Widget> _form(CustomerFormOptions o) {
    String? name(List<({String id, String name})> l, String? id) => l.where((x) => x.id == id).firstOrNull?.name;
    final partnerGroups = [for (final g in o.groups) if (g.parentId == null) (id: g.id, name: g.name)];
    final subGroups = [for (final g in o.groups) if (_groupId != null && g.parentId == _groupId) (id: g.id, name: g.name)];
    final territoryNames = {for (final t in o.territories) t.id: t.name};
    final bases = [for (final b in o.basePoints) if (_territoryId == null || b.territoryId == _territoryId) b];
    final baseName = o.basePoints.where((b) => b.id == _basePointId).firstOrNull?.name ?? (_basePointId == null ? null : 'Current base (not in Sales Setup)');
    final territory = o.territories.where((t) => t.id == _territoryId).firstOrNull;
    final reps = o.repsFor(o.chainOf(_territoryId, _basePointId), _repId);
    final rep = o.salesPersons.where((r) => r.id == _repId).firstOrNull;
    final thanas = [for (final t in o.thanas) if (t.districtId == _districtId) (id: t.id, name: t.name)];
    final officeMissing = _officeId == null;
    final flagsOn = _flags.values.where((v) => v).length;
    return [
      if (_editing)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
          child: Row(children: [
            Expanded(child: Text('Partner code $_savedCode', style: const TextStyle(fontSize: 14, color: AppColors.inkSoft))),
            Text(_active ? 'Active' : 'Inactive', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: _active ? AppColors.success : AppColors.danger)),
            Switch(key: const Key('customer-active'), value: _active, onChanged: (v) => _set(() => _active = v)),
          ]),
        ),
      _card('Partner', Icons.storefront_rounded, [
        _row(_drop('Office', name(o.offices, _officeId), () => _pick('Office', _named(o.offices), _officeId, (v) => _set(() => _officeId = v), clearable: false), required: true)),
        _row(_text(_name, 'Partner Name', required: true, onChanged: (v) {
          if (!_billingTouched) _billingName.text = v;
        })),
        _row(_text(_billingName, 'Billing Name', required: true, hint: 'Name printed on invoices', onChanged: (v) => _billingTouched = v.isNotEmpty)),
        _row(_text(_mobile, 'Mobile Number', max: 30, keyboard: TextInputType.phone), _text(_code, 'Partner Code', max: 30, hint: _editing ? null : 'Blank = CUST-00001…')),
        _row(_text(_email, 'Email', max: 254, keyboard: TextInputType.emailAddress)),
      ]),
      _card('Sales', Icons.route_rounded, note: 'From Sales Setup', [
        _row(
          _drop('Partner Group', o.groupName(_groupId), officeMissing ? null : () => _pick('Partner Group', _named(partnerGroups), _groupId, _chooseGroup)),
          _drop('Sub Group', o.groupName(_subGroupId), _groupId == null ? null : () => _pick('Sub Group', _named(subGroups), _subGroupId, _chooseSubGroup)),
        ),
        _row(_drop(
          'Base',
          baseName,
          officeMissing
              ? null
              : () => _pick('Base', [for (final b in bases) (value: b.id, title: b.name, subtitle: _territoryId == null ? territoryNames[b.territoryId] : b.code, search: '${b.code} ${territoryNames[b.territoryId] ?? ''}')], _basePointId, _chooseBase),
        )),
        if (territory != null || _territoryId != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 11),
            child: Text(
              territory == null ? 'Territory: an older one, not in Sales Setup' : [...territory.levels.map((l) => l.name), territory.name].join(' › '),
              key: const Key('customer-territory'),
              style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft),
            ),
          ),
        _row(_drop(
          'Default Sales Representative',
          rep == null ? null : '${rep.name} (${rep.code})',
          officeMissing ? null : () => _pick('Sales Representative', [for (final r in reps.reps) (value: r.id, title: '${r.name} (${r.code})', subtitle: r.designation, search: '')], _repId, (v) => _set(() => _repId = v)),
        )),
        _row(_text(_days, 'Credit Days', format: _daysInput), _text(_limit, 'Credit Limit', format: purchaseMoneyInput)),
        _row(
          _drop('Price Type', name(o.priceLists, _priceId), officeMissing ? null : () => _pick('Price Type', _named(o.priceLists), _priceId, (v) => _set(() => _priceId = v))),
          _text(_tolerance, 'Tolerance (%)', format: _percentInput),
        ),
      ]),
      _card('Billing', Icons.receipt_long_rounded, [
        _row(_text(_address, 'Billing Address', max: 500, lines: 2)),
        _row(
          _drop('District', o.districts.where((d) => d.id == _districtId).firstOrNull?.name, () => _pick('District', [for (final d in o.districts) (value: d.id, title: d.name, subtitle: null, search: '')], _districtId, (v) => _set(() {
                if (v != _districtId) _thanaId = null;
                _districtId = v;
              }))),
          _drop('Thana', name(thanas, _thanaId), _districtId == null ? null : () => _pick('Thana', _named(thanas), _thanaId, (v) => _set(() => _thanaId = v))),
        ),
        _row(_text(_person, 'Contact Person'), _text(_contact, 'Contact No', max: 30, keyboard: TextInputType.phone)),
        if (o.taxBrackets.isNotEmpty) _row(_drop('Tax Bracket', name(o.taxBrackets, _taxId), () => _pick('Tax Bracket', _named(o.taxBrackets), _taxId, (v) => _set(() => _taxId = v)))),
        _row(_text(_remarks, 'Remarks / Notes', max: 1000, lines: 2)),
      ]),
      _card('Shipping Addresses', Icons.local_shipping_rounded, note: _shipping.isEmpty ? 'Outlets where goods go' : '${_shipping.length} address${_shipping.length == 1 ? '' : 'es'} · the first is the default', [
        for (final (i, s) in _shipping.indexed) _ShippingCard(row: s, index: i, options: o, onEdit: () => _editShipping(i), onRemove: () => _set(() => _shipping = [..._shipping]..removeAt(i))),
        Padding(
          padding: const EdgeInsets.only(bottom: 11),
          child: OutlinedButton.icon(
            key: const Key('shipping-add'),
            onPressed: () => _editShipping(),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            icon: const Icon(Icons.add_location_alt_rounded),
            label: const Text('Add address'),
          ),
        ),
      ]),
      _card('Tax & Documents', Icons.badge_rounded, fold: 'tax', note: 'BIN, VAT, TIN, trade license, TCS, NID', [
        _row(_text(_bin, 'BIN Number', max: 30), _text(_vat, 'VAT Reg No', max: 50)),
        _row(_text(_tin, 'TIN Number', max: 50), _text(_trade, 'Trade License', max: 50)),
        _row(_text(_tcs, 'TCS (%)', format: _percentInput), _text(_nid, 'NID Number', max: 30, keyboard: TextInputType.number)),
      ]),
      _card('Personal', Icons.person_rounded, fold: 'personal', note: 'Gender, marital status, dates', [
        _row(
          _drop('Gender', _gender, () => _pick('Gender', [for (final g in CustomerApi.genders) (value: g, title: g, subtitle: null, search: '')], _gender, (v) => _set(() => _gender = v))),
          _drop('Marital Status', _marital, () => _pick('Marital Status', [for (final m in CustomerApi.maritalStatuses) (value: m, title: m, subtitle: null, search: '')], _marital, (v) => _set(() {
                _marital = v;
                if (v == null || v == 'Single') _marriage = null;
              }))),
        ),
        _row(
          _drop('Birth Date', _birth == null ? null : orderDate(_birth!), () => _date(_birth, DateTime.now(), (d) => _birth = d)),
          _drop('Marriage Date', _marriage == null ? null : orderDate(_marriage!), _marital == null || _marital == 'Single' ? null : () => _date(_marriage, DateTime.now(), (d) => _marriage = d)),
        ),
        if (_birth != null || _marriage != null)
          Align(alignment: Alignment.centerRight, child: TextButton(onPressed: () => _set(() => _birth = _marriage = null), child: const Text('Clear dates'))),
      ]),
      _card('Bank Information', Icons.account_balance_rounded, fold: 'bank', note: 'Where the customer is paid', [
        _row(_text(_bank, 'Bank', max: 100), _text(_branch, 'Branch', max: 100)),
        _row(_text(_account, 'Account No', max: 50), _text(_bankType, 'Type', max: 50)),
        _row(_text(_routing, 'Routing No', max: 30)),
      ]),
      _card('Other Flags', Icons.flag_rounded, fold: 'flags', note: flagsOn == 0 ? 'None on' : '$flagsOn on', [
        for (final (k, label) in customerFlags)
          CheckboxListTile(
            key: Key('flag-$k'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _flags[k],
            title: Text(label, style: const TextStyle(fontSize: 15, color: AppColors.inkSoft)),
            onChanged: (v) => _set(() => _flags[k] = v ?? false),
          ),
      ]),
      if (!_maySave) const Padding(padding: EdgeInsets.all(8), child: Text('You can look at this customer but not change it.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.inkMuted))),
    ];
  }
}

class _ShippingCard extends StatelessWidget {
  const _ShippingCard({required this.row, required this.index, required this.options, required this.onEdit, required this.onRemove});
  final ShippingAddress row;
  final int index;
  final CustomerFormOptions options;
  final VoidCallback onEdit, onRemove;

  @override
  Widget build(BuildContext context) {
    final r = row;
    final place = [?options.thanas.where((t) => t.id == r.thanaId).firstOrNull?.name, ?options.districts.where((d) => d.id == r.districtId).firstOrNull?.name].join(', ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.white.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          key: Key('shipping-$index'),
          onTap: onEdit,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(index == 0 ? Icons.home_work_rounded : Icons.location_on_rounded, color: AppColors.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(r.outlet.isNotEmpty ? r.outlet : (r.code.isNotEmpty ? r.code : 'Outlet ${index + 1}'), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink)),
                  Text(r.address, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
                  if (place.isNotEmpty || r.contactNo.isNotEmpty) Text([if (place.isNotEmpty) place, if (r.contactNo.isNotEmpty) r.contactNo].join(' · '), style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                  if (r.gps.isNotEmpty)
                    Row(children: [
                      const Icon(Icons.gps_fixed_rounded, size: 13, color: AppColors.success),
                      const SizedBox(width: 4),
                      Flexible(child: Text(r.gps, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.success))),
                    ]),
                ]),
              ),
              IconButton(key: Key('shipping-remove-$index'), tooltip: 'Remove', onPressed: onRemove, icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// One shipping address: outlet, address, the phone's GPS, contact, district, thana, section.
class _ShippingSheet extends StatefulWidget {
  const _ShippingSheet({required this.options, required this.row, required this.gps});
  final CustomerFormOptions options;
  final ShippingAddress? row;
  final GpsReader gps;

  @override
  State<_ShippingSheet> createState() => _ShippingSheetState();
}

class _ShippingSheetState extends State<_ShippingSheet> {
  late final _outlet = TextEditingController(text: widget.row?.outlet), _code = TextEditingController(text: widget.row?.code), _address = TextEditingController(text: widget.row?.address);
  late final _person = TextEditingController(text: widget.row?.contactPerson), _phone = TextEditingController(text: widget.row?.contactNo), _vat = TextEditingController(text: widget.row?.vatRegNo);
  late String _gps = widget.row?.gps ?? '';
  late int? _district = widget.row?.districtId;
  late String? _thana = widget.row?.thanaId, _section = widget.row?.sectionId;
  var _locating = false;
  String? _problem;

  @override
  void dispose() {
    for (final c in [_outlet, _code, _address, _person, _phone, _vat]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _locate() async {
    setState(() {
      _locating = true;
      _problem = null;
    });
    try {
      final at = await widget.gps();
      if (mounted) setState(() => _gps = at);
    } on LocationException catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  void _done() {
    if (_address.text.trim().isEmpty) return setState(() => _problem = 'Enter the address.');
    Navigator.pop(
      context,
      ShippingAddress(
        id: widget.row?.id,
        outlet: _outlet.text.trim(),
        code: _code.text.trim(),
        address: _address.text.trim(),
        gps: _gps,
        contactPerson: _person.text.trim(),
        contactNo: _phone.text.trim(),
        vatRegNo: _vat.text.trim(),
        districtId: _district,
        thanaId: _thana,
        sectionId: _section,
      ),
    );
  }

  Widget _field(TextEditingController c, String label, {int max = 150, int lines = 1, bool required = false, TextInputType? keyboard}) => Padding(
        padding: const EdgeInsets.only(bottom: 11),
        child: TextField(
          key: ValueKey('ship-$label'),
          controller: c,
          maxLength: max,
          minLines: lines,
          maxLines: lines,
          keyboardType: keyboard,
          decoration: salesFieldDecoration(label, required: required).copyWith(counterText: ''),
        ),
      );

  Future<void> _pick<T>(String title, List<InventoryChoice<T>> options, T? current, ValueChanged<T?> set) async {
    final picked = await pickInventory<T>(context, title, options, clearable: current != null);
    if (picked != null && mounted) setState(() => set(picked.value));
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.options;
    final thanas = [for (final t in o.thanas) if (t.districtId == _district) t];
    Widget drop(String label, String? value, VoidCallback? onTap) => Padding(
          padding: const EdgeInsets.only(bottom: 11),
          child: SalesTapField(label: label, value: value, icon: Icons.keyboard_arrow_down_rounded, greyed: onTap == null, onTap: onTap, compact: true),
        );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.85,
        child: ListView(padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.paddingOf(context).bottom), children: [
          Text(widget.row == null ? 'Add Address' : 'Edit Address', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
          const SizedBox(height: 14),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: _field(_outlet, 'Ref / Outlet', max: 60)), const SizedBox(width: 12), Expanded(child: _field(_code, 'Code', max: 30))]),
          _field(_address, 'Address', max: 500, lines: 2, required: true),
          Container(
            margin: const EdgeInsets.only(bottom: 11),
            padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
            decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(16)),
            child: Row(children: [
              const Icon(Icons.gps_fixed_rounded, color: AppColors.accent, size: 20),
              const SizedBox(width: 10),
              Expanded(child: Text(_gps.isEmpty ? 'No GPS yet' : _gps, key: const Key('ship-gps'), style: TextStyle(fontSize: 14.5, color: _gps.isEmpty ? AppColors.inkMuted : AppColors.ink))),
              if (_gps.isNotEmpty) IconButton(tooltip: 'Clear GPS', onPressed: () => setState(() => _gps = ''), icon: const Icon(Icons.close_rounded, color: AppColors.inkMuted)),
              _locating
                  ? const Padding(padding: EdgeInsets.all(10), child: SizedBox(width: 26, height: 26, child: LogoLoader()))
                  : TextButton(key: const Key('ship-locate'), onPressed: _locate, child: Text(_gps.isEmpty ? 'Capture' : 'Re-capture')),
            ]),
          ),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: _field(_person, 'Contact Person')), const SizedBox(width: 12), Expanded(child: _field(_phone, 'Contact No', max: 30, keyboard: TextInputType.phone))]),
          _field(_vat, 'VAT Reg No', max: 50),
          Row(children: [
            Expanded(
              child: drop('District', o.districts.where((d) => d.id == _district).firstOrNull?.name, () => _pick('District', [for (final d in o.districts) (value: d.id, title: d.name, subtitle: null, search: '')], _district, (v) {
                    if (v != _district) _thana = null;
                    _district = v;
                  })),
            ),
            const SizedBox(width: 12),
            Expanded(child: drop('Thana', thanas.where((t) => t.id == _thana).firstOrNull?.name, _district == null ? null : () => _pick('Thana', [for (final t in thanas) (value: t.id, title: t.name, subtitle: null, search: '')], _thana, (v) => _thana = v))),
          ]),
          if (o.sections.isNotEmpty) drop('Section', o.sections.where((s) => s.id == _section).firstOrNull?.name, () => _pick('Section', [for (final s in o.sections) (value: s.id, title: s.name, subtitle: null, search: '')], _section, (v) => _section = v)),
          if (_problem != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_problem!, style: const TextStyle(color: AppColors.danger))),
          SalesPrimaryButton(key: const Key('ship-done'), label: widget.row == null ? 'Add to list' : 'Update', icon: Icons.check_rounded, onPressed: _done),
        ]),
      ),
    );
  }
}
