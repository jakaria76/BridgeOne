import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../core/soft_background.dart';
import '../core/theme.dart';
import '../sales/order_screen.dart' show orderDate;
import '../sales/quotation_form_screen.dart' show SalesPrimaryButton, SalesTapField, salesFieldDecoration;
import '../sales/quotation_screen.dart';
import '../sales/sales_pricing.dart' show round3;
import '../widgets/animated_logo.dart';
import 'inventory_add_item.dart';
import 'inventory_widgets.dart';
import 'store_issue_api.dart';
import 'store_requisition_api.dart';
import 'transfer_request_api.dart';

/// Gives a picked file, or null when nothing was picked.
typedef IssueFilePicker = Future<({String name, Uint8List bytes})?> Function(BuildContext context);

/// A photo (made small enough for the 1 MB limit) or a file of the phone.
Future<({String name, Uint8List bytes})?> pickIssueFile(BuildContext context) async {
  final from = await pickInventory<String>(context, 'Attachment', [
    (value: 'photo', title: 'Take Photo', subtitle: null, search: ''),
    (value: 'file', title: 'Choose File', subtitle: 'PDF, PNG, JPEG or WebP', search: ''),
  ]);
  if (from?.value == 'photo') {
    final shot = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 1400, maxHeight: 1400, imageQuality: 70);
    return shot == null ? null : (name: 'Photo.jpg', bytes: await shot.readAsBytes());
  }
  if (from?.value == 'file') {
    final file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['pdf', 'png', 'jpg', 'jpeg', 'webp']);
    return file == null ? null : (name: file.name, bytes: await file.xFile.readAsBytes());
  }
  return null;
}

/// What both issue forms do: load, pick, save once, and the page around them.
abstract class _IssueFormState<T extends StatefulWidget> extends State<T> {
  StoreIssueApi get api;
  SalesScope get scope;
  IssueFilePicker get picker;
  String get title;

  String? error;
  var saving = false, _savingNew = false;
  IssueFile? file;
  final _scroll = ScrollController();
  bool get ready;

  /// The quantity under the form; null when nothing is entered yet.
  double? get total;
  String get totalLabel => 'Total Qty';
  StoreIssueInput get input;

  Future<void> load();
  List<Widget> cards();

