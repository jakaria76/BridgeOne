import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../auth/auth_service.dart';
import '../core/battery.dart';
import '../core/device_rules.dart';
import '../core/place.dart';
import '../core/theme.dart';
import '../hr/registration_screen.dart';
import '../settings/reminders.dart';
import 'day_tracking.dart';
import 'field_day.dart';
import 'sales_area.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import '../hr/hr_style.dart';
import '../core/app_icons.dart';

/// Attendance opened as its own page (from the + button).
class CheckInScreen extends StatelessWidget {
  const CheckInScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => CheckInScreen(auth: auth)));

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: hrCanvas,
        appBar: AppBar(
          backgroundColor: Colors.white, surfaceTintColor: Colors.transparent, toolbarHeight: 66, titleSpacing: 2, shape: const Border(bottom: BorderSide(color: hrLine)), titleTextStyle: hrTitleStyle,title: const Text('Attendance')),
        body: SafeArea(top: false, child: AttendanceView(auth: auth)),
      );
}

/// Where the phone's location stands.
enum _Gps { waiting, ok, serviceOff, denied, deniedForever, noFix, unavailable }

/// Today's attendance: where you are on the map, Check In / Check Out, and today's punches.
/// Punches are written to the ERP database with the rules of the ERP's My Field Day and its SR Attendance Config
/// (GPS accuracy, check-in place and radius, selfie).
class AttendanceView extends StatefulWidget {
  const AttendanceView({super.key, required this.auth, this.header});
  final AuthService auth;

  /// Shown above everything (the tab's menu row); null on its own page.
  final Widget? header;

  @override
  State<AttendanceView> createState() => _AttendanceViewState();
}

