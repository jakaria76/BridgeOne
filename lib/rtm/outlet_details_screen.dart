import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/place.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../hr/leave_screen.dart' show HrProblem, leaveDate;
import '../profile/profile_photo.dart' show ProfilePhotos;
import 'outlet_api.dart';
import 'outlet_geofence.dart';
import 'outlet_screen.dart' show OutletMap, openInGoogleMaps;
import '../widgets/animated_logo.dart';
import '../widgets/logo_refresh.dart';

/// Opens a link (a file or a phone number) in another app.
typedef LinkOpener = Future<void> Function(Uri uri);

Future<void> _open(Uri uri) async {
  try {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {}
}

String _approval(String s) => switch (s) {
      'PENDING' => 'Waiting for approval',
      'APPROVED' => 'Approved',
      'REJECTED' => 'Rejected',
      _ => s[0] + s.substring(1).toLowerCase(),
    };

Color _approvalColor(String s) => switch (s) {
      'APPROVED' => AppColors.success,
      'REJECTED' => AppColors.danger,
      'PENDING' => AppColors.warning,
      _ => AppColors.inkMuted,
    };

String _size(int bytes) => bytes >= 1024 * 1024 ? '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB' : '${(bytes / 1024).ceil()} KB';

/// Outlet Details: the outlet's picture, Basic Information, Contact & Location (with its map
/// and the distance from here), Financials & Logistics, its documents and its approval.
class OutletDetailsScreen extends StatefulWidget {
  const OutletDetailsScreen({super.key, required this.auth, required this.outletId, this.locator, this.opener});
  final AuthService auth;
  final String outletId;
  final Locator? locator;
  final LinkOpener? opener;

  static Future<void> open(BuildContext context, AuthService auth, String outletId) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => OutletDetailsScreen(auth: auth, outletId: outletId)));

  @override
  State<OutletDetailsScreen> createState() => _OutletDetailsScreenState();
}

