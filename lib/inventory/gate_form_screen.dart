import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart';
import '../sales/sales_pricing.dart' show round3;
import '../widgets/animated_logo.dart';
import 'gate_api.dart';
import 'inventory_add_item.dart' show addInventoryLine;
import 'inventory_widgets.dart';
import 'transfer_api.dart' show TransferVehicle;
import 'transfer_request_api.dart';

typedef _Pick = ({String id, String name});

/// A new gate entry: goods in, goods out or a visitor. Pops its number and kind.
class GateFormScreen extends StatefulWidget {
  const GateFormScreen({super.key, required this.api, required this.scope, required this.kind});
  final GateApi api;
  final SalesScope scope;

  /// The kind it opens with.
  final String kind;

  static Future<({String number, String kind})?> open(BuildContext context, {required GateApi api, required SalesScope scope, required String kind}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => GateFormScreen(api: api, scope: scope, kind: kind)));

  @override
  State<GateFormScreen> createState() => _GateFormScreenState();
}

class _GateFormScreenState extends State<GateFormScreen> {
  ({TransferRequestOptions base, List<TransferVehicle> vehicles})? _o;
  String? _error;
  var _saving = false;
  late var _kind = widget.kind;
  late _Pick? _office = widget.scope.offices.length == 1 ? widget.scope.offices.single : null;

  // Goods.
  String? _type;
  GateReference? _ref;
  final _refText = TextEditingController();
  var _newVehicle = false;
  final _vehicleNo = TextEditingController(), _vehicleName = TextEditingController(), _driver = TextEditingController(), _driverPhone = TextEditingController(), _remarks = TextEditingController();
  final _lines = <TransferRequestLine>[];

  // Visitor.
  _Pick? _toVisit;
  final _visitor = TextEditingController(), _mobile = TextEditingController(), _address = TextEditingController(), _idCard = TextEditingController(), _visitRemarks = TextEditingController();