class _AttendanceViewState extends State<AttendanceView> {
  FieldDayApi _fieldDay([String? deviceId]) =>
      FieldDayApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name, deviceId: deviceId, places: () => BdPlaces.load(() => rootBundle.loadString(BdPlaces.asset)));
  final _map = MapController();

  FieldDay? _day;
  String? _dayError;

  /// This phone's and the employee's places' registration (null until read, or when unreadable).
  Registration? _reg;

  /// Whether the registration has been read once (or failed): until then the punch slot waits,
  /// so Day In does not flash before the "Register your phone" card replaces it.
  bool _regRead = false;

  /// The sales area from Sales Setup (null until read, or when not assigned there).
  SalesArea? _area;

  /// Whether the sales area has been read once (or failed).
  bool _areaRead = false;

  /// The page shows at once, complete, when today, the registration and the area are read:
  /// until then one loader, so nothing appears and then moves or changes.
  bool get _ready => (_day != null || _dayError != null) && _regRead && _areaRead;
  String? _punchError;
  bool _busy = false;

  Position? _pos;
  _Gps _gps = _Gps.waiting;
  String? _gpsDetail;
  bool _mapReady = false;
  String? _address;
  Position? _addressAt;
  final _places = <String, String>{};

  StreamSubscription<Position>? _sub;
  Timer? _clock;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _load();
    _startGps();
    _clock = Timer.periodic(const Duration(seconds: 15), (_) => setState(() => _now = DateTime.now()));
  }

  @override
  void dispose() {
    _sub?.cancel();
    _clock?.cancel();
    super.dispose();
  }

  // ── Data ──

  Future<void> _load() async {
    unawaited(_loadRegistration());
    unawaited(_loadArea());
    try {
      final day = await _fieldDay().today();
      if (!mounted) return;
      setState(() {
        _day = day;
        _dayError = null;
      });
      _placesFor(day.punches);
      // Background tracking follows the day: on after Day In, off after Day Out.
      unawaited(DayTracking.sync(widget.auth.db, day));
    } on AttendanceException catch (e) {
      if (mounted) setState(() => _dayError = e.message);
    }
  }

  Future<void> _loadRegistration() async {
    try {
      final phone = await widget.auth.thisDevice();
      final reg = await _fieldDay(phone?.id).registration();
      if (mounted) setState(() => _reg = reg);
    } on AttendanceException {
      // Unreadable now: the punch itself still checks the phone.
    } catch (_) {
      // Same: the punch checks again.
    } finally {
      if (mounted && !_regRead) setState(() => _regRead = true);
    }
  }

  /// This phone is not approved, and there is a Day In or Day Out still to give.
  bool _needsPhone(FieldDay? day) => _reg != null && !_reg!.phoneOk && day != null && day.linked && !day.checkedOut;

  Future<void> _loadArea() async {
    try {
      final area = await _fieldDay().area();
      if (mounted) setState(() => _area = area);
    } on AttendanceException {
      // Not shown when it cannot be read.
    } catch (_) {
      // Same.
    } finally {
      if (mounted && !_areaRead) setState(() => _areaRead = true);
    }
  }

  /// Lets the employee widen their area (never below the minimum), then saves it.
  Future<void> _changeRadius() async {
    final area = _area;
    if (area?.minimum == null) return;
    final picked = await showModalBottomSheet<({double? radiusM})>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _RadiusSheet(area: area!),
    );
    if (picked == null || !mounted) return;
    try {
      final next = await _fieldDay().chooseAreaRadius(picked.radiusM);
      if (!mounted) return;
      setState(() => _area = next);
      _showArea();
    } on AttendanceException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  /// The whole sales area on the map.
  void _showArea() {
    final c = _area?.circle;
    if (c == null || !_mapReady) return;
    final dLat = c.radiusM / 111320, dLng = c.radiusM / (111320 * math.cos(c.lat * math.pi / 180));
    _map.fitCamera(CameraFit.bounds(bounds: LatLngBounds(LatLng(c.lat - dLat, c.lng - dLng), LatLng(c.lat + dLat, c.lng + dLng)), padding: const EdgeInsets.all(20)));
  }

  /// HR › Location & Device: register this phone or a place, then back here with the new state.
  Future<void> _openRegistration() async {
    await RegistrationScreen.open(context, widget.auth);
    if (mounted) await _load();
  }

  Future<void> _startGps() async {
    setState(() => _gps = _pos == null ? _Gps.waiting : _Gps.ok);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return _setGps(_Gps.serviceOff);
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.deniedForever) return _setGps(_Gps.deniedForever);
      if (permission == LocationPermission.denied || permission == LocationPermission.unableToDetermine) return _setGps(_Gps.denied);
      await _sub?.cancel();
      _sub = Geolocator.getPositionStream(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 5)).listen(
        _onPosition,
        onError: (Object e) => _setGps(_Gps.unavailable, _reason(e)),
      );
      // A quick first fix: the last known position at once, then a fresh one. The stream
      // keeps it current after that.
      final last = await Geolocator.getLastKnownPosition().catchError((_) => null);
      if (last != null && _pos == null) _onPosition(last);
      try {
        _onPosition(await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 20))));
      } on TimeoutException {
        if (_pos == null) _setGps(_Gps.noFix);
      }
    } on MissingPluginException {
      _setGps(_Gps.unavailable, 'Location was added after the app started. Stop the app and run it again (a hot restart is not enough).');
    } catch (e) {
      _setGps(_Gps.unavailable, _reason(e));
    }
  }

  /// Why the location could not be read, in words someone can act on.
  static String _reason(Object e) => switch (e) {
        LocationServiceDisabledException() => 'Location is turned off on this phone.',
        PermissionDeniedException() => 'Bridge One is not allowed to use your location.',
        MissingPluginException() => 'Location was added after the app started. Stop the app and run it again (a hot restart is not enough).',
        _ => 'Could not read your location ($e).',
      };

  void _setGps(_Gps gps, [String? detail]) {
    if (mounted) {
      setState(() {
        _gps = gps;
        _gpsDetail = detail;
      });
    }
  }

  void _onPosition(Position p) {
    if (!mounted) return;
    final first = _pos == null;
    setState(() {
      _pos = p;
      _gps = _Gps.ok;
    });
    if (first && _mapReady) _map.move(LatLng(p.latitude, p.longitude), 17);
    final last = _addressAt;
    if (last == null || Geolocator.distanceBetween(last.latitude, last.longitude, p.latitude, p.longitude) > 30) {
      _addressAt = p;
      placeOf(p.latitude, p.longitude).then((a) {
        if (mounted && a != null) setState(() => _address = a);
      });
    }
  }

  void _recenter() {
    final p = _pos;
    if (p != null && _mapReady) _map.move(LatLng(p.latitude, p.longitude), 17);
  }


  void _placesFor(List<Punch> punches) {
    for (final p in punches) {
      if (_places.containsKey(p.id) || p.latitude == null || p.longitude == null) continue;
      _places[p.id] = '';
      placeOf(p.latitude!, p.longitude!).then((a) {
        if (mounted && a != null) setState(() => _places[p.id] = a);
      });
    }
  }

  // ── Punch ──

  Future<void> _punch() async {
    final day = _day;
    if (day == null || _busy || !(day.canCheckIn || day.canCheckOut)) return;
    final checkIn = day.canCheckIn;
    if (!checkIn) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Day Out for today?'),
          content: const Text("After Day Out you can't give Day In again today."),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
            FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(110, 44)), onPressed: () => Navigator.pop(dialog, true), child: const Text('Day Out')),
          ],
        ),
      );
      if (yes != true) return;
    }

    setState(() {
      _busy = true;
      _punchError = null;
    });
    try {
      // Selfies live in the ERP's file storage, which the app cannot reach: say so before the camera opens.
      if (day.needsSelfie) throw AttendanceException(FieldDayApi.selfieUnavailable);
      // A fresh, precise fix for the punch itself.
      final p = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 25)));
      if (p.isMocked) throw AttendanceException('Your phone is using a fake (mock) location. Turn it off and try again.');
      final next = await _fieldDay((await widget.auth.thisDevice())?.id).punch(checkIn: checkIn, latitude: p.latitude, longitude: p.longitude, accuracy: p.accuracy);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() => _day = next);
      _onPosition(p);
      _placesFor(next.punches);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${checkIn ? 'Day In' : 'Day Out'} at ${_time(DateTime.now())}.')));
      final tracking = await DayTracking.sync(widget.auth.db, next);
      if (checkIn) unawaited(_afterDayIn(tracking));
    } on AttendanceException catch (e) {
      _fail(e.message);
    } on TimeoutException {
      _fail('Could not get your location in time. Move to open sky and try again.');
    } on LocationServiceDisabledException {
      _setGps(_Gps.serviceOff);
      _fail('Location is turned off. Turn it on and try again.');
    } on PermissionDeniedException {
      _setGps(_Gps.denied);
      _fail('Bridge One needs your location to record attendance.');
    } catch (_) {
      _fail('Could not record your attendance. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// After Day In: what tracking needs from the phone. Without location it cannot run; the
  /// "Tracking on" notification needs notifications (Android 13 and later); and phones that
  /// save battery hard stop it unless the app is left out of battery optimization.
  Future<void> _afterDayIn(TrackingState tracking) async {
    if (!mounted) return;
    if (tracking == TrackingState.noPermission) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 8),
          content: const Text('Allow location for Bridge One, so your day is tracked until Day Out.'),
          action: SnackBarAction(label: 'Settings', onPressed: () => unawaited(Geolocator.openAppSettings())),
        ),
      );
      return;
    }
    if (tracking != TrackingState.on) return;
    if (Reminders.supported && !await Reminders.instance.allowed()) await Reminders.instance.allow();
    if (!mounted || await BatteryOptimization.ignoring()) return;
    if (!mounted) return;
    final allow = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        icon: const Icon(Icons.battery_saver_rounded, color: AppColors.accent, size: 32),
        title: const Text('Keep tracking on'),
        content: const Text('Your location is saved until Day Out. This phone may stop that to save battery. Let Bridge One run in the background?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Not now')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Allow')),
        ],
      ),
    );
    if (allow == true) await BatteryOptimization.request();
  }

  void _fail(String message) {
    if (!mounted) return;
    HapticFeedback.heavyImpact();
    setState(() => _punchError = message);
  }

  Future<void> _refresh() async {
    await Future.wait([_load(), if (_gps != _Gps.ok) _startGps()]);
  }

  // ── UI ──

  @override
  Widget build(BuildContext context) {
    final day = _day;
    if (!_ready) {
      return ListView(
        key: const Key('attendance-loading'),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          if (widget.header != null) widget.header!,
          SizedBox(height: MediaQuery.sizeOf(context).height * 0.6, child: const Center(child: LogoLoader())),
        ],
      );
    }
    return LogoRefresh(
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          if (widget.header != null) ...[widget.header!, const SizedBox(height: 20)],
          FadeIn(child: _clockRow(day)),
          // Always on top: whether this phone and a place are registered.
          if (_reg case final reg? when reg.required && day?.linked != false) ...[const SizedBox(height: 14), _RegistrationStrip(reg: reg, onTap: _openRegistration)],
          // Day In only from a registered phone: until then, the way to register it, first of all.
          if (_needsPhone(day)) ...[const SizedBox(height: 12), FadeIn(child: _RegisterPhoneCard(reg: _reg!, onTap: _openRegistration))],
          const SizedBox(height: 18),
          FadeIn(delay: const Duration(milliseconds: 60), child: _mapCard()),
          if (_gps != _Gps.ok && _gps != _Gps.waiting) ...[const SizedBox(height: 12), _gpsProblem()],
          if (_area case final area?) ...[const SizedBox(height: 12), _AreaCard(area: area, here: _pos, onShow: _mapReady && area.circle != null ? _showArea : null, onChange: area.minimum != null ? _changeRadius : null)],
          if (_dayError != null) ...[const SizedBox(height: 12), _Notice(text: _dayError!, actionLabel: 'Retry', onAction: _load)],
          if (day != null && !day.linked) ...[
            const SizedBox(height: 12),
            const _Notice(text: "This login isn't linked to an employee in the ERP, so attendance can't be recorded. Ask your administrator.", info: true),
          ],
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: _punchError == null ? const SizedBox(width: double.infinity) : Padding(padding: const EdgeInsets.only(top: 12), child: _Notice(text: _punchError!)),
          ),
          const SizedBox(height: 16),
          FadeIn(
            delay: const Duration(milliseconds: 110),
            // Day In only from a registered phone: until then, the way to register it.
            child: _needsPhone(day) ? const _WaitsForPhone() : _punchButton(day),
          ),
          if (day?.rules != null) ...[const SizedBox(height: 14), _rules(day!.rules!, day)],
          const SizedBox(height: 28),
          const Text("TODAY'S PUNCHES", style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 0.8, color: AppColors.inkMuted)),
          const SizedBox(height: 10),
          if (day == null && _dayError == null)
            const Padding(padding: EdgeInsets.all(24), child: Center(child: LogoLoader()))
          else if (day == null || day.punches.isEmpty)
            const _EmptyPunches()
          else
            for (final (i, p) in day.punches.indexed) FadeIn(delay: Duration(milliseconds: 40 * i), child: _PunchTile(punch: p, place: _places[p.id])),
        ],
      ),
    );
  }

  Widget _clockRow(FieldDay? day) {
    final checkedInAt = day?.punches.where((p) => p.checkIn).firstOrNull?.at;
    final (String? label, Color color) = day == null || !day.linked
        ? (null, AppColors.inkMuted)
        : day.checkedOut
            ? ('Day complete', AppColors.success)
            : day.checkedIn
                ? (checkedInAt == null ? 'Day In given' : 'In since ${_time(checkedInAt)}', AppColors.accent)
                : ('No Day In yet', AppColors.orange);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_time(_now), style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w700, letterSpacing: -0.8, color: AppColors.ink, height: 1.1)),
              const SizedBox(height: 4),
              Text(_longDate(_now), style: const TextStyle(fontSize: 15, color: AppColors.inkMuted)),
            ],
          ),
        ),
        if (label != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                const SizedBox(width: 7),
                Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color)),
              ],
            ),
          ),
      ],
    );
  }

  Widget _mapCard() {
    final p = _pos;
    final here = p == null ? null : LatLng(p.latitude, p.longitude);
    return Container(
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(20), boxShadow: softShadow),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 250,
            child: here == null
                ? Container(
                    color: AppColors.control,
                    alignment: Alignment.center,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_gps == _Gps.waiting) const SizedBox(width: 26, height: 26, child: LogoLoader()) else const Icon(Icons.location_off_outlined, size: 34, color: AppColors.inkMuted),
                        const SizedBox(height: 12),
                        Text(_gps == _Gps.waiting ? 'Finding your location…' : 'Location not available', style: const TextStyle(color: AppColors.inkMuted)),
                      ],
                    ),
                  )
                : Stack(
                    children: [
                      FlutterMap(
                        mapController: _map,
                        options: MapOptions(
                          initialCenter: here,
                          initialZoom: 17,
                          onMapReady: () => _mapReady = true,
                          interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
                        ),
                        children: [
                          TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.marinersgroup.bridge_one'),
                          CircleLayer(circles: [
                            if (_area?.circle case final c?)
                              CircleMarker(point: LatLng(c.lat, c.lng), radius: c.radiusM, useRadiusInMeter: true, color: AppColors.success.withValues(alpha: 0.07), borderColor: AppColors.success.withValues(alpha: 0.7), borderStrokeWidth: 2),
                            CircleMarker(point: here, radius: p!.accuracy, useRadiusInMeter: true, color: AppColors.accent.withValues(alpha: 0.12), borderColor: AppColors.accent.withValues(alpha: 0.4), borderStrokeWidth: 1),
                          ]),
                          MarkerLayer(markers: [Marker(point: here, width: 24, height: 24, child: const _YouDot())]),
                          SimpleAttributionLayer.singleLink(text: '© OpenStreetMap contributors'),
                        ],
                      ),
                      Positioned(
                        top: 10,
                        right: 10,
                        child: IconButton.filled(
                          tooltip: 'Show my location',
                          onPressed: _recenter,
                          style: IconButton.styleFrom(backgroundColor: AppColors.surface, foregroundColor: AppColors.accent, minimumSize: const Size(44, 44), elevation: 2),
                          icon: const Icon(Icons.my_location_rounded),
                        ),
                      ),
                      Positioned(
                        top: 14,
                        left: 12,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(20), boxShadow: softShadow),
                          child: Text('GPS ± ${p.accuracy.round()} m', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.inkSoft)),
                        ),
                      ),
                    ],
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 13, 16, 14),
            child: Row(
              children: [
                const Icon(Icons.place_outlined, color: AppColors.accent, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _address ?? (p == null ? 'Waiting for GPS' : '${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)}'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14.5, color: AppColors.inkSoft, height: 1.3),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _gpsProblem() {
    final (text, action, onAction) = switch (_gps) {
      _Gps.serviceOff => ('Location is turned off on this phone.', 'Turn on', () async {
          await Geolocator.openLocationSettings();
          _startGps();
        }),
      _Gps.denied => ('Bridge One needs your location to record attendance.', 'Allow', _startGps),
      _Gps.deniedForever => ('Location is blocked for Bridge One. Allow it in the app settings.', 'Settings', () async {
          await Geolocator.openAppSettings();
          _startGps();
        }),
      _Gps.noFix => (
          'No GPS signal yet. Go near a window or outside and try again. On an emulator, set a location in Extended controls › Location.',
          'Try again',
          _startGps,
        ),
      _ => (_gpsDetail ?? 'Could not read your location.', 'Try again', _startGps),
    };
    return _Notice(text: text, actionLabel: action, onAction: onAction);
  }

  Widget _punchButton(FieldDay? day) {
    final done = day != null && day.linked && day.checkedOut;
    final checkOut = day != null && day.canCheckOut;
    final enabled = day != null && (day.canCheckIn || day.canCheckOut) && _pos != null && !_busy;
    final color = checkOut ? AppColors.orange : AppColors.accent;
    final label = done ? 'Day complete' : (checkOut ? 'Day Out' : 'Day In');
    final icon = done ? Icons.task_alt_rounded : (checkOut ? Icons.logout_rounded : Icons.login_rounded);
    if (day != null && !day.linked) return const SizedBox.shrink();
    return FilledButton(
      onPressed: enabled ? _punch : null,
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(58),
        backgroundColor: color,
        disabledBackgroundColor: done ? AppColors.success.withValues(alpha: 0.12) : AppColors.control,
        disabledForegroundColor: done ? AppColors.success : AppColors.inkMuted,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
      ),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        child: _busy
            ? const SizedBox(key: ValueKey('busy'), width: 24, height: 24, child: LogoLoader(color: Colors.white))
            : Row(key: ValueKey(label), mainAxisSize: MainAxisSize.min, children: [
                done
                    ? Icon(icon, size: 22)
                    : Container(
                        width: 34,
                        height: 34,
                        padding: const EdgeInsets.all(4),
                        decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                        child: AppIcon(label, fallback: icon, size: 26),
                      ),
                const SizedBox(width: 10),
                Text(label),
              ]),
      ),
    );
  }

  Widget _rules(CheckInRules r, FieldDay day) {
    final chips = <(IconData, String)>[
      if (r.inTime != null && r.outTime != null) (Icons.schedule_rounded, 'In ${_clock12(r.inTime!)} · Out ${_clock12(r.outTime!)}'),
      if (r.checkInPlace == 'FIXED_POINT' && r.radiusM != null) (Icons.radar_rounded, 'Within ${r.radiusM} m of the Day In point'),
      if (r.checkInPlace == 'NEAR_OUTLET' && r.radiusM != null) (Icons.storefront_outlined, 'Within ${r.radiusM} m of an outlet'),
      if (r.maxAccuracyM != null) (Icons.gps_fixed_rounded, 'GPS within ${r.maxAccuracyM} m'),
      if (day.needsSelfie) (Icons.photo_camera_front_outlined, 'Selfie needed'),
    ];
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (icon, text) in chips)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(20), border: Border.all(color: AppColors.line)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (text == 'Selfie needed') const AppIcon('Selfie', fallback: Icons.photo_camera_front_outlined, size: 18) else Icon(icon, size: 15, color: AppColors.inkMuted),
              const SizedBox(width: 6),
              Flexible(child: Text(text, style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft, fontWeight: FontWeight.w500))),
            ]),
          ),
      ],
    );
  }
}

