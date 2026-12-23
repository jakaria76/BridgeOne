import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/theme.dart';
import 'package:bridge_one/screens/login_screen.dart';
import 'package:bridge_one/widgets/secure_keyboard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_db.dart';

/// The login page with either secure keyboard up, on small to large screens, with no
/// system bar, a gesture bar or a 3-button bar: nothing overflows, the header stays on
/// screen, and the focused field and Sign in button stay above the keyboard.
void main() {
  const screens = {'small 320x568': Size(320, 568), 'compact 360x640': Size(360, 640), 'regular 393x852': Size(393, 852), 'large 412x915': Size(412, 915), 'tablet 800x1280': Size(800, 1280)};
  const bars = {'no bar': 0.0, 'gesture bar': 24.0, '3-button bar': 48.0};
  const statusBar = 24.0;
  const dpr = 2.75;

  for (final screen in screens.entries) {
    for (final bar in bars.entries) {
      for (final field in [0, 1]) {
        final name = field == 0 ? 'number pad' : 'keyboard';
        testWidgets('${screen.key}, ${bar.key}: $name fits', (tester) async {
          tester.view.physicalSize = screen.value * dpr;
          tester.view.devicePixelRatio = dpr;
          tester.view.viewPadding = FakeViewPadding(top: statusBar * dpr, bottom: bar.value * dpr);
          tester.view.padding = FakeViewPadding(top: statusBar * dpr, bottom: bar.value * dpr);
          addTearDown(tester.view.reset);

          final api = ApiClient(baseUrl: 'http://erp.test', client: MockClient((_) async => http.Response('{}', 404)));
          await tester.pumpWidget(
            MaterialApp(
              theme: buildTheme(),
              home: LoginScreen(auth: AuthService(FakeDb(), api)),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byType(TextFormField).at(field));
          await tester.pumpAndSettle();
          // The page scrolls the field into sight once the keyboard has slid up.
          await tester.pump(const Duration(milliseconds: 400));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final keyboard = tester.getRect(find.byType(field == 0 ? SecureNumberPad : SecureKeyboard));
          // The keyboard reaches the bottom edge and its keys sit above the system bar.
          expect(keyboard.bottom, screen.value.height);
          final lastKey = tester.getRect(find.text(field == 0 ? 'Next' : 'space'));
          expect(lastKey.bottom, lessThanOrEqualTo(screen.value.height - bar.value));

          // The focused field is always above the keyboard.
          final input = tester.getRect(find.byType(TextFormField).at(field));
          expect(input.top, greaterThanOrEqualTo(statusBar));
          expect(input.bottom, lessThanOrEqualTo(keyboard.top));

          // From 360x640 up (every current Android phone), the whole compact page fits: the
          // header below the status bar and the Sign in button above the keyboard. Below that
          // the page scrolls, and the keyboard's own Next / Sign in key carries on.
          if (screen.value.height >= 640) {
            final mark = tester.getRect(find.byKey(const Key('login-mark')));
            expect(mark.top, greaterThanOrEqualTo(statusBar));
            final signIn = tester.getRect(find.byType(FilledButton));
            expect(signIn.bottom, lessThanOrEqualTo(keyboard.top));
            // ...and the page (header to the end of the sign-in card) sits in the middle of the space above the keyboard.
            final card = tester.getRect(find.byKey(const Key('login-card')));
            expect(mark.top - statusBar, moreOrLessEquals(keyboard.top - card.bottom, epsilon: 1));
          }
        });
      }
    }
  }
}
