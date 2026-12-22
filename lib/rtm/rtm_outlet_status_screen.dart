import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../auth/auth_service.dart';
import '../core/money.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import 'outlet_details_screen.dart' show LinkOpener, OutletDetailsScreen;
import 'rtm_dashboard_api.dart' show RtmOutlet;

Future<void> _launch(Uri uri) async {
  try {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {}
}

/// RTM Dashboard › Outlet Visit › Visited, Pending, Order or No Order: today's outlets of that
/// status on their own page, searchable; each opens its details, and Call rings its phone.
class RtmOutletStatusScreen extends StatefulWidget {
  const RtmOutletStatusScreen({super.key, required this.auth, required this.title, required this.color, required this.icon, required this.outlets, this.opener});
  final AuthService auth;

  /// Visited, Pending, Order or No Order.
  final String title;
  final Color color;
  final IconData icon;
  final List<RtmOutlet> outlets;

  /// Tests give their own.
  final LinkOpener? opener;

  static Future<void> open(BuildContext context, AuthService auth, {required String title, required Color color, required IconData icon, required List<RtmOutlet> outlets}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => RtmOutletStatusScreen(auth: auth, title: title, color: color, icon: icon, outlets: outlets)));

  @override
  State<RtmOutletStatusScreen> createState() => _RtmOutletStatusScreenState();
}

class _RtmOutletStatusScreenState extends State<RtmOutletStatusScreen> {
  var _term = '';

  @override
  Widget build(BuildContext context) {
    final t = _term.toLowerCase();
    final shown = [
      for (final o in widget.outlets)
        if (t.isEmpty || o.name.toLowerCase().contains(t) || (o.code ?? '').toLowerCase().contains(t) || (o.place ?? '').toLowerCase().contains(t) || (o.phone ?? '').contains(t)) o,
    ];
    final value = widget.outlets.fold(0.0, (s, o) => s + o.value);
    final color = widget.color;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 16, 0),
                child: Row(children: [
                  IconButton(onPressed: () => Navigator.maybePop(context), icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink)),
                  const SizedBox(width: 4),
                  Expanded(child: Text('${widget.title} Outlets', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: AppColors.ink))),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: Container(
                  key: const Key('status-summary'),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(20)),
                  child: Row(children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(14)),
                      child: Icon(widget.icon, color: Colors.white),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${widget.outlets.length}', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: Colors.white)),
                        Text("${widget.title} today", style: const TextStyle(fontSize: 14, color: Colors.white70)),
                      ]),
                    ),
                    if (value > 0)
                      Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        const Text('Order Value', style: TextStyle(fontSize: 12.5, color: Colors.white70)),
                        Text(taka(value), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.white)),
                      ]),
                  ]),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                child: TextField(
                  key: const Key('status-search'),
                  onChanged: (v) => setState(() => _term = v.trim()),
                  decoration: InputDecoration(
                    hintText: 'Search outlet, code, place or phone',
                    prefixIcon: const Icon(Icons.search_rounded),
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.85),
                    contentPadding: const EdgeInsets.symmetric(vertical: 14),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
                  ),
                ),
              ),
              Expanded(
                child: shown.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(32),
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            Icon(widget.icon, size: 48, color: color.withValues(alpha: 0.5)),
                            const SizedBox(height: 10),
                            Text(widget.outlets.isEmpty ? 'No ${widget.title.toLowerCase()} outlet today.' : 'No outlet matches the search.',
                                textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, color: AppColors.inkSoft)),
                          ]),
                        ),
                      )
                    : ListView.builder(
                        key: const Key('status-list'),
                        padding: EdgeInsets.fromLTRB(16, 6, 16, 24 + MediaQuery.paddingOf(context).bottom),
                        itemCount: shown.length,
                        itemBuilder: (_, i) => _OutletRow(
                          outlet: shown[i],
                          color: color,
                          onOpen: () => OutletDetailsScreen.open(context, widget.auth, shown[i].id),
                          onCall: shown[i].phone == null || shown[i].phone!.trim().isEmpty ? null : () => (widget.opener ?? _launch)(Uri(scheme: 'tel', path: shown[i].phone!.trim())),
                        ),
                      ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _OutletRow extends StatelessWidget {
  const _OutletRow({required this.outlet, required this.color, required this.onOpen, this.onCall});
  final RtmOutlet outlet;
  final Color color;
  final VoidCallback onOpen;
  final VoidCallback? onCall;

  @override
  Widget build(BuildContext context) {
    final o = outlet;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        key: Key('status-outlet-${o.id}'),
        color: Colors.white.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
            child: Row(children: [
              Container(width: 4, height: 44, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(4))),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(o.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink)),
                  if (o.place != null) Text(o.place!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
                  if (o.note != null || o.value > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text([?o.note, if (o.value > 0) taka(o.value)].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: color)),
                    ),
                ]),
              ),
              if (o.code != null)
                Container(
                  margin: const EdgeInsets.only(left: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  decoration: BoxDecoration(color: const Color(0xFFE6ECFF), borderRadius: BorderRadius.circular(12)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.description_rounded, size: 14, color: Color(0xFF2B4EE0)),
                    const SizedBox(width: 4),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 80),
                      child: Text(o.code!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF2B4EE0))),
                    ),
                  ]),
                ),
              const SizedBox(width: 6),
              // Without a phone the button is off, and a tap on it does not open the outlet either.
              GestureDetector(
                onTap: onCall == null ? () {} : null,
                child: IconButton.filled(
                  key: Key('call-${o.id}'),
                  tooltip: o.phone == null ? 'No phone number' : 'Call ${o.phone}',
                  onPressed: onCall,
                  style: IconButton.styleFrom(backgroundColor: const Color(0xFF4F46E5), disabledBackgroundColor: AppColors.line),
                  icon: const Icon(Icons.call_rounded, color: Colors.white),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