/// "You are here": a blue dot with a white ring.
class _YouDot extends StatelessWidget {
  const _YouDot();

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: AppColors.accent,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 3),
          boxShadow: [BoxShadow(color: AppColors.accent.withValues(alpha: 0.4), blurRadius: 10)],
        ),
      );
}

class _PunchTile extends StatelessWidget {
  const _PunchTile({required this.punch, required this.place});
  final Punch punch;
  final String? place;

  @override
  Widget build(BuildContext context) {
    final where = place != null && place!.isNotEmpty
        ? place!
        : punch.latitude != null
            ? '${punch.latitude!.toStringAsFixed(5)}, ${punch.longitude!.toStringAsFixed(5)}'
            : 'No location';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(16), boxShadow: softShadow),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 42,
            height: 42,
            child: AppIcon(punch.checkIn ? 'Day In' : 'Day Out', fallback: punch.checkIn ? Icons.login_rounded : Icons.logout_rounded, size: 40),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(punch.checkIn ? 'Day In' : 'Day Out', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink))),
                    Text(_time(punch.at), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink)),
                  ],
                ),
                const SizedBox(height: 3),
                Text(where, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted, height: 1.3)),
                if (punch.outOfArea || punch.distanceM != null) ...[
                  const SizedBox(height: 6),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    if (punch.outOfArea) const _Tag(text: 'Out of area', color: AppColors.danger),
                    if (punch.distanceM != null) _Tag(text: '${punch.distanceM} m from the place', color: AppColors.inkMuted),
                  ]),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
        child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color)),
      );
}

