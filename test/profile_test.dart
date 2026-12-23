import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bridge_one/auth/auth_service.dart';
import 'package:bridge_one/core/api_client.dart';
import 'package:bridge_one/core/cloudinary.dart';
import 'package:bridge_one/core/device.dart';
import 'package:bridge_one/core/password.dart';
import 'package:bridge_one/profile/profile_api.dart';
import 'package:bridge_one/profile/profile_photo.dart';
import 'package:bridge_one/profile/profile_screen.dart';
import 'package:bridge_one/widgets/animated_logo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_db.dart';

/// One user (u1, SR 30243) kept in memory; another account holds 01800000000.
class ProfileDb extends FakeDb {
  ProfileDb(this.hash);
  String hash;
  String name = 'SR-Bogura-Md. Abdul Momin';
  String phone = '01715974309';
  int webSessions = 2;
  String? email;
  String? imageKey;

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> p = const {}]) async {
    queries.add(sql);
    if (sql.contains('LEFT JOIN employees e ON e."userId" = u.id')) {
      return [
        {
          'id': 'u1',
          'name': name,
          'phone': phone,
          'role': 'STAFF',
          'isActive': true,
          'erpAccess': true,
          'status': 'ACTIVE',
          'isMaster': false,
          'allOffices': false,
          'createdAt': DateTime.utc(2025, 3, 1),
          'lastLoginAt': DateTime.utc(2026, 12, 12, 3, 5),
          'employeeId': 'e1',
          'employeeCode': '30243',
          'designation': 'Sales Representative',
          'department': 'Sales',

          'officialContact': null,
          'joiningDate': DateTime.utc(2025, 3, 12),
          'dateOfBirth': null,
          'bloodGroup': 'B+',
          'lineManager': 'Md. Karim',
          'supervisor': null,
          'isSR': true,
          'office': 'Bogura Depot',
          'officeAddress': 'Sherpur Road, Bogura',
          'businessUnit': 'Mariners Foods',
          'company': 'Mariners Group',
          'branches': 1,
          'roleName': 'Field Sales',
          'email': email,
        },
      ];
    }
    if (sql.contains('SELECT id, "createdAt", "expiresAt" FROM user_sessions')) {
      return [for (var i = 0; i < webSessions; i++) {'id': 's$i', 'createdAt': DateTime.utc(2026, 12, 13, 2), 'expiresAt': DateTime.utc(2026, 12, 14, 2)}];
    }
    if (sql.contains('DELETE FROM user_sessions')) {
      final n = webSessions;
      webSessions = 0;
      return [for (var i = 0; i < n; i++) {'id': 's$i'}];
    }
    if (sql.contains('SELECT 1 AS hit FROM users')) return p['phone'] == '01800000000' ? [{'hit': 1}] : const [];
    if (sql.contains('SELECT id, "profileImageKey" FROM employees')) return [{'id': 'e1', 'profileImageKey': imageKey}];
    if (sql.contains('UPDATE employees SET "profileImageKey" = @key')) {
      imageKey = p['key'] as String;
      return const [];
    }
    if (sql.contains('UPDATE employees SET "profileImageKey" = NULL')) {
      imageKey = null;
      return const [];
    }
    if (sql.contains('UPDATE employees SET email')) {
      email = p['email'] as String?;
      return const [];
    }
    if (sql.contains('UPDATE users SET name')) {
      name = p['name'] as String;
      phone = p['phone'] as String;
      return [{'id': 'u1'}];
    }
    if (sql.contains('SELECT "passwordHash"')) return [{'passwordHash': hash}];
    if (sql.contains('UPDATE users SET "passwordHash"')) hash = p['hash'] as String;
    return const [];
  }
}

