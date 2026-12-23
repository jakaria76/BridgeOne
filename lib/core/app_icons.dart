import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// The team's icons (assets/app_icons/, found by the title's name: "Sales Order" → sales-order.svg)
/// first; else colourful 3D icons for the app's pages and modules, from Microsoft's Fluent Emoji
/// (MIT licence, assets/icons/LICENSE.txt). Each is looked up by the title shown under it,
/// so swapping a picture is replacing its file in assets/icons/.
const _byTitle = <String, String>{
  // Modules.
  'purchase': 'shopping_cart',
  'sales': 'chart_increasing',
  'account': 'bank',
  'inventory': 'package',
  'configuration': 'gear',
  'route to market': 'delivery_truck',
  'reports': 'bar_chart',
  'approvals': 'check_mark_button',
  'hr': 'busts_in_silhouette',
  // Purchase.
  'purchase requisition': 'memo',
  'purchase order': 'clipboard',
  'purchase receive': 'inbox_tray',
  'purchase return': 'right_arrow_curving_left',
  'purchase payment': 'credit_card',
  // Sales.
  'sales dashboard': 'chart_increasing',
  'sales quotation': 'page_facing_up',
  'sales order': 'clipboard',
  'sales delivery': 'delivery_truck',
  'sales return': 'counterclockwise_arrows_button',
  'sales collection': 'coin',
  'field collection': 'dollar_banknote',
  'advance collection': 'money_bag',
  'sales target': 'bullseye',
  'product gallery': 'framed_picture',
  'item list': 'bookmark_tabs',
  'item': 'bookmark_tabs',
  'sales report': 'bar_chart',
  'sales analytics': 'magnifying_glass_tilted_right',
  // Account.
  'accounts dashboard': 'bank',
  'daily summary report': 'spiral_notepad',
  'expense & advance': 'money_with_wings',
  'expense': 'money_with_wings',
  'advance': 'money_bag',
  'customer due': 'hourglass_not_done',
  'sales ageing': 'alarm_clock',
  // Inventory.
  'inventory dashboard': 'package',
  'inventory report': 'card_file_box',
  'item master': 'label',
  'transfer request': 'envelope_with_arrow',
  'transfer': 'articulated_lorry',
  'store requisition': 'pencil',
  'store issue': 'outbox_tray',
  'gate in out': 'door',
  'stock adjustment': 'balance_scale',
  'transfer report': 'page_with_curl',
  // Configuration.
  'team access': 'key',
  'customer profile': 'bust_in_silhouette',
  'settings': 'gear',
  // Route to Market.
  'rtm': 'delivery_truck',
  'rtm dashboard': 'world_map',
  'retail order': 'shopping_bags',
  'retail collection': 'dollar_banknote',
  'retail delivery': 'motor_scooter',
  'outlet setup': 'convenience_store',
  'rtm sales analytics': 'bar_chart',
  'distributor stock': 'factory',
  // Reports and approvals.
  'all reports': 'bar_chart',
  'multi-layer approvals': 'check_mark_button',
  // HR.
  'payroll dashboard': 'money_bag',
  'pending approval': 'hourglass_not_done',
  'attendance': 'round_pushpin',
  'daily attendance': 'calendar',
  'attendance calendar': 'spiral_calendar',
  'remote attendance': 'mobile_phone',
  'leave application': 'beach_with_umbrella',
  'movement application': 'person_walking',
  'employee directory': 'card_index',
  'contact': 'card_index',
  'visit tracker': 'compass',
  'notice board': 'loudspeaker',
  'location & device': 'satellite_antenna',
  'hr & payroll': 'briefcase',
  'my profile': 'identification_card',
  'holidays & policy': 'scroll',
  'crm': 'handshake',
  // Home figures.
  'revenue': 'chart_increasing',
  'cost of sales': 'clipboard',
  'gross profit': 'magnifying_glass_tilted_right',
  'net profit': 'bar_chart',
  'trend': 'chart_increasing',
  'notifications': 'bell',
};