class _EmptyPunches extends StatelessWidget {
  const _EmptyPunches();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
        decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.line)),
        child: Column(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(16)),
              child: const Icon(Icons.inbox_outlined, color: AppColors.accent, size: 28),
            ),
            const SizedBox(height: 14),
            const Text('No punches yet', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink)),
            const SizedBox(height: 6),
            const Text('Each Day In and Day Out you give is listed here with its time and place.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.inkMuted, height: 1.4)),
          ],
        ),
      );
}

/// A problem or a note, with an optional action.
/// Phone and location registration, side by side; a tap opens Location & Device.
class _RegistrationStrip extends StatelessWidget {
  const _RegistrationStrip({required this.reg, required this.onTap});
  final Registration reg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (phoneText, phoneColor) = switch (reg.phone) {
      PhoneState.approved || PhoneState.notRequired => ('Registered', AppColors.success),
      PhoneState.pending => ('Waiting for approval', AppColors.orange),
      PhoneState.otherPhone => ('Another phone', AppColors.danger),
      PhoneState.none => ('Not registered', AppColors.danger),
    };
    final (placeText, placeColor) = reg.placesApproved > 0
        ? (reg.placesApproved == 1 ? 'Registered' : 'Registered (${reg.placesApproved})', AppColors.success)
        : reg.placesPending > 0
            ? ('Waiting for approval', AppColors.orange)
            : ('Not added', AppColors.inkMuted);
    return Row(
      children: [
        Expanded(child: _RegistrationChip(key: const Key('phone-status'), icon: Icons.smartphone_rounded, title: 'Phone', text: phoneText, color: phoneColor, onTap: onTap)),
        const SizedBox(width: 10),
        Expanded(child: _RegistrationChip(key: const Key('place-status'), icon: Icons.place_rounded, title: 'Location', text: placeText, color: placeColor, onTap: onTap)),
      ],
    );
  }
}

