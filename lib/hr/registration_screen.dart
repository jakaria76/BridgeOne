import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../auth/auth_service.dart';
import '../core/place.dart';
import '../core/theme.dart';
import 'leave_screen.dart' show HrEmpty, HrProblem, leaveDate, leaveStatusColor;
import 'registration_api.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';

Color _statusColor(String s) => switch (s) {
      'Revoked' || 'Removed' => AppColors.inkMuted,
      _ => leaveStatusColor(s),
    };

Widget _chip(String text, Color color) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
      child: Text(text, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700)),
    );

void _toast(BuildContext context, String text, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), backgroundColor: error ? AppColors.danger : null));
}

/// HR › Location & Device: this phone's registration and the places the employee may give
/// attendance from. Once a phone is approved, the employee signs in, checks in and logs
/// visits only from it; inside an approved place counts as in the area.
class RegistrationScreen extends StatefulWidget {
  const RegistrationScreen({super.key, required this.auth, this.locator = locateMe});
  final AuthService auth;
  final Locator locator;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => RegistrationScreen(auth: auth)));

  @override
  State<RegistrationScreen> createState() => _RegistrationScreenState();
}

class _RegistrationScreenState extends State<RegistrationScreen> {
  RegistrationApi? _api;
  Registrations? _data;
  String? _error;
  bool _loading = true;
  bool _menu = false;
  final _busy = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final phone = await widget.auth.thisDevice();
      if (phone == null) throw RegistrationException("Could not read this phone's ID. Restart the app and try again.");
      final api = _api ??= RegistrationApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name, device: phone);
      final data = await api.overview();
      if (mounted) setState(() => _data = data);
    } on RegistrationException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _run(String key, Future<void> Function() action, String done) async {
    setState(() => _busy.add(key));
    try {
      await action();
      if (!mounted) return;
      _toast(context, done);
      await _load();
    } on RegistrationException catch (e) {
      if (mounted) _toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  Future<void> _registerPhone() async {
    setState(() => _menu = false);
    final api = _api, data = _data;
    if (api == null || data == null) return;
    if (!data.ready) return _toast(context, _error ?? 'Phone registration is not set up in the ERP database yet. Ask your administrator.', error: true);
    final mine = data.thisPhone;
    if (mine != null) return _toast(context, mine.status == 'Approved' ? 'This phone is already registered to you.' : 'This phone is already waiting for approval.');
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Device Registration'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Are you sure you want to register this phone for online attendance? Once approved, you sign in and give attendance only from it.'),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: AppColors.canvas, borderRadius: BorderRadius.circular(12)),
            child: Column(children: [
              _Fact('Device', api.device.name),
              const SizedBox(height: 6),
              _Fact('Device ID', api.device.id),
            ]),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), style: FilledButton.styleFrom(minimumSize: const Size(110, 44)), child: const Text('Register')),
        ],
      ),
    );
    if (sure == true) await _run('phone', api.registerThisPhone, 'Phone registered. It is waiting for approval.');
  }

  Future<void> _addPlace() async {
    setState(() => _menu = false);
    final api = _api, data = _data;
    if (api == null || data == null) return;
    if (!data.ready) return _toast(context, 'Place registration is not set up in the ERP database yet. Ask your administrator.', error: true);
    final added = await Navigator.of(context).push<bool>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => AddPlaceScreen(api: api, locator: widget.locator)));
    if (added == true && mounted) {
      _toast(context, 'Location registered. It is waiting for approval.');
      _load();
    }
  }

  Future<void> _confirm(String title, String text, String action, Future<void> Function() run) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.pop(context, true), style: TextButton.styleFrom(foregroundColor: AppColors.danger), child: Text(action)),
        ],
      ),
    );
    if (sure == true) await run();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    Widget section(String title) => Padding(
          padding: const EdgeInsets.fromLTRB(4, 18, 4, 10),
          child: Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, letterSpacing: 0.8, color: AppColors.inkMuted)),
        );
    final devices = data?.devices ?? const <RegisteredDevice>[];
    final places = data?.places ?? const <RegisteredPlace>[];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Location & Device'),
        actions: [
          if (data?.canApprove == true)
            TextButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => RegistrationApprovalsScreen(api: _api!))).then((_) => _load()),
              icon: const Icon(Icons.verified_user_outlined, size: 20),
              label: const Text('Approvals'),
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: Stack(children: [
        SafeArea(
          top: false,
          child: data == null && _loading
              ? const Center(child: LogoLoader())
              : LogoRefresh(
                  onRefresh: _load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 110),
                    children: [
                      if (_error != null) ...[const SizedBox(height: 8), HrProblem(text: _error!, onRetry: _load)],
                      if (data != null && !data.ready) ...[
                        const SizedBox(height: 8),
                        const HrProblem(text: 'Phone and place registration is not set up in the ERP database yet, so attendance works from any phone for now. Ask your administrator.'),
                      ],
                      if (data != null && data.ready && !data.linked) ...[
                        const SizedBox(height: 8),
                        const HrProblem(text: "This login isn't linked to an employee in the ERP, so there is nothing to register. Ask HR to link it."),
                      ],
                      section('REGISTERED DEVICES'),
                      if (data != null && devices.isEmpty)
                        const Padding(padding: EdgeInsets.only(bottom: 8), child: _Empty(icon: Icons.phone_android_rounded, title: 'No device registered', text: 'Register this phone to punch attendance from it.')),
                      for (final d in devices)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _DeviceCard(
                            device: d,
                            busy: _busy.contains(d.id),
                            onWithdraw: d.status == 'Pending'
                                ? () => _confirm('Withdraw this phone?', '${d.name} will not be registered.', 'Withdraw', () => _run(d.id, () => _api!.withdrawDevice(d.id), 'Registration withdrawn.'))
                                : null,
                          ),
                        ),
                      section('REGISTERED LOCATIONS'),
                      if (data != null && places.isEmpty)
                        const _Empty(icon: Icons.map_outlined, title: 'No location registered', text: 'Add the places you are allowed to punch attendance from.'),
                      for (final p in places)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _PlaceCard(
                            place: p,
                            busy: _busy.contains(p.id),
                            onRemove: () => _confirm(
                              'Remove ${p.name}?',
                              p.status == 'Approved' ? 'You will no longer count as in the area there.' : 'It will not be registered.',
                              'Remove',
                              () => _run(p.id, () => _api!.removePlace(p.id), 'Location removed.'),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
        // The + menu: a scrim with the two actions above the button.
        if (_menu)
          Positioned.fill(
            child: GestureDetector(
              onTap: () => setState(() => _menu = false),
              child: ColoredBox(
                color: AppColors.ink.withValues(alpha: 0.55),
                child: SafeArea(
                  child: Align(
                    alignment: Alignment.bottomRight,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 24, 96),
                      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
                        _MenuAction(label: 'Device Registration', icon: Icons.phone_android_rounded, onTap: _registerPhone),
                        const SizedBox(height: 18),
                        _MenuAction(label: 'Add Location', icon: Icons.map_rounded, onTap: _addPlace),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]),
      floatingActionButton: data != null && data.linked
          ? FloatingActionButton(
              tooltip: _menu ? 'Close' : 'Register',
              onPressed: () => setState(() => _menu = !_menu),
              backgroundColor: AppColors.accent,
              foregroundColor: Colors.white,
              shape: const CircleBorder(),
              child: AnimatedRotation(turns: _menu ? 0.125 : 0, duration: const Duration(milliseconds: 180), child: const Icon(Icons.add_rounded, size: 30)),
            )
          : null,
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.title, required this.text});
  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(color: AppColors.violet.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
            child: Icon(icon, size: 34, color: AppColors.violet),
          ),
          const SizedBox(height: 12),
          Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink)),
          const SizedBox(height: 4),
          Text(text, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.inkMuted, height: 1.35)),
        ]),
      );
}

