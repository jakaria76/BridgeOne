import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/app_settings.dart';
import 'package:bridge_one/core/theme.dart';
import 'package:bridge_one/notifications/notification_api.dart';
import 'package:bridge_one/sales/sales_access.dart';
import 'package:bridge_one/settings/company_screen.dart';
import 'package:bridge_one/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

/// Two branches in one company; [master] decides whether the login may edit. Saves are kept in [saves].
class SettingsDb extends FakeDb {
  SettingsDb({this.master = true});
  final bool master;
  final saves = <(String, Map<String, Object?>)>[];

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> p = const {}]) async {
    queries.add(sql);
    if (sql.startsWith('UPDATE') || sql.contains('INSERT INTO')) {
      saves.add((sql, p));
      return [{'id': p['id']}];
    }
    if (sql.contains('JOIN companies c ON c.id = b."companyId" WHERE b.id')) {
      return [
        {'companyId': 'c1', 'company': 'Mariners Group', 'companyAddress': 'N/A', 'companyEmail': 'N/A', 'name': p['id'] == 'u2' ? 'MOHS Group' : 'Mariners Group', 'address': '10th Floor, MG SAM Center, 12 Bir Uttam A. K. Khandakar Road, Mohakhali C/A, Dhaka-1212', 'contactNumber': '01840484845', 'email': 'info@example.com', 'dateFormat': 'DD_MM_YYYY_DASH'},
      ];
    }
    if (sql.contains('FROM offices o LEFT JOIN office_assets')) {
      return [
        {'id': 'o1', 'name': 'HO-Sales and Marketing', 'address': 'Mohakhali C/A', 'email': null, 'phone': null, 'binNumber': null, 'storageKey': null},
        {'id': 'o2', 'name': 'SIP_Factory-Nalka', 'address': 'Nalka, Sirajganj', 'email': null, 'phone': null, 'binNumber': null, 'storageKey': null},
      ];
    }
    if (sql.contains('SELECT id::text AS id, email FROM business_units')) return [{'id': 'u1', 'email': 'info@example.com'}, {'id': 'u2', 'email': 'info@example.org'}];
    if (sql.contains('FROM business_units')) return [{'id': 'u2', 'name': 'MOHS Group'}, {'id': 'u1', 'name': 'Mariners Group'}];
    if (sql.contains('array_agg("businessUnitId"')) return [{'units': null, 'offices': 0, 'warehouses': 0}];
    if (sql.contains('"isMaster"')) return [{'isMaster': master, 'allBusinessUnits': true, 'allOffices': true, 'allWarehouses': true}];
    return const [];
  }
}

AuthService authOf(SettingsDb db) => AuthService(db, ApiClient(baseUrl: 'http://erp.test'))
  ..user = AppUser(id: 'me', name: 'Md. Usuf Ali', phone: '01700000000', role: 'ADMIN', initials: 'MU')
  ..expiresAt = DateTime.now().add(const Duration(hours: 5));

Widget app(Widget home) => ListenableBuilder(
      listenable: AppSettings.instance,
      builder: (_, _) => MaterialApp(theme: buildTheme(reduceMotion: AppSettings.instance.reduceMotion), builder: (c, child) => AppSettings.instance.wrap(c, child!), home: home),
    );

Widget settings(AuthService auth) => app(SettingsScreen(auth: auth, pinCount: () => 5, onEditPins: () async {}, onProfile: () {}, onSignOut: () {}));

