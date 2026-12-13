import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../auth/auth_service.dart';
import '../core/place.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../hr/leave_screen.dart' show HrProblem, leaveDate;
import '../profile/profile_photo.dart' show ProfilePhotos;
import 'outlet_api.dart';
import 'outlet_geofence.dart';
import 'outlet_details_screen.dart';

/// Opens the place in Google Maps (the app, or the browser).
Future<void> openInGoogleMaps(double lat, double lng) async {
  try {
    await launchUrl(Uri.parse('https://www.google.com/maps/search/?api=1&query=$lat,$lng'), mode: LaunchMode.externalApplication);
  } catch (_) {}
}

/// A small map with the outlet's pin and, while it is being taken, the GPS accuracy circle.
class OutletMap extends StatelessWidget {
  const OutletMap({super.key, required this.lat, required this.lng, this.accuracy, this.height = 180});
  final double lat;
  final double lng;
  final double? accuracy;
  final double height;

  @override
  Widget build(BuildContext context) {
    final point = LatLng(lat, lng);
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: SizedBox(
        height: height,
        child: FlutterMap(
          key: ValueKey('$lat,$lng'),
          options: MapOptions(
            initialCenter: point,
            initialZoom: 17,
            interactionOptions: const InteractionOptions(flags: InteractiveFlag.pinchZoom | InteractiveFlag.drag),
          ),
          children: [
            TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.marinersgroup.bridge_one'),
            CircleLayer(
              circles: [
                CircleMarker(point: point, radius: orderRadiusM.toDouble(), useRadiusInMeter: true, color: AppColors.accent.withValues(alpha: 0.08), borderColor: AppColors.accent.withValues(alpha: 0.5), borderStrokeWidth: 1.5),
                if (accuracy != null) CircleMarker(point: point, radius: accuracy!, useRadiusInMeter: true, color: AppColors.warning.withValues(alpha: 0.15)),
              ],
            ),
            MarkerLayer(
              markers: [
                Marker(
                  point: point,
                  width: 40,
                  height: 40,
                  alignment: Alignment.topCenter,
                  child: const Icon(Icons.location_on_rounded, color: AppColors.danger, size: 40),
                ),
              ],
            ),
            SimpleAttributionLayer.singleLink(text: '© OpenStreetMap contributors'),
          ],
        ),
      ),
    );
  }
}

/// Takes the outlet's picture; null when cancelled.
typedef PhotoPicker = Future<Uint8List?> Function();

/// Picks another document (PDF or picture); null when cancelled.
typedef DocumentPicker = Future<({String name, Uint8List bytes})?> Function();

Future<Uint8List?> _takePhoto() async {
  final shot = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 1600, maxHeight: 1600, imageQuality: 80);
  return shot?.readAsBytes();
}

Future<({String name, Uint8List bytes})?> _pickDocument() async {
  final file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['pdf', 'png', 'jpg', 'jpeg', 'webp']);
  if (file == null) return null;
  return (name: file.name, bytes: await file.xFile.readAsBytes());
}

String _statusLabel(String s) => switch (s) {
  'PENDING' => 'Pending',
  'APPROVED' => 'Approved',
  'REJECTED' => 'Rejected',
  'CANCELLED' => 'Cancelled',
  _ => s[0] + s.substring(1).toLowerCase(),
};

Color _statusColor(String s) => switch (s) {
  'APPROVED' => AppColors.success,
  'REJECTED' => AppColors.danger,
  'PENDING' => AppColors.warning,
  _ => AppColors.inkMuted,
};

class _Header extends StatelessWidget {
  const _Header(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Container(
    color: Colors.white.withValues(alpha: 0.5),
    padding: const EdgeInsets.all(8),
    child: Row(
      children: [
        IconButton(
          tooltip: 'Back',
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w500, color: AppColors.ink),
          ),
        ),
      ],
    ),
  );
}

