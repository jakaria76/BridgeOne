import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/money.dart';
import '../core/theme.dart';
import '../customers/add_customer_dialog.dart';
import '../customers/customer_api.dart' show CustomerApi;
import '../inventory/inventory_widgets.dart' show pickInventory;
import '../widgets/animated_logo.dart';
import 'delivery_api.dart';
import 'order_api.dart' show SalesOrderApi;
import 'order_form_screen.dart' show OrderChip, OrderCustomerPicker, OrderTile;
import 'order_screen.dart';
import 'quotation_api.dart' show QuotationItem;
import 'quotation_form_screen.dart';
import 'quotation_screen.dart';
import 'sales_pricing.dart' show ResolvedPrice;
import '../widgets/page_style.dart';

/// A line priced on the delivery: the item and its figures.
class _Line {
  _Line({required this.item, required this.qty, required this.rate, this.discountPercent = 0, this.vatPercent = 0, this.aitPercent = 0});
  final QuotationItem item;
  double qty, rate, discountPercent, vatPercent, aitPercent;

  OrderLineInput get input => OrderLineInput(itemId: item.id, qty: qty, unitPrice: rate, discountPercent: discountPercent, vatPercent: vatPercent, aitPercent: aitPercent);
}

/// Sales › Create Sales Delivery in three steps: the customer (with shipping, vehicle, terms
/// and options), the items, then a review with extra discount, charges and payment before Save.
/// With [orderId] it delivers that approved order: its customer and prices are fixed, and
/// the items step asks how much of each order line goes now. Returns the saved delivery.
class DeliveryFormScreen extends StatefulWidget {
  const DeliveryFormScreen({super.key, required this.api, required this.scope, this.orderId, this.customers});
  final SalesDeliveryApi api;
  final SalesScope scope;
  final String? orderId;

  /// Customer Profile, for the add-customer icon (tests pass a fake).
  final CustomerApi? customers;

  static Future<({String id, String number, String challanNo})?> open(BuildContext context, {required SalesDeliveryApi api, required SalesScope scope, String? orderId}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => DeliveryFormScreen(api: api, scope: scope, orderId: orderId)));

  @override
  State<DeliveryFormScreen> createState() => _DeliveryFormScreenState();
}

class _DeliveryFormScreenState extends State<DeliveryFormScreen> {
  SalesDeliveryApi get _api => widget.api;
  bool get _fromOrder => widget.orderId != null;
  var _step = 0;
  DeliveryMasters? _masters;
  OrderForDelivery? _order;
  String? _error;

  String? _territoryId;
  OrderCustomer? _customer;
  late DateTime _date = _api.today;
  late String? _officeId = widget.scope.offices.firstOrNull?.id;
  String? _warehouseId;
  var _includesVat = true;

  // Shipping
  final _project = TextEditingController();
  final _contactName = TextEditingController();
  final _contactMobile = TextEditingController();
  String? _shipToId;
  final _shipping = TextEditingController();
  final _referredBy = TextEditingController();
  final _buyerName = TextEditingController();
  final _buyerMobile = TextEditingController();
  // Vehicle
  String? _vehicleId;
  var _otherVehicle = false;
  final _vehicleNo = TextEditingController();
  final _vehicleSize = TextEditingController();
  final _vehicleName = TextEditingController();
  final _chassis = TextEditingController();
  final _provider = TextEditingController();
  final _vehicleContact = TextEditingController();
  String? _driverId;
  final _driverName = TextEditingController();
  final _driverPhone = TextEditingController();
  final _transporter = TextEditingController();
  final _security = TextEditingController();
  // Terms
  final _picked = <int>{};
  final _orderTerms = TextEditingController();
  // Options
  var _salesType = 'SALES';
  String? _salesPersonId;
  final _po = TextEditingController();
  DateTime? _poDate;
  final _remarks = TextEditingController();
  final _termDays = TextEditingController(text: '0');
  final _challan = TextEditingController();
  final _vatChallan = TextEditingController();
  final _refInvoice = TextEditingController();
  TimeOfDay? _time;

  /// Set when this login may create customers: the add-customer icon shows.
  late final _customers = widget.customers ?? CustomerApi(_api.db, userId: _api.userId);
  SalesScope? _customerScope;
  CustomerCredit? _credit;
  var _creditLoading = false;

  final _lines = <_Line>[];
  final _orderQty = <String, TextEditingController>{};
  String? _priceListId;