class _RegistrationChip extends StatelessWidget {
  const _RegistrationChip({super.key, required this.icon, required this.title, required this.text, required this.color, required this.onTap});
  final IconData icon;
  final String title, text;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ok = color == AppColors.success;
    return Semantics(
      button: true,
      label: '$title: $text',
      child: Material(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: color.withValues(alpha: 0.25))),
            child: ExcludeSemantics(
              child: Row(
                children: [
                  Icon(icon, size: 20, color: color),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(title, style: const TextStyle(fontSize: 12, color: AppColors.inkMuted, height: 1.2)),
                        Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: color, height: 1.25)),
                      ],
                    ),
                  ),
                  Icon(ok ? Icons.check_circle_rounded : Icons.chevron_right_rounded, size: 18, color: color),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// In place of Day In while this phone is not approved: what to do, and the way there.
class _RegisterPhoneCard extends StatelessWidget {
  const _RegisterPhoneCard({required this.reg, required this.onTap});
  final Registration reg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final other = reg.otherPhoneName ?? 'another phone';
    final (title, text, button, color) = switch (reg.phone) {
      PhoneState.pending => ('Waiting for approval', 'This phone is registered and waiting for your approver. You can give Day In once it is approved.', 'View registration', AppColors.orange),
      PhoneState.otherPhone => (
          'Registered to another phone',
          reg.otherPhoneApproved ? 'Your attendance is registered to $other. Give Day In from that phone, or ask your approver to revoke it and register this one.' : '$other is waiting for approval for you. Ask your approver to reject it, then register this phone.',
          'Open registration',
          AppColors.danger,
        ),
      _ => ('Register your phone', 'Day In can only be given from your registered phone. Register this phone; once your approver approves it, you can give Day In here.', 'Register phone', AppColors.accent),
    };
    return Container(
      key: const Key('register-phone'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: color.withValues(alpha: 0.3)), boxShadow: softShadow),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
                child: Icon(reg.phone == PhoneState.pending ? Icons.hourglass_top_rounded : Icons.phonelink_lock_rounded, color: color, size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink))),
            ],
          ),
          const SizedBox(height: 10),
          Text(text, style: const TextStyle(fontSize: 14, color: AppColors.inkSoft, height: 1.4)),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: onTap,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              backgroundColor: color,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            icon: Icon(reg.phone == PhoneState.none ? Icons.app_registration_rounded : Icons.open_in_new_rounded),
            label: Text(button),
          ),
        ],
      ),
    );
  }
}