/// RTM › Outlet Setup: the outlets in the SR's area and those they created, with their
/// approval status, and "+ Outlet" to create one.
class OutletListScreen extends StatefulWidget {
  const OutletListScreen({super.key, required this.auth, this.locator, this.photo, this.document});
  final AuthService auth;
  final Locator? locator;
  final PhotoPicker? photo;
  final DocumentPicker? document;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => OutletListScreen(auth: auth)));

  @override
  State<OutletListScreen> createState() => _OutletListScreenState();
}

class _OutletListScreenState extends State<OutletListScreen> {
  late final _api = OutletApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name, store: ProfilePhotos.store);
  List<OutletRow>? _rows;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final rows = await _api.list();
      if (mounted) setState(() => _rows = rows);
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _create() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CreateOutletScreen(api: _api, locator: _locator, photo: widget.photo ?? _takePhoto, document: widget.document ?? _pickDocument),
      ),
    );
    if (saved == true && mounted) await _load();
  }

  Locator get _locator => widget.locator ?? () => locateMe(refuseMock: true);

  void _say(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  /// The 50 m rule for orders, tried from where the phone is now.
  Future<void> _checkDistance(OutletRow o) async {
    try {
      final at = await _locator();
      final d = OutletGeofence.distance(o.name, o.latitude, o.longitude, at);
      if (mounted) _say('You are ${d.meters} m from ${o.name}. You can take its order here.');
    } on LocationException catch (e) {
      if (mounted) _say(e.message);
    } on OutletException catch (e) {
      if (mounted) _say(e.message);
    }
  }

  Future<void> _setLocation(OutletRow o) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Set outlet location?'),
        content: Text('Stand at ${o.name}. Your current location will be saved as the outlet\'s, and orders can only be taken within $orderRadiusM m of it.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text("I'm at the outlet")),
        ],
      ),
    );
    if (sure != true) return;
    try {
      await _api.setLocation(o.id, await _locator());
      if (!mounted) return;
      _say('Location of ${o.name} saved.');
      await _load();
    } on LocationException catch (e) {
      if (mounted) _say(e.message);
    } on OutletException catch (e) {
      if (mounted) _say(e.message);
    }
  }

  Future<void> _resubmit(OutletRow o) async {
    try {
      await _api.resubmit(o.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${o.code} was sent for approval again.')));
      await _load();
    } on OutletException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return Scaffold(
      floatingActionButton: _OutletButton(onPressed: _create),
      body: SoftBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              const _Header('Outlet List'),
              Expanded(
                child: rows == null && _error == null
                    ? const Center(child: CircularProgressIndicator())
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(16, 16, 16, 100 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) HrProblem(text: _error!, onRetry: _load),
                            if (rows != null && rows.isEmpty) const _Empty(),
                            for (final o in rows ?? const <OutletRow>[])
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: OutletCard(outlet: o, onResubmit: o.mine && o.status == 'REJECTED' ? () => _resubmit(o) : null, onCheckDistance: () => _checkDistance(o), onSetLocation: () => _setLocation(o), onTap: () => OutletDetailsScreen.open(context, widget.auth, o.id)),
                              ),
                          ],
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OutletButton extends StatelessWidget {
  const _OutletButton({required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(30),
      gradient: const LinearGradient(colors: [Color(0xFF3B4FD8), Color(0xFF5B3FE0)]),
      boxShadow: const [BoxShadow(color: Color(0x404338CA), blurRadius: 14, offset: Offset(0, 6))],
    ),
    child: Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(30),
        onTap: onPressed,
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.add_rounded, color: Colors.white),
              SizedBox(width: 8),
              Text(
                'Outlet',
                style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 40),
    child: Column(
      children: [
        Container(
          width: 84,
          height: 84,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFB07CF5), Color(0xFF7C4DDB)]),
          ),
          child: const Icon(Icons.inbox_rounded, color: Colors.white, size: 40),
        ),
        const SizedBox(height: 14),
        const Text(
          'No outlets yet',
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.w500, color: AppColors.ink),
        ),
        const SizedBox(height: 8),
        const Text(
          'Outlets you create appear here with their approval status.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 14.5, color: AppColors.inkMuted),
        ),
      ],
    ),
  );
}