class _MenuAction extends StatelessWidget {
  const _MenuAction({required this.label, required this.icon, required this.onTap});
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(4)),
            child: Text(label, style: const TextStyle(fontSize: 16, color: AppColors.ink)),
          ),
          const SizedBox(width: 18),
          Container(
            width: 56,
            height: 56,
            decoration: const BoxDecoration(color: AppColors.accentSoft, shape: BoxShape.circle, boxShadow: softShadow),
            child: Icon(icon, color: AppColors.accentStrong),
          ),
        ]),
      );
}

class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(color: AppColors.inkMuted)),
        const SizedBox(width: 12),
        Expanded(child: Text(value, textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w500, color: AppColors.ink))),
      ]);
}

class _DeviceCard extends StatelessWidget {
  const _DeviceCard({required this.device, this.busy = false, this.onWithdraw});
  final RegisteredDevice device;
  final bool busy;
  final VoidCallback? onWithdraw;

  @override
  Widget build(BuildContext context) {
    final d = device;
    final by = d.decidedBy == null ? '' : ' · ${d.status} by ${d.decidedBy}';
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 8, 12),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(18), boxShadow: softShadow),
      child: Row(children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(12)),
          child: Icon(d.platform == 'ios' ? Icons.phone_iphone_rounded : Icons.phone_android_rounded, color: AppColors.accentStrong),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(d.name, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(height: 4),
            Wrap(spacing: 6, runSpacing: 4, children: [_chip(d.status, _statusColor(d.status)), if (d.isThisPhone) _chip('This phone', AppColors.accent)]),
            const SizedBox(height: 4),
            Text('ID ${d.deviceId}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
            Text('Registered ${leaveDate(d.createdAt.toUtc().add(const Duration(hours: 6)))}$by', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
          ]),
        ),
        if (onWithdraw != null)
          busy
              ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 20, height: 20, child: LogoLoader()))
              : TextButton(onPressed: onWithdraw, style: TextButton.styleFrom(foregroundColor: AppColors.danger), child: const Text('Withdraw')),
      ]),
    );
  }
}

