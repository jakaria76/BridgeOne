import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart';
import '../widgets/animated_logo.dart';
import 'requisition_api.dart';

String _n(double v) => taka(v).replaceFirst('৳ ', '');

/// Create Requisition (and Edit / New PR from an existing one), as the ERP's
/// CreateRequisitionView: Requisition Info, Create From Sales Order, Add Item, Items, then
/// Save or Save & New. Pops the saved requisition's number.
class RequisitionFormScreen extends StatefulWidget {
  const RequisitionFormScreen({super.key, required this.api, required this.scope, this.edit, this.copy});
  final RequisitionApi api;
  final SalesScope scope;
  final Requisition? edit, copy;

  static Future<String?> open(BuildContext context, {required RequisitionApi api, required SalesScope scope, Requisition? edit, Requisition? copy}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => RequisitionFormScreen(api: api, scope: scope, edit: edit, copy: copy)));

  @override
  State<RequisitionFormScreen> createState() => _RequisitionFormScreenState();
}

class _RequisitionFormScreenState extends State<RequisitionFormScreen> {
  RequisitionOptions? _o;
  String? _error;
  String? _busy;

  late DateTime _date = widget.api.today, _expected = widget.api.today;
  var _target = 'Employee';
  String? _employeeId;
  String _employeeName = '';
  var _department = 'Operations';
  String? _officeId, _warehouseId;
  var _inventoryType = 'Inventory Item';
  final _remarks = TextEditingController();
  var _fromSo = false;
  final _soIds = <String>{};
  final _lines = <RequisitionLine>[];

  // Add Item
  String? _itemType, _cat1, _cat2, _cat3;
  RequisitionItem? _item;
  final _qty = TextEditingController();
  final _cost = TextEditingController();
  final _desc = TextEditingController();

