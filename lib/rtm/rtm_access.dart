import '../core/database.dart';
import '../sales/sales_access.dart';
import 'outlet_api.dart' show OutletException;

/// The Route to Market pages, by their ERP permission.
enum RtmPage {
  order('/rtm/retail-order', 'Retail Order'),
  collection('/rtm/collection', 'Retail Collection'),
  delivery('/rtm/delivery', 'Retail Delivery'),
  outlet('/rtm/outlet-setup', 'Outlet Setup'),
  analytics('/rtm/sales-analytics', 'RTM Sales Analytics');

  const RtmPage(this.key, this.title);
  final String key;
  final String title;
}

/// What a login may do on the Route to Market pages, by its Permission Group and own changes, with
/// the actions the ERP's API asks for (lib/permissions/api-rules.ts). The master may do everything.
class RtmAccess {
  RtmAccess(Database db, String userId) : _access = SalesAccess(db, userId: userId);
  final SalesAccess _access;

  /// Throws unless the login has [action] on [page], or on one of [or].
  Future<void> need(RtmPage page, String action, {List<RtmPage> or = const []}) async {
    for (final p in [page, ...or]) {
      if (await _access.may(p.key, action)) return;
    }
    throw OutletException(
      action == 'view' ? 'You do not have access to ${page.title}. Ask your administrator for it.' : 'You do not have the ${action == 'create' ? 'Create' : 'Edit'} permission on ${page.title}. Ask your administrator for it.',
    );
  }
}