  // Review
  final _discountPercent = TextEditingController();
  final _discountAmount = TextEditingController();
  final _delivery = TextEditingController();
  final _unloading = TextEditingController();
  final _paid = TextEditingController();
  var _adjust = false;
  var _paymentMethod = 'CASH';
  PreparedDelivery? _preview;
  String? _previewError;
  var _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
    if (!_fromOrder) _loadCustomerAccess();
  }

  Future<void> _loadCustomerAccess() async {
    try {
      final scope = await _customers.scope();
      if (mounted && scope.may('create') && scope.unit.id == widget.scope.unit.id) setState(() => _customerScope = scope);
    } on SalesException {
      // No Customer Profile access: the form works without adding customers.
    }
  }

  Future<void> _loadCredit(String customerId) async {
    setState(() => _creditLoading = true);
    try {
      final c = await _api.credit(widget.scope, customerId);
      if (mounted && (_order?.customerId ?? _customer?.id) == customerId) setState(() => _credit = c);
    } on SalesException {
      // The tiles show "-".
    } finally {
      if (mounted) setState(() => _creditLoading = false);
    }
  }

  @override
  void dispose() {
    for (final c in [
      _project, _contactName, _contactMobile, _shipping, _referredBy, _buyerName, _buyerMobile, _vehicleNo, _vehicleSize, _vehicleName, _chassis, _provider, _vehicleContact, //
      _driverName, _driverPhone, _transporter, _security, _orderTerms, _po, _remarks, _termDays, _challan, _vatChallan, _refInvoice, //
      _discountPercent, _discountAmount, _delivery, _unloading, _paid, ..._orderQty.values,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final m = await _api.masters(widget.scope);
      final o = widget.orderId == null ? null : await _api.orderForDelivery(widget.scope, widget.orderId!);
      if (!mounted) return;
      setState(() {
        _masters = m;
        _priceListId ??= m.defaultPriceListId;
        _picked
          ..clear()
          ..addAll([for (final (i, t) in m.terms.indexed) if (t.isDefault) i]);
        if (o != null) {
          _order = o;
          _officeId = o.officeId;
          _includesVat = o.priceIncludesVat;
          _salesPersonId = o.salesPersonId;
          _shipToId = o.shipToAddressId;
          _shipping.text = o.shipToAddressId == null ? (o.shippingAddress ?? '') : (o.addresses.where((a) => a.id == o.shipToAddressId).firstOrNull?.address ?? o.shippingAddress ?? '');
          _contactName.text = o.contactPerson ?? '';
          _project.text = o.refProjectOutlet ?? '';
          _po.text = o.refCustomerPo ?? '';
          _poDate = o.refCustomerPoDate;
          _orderTerms.text = o.terms ?? '';
          _paymentMethod = o.paymentMethod;
          _termDays.text = '${o.paymentTermDays}';
          _salesType = SalesDeliveryApi.salesTypes.contains(o.orderType) ? o.orderType : 'SALES';
          if (o.deliveryCharge > 0) _delivery.text = quotationQty(o.deliveryCharge);
          if (o.unloadingCharge > 0) _unloading.text = quotationQty(o.unloadingCharge);
          for (final l in o.lines) {
            _orderQty[l.orderLineId] = TextEditingController();
          }
        }
        _warehouseId ??= m.warehouseOf(_officeId);
      });
      if (o != null) _loadCredit(o.customerId);
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  static double _n(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  // ── Figures ────────────────────────────────────────────────────────────────

  /// Order lines delivered now (a blank or 0 quantity is left out).
  List<({OrderLineForDelivery line, double qty})> get _orderPicks => [
        for (final l in _order?.lines ?? const <OrderLineForDelivery>[])
          if (_n(_orderQty[l.orderLineId]!) > 0) (line: l, qty: _n(_orderQty[l.orderLineId]!)),
      ];

  List<OrderLineInput> get _allLines => [
        for (final p in _orderPicks)
          OrderLineInput(itemId: p.line.itemId, qty: p.qty, unitPrice: p.line.unitPrice, discountPercent: p.line.discountPercent, vatPercent: p.line.vatPercent, aitPercent: p.line.aitPercent),
        for (final l in _lines) l.input,
      ];

  double get _discount {
    final o = _order;
    if (o != null) {
      final picked = orderTotals(_allLines.take(_orderPicks.length).toList(), priceIncludesVat: _includesVat).itemsTotal;
      return o.itemsTotal > 0 ? round2(o.discountAmount * picked / o.itemsTotal) : 0;
    }
    final items = orderTotals(_allLines, priceIncludesVat: _includesVat).itemsTotal;
    return _discountPercent.text.trim().isNotEmpty ? round2(items * _n(_discountPercent) / 100) : _n(_discountAmount);
  }

  OrderTotals get _totals => orderTotals(_allLines, priceIncludesVat: _includesVat, discountAmount: _discount, deliveryCharge: _n(_delivery), unloadingCharge: _n(_unloading));

  double get _paidAmount => _adjust ? _totals.salesTotal : _n(_paid);

  String get _contact => [_contactName.text.trim(), _contactMobile.text.trim()].where((v) => v.isNotEmpty).join(', ');

  static String _hhmm(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  DeliveryTransport get _transport => DeliveryTransport(
        vehicleId: _otherVehicle ? null : _vehicleId,
        vehicleNo: _vehicleNo.text,
        vehicleSize: _otherVehicle ? _vehicleSize.text : '',
        vehicleName: _otherVehicle ? _vehicleName.text : '',
        chassisNumber: _otherVehicle ? _chassis.text : '',
        serviceProvider: _otherVehicle ? _provider.text : '',
        vehicleContact: _otherVehicle ? _vehicleContact.text : '',
        driverEmployeeId: _driverId,
        driverName: _driverName.text,
        driverPhone: _driverPhone.text,
        transporterName: _transporter.text,
        securityCode: _security.text,
      );

  /// One line for the review: vehicle no · driver.
  String get _vehicleSummary {
    final driver = _masters?.drivers.where((d) => d.id == _driverId).firstOrNull?.name ?? _driverName.text.trim();
    return [_vehicleNo.text.trim(), driver].where((v) => v.isNotEmpty).join(' · ');
  }

  String get _terms => _fromOrder
      ? _orderTerms.text
      : [for (final (n, i) in (_picked.toList()..sort()).indexed) '${n + 1}. ${_masters!.terms[i].text}'].join('\n');

  DeliveryInput _input() => DeliveryInput(
        officeId: _officeId ?? '',
        warehouseId: _warehouseId ?? '',
        salesOrderId: widget.orderId,
        customerId: _fromOrder ? null : _customer?.id,
        deliveryDate: _date,
        salesPersonId: _salesPersonId,
        shipToAddressId: _shipToId,
        shippingAddress: _shipToId == null ? _shipping.text : '',
        contactPerson: _contact,
        refCustomerPo: _po.text,
        refCustomerPoDate: _po.text.trim().isEmpty ? null : _poDate,
        refProjectOutlet: _project.text,
        remarks: _remarks.text,
        terms: _terms,
        salesType: _salesType,
        paymentMethod: _paymentMethod,
        paymentTermDays: int.tryParse(_termDays.text.trim()) ?? 0,
        priceIncludesVat: _includesVat,
        discountAmount: _fromOrder ? 0 : _discount,
        deliveryCharge: _n(_delivery),
        unloadingCharge: _n(_unloading),
        paidAmount: round2(_paidAmount),
        orderLines: [for (final p in _orderPicks) (orderLineId: p.line.orderLineId, qty: p.qty)],
        lines: [for (final l in _lines) l.input],
        deliveryTime: _time == null ? null : _hhmm(_time!),
        challanNo: _challan.text,
        vatChallanNo: _vatChallan.text,
        refInvoice: _refInvoice.text,
        referredBy: _referredBy.text,
        buyerName: _buyerName.text,
        buyerMobile: _buyerMobile.text,
        transport: _transport,
      );

  // ── Steps ──────────────────────────────────────────────────────────────────

  Future<void> _next() async {
    FocusScope.of(context).unfocus();
    if (_step == 0) {
      if (_officeId == null) return _toast('Select an office.');
      if (_warehouseId == null) return _toast(_masters!.warehouseOf(_officeId) == null ? 'This office has no warehouse. Add one in Configuration.' : 'Select a warehouse.');
      if (!_fromOrder && _customer == null) return _toast('Select a customer.');
      if (int.tryParse(_termDays.text.trim()) == null) return _toast('Payment term days must be a whole number.');
      final header = SalesDeliveryApi.validate(_input());
      if (header != null && !header.startsWith('Add at least') && !header.startsWith('Enter a delivery quantity')) return _toast(header);
      setState(() => _step = 1);
    } else if (_step == 1) {
      for (final l in _order?.lines ?? const <OrderLineForDelivery>[]) {
        final text = _orderQty[l.orderLineId]!.text.trim();
        if (text.isEmpty) continue;
        final qty = double.tryParse(text);
        if (qty == null || qty < 0) return _toast('${l.name}: quantity must be a number.');
        if (qty > l.maxQty + 1e-9) return _toast('${l.name}: only ${quotationQty(l.maxQty)} can still be delivered on this order.');
      }
      if (_allLines.isEmpty) return _toast(_fromOrder ? 'Enter a delivery quantity for at least one item.' : 'Add at least one item.');
      setState(() {
        _step = 2;
        _preview = null;
        _previewError = null;
      });
      await _loadPreview();
    } else {
      await _save();
    }
  }

  void _back() {
    if (_step == 0) {
      Navigator.of(context).maybePop();
    } else {
      setState(() => _step -= 1);
    }
  }

  Future<void> _loadPreview() async {
    try {
      final p = await _api.preview(widget.scope, _input().withPaid(0));
      if (mounted) setState(() => _preview = p);
    } on SalesException catch (e) {
      if (mounted) setState(() => _previewError = e.message);
    }
  }

  Future<void> _save() async {
    if (_busy || _preview == null) return;
    final input = _input();
    final invalid = SalesDeliveryApi.validate(input);
    if (invalid != null) return _toast(invalid);
    if (input.discountAmount > _totals.itemsTotal + 1e-9) return _toast('Extra discount cannot be more than the items total.');
    if (input.paidAmount > _totals.salesTotal + 1e-9) return _toast('Payment amount cannot be more than ${_totals.salesTotal.toStringAsFixed(2)}.');
    setState(() => _busy = true);
    try {
      final saved = await _api.create(widget.scope, input);
      if (mounted) Navigator.of(context).pop(saved);
    } on SalesException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast(e.message);
      }
    }
  }

  Future<bool> _confirmLeave() async {
    if (_customer == null && _lines.isEmpty && _orderPicks.isEmpty) return true;
    final leave = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Discard this delivery?'),
        content: const Text('What you entered is not saved.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep editing')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Discard', style: TextStyle(color: AppColors.danger))),
        ],
      ),
    );
    return leave == true;
  }

  // ── Customer step actions ──────────────────────────────────────────────────

  Future<void> _pickCustomer() async {
    final picked = await showDialog<OrderCustomer>(
      context: context,
      builder: (_) => OrderCustomerPicker(load: (search) => _api.customers(widget.scope, search: search, territoryId: _territoryId)),
    );
    if (picked != null && mounted) _select(picked);
  }

  Future<void> _addCustomer() async {
    final office = _officeId, scope = _customerScope;
    if (scope == null) return;
    if (office == null) return _toast('Office is required.');
    final saved = await AddCustomerDialog.open(context, api: _customers, scope: scope, officeId: office);
    if (saved == null || !mounted) return;
    try {
      final customer = await _api.customer(widget.scope, saved.id);
      if (!mounted) return;
      if (customer == null) return _toast('Customer ${saved.code} is saved, but it is outside your sales area.');
      _toast('Customer ${customer.name} added and selected.');
      setState(() => _territoryId = null);
      _select(customer);
    } on SalesException {
      if (mounted) _toast('Customer ${saved.code} is saved. Pick it from Select Customer.');
    }
  }

  /// Puts [picked] on the delivery with its sales force, ship-to, contact and credit terms.
  void _select(OrderCustomer picked) {
    final address = picked.addresses.where((a) => a.isDefault).firstOrNull;
    setState(() {
      _customer = picked;
      _credit = null;
      _salesPersonId = picked.salesPersonId ?? _salesPersonId;
      _shipToId = address?.id;
      _shipping.text = address?.address ?? picked.address ?? '';
      _contactName.text = picked.contactPerson ?? '';
      _contactMobile.text = picked.billingContactNo ?? picked.phone ?? '';
      _termDays.text = '${picked.creditDays}';
      _paymentMethod = picked.creditDays > 0 ? 'CREDIT' : 'CASH';
    });
    _loadCredit(picked.id);
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(_api.today.year - 1), lastDate: _api.today.add(const Duration(days: 365)), helpText: 'Create Date');
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _dialog(String title, Widget Function(StateSetter set) body) => showDialog<void>(
        context: context,
        builder: (d) => StatefulBuilder(
          builder: (d, setDialog) {
            void set(VoidCallback fn) {
              setState(fn);
              setDialog(() {});
            }

            return Dialog(
              insetPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 40),
              backgroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
              child: Padding(
                padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(d).bottom),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 14, 10, 4),
                    child: Row(children: [
                      Expanded(child: Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink))),
                      IconButton(tooltip: 'Close', onPressed: () => Navigator.of(d).pop(), icon: const Icon(Icons.close_rounded, color: AppColors.accent, size: 28)),
                    ]),
                  ),
                  Flexible(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(22, 6, 22, 22), child: body(set))),
                ]),
              ),
            );
          },
        ),
      ).then((_) {
        if (mounted) setState(() {});
      });

  void _openShipping() {
    final addresses = _order?.addresses ?? _customer?.addresses ?? const [];
    _dialog(
      'Shipping Details',
      (set) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(controller: _project, maxLength: 150, decoration: salesFieldDecoration('Project Name', icon: Icons.wb_sunny_outlined).copyWith(counterText: '')),
        const SizedBox(height: 12),
        TextField(controller: _contactName, maxLength: 100, decoration: salesFieldDecoration('Shipping Contact Person', icon: Icons.person_rounded).copyWith(counterText: '')),
        const SizedBox(height: 12),
        TextField(
          controller: _contactMobile,
          keyboardType: TextInputType.phone,
          maxLength: 40,
          decoration: salesFieldDecoration('Shipping Contact Mobile Number', icon: Icons.call_rounded).copyWith(counterText: ''),
        ),
        const SizedBox(height: 12),
        if (addresses.isNotEmpty) ...[
          DropdownButtonFormField<String?>(
            initialValue: _shipToId,
            isExpanded: true,
            decoration: salesFieldDecoration('Ship-to Address', icon: Icons.place_rounded),
            items: [
              const DropdownMenuItem<String?>(value: null, child: Text('Other (type below)')),
              for (final a in addresses) DropdownMenuItem<String?>(value: a.id, child: Text('${a.label}: ${a.address}', overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => set(() {
              _shipToId = v;
              final a = addresses.where((a) => a.id == v).firstOrNull;
              if (a != null) _shipping.text = a.address;
            }),
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          controller: _shipping,
          enabled: _shipToId == null,
          maxLength: 500,
          minLines: 1,
          maxLines: 3,
          decoration: salesFieldDecoration('Shipping Address', icon: Icons.edit_location_alt_rounded).copyWith(counterText: ''),
        ),
        const SizedBox(height: 12),
        TextField(controller: _referredBy, maxLength: 150, decoration: salesFieldDecoration('Referred By', icon: Icons.record_voice_over_outlined).copyWith(counterText: '')),
        const SizedBox(height: 16),
        const Text('Buyer (walk-in customer)', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.inkSoft)),
        const SizedBox(height: 8),
        TextField(key: const Key('ship-Name'), controller: _buyerName, maxLength: 150, decoration: salesFieldDecoration('Name', icon: Icons.badge_outlined).copyWith(counterText: '')),
        const SizedBox(height: 12),
        TextField(
          key: const Key('ship-Mobile'),
          controller: _buyerMobile,
          keyboardType: TextInputType.phone,
          maxLength: 30,
          decoration: salesFieldDecoration('Mobile No', icon: Icons.phone_iphone_rounded).copyWith(counterText: ''),
        ),
      ]),
    );
  }

  /// A registered vehicle: its number, and its usual driver unless one is chosen.
  void _pickVehicle(DeliveryVehicle v) {
    _otherVehicle = false;
    _vehicleId = v.id;
    _vehicleNo.text = v.number;
    if (v.driverEmployeeId != null && _driverId == null) _driverId = v.driverEmployeeId;
    if ((v.driverName ?? '').isNotEmpty && _driverName.text.trim().isEmpty) _driverName.text = v.driverName!;
    if ((v.driverContact ?? '').isNotEmpty && _driverPhone.text.trim().isEmpty) _driverPhone.text = v.driverContact!;
    if ((v.securityCode ?? '').isNotEmpty && _security.text.trim().isEmpty) _security.text = v.securityCode!;
  }

  void _openVehicle() {
    final m = _masters!;
    Widget field(TextEditingController c, String label, int max, {IconData? icon, bool phone = false}) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
            key: Key('vehicle-$label'),
            controller: c,
            maxLength: max,
            keyboardType: phone ? TextInputType.phone : null,
            decoration: salesFieldDecoration(label, icon: icon).copyWith(counterText: ''),
          ),
        );
    Widget info(String label, String? value) => (value ?? '').trim().isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 118, child: Text(label, style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted))),
              Expanded(child: Text(value!, style: const TextStyle(fontSize: 14, color: AppColors.ink))),
            ]),
          );
    _dialog(
      'Vehicle',
      (set) {
        final vehicle = m.vehicles.where((v) => v.id == _vehicleId).firstOrNull;
        final driver = m.drivers.where((d) => d.id == _driverId).firstOrNull;
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_otherVehicle) ...[
            Row(children: [
              const Expanded(child: Text('Vehicle not in the list', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.inkSoft))),
              TextButton(
                onPressed: () => set(() {
                  _otherVehicle = false;
                  _vehicleNo.clear();
                  for (final c in [_vehicleSize, _vehicleName, _chassis, _provider, _vehicleContact]) {
                    c.clear();
                  }
                }),
                child: const Text('PICK FROM LIST'),
              ),
            ]),
            field(_vehicleNo, 'Vehicle Number (Others)', 40, icon: Icons.local_shipping_outlined),
            field(_vehicleSize, 'Vehicle Size', 50),
            field(_vehicleName, 'Vehicle Name', 100),
            field(_chassis, 'Chassis No', 60),
            field(_provider, 'Service Provider', 150),
            field(_vehicleContact, 'Service Provider Contact No', 30, phone: true),
          ] else ...[
            SalesTapField(
              label: 'Vehicle Number',
              value: _vehicleNo.text.trim().isEmpty ? null : _vehicleNo.text.trim(),
              placeholder: m.vehicles.isEmpty ? 'No vehicle is registered' : 'Select/Search Vehicle Number',
              icon: Icons.keyboard_arrow_down_rounded,
              onTap: () async {
                final picked = await pickInventory<String>(
                  context,
                  'Vehicle Number',
                  [
                    for (final v in m.vehicles)
                      (value: v.id, title: v.number, subtitle: [v.name, v.size, v.driverEmployeeName ?? v.driverName].whereType<String>().where((x) => x.isNotEmpty).join(' · '), search: '${v.number} ${v.name ?? ''}'),
                    (value: '', title: 'Others', subtitle: 'A vehicle that is not in the list: type its details', search: 'others'),
                  ],
                  clearable: _vehicleId != null,
                );
                if (picked == null) return;
                set(() {
                  final v = m.vehicles.where((v) => v.id == picked.value).firstOrNull;
                  if (v != null) {
                    _pickVehicle(v);
                  } else if (picked.value == '') {
                    _otherVehicle = true;
                    _vehicleId = null;
                    _vehicleNo.clear();
                  } else {
                    _vehicleId = null;
                    _vehicleNo.clear();
                  }
                });
              },
            ),
            const SizedBox(height: 8),
            if (vehicle != null) ...[
              info('Vehicle Size', vehicle.size),
              info('Chassis No', vehicle.chassisNumber),
              info('Vehicle Name', vehicle.name),
              info('Service Provider', vehicle.serviceProvider),
              info('Contact No', vehicle.contactNumber),
              const SizedBox(height: 8),
            ],
          ],
          SalesTapField(
            label: 'Driver',
            value: driver?.name,
            placeholder: 'Select driver (employee)',
            icon: Icons.keyboard_arrow_down_rounded,
            onTap: () async {
              final picked = await pickInventory<String>(
                context,
                'Driver',
                [for (final d in m.drivers) (value: d.id, title: d.name, subtitle: [d.code, d.mobile].whereType<String>().where((x) => x.isNotEmpty).join(' · '), search: '${d.name} ${d.code ?? ''} ${d.mobile ?? ''}')],
                clearable: _driverId != null,
              );
              if (picked == null) return;
              set(() {
                _driverId = picked.value;
                final d = m.drivers.where((d) => d.id == picked.value).firstOrNull;
                if ((d?.mobile ?? '').isNotEmpty && _driverPhone.text.trim().isEmpty) _driverPhone.text = d!.mobile!;
              });
            },
          ),
          const SizedBox(height: 12),
          field(_driverName, 'Driver Name (External)', 100, icon: Icons.person_outline_rounded),
          field(_driverPhone, 'Contact No', 30, icon: Icons.call_rounded, phone: true),
          field(_security, 'Security Code', 40, icon: Icons.password_rounded),
          field(_transporter, 'Transporter', 150, icon: Icons.business_rounded),
        ]);
      },
    );
  }

  void _openTerms() {
    final terms = _masters!.terms;
    _dialog(
      _fromOrder ? 'Terms' : 'Select Terms',
      (set) => _fromOrder || terms.isEmpty
          ? Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (!_fromOrder) const Padding(padding: EdgeInsets.only(bottom: 10), child: Text('No terms are set up for sales in the ERP yet. You can type them here.', style: TextStyle(color: AppColors.inkMuted))),
              TextField(controller: _orderTerms, maxLength: 4000, minLines: 4, maxLines: 10, decoration: salesFieldDecoration('Terms & Conditions').copyWith(alignLabelWithHint: true)),
            ])
          : Column(mainAxisSize: MainAxisSize.min, children: [
              for (final (i, t) in terms.indexed)
                InkWell(
                  onTap: () => set(() => _picked.contains(i) ? _picked.remove(i) : _picked.add(i)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Padding(padding: const EdgeInsets.only(top: 12), child: Text('${i + 1}.', style: const TextStyle(fontSize: 15, color: AppColors.inkSoft))),
                      Checkbox(value: _picked.contains(i), onChanged: (_) => set(() => _picked.contains(i) ? _picked.remove(i) : _picked.add(i))),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text.rich(TextSpan(children: [
                            TextSpan(text: t.text, style: const TextStyle(fontSize: 15, height: 1.35, color: AppColors.ink)),
                            if (t.isDefault) const TextSpan(text: '\n(Default)', style: TextStyle(fontSize: 13.5, color: AppColors.accent)),
                          ])),
                        ),
                      ),
                    ]),
                  ),
                ),
            ]),
    );
  }

  void _openOptions() {
    final m = _masters!;
    _dialog(
      'Other Options',
      (set) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DropdownButtonFormField<String>(
          initialValue: _salesType,
          isExpanded: true,
          decoration: salesFieldDecoration('Type'),
          items: [for (final t in SalesDeliveryApi.salesTypes) DropdownMenuItem(value: t, child: Text(SalesOrderApi.orderTypeLabels[t]!))],
          onChanged: (v) => set(() => _salesType = v ?? 'SALES'),
        ),
        const SizedBox(height: 12),
        TextField(controller: _po, maxLength: 60, decoration: salesFieldDecoration('Customer PO/Ref.', icon: Icons.edit_rounded).copyWith(counterText: '')),
        const SizedBox(height: 12),
        SalesTapField(
          label: 'Customer PO/Ref. Date',
          value: quotationDate(_poDate ?? _date),
          icon: Icons.calendar_month_rounded,
          onTap: () async {
            final picked = await showDatePicker(context: context, initialDate: _poDate ?? _date, firstDate: DateTime(2020), lastDate: DateTime(_api.today.year + 2));
            if (picked != null) set(() => _poDate = picked);
          },
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String?>(
          initialValue: m.salesPersons.any((p) => p.id == _salesPersonId) ? _salesPersonId : null,
          isExpanded: true,
          decoration: salesFieldDecoration('Sales Force'),
          items: [const DropdownMenuItem<String?>(value: null, child: Text('None')), for (final p in m.salesPersons) DropdownMenuItem<String?>(value: p.id, child: Text(p.name, overflow: TextOverflow.ellipsis))],
          onChanged: (v) => set(() => _salesPersonId = v),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _termDays,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
          decoration: salesFieldDecoration('Payment Term (days)'),
        ),
        const SizedBox(height: 12),
        TextField(controller: _remarks, maxLength: 500, minLines: 1, maxLines: 3, decoration: salesFieldDecoration('Remarks', icon: Icons.map_outlined).copyWith(counterText: '')),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: TextField(key: const Key('opt-Challan'), controller: _challan, maxLength: 30, decoration: salesFieldDecoration('Challan No').copyWith(counterText: '', hintText: 'Blank = next number'))),
          const SizedBox(width: 10),
          Expanded(child: TextField(controller: _vatChallan, maxLength: 40, decoration: salesFieldDecoration('VAT Challan No').copyWith(counterText: ''))),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: TextField(controller: _refInvoice, maxLength: 60, decoration: salesFieldDecoration('Ref Invoice').copyWith(counterText: ''))),
          const SizedBox(width: 10),
          Expanded(
            child: SalesTapField(
              label: 'Delivery Time',
              value: _time?.format(context),
              placeholder: 'Time',
              icon: Icons.schedule_rounded,
              onTap: () async {
                final picked = await showTimePicker(context: context, initialTime: _time ?? TimeOfDay.now(), helpText: 'Delivery Time');
                if (picked != null) set(() => _time = picked);
              },
            ),
          ),
        ]),
      ]),
    );
  }

  Future<void> _editLine([int? index]) async {
    final m = _masters;
    if (m == null) return;
    final customerId = _order?.customerId ?? _customer?.id;
    if (customerId == null) return _toast('Select the customer first.');
    final result = await showDialog<_Line>(
      context: context,
      builder: (_) => _ItemDialog(
        api: _api,
        scope: widget.scope,
        masters: m,
        officeId: _officeId!,
        warehouseId: _warehouseId!,
        customerId: customerId,
        priceListId: _priceListId,
        onPriceList: (id) => _priceListId = id,
        includesVat: _includesVat,
        line: index == null ? null : _lines[index],
        taken: {for (final (i, l) in _lines.indexed) if (i != index) l.item.id, for (final l in _order?.lines ?? const <OrderLineForDelivery>[]) l.itemId},
      ),
    );
    if (result == null || !mounted) return;
    setState(() => index == null ? _lines.add(result) : _lines[index] = result);
  }

  // ── Layout ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final ready = _masters != null && (!_fromOrder || _order != null);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_step > 0) return _back();
        if (await _confirmLeave() && context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.dark,
          child: PageCanvas(
            child: SafeArea(
              top: false,
              bottom: false,
              child: Column(children: [
                PageHeader(title: _fromOrder ? 'Delivery From SO' : 'Create Sales Delivery', onBack: () => Navigator.of(context).maybePop()),
                SalesSteps(step: _step),
                Expanded(
                  child: !ready
                      ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: QuotationProblem(text: _error!, onRetry: _load)))
                      : switch (_step) {
                          0 => _customerStep(),
                          1 => _itemsStep(),
                          _ => _reviewStep(),
                        },
                ),
                Container(
                  padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + bottom),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.85), border: const Border(top: BorderSide(color: Colors.white))),
                  child: Row(children: [
                    Expanded(
                      child: _step == 0
                          ? Text(_order?.customer ?? _customer?.name ?? 'Customer', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, color: AppColors.inkSoft))
                          : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                              const Text('Running net total', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                              FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(taka(_totals.salesTotal), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink))),
                            ]),
                    ),
                    if (_step > 0) ...[
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: _busy ? null : _back,
                        style: OutlinedButton.styleFrom(minimumSize: const Size(84, 52), backgroundColor: Colors.white, side: const BorderSide(color: Colors.white), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                        child: const Text('Back', style: TextStyle(fontSize: 16, color: AppColors.inkSoft)),
                      ),
                    ],
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: SalesPrimaryButton(
                        label: switch (_step) {
                          0 => 'Next',
                          1 => 'Review delivery',
                          _ => 'Save delivery',
                        },
                        busy: _busy,
                        onPressed: !ready || (_step == 1 && _allLines.isEmpty) || (_step == 2 && _preview == null) ? null : _next,
                      ),
                    ),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _customerStep() {
    final m = _masters!;
    final o = _order;
    final offices = widget.scope.offices;
    final warehouses = [for (final w in m.warehouses) if (w.officeId == _officeId) w];
    final hasCustomer = o != null || _customer != null;
    final credit = _credit;
    String money(double? v) => v == null ? 'No limit' : taka(v).replaceFirst('৳ ', '');
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
      children: [
        if (o != null) ...[
          QuotationCard(
            title: o.number,
            child: Text(
              [
                '${o.customerCode} - ${o.customer}',
                'Office: ${o.office}',
                'Ordered ${orderDate(o.date)} · Exp. delivery ${orderDate(o.deliveryDate)}',
                if (o.salesPerson != null) 'Sales Force: ${o.salesPerson}',
                'Payment: ${SalesOrderApi.paymentMethodLabels[o.paymentMethod] ?? o.paymentMethod}',
              ].join('\n'),
              style: const TextStyle(fontSize: 14, height: 1.5, color: AppColors.inkSoft),
            ),
          ),
          const SizedBox(height: 12),
        ] else ...[
          if (m.territories.isNotEmpty) ...[
            DropdownButtonFormField<String?>(
              initialValue: _territoryId,
              isExpanded: true,
              decoration: salesFieldDecoration('Select Territory'),
              items: [const DropdownMenuItem<String?>(value: null, child: Text('All territories')), for (final t in m.territories) DropdownMenuItem<String?>(value: t.id, child: Text(t.name, overflow: TextOverflow.ellipsis))],
              onChanged: (v) => setState(() {
                _territoryId = v;
                final name = m.territories.where((t) => t.id == v).firstOrNull?.name;
                if (v != null && _customer != null && _customer!.territory != name) {
                  _customer = null;
                  _credit = null;
                }
              }),
            ),
            const SizedBox(height: 12),
          ],
        ],
        Row(children: [
          if (o == null) ...[
            Expanded(
              child: SalesTapField(label: 'Select Customer', required: true, compact: true, value: _customer?.label, placeholder: 'Select Customer', icon: Icons.keyboard_arrow_down_rounded, onTap: _pickCustomer),
            ),
            if (_customerScope != null)
              IconButton(
                tooltip: 'Add Customer',
                onPressed: _addCustomer,
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                icon: const Icon(Icons.group_add_rounded, color: AppColors.accent, size: 28),
              )
            else
              const SizedBox(width: 10),
          ],
          Expanded(child: SalesTapField(label: 'Create Date', compact: true, value: quotationDate(_date), icon: Icons.calendar_month_rounded, onTap: _pickDate)),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: DropdownButtonFormField<String>(
              initialValue: _officeId,
              isExpanded: true,
              decoration: salesFieldDecoration('Office', required: true),
              items: o != null
                  ? [DropdownMenuItem(value: o.officeId, child: Text(o.office, overflow: TextOverflow.ellipsis))]
                  : [for (final of in offices) DropdownMenuItem(value: of.id, child: Text(of.name, overflow: TextOverflow.ellipsis))],
              onChanged: o != null
                  ? null
                  : (v) => setState(() {
                        _officeId = v;
                        _warehouseId = m.warehouseOf(v);
                      }),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: DropdownButtonFormField<String?>(
              key: ValueKey(_officeId),
              initialValue: _warehouseId,
              isExpanded: true,
              decoration: salesFieldDecoration('Warehouse', required: true),
              hint: Text(warehouses.isEmpty ? 'No warehouse' : 'Warehouse'),
              items: [for (final w in warehouses) DropdownMenuItem<String?>(value: w.id, child: Text(w.name, overflow: TextOverflow.ellipsis))],
              onChanged: (v) => setState(() => _warehouseId = v),
            ),
          ),
        ]),
        if (_officeId != null && warehouses.isEmpty)
          const Padding(padding: EdgeInsets.fromLTRB(4, 8, 4, 0), child: Text('This office has no warehouse. Add one in Configuration.', style: TextStyle(fontSize: 13, color: AppColors.danger))),
        if (hasCustomer) ...[
          const SizedBox(height: 14),
          Material(
            color: AppColors.accentSoft,
            borderRadius: BorderRadius.circular(14),
            child: Row(children: [
              for (final (name, onTap) in [('Shipping', _openShipping), ('Vehicle', _openVehicle), ('Terms', _openTerms), ('Options', _openOptions)])
                Expanded(
                  child: TextButton(
                    onPressed: onTap,
                    style: TextButton.styleFrom(minimumSize: const Size(0, 50), padding: const EdgeInsets.symmetric(horizontal: 2)),
                    child: FittedBox(fit: BoxFit.scaleDown, child: Text(name, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.accentStrong))),
                  ),
                ),
            ]),
          ),
        ],
        const SizedBox(height: 6),
        CheckboxListTile(
          value: _includesVat,
          onChanged: o != null ? null : (v) => setState(() => _includesVat = v ?? true),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          title: const Text('Price Including VAT', style: TextStyle(fontSize: 16, color: AppColors.inkSoft)),
        ),
        if (hasCustomer) ...[
          Row(children: [
            Expanded(child: OrderTile(label: 'Cr Lmt', value: _creditLoading ? '…' : credit == null ? '-' : money(credit.creditLimit))),
            const SizedBox(width: 8),
            Expanded(
              child: OrderTile(label: 'CL', value: _creditLoading ? '…' : credit == null ? '-' : money(credit.available), color: credit?.available != null && credit!.available! < 0 ? AppColors.danger : null),
            ),
            const SizedBox(width: 8),
            Expanded(child: OrderTile(label: 'Item Total', value: taka(orderTotals(_allLines, priceIncludesVat: _includesVat).itemsTotal))),
          ]),
          if (credit != null && (credit.outstanding > 0 || credit.overdue > 0)) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (credit.outstanding > 0) OrderChip(label: 'Due', value: taka(credit.outstanding), color: AppColors.warning),
              if (credit.overdue > 0) OrderChip(label: 'Overdue', value: taka(credit.overdue), color: AppColors.danger),
            ]),
          ],
          if (_vehicleSummary.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(children: [
                const Icon(Icons.local_shipping_outlined, size: 18, color: AppColors.inkMuted),
                const SizedBox(width: 6),
                Expanded(child: Text(_vehicleSummary, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft))),
              ]),
            ),
        ],
      ],
    );
  }

  Widget _itemsStep() {
    final totals = orderTotals(_allLines, priceIncludesVat: _includesVat);
    final o = _order;
    final picks = _orderPicks.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Container(
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24), boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))]),
        child: Stack(children: [
          if (o == null && _lines.isEmpty)
            const QuotationEmpty(icon: Icons.inventory_2_rounded, title: 'No Items Added Yet', text: 'Tap the + button below to add items to your delivery')
          else
            ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 96),
              children: [
                if (o != null) ...[
                  Row(children: [
                    const Expanded(child: Text('Order items', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink))),
                    TextButton(
                      onPressed: () => setState(() {
                        for (final l in o.lines) {
                          _orderQty[l.orderLineId]!.text = l.remaining > 0 ? quotationQty(l.remaining) : '';
                        }
                      }),
                      child: const Text('Deliver all remaining'),
                    ),
                  ]),
                  for (final l in o.lines) _OrderLineRow(line: l, controller: _orderQty[l.orderLineId]!, onChanged: () => setState(() {})),
                  if (_lines.isNotEmpty) const Padding(padding: EdgeInsets.only(top: 14), child: Text('Added on this delivery', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink))),
                ],
                for (final (i, l) in _lines.indexed)
                  QuotationLineTile(
                    name: l.item.name,
                    code: l.item.code,
                    qty: l.qty,
                    uom: l.item.uom,
                    rate: l.rate,
                    discountPercent: l.discountPercent,
                    vatPercent: l.vatPercent,
                    aitPercent: l.aitPercent,
                    amount: totals.lines[picks + i].lineTotal,
                    last: i == _lines.length - 1,
                    onTap: () => _editLine(i),
                    onDelete: () => setState(() => _lines.removeAt(i)),
                  ),
              ],
            ),
          Positioned(
            right: 16,
            bottom: 16,
            child: DecoratedBox(
              decoration: BoxDecoration(gradient: quotationGradient, borderRadius: BorderRadius.circular(20), boxShadow: const [BoxShadow(color: Color(0x553B4FE0), blurRadius: 14, offset: Offset(0, 6))]),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: _allLines.length >= SalesDeliveryApi.maxLines ? null : () => _editLine(),
                  child: const SizedBox(width: 64, height: 64, child: Tooltip(message: 'Add item', child: Icon(Icons.add_rounded, color: Colors.white, size: 28))),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _reviewStep() {
    if (_previewError != null) {
      return ListView(padding: const EdgeInsets.all(16), children: [
        QuotationProblem(
          text: _previewError!,
          onRetry: () {
            setState(() => _previewError = null);
            _loadPreview();
          },
        ),
      ]);
    }
    final p = _preview;
    if (p == null) return const Center(child: LogoLoader());
    final t = _totals;
    final gross = round2(t.lines.fold(0.0, (s, a) => s + a.grossAmount));
    final lineDiscount = round2(math.max(0, gross - (_includesVat ? t.itemsTotal : t.itemsBase)));
    String plain(double v) => taka(v).replaceFirst('৳ ', '');
    Widget amountRow(String label, String value, {bool strong = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Expanded(child: Text(label, style: TextStyle(fontSize: strong ? 15.5 : 14.5, fontWeight: strong ? FontWeight.w700 : FontWeight.w400, color: strong ? AppColors.ink : AppColors.inkSoft))),
            Text(value, style: TextStyle(fontSize: strong ? 16 : 14.5, fontWeight: FontWeight.w700, color: AppColors.ink, fontFeatures: const [FontFeature.tabularFigures()])),
          ]),
        );
    Widget money(TextEditingController c, {IconData icon = Icons.payments_outlined, bool enabled = true, ValueChanged<String>? onChanged}) => TextField(
          controller: c,
          enabled: enabled,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
          textAlign: TextAlign.right,
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: AppColors.accentSoft,
            suffixIcon: Icon(icon, size: 20),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
          ),
          onChanged: (v) => setState(() => onChanged?.call(v)),
        );
    Widget labeled(String label, Widget field) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [SizedBox(width: 120, child: Text(label, style: const TextStyle(fontSize: 14.5, color: AppColors.inkSoft))), Expanded(child: field)]),
        );
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24), boxShadow: const [BoxShadow(color: Color(0x141E1B4B), blurRadius: 12, offset: Offset(0, 4))]),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            QuotationValueCard(total: t.salesTotal, label: 'Sales Total'),
            const SizedBox(height: 14),
            amountRow('Total:', plain(gross)),
            amountRow('Total Discount:', plain(lineDiscount)),
            amountRow('Item Total (after discount):', plain(t.itemsTotal)),
            amountRow('Total AIT:', plain(t.aitAmount)),
            amountRow('Total VAT:', plain(t.vatAmount)),
            const SizedBox(height: 8),
            if (_fromOrder)
              amountRow('Order Discount (share):', plain(t.discountAmount))
            else
              labeled(
                'Extra Discount:',
                Row(children: [
                  Expanded(child: money(_discountPercent, icon: Icons.percent_rounded, onChanged: (v) => v.isNotEmpty ? _discountAmount.clear() : null)),
                  const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Text('or', style: TextStyle(color: AppColors.inkMuted))),
                  Expanded(child: money(_discountAmount, onChanged: (v) => v.isNotEmpty ? _discountPercent.clear() : null)),
                ]),
              ),
            labeled('Delivery Charge:', money(_delivery)),
            labeled('Unloading Charge:', money(_unloading)),
            labeled(
              'Payment Amount:',
              Row(children: [
                Expanded(child: money(_paid, enabled: !_adjust)),
                const SizedBox(width: 8),
                const Text('Adjust', style: TextStyle(fontSize: 15, color: AppColors.inkSoft)),
                Checkbox(value: _adjust, onChanged: (v) => setState(() => _adjust = v ?? false)),
              ]),
            ),
            if (_adjust) Padding(padding: const EdgeInsets.only(left: 120, bottom: 4), child: Text('Collect the full ${taka(t.salesTotal)} on delivery.', style: const TextStyle(fontSize: 12.5, color: AppColors.success))),
            labeled(
              'Payment Method:',
              DropdownButtonFormField<String>(
                initialValue: _paymentMethod,
                isExpanded: true,
                decoration: salesFieldDecoration('Payment Method').copyWith(isDense: true),
                items: [for (final mth in SalesOrderApi.paymentMethods) DropdownMenuItem(value: mth, child: Text(SalesOrderApi.paymentMethodLabels[mth]!))],
                onChanged: (v) => setState(() => _paymentMethod = v ?? 'CASH'),
              ),
            ),
            const Divider(height: 22, color: AppColors.line),
            if (t.discountAmount > 0) amountRow('Extra Discount:', '-${plain(t.discountAmount)}'),
            if (t.deliveryCharge + t.unloadingCharge > 0) amountRow('Charges:', plain(t.deliveryCharge + t.unloadingCharge)),
            amountRow('Sales Total:', plain(t.salesTotal), strong: true),
            amountRow('Paid now:', plain(_paidAmount)),
            amountRow('Due:', plain(math.max(0, t.salesTotal - _paidAmount)), strong: true),
          ]),
        ),
        const SizedBox(height: 12),
        QuotationCard(
          title: 'Items · ${p.lines.length}',
          child: Column(children: [
            for (final (i, l) in p.lines.indexed)
              QuotationLineTile(
                name: l.name,
                code: l.code,
                qty: l.qty,
                uom: l.uom,
                rate: l.unitPrice,
                discountPercent: l.discountPercent,
                vatPercent: l.vatPercent,
                aitPercent: l.aitPercent,
                amount: t.lines[i].lineTotal,
                note: l.altUom != null && l.altUomFactor != null && l.altUomFactor! > 0 ? '${quotationQty(round2(l.qty / l.altUomFactor!))} ${l.altUom}' : null,
                last: i == p.lines.length - 1,
              ),
          ]),
        ),
        const SizedBox(height: 12),
        QuotationCard(
          title: 'Customer',
          child: Text(
            [
              _order != null ? '${_order!.customerCode} - ${_order!.customer}' : _customer!.label,
              'Delivery ${orderDate(_date)} · ${_masters!.warehouses.where((w) => w.id == _warehouseId).firstOrNull?.name ?? ''}',
              if ((p.shippingAddress ?? '').isNotEmpty) 'Ship to: ${p.shippingAddress}',
              if (_contact.isNotEmpty) 'Contact: $_contact',
              if (_vehicleSummary.isNotEmpty) 'Vehicle: $_vehicleSummary',
              if (_challan.text.trim().isNotEmpty) 'Challan: ${_challan.text.trim()}',
              if (_time != null) 'Delivery time: ${_time!.format(context)}',
              _includesVat ? 'Prices include VAT' : 'Prices exclude VAT',
            ].join('\n'),
            style: const TextStyle(fontSize: 14, height: 1.5, color: AppColors.inkSoft),
          ),
        ),
        const SizedBox(height: 12),
        const Text('Saved as Pending confirmation. The goods leave the warehouse stock now.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
      ],
    );
  }
}

