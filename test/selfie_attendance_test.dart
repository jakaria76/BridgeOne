import 'dart:async';
import 'dart:io';

import 'package:bridge_one/attendance/attendance_view.dart';
import 'package:bridge_one/attendance/field_day.dart';
import 'package:bridge_one/attendance/selfie/photo_match.dart';
import 'package:bridge_one/attendance/selfie/photo_match_lab.dart';
import 'package:bridge_one/attendance/selfie/selfie_camera.dart';
import 'package:bridge_one/attendance/selfie/selfie_matcher.dart';
import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/cloudinary.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator_platform_interface/geolocator_platform_interface.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;

import 'fake_db.dart';

/// A JPEG-looking selfie.
final selfie = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]);

/// The SR Attendance Config rows the punch reads.
Map<String, dynamic> config({bool selfieIn = true, bool selfieOut = true, int? minMatch, int weight = 60, int? minOutlets}) => {
      'officeId': null,
      'designation': null,
      'checkInPlace': 'ANYWHERE',
      'radiusM': null,
      'maxAccuracyM': null,
      'selfieOnCheckIn': selfieIn,
      'selfieOnCheckOut': selfieOut,
      'photoMatchMinPercent': minMatch,
      'outfitWeightPercent': weight,
      'minOutlets': minOutlets,
    };

/// rtm_visits of one employee in memory, with the config the punch reads.
class PunchDb extends FakeDb {
  PunchDb({this.rules, this.checkedIn = false, this.outlets = 0, this.failInsert = false});
  final Map<String, dynamic>? rules;
  bool checkedIn;
  final int outlets;
  final bool failInsert;
  final inserts = <Map<String, Object?>>[];

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    queries.add(sql);
    if (sql.contains('WHERE e."userId" = @user')) {
      return [
        {'id': 'e1', 'officeId': 'o1', 'designation': 'SR', 'isActive': true, 'terminationDate': null, 'businessUnitId': 'b1'},
      ];
    }
    if (sql.contains('FROM rtm_attendance_configs')) return [?rules];
    if (sql.contains('SELECT kind::text AS kind FROM rtm_visits')) {
      return [
        if (checkedIn) {'kind': 'CHECK_IN'},
        for (final i in inserts) {'kind': i['kind']},
      ];
    }
    if (sql.contains('FROM rtm_visits') && sql.contains('"photoKey"')) {
      return [
        if (checkedIn)
          {'id': 'v0', 'kind': 'CHECK_IN', 'visitedAt': DateTime.now().toUtc(), 'latitude': 24.0, 'longitude': 89.0, 'distanceM': null, 'outOfArea': false, 'photoKey': 'rtm-visits/e1/morning'},
        for (final (n, i) in inserts.indexed)
          {'id': 'v${n + 1}', 'kind': i['kind'], 'visitedAt': DateTime.now().toUtc(), 'latitude': i['lat'], 'longitude': i['lng'], 'distanceM': null, 'outOfArea': false, 'photoKey': i['photo'], 'faceMatch': i['face'], 'outfitMatch': i['outfit']},
      ];
    }
    if (sql.contains('FROM rtm_orders WHERE "srId"')) return [{'n': outlets}];
    if (sql.contains('INSERT INTO rtm_visits')) {
      if (failInsert) throw StateError('insert failed');
      inserts.add(params);
    }
    return const [];
  }
}

/// Cloudinary answering on the test's behalf: uploads are kept, the morning selfie can be read.
(CloudinaryStore, List<String>) store() {
  final uploads = <String>[];
  final client = MockClient((r) async {
    if (r.method == 'POST') {
      uploads.add(RegExp(r'name="public_id"\r\n\r\n([^\r]+)').firstMatch(String.fromCharCodes(r.bodyBytes))!.group(1)!);
      return http.Response('{"public_id":"x"}', 200);
    }
    return http.Response.bytes(selfie, 200);
  });
  return (CloudinaryStore(cloudName: 'demo', uploadPreset: 'p', client: client), uploads);
}

