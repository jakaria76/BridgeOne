import 'dart:async';

import 'package:bridge_one/core/place.dart';
import 'package:flutter_test/flutter_test.dart';

Fix at(double accuracy, {double lat = 23.7810886, double lng = 90.4013461}) => (lat: lat, lng: lng, accuracy: accuracy);

void main() {
  group('bestFix: the most accurate reading of several seconds', () {
    test('keeps the best of the window when none is good enough', () async {
      final fixes = StreamController<Fix>();
      final best = bestFix(fixes.stream, window: const Duration(milliseconds: 60), goodEnough: 5);
      fixes
        ..add(at(34))
        ..add(at(17))
        ..add(at(40));
      expect((await best).accuracy, 17);
      await fixes.close();
    });

    test('stops at the first reading within goodEnough', () async {
      final fixes = StreamController<Fix>();
      final best = bestFix(fixes.stream, window: const Duration(seconds: 30), goodEnough: 10);
      fixes
        ..add(at(30))
        ..add(at(8));
      expect((await best).accuracy, 8);
      await fixes.close();
    });

    test('fails when the GPS gives nothing', () async {
      final fixes = StreamController<Fix>();
      final best = bestFix(fixes.stream, window: const Duration(milliseconds: 20), giveUp: const Duration(milliseconds: 60));
      await expectLater(best, throwsA(isA<LocationException>()));
      await fixes.close();
    });
  });

  group('keepBetterFix: a refresh never swaps a good pin for a worse one', () {
    test('the same spot keeps the more accurate reading', () {
      final good = at(17);
      final worse = at(34, lat: 23.7811056, lng: 90.4014391); // ~20 m away, as on the phone
      expect(keepBetterFix(good, worse), good);
      expect(keepBetterFix(worse, good), good);
      expect(keepBetterFix(null, worse), worse);
    });

    test('another place takes the new reading even when less accurate', () {
      final here = at(10);
      final elsewhere = at(20, lat: 23.7850, lng: 90.4013461); // ~440 m north
      expect(keepBetterFix(here, elsewhere), elsewhere);
    });
  });
}
