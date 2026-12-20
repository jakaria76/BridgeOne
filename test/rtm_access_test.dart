import 'package:bridge_one/rtm/collection_api.dart';
import 'package:bridge_one/rtm/delivery_api.dart';
import 'package:bridge_one/rtm/order_api.dart';
import 'package:bridge_one/rtm/outlet_api.dart';
import 'package:bridge_one/rtm/retail_order_api.dart';
import 'package:bridge_one/rtm/rtm_access.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

const at = (lat: 24.85, lng: 89.37, accuracy: 5.0);

/// A login whose group gives [group] (page → actions), with its own [overrides].
FakeDb login({Map<String, Set<String>> group = const {}, Map<(String, String), bool> overrides = const {}, bool master = false}) => FakeDb((sql, _) {
      if (sql.contains('SELECT "isMaster" FROM users')) return [{'isMaster': master}];
      if (sql.contains('FROM user_permission_groups')) {
        return [for (final e in group.entries) {'fullAccess': false, 'activityKey': e.key, 'canView': e.value.contains('view'), 'canCreate': e.value.contains('create'), 'canEdit': e.value.contains('edit')}];
      }
      if (sql.contains('FROM user_permission_overrides')) {
        return [for (final e in overrides.entries) {'activityKey': e.key.$1, 'action': e.key.$2, 'effect': e.value ? 'ALLOW' : 'DENY'}];
      }
      return const [];
    });

Matcher refused(String text) => throwsA(isA<OutletException>().having((e) => e.message, 'message', contains(text)));

void main() {
  const viewAll = {'/rtm/retail-order': {'view'}, '/rtm/collection': {'view'}, '/rtm/delivery': {'view'}, '/rtm/outlet-setup': {'view'}};

  test('no access: every page refuses before it reads anything of RTM', () async {
    final db = login();
    await expectLater(RetailOrderApi(db, userId: 'u', userName: 'U').areas(), refused('access to Retail Order'));
    await expectLater(CollectionApi(db, userId: 'u', userName: 'U').areas(), refused('access to Retail Collection'));
    await expectLater(DeliveryApi(db, userId: 'u', userName: 'U').areas(), refused('access to Retail Delivery'));
    await expectLater(OutletApi(db, userId: 'u', userName: 'U').list(), refused('access to Outlet Setup'));
    await expectLater(OutletApi(db, userId: 'u', userName: 'U').details('o'), refused('access to Outlet Setup'));
    expect(db.queries.where((s) => s.contains('rtm_') || s.contains('FROM employees')), isEmpty);
  });

  test('View alone opens the pages and saves nothing', () async {
    final db = login(group: viewAll);
    final orders = OrderApi(db, userId: 'u', userName: 'U');
    final retail = RetailOrderApi(db, userId: 'u', userName: 'U');
    final collections = CollectionApi(db, userId: 'u', userName: 'U');
    final deliveries = DeliveryApi(db, userId: 'u', userName: 'U');
    final outlets = OutletApi(db, userId: 'u', userName: 'U');
    // Past the permission: the fake login has no employee record.
    await expectLater(retail.areas(), refused('No employee record'));
    await expectLater(collections.areas(), refused('No employee record'));
    await expectLater(deliveries.areas(), refused('No employee record'));
    await expectLater(outlets.list(), refused('No employee record'));

    await expectLater(orders.form('o'), refused('Create permission on Retail Order'));
    await expectLater(orders.form('o', orderId: 'x'), refused('Edit permission on Retail Order'));
    await expectLater(orders.save('o', {'i': 1}, at: at), refused('Create permission on Retail Order'));
    await expectLater(orders.save('o', {'i': 1}, at: at, orderId: 'x'), refused('Edit permission on Retail Order'));
    await expectLater(retail.markNoOrder('o', at: at), refused('Create permission on Retail Order'));
    await expectLater(retail.clearNoOrder('n'), refused('Create permission on Retail Order'));
    await expectLater(collections.collect('o', amount: 10), refused('Create permission on Retail Collection'));
    await expectLater(collections.cancel('c'), refused('Edit permission on Retail Collection'));
    await expectLater(deliveries.deliver('x', {'l': 1}), refused('Create permission on Retail Delivery'));
    await expectLater(deliveries.clear(['x']), refused('Create permission on Retail Delivery'));
    await expectLater(outlets.form(), refused('Create permission on Outlet Setup'));
    await expectLater(outlets.setLocation('o', at), refused('Edit permission on Outlet Setup'));
    await expectLater(outlets.resubmit('o'), refused('Edit permission on Outlet Setup'));
    expect(db.queries.where((s) => RegExp(r'^\s*(INSERT|UPDATE|DELETE)').hasMatch(s)), isEmpty);
  });

  test("a person's own change wins over the group; the master may do everything", () async {
    final denied = RtmAccess(login(group: {'/rtm/retail-order': {'view', 'create'}}, overrides: {('/rtm/retail-order', 'create'): false}), 'u');
    await denied.need(RtmPage.order, 'view');
    await expectLater(denied.need(RtmPage.order, 'create'), refused('Create permission'));
    final allowed = RtmAccess(login(group: viewAll, overrides: {('/rtm/collection', 'create'): true}), 'u');
    await allowed.need(RtmPage.collection, 'create');
    await RtmAccess(login(master: true), 'u').need(RtmPage.delivery, 'edit');
  });

  test('outlet details open from Retail Order too', () async {
    final db = login(group: {'/rtm/retail-order': {'view'}});
    await expectLater(OutletApi(db, userId: 'u', userName: 'U').details('o'), refused('No employee record'));
  });
}
