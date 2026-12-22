import 'package:flutter/material.dart';

import '../auth/auth_service.dart';
import '../core/theme.dart';
import 'collection_api.dart';
import 'collection_screen.dart' show CodeScanner, RetailCollectionScreen, scanOutletCode;
import 'delivery_screen.dart' show RetailDeliveryScreen;
import 'outlet_api.dart' show OutletException;
import 'outlet_details_screen.dart';
import 'retail_order_screen.dart';

/// What the login may open from a scanned outlet.
typedef ScanRights = ({bool order, bool delivery, bool collection, bool details});

/// Quick Access › Scan QR: the camera reads the QR code (or barcode) on an outlet, which holds its
/// outlet code. The outlet is looked up in the login's own area and opens straight into Retail
/// Order, Delivery, Collection or its details, so the SR need not pick Base Point › Route › Market
/// or search for it.
class OutletScan {
  static Future<void> start(BuildContext context, AuthService auth, ScanRights rights, {CodeScanner? scanner, CollectionApi? api}) async {
    final code = await (scanner ?? scanOutletCode)(context);
    if (code == null || code.trim().isEmpty || !context.mounted) return;
    final finder = api ?? CollectionApi(auth.db, userId: auth.user!.id, userName: auth.user!.name);
    try {
      final found = await finder.findOutlet(code);
      if (!context.mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        backgroundColor: Colors.white,
        builder: (sheet) {
          Widget action(String key, String title, String text, IconData icon, Color color, VoidCallback open) => ListTile(
                key: Key('scan-$key'),
                leading: CircleAvatar(backgroundColor: color.withValues(alpha: 0.12), child: Icon(icon, color: color)),
                title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.ink)),
                subtitle: Text(text),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.pop(sheet);
                  open();
                },
              );
          final none = !rights.order && !rights.delivery && !rights.collection && !rights.details;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(found.name, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink)),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
                  child: Text(found.code, style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft)),
                ),
                if (rights.order) action('order', 'Retail Order', "Take or see today's order", Icons.shopping_bag_rounded, AppColors.accent, () => RetailOrderScreen.open(context, auth, focus: (path: found.path, code: found.code))),
                if (rights.delivery) action('delivery', 'Delivery', 'Deliver its pending order', Icons.local_shipping_rounded, AppColors.success, () => RetailDeliveryScreen.open(context, auth, code: found.code)),
                if (rights.collection) action('collection', 'Collection', 'Collect what it owes', Icons.payments_rounded, AppColors.teal, () => RetailCollectionScreen.open(context, auth, code: found.code)),
                if (rights.details) action('details', 'Outlet Details', 'Owner, contact, location and history', Icons.storefront_rounded, AppColors.violet, () => OutletDetailsScreen.open(context, auth, found.outletId)),
                if (none) const Padding(padding: EdgeInsets.all(12), child: Text('You have no RTM page to open this outlet in. Ask your administrator.', style: TextStyle(color: AppColors.inkSoft))),
              ]),
            ),
          );
        },
      );
    } on OutletException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }
}