void main() {
  late String oldHash;
  setUpAll(() async => oldHash = await hashPassword('old-password'));

  late Directory photos;

  /// The ERP's Cloudinary, kept in memory: files by public id. Only the preset "app-preset" may upload.
  final cloud = <String, Uint8List>{};
  http.Client fakeCloud() => MockClient((req) async {
        if (req.method == 'POST') {
          expect(req.url.toString(), 'https://api.cloudinary.com/v1_1/demo/raw/upload');
          final body = latin1.decode(req.bodyBytes);
          String field(String n) => RegExp('name="$n"\\r\\n\\r\\n([^\\r]*)').firstMatch(body)!.group(1)!;
          expect(body.contains('name="api_key"') || body.contains('name="signature"'), isFalse, reason: 'no secret in the app');
          if (field('upload_preset') != 'app-preset') return http.Response('{"error":{"message":"Upload preset not found"}}', 400);
          final id = field('public_id');
          final start = body.indexOf('filename="file"');
          cloud[id] = Uint8List.fromList(latin1.encode(body.substring(body.indexOf('\r\n\r\n', start) + 4, body.lastIndexOf('\r\n--'))));
          return http.Response('{"public_id":"$id","existing":false}', 200);
        }
        expect(req.url.host, 'res.cloudinary.com');
        final file = cloud[Uri.decodeFull(req.url.path.replaceFirst('/demo/raw/upload/', ''))];
        return file == null ? http.Response('', 404) : http.Response.bytes(file, 200);
      });
  final png = base64.decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

  setUp(() {
    photos = Directory.systemTemp.createTempSync('photos');
    ProfilePhotos.folder = () async => photos;
    cloud.clear();
    ProfilePhotos.store = CloudinaryStore(cloudName: 'demo', uploadPreset: 'app-preset', client: fakeCloud());
  });

  test('Cloudinary settings come from the env file, without a secret', () {
    expect(CloudinaryStore.fromJson({'CLOUDINARY_CLOUD_NAME': 'demo'}), isNull);
    final s = CloudinaryStore.fromJson({'CLOUDINARY_CLOUD_NAME': 'demo', 'CLOUDINARY_UPLOAD_PRESET': 'p', 'CLOUDINARY_FOLDER': '/erp/'})!;
    expect(s.folder, 'erp');
    expect(CloudinaryStore.fromJson({'CLOUDINARY_CLOUD_NAME': 'demo', 'CLOUDINARY_UPLOAD_PRESET': 'p'})!.folder, 'bridgeone');
    // Named as the ERP's CloudinaryStorage names files.
    expect(s.publicId('employees/e1/photo.v2'), 'erp/employees/e1/photo_v2');
    expect(s.fileUrl('employees/e1/photo-1').toString(), 'https://res.cloudinary.com/demo/raw/upload/erp/employees/e1/photo-1');
    expect(() => s.publicId('../secrets'), throwsA(isA<CloudinaryException>()));
  });

  test('a photo goes to Cloudinary and the employee record, and syncs to other phones', () async {
    final db = ProfileDb(oldHash);
    await ProfilePhotos.upload(db, 'u1', png);
    final key = db.imageKey!;
    expect(key, matches(RegExp(r'^employees/e1/photo-[0-9a-f]{32}$')));
    expect(cloud['bridgeone/$key'], png);
    expect((await ProfilePhotos.of('u1'))!.readAsBytesSync(), png);

    // Another phone (no copy yet) downloads it.
    for (final f in photos.listSync()) {
      f.deleteSync();
    }
    await ProfilePhotos.sync(db, 'u1');
    expect((await ProfilePhotos.of('u1'))!.readAsBytesSync(), png);

    // Removed: the employee has no photo, and the copy goes too.
    await ProfilePhotos.remove(db, 'u1');
    expect(db.imageKey, isNull);
    expect(await ProfilePhotos.of('u1'), isNull);

    // Set elsewhere (the website): synced in.
    db.imageKey = key;
    await ProfilePhotos.sync(db, 'u1');
    expect((await ProfilePhotos.of('u1'))!.readAsBytesSync(), png);
  });

  test('a photo is refused when Cloudinary is not set up or refuses it', () async {
    final db = ProfileDb(oldHash);
    ProfilePhotos.store = CloudinaryStore(cloudName: 'demo', uploadPreset: 'wrong', client: fakeCloud());
    await expectLater(ProfilePhotos.upload(db, 'u1', png), throwsA(isA<PhotoException>().having((e) => e.message, 'message', 'Could not upload the photo: Upload preset not found.')));
    ProfilePhotos.store = null;
    await expectLater(ProfilePhotos.upload(db, 'u1', png), throwsA(isA<PhotoException>().having((e) => e.message, 'message', startsWith('Photo upload is not set up yet'))));
    expect(db.imageKey, isNull);
  });
  tearDown(() {
    imageCache.clear();
    try {
      photos.deleteSync(recursive: true);
    } catch (_) {}
  });

  const phone = ThisDevice(id: 'phone-1', name: 'Test phone', platform: 'android');
  AuthService signedIn(ProfileDb db) => AuthService(db, ApiClient(), readDevice: () async => phone)
    ..user = AppUser(id: 'u1', name: db.name, phone: db.phone, role: 'STAFF', initials: 'SA', employeeCode: '30243');

/// Lets real work (file writes, the password hash) finish, a little at a time.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 150 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
  }

  void tall(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
  }

  test('no photo: the female picture for a woman, the male one otherwise', () {
    expect(ProfileAvatar.pictureFor('Female'), 'assets/app_icons/female-avatar.svg');
    expect(ProfileAvatar.pictureFor(' female '), 'assets/app_icons/female-avatar.svg');
    for (final g in ['Male', 'Other', '', null]) {
      expect(ProfileAvatar.pictureFor(g), 'assets/app_icons/male-avatar.svg');
    }
    // The gender is kept with the saved login.
    final u = AppUser(id: 'u1', name: 'Rina', phone: '017', role: 'STAFF', initials: 'R', employeeCode: '1', gender: 'Female');
    expect(AppUser.fromJson(u.toJson()).gender, 'Female');
  });

  test('a new password hash is the ERP form and checks out', () async {
    expect(oldHash, matches(RegExp(r'^\$argon2id\$v=19\$m=65536,t=3,p=4\$[A-Za-z0-9+/]{22}\$[A-Za-z0-9+/]{43}$')));
    expect(await verifyPassword(oldHash, 'old-password'), isTrue);
    expect(await verifyPassword(oldHash, 'old-passwor'), isFalse);
    expect(await hashPassword('old-password'), isNot(oldHash), reason: 'a new salt each time');
    final out = Platform.environment['HASH_OUT'];
    if (out != null) File(out).writeAsStringSync(oldHash);
  });

  test('password rules', () {
    String unmet(String current, String next) => ProfileApi.passwordRules(current, next).where((r) => !r.$2).map((r) => r.$1).join(', ');
    expect(unmet('old', ''), 'At least 8 characters, One number, One symbol, Different from your current password');
    expect(unmet('old', 'abcdefgh'), 'One number, One symbol');
    expect(unmet('old', 'abc#1'), 'At least 8 characters');
    expect(unmet('Sales#2026', 'Sales#2026'), 'Different from your current password');
    expect(unmet('old', 'Sales#2026'), '');
  });

  test('password: the current one is checked, the new one stored hashed, the website signed out', () async {
    final db = ProfileDb(oldHash);
    final api = ProfileApi(db, userId: 'u1');
    Matcher fails(String m) => throwsA(isA<ProfileException>().having((e) => e.message, 'message', m));
    await expectLater(api.changePassword(current: 'old-password', next: 'short'), fails('The new password needs: at least 8 characters.'));
    await expectLater(api.changePassword(current: 'old-password', next: 'newpassword'), fails('The new password needs: one number.'));
    await expectLater(api.changePassword(current: 'wrong-password', next: 'new-pass#26'), fails('Current password is incorrect.'));
    expect(db.hash, oldHash);
    expect(db.webSessions, 2);
    final hash = await api.changePassword(current: 'old-password', next: 'new-pass#26');
    expect(db.hash, hash);
    expect(await verifyPassword(db.hash, 'new-pass#26'), isTrue);
    expect(db.webSessions, 0);
  });

  test('a password changed elsewhere signs this phone out; changed here, it stays', () async {
    final db = ProfileDb(oldHash);
    final auth = signedIn(db);
    await auth.passwordChanged(oldHash); // as at sign-in
    await auth.refreshUser();
    expect(auth.signedIn, isTrue);

    // Changed on this phone: stays signed in.
    final hash = await ProfileApi(db, userId: 'u1').changePassword(current: 'old-password', next: 'new-pass#26');
    await auth.passwordChanged(hash);
    await auth.refreshUser();
    expect(auth.signedIn, isTrue);

    // Changed somewhere else: signed out.
    db.hash = oldHash;
    await auth.refreshUser();
    expect(auth.signedIn, isFalse);
    expect(auth.notice, 'Your password was changed. Sign in with the new password.');
  });

  test('name, mobile and email, with the mobile kept unique', () async {
    final db = ProfileDb(oldHash);
    final api = ProfileApi(db, userId: 'u1');
    Matcher fails(String m) => throwsA(isA<ProfileException>().having((e) => e.message, 'message', m));
    await expectLater(api.update(name: 'Momin', phone: '01800000000'), fails('Mobile number already in use.'));
    await expectLater(api.update(name: '  ', phone: '01711111111'), fails('Enter your name.'));
    await expectLater(api.update(name: 'Momin', phone: '01-abc'), fails('Enter a valid mobile number.'));
    await expectLater(api.update(name: 'Momin', phone: '01711111111', email: 'momin@'), fails('Enter a valid email address.'));
    await api.update(name: '  Md.  Abdul   Momin ', phone: ' 01711-111111 ', email: ' momin@mariners.com ');
    expect(db.name, 'Md. Abdul Momin');
    expect(db.phone, '01711111111');
    expect(db.email, 'momin@mariners.com');
    await api.update(name: 'Md. Abdul Momin', phone: '01711111111', email: '');
    expect(db.email, isNull);
  });

  test('a photo is a JPG or PNG of at most 1 MB', () {
    final jpg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, ...List.filled(100, 0)]);
    final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0]);
    expect(ProfilePhotos.check(jpg), jpg);
    expect(ProfilePhotos.check(png), png);
    expect(() => ProfilePhotos.check(Uint8List.fromList([0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 0, 0, 0])), throwsA(isA<PhotoException>()));
    final big = Uint8List(ProfilePhotos.maxBytes + 1)..setAll(0, [0xFF, 0xD8, 0xFF, 0xE0]);
    expect(() => ProfilePhotos.check(big), throwsA(isA<PhotoException>().having((e) => e.message, 'message', startsWith('The photo is larger than 1 MB'))));
  });

  testWidgets('the profile shows who I am, my details and security', (tester) async {
    tall(tester);
    final db = ProfileDb(oldHash);
    final auth = signedIn(db);
    await tester.pumpWidget(MaterialApp(home: ProfileScreen(auth: auth, onSignOut: () {})));
    await tester.pumpAndSettle();

    expect(find.text('My profile'), findsOneWidget);
    // No photo and no gender: the male picture, not initials.
    expect(find.byKey(const ValueKey('assets/app_icons/male-avatar.svg')), findsOneWidget);
    expect(find.text('SA'), findsNothing);
    expect(find.text('SR-Bogura-Md. Abdul Momin'), findsOneWidget);
    expect(find.text('ID : 30243'), findsOneWidget);
    expect(find.text('1 branch'), findsOneWidget);
    expect(find.text('—'), findsOneWidget);
    expect(find.text('01715974309'), findsOneWidget);
    expect(find.text('Mariners Group'), findsOneWidget);
    expect(find.text('Joined 12 Mar 2025'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Active sessions'), 200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('Active sessions'));
    await tester.pumpAndSettle();
    expect(find.text('Change password'), findsOneWidget);

    await tester.tap(find.text('Active sessions'));
    await tester.pumpAndSettle();
    expect(find.text('ERP WEBSITE (2)'), findsOneWidget);
    await tester.tap(find.text('Sign out of the ERP website'));
    await tester.pumpAndSettle();
    expect(db.webSessions, 0);
    expect(find.text('Not signed in on the ERP website.'), findsOneWidget);
  });

  testWidgets('edit profile: details, a photo, and what the administrator sets', (tester) async {
    tall(tester);
    final db = ProfileDb(oldHash);
    final auth = signedIn(db);
    final photo = base64.decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');
    final profile = await ProfileApi(db, userId: 'u1').load();
    String? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await Navigator.of(context).push<String>(MaterialPageRoute(
            builder: (_) => EditProfileScreen(auth: auth, api: ProfileApi(db, userId: 'u1'), profile: profile, pickPhoto: (_) async => photo),
          )),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Edit profile'), findsOneWidget);
    expect(find.text('A square photo works best. Up to 1 MB — JPG or PNG.'), findsOneWidget);
    expect(find.text('Your details'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Default branch'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Field Sales'), findsOneWidget);
    expect(find.text('Bogura Depot'), findsOneWidget);
    expect(find.text('30243'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Gallery'), -200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Gallery'));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('profile-name')), 'Md. Abdul Momin');
    await tester.enterText(find.byKey(const ValueKey('profile-email')), 'momin@mariners.com');
    await tester.tap(find.text('Save'));
    await until(tester, () => result != null);
    await tester.pumpAndSettle();

    expect(result, 'Profile saved.');
    expect(db.name, 'Md. Abdul Momin');
    expect(db.email, 'momin@mariners.com');
    expect(await tester.runAsync(() => ProfilePhotos.of('u1').then((f) => f?.readAsBytesSync())), photo);
    expect(db.imageKey, startsWith('employees/e1/photo-'));
    expect(cloud['bridgeone/${db.imageKey}'], photo);
  });

  testWidgets('change password: the button waits for the rules and a match', (tester) async {
    tall(tester);
    final db = ProfileDb(oldHash);
    final auth = signedIn(db);
    await tester.pumpWidget(MaterialApp(home: ChangePasswordScreen(auth: auth, api: ProfileApi(db, userId: 'u1'))));

    expect(find.text('You will stay signed in on this device. Your other devices will be signed out.'), findsOneWidget);
    expect(find.text('Forgot your current password? Ask your administrator to reset it.'), findsOneWidget);
    FilledButton update() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Update password'));
    expect(update().onPressed, isNull);

    await tester.enterText(find.byKey(const ValueKey('pw-current')), 'old-password');
    await tester.enterText(find.byKey(const ValueKey('pw-new')), 'new-pass#26');
    await tester.pump();
    expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(4));
    await tester.enterText(find.byKey(const ValueKey('pw-again')), 'new-pass#2');
    await tester.pump();
    expect(find.text('The passwords do not match.'), findsOneWidget);
    expect(update().onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('pw-again')), 'new-pass#26');
    await tester.pump();
    expect(update().onPressed, isNotNull);

    await tester.tap(find.text('Show passwords'));
    await tester.pump();
    expect(find.text('Hide passwords'), findsOneWidget);

    await tester.ensureVisible(find.text('Update password'));
    await tester.pump();
    await tester.tap(find.text('Update password'));
    await until(tester, () => db.webSessions == 0 && find.byType(LogoLoader).evaluate().isEmpty);
    await tester.pumpAndSettle();
    expect(await tester.runAsync(() => verifyPassword(db.hash, 'new-pass#26')), isTrue);
    expect(db.webSessions, 0);
  });
}