/// Where the Day In button goes while the phone is not approved.
class _WaitsForPhone extends StatelessWidget {
  const _WaitsForPhone();

  @override
  Widget build(BuildContext context) => Container(
        key: const Key('day-in-waits'),
        constraints: const BoxConstraints(minHeight: 58),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(color: AppColors.control, borderRadius: BorderRadius.circular(16)),
        child: const Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.lock_outline_rounded, size: 20, color: AppColors.inkMuted),
          SizedBox(width: 8),
          Flexible(child: Text('Day In opens once your phone is approved', textAlign: TextAlign.center, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.inkMuted))),
        ]),
      );
}

/// The sales area from Sales Setup: what is assigned, the circle covering it, and whether
/// the phone is inside it now.
class _AreaCard extends StatelessWidget {
  const _AreaCard({required this.area, required this.here, required this.onShow, required this.onChange});
  final SalesArea area;
  final Position? here;
  final VoidCallback? onShow;

  /// Opens the radius choice; null when the area is not on the map.
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    final c = area.circle;
    final p = here;
    final beyond = c == null || p == null ? null : c.distanceTo(p.latitude, p.longitude) - c.radiusM;
    final (String? status, Color color) = beyond == null
        ? (null, AppColors.inkMuted)
        : beyond <= 0
            ? ('Inside', AppColors.success)
            : ('${SalesArea.size(beyond)} outside', AppColors.orange);
    final small = TextButton.styleFrom(minimumSize: const Size(44, 40), padding: const EdgeInsets.symmetric(horizontal: 10), visualDensity: VisualDensity.compact);
    return Container(
      key: const Key('sales-area'),
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(18), boxShadow: softShadow),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.map_outlined, size: 20, color: AppColors.success),
              const SizedBox(width: 8),
              const Expanded(child: Text('YOUR SALES AREA', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 0.8, color: AppColors.inkMuted))),
              if (status != null)
                Semantics(
                  label: beyond! <= 0 ? 'You are inside your area' : 'You are ${SalesArea.size(beyond)} outside your area',
                  child: ExcludeSemantics(
                    child: Container(
                      key: const Key('area-status'),
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(beyond <= 0 ? Icons.check_circle_rounded : Icons.error_outline_rounded, size: 15, color: color),
                        const SizedBox(width: 5),
                        Text(status, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color)),
                      ]),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          for (final a in area.assigned)
            Text.rich(
              TextSpan(children: [
                TextSpan(text: a.contains(': ') ? a.substring(a.indexOf(': ') + 2) : a, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink)),
                if (a.contains(': ')) TextSpan(text: '  ${a.substring(0, a.indexOf(': '))}', style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
              ]),
            ),
          const SizedBox(height: 4),
          Text(
            c == null
                ? 'Its places are not on the map yet.'
                : '${SalesArea.size(c.radiusM)} around ${area.centre}${area.widened ? ' · widened from ${SalesArea.size(area.minimum!.radiusM)}' : ''}',
            key: const Key('area-radius'),
            style: const TextStyle(fontSize: 14, color: AppColors.inkSoft, height: 1.35),
          ),
          if (onShow != null || onChange != null) ...[
            const SizedBox(height: 4),
            Row(children: [
              if (onShow != null) TextButton.icon(onPressed: onShow, style: small, icon: const Icon(Icons.zoom_out_map_rounded, size: 18), label: const Text('Show on map')),
              if (onChange != null)
                TextButton.icon(
                  key: const Key('change-radius'),
                  onPressed: onChange,
                  style: small,
                  icon: const Icon(Icons.open_in_full_rounded, size: 18),
                  label: Text(area.widened ? 'Change radius' : 'Widen radius'),
                ),
            ]),
          ],
        ],
      ),
    );
  }
}