FieldDayApi api(PunchDb db, CloudinaryStore? files) => FieldDayApi(db, userId: 'u1', userName: 'Rubel', deviceId: 'phone-1', store: files);

/// The match the test decides.
class FixedMatcher implements SelfieMatcher {
  FixedMatcher(this.answers);
  final List<PhotoScores> answers;
  var calls = 0;
  @override
  Future<PhotoScores> compare(Uint8List morning, Uint8List evening) async {
    final i = calls < answers.length ? calls : answers.length - 1;
    calls++;
    return answers[i];
  }
}

/// A fixed GPS position, so Day In / Day Out can be tapped.
class FakeGps extends GeolocatorPlatform {
  final here = Position(latitude: 24.85, longitude: 89.37, timestamp: DateTime(2026, 12, 24), accuracy: 8, altitude: 0, altitudeAccuracy: 0, heading: 0, headingAccuracy: 0, speed: 0, speedAccuracy: 0);
  @override
  Future<bool> isLocationServiceEnabled() async => true;
  @override
  Future<LocationPermission> checkPermission() async => LocationPermission.whileInUse;
  @override
  Future<LocationPermission> requestPermission() async => LocationPermission.whileInUse;
  @override
  Future<Position?> getLastKnownPosition({bool forceLocationManager = false}) async => here;
  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) async => here;
  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) => const Stream.empty();
}