  List<TextEditingController> get _texts => [_refText, _vehicleNo, _vehicleName, _driver, _driverPhone, _remarks, _visitor, _mobile, _address, _idCard, _visitRemarks];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _texts) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final o = await widget.api.options(widget.scope);
      if (mounted) setState(() => _o = o);
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _toast(String text) => inventoryToast(context, text);
  bool get _isVisitor => _kind == gateVisitor;

  /// The items belonged to the reference that is no longer chosen.
  void _clearReference() {
    _ref = null;
    _refText.clear();
    _lines.clear();
  }

  void _setKind(String kind) {
    if (kind == _kind) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _kind = kind;
      // Goods already entered stay while the visitor form is looked at.
      if (kind != gateVisitor && !gateReferenceTypes[kind]!.contains(_type)) {
        _type = null;
        _clearReference();
      }
    });
  }

  Future<void> _pickOffice() async {
    final p = await pickInventory<_Pick>(context, 'Office', [for (final o in widget.scope.offices) (value: o, title: o.name, subtitle: null, search: '')]);
    if (p?.value == null || !mounted || p!.value!.id == _office?.id) return;
    setState(() {
      _office = p.value;
      // References are those of the office.
      if (_type != gateOthers) _clearReference();
    });
  }

  Future<void> _pickType() async {
    final p = await pickInventory<String>(context, 'Reference Type', [for (final t in gateReferenceTypes[_kind]!) (value: t, title: t, subtitle: null, search: '')]);
    if (p?.value == null || !mounted || p!.value == _type) return;
    setState(() {
      _type = p.value;
      _clearReference();
    });
  }

  Future<void> _pickReference() async {
    final office = _office, type = _type!, kind = _kind;
    if (office == null) return _toast('Select the office first.');
    FocusScope.of(context).unfocus();
    final r = await showModalBottomSheet<GateReference>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _ReferenceSheet(type: type, load: () => widget.api.references(widget.scope, kind: kind, type: type, officeId: office.id)),
    );
    if (r == null || !mounted) return;
    setState(() {
      _ref = r;
      _lines
        ..clear()
        ..addAll(r.lines);
      // The document's own vehicle and driver, where it names them.
      if (r.vehicleNo.isNotEmpty) {
        final known = _o!.vehicles.where((v) => v.number.toLowerCase() == r.vehicleNo.toLowerCase()).firstOrNull;
        _newVehicle = false;
        _vehicleNo.text = r.vehicleNo;
        _vehicleName.text = known?.name ?? '';
      }
      if (r.driverName.isNotEmpty) {
        _driver.text = r.driverName;
        _driverPhone.text = r.driverPhone;
      }
    });
  }

  Future<void> _pickVehicle() async {
    final o = _o!;
    if (o.vehicles.isEmpty) return _toast('No vehicle yet. Press Add New Vehicle.');
    final p = await pickInventory<TransferVehicle>(context, 'Vehicle No', [for (final v in o.vehicles) (value: v, title: v.number, subtitle: v.name.isEmpty ? null : v.name, search: v.driverName)], clearable: true);
    if (p == null || !mounted) return;
    final v = p.value;
    final employee = v?.driverId == null ? null : o.base.employees.where((e) => e.id == v!.driverId).firstOrNull;
    final name = employee?.name ?? v?.driverName ?? '', phone = (v?.contact ?? '').isNotEmpty ? v!.contact : employee?.phone ?? '';
    setState(() {
      _vehicleNo.text = v?.number ?? '';
      _vehicleName.text = v?.name ?? '';
      // The vehicle's own driver, where it has one.
      if (name.isNotEmpty) {
        _driver.text = name;
        _driverPhone.text = phone;
      }
    });
  }

  Future<void> _pickToVisit() async {
    final p = await pickInventory<_Pick>(context, 'To Visit', [for (final e in _o!.base.employees) (value: (id: e.id, name: e.name), title: e.name, subtitle: e.code, search: e.phone ?? '')]);
    if (p?.value != null && mounted) setState(() => _toVisit = p!.value);
  }

  Future<void> _addItem() async {
    final p = await pickInventory<TransferItem>(context, 'Select Item', [for (final i in _o!.base.items) (value: i, title: i.name, subtitle: '${i.code} · ${i.uom}', search: i.barcode ?? '')]);
    final item = p?.value;
    if (item == null || !mounted) return;
    final qty = await showDialog<double>(context: context, builder: (_) => InventoryQtyDialog(name: item.name, uom: item.uom, qty: 1));
    if (qty != null && mounted) setState(() => addInventoryLine(_lines, TransferRequestLine(itemId: item.id, code: item.code, name: item.name, uom: item.uom, qty: qty)));
  }

  Future<void> _editQty(int i) async {
    final l = _lines[i];
    final qty = await showDialog<double>(context: context, builder: (_) => InventoryQtyDialog(name: l.name, uom: l.uom, qty: l.qty));
    if (qty != null && mounted) setState(() => _lines[i] = l.withQty(qty));
  }

  GateInput get _input => _isVisitor
      ? GateInput(kind: _kind, office: _office, party: _visitor.text, contactNo: _mobile.text, fromAddress: _address.text, toVisit: _toVisit, idCardNo: _idCard.text, remarks: _visitRemarks.text)
      : GateInput(
          kind: _kind,
          office: _office,
          referenceType: _type,
          reference: _type == gateOthers ? _refText.text : _ref?.number ?? '',
          party: _ref?.party ?? '',
          vehicleNo: _vehicleNo.text,
          vehicleName: _vehicleName.text,
          driverName: _driver.text,
          driverPhone: _driverPhone.text,
          remarks: _remarks.text,
          lines: List.of(_lines),
        );

  Future<void> _save() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    final input = _input;
    final invalid = GateApi.validate(input);
    if (invalid != null) return _toast(invalid);
    if (_newVehicle && !_isVisitor && _vehicleNo.text.trim().isEmpty && _vehicleName.text.trim().isNotEmpty) return _toast('Enter the vehicle no.');
    setState(() => _saving = true);
    try {
      final number = await widget.api.create(widget.scope, input);
      if (!mounted) return;
      setState(() => _saving = false);
      Navigator.of(context).pop((number: number, kind: input.kind));
    } on SalesException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _toast(e.message);
    }
  }

  // ── Page ───────────────────────────────────────────────────────────────────

  Widget _field(String label, String? value, VoidCallback? onTap, {String? hint, bool required = false}) =>
      SalesTapField(label: label, value: value, placeholder: hint, icon: Icons.keyboard_arrow_down_rounded, required: required, onTap: onTap, greyed: onTap == null, showPlaceholder: hint != null);

  Widget _text(TextEditingController c, String label, int length, {bool required = false, TextInputType? type}) => TextField(
        controller: c,
        maxLength: length,
        keyboardType: type,
        textCapitalization: TextCapitalization.sentences,
        decoration: salesFieldDecoration(label, required: required).copyWith(counterText: ''),
      );

  Widget get _officeField => _field('Office', _office?.name, _pickOffice, hint: 'Select office', required: true);

  List<Widget> _goods() {
    final others = _type == gateOthers;
    return [
      InventoryCard(title: 'Reference', children: [
        _officeField,
        _field('Reference Type', _type, _pickType, hint: 'Select reference type', required: true),
        if (others) _text(_refText, 'Reference No', 100) else _field('Reference No', _ref?.number, _type == null ? null : _pickReference, hint: 'Select/Search Reference', required: true),
        if ((_ref?.party ?? '').isNotEmpty) InventoryInfo('Party', _ref!.party),
      ]),
      InventoryCard(title: 'Vehicle & Driver', children: [
        if (_newVehicle) ...[
          _text(_vehicleNo, 'Vehicle No', 40),
          _text(_vehicleName, 'Vehicle Name', 100),
        ] else
          _field('Vehicle No', _vehicleNo.text.isEmpty ? null : _vehicleNo.text, _pickVehicle, hint: 'Select/Search Vehicle'),
        InventoryLightButton(
          label: _newVehicle ? 'Select From List' : 'Add New Vehicle',
          icon: _newVehicle ? Icons.list_rounded : Icons.add_rounded,
          onPressed: () => setState(() {
            _newVehicle = !_newVehicle;
            _vehicleNo.clear();
            _vehicleName.clear();
          }),
        ),
        _text(_driver, 'Driver Name', 100),
        _text(_driverPhone, 'Driver Mobile No', 30, type: TextInputType.phone),
        _text(_remarks, 'Remarks', 500),
      ]),
      InventoryCard(title: 'Items (${_lines.length})', children: [
        if (_lines.isEmpty)
          QuotationEmpty(
            icon: Icons.inventory_2_outlined,
            title: 'No items yet',
            text: others || _ref != null ? 'Add the items that pass the gate.' : 'Pick a reference to bring in its items.',
          ),
        for (final (i, l) in _lines.indexed) InventoryLineTile(line: l, stock: null, onQty: () => _editQty(i), onRemove: () => setState(() => _lines.removeAt(i))),
        // Only where no document brings the items.
        if (others || (_ref != null && _ref!.lines.isEmpty)) InventoryLightButton(label: 'Add Item', icon: Icons.add_rounded, onPressed: _addItem),
      ]),
    ];
  }

  List<Widget> _visit() => [
        InventoryCard(title: 'Visitor', children: [
          _officeField,
          _text(_visitor, 'Visitor Name', 150, required: true),
          _text(_mobile, 'Mobile No', 30, type: TextInputType.phone),
          _text(_address, 'From Address', 200),
          _field('To Visit', _toVisit?.name, _pickToVisit, hint: 'Select employee', required: true),
          _text(_idCard, 'ID Card', 100),
          _text(_visitRemarks, 'Remarks', 500),
        ]),
      ];

  @override
  Widget build(BuildContext context) {
    final ready = _o != null;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.dark,
          child: SoftBackground(
            child: SafeArea(
              bottom: false,
              child: Column(children: [
                const QuotationHeader(title: 'Gate In Out'),
                Expanded(
                  child: !ready
                      ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                      : SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(12, 18, 12, 24),
                          // What is being saved cannot change under it.
                          child: AbsorbPointer(
                            absorbing: _saving,
                            child: Column(children: [
                              _KindBar(selected: _kind, onSelect: _setKind),
                              const SizedBox(height: 18),
                              for (final c in _isVisitor ? _visit() : _goods()) Padding(padding: const EdgeInsets.only(bottom: 18), child: c),
                            ]),
                          ),
                        ),
                ),
                if (_isVisitor)
                  Container(
                    padding: EdgeInsets.fromLTRB(12, 10, 12, 10 + MediaQuery.paddingOf(context).bottom),
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.75), border: const Border(top: BorderSide(color: Colors.white))),
                    child: SalesPrimaryButton(label: 'Save', busy: _saving, onPressed: ready && !_saving ? _save : null),
                  )
                else
                  InventorySaveBar(total: round3(_lines.fold(0.0, (t, l) => t + l.qty)), saving: _saving, onSave: ready ? _save : null),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Gate In | Gate Out | Visitor, the chosen one filled.
class _KindBar extends StatelessWidget {
  const _KindBar({required this.selected, required this.onSelect});
  final String selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18), boxShadow: const [BoxShadow(color: Color(0x1F1E1B4B), blurRadius: 10, offset: Offset(0, 4))]),
        child: Row(children: [
          for (final k in gateKinds)
            Expanded(
              child: Semantics(
                button: true,
                selected: k == selected,
                child: InkWell(
                  onTap: () => onSelect(k),
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    height: 44,
                    alignment: Alignment.center,
                    decoration: k == selected ? BoxDecoration(gradient: quotationGradient, borderRadius: BorderRadius.circular(14)) : null,
                    child: Text(k, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: k == selected ? Colors.white : AppColors.inkSoft)),
                  ),
                ),
              ),
            ),
        ]),
      );
}

