import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../auth/auth_service.dart';
import '../core/battery.dart';
import '../core/place.dart';
import '../core/theme.dart';
import '../settings/reminders.dart';
import 'day_tracking.dart';
import 'field_day.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';

/// Attendance opened as its own page (from the + button).
class CheckInScreen extends StatelessWidget {
  const CheckInScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => CheckInScreen(auth: auth)));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Attendance')),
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
  FieldDayApi _fieldDay([String? deviceId]) => FieldDayApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name, deviceId: deviceId);
  final _map = MapController();

  FieldDay? _day;
  String? _dayError;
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
    return LogoRefresh(
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          if (widget.header != null) ...[widget.header!, const SizedBox(height: 20)],
          FadeIn(child: _clockRow(day)),
          const SizedBox(height: 18),
          FadeIn(delay: const Duration(milliseconds: 60), child: _mapCard()),
          if (_gps != _Gps.ok && _gps != _Gps.waiting) ...[const SizedBox(height: 12), _gpsProblem()],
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
          FadeIn(delay: const Duration(milliseconds: 110), child: _punchButton(day)),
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
                          decoration: BoxDecoration(color: AppColors.surface.withValues(alpha: 0.94), borderRadius: BorderRadius.circular(20), boxShadow: softShadow),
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
            : Row(key: ValueKey(label), mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 22), const SizedBox(width: 10), Text(label)]),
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
              Icon(icon, size: 15, color: AppColors.inkMuted),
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
    final color = punch.checkIn ? AppColors.accent : AppColors.orange;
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
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
            child: Icon(punch.checkIn ? Icons.login_rounded : Icons.logout_rounded, color: color, size: 21),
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
