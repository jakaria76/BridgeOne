import 'dart:io';
import 'dart:math' show Random;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../core/cloudinary.dart';
import '../core/database.dart';

/// A photo that cannot be used, with the message to show.
class PhotoException implements Exception {
  PhotoException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The profile photo is the employee's photo in the ERP (Employee › profile image): the
/// file is kept on Cloudinary like every ERP file, and `employees."profileImageKey"` names
/// it, so the ERP's self-service portal shows the same photo. This phone keeps a copy, so
/// avatars show without the internet.
class ProfilePhotos {
  static const maxBytes = 1024 * 1024;

  /// The ERP's Cloudinary (set in main from env/db.env.json); null when not set up.
  static CloudinaryStore? store;

  /// Bumped whenever a photo is saved or removed, so every avatar shows the new one.
  static final changed = ValueNotifier<int>(0);

  /// Where the copies live; tests point it at a temporary folder.
  @visibleForTesting
  static Future<Directory> Function() folder = getApplicationDocumentsDirectory;

  static String _safe(String userId) => userId.replaceAll(RegExp(r'[^A-Za-z0-9-]'), '');
  static Future<File> _file(String userId) async => File('${(await folder()).path}/profile_photo_${_safe(userId)}.img');

  /// The ERP key of the copy kept on this phone.
  static Future<File> _keyFile(String userId) async => File('${(await folder()).path}/profile_photo_${_safe(userId)}.key');