void main() {
  group('overall photo match, as the ERP weighs it', () {
    test('clothes 60 %, face 40 % by default', () {
      expect(overallPhotoMatch(50, 90, 60), 74);
      expect(overallPhotoMatch(80, 80, 60), 80);
      expect(overallPhotoMatch(33.333, 66.667, 60), 53.33);
    });
    test('another weight', () {
      expect(overallPhotoMatch(100, 0, 25), 75);
      expect(overallPhotoMatch(null, 70, 100), 70, reason: 'the face carries no weight');
      expect(overallPhotoMatch(70, null, 0), 70, reason: 'the clothes carry no weight');
    });
    test('a weighted part not measured: no match (the ERP marks the day Absent)', () {
      expect(overallPhotoMatch(null, 90, 60), isNull);
      expect(overallPhotoMatch(90, null, 60), isNull);
    });
  });

  group('measuring the two selfies', () {
    test('room for the shirt below the face, and the torso box', () {
      const face = FaceBox(300, 100, 200, 240);
      expect(roomForTorso(face, 1000), isTrue);
      expect(roomForTorso(face, 600), isFalse, reason: 'only 260 px below a 240 px face');
      expect(torsoBox(face, 800, 1000), const PixelBox(150, 340, 500, 480));
      // Clamped at the edges.
      expect(torsoBox(const FaceBox(0, 100, 200, 240), 800, 1000), const PixelBox(0, 340, 350, 480));
      expect(torsoBox(face, 800, 360), isNull, reason: 'no chest in the picture');
    });

    test('a selfie needs one face and the shirt', () {
      expect(selfieProblem(const [], 1000), contains('No face'));
      expect(selfieProblem(const [FaceBox(0, 0, 100, 100), FaceBox(200, 0, 100, 100)], 1000), contains('More than one face'));
      expect(selfieProblem(const [FaceBox(0, 100, 200, 240)], 600), contains('Show your face and your shirt'));
      expect(selfieProblem(const [FaceBox(0, 100, 200, 240)], 1000), isNull);
    });

    test('the same shirt matches by colour, another does not, whatever the light', () {
      img.Image cloth(int r, int g, int b) => img.Image(width: 40, height: 40)..clear(img.ColorRgb8(r, g, b));
      final blue = hueSatHistogram(cloth(30, 60, 200));
      final blueDim = hueSatHistogram(cloth(20, 40, 140)); // the same blue under weaker light
      final red = hueSatHistogram(cloth(200, 30, 40));
      final white = hueSatHistogram(cloth(240, 240, 235));
      expect(bhattacharyya(blue, blue), closeTo(1, 1e-9));
      expect(bhattacharyya(blue, blueDim), greaterThan(0.9));
      expect(bhattacharyya(blue, red), lessThan(0.1));
      expect(bhattacharyya(white, blue), lessThan(0.1));
      expect(outfitPercent(histogram: bhattacharyya(blue, blueDim), embedding: 0.88), greaterThan(85));
      expect(outfitPercent(histogram: bhattacharyya(blue, red), embedding: 0.55), lessThan(20));
    });

    test('the mappings stay in 0–100 and rise with similarity', () {
      expect(facePercent(-0.2), 0);
      expect(facePercent(0.95), 100);
      expect(facePercent(0.6), greaterThan(facePercent(0.4)));
      expect(facePercent(0.75), greaterThan(70), reason: 'the same person');
      expect(facePercent(0.2), lessThan(30), reason: 'someone else');
      expect(outfitPercent(histogram: 1, embedding: 1), 100);
      expect(outfitPercent(histogram: 0, embedding: 0), 0);
      expect(outfitPercent(histogram: 0.9), 100, reason: 'colour alone without the texture model');
      expect(cosine([1, 0], [1, 0]), 1);
      expect(cosine([1, 0], [0, 1]), 0);
      expect(cosine([0, 0], [1, 1]), 0);
    });
  });

  group('Day In / Day Out with a selfie', () {
    test('the config asks for a selfie: no Day In without one, and nothing is written', () async {
      final db = PunchDb(rules: config());
      await expectLater(api(db, store().$1).punch(checkIn: true, latitude: 24, longitude: 89, accuracy: 5), throwsA(isA<AttendanceException>().having((e) => e.message, 'message', 'Take a selfie to give Day In.')));
      expect(db.inserts, isEmpty);
      final out = PunchDb(rules: config(), checkedIn: true);
      await expectLater(api(out, store().$1).punch(checkIn: false, latitude: 24, longitude: 89, accuracy: 5), throwsA(isA<AttendanceException>().having((e) => e.message, 'message', 'Take a selfie to give Day Out.')));
      expect(out.inserts, isEmpty);
    });

    test('Day In uploads the selfie as rtm-visits/<employee>/<uuid> and saves its key; no match on CHECK_IN', () async {
      final db = PunchDb(rules: config());
      final (files, uploads) = store();
      await api(db, files).punch(checkIn: true, latitude: 24, longitude: 89, accuracy: 5, selfie: selfie, faceMatch: 99, outfitMatch: 99);
      final row = db.inserts.single;
      expect(row['kind'], 'CHECK_IN');
      expect(row['photo'], matches(RegExp(r'^rtm-visits/e1/[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
      expect(uploads.single, 'bridgeone/${row['photo']}');
      expect(row['face'], isNull);
      expect(row['outfit'], isNull);
    });

    test('CHECK_OUT writes faceMatchPercent and outfitMatchPercent, rounded to 2 decimals', () async {
      final db = PunchDb(rules: config(minMatch: 70), checkedIn: true);
      final day = await api(db, store().$1).punch(checkIn: false, latitude: 24, longitude: 89, accuracy: 5, selfie: selfie, faceMatch: 71.23456, outfitMatch: 88.005);
      final row = db.inserts.single;
      expect(row['kind'], 'CHECK_OUT');
      expect(row['face'], 71.23);
      expect(row['outfit'], 88.01);
      expect(db.queries.singleWhere((q) => q.contains('INSERT INTO rtm_visits')), contains('"faceMatchPercent", "outfitMatchPercent"'));
      // A part not measured stays NULL.
      final other = PunchDb(rules: config(), checkedIn: true);
      await api(other, store().$1).punch(checkIn: false, latitude: 24, longitude: 89, accuracy: 5, selfie: selfie, outfitMatch: 80);
      expect(other.inserts.single['face'], isNull);
      expect(other.inserts.single['outfit'], 80);
      // Read back for the day.
      expect(day.punches.last.faceMatch, 71.23);
      expect(day.checkInPhotoKey, 'rtm-visits/e1/morning');
    });

    test('a picture that is not one, or too big, is refused before anything is uploaded', () async {
      final (files, uploads) = store();
      await expectLater(api(PunchDb(rules: config()), files).punch(checkIn: true, latitude: 24, longitude: 89, accuracy: 5, selfie: Uint8List.fromList([1, 2, 3])), throwsA(isA<AttendanceException>()));
      await expectLater(api(PunchDb(rules: config()), files).punch(checkIn: true, latitude: 24, longitude: 89, accuracy: 5, selfie: Uint8List(maxSelfieBytes + 1)..setAll(0, [0xFF, 0xD8, 0xFF])), throwsA(isA<AttendanceException>()));
      expect(uploads, isEmpty);
    });

    test('the config reads the photo match minimum, the clothes weight and the outlet minimum', () async {
      final day = await api(PunchDb(rules: config(minMatch: 70, weight: 55, minOutlets: 20), outlets: 12), null).today();
      expect(day.rules!.photoMatchMinPercent, 70);
      expect(day.rules!.outfitWeightPercent, 55);
      expect(day.rules!.minOutlets, 20);
      expect(day.outlets, 12);
      expect(day.fewOutlets, isTrue);
      expect(FieldDayApi.configFor, isNotNull);
    });
  });

  test('outlets covered: an order not cancelled, or a No Order with a photo, each outlet once, on the Dhaka day', () async {
    final db = PunchDb(outlets: 7);
    // 23 Dec 20:30 UTC is 24 Dec in Dhaka.
    expect(await FieldDayApi.outletsCovered(db.query, 'e1', DateTime.utc(2026, 12, 23, 20, 30)), 7);
    final sql = db.queries.single;
    expect(sql, contains('FROM rtm_orders WHERE "srId" = @employee AND "orderDate" = @day::date AND status::text <> \'CANCELLED\''));
    expect(sql, contains('FROM rtm_no_orders WHERE "srId" = @employee AND "orderDate" = @day::date AND "imageKey" IS NOT NULL'));
    expect(sql, contains('UNION'), reason: 'an outlet with both counts once');
    expect(sql, isNot(contains('UNION ALL')));
  });

  test('the selfie flow has no gallery or file picker', () {
    for (final path in ['lib/attendance/selfie/selfie_camera.dart', 'lib/attendance/selfie/selfie_matcher.dart', 'lib/attendance/attendance_view.dart', 'lib/attendance/field_day.dart']) {
      final code = File(path).readAsStringSync();
      expect(code, isNot(contains('ImageSource.gallery')), reason: path);
      expect(code, isNot(contains('FilePicker')), reason: path);
      expect(code, isNot(contains('image_picker')), reason: path);
    }
    expect(File('lib/attendance/selfie/selfie_camera.dart').readAsStringSync(), contains('CameraLensDirection.front'));
  });

  test('the overall photo match equals the ERP\'s photoMatch (attendance.service.ts)', () {
    // Cases worked out with the ERP's formula: Math.round((outfit * w + face * (1 - w)) * 100) / 100.
    expect(overallPhotoMatch(82.5, 91.25, 60), 87.75);
    expect(overallPhotoMatch(71.23, 88.01, 60), 81.3);
    expect(overallPhotoMatch(40, 30, 60), 34);
    expect(overallPhotoMatch(null, 80, 100), 80, reason: 'clothes only: the face is not needed');
    expect(overallPhotoMatch(75, null, 0), 75, reason: 'face only');
    expect(overallPhotoMatch(null, 80, 60), isNull, reason: 'a weighted part not measured: Photo not checked, Absent');
    expect(overallPhotoMatch(80, null, 60), isNull);
  });

  test('the raw measures map to the percentages through one function each', () {
    final none = scoresOf(const PhotoMeasure());
    expect((none.face, none.outfit), (null, null));
    final s = scoresOf(const PhotoMeasure(faceCosine: 0.70, histogram: 0.88, embedding: 0.85));
    expect((s.face, s.outfit), (100.0, 100.0));
    final low = scoresOf(const PhotoMeasure(faceCosine: 0.25, histogram: 0.45));
    expect((low.face, low.outfit), (0.0, 0.0));
    expect(scoresOf(const PhotoMeasure(histogram: 0.665)).outfit, 50, reason: 'colour alone without the texture model');
  });

  testWidgets('the photo match test screen measures two photos and shows the raw numbers with the percentages', (tester) async {
    final asked = <bool>[];
    await tester.pumpWidget(MaterialApp(
      home: PhotoMatchLab(
        minPercent: 70,
        take: (context, {required checkIn}) async {
          asked.add(checkIn);
          return selfie;
        },
        measure: (a, b) async => const PhotoMeasure(faceCosine: 0.70, histogram: 0.88, embedding: 0.85),
      ),
    ));
    await tester.tap(find.byKey(const Key('lab-photo-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lab-overall')), findsNothing, reason: 'two photos are needed');
    await tester.tap(find.byKey(const Key('lab-photo-1')));
    await tester.pumpAndSettle();
    expect(asked, [true, false]);
    await tester.scrollUntilVisible(find.byKey(const Key('lab-overall')), 200);
    expect(find.text('0.700'), findsOneWidget);
    expect(find.text('0.880'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('lab-overall'))).data, '100.00 %  ≥ 70 %');
  });

  group('the attendance screen', () {
    late GeolocatorPlatform before;
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    setUp(() {
      before = GeolocatorPlatform.instance;
      GeolocatorPlatform.instance = FakeGps();
      // The map keeps its tiles in the cache folder.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(paths, (_) async => Directory.systemTemp.path);
    });
    tearDown(() {
      GeolocatorPlatform.instance = before;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(paths, null);
    });

    AuthService auth(PunchDb db) => AuthService(db, ApiClient(baseUrl: 'http://erp.test'))..user = AppUser(id: 'u1', name: 'Rubel', phone: '017', role: 'USER', initials: 'R');

    Future<void> open(WidgetTester tester, PunchDb db, {required TakeSelfie take, SelfieMatcher? matcher, CloudinaryStore? files}) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      final a = auth(db);
      addTearDown(a.dispose);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: AttendanceView(auth: a, takeSelfie: take, matcher: matcher, store: files ?? store().$1))));
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Finder button(String label) => find.ancestor(of: find.text(label), matching: find.byType(FilledButton));

    Finder selfieButton() => find.byKey(const Key('take-selfie'));

    testWidgets('back in the app after an admin reset in the ERP: today is read again and the kept selfie is dropped', (tester) async {
      final db = PunchDb(rules: config(), checkedIn: true);
      await open(tester, db, matcher: FixedMatcher([const PhotoScores(face: 90, outfit: 90)]), take: (context, {required checkIn}) async => selfie);
      await tester.ensureVisible(selfieButton());
      await tester.tap(selfieButton());
      await settle(tester);
      expect(find.byKey(const Key('selfie-taken')), findsOneWidget);
      expect(find.text('Day Out'), findsOneWidget);

      // The ERP's Reset removes today's Day In while the app is in the background.
      db.checkedIn = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(find.byKey(const Key('selfie-taken')), findsNothing, reason: 'the Day Out selfie is not reused');
      expect(find.text('Take selfie for Day In'), findsOneWidget);
      expect(tester.widget<FilledButton>(button('Day In')).onPressed, isNull);
      expect(db.inserts, isEmpty);
    });

    testWidgets('Day Out after the Day In was reset in the ERP is refused cleanly, then Day In is offered again', (tester) async {
      final db = PunchDb(rules: config(), checkedIn: true);
      await open(tester, db, matcher: FixedMatcher([const PhotoScores(face: 90, outfit: 90)]), take: (context, {required checkIn}) async => selfie);
      await tester.ensureVisible(selfieButton());
      await tester.tap(selfieButton());
      await settle(tester);

      db.checkedIn = false; // reset in the ERP, the page still shows Day Out
      await tester.ensureVisible(button('Day Out'));
      await tester.tap(button('Day Out'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Day Out').last);
      await settle(tester);
      expect(db.inserts, isEmpty);
      expect(find.text('Give Day In first.'), findsOneWidget);
      expect(find.text('Take selfie for Day In'), findsOneWidget);
      expect(find.byKey(const Key('selfie-taken')), findsNothing);
    });

    testWidgets('Day In waits for the camera button: no photo, Day In is off; cancelled, nothing; taken, Day In saves it', (tester) async {
      final db = PunchDb(rules: config(minOutlets: 20), outlets: 3);
      final asked = <bool>[];
      Uint8List? answer;
      await open(tester, db, take: (context, {required checkIn}) async {
        asked.add(checkIn);
        expect(db.inserts, isEmpty, reason: 'the photo comes before the Day In');
        return answer;
      });
      expect(find.text('Outlets today: 3 / 20'), findsOneWidget);
      expect(find.text('Take selfie for Day In'), findsOneWidget);
      expect(tester.widget<FilledButton>(button('Day In')).onPressed, isNull, reason: 'no Day In before the photo');

      await tester.ensureVisible(selfieButton());
      await tester.tap(selfieButton());
      await settle(tester);
      expect(asked, [true]);
      expect(db.inserts, isEmpty);
      expect(tester.widget<FilledButton>(button('Day In')).onPressed, isNull);

      answer = selfie;
      await tester.tap(selfieButton());
      await settle(tester);
      expect(asked, [true, true]);
      expect(db.inserts, isEmpty, reason: 'taking the photo alone does not give Day In');
      expect(find.byKey(const Key('selfie-taken')), findsOneWidget);
      expect(find.byKey(const Key('retake-selfie')), findsOneWidget);

      await tester.ensureVisible(button('Day In'));
      await tester.tap(button('Day In'));
      await settle(tester);
      expect(asked, [true, true], reason: 'Day In uses the photo already taken');
      expect(db.inserts.single['kind'], 'CHECK_IN');
      expect(db.inserts.single['photo'], startsWith('rtm-visits/e1/'));
    });

    testWidgets('Day Out: the camera button warns on a poor match and offers a retake; the retaken photo is saved with its match', (tester) async {
      final db = PunchDb(rules: config(minMatch: 70, minOutlets: 20), checkedIn: true, outlets: 5);
      var shots = 0;
      final matcher = FixedMatcher([const PhotoScores(face: 40, outfit: 30), const PhotoScores(face: 82.5, outfit: 91.25)]);
      await open(tester, db, matcher: matcher, take: (context, {required checkIn}) async {
        expect(checkIn, isFalse);
        shots++;
        return selfie;
      });
      expect(tester.widget<FilledButton>(button('Day Out')).onPressed, isNull);
      await tester.ensureVisible(selfieButton());
      await tester.tap(selfieButton());
      await settle(tester);
      expect(find.byKey(const Key('photo-mismatch')), findsOneWidget);
      expect(find.textContaining('34 %'), findsOneWidget, reason: '30 × 0.6 + 40 × 0.4');
      await tester.tap(find.text('Retake').last);
      await settle(tester);
      expect(shots, 2);
      expect(matcher.calls, 2);
      expect(db.inserts, isEmpty);
      expect(find.byKey(const Key('selfie-taken')), findsOneWidget);

      await tester.ensureVisible(button('Day Out'));
      await tester.tap(button('Day Out'));
      await tester.pumpAndSettle();
      // Few outlets: told the day will be Absent, Day Out still allowed.
      expect(find.textContaining('You covered 5 of 20 outlets today'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Day Out').last);
      await settle(tester);
      expect(shots, 2);
      final row = db.inserts.single;
      expect(row['kind'], 'CHECK_OUT');
      expect(row['face'], 82.5);
      expect(row['outfit'], 91.25);
    });
  });

  test('the photo is compressed under 5 MB as an upright JPEG', () {
    final big = img.Image(width: 3000, height: 4000)..clear(img.ColorRgb8(20, 90, 200));
    final out = prepareSelfie(img.encodePng(big))!;
    expect(out.length, lessThanOrEqualTo(maxSelfieBytes));
    expect(isPicture(out), isTrue);
    final back = img.decodeJpg(out)!;
    expect(back.height, 1280);
    expect(back.width, 960);
    expect(debugDefaultTargetPlatformOverride, isNull);
    expect(Completer<void>().isCompleted, isFalse);
  });
}
