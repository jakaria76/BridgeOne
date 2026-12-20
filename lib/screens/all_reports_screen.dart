import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../inventory/inventory_report_screen.dart';
import '../sales/quotation_screen.dart' show QuotationHeader;
import '../sales/report_screen.dart';
import 'erp_menu.dart' show seesAny;

/// Reports › All Reports: the modules whose reports the app has.
class AllReportsScreen extends StatelessWidget {
  const AllReportsScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => AllReportsScreen(auth: auth)));

  @override
  Widget build(BuildContext context) => Scaffold(
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.dark,
          child: SoftBackground(
            child: SafeArea(
              bottom: false,
              child: Column(children: [
                const QuotationHeader(title: 'Report'),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(12, 10, 12, 24 + MediaQuery.paddingOf(context).bottom),
                    children: [
                      if (seesAny(auth.user?.opens, const ['/sales/reports'])) _module('Sales', Icons.trending_up_rounded, () => SalesReportListScreen.open(context, auth)),
                      if (seesAny(auth.user?.opens, const ['/inventory/inventory-reports'])) _module('Inventory', Icons.archive_rounded, () => InventoryReportListScreen.open(context, auth)),
                    ],
                  ),
                ),
              ]),
            ),
          ),
        ),
      );

  static Widget _module(String name, IconData icon, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Material(
          color: Colors.white.withValues(alpha: 0.88),
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(13),
              child: Row(children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFFC084FC), Color(0xFF9333EA)], begin: Alignment.topLeft, end: Alignment.bottomRight), borderRadius: BorderRadius.circular(13)),
                  child: Icon(icon, color: Colors.white, size: 23),
                ),
                const SizedBox(width: 14),
                Expanded(child: Text(name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.ink))),
              ]),
            ),
          ),
        ),
      );
}