/// Picks one of three radii: the area's minimum, 2 km more or 4 km more. Pops with the radius,
/// or with null for the minimum.
class _RadiusSheet extends StatefulWidget {
  const _RadiusSheet({required this.area});
  final SalesArea area;

  @override
  State<_RadiusSheet> createState() => _RadiusSheetState();
}

class _RadiusSheetState extends State<_RadiusSheet> {
  late final List<double> _options = widget.area.options;
  late double _value = widget.area.circle!.radiusM;

  @override
  Widget build(BuildContext context) {
    final min = _options.first;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Your area radius', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(height: 6),
            Text(
              'At least ${SalesArea.size(min)}, so it covers every place under you. You can add 2 km or 4 km to it.',
              style: const TextStyle(fontSize: 14, color: AppColors.inkSoft, height: 1.4),
            ),
            const SizedBox(height: 14),
            for (final (i, option) in _options.indexed) ...[
              _RadiusOption(
                key: Key('radius-$i'),
                title: SalesArea.size(option),
                subtitle: i == 0 ? 'Minimum: just covers your area' : '+${i * 2} km beyond the minimum',
                selected: (_value - option).abs() < 1,
                onTap: () => setState(() => _value = option),
              ),
              const SizedBox(height: 8),
            ],
            const SizedBox(height: 10),
            FilledButton(
              onPressed: () => Navigator.pop(context, (radiusM: _value <= min ? null : _value)),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), backgroundColor: AppColors.success, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}

/// One radius to choose, with a check when chosen.
class _RadiusOption extends StatelessWidget {
  const _RadiusOption({super.key, required this.title, required this.subtitle, required this.selected, required this.onTap});
  final String title, subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppColors.success : AppColors.line;
    return Semantics(
      selected: selected,
      button: true,
      label: '$title, $subtitle',
      child: Material(
        color: selected ? AppColors.success.withValues(alpha: 0.08) : AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            constraints: const BoxConstraints(minHeight: 60),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: color, width: selected ? 2 : 1)),
            child: ExcludeSemantics(
              child: Row(
                children: [
                  Icon(selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: selected ? AppColors.success : AppColors.inkMuted),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink)),
                        Text(subtitle, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, this.actionLabel, this.onAction, this.info = false});
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool info;

  @override
  Widget build(BuildContext context) {
    final color = info ? AppColors.accent : AppColors.danger;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(12), border: Border.all(color: color.withValues(alpha: 0.18))),
      child: Row(
        children: [
          Icon(info ? Icons.info_outline : Icons.error_outline, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(color: color, height: 1.35))),
          if (actionLabel != null) TextButton(onPressed: onAction, style: TextButton.styleFrom(minimumSize: const Size(44, 44)), child: Text(actionLabel!)),
        ],
      ),
    );
  }
}

const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

String _longDate(DateTime t) => '${_days[t.weekday - 1]}, ${t.day} ${_months[t.month - 1]}';

String _time(DateTime t) {
  final hour = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$hour:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
}

/// "09:00" → "9:00 AM".
String _clock12(String hhmm) {
  final h = int.tryParse(hhmm.split(':').first) ?? 0;
  final m = int.tryParse(hhmm.split(':').last) ?? 0;
  return _time(DateTime(2000, 1, 1, h, m));
}