/// An order line: ordered, delivered, what is left, and the quantity going now.
class _OrderLineRow extends StatelessWidget {
  const _OrderLineRow({required this.line, required this.controller, required this.onChanged});
  final OrderLineForDelivery line;
  final TextEditingController controller;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final l = line;
    final done = l.maxQty <= 0;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l.name, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: done ? AppColors.inkMuted : AppColors.ink)),
            const SizedBox(height: 3),
            Text(
              '${l.code} · ${taka(l.unitPrice)} · ordered ${quotationQty(l.qty)} · delivered ${quotationQty(l.delivered)} · left ${quotationQty(l.remaining)} ${l.uom}',
              style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted),
            ),
          ]),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 92,
          child: TextField(
            controller: controller,
            enabled: !done,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
            textAlign: TextAlign.right,
            onChanged: (_) => onChanged(),
            decoration: InputDecoration(
              isDense: true,
              hintText: done ? 'Done' : '0',
              filled: true,
              fillColor: AppColors.accentSoft,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            ),
          ),
        ),
      ]),
    );
  }
}

/// Add Item / Edit Item: filters, Price Type, the item with its warehouse stock, quantity,
/// rate (the Sales Config rate, editable), discount as % or amount, VAT and AIT.
class _ItemDialog extends StatefulWidget {
  const _ItemDialog({
    required this.api,
    required this.scope,
    required this.masters,
    required this.officeId,
    required this.warehouseId,
    required this.customerId,
    required this.priceListId,
    required this.onPriceList,
    required this.includesVat,
    this.line,
    required this.taken,
  });
  final SalesDeliveryApi api;
  final SalesScope scope;
  final DeliveryMasters masters;
  final String officeId, warehouseId, customerId;
  final String? priceListId;
  final ValueChanged<String?> onPriceList;
  final bool includesVat;
  final _Line? line;
  final Set<String> taken;

