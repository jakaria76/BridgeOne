import 'package:bridge_one/attendance/sales_area.dart';
import 'package:bridge_one/core/device.dart';
import 'package:bridge_one/hr/registration_api.dart';
import 'package:bridge_one/hr/registration_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

void main() {
  const bogura = SalesArea(assigned: ['Territory: Bogura Territory'], minimum: AreaCircle(24.85, 89.37, 30000), centre: 'Bogura Sadar', outlets: 0);
  final api = RegistrationApi(FakeDb(), userId: 'u1', userName: 'A', device: const ThisDevice(id: 'p1', name: 'Phone', platform: 'android'));

  Future<void> open(WidgetTester tester, {required double lat, required double lng, SalesArea? area}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: AddPlaceScreen(
        api: api,
        locator: () async => (lat: lat, lng: lng, accuracy: 5.0),
        addressOf: (_, _) async => null,
        loadArea: area == null ? null : () async => area,
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('away from the sales area, the map opens on it with the pin inside', (tester) async {
    await open(tester, lat: 22.33, lng: 91.81, area: bogura);
    expect(find.text('Bogura Territory · 30 km around Bogura Sadar (green circle)'), findsOneWidget);
    expect(find.text('The pin is inside your sales area'), findsOneWidget);
    expect(find.byTooltip('Your sales area'), findsOneWidget);
  });

  testWidgets('inside the area, the map opens on this phone', (tester) async {
    await open(tester, lat: 24.86, lng: 89.36, area: bogura);
    expect(find.text('The pin is inside your sales area'), findsOneWidget);
  });

  testWidgets('without Sales Setup there is no area on the map', (tester) async {
    await open(tester, lat: 23.78, lng: 90.40);
    expect(find.textContaining('your sales area'), findsNothing);
    expect(find.byTooltip('Your sales area'), findsNothing);
    expect(find.text('Put the pin on the place'), findsOneWidget);
    expect(find.text('Register place'), findsOneWidget, reason: 'the button is at the top, seen without scrolling');
    await tester.drag(find.text('Name the place'), const Offset(0, -900));
    await tester.pump();
    expect(find.text('How close counts?'), findsOneWidget);
    expect(find.text('Same building'), findsOneWidget);
  });

  testWidgets('the title and Register place fit a narrow phone', (tester) async {
    tester.view.physicalSize = const Size(720, 1520);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: AddPlaceScreen(api: api, locator: () async => (lat: 23.78, lng: 90.40, accuracy: 5.0), addressOf: (_, _) async => null)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    expect(find.text('Register place'), findsOneWidget);
    expect(find.text('Add a place'), findsOneWidget);
  });
}