  /// Empties the form for Save & New; null when the form does not offer it.
  VoidCallback? get clear => null;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() => error = null);
    try {
      await load();
    } on SalesException catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  void toast(String text) => inventoryToast(context, text);

  Widget field(String label, String? value, VoidCallback? onTap, {String? hint, bool required = false, IconData icon = Icons.keyboard_arrow_down_rounded}) =>
      SalesTapField(label: label, value: value, placeholder: hint, icon: icon, required: required, onTap: onTap, greyed: onTap == null, showPlaceholder: hint != null);

  Widget dateField(String label, DateTime value, ValueChanged<DateTime> set) => field(
        label,
        orderDate(value),
        () async {
          final year = api.today.year;
          final p = await showDatePicker(context: context, initialDate: value, firstDate: DateTime(year - 1), lastDate: DateTime(year + 2, 12, 31), helpText: label);
          if (p != null && mounted) setState(() => set(p));
        },
        required: true,
        icon: Icons.calendar_month_rounded,
      );

  Future<void> pickPerson(String title, List<({String id, String code, String name, String? phone})> employees, ValueChanged<RequisitionParty?> set, {bool clearable = false}) async {
    final p = await pickInventory<RequisitionParty>(context, title, [for (final e in employees) (value: (id: e.id, name: e.name), title: e.name, subtitle: e.code, search: e.phone ?? '')], clearable: clearable);
    if (p != null && mounted) setState(() => set(p.value));
  }

  Future<void> _attach() async {
    try {
      final picked = await picker(context);
      if (picked == null || !mounted) return;
      final made = IssueFile.of(picked.name, picked.bytes);
      setState(() => file = made);
    } on SalesException catch (e) {
      if (mounted) toast(e.message);
    } on PlatformException {
      if (mounted) toast('Could not open the camera or the files. Check the app permissions.');
    }
  }

  Widget attachment() {
    final f = file;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Attachment', style: TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
      const SizedBox(height: 6),
      Material(
        color: Colors.white.withValues(alpha: 0.85),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: Color(0xFFDDE6F5))),
        child: InkWell(
          onTap: _attach,
          borderRadius: BorderRadius.circular(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 54),
            child: Row(children: [
              const SizedBox(width: 14),
              const Icon(Icons.upload_rounded, color: AppColors.accent),
              const SizedBox(width: 10),
              Expanded(child: Text(f?.name ?? 'Attach File (Max 1MB)', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5, color: AppColors.ink))),
              if (f != null) IconButton(tooltip: 'Remove File', onPressed: () => setState(() => file = null), icon: const Icon(Icons.close_rounded, color: AppColors.danger)),
            ]),
          ),
        ),
      ),
    ]);
  }

  Future<void> save({bool another = false}) async {
    if (saving) return;
    FocusScope.of(context).unfocus();
    final made = input;
    final invalid = StoreIssueApi.validate(made);
    if (invalid != null) return toast(invalid);
    setState(() {
      saving = true;
      _savingNew = another;
    });
    try {
      final number = await api.create(scope, made);
      if (!mounted) return;
      setState(() => saving = false);
      if (!another) return Navigator.of(context).pop(number);
      setState(() {
        file = null;
        clear!();
      });
      if (_scroll.hasClients) _scroll.jumpTo(0);
      toast('$number saved.');
    } on SalesException catch (e) {
      if (!mounted) return;
      setState(() => saving = false);
      toast(e.message);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !saving,
        child: Scaffold(
          body: AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle.dark,
            child: SoftBackground(
              child: SafeArea(
                bottom: false,
                child: Column(children: [
                  QuotationHeader(title: title),
                  Expanded(
                    child: !ready
                        ? Center(child: error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: error!, onRetry: _start)))
                        : SingleChildScrollView(
                            controller: _scroll,
                            padding: const EdgeInsets.fromLTRB(12, 18, 12, 24),
                            // What is being saved cannot change under it.
                            child: AbsorbPointer(
                              absorbing: saving,
                              child: Column(children: [for (final c in cards()) Padding(padding: const EdgeInsets.only(bottom: 18), child: c)]),
                            ),
                          ),
                  ),
                  InventorySaveBar(label: totalLabel, total: total, saving: saving, savingNew: _savingNew, onSave: ready ? save : null, onSaveNew: ready && clear != null ? () => save(another: true) : null),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// "Issue Create": stock given out against an approved requisition. Pops the issue's number.
class StoreIssueFormScreen extends StatefulWidget {
  const StoreIssueFormScreen({super.key, required this.api, required this.scope, required this.requisition, this.picker = pickIssueFile});
  final StoreIssueApi api;
  final SalesScope scope;
  final StoreRequisition requisition;
  final IssueFilePicker picker;

  static Future<String?> open(BuildContext context, {required StoreIssueApi api, required SalesScope scope, required StoreRequisition requisition, IssueFilePicker picker = pickIssueFile}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoreIssueFormScreen(api: api, scope: scope, requisition: requisition, picker: picker)));

  @override
  State<StoreIssueFormScreen> createState() => _StoreIssueFormScreenState();
}

class _StoreIssueFormScreenState extends _IssueFormState<StoreIssueFormScreen> {
  late DateTime _date = api.today;
  var _type = storeIssueTypes.first;
  RequisitionParty? _receiver;
  StoreIssueOptions? _o;
  Map<String, double>? _stock;
  var _all = false;

  /// The quantity to issue of each line, and the batches it comes from.
  late final _qty = [for (final _ in widget.requisition.lines) TextEditingController()];
  late final _batches = [for (final _ in widget.requisition.lines) const <BatchQty>[]];

  @override
  StoreIssueApi get api => widget.api;
  @override
  SalesScope get scope => widget.scope;
  @override
  IssueFilePicker get picker => widget.picker;
  @override
  String get title => 'Issue Create';
  @override
  bool get ready => _o != null && _stock != null;
  @override
  String get totalLabel => 'Total Requested';
  @override
  double? get total => widget.requisition.qty;

  /// Materials of a production order always go to Production.
  bool get _production => widget.requisition.reference != null || widget.requisition.forType.isEmpty;

  @override
  void dispose() {
    for (final c in _qty) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Future<void> load() async {
    final warehouse = widget.requisition.warehouseId;
    final [o as StoreIssueOptions, stock as Map<String, double>] = await Future.wait<Object>([
      api.options(scope),
      warehouse == null ? Future.value(const <String, double>{}) : api.stock(scope, warehouse),
    ]);
    if (!mounted) return;
    setState(() {
      _o = o;
      _stock = stock;
    });
  }

  double _entered(int i) => round3(double.tryParse(_qty[i].text.trim()) ?? 0);

  @override
  StoreIssueInput get input => StoreIssueInput.against(widget.requisition, date: _date, issueType: _type, receiveBy: _receiver, file: file, lines: [
        for (final (i, l) in widget.requisition.lines.indexed)
          if (_entered(i) > 0) TransferRequestLine(itemId: l.itemId, code: l.code, name: l.name, uom: l.uom, qty: _entered(i), remarks: batchRemark(_batches[i])),
      ]);

  @override
  Future<void> save({bool another = false}) async {
    for (final (i, l) in widget.requisition.lines.indexed) {
      if (_entered(i) > l.openQty + 1e-6) return toast('${l.name}: cannot exceed remaining quantity (${inventoryFigure(l.openQty)}).');
    }
    await super.save();
  }

  static String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v';

  /// A quantity entered by hand: one batch follows it; shares of several no longer fit.
  void _qtyChanged(int i) {
    if (_batches[i].length > 1) _batches[i] = const [];
  }

  void _issueAll(bool on) => setState(() {
        _all = on;
        for (final (i, l) in widget.requisition.lines.indexed) {
          _qty[i].text = on && l.openQty > 0 ? _plain(l.openQty) : '';
          _qtyChanged(i);
        }
      });

  Future<void> _selectBatch(int i) async {
    FocusScope.of(context).unfocus();
    final r = widget.requisition, l = r.lines[i];
    if (r.warehouseId == null) return toast('This requisition has no warehouse.');
    final picked = await showModalBottomSheet<List<BatchQty>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _BatchSheet(
        name: l.name,
        uom: l.uom,
        load: () => api.batches(scope, r.warehouseId!, l.itemId),
        // One batch takes the whole quantity entered.
        initial: _batches[i].length == 1 ? [(code: _batches[i].first.code, qty: _entered(i))] : _batches[i],
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _batches[i] = picked;
      if (picked.isNotEmpty) {
        _qty[i].text = _plain(round3(picked.fold(0.0, (t, b) => t + b.qty)));
        _all = false;
      }
    });
  }

  @override
  List<Widget> cards() {
    final r = widget.requisition;
    String or(String? v, String none) => (v ?? '').trim().isEmpty ? none : v!.trim();
    return [
      InventoryCard(title: 'Requisition No: ${r.number}', children: [
        InventoryInfo('Office', or(r.office, 'N/A')),
        InventoryInfo('Warehouse', or(r.warehouse, 'N/A')),
        InventoryInfo('Type', or(r.forType, 'N/A')),
        if (r.forType != 'Project' && r.forType.isNotEmpty) InventoryInfo(r.forType, or(r.forName, '-')),
        InventoryInfo('Project', r.forType == 'Project' ? or(r.forName, '-') : '-'),
        InventoryInfo('Remarks', or(r.remarks, '-')),
        dateField('Issue Date', _date, (v) => _date = v),
        field(
          'Issue Type',
          _type,
          _production
              ? null
              : () async {
                  final p = await pickInventory<String>(context, 'Issue Type', [for (final t in storeIssueTypes) (value: t, title: t, subtitle: null, search: '')]);
                  if (p?.value != null && mounted) setState(() => _type = p!.value!);
                },
        ),
        field('Receive By', _receiver?.name, () => pickPerson('Receive By', _o!.base.base.employees, (v) => _receiver = v, clearable: true), hint: 'Select Employee'),
        attachment(),
      ]),
      InventoryCard(
        title: 'Items (${r.lines.length})',
        trailing: InkWell(
          onTap: () => _issueAll(!_all),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Checkbox(value: _all, visualDensity: VisualDensity.compact, onChanged: (v) => _issueAll(v ?? false)),
            const Text('Issue All?', style: TextStyle(fontSize: 14.5, color: AppColors.ink)),
          ]),
        ),
        children: [for (final (i, l) in r.lines.indexed) _line(i, l)],
      ),
    ];
  }

  Widget _line(int i, StoreRequisitionLine l) {
    final have = _stock![l.itemId] ?? 0, qty = _entered(i), open = l.openQty;
    final wrong = qty > open + 1e-6
        ? 'Only ${inventoryFigure(open)} remains to be issued'
        : qty > have + 1e-9
            ? 'Only ${inventoryFigure(have)} in stock'
            : null;
    return InventorySurface(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 24, child: Text('${i + 1}', style: const TextStyle(fontSize: 14, height: 1.5, color: AppColors.inkSoft))),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink)),
              Text('${l.code} · ${l.uom}', style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
            ]),
          ),
        ]),
        const SizedBox(height: 6),
        if (open <= 0)
          const Text('Fully issued', style: TextStyle(fontSize: 13.5, color: AppColors.inkMuted))
        else ...[
          const Text('Issue QTY *', style: TextStyle(fontSize: 13, color: AppColors.inkSoft)),
          const SizedBox(height: 4),
          InventoryQtyField(
            controller: _qty[i],
            uom: l.uom,
            hint: 'Issue Quantity',
            onChanged: (_) => setState(() {
              _all = false;
              _qtyChanged(i);
            }),
          ),
        ],
        if (wrong != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(wrong, style: const TextStyle(fontSize: 12.5, color: AppColors.danger))),
        const SizedBox(height: 10),
        InventoryFigures([('Request QTY', inventoryFigure(l.qty)), ('Stock', inventoryFigure(have)), ('Remaining', inventoryFigure(open))], highlight: have < open ? 'Stock' : null),
        if (l.batch && open > 0) ...[
          Align(alignment: Alignment.centerLeft, child: InventoryLink('Select Batch', Icons.inventory_2_rounded, () => _selectBatch(i))),
          if (_batches[i].isNotEmpty) Text(batchRemark(_batches[i])!, style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
        ],
      ]),
    );
  }
}