  @override
  State<_ItemDialog> createState() => _ItemDialogState();
}

class _ItemDialogState extends State<_ItemDialog> {
  String? _type, _category, _subCategory;
  late String? _priceListId = widget.priceListId;
  late QuotationItem? _item = widget.line?.item;
  double? _stock;
  var _stockLoading = false;
  var _priceLoading = false;
  ResolvedPrice? _price;
  late final _qty = TextEditingController(text: _num(widget.line?.qty));
  late final _rate = TextEditingController(text: _num(widget.line?.rate));
  late final _discount = TextEditingController(text: _num(widget.line?.discountPercent, zeroEmpty: true));
  var _discountPercent = true;
  late final _vat = TextEditingController(text: _num(widget.line?.vatPercent));
  late final _ait = TextEditingController(text: _num(widget.line?.aitPercent));
  String? _error;

  static String _num(double? v, {bool zeroEmpty = false}) => v == null || (zeroEmpty && v == 0) ? '' : quotationQty(v);

  @override
  void initState() {
    super.initState();
    if (_item != null) _loadStock(_item!);
  }

  @override
  void dispose() {
    for (final c in [_qty, _rate, _discount, _vat, _ait]) {
      c.dispose();
    }
    super.dispose();
  }

  List<QuotationItem> get _matching => [
        for (final i in widget.masters.items)
          if ((_type == null || i.itemType == _type) && (_category == null || i.category == _category) && (_subCategory == null || i.subCategory == _subCategory)) i,
      ];