  Requisition? get _source => widget.edit ?? widget.copy;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_remarks, _qty, _cost, _desc]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final o = await widget.api.options(widget.scope);
      if (!mounted) return;
      setState(() {
        _o = o;
        final s = _source;
        if (s != null) {
          if (widget.edit != null) {
            _date = s.date;
            _expected = s.requiredDate;
          }
          _target = s.target;
          _department = requisitionDepartments.contains(s.department) ? s.department : 'Operations';
          _employeeName = s.target == 'Employee' ? s.requestedBy : '';
          _employeeId = o.employees.where((e) => e.name == s.requestedBy).firstOrNull?.id;
          _officeId = s.officeId;
          _warehouseId = s.warehouseId;
          _inventoryType = s.inventoryType;
          _remarks.text = s.remarks ?? '';
          _lines.addAll([for (final l in s.lines) RequisitionLine(itemId: l.itemId, code: l.code, name: l.name, uom: l.uom, qty: l.qty, rate: l.rate, remarks: l.remarks)]);
        } else {
          _officeId = o.defaultOfficeId;
          _warehouseId = o.warehouseOf(_officeId);
          final me = o.employees.where((e) => e.id == o.me).firstOrNull;
          if (me != null) {
            _employeeId = me.id;
            _employeeName = me.name;
          }
        }
      });
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  double get _total => _lines.fold(0.0, (s, l) => s + l.total);

  Future<DateTime?> _pickDay(DateTime v, String help) => showDatePicker(context: context, initialDate: v, firstDate: DateTime(widget.api.today.year - 1), lastDate: DateTime(widget.api.today.year + 2), helpText: help);

  Future<T?> _pickFrom<T>(String title, List<(T, String, String?)> options) => showModalBottomSheet<T>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        builder: (_) => _PickSheet<T>(title: title, options: options),
      );

  Future<void> _pickEmployee() async {
    final o = _o!;
    final id = await _pickFrom<String>('Employee', [for (final e in o.employees) (e.id, e.phone == null ? e.name : '${e.name} (${e.phone})', [e.code, e.department].whereType<String>().join(' · '))]);
    if (id == null) return;
    final e = o.employees.firstWhere((e) => e.id == id);
    setState(() {
      _employeeId = id;
      _employeeName = e.name;
      if (e.department != null && requisitionDepartments.contains(e.department)) _department = e.department!;
    });
  }

  List<RequisitionItem> get _visibleItems {
    final o = _o!;
    final chosen = _cat3 ?? _cat2 ?? _cat1;
    Set<String>? allowed;
    if (chosen != null) {
      allowed = {chosen};
      for (var grew = true; grew;) {
        grew = false;
        for (final c in o.categories) {
          if (c.parentId != null && allowed.contains(c.parentId) && allowed.add(c.id)) grew = true;
        }
      }
    }
    return [
      for (final i in o.items)
        if ((_itemType == null || i.itemType == _itemType) && (allowed == null || (i.categoryId != null && allowed.contains(i.categoryId)))) i,
    ];
  }

  Future<void> _pickItem() async {
    final items = _visibleItems;
    final id = await _pickFrom<String>('Item', [for (final i in items) (i.id, '${i.code} - ${i.name}', '${i.uom} · stock ${_n(i.stock)}')]);
    if (id == null) return;
    final i = items.firstWhere((i) => i.id == id);
    setState(() {
      _item = i;
      if (_qty.text.trim().isEmpty) _qty.text = '1';
      _cost.text = i.cost == i.cost.roundToDouble() ? i.cost.toInt().toString() : i.cost.toString();
      _desc.text = i.name;
    });
  }

  void _addItem() {
    FocusScope.of(context).unfocus();
    final i = _item;
    if (i == null) return _toast('Please search and select an item first.');
    final qty = double.tryParse(_qty.text.trim());
    if (qty == null || qty <= 0) return _toast('Please enter a valid request quantity greater than 0.');
    final cost = double.tryParse(_cost.text.trim()) ?? 0;
    if (cost < 0) return _toast('The estimated price cannot be negative.');
    setState(() {
      _lines.add(RequisitionLine(itemId: i.id, code: i.code, name: i.name, uom: i.uom, qty: qty, rate: cost, remarks: _desc.text.trim() == i.name ? null : _desc.text.trim()));
      _item = null;
      _qty.clear();
      _cost.clear();
      _desc.clear();
    });
  }

  Future<void> _pickOrders() async {
    final o = _o!;
    final picked = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _OrderSheet(orders: o.salesOrders, initial: _soIds),
    );
    if (picked == null || !mounted) return;
    final chosen = [for (final s in o.salesOrders) if (picked.contains(s.id)) s];
    setState(() {
      _soIds
        ..clear()
        ..addAll(picked);
      _lines.removeWhere((l) => (l.remarks ?? '').startsWith('SO '));
      for (final s in chosen) {
        for (final l in s.lines) {
          _lines.add(RequisitionLine(itemId: l.itemId, code: l.code, name: l.name, uom: l.uom, qty: l.qty, rate: 0, remarks: 'SO ${s.number}'));
        }
      }
      if (chosen.isNotEmpty) {
        if (widget.edit == null && chosen.first.officeId != _officeId && o.offices.any((x) => x.id == chosen.first.officeId)) {
          _officeId = chosen.first.officeId;
          _warehouseId = o.warehouseOf(_officeId);
        }
        if (_remarks.text.trim().isEmpty) _remarks.text = 'Against Sales Order: ${chosen.map((s) => '${s.number} (${s.customer})').join(', ')}';
      }
    });
    if (chosen.isNotEmpty) _toast('Loaded ${chosen.fold(0, (s, o) => s + o.lines.length)} item(s) from ${chosen.length} sales order(s). Enter their estimated rates if known.');
  }

  RequisitionInput _input() => RequisitionInput(
        officeId: _officeId ?? '',
        warehouseId: _warehouseId ?? '',
        date: _date,
        requiredDate: _expected,
        target: _target,
        requester: _target == 'Department' ? _department : _employeeName,
        department: _department,
        inventoryType: _inventoryType,
        remarks: _remarks.text,
        lines: _lines,
      );

  Future<void> _save(bool andNew) async {
    FocusScope.of(context).unfocus();
    if (_busy != null) return;
    final input = _input();
    final invalid = RequisitionApi.validate(input);
    if (invalid != null) return _toast(invalid);
    setState(() => _busy = andNew ? 'new' : 'save');
    try {
      if (widget.edit != null) {
        await widget.api.update(widget.scope, widget.edit!.id, input);
        if (mounted) Navigator.of(context).pop(widget.edit!.number);
        return;
      }
      final saved = await widget.api.create(widget.scope, input);
      if (!mounted) return;
      if (andNew) {
        _toast('Requisition ${saved.number} created! Ready for new entry.');
        setState(() {
          _busy = null;
          _lines.clear();
          _soIds.clear();
          _fromSo = false;
          _remarks.clear();
        });
      } else {
        Navigator.of(context).pop(saved.number);
      }
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = null);
        _toast(e.message);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final o = _o;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              QuotationHeader(title: widget.edit != null ? 'Edit ${widget.edit!.number}' : 'Create Requisition'),
              Expanded(
                child: o == null
                    ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                    : ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [_info(o), const SizedBox(height: 16), _addCard(o), const SizedBox(height: 16), _itemsCard()]),
              ),
              Container(
                padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + bottom),
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), border: const Border(top: BorderSide(color: Colors.white))),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      const Text('Item Total', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                      FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(_n(_total), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
                    ]),
                  ),
                  if (widget.edit == null) ...[
                    OutlinedButton(
                      onPressed: o == null || _busy != null ? null : () => _save(true),
                      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52), padding: const EdgeInsets.symmetric(horizontal: 16), backgroundColor: Colors.white, side: const BorderSide(color: Colors.white), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                      child: _busy == 'new' ? const SizedBox(width: 24, height: 24, child: LogoLoader(size: 24, wait: false)) : const Text('Save & New', style: TextStyle(fontSize: 15.5, color: AppColors.inkSoft)),
                    ),
                    const SizedBox(width: 8),
                  ],
                  SizedBox(width: 120, child: SalesPrimaryButton(label: 'Save', busy: _busy == 'save', onPressed: o == null || _busy != null ? null : () => _save(false))),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _card(String title, List<Widget> children) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24), boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))]),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), gradient: const LinearGradient(colors: [Colors.white, Color(0xFFE4EBFB)], begin: Alignment.topCenter, end: Alignment.bottomCenter)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink)),
            const Divider(height: 18, color: Color(0xFFE6EAF4)),
            for (final c in children) Padding(padding: const EdgeInsets.only(bottom: 12), child: c),
          ]),
        ),
      );

  Widget _drop<T>(String label, T? value, List<(T?, String)> items, ValueChanged<T?>? onChanged, {Key? key, String? hint}) => DropdownButtonFormField<T?>(
        key: key,
        initialValue: items.any((i) => i.$1 == value) ? value : null,
        isExpanded: true,
        decoration: salesFieldDecoration(label),
        hint: hint == null ? null : Text(hint),
        items: [for (final (v, t) in items) DropdownMenuItem<T?>(value: v, child: Text(t, overflow: TextOverflow.ellipsis))],
        onChanged: onChanged,
      );

  Widget _info(RequisitionOptions o) {
    final warehouses = [for (final w in o.warehouses) if (w.officeId == _officeId) w];
    return _card('Requisition Info', [
      SalesTapField(label: 'Date', value: orderDate(_date), icon: Icons.calendar_month_rounded, onTap: () async {
        final p = await _pickDay(_date, 'Date');
        if (p != null) setState(() => _date = p);
      }),
      SalesTapField(label: 'Expected Date', value: orderDate(_expected), icon: Icons.calendar_month_rounded, onTap: () async {
        final p = await _pickDay(_expected, 'Expected Date');
        if (p != null) setState(() => _expected = p);
      }),
      _drop<String>('Request Type', _target, [for (final t in requestTypes) (t, t)], (v) => setState(() => _target = v ?? 'Employee')),
      if (_target == 'Employee')
        SalesTapField(
          label: 'Employee',
          value: _employeeName.isEmpty ? null : (o.employees.where((e) => e.id == _employeeId).map((e) => e.phone == null ? e.name : '${e.name} (${e.phone})').firstOrNull ?? _employeeName),
          placeholder: 'Select Employee',
          icon: Icons.keyboard_arrow_down_rounded,
          onTap: _pickEmployee,
        )
      else
        _drop<String>('Department', _department, [for (final d in requisitionDepartments) (d, d)], (v) => setState(() => _department = v ?? 'Operations')),
      _drop<String>('Office', _officeId, [for (final x in o.offices) (x.id, x.name)], (v) => setState(() {
            _officeId = v;
            _warehouseId = o.warehouseOf(v);
          }), hint: 'Select Office'),
      _drop<String>('Warehouse', _warehouseId, [for (final w in warehouses) (w.id, w.name)], (v) => setState(() => _warehouseId = v), key: ValueKey('wh-$_officeId'), hint: warehouses.isEmpty ? 'No warehouse for this office' : 'Select Warehouse'),
      _drop<String>('Inventory Type', _inventoryType, [for (final t in inventoryTypes) (t, t)], (v) => setState(() => _inventoryType = v ?? 'Inventory Item')),
      TextField(controller: _remarks, maxLength: 600, minLines: 1, maxLines: 3, decoration: salesFieldDecoration('Remarks').copyWith(counterText: '')),
      InkWell(
        onTap: () => setState(() => _fromSo = !_fromSo),
        child: Row(children: [
          Checkbox(value: _fromSo, onChanged: (v) => setState(() => _fromSo = v ?? false)),
          const Text('Create From Sales Order', style: TextStyle(fontSize: 16, color: AppColors.ink)),
        ]),
      ),
      if (_fromSo)
        SalesTapField(
          label: 'Sales Orders',
          value: _soIds.isEmpty ? null : [for (final s in o.salesOrders) if (_soIds.contains(s.id)) s.number].join(', '),
          placeholder: o.salesOrders.isEmpty ? 'No sales order' : 'Select Sales Orders...',
          icon: Icons.keyboard_arrow_down_rounded,
          onTap: o.salesOrders.isEmpty ? null : _pickOrders,
        ),
    ]);
  }

  Widget _addCard(RequisitionOptions o) {
    final types = {for (final i in o.items) ?i.itemType}.toList()..sort();
    List<(String?, String)> cats(int level, String? parent) => [(null, 'All'), for (final c in o.categories) if (c.level == level && (level == 1 || c.parentId == parent)) (c.id, c.name)];
    final i = _item;
    return _card('Add Item', [
      _drop<String>('Item Type', _itemType, [(null, 'All'), for (final t in types) (t, t)], (v) => setState(() => _itemType = v)),
      _drop<String>('Category', _cat1, cats(1, null), (v) => setState(() {
            _cat1 = v;
            _cat2 = null;
            _cat3 = null;
          })),
      _drop<String>('Sub Category', _cat2, cats(2, _cat1), _cat1 == null ? null : (v) => setState(() {
            _cat2 = v;
            _cat3 = null;
          }), key: ValueKey('c2-$_cat1')),
      _drop<String>('Minor Category', _cat3, cats(3, _cat2), _cat2 == null ? null : (v) => setState(() => _cat3 = v), key: ValueKey('c3-$_cat2')),
      SalesTapField(label: 'Item', value: i == null ? null : '${i.code} - ${i.name}', placeholder: 'Select / Search Item', icon: Icons.keyboard_arrow_down_rounded, onTap: _pickItem),
      TextField(
        controller: _qty,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
        decoration: salesFieldDecoration('Request Quantity').copyWith(suffixText: i?.uom),
      ),
      TextField(
        controller: _cost,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
        decoration: salesFieldDecoration('Last Cost'),
      ),
      InputDecorator(
        decoration: salesFieldDecoration('Average Cost').copyWith(fillColor: const Color(0xFFE5E9F2)),
        child: Text(i == null ? '' : _n(i.cost), style: const TextStyle(fontSize: 15, color: AppColors.inkSoft)),
      ),
      TextField(controller: _desc, maxLength: 500, decoration: salesFieldDecoration('Description').copyWith(counterText: '')),
      Material(
        color: Colors.white.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: _addItem,
          child: const SizedBox(height: 56, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(Icons.add_rounded, color: AppColors.ink), SizedBox(width: 10), Text('Add Item', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w500, color: AppColors.ink))])),
        ),
      ),
    ]);
  }

  Widget _itemsCard() => _card('Items (${_lines.length})', [
        if (_lines.isEmpty)
          const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No items yet', text: 'Pick an item above and press Add Item.')
        else
          for (final (i, l) in _lines.indexed)
            Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(16)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                    Text('${l.code} · ${_n(l.qty)} ${l.uom} × ${_n(l.rate)}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                    if (l.remarks != null) Text(l.remarks!, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                    const SizedBox(height: 6),
                    Row(children: [
                      _Step(icon: Icons.remove_rounded, onTap: l.qty > 1 ? () => setState(() => _lines[i] = _copy(l, qty: l.qty - 1)) : null),
                      Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Text(_n(l.qty), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
                      _Step(icon: Icons.add_rounded, onTap: () => setState(() => _lines[i] = _copy(l, qty: l.qty + 1))),
                      const SizedBox(width: 12),
                      TextButton(onPressed: () => _editRate(i), child: Text(l.rate == 0 ? 'Set rate' : 'Rate ${_n(l.rate)}')),
                    ]),
                  ]),
                ),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(_n(l.total), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                  IconButton(tooltip: 'Remove', onPressed: () => setState(() => _lines.removeAt(i)), icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger)),
                ]),
              ]),
            ),
      ]);

  RequisitionLine _copy(RequisitionLine l, {double? qty, double? rate}) =>
      RequisitionLine(itemId: l.itemId, code: l.code, name: l.name, uom: l.uom, qty: qty ?? l.qty, rate: rate ?? l.rate, remarks: l.remarks);

  Future<void> _editRate(int i) async {
    final c = TextEditingController(text: _lines[i].rate == 0 ? '' : _n(_lines[i].rate).replaceAll(',', ''));
    final v = await showDialog<double>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(_lines[i].name),
        content: TextField(controller: c, autofocus: true, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: salesFieldDecoration('Estimated Rate')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, double.tryParse(c.text.trim()) ?? 0), child: const Text('Set')),
        ],
      ),
    );
    c.dispose();
    if (v != null && v >= 0 && mounted) setState(() => _lines[i] = _copy(_lines[i], rate: v));
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: const Color(0xFFE8EDF7),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(borderRadius: BorderRadius.circular(10), onTap: onTap, child: SizedBox(width: 30, height: 30, child: Icon(icon, size: 18, color: onTap == null ? AppColors.inkMuted : AppColors.ink))),
      );
}