/// How much comes from which batch: the known ones, or one typed in.
class _BatchSheet extends StatefulWidget {
  const _BatchSheet({required this.name, required this.uom, required this.load, required this.initial});
  final String name, uom;
  final Future<List<KnownBatch>> Function() load;
  final List<BatchQty> initial;

  @override
  State<_BatchSheet> createState() => _BatchSheetState();
}

class _BatchSheetState extends State<_BatchSheet> {
  List<KnownBatch>? _known;
  String? _error;
  final _qty = <String, TextEditingController>{};
  final _code = TextEditingController(), _codeQty = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [..._qty.values, _code, _codeQty]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final known = await widget.load();
      if (!mounted) return;
      setState(() {
        _known = known;
        for (final b in known) {
          _qty[b.code] = TextEditingController();
        }
        for (final b in widget.initial) {
          final at = _qty[b.code] ?? _codeQty;
          if (at == _codeQty) _code.text = b.code;
          at.text = b.qty > 0 ? _StoreIssueFormScreenState._plain(b.qty) : '';
        }
      });
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  static double _num(TextEditingController c) => round3(double.tryParse(c.text.trim()) ?? 0);

  /// Commas and the like would make the saved batch list unreadable.
  String get _typed => _code.text.replaceAll(RegExp(r'[,|()]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  List<BatchQty> get _picked => [
        for (final e in _qty.entries)
          if (_num(e.value) > 0) (code: e.key, qty: _num(e.value)),
        if (_num(_codeQty) > 0 && _typed.isNotEmpty) (code: _typed, qty: _num(_codeQty)),
      ];

  Widget _row(Widget title, TextEditingController qty) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(children: [
          Expanded(child: title),
          const SizedBox(width: 10),
          SizedBox(width: 130, child: InventoryQtyField(controller: qty, uom: widget.uom, onChanged: (_) => setState(() {}))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final known = _known;
    final unnamed = _num(_codeQty) > 0 && _typed.isEmpty;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(12, 0, 12, 14 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Select Batch', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
          Text(widget.name, style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
          const SizedBox(height: 14),
          if (_error != null)
            QuotationProblem(text: _error!, onRetry: _load)
          else if (known == null)
            const Padding(padding: EdgeInsets.all(30), child: Center(child: LogoLoader()))
          else ...[
            if (known.isEmpty) const Padding(padding: EdgeInsets.only(bottom: 12), child: Text('No batch of this item was received in this warehouse. Type the batch code below.', style: TextStyle(fontSize: 13.5, color: AppColors.inkSoft))),
            for (final b in known)
              _row(
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(b.code, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                  Text(['Received ${inventoryFigure(b.qty)}', if (b.expiry != null) 'Exp. ${orderDate(b.expiry!)}'].join(' · '), style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                ]),
                _qty[b.code]!,
              ),
            _row(TextField(controller: _code, maxLength: 60, onChanged: (_) => setState(() {}), decoration: salesFieldDecoration('Other Batch Code').copyWith(counterText: '')), _codeQty),
            if (unnamed) const Padding(padding: EdgeInsets.only(bottom: 12), child: Text('Type the batch code.', style: TextStyle(fontSize: 13, color: AppColors.danger))),
            Row(children: [
              Expanded(child: InventoryResetButton(onPressed: () => Navigator.pop<List<BatchQty>>(context, const []))),
              const SizedBox(width: 10),
              Expanded(child: SalesPrimaryButton(label: 'Apply', onPressed: unnamed ? null : () => Navigator.pop(context, _picked))),
            ]),
          ],
        ]),
      ),
    );
  }
}

/// "Direct Store Issue": stock given out without a requisition, or for one chosen on the form.
/// Pops the issue's number.
class DirectStoreIssueScreen extends StatefulWidget {
  const DirectStoreIssueScreen({super.key, required this.api, required this.scope, this.picker = pickIssueFile});
  final StoreIssueApi api;
  final SalesScope scope;
  final IssueFilePicker picker;