class _PlaceCard extends StatelessWidget {
  const _PlaceCard({required this.place, this.busy = false, this.onRemove});
  final RegisteredPlace place;
  final bool busy;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final p = place;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 8, 12),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(18), boxShadow: softShadow),
      child: Row(children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(color: AppColors.violet.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
          child: Icon(p.isHomeOffice ? Icons.home_work_outlined : Icons.place_rounded, color: AppColors.violet),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(p.name, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(height: 4),
            Wrap(spacing: 6, runSpacing: 4, children: [_chip(p.status, _statusColor(p.status)), if (p.isHomeOffice) _chip('Home office', AppColors.violet)]),
            const SizedBox(height: 4),
            Text('Within ${p.radiusM} m of ${p.latitude.toStringAsFixed(5)}° N, ${p.longitude.toStringAsFixed(5)}° E', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
            if (p.decidedBy != null) Text('${p.status} by ${p.decidedBy}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
          ]),
        ),
        if (onRemove != null)
          busy
              ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 20, height: 20, child: LogoLoader()))
              : IconButton(tooltip: 'Remove ${p.name}', onPressed: onRemove, icon: const Icon(Icons.delete_outline_rounded, color: AppColors.inkMuted)),
      ]),
    );
  }
}

/// Add Location: a map with a pin at its centre (drag the map to move it), the place's name,
/// the radius around it, and whether it is the home office address.
class AddPlaceScreen extends StatefulWidget {
  const AddPlaceScreen({super.key, required this.api, this.locator = locateMe, this.addressOf = placeOf});
  final RegistrationApi api;
  final Locator locator;
  final Future<String?> Function(double lat, double lng) addressOf;

  @override
  State<AddPlaceScreen> createState() => _AddPlaceScreenState();
}

class _AddPlaceScreenState extends State<AddPlaceScreen> {
  final _map = MapController();
  final _name = TextEditingController();
  LatLng? _pin;
  int _radius = 100;
  bool _home = false;
  bool _sending = false;
  bool _named = false;
  String? _locationError;