class _OutletDetailsScreenState extends State<OutletDetailsScreen> {
  late final _api = OutletApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name, store: ProfilePhotos.store);
  OutletDetails? _outlet;
  Uint8List? _picture;
  String? _error;
  String? _distance;
  bool _measuring = false;

  LinkOpener get _opener => widget.opener ?? _open;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final o = await _api.details(widget.outletId);
      if (!mounted) return;
      setState(() => _outlet = o);
      if (o.picture case final p?) {
        final bytes = await _api.fileBytes(p);
        if (mounted) setState(() => _picture = bytes);
      }
    } on OutletException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _measure() async {
    final o = _outlet!;
    setState(() => _measuring = true);
    try {
      final at = await (widget.locator ?? () => locateMe(refuseMock: true))();
      final m = metersBetween(o.latitude!, o.longitude!, at.lat, at.lng).round();
      if (mounted) setState(() => _distance = '$m m (±${at.accuracy.round()} m)${m <= orderRadiusM ? ' · order allowed' : ' · go within $orderRadiusM m'}');
    } on LocationException catch (e) {
      if (mounted) setState(() => _distance = e.message);
    } finally {
      if (mounted) setState(() => _measuring = false);
    }
  }

  void _viewPicture() {
    final bytes = _picture;
    if (bytes == null) return;
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: InteractiveViewer(child: Image.memory(bytes, fit: BoxFit.contain)),
      ),
    );
  }

  Widget _row(String label, String? value, {Widget? trailing}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(fontSize: 15.5, color: AppColors.inkMuted)),
          const SizedBox(width: 16),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: trailing ??
                  Text(
                    value == null || value.trim().isEmpty ? 'N/A' : value,
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w500, color: value == null || value.trim().isEmpty ? AppColors.inkMuted : AppColors.ink),
                  ),
            ),
          ),
        ]),
      );

  Widget _link(String text, VoidCallback? onTap) => InkWell(
        onTap: onTap,
        child: Text(text, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w500, color: onTap == null ? AppColors.inkMuted : AppColors.accent)),
      );

  Widget _section(String title, List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Container(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFF9FAFE), Color(0xFFE9EEFA)]),
            border: Border.all(color: Colors.white.withValues(alpha: 0.9)),
            boxShadow: const [BoxShadow(color: Color(0x1A1E1B4B), blurRadius: 10, offset: Offset(0, 4))],
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: AppColors.ink)),
            const Padding(padding: EdgeInsets.only(top: 10, bottom: 4), child: Divider(height: 1, color: AppColors.line)),
            ...children,
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final o = _outlet;
    return Scaffold(
      body: SoftBackground(
        child: SafeArea(
          bottom: false,
          child: Column(children: [
            Container(
              color: Colors.white.withValues(alpha: 0.5),
              padding: const EdgeInsets.all(8),
              child: Row(children: [
                IconButton(tooltip: 'Back', onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink)),
                const SizedBox(width: 12),
                const Expanded(child: Text('Outlet Details', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w500, color: AppColors.ink))),
              ]),
            ),
            Expanded(
              child: o == null
                  ? Center(child: _error == null ? const LogoLoader() : Padding(padding: const EdgeInsets.all(16), child: HrProblem(text: _error!, onRetry: _load)))
                  : LogoRefresh(
                      onRefresh: _load,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(16, 16, 16, 32 + MediaQuery.paddingOf(context).bottom),
                        children: [
                          _header(o),
                          const SizedBox(height: 16),
                          _section('Basic Information', [
                            _row('Category', o.category),
                            _row('Business Type', o.businessType),
                            _row('Trade Licence', o.tradeLicense),
                            _row('Owner', o.ownerName),
                            if (o.partnerCode != null) _row('Partner Code', o.partnerCode),
                            if (o.nid != null) _row('NID', o.nid),
                            if (o.dateOfBirth != null) _row('Date of Birth', leaveDate(o.dateOfBirth!)),
                            if (o.maritalStatus != null) _row('Marital Status', o.maritalStatus),
                          ]),
                          _section('Contact & Location', [
                            _row('Contact Person', o.contactPerson),
                            _row('Contact Number', o.phone, trailing: o.phone == null ? null : _link(o.phone!, () => _opener(Uri(scheme: 'tel', path: o.phone!.replaceAll(RegExp(r'[^0-9+]'), ''))))),
                            if (o.ownerPhone != null) _row('Owner Number', o.ownerPhone),
                            _row('Email', o.email),
                            _row('Latitude', o.latitude?.toStringAsFixed(7)),
                            _row('Longitude', o.longitude?.toStringAsFixed(7)),
                            _row('Map', null, trailing: _link('Open in Maps', o.latitude == null ? null : () => openInGoogleMaps(o.latitude!, o.longitude!))),
                            if (o.latitude != null && o.longitude != null) ...[
                              _row('Distance', null, trailing: _measuring ? const SizedBox(width: 18, height: 18, child: LogoLoader()) : _link(_distance ?? 'Check from here', _measure)),
                              Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: OutletMap(lat: o.latitude!, lng: o.longitude!, height: 170)),
                            ] else
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 6),
                                child: Text('No location saved: set it in Outlet Setup at the outlet before taking orders.', style: TextStyle(fontSize: 13.5, color: AppColors.danger)),
                              ),
                            const Divider(height: 16, color: AppColors.line),
                            const Text('Address', style: TextStyle(fontSize: 15.5, color: AppColors.inkMuted)),
                            const SizedBox(height: 4),
                            Text(
                              [?o.address, ?o.thana, ?o.district, ?o.division].where((s) => s.trim().isNotEmpty).join(', ').ifEmpty ?? 'N/A',
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.ink),
                            ),
                            const SizedBox(height: 8),
                          ]),
                          _section('Financials & Logistics', [
                            _row('Credit Limit', o.creditLimit == null ? null : taka(o.creditLimit!)),
                            _row('Territory', o.areas.firstOrNull?.basePoint),
                            _row('Route', o.areas.firstOrNull?.route),
                            _row('Market', o.areas.firstOrNull?.market),
                            _row('Office', o.office),
                            _row('Distributor', o.distributor),
                            if (o.channel != null) _row('Channel', o.channel),
                            if (o.areas.length > 1) ...[
                              const Divider(height: 16, color: AppColors.line),
                              const Text('Also served in', style: TextStyle(fontSize: 15.5, color: AppColors.inkMuted)),
                              for (final a in o.areas.skip(1)) Padding(padding: const EdgeInsets.only(top: 4), child: Text(a.label, style: const TextStyle(fontSize: 15, color: AppColors.ink))),
                              const SizedBox(height: 8),
                            ],
                          ]),
                          _section('Documents', [
                            if (o.files.isEmpty)
                              const Padding(padding: EdgeInsets.symmetric(vertical: 10), child: Text('No file attached.', style: TextStyle(fontSize: 15, color: AppColors.inkMuted)))
                            else
                              for (final f in o.files)
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: Icon(f.mimeType == 'application/pdf' ? Icons.picture_as_pdf_rounded : Icons.image_rounded, color: AppColors.accent),
                                  title: Text(f.isImage ? 'Outlet picture' : f.name, style: const TextStyle(fontSize: 15, color: AppColors.ink)),
                                  subtitle: Text(_size(f.size)),
                                  trailing: const Icon(Icons.open_in_new_rounded, size: 20),
                                  onTap: _api.store == null ? null : () => _opener(_api.store!.fileUrl(f.key)),
                                ),
                          ]),
                          _section('Approval', [
                            _row('Status', null, trailing: Text(_approval(o.status), style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: _approvalColor(o.status)))),
                            if (o.approvedBy != null) _row(o.status == 'REJECTED' ? 'Rejected by' : 'Approved by', o.approvedBy),
                            _row('Created by', o.createdBy),
                            _row('Created on', leaveDate(o.createdAt.toUtc().add(const Duration(hours: 6)))),
                            if (!o.active) _row('Active', 'No'),
                          ]),
                        ],
                      ),
                    ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _header(OutletDetails o) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFF9FAFE), Color(0xFFE6EBFA)]),
          border: Border.all(color: Colors.white.withValues(alpha: 0.9)),
          boxShadow: const [BoxShadow(color: Color(0x1A1E1B4B), blurRadius: 10, offset: Offset(0, 4))],
        ),
        child: Row(children: [
          GestureDetector(
            onTap: _viewPicture,
            child: Container(
              width: 92,
              height: 92,
              decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white, border: Border.all(color: Colors.white, width: 3), boxShadow: const [BoxShadow(color: Color(0x1A1E1B4B), blurRadius: 8)]),
              clipBehavior: Clip.antiAlias,
              child: _picture != null
                  ? Image.memory(_picture!, fit: BoxFit.cover, semanticLabel: 'Outlet picture')
                  : Icon(o.picture == null ? Icons.storefront_rounded : Icons.image_outlined, size: 40, color: AppColors.inkMuted),
            ),
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(o.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: AppColors.ink)),
              if (o.nameBn != null) Text(o.nameBn!, style: const TextStyle(fontSize: 15.5, color: AppColors.inkSoft)),
              const SizedBox(height: 2),
              Text(o.code, style: const TextStyle(fontSize: 15, color: AppColors.inkMuted)),
            ]),
          ),
        ]),
      );
}

extension on String {
  String? get ifEmpty => isEmpty ? null : this;
}