  static Future<String?> open(BuildContext context, {required StoreIssueApi api, required SalesScope scope, IssueFilePicker picker = pickIssueFile}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => DirectStoreIssueScreen(api: api, scope: scope, picker: picker)));

  @override
  State<DirectStoreIssueScreen> createState() => _DirectStoreIssueScreenState();
}

class _DirectStoreIssueScreenState extends _IssueFormState<DirectStoreIssueScreen> {
  StoreIssueOptions? _o;
  late DateTime _date = api.today, _created = api.today;
  var _forType = requisitionForTypes.first;
  RequisitionParty? _party, _issueFor, _receiver;
  String? _officeId, _warehouseId;
  final _remarks = TextEditingController();

  /// The requisition this fulfils: who it is for, its warehouse and its items are then fixed.
  StoreRequisition? _requisition;

  /// Stock in the warehouse; null while it loads.
  Map<String, double>? _stock = const {};
  var _stockFailed = false;
  final _lines = <TransferRequestLine>[];

  /// A new key empties the Add Item card.
  var _round = 0;

  @override
  StoreIssueApi get api => widget.api;
  @override
  SalesScope get scope => widget.scope;
  @override
  IssueFilePicker get picker => widget.picker;
  @override
  String get title => 'Direct Store Issue';
  @override
  bool get ready => _o != null;
  @override
  double? get total => _lines.isEmpty ? null : _lines.fold<double>(0, (t, l) => t + l.qty);
  @override
  StoreIssueInput get input => StoreIssueInput.direct(
        date: _date,
        createDate: _created,
        forType: _forType,
        party: _party,
        warehouseId: _warehouseId,
        issueFor: _issueFor,
        receiveBy: _receiver,
        remarks: _remarks.text,
        file: file,
        requisition: _requisition,
        lines: List.of(_lines),
      );