/// A phone's size, so nothing here only fits a tablet.
void phone(WidgetTester tester) {
  tester.view
    ..physicalSize = const Size(1080, 2340)
    ..devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  setUp(() {
    AppSettings.instance.apply(const {});
    SalesAccess.chosenUnit = AppSettings.instance.unitOf;
  });

  test('choices are kept as written, and bad ones fall back', () {
    final a = AppSettings()
      ..apply({'textSize': 'large', 'reduceMotion': true, 'startPage': 'sales', 'muted': ['leave'], 'units': {'me': 'u2'}});
    final b = AppSettings()..apply(a.toJson());
    expect((b.textSize, b.reduceMotion, b.startPage, b.unitOf('me'), b.unitOf('other')), (AppTextSize.large, true, StartPage.sales, 'u2', null));
    expect(b.muted, {'leave'});
    final c = AppSettings()..apply({'textSize': 'huge', 'startPage': 7});
    expect((c.textSize, c.startPage), (AppTextSize.normal, StartPage.home));
  });

  testWidgets('settings shows every part and changes text size and motion', (tester) async {
    phone(tester);
    await tester.pumpWidget(settings(authOf(SettingsDb())));
    await tester.pumpAndSettle();
    for (final t in ['Md. Usuf Ali', 'Text size', 'Reduce motion', 'Pinned functions', 'Start page', 'Default branch', 'Company profile', 'Notifications', 'Change password', 'Location & device', 'Test the connection', 'Clear temporary files', 'Reset settings', 'Sign out']) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    double scale() => MediaQuery.textScalerOf(tester.element(find.text('Text size'))).scale(10);
    expect(scale(), 10);
    await tester.tap(find.text('Largest'));
    await tester.pumpAndSettle();
    expect(scale(), closeTo(12, 0.01));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('reduce-motion')));
    await tester.pumpAndSettle();
    expect(MediaQuery.disableAnimationsOf(tester.element(find.text('Text size'))), isTrue);

    await tester.ensureVisible(find.text('Reset settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    expect(AppSettings.instance.textSize, AppTextSize.normal);
    expect(AppSettings.instance.reduceMotion, isFalse);
  });

  testWidgets('the chosen branch is the one the office modules open in', (tester) async {
    phone(tester);
    final db = SettingsDb();
    Future<String> unit() async => (await SalesAccess(db, userId: 'me').scope(page: '/sales/orders', title: 'Sales Order')).unit.name;
    expect(await unit(), 'Mariners Group');
    await tester.pumpWidget(settings(authOf(db)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Default branch'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Default branch'));
    await tester.pumpAndSettle();
    expect(find.text('Current Branch'), findsOneWidget);
    await tester.tap(find.byKey(const Key('branch-pick')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('MOHS Group'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(await unit(), 'MOHS Group');
    expect(find.text('You now work in MOHS Group.'), findsOneWidget);
    // Another login on this phone is not moved; a branch taken away falls back.
    AppSettings.instance.setUnit('me', 'gone');
    expect(await unit(), 'Mariners Group');
  });

  testWidgets('company profile saves only what changed, with the ERP rules', (tester) async {
    phone(tester);
    final db = SettingsDb();
    await tester.pumpWidget(app(CompanyProfileScreen(auth: authOf(db))));
    await tester.pumpAndSettle();
    final contact = find.byKey(const ValueKey('Business unit contact'));
    await tester.enterText(contact, 'abc');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid business unit contact.'), findsOneWidget);
    expect(db.saves, isEmpty);
    await tester.enterText(contact, '01800000000');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    // The company's own "N/A" mail is untouched, so it does not stop the save.
    expect(db.saves.length, 2);
    expect(db.saves.first.$1, startsWith('UPDATE business_units'));
    expect(db.saves.first.$2['contact'], '01800000000');
    expect(db.saves.last.$1, contains('audit_logs'));
  });

  testWidgets('without edit permission the company profile is only shown', (tester) async {
    phone(tester);
    await tester.pumpWidget(app(CompanyProfileScreen(auth: authOf(SettingsDb(master: false)))));
    await tester.pumpAndSettle();
    expect(find.text('Business unit mail'), findsOneWidget);
    expect(find.text('Save'), findsNothing);
    expect(find.text('Add logo'), findsNothing);
    expect(tester.widgetList<TextField>(find.byType(TextField)).every((f) => f.enabled == false), isTrue);
  });

  test('a kind switched off is left out of the notifications', () async {
    final db = SettingsDb();
    final api = NotificationApi(db, userId: 'me', userName: 'Me');
    await api.unread();
    expect(db.queries.last, isNot(contains('@muted')));
    AppSettings.instance.setMuted('attendance', true);
    await api.unread();
    expect(db.queries.last, contains('NOT (kind = ANY(@muted::text[]))'));
  });
}