/// An outlet: name, code and approval status, owner, area and distributor.
class OutletCard extends StatelessWidget {
  const OutletCard({super.key, required this.outlet, this.onResubmit, this.onCheckDistance, this.onSetLocation, this.onTap});
  final OutletRow outlet;
  final VoidCallback? onResubmit;
  final VoidCallback? onCheckDistance;
  final VoidCallback? onSetLocation;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final o = outlet;
    final color = _statusColor(o.status);
    Widget line(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: AppColors.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
          ),
        ],
      ),
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFF9FAFE), Color(0xFFE9EEFA)]),
          border: Border.all(color: Colors.white.withValues(alpha: 0.9)),
          boxShadow: const [BoxShadow(color: Color(0x1A1E1B4B), blurRadius: 10, offset: Offset(0, 4))],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        o.name,
                        style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: AppColors.ink),
                      ),
                      if (o.nameBn != null) Text(o.nameBn!, style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
                      Text(o.code, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                  child: Text(
                    _statusLabel(o.status),
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: color),
                  ),
                ),
              ],
            ),
            if (o.ownerName != null || o.phone != null) line(Icons.person_outline_rounded, [?o.ownerName, ?o.phone].join(' · ')),
            if (o.area != null) line(Icons.place_outlined, o.area!),
            if (o.address != null) line(Icons.home_work_outlined, o.address!),
            line(Icons.local_shipping_outlined, o.distributor),
            const SizedBox(height: 8),
            if (o.latitude != null && o.longitude != null)
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  OutlinedButton.icon(onPressed: () => openInGoogleMaps(o.latitude!, o.longitude!), icon: const Icon(Icons.map_outlined, size: 18), label: const Text('Google Maps')),
                  if (onCheckDistance != null) OutlinedButton.icon(onPressed: onCheckDistance, icon: const Icon(Icons.my_location_rounded, size: 18), label: const Text('Check distance')),
                ],
              )
            else
              Row(
                children: [
                  const Icon(Icons.location_off_outlined, size: 16, color: AppColors.danger),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('No location saved: orders cannot be taken yet.', style: TextStyle(fontSize: 13, color: AppColors.danger)),
                  ),
                  if (onSetLocation != null) TextButton(onPressed: onSetLocation, child: const Text('Set location')),
                ],
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Created ${leaveDate(o.createdAt.toUtc().add(const Duration(hours: 6)))}${o.files > 0 ? ' · ${o.files} file${o.files == 1 ? '' : 's'}' : ''}${o.approvedBy != null && o.status != 'PENDING' ? ' · ${_statusLabel(o.status)} by ${o.approvedBy}' : ''}',
                    style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted),
                  ),
                ),
                if (onResubmit != null) TextButton.icon(onPressed: onResubmit, icon: const Icon(Icons.send_rounded, size: 16), label: const Text('Send again')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Create Outlet Setup: the ERP's Outlet Create form, two fields to a row.
class CreateOutletScreen extends StatefulWidget {
  const CreateOutletScreen({super.key, required this.api, required this.locator, required this.photo, required this.document, this.place});
  final OutletApi api;
  final Locator locator;
  final PhotoPicker photo;
  final DocumentPicker document;

  /// Turns the position into an address for an empty Address field.
  final Future<String?> Function(double lat, double lng)? place;

  @override
  State<CreateOutletScreen> createState() => _CreateOutletScreenState();
}

class _CreateOutletScreenState extends State<CreateOutletScreen> {
  final _input = OutletInput();
  final _controllers = <String, TextEditingController>{};
  OutletForm? _form;
  String? _loadError;
  String? _division;
  String? _basePoint, _route, _market;
  final _areas = <({String id, String label})>[];
  List<Distributor>? _distributors;
  String? _documentType;
  OutletFile? _picture;
  final _documents = <OutletFile>[];
  bool _locating = false;
  String? _locationError;
  bool _saving = false;
  String? _error;

  TextEditingController _c(String key) => _controllers.putIfAbsent(key, TextEditingController.new);

  @override
  void initState() {
    super.initState();
    _load();
    _locate();
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final form = await widget.api.form();
      if (!mounted) return;
      setState(() => _form = form);
      if (form.basePoints.length == 1) await _pickBase(form.basePoints.single.id);
    } on OutletException catch (e) {
      if (mounted) setState(() => _loadError = e.message);
    }
  }

  Future<void> _locate() async {
    setState(() {
      _locating = true;
      _locationError = null;
    });
    try {
      final p = await widget.locator();
      if (!mounted) return;
      setState(() {
        _input.latitude = p.lat;
        _input.longitude = p.lng;
        _input.locationAccuracy = p.accuracy;
      });
      if (_c('address').text.trim().isEmpty) {
        final address = await (widget.place ?? placeOf)(p.lat, p.lng);
        if (address != null && mounted && _c('address').text.trim().isEmpty) _c('address').text = address;
      }
    } on LocationException catch (e) {
      if (mounted) setState(() => _locationError = e.message);
    } catch (_) {
      if (mounted) setState(() => _locationError = 'Could not read your location.');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  /// The area picked now: the Market, else the Route, else the Base Point.
  String? get _picked => _market ?? _route ?? _basePoint;

  List<String> get _areaIds => _areas.isNotEmpty ? [for (final a in _areas) a.id] : [?_picked];

  Future<void> _refreshDistributors() async {
    final main = _areaIds.firstOrNull;
    if (main == null) {
      setState(() => _distributors = null);
      return;
    }
    try {
      final list = await widget.api.distributorsFor(main);
      if (!mounted) return;
      setState(() {
        _distributors = list;
        if (!list.any((d) => d.id == _input.distributorId)) _input.distributorId = null;
      });
    } on OutletException {
      if (mounted) setState(() => _distributors = null);
    }
  }

  Future<void> _pickBase(String? id) async {
    setState(() {
      _basePoint = id;
      _route = null;
      _market = null;
    });
    await _refreshDistributors();
  }

  String _nameOf(String id) {
    final form = _form!;
    for (final n in [...form.basePoints, for (final l in form.children.values) ...l]) {
      if (n.id == id) return n.name;
    }
    return id;
  }

  void _addArea() {
    final id = _picked;
    if (id == null) return;
    if (_areas.any((a) => a.id == id)) {
      setState(() => _error = 'The same area is added twice.');
      return;
    }
    final label = [?_basePoint, ?_route, ?_market].map(_nameOf).join(' › ');
    setState(() {
      _error = null;
      _areas.add((id: id, label: label));
    });
    _refreshDistributors();
  }

  Future<void> _takePicture() async {
    try {
      final bytes = await widget.photo();
      if (bytes == null) return;
      final file = OutletFile.of(kind: 'IMAGE', name: 'Outlet picture.jpg', bytes: bytes);
      setState(() {
        _picture = file;
        _error = null;
      });
    } on OutletException catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _addDocument() async {
    if (_documentType == null) {
      setState(() => _error = 'Choose the kind of document first.');
      return;
    }
    try {
      final picked = await widget.document();
      if (picked == null) return;
      final file = OutletFile.of(kind: 'DOCUMENT', name: '$_documentType - ${picked.name}', bytes: picked.bytes);
      setState(() {
        _documents.add(file);
        _error = null;
      });
    } on OutletException catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _save() async {
    final i = _input
      ..phone = _c('phone').text
      ..name = _c('name').text
      ..nameBn = _c('nameBn').text
      ..partnerCode = _c('partner').text
      ..creditLimit = _c('limit').text
      ..ownerName = _c('owner').text
      ..contactPerson = _c('contact').text
      ..address = _c('address').text
      ..tradeLicense = _c('license').text
      ..nid = _c('nid').text
      ..email = _c('email').text
      ..areaNodeIds = _areaIds;
    final problem = OutletApi.problemOf(i);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    if (_distributors != null && _distributors!.length > 1 && i.distributorId == null) {
      setState(() => _error = 'This Base Point has several distributors. Select the distributor.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final code = await widget.api.create(i, files: [?_picture, ..._documents]);
      if (!mounted) return;
      final waiting = _form?.approvalRequired ?? true;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Outlet $code saved.${waiting ? ' It is waiting for approval.' : ''}')));
      Navigator.of(context).pop(true);
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ── Fields ──

  static final _fieldShape = BorderRadius.circular(18);

  InputDecoration _decoration(String label, {Widget? suffix}) => InputDecoration(
    labelText: label,
    floatingLabelBehavior: FloatingLabelBehavior.auto,
    filled: true,
    fillColor: Colors.white.withValues(alpha: 0.85),
    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
    suffixIcon: suffix,
    border: OutlineInputBorder(
      borderRadius: _fieldShape,
      borderSide: const BorderSide(color: AppColors.line),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: _fieldShape,
      borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.9)),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: _fieldShape,
      borderSide: const BorderSide(color: AppColors.accent, width: 1.4),
    ),
  );

  Widget _text(String key, String label, {TextInputType? keyboard, int maxLength = 150, int lines = 1}) =>
      TextField(controller: _c(key), enabled: !_saving, keyboardType: keyboard, maxLines: lines, minLines: 1, inputFormatters: null, maxLength: maxLength, buildCounter: (_, {required currentLength, required isFocused, required maxLength}) => null, decoration: _decoration(label));

  /// A picker field: tapping opens a searchable list.
  Widget _select<T>(String label, T? value, List<(T, String)> options, ValueChanged<T?> onChanged, {bool clearable = true}) {
    final selected = options.where((o) => o.$1 == value).firstOrNull?.$2;
    final enabled = options.isNotEmpty && !_saving;
    return InkWell(
      borderRadius: _fieldShape,
      onTap: enabled
          ? () async {
              final picked = await showModalBottomSheet<(T?,)>(
                context: context,
                isScrollControlled: true,
                showDragHandle: true,
                builder: (_) => OptionSheet<T>(title: label, options: options, value: value, clearable: clearable),
              );
              if (picked != null) onChanged(picked.$1);
            }
          : null,
      child: InputDecorator(
        isEmpty: selected == null,
        decoration: _decoration(label, suffix: Icon(Icons.expand_more_rounded, color: enabled ? AppColors.inkSoft : AppColors.line)).copyWith(enabled: enabled),
        child: Text(
          selected ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 16, color: AppColors.ink),
        ),
      ),
    );
  }

  /// Whether the GPS is good enough to save the outlet's location.
  Widget _gpsNote(double? accuracy) {
    final good = accuracy != null && accuracy <= outletPinAccuracyM;
    final color = good ? AppColors.success : AppColors.danger;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(good ? Icons.gps_fixed_rounded : Icons.gps_not_fixed_rounded, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              good ? 'GPS ±${accuracy.round()} m. Stand at the outlet: orders will only be allowed within $orderRadiusM m of this point.' : 'GPS ±${accuracy?.round() ?? '?'} m is not accurate enough. Step outside near the outlet and refresh until it is within $outletPinAccuracyM m.',
              style: TextStyle(fontSize: 13, color: color, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(Widget a, [Widget? b]) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: a),
        const SizedBox(width: 12),
        Expanded(child: b ?? const SizedBox()),
      ],
    ),
  );

  Widget _chipButton(String label, IconData icon, VoidCallback? onTap) => Material(
    color: AppColors.accentSoft,
    borderRadius: BorderRadius.circular(18),
    child: InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: _saving ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                label,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.accentStrong),
              ),
            ),
            const SizedBox(width: 8),
            Icon(icon, color: AppColors.accent, size: 22),
          ],
        ),
      ),
    ),
  );

  Widget _readonly(String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
    decoration: BoxDecoration(color: AppColors.line.withValues(alpha: 0.7), borderRadius: _fieldShape),
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 15.5, color: AppColors.inkSoft),
    ),
  );

  Widget _fileLine(OutletFile f, VoidCallback onRemove) => Row(
    children: [
      Icon(f.mimeType == 'application/pdf' ? Icons.picture_as_pdf_rounded : Icons.image_rounded, size: 18, color: AppColors.accent),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          f.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14, color: AppColors.inkSoft),
        ),
      ),
      IconButton(tooltip: 'Remove ${f.name}', visualDensity: VisualDensity.compact, onPressed: _saving ? null : onRemove, icon: const Icon(Icons.close_rounded, size: 18)),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final form = _form;
    return Scaffold(
      body: SoftBackground(
        child: SafeArea(
          child: Column(
            children: [
              const _Header('Create Outlet Setup'),
              Expanded(
                child: form == null
                    ? Center(
                        child: _loadError == null
                            ? const CircularProgressIndicator()
                            : Padding(
                                padding: const EdgeInsets.all(16),
                                child: HrProblem(text: _loadError!, onRetry: _load),
                              ),
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                        children: [
                          _row(_text('phone', 'Contact Number *', keyboard: TextInputType.phone, maxLength: 30), _text('name', 'Outlet Name *')),
                          _row(_text('nameBn', 'আউটলেটের নাম (বাংলা)'), _text('partner', 'Partner Code', maxLength: 30)),
                          _row(_text('limit', 'Credit Limit', keyboard: const TextInputType.numberWithOptions(decimal: true), maxLength: 15), _select('Outlet Category', _input.category, [for (final c in form.categories) (c, c)], (v) => setState(() => _input.category = v))),
                          _row(
                            _select('Business Type', _input.businessType, [for (final b in form.businessTypes) (b, b)], (v) => setState(() => _input.businessType = v)),
                            _select(
                              'Division',
                              _division,
                              [for (final d in form.divisions) (d, d)],
                              (v) => setState(() {
                                _division = v;
                                if (_input.districtId != null && !form.districtsOf(v).any((d) => d.id == _input.districtId)) {
                                  _input.districtId = null;
                                  _input.thanaId = null;
                                }
                              }),
                            ),
                          ),
                          _row(
                            _select(
                              'District',
                              _input.districtId,
                              [for (final d in form.districtsOf(_division)) (d.id, d.name)],
                              (v) => setState(() {
                                _input.districtId = v;
                                _input.thanaId = null;
                                if (v != null) _division = form.districts.firstWhere((d) => d.id == v).division;
                              }),
                            ),
                            _select('Thana/Upazila', _input.thanaId, [for (final t in form.thanasOf(_input.districtId)) (t.id, t.name)], (v) => setState(() => _input.thanaId = v)),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Row(
                              children: [
                                Expanded(child: _readonly(_input.latitude?.toStringAsFixed(7) ?? (_locating ? 'Locating…' : 'Latitude'))),
                                const SizedBox(width: 12),
                                Expanded(child: _readonly(_input.longitude?.toStringAsFixed(7) ?? (_locating ? 'Locating…' : 'Longitude'))),
                                const SizedBox(width: 12),
                                Material(
                                  color: Colors.white.withValues(alpha: 0.85),
                                  borderRadius: BorderRadius.circular(14),
                                  child: IconButton(
                                    tooltip: 'Refresh location',
                                    onPressed: _locating || _saving ? null : _locate,
                                    icon: _locating ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.refresh_rounded, color: AppColors.accent),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (_locationError != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Text(_locationError!, style: const TextStyle(fontSize: 13, color: AppColors.danger)),
                            ),
                          if (_input.latitude != null && _input.longitude != null) ...[
                            _gpsNote(_input.locationAccuracy),
                            OutletMap(lat: _input.latitude!, lng: _input.longitude!, accuracy: _input.locationAccuracy),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(onPressed: () => openInGoogleMaps(_input.latitude!, _input.longitude!), icon: const Icon(Icons.map_outlined, size: 18), label: const Text('Open in Google Maps')),
                            ),
                          ],
                          _row(_text('owner', 'Owner Name *'), _text('contact', 'Contact Person *')),
                          _row(_text('address', 'Address', maxLength: 300, lines: 3), _text('license', 'Trade License', maxLength: 60)),
                          _row(_text('nid', 'Nid', keyboard: TextInputType.number, maxLength: 17), _text('email', 'Email Address', keyboard: TextInputType.emailAddress)),
                          _row(
                            InkWell(
                              borderRadius: _fieldShape,
                              onTap: _saving
                                  ? null
                                  : () async {
                                      final now = DateTime.now();
                                      final picked = await showDatePicker(context: context, initialDate: _input.dateOfBirth ?? DateTime(now.year - 30), firstDate: DateTime(1920), lastDate: now);
                                      if (picked != null) setState(() => _input.dateOfBirth = picked);
                                    },
                              child: InputDecorator(
                                isEmpty: _input.dateOfBirth == null,
                                decoration: _decoration('DOB', suffix: const Icon(Icons.calendar_month_rounded, color: AppColors.inkSoft)),
                                child: Text(_input.dateOfBirth == null ? '' : leaveDate(_input.dateOfBirth!), style: const TextStyle(fontSize: 16, color: AppColors.ink)),
                              ),
                            ),
                          ),
                          Padding(padding: const EdgeInsets.only(bottom: 12), child: _select('Marital Status', _input.maritalStatus, [for (final m in maritalStatuses) (m, m)], (v) => setState(() => _input.maritalStatus = v))),
                          _row(_chipButton(_picture == null ? 'Outlet Picture' : 'Retake Picture', Icons.camera_rounded, _takePicture), _select('Other Document', _documentType, [for (final t in outletDocumentTypes) (t, t)], (v) => setState(() => _documentType = v))),
                          Align(alignment: Alignment.centerLeft, child: _chipButton('Add Other Document', Icons.picture_as_pdf_rounded, _addDocument)),
                          const SizedBox(height: 14),
                          _row(
                            _select('Base Point', _basePoint, [for (final b in form.basePoints) (b.id, b.name)], _pickBase, clearable: false),
                            _select('Route', _route, [for (final r in form.under(_basePoint)) (r.id, r.name)], (v) {
                              setState(() {
                                _route = v;
                                _market = null;
                              });
                              _refreshDistributors();
                            }),
                          ),
                          _row(
                            _select('Market', _market, [for (final m in form.under(_route)) (m.id, m.name)], (v) {
                              setState(() => _market = v);
                              _refreshDistributors();
                            }),
                          ),
                          if (form.basePoints.isEmpty) const HrProblem(text: 'You are not placed on any Base Point in Sales Setup, so you cannot add outlets yet. Ask the administrator.'),
                          if (_distributors != null && _distributors!.length > 1)
                            Padding(padding: const EdgeInsets.only(bottom: 12), child: _select('Distributor *', _input.distributorId, [for (final d in _distributors!) (d.id, d.label)], (v) => setState(() => _input.distributorId = v)))
                          else if (_distributors != null && _distributors!.length == 1)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                              child: Text('Distributor: ${_distributors!.single.label}', style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted)),
                            )
                          else if (_distributors != null)
                            const Padding(
                              padding: EdgeInsets.fromLTRB(4, 0, 4, 12),
                              child: Text('No distributor is set for this Base Point.', style: TextStyle(fontSize: 13.5, color: AppColors.danger)),
                            ),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: const Color(0xFF3B4FD8),
                                      padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 16),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                    ),
                                    onPressed: _picked == null || _saving ? null : _addArea,
                                    icon: const Icon(Icons.add_rounded),
                                    label: const Text('ADD', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 14),
                                  child: _picture == null
                                      ? const Text(
                                          'No file attached.',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(fontSize: 14.5, color: AppColors.inkMuted),
                                        )
                                      : _fileLine(_picture!, () => setState(() => _picture = null)),
                                ),
                              ),
                            ],
                          ),
                          for (final (i, a) in _areas.indexed)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Row(
                                children: [
                                  Icon(i == 0 ? Icons.star_rounded : Icons.place_outlined, size: 18, color: AppColors.accent),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(a.label, style: const TextStyle(fontSize: 14, color: AppColors.inkSoft)),
                                  ),
                                  IconButton(
                                    tooltip: 'Remove ${a.label}',
                                    visualDensity: VisualDensity.compact,
                                    onPressed: _saving
                                        ? null
                                        : () {
                                            setState(() => _areas.removeAt(i));
                                            _refreshDistributors();
                                          },
                                    icon: const Icon(Icons.close_rounded, size: 18),
                                  ),
                                ],
                              ),
                            ),
                          const SizedBox(height: 8),
                          if (_documents.isEmpty)
                            const Text(
                              'No file attached.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 14.5, color: AppColors.accent),
                            )
                          else
                            for (final (i, f) in _documents.indexed) _fileLine(f, () => setState(() => _documents.removeAt(i))),
                        ],
                      ),
              ),
              if (form != null && _error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: HrProblem(text: _error!),
                ),
              if (form != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(28),
                      gradient: const LinearGradient(colors: [Color(0xFF3B4FD8), Color(0xFF5B3FE0)]),
                    ),
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.transparent,
                        disabledBackgroundColor: Colors.transparent,
                        minimumSize: const Size.fromHeight(56),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
                      ),
                      onPressed: _saving ? null : _save,
                      child: _saving
                          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                          : const Text(
                              'Save',
                              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Colors.white),
                            ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A searchable list to pick from; pops `(value,)`, or `(null,)` to clear.