class _PickSheet<T> extends StatefulWidget {
  const _PickSheet({required this.title, required this.options});
  final String title;
  final List<(T, String, String?)> options;

  @override
  State<_PickSheet<T>> createState() => _PickSheetState<T>();
}

class _PickSheetState<T> extends State<_PickSheet<T>> {
  var _term = '';

  @override
  Widget build(BuildContext context) {
    final t = _term.toLowerCase();
    final found = [for (final o in widget.options) if (t.isEmpty || o.$2.toLowerCase().contains(t) || (o.$3 ?? '').toLowerCase().contains(t)) o];
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + MediaQuery.viewInsetsOf(context).bottom),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.7,
          child: Column(children: [
            Text(widget.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(height: 8),
            TextField(autofocus: true, onChanged: (v) => setState(() => _term = v.trim()), decoration: InputDecoration(hintText: 'Search (min 3 letters)', prefixIcon: const Icon(Icons.search_rounded), border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)))),
            const SizedBox(height: 6),
            Expanded(
              child: found.isEmpty
                  ? const Center(child: Text('Nothing found', style: TextStyle(color: AppColors.inkMuted)))
                  : ListView.separated(
                      itemCount: found.length,
                      separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.line),
                      itemBuilder: (_, i) => ListTile(
                        title: Text(found[i].$2),
                        subtitle: found[i].$3 == null || found[i].$3!.isEmpty ? null : Text(found[i].$3!),
                        onTap: () => Navigator.pop(context, found[i].$1),
                      ),
                    ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _OrderSheet extends StatefulWidget {
  const _OrderSheet({required this.orders, required this.initial});
  final List<({String id, String number, String customer, String officeId, List<({String? itemId, String code, String name, String uom, double qty})> lines})> orders;
  final Set<String> initial;

  @override
  State<_OrderSheet> createState() => _OrderSheetState();
}

class _OrderSheetState extends State<_OrderSheet> {
  late final _picked = {...widget.initial};

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.7,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Select Sales Orders (Multiple)', textAlign: TextAlign.center, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
              const SizedBox(height: 8),
              Expanded(
                child: ListView(children: [
                  for (final o in widget.orders)
                    CheckboxListTile(
                      value: _picked.contains(o.id),
                      onChanged: (v) => setState(() => v == true ? _picked.add(o.id) : _picked.remove(o.id)),
                      title: Text(o.number),
                      subtitle: Text('${o.customer} · ${o.lines.length} item${o.lines.length == 1 ? '' : 's'}'),
                    ),
                ]),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, _picked),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                child: Text('Load ${_picked.length} order${_picked.length == 1 ? '' : 's'}'),
              ),
            ]),
          ),
        ),
      );
}
