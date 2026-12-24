import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../auth/auth_service.dart';
import '../core/place.dart';
import '../core/theme.dart';
import '../hr/leave_screen.dart' show HrProblem, leaveDate;
import '../profile/profile_photo.dart' show ProfilePhotos;
import 'rtm_style.dart';
import 'outlet_api.dart';
import 'outlet_geofence.dart';
import 'outlet_details_screen.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';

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
    decoration: rtmHeaderDecoration,
    padding: rtmHeaderPadding,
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
            style: rtmTitleStyle,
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

  /// Today's Route (SR Calendar Setup): the list shows only its outlets.
  String? _route;
  String? _error;
  String _search = '';
  final _searchText = TextEditingController();
  _ListFilter _filter = _ListFilter.all;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchText.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final today = await _api.listToday();
      if (mounted) {
        setState(() {
          _rows = today.rows;
          _route = today.route;
        });
      }
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _create() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CreateOutletScreen(
          api: _api,
          locator: _locator,
          watch: widget.locator == null ? () => watchFixes(refuseMock: true) : null,
          photo: widget.photo ?? _takePhoto,
          document: widget.document ?? _pickDocument,
        ),
      ),
    );
    if (saved == true && mounted) await _load();
  }

  /// The best GPS reading of several seconds: one reading jumps between ±15 m and ±40 m at the same spot.
  Locator get _locator => widget.locator ?? () => locateBest(refuseMock: true);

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
    final all = rows ?? const <OutletRow>[];
    final shown = [
      for (final o in all)
        if (_matches(_filter, o) && (_search.isEmpty || '${o.name} ${o.nameBn ?? ''} ${o.code} ${o.phone ?? ''} ${o.ownerName ?? ''}'.toLowerCase().contains(_search.toLowerCase()))) o,
    ];
    return Scaffold(
      floatingActionButton: _OutletButton(onPressed: _create),
      body: RtmCanvas(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              const _Header('Outlet List'),
              Expanded(
                child: rows == null && _error == null
                    ? const Center(child: LogoLoader())
                    : LogoRefresh(
                        onRefresh: _load,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(16, 16, 16, 100 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            if (_error != null) HrProblem(text: _error!, onRetry: _load),
                            if (rows != null) ...[
                              _RouteBanner(route: _route, outlets: all),
                              const SizedBox(height: 12),
                              if (all.isNotEmpty) ...[
                                TextField(
                                  controller: _searchText,
                                  onChanged: (v) => setState(() => _search = v.trim()),
                                  decoration: InputDecoration(
                                    hintText: 'Search name, code, phone or owner',
                                    prefixIcon: const Icon(Icons.search_rounded),
                                    suffixIcon: _search.isEmpty
                                        ? null
                                        : IconButton(
                                            tooltip: 'Clear search',
                                            onPressed: () => setState(() {
                                              _searchText.clear();
                                              _search = '';
                                            }),
                                            icon: const Icon(Icons.close_rounded),
                                          ),
                                    filled: true,
                                    fillColor: Colors.white,
                                    contentPadding: const EdgeInsets.symmetric(vertical: 14),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: rtmLine)),
                                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: rtmLine)),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    children: [
                                      for (final f in _ListFilter.values)
                                        Padding(
                                          padding: const EdgeInsets.only(right: 8),
                                          child: ChoiceChip(
                                            label: Text('${_listFilterNames[f]} ${all.where((o) => _matches(f, o)).length}'),
                                            selected: _filter == f,
                                            showCheckmark: false,
                                            selectedColor: AppColors.accent,
                                            backgroundColor: Colors.white,
                                            side: BorderSide(color: _filter == f ? AppColors.accent : rtmLine),
                                            labelStyle: TextStyle(color: _filter == f ? Colors.white : AppColors.inkSoft, fontWeight: FontWeight.w600),
                                            shape: const StadiumBorder(),
                                            onSelected: (_) => setState(() => _filter = f),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 12),
                              ],
                              if (all.isEmpty) const _Empty(),
                              if (all.isNotEmpty && shown.isEmpty)
                                const Padding(
                                  padding: EdgeInsets.only(top: 24),
                                  child: Text('No outlet matches.', textAlign: TextAlign.center, style: TextStyle(fontSize: 14.5, color: AppColors.inkMuted)),
                                ),
                              for (final o in shown)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: OutletCard(outlet: o, onResubmit: o.mine && o.status == 'REJECTED' ? () => _resubmit(o) : null, onCheckDistance: () => _checkDistance(o), onSetLocation: () => _setLocation(o), onTap: () => OutletDetailsScreen.open(context, widget.auth, o.id)),
                                ),
                            ],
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

enum _ListFilter { all, approved, pending, rejected, noLocation }

const _listFilterNames = {_ListFilter.all: 'All', _ListFilter.approved: 'Approved', _ListFilter.pending: 'Pending', _ListFilter.rejected: 'Rejected', _ListFilter.noLocation: 'No location'};

bool _matches(_ListFilter f, OutletRow o) => switch (f) {
  _ListFilter.all => true,
  _ListFilter.approved => o.status == 'APPROVED',
  _ListFilter.pending => o.status == 'PENDING',
  _ListFilter.rejected => o.status == 'REJECTED',
  _ListFilter.noLocation => o.latitude == null || o.longitude == null,
};

/// Today's Route and how its outlets stand.
class _RouteBanner extends StatelessWidget {
  const _RouteBanner({required this.route, required this.outlets});
  final String? route;
  final List<OutletRow> outlets;

  @override
  Widget build(BuildContext context) {
    int count(bool Function(OutletRow) test) => outlets.where(test).length;
    Widget stat(String label, int n, Color dot) => Expanded(
      child: Row(
        children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Flexible(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: '$n ', style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.white)),
                TextSpan(text: label, style: TextStyle(color: Colors.white.withValues(alpha: 0.85))),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13),
            ),
          ),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF2B3FC7), Color(0xFF5B3FE0)]),
        boxShadow: const [BoxShadow(color: Color(0x332B3FC7), blurRadius: 16, offset: Offset(0, 6))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(route == null ? 'YOUR OUTLETS' : "TODAY'S ROUTE", style: TextStyle(fontSize: 12, letterSpacing: 1, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.8))),
                    const SizedBox(height: 4),
                    Text(route ?? 'All areas', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: Colors.white)),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(14)),
                child: Column(
                  children: [
                    Text('${outlets.length}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white)),
                    Text(outlets.length == 1 ? 'outlet' : 'outlets', style: TextStyle(fontSize: 11.5, color: Colors.white.withValues(alpha: 0.85))),
                  ],
                ),
              ),
            ],
          ),
          if (route == null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('No route is set for you today in SR Calendar Setup.', style: TextStyle(fontSize: 12.5, color: Colors.white.withValues(alpha: 0.85))),
            ),
          const SizedBox(height: 14),
          Row(
            children: [
              stat('approved', count((o) => o.status == 'APPROVED'), const Color(0xFF6EE7B7)),
              stat('pending', count((o) => o.status == 'PENDING'), const Color(0xFFFCD34D)),
              stat('no location', count((o) => o.latitude == null || o.longitude == null), const Color(0xFFFDA4AF)),
            ],
          ),
        ],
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