class OptionSheet<T> extends StatefulWidget {
  const OptionSheet({super.key, required this.title, required this.options, required this.value, required this.clearable});
  final String title;
  final List<(T, String)> options;
  final T? value;
  final bool clearable;

  @override
  State<OptionSheet<T>> createState() => OptionSheetState<T>();
}

class OptionSheetState<T> extends State<OptionSheet<T>> {
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final shown = [
      for (final o in widget.options)
        if (o.$2.toLowerCase().contains(_search.toLowerCase())) o,
    ];
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title.replaceAll(' *', ''),
                      style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink),
                    ),
                  ),
                  if (widget.clearable && widget.value != null) TextButton(onPressed: () => Navigator.of(context).pop((null,)), child: const Text('Clear')),
                ],
              ),
            ),
            if (widget.options.length > 8)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: TextField(
                  autofocus: false,
                  onChanged: (v) => setState(() => _search = v),
                  decoration: InputDecoration(
                    hintText: 'Search',
                    prefixIcon: const Icon(Icons.search_rounded),
                    isDense: true,
                    filled: true,
                    fillColor: AppColors.control,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                  ),
                ),
              ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 16),
                children: [
                  for (final o in shown)
                    ListTile(
                      title: Text(o.$2),
                      trailing: o.$1 == widget.value ? const Icon(Icons.check_rounded, color: AppColors.accent) : null,
                      onTap: () => Navigator.of(context).pop((o.$1,)),
                    ),
                  if (shown.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(20),
                      child: Text(
                        'Nothing found',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.inkMuted),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