  @override
  void initState() {
    super.initState();
    _findMe();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _findMe() async {
    setState(() => _locationError = null);
    try {
      final here = await widget.locator();
      if (!mounted) return;
      final point = LatLng(here.lat, here.lng);
      final first = _pin == null;
      setState(() => _pin = point);
      if (!first) _map.move(point, 17);
      _suggestName(point);
    } on LocationException catch (e) {
      if (!mounted) return;
      // Without GPS the employee can still pick the place on the map (Dhaka to start with).
      setState(() {
        _locationError = e.message;
        _pin ??= const LatLng(23.78117, 90.40132);
      });
    }
  }

  Future<void> _suggestName(LatLng p) async {
    final address = await widget.addressOf(p.latitude, p.longitude);
    if (mounted && address != null && !_named) setState(() => _name.text = address);
  }

  Future<void> _submit() async {
    final pin = _pin;
    if (pin == null) return;
    if (_name.text.trim().isEmpty) return _toast(context, 'Enter the location name.', error: true);
    FocusScope.of(context).unfocus();
    setState(() => _sending = true);
    try {
      await widget.api.addPlace(name: _name.text, latitude: pin.latitude, longitude: pin.longitude, radiusM: _radius, homeOffice: _home);
      if (mounted) Navigator.of(context).pop(true);
    } on RegistrationException catch (e) {
      if (mounted) _toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pin = _pin;
    const onBlue = TextStyle(color: Colors.white);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
        title: const Text('Add Location'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              key: const ValueKey('place-register'),
              onPressed: _sending || pin == null ? null : _submit,
              style: FilledButton.styleFrom(minimumSize: const Size(96, 40), shape: const StadiumBorder()),
              child: _sending ? const SizedBox(width: 18, height: 18, child: LogoLoader(color: Colors.white)) : const Text('Register'),
            ),
          ),
        ],
      ),
      body: Column(children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          decoration: const BoxDecoration(gradient: LinearGradient(colors: [AppColors.accentStrong, AppColors.violet])),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(
              key: const ValueKey('place-name'),
              controller: _name,
              enabled: !_sending,
              maxLength: 150,
              style: const TextStyle(color: Colors.white, fontSize: 16),
              cursorColor: Colors.white,
              onChanged: (_) => _named = true,
              decoration: InputDecoration(
                labelText: 'Location',
                labelStyle: const TextStyle(color: Colors.white70),
                hintText: 'Name of the place',
                hintStyle: const TextStyle(color: Colors.white54),
                counterText: '',
                filled: false,
                border: const UnderlineInputBorder(borderSide: BorderSide(color: Colors.white70)),
                enabledBorder: const UnderlineInputBorder(borderSide: BorderSide(color: Colors.white70)),
                focusedBorder: const UnderlineInputBorder(borderSide: BorderSide(color: Colors.white, width: 1.6)),
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              pin == null ? 'Finding your location…' : '${pin.latitude.toStringAsFixed(5)}° N   |   ${pin.longitude.toStringAsFixed(5)}° E',
              style: onBlue.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Row(children: [
              SizedBox(
                width: 32,
                child: Checkbox(
                  key: const ValueKey('place-home'),
                  value: _home,
                  onChanged: _sending ? null : (v) => setState(() => _home = v ?? false),
                  side: const BorderSide(color: Colors.white, width: 1.6),
                  checkColor: AppColors.accentStrong,
                  fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : Colors.transparent),
                ),
              ),
              const SizedBox(width: 6),
              const Text('Home Office Address', style: onBlue),
            ]),
            SizedBox(
              height: 40,
              child: ListView(scrollDirection: Axis.horizontal, children: [
                const Center(child: Text('Radius  ', style: onBlue)),
                for (final r in placeRadii)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text('$r m'),
                      selected: _radius == r,
                      showCheckmark: false,
                      onSelected: _sending ? null : (_) => setState(() => _radius = r),
                    ),
                  ),
              ]),
            ),
          ]),
        ),
        if (_locationError != null)
          Container(
            width: double.infinity,
            color: AppColors.warning.withValues(alpha: 0.12),
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(children: [
              Expanded(child: Text('$_locationError Or move the map to the place.', style: const TextStyle(color: AppColors.warning))),
              TextButton(onPressed: _findMe, child: const Text('Retry')),
            ]),
          ),
        Expanded(
          child: pin == null
              ? const Center(child: LogoLoader())
              : Stack(children: [
                  FlutterMap(
                    mapController: _map,
                    options: MapOptions(
                      initialCenter: pin,
                      initialZoom: 17,
                      interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
                      // The pin stays at the centre; moving the map moves the place.
                      onPositionChanged: (camera, hasGesture) {
                        if (hasGesture) setState(() => _pin = camera.center);
                      },
                      onMapEvent: (e) {
                        if (e is MapEventMoveEnd || e is MapEventFlingAnimationEnd) {
                          final p = _pin;
                          if (p != null && !_named) _suggestName(p);
                        }
                      },
                    ),
                    children: [
                      TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.marinersgroup.bridge_one'),
                      CircleLayer(circles: [
                        CircleMarker(point: pin, radius: _radius.toDouble(), useRadiusInMeter: true, color: AppColors.accent.withValues(alpha: 0.14), borderColor: AppColors.accent.withValues(alpha: 0.6), borderStrokeWidth: 1.5),
                      ]),
                      MarkerLayer(markers: [
                        Marker(point: pin, width: 44, height: 44, alignment: Alignment.topCenter, child: const Icon(Icons.location_on_rounded, color: AppColors.danger, size: 44)),
                      ]),
                      SimpleAttributionLayer.singleLink(text: '© OpenStreetMap contributors'),
                    ],
                  ),
                  Positioned(
                    right: 16,
                    bottom: 40,
                    child: FloatingActionButton.small(
                      heroTag: 'place-me',
                      tooltip: 'My location',
                      onPressed: _findMe,
                      backgroundColor: AppColors.surface,
                      foregroundColor: AppColors.accent,
                      child: const Icon(Icons.my_location_rounded),
                    ),
                  ),
                ]),
        ),
      ]),
    );
  }
}