/// The documents of one reference type, loaded when it opens.
class _ReferenceSheet extends StatefulWidget {
  const _ReferenceSheet({required this.type, required this.load});
  final String type;
  final Future<List<GateReference>> Function() load;

  @override
  State<_ReferenceSheet> createState() => _ReferenceSheetState();
}

class _ReferenceSheetState extends State<_ReferenceSheet> {
  List<GateReference>? _all;
  String? _error;
  var _term = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final all = await widget.load();
      if (mounted) setState(() => _all = all);
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Widget _list(List<GateReference> all) {
    final shown = all.where((r) => '${r.number}\n${r.party}'.toLowerCase().contains(_term)).toList();
    if (shown.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(all.isEmpty ? 'No ${widget.type} of this office is waiting at the gate.' : 'Nothing found', textAlign: TextAlign.center, style: const TextStyle(color: AppColors.inkMuted)),
      );
    }
    return ListView.separated(
      itemCount: shown.length,
      separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.line),
      itemBuilder: (_, i) {
        final r = shown[i];
        return ListTile(title: Text(r.number), subtitle: Text([if (r.party.isNotEmpty) r.party, orderDate(r.date), '${r.lines.length} ${r.lines.length == 1 ? 'item' : 'items'}'].join(' · ')), onTap: () => Navigator.pop(context, r));
      },
    );
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.6,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(widget.type, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
              const SizedBox(height: 10),
              TextField(onChanged: (v) => setState(() => _term = v.trim().toLowerCase()), decoration: const InputDecoration(hintText: 'Search', prefixIcon: Icon(Icons.search_rounded))),
              const SizedBox(height: 6),
              Expanded(
                child: _error != null
                    ? Center(child: QuotationProblem(text: _error!, onRetry: _load))
                    : _all == null
                        ? const Center(child: LogoLoader())
                        : _list(_all!),
              ),
            ]),
          ),
        ),
      );
}