  static Future<File?> of(String userId) async {
    try {
      final f = await _file(userId);
      return await f.exists() ? f : null;
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, dynamic>?> _employee(Query q, String userId) async => (await q('''
        SELECT id, "profileImageKey" FROM employees WHERE "userId" = @user ORDER BY "isActive" DESC LIMIT 1''', {'user': userId})).firstOrNull;

  static Future<void> _keep(String userId, Uint8List bytes, String key) async {
    await (await _file(userId)).writeAsBytes(bytes, flush: true);
    await (await _keyFile(userId)).writeAsString(key, flush: true);
    imageCache.clear();
    changed.value++;
  }

  static Future<void> _forget(String userId) async {
    for (final f in [await _file(userId), await _keyFile(userId)]) {
      if (await f.exists()) await f.delete();
    }
    imageCache.clear();
    changed.value++;
  }

  /// Brings this phone's copy in step with the ERP: the photo set on the website or on
  /// another phone is downloaded, a removed one is forgotten. Quiet when offline.
  static Future<void> sync(Database db, String userId) async {
    try {
      final key = (await _employee(db.query, userId))?['profileImageKey'] as String?;
      if (key == null || key.isEmpty) {
        if (await of(userId) != null) await _forget(userId);
        return;
      }
      final kf = await _keyFile(userId);
      if (await kf.exists() && await kf.readAsString() == key && await of(userId) != null) return;
      final bytes = await store?.get(key);
      if (bytes != null) await _keep(userId, bytes, key);
    } catch (e) {
      debugPrint('Could not sync the profile photo: $e');
    }
  }

  /// Uploads a new photo to the ERP's Cloudinary under a new key and sets it as the employee's photo.
  static Future<void> upload(Database db, String userId, Uint8List bytes) async {
    check(bytes);
    final cloud = store;
    if (cloud == null) throw PhotoException('Photo upload is not set up yet (Cloudinary). Ask your administrator.');
    final Map<String, dynamic>? employee;
    try {
      employee = await _employee(db.query, userId);
    } on DbException catch (e) {
      throw PhotoException(e.message);
    }
    if (employee == null) throw PhotoException('No employee record is linked to your account, so there is nowhere to keep a photo. Ask HR to link it.');
    final random = Random.secure();
    final id = [for (var i = 0; i < 16; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
    final key = 'employees/${employee['id']}/photo-$id';
    try {
      await cloud.put(key, bytes);
    } on CloudinaryException catch (e) {
      throw PhotoException(e.message);
    }
    try {
      await db.query('''UPDATE employees SET "profileImageKey" = @key, "updatedById" = @user, "updatedAt" = now() WHERE id = @id''', {'key': key, 'user': userId, 'id': employee['id']});
    } on DbException catch (e) {
      throw PhotoException(e.message);
    }
    try {
      await _keep(userId, bytes, key);
    } catch (e) {
      debugPrint('Could not keep a copy of the photo: $e');
      changed.value++;
    }
  }

  /// Removes the employee's photo in the ERP (the file stays on Cloudinary: the app may not delete files).
  static Future<void> remove(Database db, String userId) async {
    try {
      await db.query('''UPDATE employees SET "profileImageKey" = NULL, "updatedById" = @user, "updatedAt" = now() WHERE "userId" = @user AND "profileImageKey" IS NOT NULL''', {'user': userId});
    } on DbException catch (e) {
      throw PhotoException(e.message);
    }
    try {
      await _forget(userId);
    } catch (_) {}
  }

  /// Picks a photo from the camera or the gallery, made small enough to keep. Null when cancelled.
  static Future<Uint8List?> pick(ImageSource source, {ImagePicker? picker}) async {
    final XFile? x;
    try {
      x = await (picker ?? ImagePicker()).pickImage(source: source, maxWidth: 800, maxHeight: 800, imageQuality: 85, preferredCameraDevice: CameraDevice.front);
    } catch (e) {
      throw PhotoException(source == ImageSource.camera ? 'Could not open the camera. Allow camera access in Settings.' : 'Could not open the gallery. Allow photo access in Settings.');
    }
    if (x == null) return null;
    final bytes = await x.readAsBytes();
    return check(bytes);
  }

  /// A JPG or PNG of at most 1 MB.
  static Uint8List check(Uint8List bytes) {
    final jpg = bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;
    final png = bytes.length > 8 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47;
    if (!jpg && !png) throw PhotoException('Choose a JPG or PNG photo.');
    if (bytes.length > maxBytes) throw PhotoException('The photo is larger than 1 MB. Choose a smaller one.');
    return bytes;
  }
}

/// A round avatar: the profile photo when there is one, else the initials.
class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({super.key, required this.userId, required this.initials, this.gender, this.size = 84, this.preview, this.background, this.foreground = Colors.white, this.border});
  final String userId;

  /// Shown only if the picture cannot be drawn.
  final String initials;

  /// The ERP's gender: "Female" gets the female picture; anything else, or none, the male one.
  final String? gender;

  /// The picture for [gender] when there is no photo.
  static String pictureFor(String? gender) => (gender ?? '').trim().toLowerCase() == 'female' ? 'assets/app_icons/female-avatar.svg' : 'assets/app_icons/male-avatar.svg';
  final double size;

  /// A photo chosen but not saved yet.
  final Uint8List? preview;
  final Gradient? background;
  final Color foreground;
  final BoxBorder? border;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: ProfilePhotos.changed,
        builder: (context, version, _) => FutureBuilder<File?>(
          key: ValueKey(version),
          future: preview != null ? Future.value(null) : ProfilePhotos.of(userId),
          builder: (context, snap) {
            final ImageProvider? image = preview != null ? MemoryImage(preview!) : (snap.data != null ? FileImage(snap.data!) : null);
            return Container(
              width: size,
              height: size,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: image == null ? background : null,
                border: border,
                image: image == null ? null : DecorationImage(image: image, fit: BoxFit.cover),
              ),
              child: image == null
                  // The picture's own circle fills 84 % of it: drawn larger, so the circle fills the avatar.
                  ? ClipOval(
                      child: OverflowBox(
                        maxWidth: size / 0.84,
                        maxHeight: size / 0.84,
                        child: SvgPicture.asset(
                          pictureFor(gender),
                          key: ValueKey(pictureFor(gender)),
                          width: size / 0.84,
                          height: size / 0.84,
                          placeholderBuilder: (_) => SizedBox(width: size, height: size),
                          errorBuilder: (_, _, _) => Text(initials, style: TextStyle(fontSize: size * 0.36, fontWeight: FontWeight.w700, color: foreground)),
                        ),
                      ),
                    )
                  : null,
            );
          },
        ),
      );
}