/// For approvers: registrations waiting for a decision, and approved phones to revoke.
class RegistrationApprovalsScreen extends StatefulWidget {
  const RegistrationApprovalsScreen({super.key, required this.api});
  final RegistrationApi api;

  @override
  State<RegistrationApprovalsScreen> createState() => _RegistrationApprovalsScreenState();
}

class _RegistrationApprovalsScreenState extends State<RegistrationApprovalsScreen> {
  List<RegistrationRequest>? _pending;
  List<RegistrationRequest>? _phones;
  String? _error;
  final _busy = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final pending = await widget.api.requests();
      final phones = await widget.api.requests(approvedPhones: true);
      if (mounted) {
        setState(() {
          _pending = pending;
          _phones = phones;
        });
      }
    } on RegistrationException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _act(RegistrationRequest r, Future<void> Function() run, String done) async {
    setState(() => _busy.add(r.id));
    try {
      await run();
      if (!mounted) return;
      _toast(context, done);
      await _load();
    } on RegistrationException catch (e) {
      if (mounted) _toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(r.id));
    }
  }

  Future<void> _revoke(RegistrationRequest r) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Revoke this phone?'),
        content: Text('${r.employee} (${r.employeeCode}) will no longer sign in or give attendance from ${r.title}, and can register a new phone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.pop(context, true), style: TextButton.styleFrom(foregroundColor: AppColors.danger), child: const Text('Revoke')),
        ],
      ),
    );
    if (sure == true) await _act(r, () => widget.api.revoke(r), 'Phone revoked.');
  }

  @override
  Widget build(BuildContext context) {
    final pending = _pending, phones = _phones;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Registration approvals'),
          bottom: TabBar(tabs: [Tab(text: 'Waiting${pending == null || pending.isEmpty ? '' : ' (${pending.length})'}'), const Tab(text: 'Approved phones')]),
        ),
        body: _error != null
            ? ListView(padding: const EdgeInsets.all(16), children: [HrProblem(text: _error!, onRetry: _load)])
            : pending == null || phones == null
                ? const Center(child: LogoLoader())
                : TabBarView(children: [
                    LogoRefresh(
                      onRefresh: _load,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                        children: [
                          if (pending.isEmpty) const HrEmpty(icon: Icons.task_alt_rounded, title: 'Nothing to approve', text: 'Phones and places employees register appear here'),
                          for (final r in pending)
                            _RequestCard(
                              request: r,
                              busy: _busy.contains(r.id),
                              actions: [
                                TextButton(onPressed: () => _act(r, () => widget.api.decide(r, approve: false), 'Rejected.'), style: TextButton.styleFrom(foregroundColor: AppColors.danger), child: const Text('Reject')),
                                const SizedBox(width: 8),
                                FilledButton(onPressed: () => _act(r, () => widget.api.decide(r, approve: true), 'Approved.'), style: FilledButton.styleFrom(minimumSize: const Size(100, 40)), child: const Text('Approve')),
                              ],
                            ),
                        ],
                      ),
                    ),
                    LogoRefresh(
                      onRefresh: _load,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                        children: [
                          if (phones.isEmpty) const HrEmpty(icon: Icons.phone_android_rounded, title: 'No approved phones', text: 'Phones you approve appear here; revoke one when it is lost or changed'),
                          for (final r in phones)
                            _RequestCard(
                              request: r,
                              busy: _busy.contains(r.id),
                              actions: [TextButton(onPressed: () => _revoke(r), style: TextButton.styleFrom(foregroundColor: AppColors.danger), child: const Text('Revoke'))],
                            ),
                        ],
                      ),
                    ),
                  ]),
      ),
    );
  }
}

