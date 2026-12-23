import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../auth/auth_service.dart';
import '../core/place.dart';
import '../core/theme.dart';
import 'leave_form_screen.dart' show HrLabel;
import 'leave_screen.dart' show HrEmpty, HrProblem, leaveDate;
import 'visit_api.dart';
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';
import 'hr_style.dart';
import '../core/app_icons.dart';

DateTime _dhaka(DateTime at) => at.toUtc().add(const Duration(hours: 6));

/// "2:05 PM" in Dhaka time.
String _clock(DateTime at) {
  final d = _dhaka(at);
  return '${d.hour % 12 == 0 ? 12 : d.hour % 12}:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
}

const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// HR › Visit Tracker: the places visited during the working day, by year and day, each with
/// its time and position; "+ Visit" logs one here and now. Saved where the ERP's Employee
/// Tracking reads the day's trail, so managers see the visits on its map.
class VisitTrackerScreen extends StatefulWidget {
  const VisitTrackerScreen({super.key, required this.auth, this.now, this.locator = locateMe});
  final AuthService auth;
  final DateTime? now;
  final Locator locator;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisitTrackerScreen(auth: auth)));

  @override
  State<VisitTrackerScreen> createState() => _VisitTrackerScreenState();
}

class _VisitTrackerScreenState extends State<VisitTrackerScreen> {
  late final _api = VisitApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name, device: widget.auth.thisDevice, now: widget.now);
  late final int _thisYear = _dhaka(widget.now ?? DateTime.now()).year;
  late int _year = _thisYear;
  VisitOverview? _data;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final year = _year;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _api.overview(year: year);
      if (mounted && year == _year) setState(() => _data = data);
    } on VisitException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _step(int by) {
    setState(() {
      _year += by;
      _data = null;
    });
    _load();
  }

  Future<void> _create() async {
    final blocked = _data?.blocked;
    if (blocked != null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(blocked)));
      return;
    }
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => CreateVisitScreen(api: _api, locator: widget.locator)));
    if (saved != true || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Visit logged.')));
    if (_year != _thisYear) {
      setState(() => _year = _thisYear);
    }
    _load();
  }

  void _show(Visit v) {
    showModalBottomSheet<void>(context: context, isScrollControlled: true, builder: (_) => _VisitSheet(visit: v));
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return Scaffold(
      backgroundColor: hrCanvas,
      appBar: AppBar(
        backgroundColor: Colors.white, surfaceTintColor: Colors.transparent, toolbarHeight: 66, titleSpacing: 2, shape: const Border(bottom: BorderSide(color: hrLine)), titleTextStyle: hrTitleStyle,title: const Text('Visit Tracker')),
      floatingActionButton: data != null && data.linked && _year == _thisYear
          ? FloatingActionButton.extended(
              onPressed: _create,
              backgroundColor: data.blocked == null ? AppColors.accent : AppColors.inkMuted,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Visit', style: TextStyle(fontWeight: FontWeight.w600)),
            )
          : null,
      body: SafeArea(
        top: false,
        child: LogoRefresh(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
            children: [
              Row(children: [
                IconButton(tooltip: 'Previous year', onPressed: () => _step(-1), icon: const Icon(Icons.chevron_left_rounded, size: 28)),
                Expanded(
                  child: Text(
                    data == null || data.year != _year ? '$_year' : '$_year · ${data.visits.length} visit${data.visits.length == 1 ? '' : 's'}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink),
                  ),
                ),
                IconButton(tooltip: 'Next year', onPressed: _year < _thisYear ? () => _step(1) : null, icon: const Icon(Icons.chevron_right_rounded, size: 28)),
              ]),
              const SizedBox(height: 4),
              if (_error != null) HrProblem(text: _error!, onRetry: _load),
              if (data != null && !data.linked) const HrProblem(text: "This login isn't linked to an employee in the ERP, so there are no visits to show. Ask HR to link it."),
              if (data != null && data.linked && data.blocked != null && _year == _thisYear) HrProblem(text: data.blocked!),
              if (data == null && _loading) const Padding(padding: EdgeInsets.only(top: 120), child: Center(child: LogoLoader())),
              if (data != null && data.linked && data.visits.isEmpty)
                HrEmpty(
                  icon: Icons.inbox_rounded,
                  title: _year == _thisYear ? 'No visits this year' : 'No visits in $_year',
                  text: 'Visits you log appear here with their time and place',
                ),
              if (data != null) ..._days(data.visits),
            ],
          ),
        ),
      ),
    );
  }

  /// The visits under a heading per day ("Today", "Sunday, 13 Dec 2026").
  List<Widget> _days(List<Visit> visits) {
    final today = _dhaka(widget.now ?? DateTime.now());
    String key(DateTime at) {
      final d = _dhaka(at);
      return '${d.year}-${d.month}-${d.day}';
    }

    final out = <Widget>[];
    String? last;
    for (final (i, v) in visits.indexed) {
      final k = key(v.at);
      if (k != last) {
        last = k;
        final d = _dhaka(v.at);
        final day = DateTime.utc(d.year, d.month, d.day);
        final label = k == key(today.toUtc().subtract(const Duration(hours: 6))) ? 'Today' : '${_weekdays[day.weekday - 1]}, ${leaveDate(day)}';
        out.add(Padding(
          padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
          child: Text(label.toUpperCase(), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, letterSpacing: 0.6, color: AppColors.inkMuted)),
        ));
      }
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: FadeIn(delay: Duration(milliseconds: 30 * (i < 8 ? i : 8)), child: VisitCard(visit: v, onTap: () => _show(v))),
      ));
    }
    return out;
  }
}