  @override
  void dispose() {
    _remarks.dispose();
    super.dispose();
  }

  @override
  Future<void> load() async {
    final o = await api.options(scope);
    if (!mounted) return;
    setState(() {
      _o = o;
      _party = o.base.me;
      _officeId = o.base.myOfficeId;
    });
  }

  @override
  VoidCallback get clear => () {
        _date = _created = api.today;
        _forType = requisitionForTypes.first;
        _party = _o!.base.me;
        _issueFor = _receiver = null;
        _officeId = _o!.base.myOfficeId;
        _warehouseId = null;
        _remarks.clear();
        _requisition = null;
        _stock = const {};
        _stockFailed = false;
        _lines.clear();
        _round++;
      };

  Future<void> _pickParty() async {
    final o = _o!.base;
    if (_forType == 'Employee') return pickPerson(_forType, o.base.employees, (v) => _party = v);
    final options = _forType == 'Project' ? o.projects : [for (final d in o.departments) (id: d, name: d)];
    if (options.isEmpty) return toast('No ${_forType.toLowerCase()} yet. Add one in the ERP.');
    final p = await pickInventory<RequisitionParty>(context, _forType, [for (final x in options) (value: x, title: x.name, subtitle: null, search: '')]);
    if (p != null && mounted) setState(() => _party = p.value);
  }

