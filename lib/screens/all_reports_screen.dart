import 'package:flutter/material.dart';

import '../auth/auth_service.dart';
import '../inventory/inventory_report_screen.dart';
import '../sales/report_screen.dart';
import '../widgets/menu_list.dart';
import 'erp_menu.dart' show seesAny;

/// Reports › All Reports: the modules whose reports the app has, as a list or a grid.
class AllReportsScreen extends StatelessWidget {
  const AllReportsScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => AllReportsScreen(auth: auth)));

  @override
  Widget build(BuildContext context) {
    final entries = [
      if (seesAny(auth.user?.opens, const ['/sales/reports']))
        MenuEntry(title: 'Sales', icon: 'Sales Report', fallback: Icons.trending_up_rounded, caption: '${salesReportCount()} reports', onTap: () => SalesReportListScreen.open(context, auth)),
      if (seesAny(auth.user?.opens, const ['/inventory/inventory-reports']))
        MenuEntry(title: 'Inventory', icon: 'Inventory Report', fallback: Icons.archive_rounded, caption: '${inventoryReportCount()} reports', onTap: () => InventoryReportListScreen.open(context, auth)),
    ];
    return MenuPage(
      title: 'Reports',
      children: [
        if (entries.isEmpty)
          const Padding(padding: EdgeInsets.symmetric(vertical: 40), child: Text('No reports for your login.', textAlign: TextAlign.center))
        else
          MenuGroupCard(entries: entries),
      ],
    );
  }
}
