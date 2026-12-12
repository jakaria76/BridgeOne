import 'package:bridge_one/widgets/secure_keyboard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('types letters, shift, symbols, backspace and done', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    var text = '';
    var done = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: SecureKeyboard(
            shuffleDigits: true,
            onKey: (c) => text += c,
            onBackspace: () => text = text.isEmpty ? text : text.substring(0, text.length - 1),
            onDone: () => done++,
            onHide: () {},
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('a'));
    await tester.tap(find.bySemanticsLabel('Shift'));
    await tester.pump();
    await tester.tap(find.text('B')); // shift once
    await tester.pump();
    await tester.tap(find.text('c')); // back to lower
    await tester.tap(find.text('7'));
    await tester.tap(find.text('?123'));
    await tester.pump();
    await tester.tap(find.text('@'));
    await tester.tap(find.text('ABC'));
    await tester.pump();
    await tester.tap(find.text('space'));
    await tester.tap(find.bySemanticsLabel('Delete'));
    await tester.tap(find.text('Sign in').evaluate().isEmpty ? find.text('Done') : find.text('Sign in'));
    expect(text, 'aBc7@');
    expect(done, 1);
  });
}