  Future<void> _pickOffice() async {
    final offices = _o!.base.base.offices;
    if (offices.isEmpty) return toast('No office is open to your login. Ask your administrator.');
    final p = await pickInventory<String>(context, 'Office', [for (final x in offices) (value: x.id, title: x.name, subtitle: null, search: '')]);
    if (p == null || p.value == _officeId || !mounted) return;
    setState(() => _officeId = p.value);
    _setWarehouse(null);
  }

  Iterable<TransferWarehouse> get _warehouses => _o!.base.base.warehouses.where((w) => w.officeId == _officeId);

  Future<void> _pickWarehouse() async {
    if (_warehouses.isEmpty) return toast('This office has no warehouse you can use. Add one in the ERP or choose another office.');
    final p = await pickInventory<String>(context, 'Warehouse', [for (final w in _warehouses) (value: w.id, title: w.name, subtitle: null, search: '')]);
    if (p != null && p.value != _warehouseId && mounted) await _setWarehouse(p.value);
  }

  Future<void> _setWarehouse(String? id) async {
    setState(() {
      _warehouseId = id;
      _stock = id == null ? const {} : null;
      _stockFailed = false;
    });
    if (id == null) return;
    try {
      final stock = await api.stock(scope, id);
      if (mounted && _warehouseId == id) setState(() => _stock = stock);
    } on SalesException catch (e) {
      if (!mounted || _warehouseId != id) return;
      setState(() {
        _stock = const {};
        _stockFailed = true;
      });
      toast(e.message);
    }
  }

  Future<void> _pickIssueFor() async {
    final heads = _o!.expenseHeads;
    if (heads.isEmpty) return toast('No expense account yet. Add one in the ERP (Chart of Accounts).');
    final p = await pickInventory<RequisitionParty>(context, 'Issue For', [for (final h in heads) (value: h, title: h.name, subtitle: null, search: '')]);
    if (p != null && mounted) setState(() => _issueFor = p.value);
  }

  /// Asked for anew each time, so a requisition issued meanwhile is not offered.
  var _findingRequisitions = false;
  Future<void> _pickRequisition() async {
    if (_findingRequisitions) return;
    setState(() => _findingRequisitions = true);
    List<StoreRequisition>? open;
    try {
      open = await api.approved(scope);
    } on SalesException catch (e) {
      if (mounted) toast(e.message);
    }
    if (!mounted) return;
    setState(() => _findingRequisitions = false);
    if (open == null) return;
    if (open.isEmpty && _requisition == null) return toast('No approved requisition is waiting for stock.');
    final p = await pickInventory<StoreRequisition>(
      context,
      'Requisition Code',
      [for (final r in open) (value: r, title: r.number, subtitle: [orderDate(r.date), if (r.forName.isNotEmpty) r.forName, if (r.warehouse.isNotEmpty) r.warehouse].join(' · '), search: r.remarks ?? '')],
      clearable: true,
    );
    if (p == null || !mounted) return;
    final r = p.value;
    if (r == null) return setState(() => _requisition = null);
    final o = _o!.base;
    if (!o.base.warehouses.any((w) => w.id == r.warehouseId)) return toast('${r.number} is for a warehouse you cannot use.');
    setState(() {
      _requisition = r;
      if (requisitionForTypes.contains(r.forType)) _forType = r.forType;
      final id = r.forId ?? (_forType == 'Employee' ? o.base.employees.where((e) => e.name == r.forName).firstOrNull?.id : o.projects.where((p) => p.name == r.forName).firstOrNull?.id);
      if (r.forName.isNotEmpty) _party = (id: id ?? '', name: r.forName);
      _officeId = r.officeId;
      _lines
        ..clear()
        ..addAll([for (final l in r.lines) if (l.openQty > 0) TransferRequestLine(itemId: l.itemId, code: l.code, name: l.name, uom: l.uom, qty: l.openQty)]);
    });
    await _setWarehouse(r.warehouseId);
  }

  Future<String?> _pickBatch(TransferItem item) async {
    if (_warehouseId == null) {
      toast('Select the warehouse first.');
      return null;
    }
    try {
      final known = await api.batches(scope, _warehouseId!, item.id);
      if (!mounted) return null;
      if (known.isEmpty) {
        toast('No batch of ${item.name} was received in this warehouse.');
        return null;
      }
      final p = await pickInventory<String>(context, 'Select Batch', [for (final b in known) (value: b.code, title: b.code, subtitle: ['Received ${inventoryFigure(b.qty)} ${item.uom}', if (b.expiry != null) 'Exp. ${orderDate(b.expiry!)}'].join(' · '), search: '')]);
      return p?.value;
    } on SalesException catch (e) {
      if (mounted) toast(e.message);
      return null;
    }
  }