/// Titles whose icon in assets/app_icons/ goes by another name.
const _aliases = <String, String>{
  'purchase requisition': 'requisition',
  'purchase return': 'return',
  'purchase payment': 'payment',
  'route to market': 'rtm',
  'item': 'item-list',
  'my profile': 'my-profile-hr',
  'multi-layer approvals': 'multi-layer-approvals',
  'all reports': 'sales-report',
  'reports': 'sales-report',
  'account': 'accounts-dashboard',
  'advance': 'advance-collection',
  'field collection': 'sales-collection',
  'purchase': 'purchase-receive',
  'configuration': 'settings',
  'approvals': 'multi-layer-approvals',
  'rtm sales analytics': 'sales-analytics',
  "today's overdue": 'todays-overdue',
  'distributor stock': 'stock-report',
  // RTM Dashboard › Quick Access.
  'delivery': 'retail-delivery',
  'collection': 'retail-collection',
  'outlet': 'outlet-setup',
  'expense/ta-da': 'expense',
  // Inventory Report: a file name cannot hold the slash.
  'stock in/out and aging report': 'stock-in-out-and-aging-report',
  // Multi-layer approval.
  'employee leave': 'leave-application',
  'employee movement': 'movement-application',
};

/// The icons the team made (assets/app_icons/): name ("sales-order") to asset, SVG before PNG.
/// Read once at start; empty until then, when the Fluent icons stand in.
abstract final class AppIcons {
  static Map<String, String> _made = const {};

  static String _key(String name) => name.trim().toLowerCase().replaceAll('&', 'and').replaceAll(RegExp(r'[\s_]+'), '-');

  static Future<void> load() async {
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      final made = <String, String>{};
      for (final path in manifest.listAssets()) {
        if (!path.startsWith('assets/app_icons/')) continue;
        final file = Uri.decodeComponent(path.split('/').last);
        final dot = file.lastIndexOf('.');
        if (dot < 0) continue;
        final ext = file.substring(dot + 1).toLowerCase();
        if (ext != 'svg' && ext != 'png') continue;
        final key = _key(file.substring(0, dot));
        if (ext == 'svg' || !made.containsKey(key)) made[key] = path;
      }
      _made = made;
    } catch (_) {
      // No manifest: the Fluent icons stay.
    }
  }

  /// [title]'s icon: the team's one, else the Fluent one, else null.
  static String? asset(String title) {
    final t = title.trim().toLowerCase();
    for (final name in [?_aliases[t], t]) {
      if (_made[_key(name)] case final path?) return path;
    }
    return switch (_byTitle[t]) {
      final name? => 'assets/icons/$name.png',
      null => null,
    };
  }
}

/// The asset of [title]'s icon, or null when it has none.
String? appIconAsset(String title) => AppIcons.asset(title);

/// [title]'s colourful icon; [fallback] in a [color] square when it has none.
class AppIcon extends StatelessWidget {
  const AppIcon(this.title, {super.key, required this.fallback, this.color = const Color(0xFF2563EB), this.size = 48});
  final String title;
  final IconData fallback;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final asset = appIconAsset(title);
    final plain = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.3),
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color.lerp(color, Colors.white, 0.3)!, color]),
      ),
      child: Icon(fallback, color: Colors.white, size: size * 0.55),
    );
    if (asset == null) return plain;
    if (asset.endsWith('.svg')) {
      return SvgPicture.asset(
        asset,
        width: size,
        height: size,
        fit: BoxFit.contain,
        placeholderBuilder: (_) => SizedBox(width: size, height: size),
        errorBuilder: (_, _, _) => plain,
      );
    }
    final px = (size * MediaQuery.devicePixelRatioOf(context)).ceil();
    return SizedBox(
      width: size,
      height: size,
      child: Image.asset(asset, width: size, height: size, fit: BoxFit.contain, cacheWidth: px, filterQuality: FilterQuality.medium, errorBuilder: (_, _, _) => plain),
    );
  }
}