/// One visit: time, name, address and reason.
class VisitCard extends StatelessWidget {
  const VisitCard({super.key, required this.visit, this.onTap});
  final Visit visit;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final v = visit;
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Ink(
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), boxShadow: softShadow),
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              width: 44,
              height: 44,
              child: AppIcon(v.outlet == null ? 'Visit Location' : 'Outlet Setup', fallback: v.outlet == null ? Icons.place_rounded : Icons.storefront_rounded, size: 42),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(v.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink))),
                  Text(_clock(v.at), style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.inkSoft)),
                ]),
                if (v.address != null) ...[
                  const SizedBox(height: 3),
                  Text(v.address!, style: const TextStyle(color: AppColors.inkSoft)),
                ],
                if (v.reason != null) ...[
                  const SizedBox(height: 3),
                  Text(v.reason!, style: const TextStyle(color: AppColors.inkMuted, height: 1.35)),
                ],
                const SizedBox(height: 6),
                Text(
                  v.outlet != null ? 'Outlet visit' : (v.located ? 'Visited${v.accuracyM != null ? ' · GPS ±${v.accuracyM} m' : ''}' : 'Visited · no position'),
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: v.located ? AppColors.success : AppColors.warning),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _VisitSheet extends StatelessWidget {
  const _VisitSheet({required this.visit});
  final Visit visit;

  @override
  Widget build(BuildContext context) {
    final v = visit;
    final d = _dhaka(v.at);
    final facts = [
      ('When', '${leaveDate(DateTime.utc(d.year, d.month, d.day))}, ${_clock(v.at)}'),
      if (v.address != null) ('Address', v.address!),
      if (v.reason != null) (v.outlet == null ? 'Reason' : 'Remarks', v.reason!),
      if (v.located) ('Position', '${v.latitude!.toStringAsFixed(5)}, ${v.longitude!.toStringAsFixed(5)}${v.accuracyM != null ? ' (±${v.accuracyM} m)' : ''}'),
    ];
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(v.name, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(height: 14),
            if (v.located)
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: SizedBox(
                  height: 200,
                  child: FlutterMap(
                    options: MapOptions(initialCenter: LatLng(v.latitude!, v.longitude!), initialZoom: 16, interactionOptions: const InteractionOptions(flags: InteractiveFlag.pinchZoom | InteractiveFlag.drag)),
                    children: [
                      TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.marinersgroup.bridge_one'),
                      MarkerLayer(markers: [
                        Marker(point: LatLng(v.latitude!, v.longitude!), width: 40, height: 40, alignment: Alignment.topCenter, child: const Icon(Icons.location_on_rounded, color: AppColors.danger, size: 40)),
                      ]),
                      SimpleAttributionLayer.singleLink(text: '© OpenStreetMap contributors'),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              decoration: BoxDecoration(color: AppColors.canvas, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
              child: Column(children: [
                for (final (i, (label, value)) in facts.indexed) ...[
                  if (i > 0) const Divider(),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      SizedBox(width: 90, child: Text(label, style: const TextStyle(color: AppColors.inkMuted))),
                      Expanded(child: Text(value, style: const TextStyle(fontWeight: FontWeight.w500, color: AppColors.ink))),
                    ]),
                  ),
                ],
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

/// "+ Visit": the place visited, its address (filled from the phone's position) and why.
/// Logged at the phone's position when Create is pressed. Pops with true when saved.
class CreateVisitScreen extends StatefulWidget {
  const CreateVisitScreen({super.key, required this.api, this.locator = locateMe, this.addressOf = placeOf});
  final VisitApi api;
  final Locator locator;
  final Future<String?> Function(double lat, double lng) addressOf;

  @override
  State<CreateVisitScreen> createState() => _CreateVisitScreenState();
}

class _CreateVisitScreenState extends State<CreateVisitScreen> {
  final _name = TextEditingController();
  final _address = TextEditingController();
  final _reason = TextEditingController();
  ({double lat, double lng, double accuracy})? _here;
  String? _locationError;
  bool _locating = false;
  bool _sending = false;
  bool _tried = false;

  /// Whether the employee typed an address, which the phone's suggestion must not overwrite.
  bool _addressTyped = false;

  @override
  void initState() {
    super.initState();
    _findMe();
  }

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _findMe() async {
    setState(() {
      _locating = true;
      _locationError = null;
    });
    try {
      final here = await widget.locator();
      if (!mounted) return;
      setState(() => _here = here);
      final address = await widget.addressOf(here.lat, here.lng);
      if (mounted && address != null && !_addressTyped && _address.text.trim().isEmpty) setState(() => _address.text = address);
    } on LocationException catch (e) {
      if (mounted) setState(() => _locationError = e.message);
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _submit() async {
    setState(() => _tried = true);
    if (_name.text.trim().isEmpty || _address.text.trim().isEmpty || _reason.text.trim().isEmpty) return;
    final here = _here;
    if (here == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(_locationError ?? 'Finding your location… try again in a moment.')));
      if (!_locating) _findMe();
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _sending = true);
    try {
      await widget.api.create(name: _name.text, address: _address.text, reason: _reason.text, latitude: here.lat, longitude: here.lng, accuracy: here.accuracy);
      if (mounted) Navigator.of(context).pop(true);
    } on VisitException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(e.message), backgroundColor: AppColors.danger));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  InputDecoration _field(String hint, String error, TextEditingController c) => InputDecoration(hintText: hint, counterText: '', errorText: _tried && c.text.trim().isEmpty ? error : null);

  @override
  Widget build(BuildContext context) {
    final here = _here;
    final (icon, color, text) = here != null
        ? (Icons.my_location_rounded, AppColors.success, 'Your location is found (±${here.accuracy.round()} m). The visit is logged here, now.')
        : _locationError != null
            ? (Icons.location_off_rounded, AppColors.danger, _locationError!)
            : (Icons.location_searching_rounded, AppColors.accent, 'Finding your location…');
    return Scaffold(
      backgroundColor: hrCanvas,
      appBar: AppBar(
        backgroundColor: Colors.white, surfaceTintColor: Colors.transparent, toolbarHeight: 66, titleSpacing: 2, shape: const Border(bottom: BorderSide(color: hrLine)), titleTextStyle: hrTitleStyle,title: const Text('Create Visit')),
      body: SafeArea(
        top: false,
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
              decoration: BoxDecoration(color: color.withValues(alpha: 0.07), borderRadius: BorderRadius.circular(12), border: Border.all(color: color.withValues(alpha: 0.2))),
              child: Row(children: [
                _locating ? const SizedBox(width: 20, height: 20, child: LogoLoader()) : Icon(icon, color: color, size: 20),
                const SizedBox(width: 10),
                Expanded(child: Text(text, style: TextStyle(color: color, height: 1.35))),
                if (!_locating && here == null) TextButton(onPressed: _findMe, child: const Text('Retry')),
                if (!_locating && here != null) IconButton(tooltip: 'Find my location again', onPressed: _findMe, icon: Icon(Icons.refresh_rounded, color: color)),
              ]),
            ),
            const SizedBox(height: 16),
            const HrLabel('Visit Name'),
            TextField(
              key: const ValueKey('visit-name'),
              controller: _name,
              enabled: !_sending,
              maxLength: 80,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              onChanged: (_) => _tried ? setState(() {}) : null,
              decoration: _field('Enter Visit Name', 'Enter the visit name', _name),
            ),
            const SizedBox(height: 16),
            const HrLabel('Address'),
            TextField(
              key: const ValueKey('visit-address'),
              controller: _address,
              enabled: !_sending,
              maxLength: 120,
              minLines: 1,
              maxLines: 3,
              textCapitalization: TextCapitalization.words,
              onChanged: (_) {
                _addressTyped = true;
                if (_tried) setState(() {});
              },
              decoration: _field('Enter Address', 'Enter the address', _address),
            ),
            const SizedBox(height: 16),
            const HrLabel('Reason'),
            TextField(
              key: const ValueKey('visit-reason'),
              controller: _reason,
              enabled: !_sending,
              maxLength: 90,
              minLines: 3,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => _tried ? setState(() {}) : null,
              decoration: _field('Reason for visit', 'Enter the reason', _reason),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            key: const ValueKey('visit-create'),
            onPressed: _sending ? null : _submit,
            icon: _sending ? const SizedBox(width: 20, height: 20, child: LogoLoader(color: Colors.white)) : const Icon(Icons.send_rounded, size: 20),
            label: const Text('Create'),
          ),
        ),
      ),
    );
  }
}