/// A registered place on the map, with its radius.
class PlaceMap extends StatelessWidget {
  const PlaceMap({super.key, required this.point, required this.radiusM});
  final LatLng point;
  final int radiusM;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          height: 150,
          child: FlutterMap(
            options: MapOptions(initialCenter: point, initialZoom: 16, interactionOptions: const InteractionOptions(flags: InteractiveFlag.pinchZoom | InteractiveFlag.drag)),
            children: [
              TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.marinersgroup.bridge_one'),
              CircleLayer(circles: [CircleMarker(point: point, radius: radiusM.toDouble(), useRadiusInMeter: true, color: AppColors.accent.withValues(alpha: 0.14), borderColor: AppColors.accent, borderStrokeWidth: 1)]),
              MarkerLayer(markers: [Marker(point: point, width: 36, height: 36, alignment: Alignment.topCenter, child: const Icon(Icons.location_on_rounded, color: AppColors.danger, size: 36))]),
            ],
          ),
        ),
      );
}

class _RequestCard extends StatelessWidget {
  const _RequestCard({required this.request, required this.actions, this.busy = false});
  final RegistrationRequest request;
  final List<Widget> actions;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final r = request;
    final point = r.latitude == null || r.longitude == null ? null : LatLng(r.latitude!, r.longitude!);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(18), boxShadow: softShadow),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(r.isDevice ? Icons.phone_android_rounded : Icons.place_rounded, color: r.isDevice ? AppColors.accent : AppColors.violet, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text('${r.employee} (${r.employeeCode})', style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.ink))),
        ]),
        const SizedBox(height: 6),
        Text(r.title, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
        Text('${r.isDevice ? 'Phone' : 'Location'} · ${r.detail}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
        Text('Registered ${leaveDate(r.createdAt.toUtc().add(const Duration(hours: 6)))}', style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
        if (point != null) ...[
          const SizedBox(height: 10),
          PlaceMap(point: point, radiusM: r.radiusM ?? 100),
        ],
        const SizedBox(height: 6),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: busy ? const [Padding(padding: EdgeInsets.all(10), child: SizedBox(width: 20, height: 20, child: LogoLoader()))] : actions),
      ]),
    );
  }
}