  Future<void> _editQty(int at) async {
    final line = _lines[at];
    final qty = await showDialog<double>(context: context, builder: (_) => InventoryQtyDialog(name: line.name, uom: line.uom, qty: line.qty));
    if (qty != null && mounted) setState(() => _lines[at] = line.withQty(qty));
  }

  @override
  List<Widget> cards() {
    final o = _o!, base = o.base.base, fixed = _requisition != null;
    final warehouse = base.warehouses.where((w) => w.id == _warehouseId).firstOrNull;
    final noWarehouse = _officeId != null && _warehouses.isEmpty;
    final amount = _lines.fold<double>(0, (t, l) => t + (o.costs[l.itemId] ?? 0) * l.qty);
    return [
      InventoryCard(title: 'Issue Info', children: [
        field(
          'Requisition For',
          _forType,
          fixed
              ? null
              : () async {
                  final p = await pickInventory<String>(context, 'Requisition For', [for (final t in requisitionForTypes) (value: t, title: t, subtitle: null, search: '')]);
                  if (p?.value == null || p!.value == _forType || !mounted) return;
                  setState(() {
                    _forType = p.value!;
                    _party = _forType == 'Employee' ? o.base.me : null;
                  });
                },
        ),
        dateField('Create Date', _created, (v) => _created = v),
        field(_forType, _party?.name, _pickParty, required: true),
        field('Office', base.offices.where((x) => x.id == _officeId).firstOrNull?.name ?? _requisition?.office, fixed ? null : _pickOffice, required: true),
        field('Warehouse', warehouse?.name, fixed || _officeId == null ? null : _pickWarehouse, hint: noWarehouse ? 'No warehouse in this office' : 'Warehouse', required: true),
        dateField('Issue Date', _date, (v) => _date = v),
        TextField(controller: _remarks, maxLength: 500, minLines: 1, maxLines: 4, textCapitalization: TextCapitalization.sentences, decoration: salesFieldDecoration('Remarks').copyWith(counterText: '')),
        field('Issue Type', 'Others', null),
        field('Issue For', _issueFor?.name, _pickIssueFor, hint: 'Chart Of Accounts', required: true),
        field('Receive By', _receiver?.name, () => pickPerson('Receive By', base.employees, (v) => _receiver = v, clearable: true), hint: 'Select Employee'),
        if (_findingRequisitions) const SizedBox(height: 56, child: Center(child: LogoLoader(size: 30))) else field('Requisition Code', _requisition?.number, _pickRequisition, hint: 'Requisition Code'),
        attachment(),
      ]),
      // A requisition's own items are issued, nothing else.
      if (!fixed)
        InventoryAddItem(
          key: ValueKey(_round),
          items: base.items,
          warehouse: warehouse,
          stock: _stock,
          stockFailed: _stockFailed,
          date: _date,
          lineCount: _lines.length,
          qtyLabel: 'Issue Quantity',
          onAdd: (l) => setState(() => addInventoryLine(_lines, l)),
          pickBatch: _pickBatch,
        ),
      InventoryCard(title: 'Items (${_lines.length})', children: [
        if (_lines.isEmpty) const QuotationEmpty(icon: Icons.inbox_rounded, title: 'No items yet', text: 'Pick an item above and add it to build the issue.'),
        for (final (i, l) in _lines.indexed)
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            InventoryLineTile(
              line: l,
              stock: _warehouseId == null || _stockFailed || _stock == null ? null : _stock![l.itemId] ?? 0,
              onQty: () => _editQty(i),
              onRemove: () => setState(() => _lines.removeAt(i)),
            ),
            const SizedBox(height: 6),
            InventoryFigures([
              ('Avg. Cost', o.costs[l.itemId] == null ? '—' : transferQty(o.costs[l.itemId]!)),
              ('Issue Amount', o.costs[l.itemId] == null ? '—' : transferQty(o.costs[l.itemId]! * l.qty)),
            ]),
          ]),
        if (_lines.isNotEmpty) InventoryInfo('Total Issue Amount', transferQty(amount)),
      ]),
    ];
  }
}