/// An outlet: name, code and approval status, owner, area and distributor, and what to do
/// about its location.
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
    final located = o.latitude != null && o.longitude != null;
    final initial = o.name.trim().isEmpty ? '?' : o.name.trim()[0].toUpperCase();
    Widget line(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: AppColors.inkMuted),
          const SizedBox(width: 8),
          Expanded(child: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft))),
        ],
      ),
    );
    Widget action(String label, IconData icon, VoidCallback? onPressed, {Color? tint}) => Expanded(
      child: TextButton.icon(
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 44),
          foregroundColor: tint ?? AppColors.accent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          padding: const EdgeInsets.symmetric(horizontal: 6),
        ),
        onPressed: onPressed,
        icon: Icon(icon, size: 18),
        label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
      ),
    );
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), border: Border.all(color: rtmLine)),
          child: Stack(
            children: [
              Positioned(left: 0, top: 0, bottom: 0, width: 5, child: ColoredBox(color: color)),
              Padding(
                padding: const EdgeInsets.fromLTRB(19, 14, 14, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(13)),
                          child: Text(initial, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: color)),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(o.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                              if (o.nameBn != null) Text(o.nameBn!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
                              Text([o.code, ?o.phone].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                          child: Text(_statusLabel(o.status), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    if (o.ownerName != null) line(Icons.person_outline_rounded, o.ownerName!),
                    if (o.area != null) line(Icons.alt_route_rounded, o.area!),
                    if (o.address != null) line(Icons.home_work_outlined, o.address!),
                    line(Icons.local_shipping_outlined, o.distributor),
                    if (!located)
                      Container(
                        margin: const EdgeInsets.only(top: 10),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(color: AppColors.danger.withValues(alpha: 0.07), borderRadius: BorderRadius.circular(12)),
                        child: const Row(
                          children: [
                            Icon(Icons.location_off_outlined, size: 16, color: AppColors.danger),
                            SizedBox(width: 8),
                            Expanded(child: Text('No location saved: orders cannot be taken yet.', style: TextStyle(fontSize: 13, color: AppColors.danger))),
                          ],
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        'Created ${leaveDate(o.createdAt.toUtc().add(const Duration(hours: 6)))}${o.files > 0 ? ' · ${o.files} file${o.files == 1 ? '' : 's'}' : ''}${o.approvedBy != null && o.status != 'PENDING' ? ' · ${_statusLabel(o.status)} by ${o.approvedBy}' : ''}',
                        style: const TextStyle(fontSize: 12, color: AppColors.inkMuted),
                      ),
                    ),
                    const Divider(height: 16),
                    Row(
                      children: [
                        if (located) ...[
                          action('Google Maps', Icons.map_outlined, () => openInGoogleMaps(o.latitude!, o.longitude!)),
                          if (onCheckDistance != null) action('Check distance', Icons.my_location_rounded, onCheckDistance),
                        ] else if (onSetLocation != null)
                          action('Set location', Icons.add_location_alt_outlined, onSetLocation, tint: AppColors.danger),
                        if (onResubmit != null) action('Send again', Icons.send_rounded, onResubmit),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Create Outlet Setup: the ERP's Outlet Create form in sections (location, outlet, owner,
/// area, address, pictures; optional details folded away).
class CreateOutletScreen extends StatefulWidget {
  const CreateOutletScreen({super.key, required this.api, required this.locator, this.watch, required this.photo, required this.document, this.place, this.areaOf});
  final OutletApi api;
  final Locator locator;

  /// The live GPS. With it the screen keeps listening while the user stands at the outlet and
  /// the pin only gets more accurate; without it (tests) [locator] is read once.
  final Stream<Fix> Function()? watch;
  final PhotoPicker photo;
  final DocumentPicker document;

  /// Turns the position into an address for an empty Address field.
  final Future<String?> Function(double lat, double lng)? place;

  /// The division, district and localities of the position, to pick empty Division / District /
  /// Thana from (see [OutletForm.matchPlace]).
  final Future<({String? division, String? district, List<String?> localities})?> Function(double lat, double lng)? areaOf;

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
  StreamSubscription<Fix>? _gps;
  Timer? _gpsStop;
  bool _more = false;

  /// Base Point and Route are today's Route in SR Calendar Setup and cannot be changed.
  bool get _routeLocked => _form?.dayRoute != null;
  bool _saving = false;
  String? _error;

  /// The live GPS stops once the pin is this accurate, or after [_gpsWindow].
  static const _gpsGoal = 10.0;
  static const _gpsWindow = Duration(seconds: 45);

  TextEditingController _c(String key) => _controllers.putIfAbsent(key, TextEditingController.new);

  @override
  void initState() {
    super.initState();
    _load();
    _startGps();
  }

  @override
  void dispose() {
    _gps?.cancel();
    _gpsStop?.cancel();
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
      final route = form.dayRoute;
      if (route != null) {
        setState(() {
          _basePoint = form.baseOf(route.id);
          _route = route.id;
          _market = null;
        });
        await _refreshDistributors();
      } else if (form.basePoints.length == 1) {
        await _pickBase(form.basePoints.single.id);
      }
      final fix = _currentFix;
      if (fix != null) await _fillArea(fix);
    } on OutletException catch (e) {
      if (mounted) setState(() => _loadError = e.message);
    }
  }

  Fix? get _currentFix => _input.latitude == null || _input.longitude == null || _input.locationAccuracy == null ? null : (lat: _input.latitude!, lng: _input.longitude!, accuracy: _input.locationAccuracy!);

  /// Takes the outlet's location: the live GPS when there is one, else one reading.
  void _startGps() {
    final watch = widget.watch;
    if (watch == null) {
      _locate();
      return;
    }
    _gps?.cancel();
    _gpsStop?.cancel();
    setState(() {
      _locating = true;
      _locationError = null;
    });
    _gps = watch().listen(_onFix, onError: (Object e) {
      if (!mounted) return;
      setState(() => _locationError = e is LocationException ? e.message : 'Could not read your location.');
      _stopGps();
    });
    _gpsStop = Timer(_gpsWindow, _stopGps);
  }

  void _stopGps() {
    _gps?.cancel();
    _gps = null;
    _gpsStop?.cancel();
    _gpsStop = null;
    if (mounted && _locating) setState(() => _locating = false);
  }

  /// A live reading: kept only when it is more accurate (see [keepBetterFix]).
  void _onFix(Fix f) {
    if (!mounted) return;
    final first = _currentFix == null;
    final p = keepBetterFix(_currentFix, f);
    setState(() {
      _input.latitude = p.lat;
      _input.longitude = p.lng;
      _input.locationAccuracy = p.accuracy;
      _locationError = null;
    });
    if (p.accuracy <= _gpsGoal) _stopGps();
    if (first) _fillAddress(p);
  }

  Future<void> _fillAddress(Fix p) async {
    await _fillArea(p);
    if (_c('address').text.trim().isNotEmpty) return;
    final address = await (widget.place ?? placeOf)(p.lat, p.lng);
    if (address != null && mounted && _c('address').text.trim().isEmpty) _c('address').text = address;
  }

  bool _areaFilled = false;

  /// Picks Division / District / Thana from the phone's location, once, where they are still
  /// empty and the names match the lists exactly; the user can change them.
  Future<void> _fillArea(Fix p) async {
    final form = _form;
    if (form == null || _areaFilled || _division != null || _input.districtId != null) return;
    _areaFilled = true;
    final place = await (widget.areaOf ?? adminAreaOf)(p.lat, p.lng);
    if (place == null || !mounted || _division != null || _input.districtId != null) return;
    final m = form.matchPlace(division: place.division, district: place.district, localities: place.localities);
    setState(() {
      _division = m.division;
      _input.districtId = m.districtId;
      _input.thanaId = m.thanaId;
    });
  }

  Future<void> _locate() async {
    setState(() {
      _locating = true;
      _locationError = null;
    });
    try {
      final read = await widget.locator();
      if (!mounted) return;
      // A refresh at the same spot never swaps a good pin for a worse reading.
      final had = _input.latitude == null || _input.longitude == null || _input.locationAccuracy == null ? null : (lat: _input.latitude!, lng: _input.longitude!, accuracy: _input.locationAccuracy!);
      final p = keepBetterFix(had, read);
      setState(() {
        _input.latitude = p.lat;
        _input.longitude = p.lng;
        _input.locationAccuracy = p.accuracy;
      });
      await _fillAddress(p);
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
    if (_route == null) {
      setState(() => _error = OutletApi.routeRequired);
      return;
    }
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
    final bases = {for (final b in _form?.basePoints ?? const <AreaNode>[]) b.id};
    final problem = OutletApi.problemOf(i) ?? (i.areaNodeIds.isEmpty || i.areaNodeIds.any(bases.contains) ? OutletApi.routeRequired : null);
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

  static final _fieldShape = BorderRadius.circular(14);

  InputDecoration _decoration(String label, {Widget? suffix, String? hint}) => InputDecoration(
    labelText: label,
    hintText: hint,
    floatingLabelBehavior: FloatingLabelBehavior.auto,
    filled: true,
    fillColor: AppColors.canvas,
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    suffixIcon: suffix,
    border: OutlineInputBorder(borderRadius: _fieldShape, borderSide: const BorderSide(color: AppColors.line)),
    enabledBorder: OutlineInputBorder(borderRadius: _fieldShape, borderSide: const BorderSide(color: AppColors.line)),
    disabledBorder: OutlineInputBorder(borderRadius: _fieldShape, borderSide: BorderSide(color: AppColors.line.withValues(alpha: 0.6))),
    focusedBorder: OutlineInputBorder(borderRadius: _fieldShape, borderSide: const BorderSide(color: AppColors.accent, width: 1.4)),
  );

  /// One field on its own line (labels are never cut on a narrow phone).
  Widget _field(Widget child) => Padding(padding: const EdgeInsets.only(bottom: 12), child: child);

  Widget _text(String key, String label, {TextInputType? keyboard, int maxLength = 150, int lines = 1, String? hint, TextCapitalization caps = TextCapitalization.none}) => _field(
    TextField(
      controller: _c(key),
      enabled: !_saving,
      keyboardType: keyboard,
      textCapitalization: caps,
      maxLines: lines,
      minLines: 1,
      maxLength: maxLength,
      buildCounter: (_, {required currentLength, required isFocused, required maxLength}) => null,
      decoration: _decoration(label, hint: hint),
    ),
  );

  /// A picker field: tapping opens a searchable list.
  Widget _select<T>(String label, T? value, List<(T, String)> options, ValueChanged<T?> onChanged, {bool clearable = true, String? hint, bool locked = false}) {
    final selected = options.where((o) => o.$1 == value).firstOrNull?.$2;
    final enabled = options.isNotEmpty && !_saving && !locked;
    return _field(
      InkWell(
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
          decoration: _decoration(label, hint: enabled || locked ? null : hint, suffix: Icon(locked ? Icons.lock_outline_rounded : Icons.expand_more_rounded, size: locked ? 18 : null, color: enabled ? AppColors.inkSoft : AppColors.inkMuted)).copyWith(enabled: enabled || locked),
          child: Text(selected ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, color: AppColors.ink)),
        ),
      ),
    );
  }

  /// A card of the form: an icon, a title, a line saying what it is for, and its fields.
  Widget _section({required IconData icon, required String title, String? subtitle, required List<Widget> children, Widget? trailing}) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: rtmLine),
      boxShadow: [BoxShadow(color: AppColors.ink.withValues(alpha: 0.04), blurRadius: 12, offset: const Offset(0, 4))],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(11)),
              child: Icon(icon, size: 20, color: AppColors.accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink)),
                  if (subtitle != null) Text(subtitle, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                ],
              ),
            ),
            ?trailing,
          ],
        ),
        const SizedBox(height: 14),
        ...children,
      ],
    ),
  );

  /// How the outlet's location stands: finding, improving, ready, or too weak.
  Widget _gpsStatus() {
    final accuracy = _input.locationAccuracy;
    final hasFix = _input.latitude != null && _input.longitude != null && accuracy != null;
    final good = hasFix && accuracy <= outletPinAccuracyM;
    final (Color color, IconData icon, String title, String detail) = switch (()) {
      _ when _locationError != null => (AppColors.danger, Icons.location_off_rounded, 'No location', _locationError!),
      _ when !hasFix => (AppColors.warning, Icons.gps_not_fixed_rounded, 'Finding your location…', 'Stand at the outlet and keep the phone still.'),
      _ when good && _locating => (AppColors.success, Icons.gps_fixed_rounded, 'Location ready · ±${accuracy.round()} m', 'Still sharpening it. You can fill in the form now.'),
      _ when good => (AppColors.success, Icons.gps_fixed_rounded, 'Location ready · ±${accuracy.round()} m', 'Orders will be allowed within $orderRadiusM m of this pin.'),
      _ when _locating => (AppColors.warning, Icons.gps_not_fixed_rounded, 'Improving GPS · ±${accuracy.round()} m', 'Hold still at the outlet, near the door or outside. It usually takes a few seconds.'),
      _ => (AppColors.danger, Icons.gps_off_rounded, 'GPS ±${accuracy.round()} m is not accurate enough.', 'Step outside near the outlet and tap Refresh until it is within $outletPinAccuracyM m.'),
    };
    return Container(
      padding: const EdgeInsets.all(12),
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(14), border: Border.all(color: color.withValues(alpha: 0.25))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_locating && !good) SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: color)) else Icon(icon, size: 22, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: color)),
                const SizedBox(height: 2),
                Text(detail, style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _locationSection() => _section(
    icon: Icons.my_location_rounded,
    title: 'Outlet location',
    subtitle: 'Taken from your phone at the outlet',
    trailing: TextButton.icon(
      onPressed: _locating || _saving ? null : _startGps,
      icon: const Icon(Icons.refresh_rounded, size: 18),
      label: const Text('Refresh'),
    ),
    children: [
      _gpsStatus(),
      if (_input.latitude != null && _input.longitude != null) ...[
        OutletMap(lat: _input.latitude!, lng: _input.longitude!, accuracy: _input.locationAccuracy, height: 170),
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 4),
          child: Row(
            children: [
              const Icon(Icons.place_outlined, size: 16, color: AppColors.inkMuted),
              const SizedBox(width: 4),
              Flexible(child: Text(_input.latitude!.toStringAsFixed(7), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted))),
              const Text(', ', style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
              Flexible(child: Text(_input.longitude!.toStringAsFixed(7), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted))),
              const Spacer(),
              IconButton(
                tooltip: 'Open in Google Maps',
                onPressed: () => openInGoogleMaps(_input.latitude!, _input.longitude!),
                icon: const Icon(Icons.map_outlined, size: 20, color: AppColors.accent),
              ),
            ],
          ),
        ),
      ],
    ],
  );

  /// A large tappable tile: the outlet picture, or a document to attach.
  Widget _attachTile({required IconData icon, required String title, required String subtitle, required VoidCallback? onTap, bool done = false}) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Material(
      color: done ? AppColors.success.withValues(alpha: 0.08) : AppColors.accentSoft,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: _saving ? null : onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Icon(done ? Icons.check_circle_rounded : icon, color: done ? AppColors.success : AppColors.accent, size: 24),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: done ? AppColors.success : AppColors.accentStrong)),
                      Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: AppColors.inkMuted),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _fileLine(OutletFile f, VoidCallback onRemove) => Row(
    children: [
      Icon(f.mimeType == 'application/pdf' ? Icons.picture_as_pdf_rounded : Icons.image_rounded, size: 18, color: AppColors.accent),
      const SizedBox(width: 8),
      Expanded(child: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, color: AppColors.inkSoft))),
      IconButton(tooltip: 'Remove ${f.name}', onPressed: _saving ? null : onRemove, icon: const Icon(Icons.close_rounded, size: 20)),
    ],
  );

  Widget _distributorLine() {
    final list = _distributors;
    if (list == null) return const SizedBox.shrink();
    if (list.length > 1) return _select('Distributor *', _input.distributorId, [for (final d in list) (d.id, d.label)], (v) => setState(() => _input.distributorId = v));
    final ok = list.length == 1;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(ok ? Icons.local_shipping_outlined : Icons.error_outline_rounded, size: 18, color: ok ? AppColors.inkMuted : AppColors.danger),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              ok ? 'Distributor: ${list.single.label}' : 'No distributor is set for this Base Point.',
              style: TextStyle(fontSize: 13.5, color: ok ? AppColors.inkSoft : AppColors.danger),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final form = _form;
    return Scaffold(
      body: RtmCanvas(
        child: SafeArea(
          child: Column(
            children: [
              const _Header('Create Outlet Setup'),
              Expanded(
                child: form == null
                    ? Center(
                        child: _loadError == null
                            ? const LogoLoader()
                            : Padding(padding: const EdgeInsets.all(16), child: HrProblem(text: _loadError!, onRetry: _load)),
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                        children: [
                          _locationSection(),
                          _section(
                            icon: Icons.storefront_rounded,
                            title: 'Outlet',
                            subtitle: 'The shop and its phone number',
                            children: [
                              _text('name', 'Outlet Name *', caps: TextCapitalization.words),
                              _text('nameBn', 'আউটলেটের নাম (বাংলা)'),
                              _text('phone', 'Contact Number *', keyboard: TextInputType.phone, maxLength: 30, hint: '01XXXXXXXXX'),
                              _select('Outlet Category', _input.category, [for (final c in form.categories) (c, c)], (v) => setState(() => _input.category = v)),
                              _select('Business Type', _input.businessType, [for (final b in form.businessTypes) (b, b)], (v) => setState(() => _input.businessType = v)),
                            ],
                          ),
                          _section(
                            icon: Icons.person_outline_rounded,
                            title: 'Owner',
                            subtitle: 'Who runs the outlet',
                            children: [
                              _text('owner', 'Owner Name *', caps: TextCapitalization.words),
                              _text('contact', 'Contact Person *', caps: TextCapitalization.words),
                            ],
                          ),
                          _section(
                            icon: Icons.alt_route_rounded,
                            title: 'Sales area',
                            subtitle: _routeLocked ? "Today's route from SR Calendar Setup" : 'Base Point, then the Route and Market',
                            children: [
                              if (form.basePoints.isEmpty)
                                const Padding(
                                  padding: EdgeInsets.only(bottom: 12),
                                  child: HrProblem(text: 'You are not placed on any Base Point in Sales Setup, so you cannot add outlets yet. Ask the administrator.'),
                                ),
                              _select('Base Point', _basePoint, [for (final b in form.basePoints) (b.id, b.name)], _pickBase, clearable: false, locked: _routeLocked),
                              _select('Route *', _route, [for (final r in form.under(_basePoint)) (r.id, r.name)], (v) {
                                setState(() {
                                  _route = v;
                                  _market = null;
                                });
                                _refreshDistributors();
                              }, hint: 'Pick the Base Point first', locked: _routeLocked),
                              _select('Market', _market, [for (final m in form.under(_route)) (m.id, m.name)], (v) {
                                setState(() => _market = v);
                                _refreshDistributors();
                              }, hint: _route == null ? 'Pick the Route first' : 'No market under this Route'),
                              _distributorLine(),
                              for (final (i, a) in _areas.indexed)
                                Row(
                                  children: [
                                    Icon(i == 0 ? Icons.star_rounded : Icons.place_outlined, size: 18, color: AppColors.accent),
                                    const SizedBox(width: 8),
                                    Expanded(child: Text(a.label, style: const TextStyle(fontSize: 14, color: AppColors.inkSoft))),
                                    IconButton(
                                      tooltip: 'Remove ${a.label}',
                                      onPressed: _saving
                                          ? null
                                          : () {
                                              setState(() => _areas.removeAt(i));
                                              _refreshDistributors();
                                            },
                                      icon: const Icon(Icons.close_rounded, size: 20),
                                    ),
                                  ],
                                ),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: TextButton.icon(
                                    onPressed: _picked == null || _saving ? null : _addArea,
                                    icon: const Icon(Icons.add_rounded, size: 18),
                                    label: Text(_areas.isEmpty ? 'Add this area to the list' : 'Add another area'),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          _section(
                            icon: Icons.home_work_outlined,
                            title: 'Address',
                            subtitle: 'Filled from the location; correct it if needed',
                            children: [
                              _text('address', 'Address', maxLength: 300, lines: 3),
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
                              _select('Thana/Upazila', _input.thanaId, [for (final t in form.thanasOf(_input.districtId)) (t.id, t.name)], (v) => setState(() => _input.thanaId = v), hint: 'Pick the District first'),
                            ],
                          ),
                          _section(
                            icon: Icons.photo_camera_outlined,
                            title: 'Pictures and documents',
                            subtitle: 'A photo of the shop front helps approval',
                            children: [
                              _attachTile(
                                icon: Icons.camera_alt_rounded,
                                title: _picture == null ? 'Take outlet picture' : 'Outlet picture taken',
                                subtitle: _picture == null ? 'Opens the camera' : 'Tap to retake',
                                done: _picture != null,
                                onTap: _takePicture,
                              ),
                              if (_picture != null) _fileLine(_picture!, () => setState(() => _picture = null)),
                              _select('Other Document', _documentType, [for (final t in outletDocumentTypes) (t, t)], (v) => setState(() => _documentType = v)),
                              _attachTile(
                                icon: Icons.upload_file_rounded,
                                title: 'Add document',
                                subtitle: _documentType == null ? 'Choose the kind of document above' : 'PDF or picture, up to 5 MB',
                                onTap: _addDocument,
                              ),
                              for (final (i, f) in _documents.indexed) _fileLine(f, () => setState(() => _documents.removeAt(i))),
                            ],
                          ),
                          _section(
                            icon: Icons.tune_rounded,
                            title: 'More details',
                            subtitle: 'Optional',
                            trailing: IconButton(
                              tooltip: _more ? 'Hide more details' : 'Show more details',
                              onPressed: () => setState(() => _more = !_more),
                              icon: Icon(_more ? Icons.expand_less_rounded : Icons.expand_more_rounded),
                            ),
                            children: [
                              if (!_more)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: InkWell(
                                    onTap: () => setState(() => _more = true),
                                    child: const Text('Partner code, credit limit, trade license, NID, email, date of birth, marital status', style: TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                                  ),
                                )
                              else ...[
                                _text('partner', 'Partner Code', maxLength: 30),
                                _text('limit', 'Credit Limit', keyboard: const TextInputType.numberWithOptions(decimal: true), maxLength: 15),
                                _text('license', 'Trade License', maxLength: 60),
                                _text('nid', 'NID', keyboard: TextInputType.number, maxLength: 17),
                                _text('email', 'Email Address', keyboard: TextInputType.emailAddress),
                                _field(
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
                                      decoration: _decoration('Date of Birth', suffix: const Icon(Icons.calendar_month_rounded, color: AppColors.inkSoft)),
                                      child: Text(_input.dateOfBirth == null ? '' : leaveDate(_input.dateOfBirth!), style: const TextStyle(fontSize: 16, color: AppColors.ink)),
                                    ),
                                  ),
                                ),
                                _select('Marital Status', _input.maritalStatus, [for (final m in maritalStatuses) (m, m)], (v) => setState(() => _input.maritalStatus = v)),
                              ],
                            ],
                          ),
                        ],
                      ),
              ),
              if (form != null && _error != null)
                Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 0), child: HrProblem(text: _error!)),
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
                          ? const SizedBox(width: 22, height: 22, child: LogoLoader(color: Colors.white))
                          : const Text('Save', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Colors.white)),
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