  Future<void> _loadStock(QuotationItem item) async {
    if (widget.scope.hideStock) return;
    setState(() => _stockLoading = true);
    try {
      final s = await widget.api.stock(widget.scope, widget.warehouseId, item.id);
      if (mounted && _item?.id == item.id) setState(() => _stock = s);
    } on SalesException {
      if (mounted) setState(() => _stock = null);
    } finally {
      if (mounted) setState(() => _stockLoading = false);
    }
  }

  Future<void> _loadPrice(QuotationItem item) async {
    setState(() => _priceLoading = true);
    try {
      final rates = await widget.api.rates(widget.scope, officeId: widget.officeId, customerId: widget.customerId, priceListId: _priceListId, itemIds: [item.id]);
      final r = rates[item.id];
      if (!mounted || _item?.id != item.id) return;
      setState(() {
        _price = r;
        _rate.text = quotationQty(r?.rate ?? item.salesRate);
        _vat.text = quotationQty(r?.vatPercent ?? item.vatPercent);
        _ait.text = quotationQty(r?.aitPercent ?? 0);
      });
    } on SalesException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _priceLoading = false);
    }
  }

  Future<void> _pickItem() async {
    final picked = await showDialog<QuotationItem>(context: context, builder: (_) => SalesItemPicker(items: _matching, taken: widget.taken));
    if (picked == null || !mounted) return;
    setState(() {
      _item = picked;
      _stock = null;
      _error = null;
      _rate.text = quotationQty(picked.salesRate);
      _vat.text = quotationQty(picked.vatPercent);
      _ait.text = '0';
    });
    _loadStock(picked);
    _loadPrice(picked);
  }

  void _submit() {
    final item = _item;
    if (item == null) return setState(() => _error = 'Choose the item from the list.');
    if (widget.taken.contains(item.id)) return setState(() => _error = 'This item is already on the delivery.');
    if (_priceLoading) return;
    double? n(TextEditingController c) => c.text.trim().isEmpty ? 0 : double.tryParse(c.text.trim());
    final qty = n(_qty), rate = n(_rate), typed = n(_discount), vat = n(_vat), ait = n(_ait);
    for (final (label, v) in [('Quantity', qty), ('Rate', rate), ('Discount', typed), ('VAT %', vat), ('AIT %', ait)]) {
      if (v == null) return setState(() => _error = '$label must be a number.');
    }
    final gross = qty! * rate!;
    if (!_discountPercent && typed! > gross) return setState(() => _error = 'Discount cannot be more than the line amount.');
    final percent = _discountPercent ? typed! : (gross > 0 ? typed! / gross * 100 : 0.0);
    final line = _Line(item: item, qty: qty, rate: rate, discountPercent: double.parse(percent.toStringAsFixed(4)), vatPercent: vat!, aitPercent: ait!);
    final invalid = SalesOrderApi.validateLine(line.input);
    if (invalid != null) return setState(() => _error = invalid);
    final min = _price?.minSalesPrice;
    if (min != null && rate + 1e-9 < min) return setState(() => _error = 'Rate is below the minimum sales price ${taka(min)}.');
    if (!widget.scope.hideStock && _stock != null && qty > _stock! + 1e-9) return setState(() => _error = 'Not enough stock in the warehouse (in stock ${quotationQty(_stock!)}).');
    Navigator.of(context).pop(line);
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.masters;
    final subs = [for (final s in m.subCategories) if (_category == null || s.parent == _category) s];
    InputDecoration deco(String label, {bool required = false, IconData? icon}) => salesFieldDecoration(label, required: required, icon: icon).copyWith(isDense: true);
    Widget dropdown(String label, String? value, List<(String?, String)> options, ValueChanged<String?> onChanged) => DropdownButtonFormField<String?>(
          initialValue: value,
          isExpanded: true,
          decoration: deco(label),
          items: [for (final (v, t) in options) DropdownMenuItem<String?>(value: v, child: Text(t, overflow: TextOverflow.ellipsis))],
          onChanged: onChanged,
        );
    Widget number(TextEditingController c, String label, IconData icon, {bool required = false, Widget? suffix}) => TextField(
          controller: c,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
          decoration: deco(label, required: required, icon: icon).copyWith(suffixIcon: suffix),
          onChanged: (_) => _error == null ? null : setState(() => _error = null),
        );
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Expanded(child: Text(widget.line == null ? 'Add Item' : 'Edit Item', style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: AppColors.ink))),
            IconButton(tooltip: 'Close', onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close_rounded, color: AppColors.accent, size: 28)),
          ]),
          const SizedBox(height: 8),
          if (widget.line == null) ...[
            Row(children: [
              Expanded(child: dropdown('Item Type', _type, [(null, 'All'), for (final t in m.itemTypes) (t, t)], (v) => setState(() => _type = v))),
              const SizedBox(width: 10),
              Expanded(
                child: dropdown('Item Category', _category, [(null, 'All'), for (final c in m.categories) (c.id, c.name)], (v) => setState(() {
                      _category = v;
                      _subCategory = null;
                    })),
              ),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: dropdown('Item Sub Category', _subCategory, [(null, 'All'), for (final s in subs) (s.id, s.name)], (v) => setState(() => _subCategory = v))),
              const SizedBox(width: 10),
              Expanded(
                child: dropdown('Price Type', _priceListId, [for (final p in m.priceLists) (p.id, p.name)], (v) {
                  setState(() => _priceListId = v);
                  widget.onPriceList(v);
                  if (_item != null) _loadPrice(_item!);
                }),
              ),
            ]),
            const SizedBox(height: 10),
            SalesTapField(label: 'Select Item', required: true, value: _item == null ? null : '${_item!.code} - ${_item!.name}', icon: Icons.keyboard_arrow_down_rounded, onTap: _pickItem),
          ] else
            SalesTapField(label: 'Item', value: '${_item!.code} - ${_item!.name}', icon: Icons.lock_outline_rounded, onTap: null),
          if (_item != null && !widget.scope.hideStock)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
              child: Text('Current Stock Quantity : ${_stockLoading ? '…' : quotationQty(_stock ?? 0)}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.accentStrong)),
            ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: number(_qty, 'Quantity', Icons.grid_view_rounded, required: true)),
            const SizedBox(width: 10),
            Expanded(child: number(_rate, _priceLoading ? 'Rate (BDT) …' : 'Rate (BDT)', Icons.payments_outlined, required: true)),
          ]),
          const SizedBox(height: 12),
          number(
            _discount,
            _discountPercent ? 'Discount (%)' : 'Discount (BDT)',
            Icons.discount_outlined,
            suffix: Row(mainAxisSize: MainAxisSize.min, children: [
              Checkbox(value: _discountPercent, visualDensity: VisualDensity.compact, onChanged: (v) => setState(() => _discountPercent = v ?? true)),
              const Padding(padding: EdgeInsets.only(right: 12), child: Text('%', style: TextStyle(fontWeight: FontWeight.w700))),
            ]),
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: number(_vat, widget.includesVat ? 'VAT (%) incl.' : 'VAT (%)', Icons.receipt_long_rounded)),
            const SizedBox(width: 10),
            Expanded(child: number(_ait, 'AIT (%)', Icons.account_balance_outlined)),
          ]),
          if (_error != null) ...[const SizedBox(height: 10), Text(_error!, style: const TextStyle(fontSize: 13.5, color: AppColors.danger))],
          const SizedBox(height: 18),
          SizedBox(
            height: 54,
            child: DecoratedBox(
              decoration: BoxDecoration(gradient: quotationGradient, borderRadius: BorderRadius.circular(18)),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: _submit,
                  borderRadius: BorderRadius.circular(18),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(widget.line == null ? Icons.add_circle_rounded : Icons.check_circle_rounded, color: Colors.white),
                    const SizedBox(width: 10),
                    Text(widget.line == null ? 'Add Item' : 'Update Item', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Colors.white)),
                  ]),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
