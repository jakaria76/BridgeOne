import 'package:bridge_one/home/sales_role.dart';
import 'package:bridge_one/screens/erp_menu.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

void main() {
  test('designations name the role', () {
    expect(roleOfDesignation('SR'), SalesRole.sr);
    expect(roleOfDesignation('Sales Representative'), SalesRole.sr);
    expect(roleOfDesignation('TSM'), SalesRole.tsm);
    expect(roleOfDesignation('Territory Sales Manager'), SalesRole.tsm);
    expect(roleOfDesignation('DSM'), SalesRole.dsm);
    expect(roleOfDesignation('Divisional Sales Manager'), SalesRole.dsm);
    expect(roleOfDesignation('NSM'), SalesRole.nsm);
    expect(roleOfDesignation('National Sales Manager'), SalesRole.nsm);
    expect(roleOfDesignation('Sr. Executive'), isNull, reason: 'Sr. is Senior here');
    expect(roleOfDesignation('Manager'), isNull);
    expect(roleOfDesignation(null), isNull);
  });

  test('layers name the role', () {
    expect(roleOfLayer({'code': 'NAT', 'name': 'National'}), SalesRole.nsm);
    expect(roleOfLayer({'code': 'DIV', 'name': 'Division'}), SalesRole.dsm);
    expect(roleOfLayer({'code': 'TER', 'name': 'Territory', 'isTerritory': true}), SalesRole.tsm);
    expect(roleOfLayer({'code': 'BP', 'name': 'Base Point'}), SalesRole.sr);
    expect(roleOfLayer({'code': 'X', 'name': 'Anything', 'isSrLevel': true}), SalesRole.sr);
  });

  test('each role starts with 4 pages it may open, all different', () {
    for (final role in SalesRole.values) {
      final pins = startPins(role, null);
      expect(pins, hasLength(startPinCount), reason: '$role');
      expect(pins.toSet(), hasLength(startPinCount));
      expect(pins.every((k) => findPin(k) != null), isTrue, reason: '$role: every page exists');
      expect(pins, rolePins[role]!.take(4).toList());
    }
    expect(startPins(SalesRole.sr, null), ['Route to Market|Retail Order', 'Route to Market|Retail Collection', 'HR|Attendance', 'Route to Market|Outlet Setup']);
    expect(startPins(null, null), defaultPins);
  });

  test('pages the login may not open are skipped, the next ones fill in', () {
    final pins = startPins(SalesRole.nsm, const {'/sales/dashboard', '/sales/reports', '/sales/orders', '/sales/collections'});
    expect(pins, hasLength(startPinCount));
    expect(pins.first, 'Sales|Sales Dashboard');
    expect(pins, isNot(contains('Sales|Sales Target')));
    expect(pins, contains('Sales|Sales Order'), reason: 'a general default fills the gap');
  });

  test('the role comes from the designation, else the highest layer', () async {
    Future<SalesRole?> roleOf(List<Map<String, dynamic>> rows) => loadSalesRole(FakeDb((_, _) => rows), 'u1');
    expect(await roleOf([]), isNull);
    expect(await roleOf([{'designation': 'TSM', 'level': 1, 'code': 'NAT', 'name': 'National'}]), SalesRole.tsm);
    expect(await roleOf([{'designation': 'Officer', 'level': 2, 'code': 'DIV', 'name': 'Division'}, {'designation': 'Officer', 'level': 4, 'code': 'BP', 'name': 'Base Point'}]), SalesRole.dsm);
    expect(await roleOf([{'designation': 'Officer', 'isSR': true, 'level': null}]), SalesRole.sr);
    expect(await roleOf([{'designation': 'Officer', 'isSR': false, 'level': null}]), isNull);
  });
}
