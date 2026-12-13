import 'dart:io';
import 'dart:math';

import 'package:android_id/android_id.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// This phone, as it is registered for attendance.
class ThisDevice {
  const ThisDevice({required this.id, required this.name, required this.platform});

  /// The phone's own ID: Android ID (kept across reinstalls), or iOS identifierForVendor.
  final String id;

  /// "REDMI Turbo 4 Pro (Xiaomi 24117RK2CC)".
  final String name;

  /// android or ios.
  final String platform;
}

/// Reads this phone's ID and name.
typedef DeviceReader = Future<ThisDevice> Function();

const _storage = FlutterSecureStorage();
const _fallbackKey = 'device_id';

/// This phone. When the platform gives no ID, one made here is kept in secure storage
/// (it is lost if the app is uninstalled, so the phone would need registering again).
Future<ThisDevice> readThisDevice() async {
  final info = DeviceInfoPlugin();
  String? id;
  var name = 'This phone';
  var platform = Platform.operatingSystem;
  try {
    if (Platform.isAndroid) {
      final a = await info.androidInfo;
      id = await const AndroidId().getId();
      final model = a.model.toLowerCase().startsWith(a.manufacturer.toLowerCase()) ? a.model : '${a.manufacturer} ${a.model}';
      // The name the owner sees in Settings ("REDMI Turbo 4 Pro"), with the model it is.
      name = a.name.trim().isNotEmpty && a.name.trim() != a.model ? '${a.name.trim()} ($model)' : model;
    } else if (Platform.isIOS) {
      final i = await info.iosInfo;
      id = i.identifierForVendor;
      name = i.modelName.isNotEmpty ? i.modelName : i.model;
    }
  } catch (_) {
    // Fall through to the kept ID.
  }
  if (id == null || id.trim().isEmpty) {
    id = await _storage.read(key: _fallbackKey);
    if (id == null) {
      final r = Random.secure();
      id = List.generate(16, (_) => r.nextInt(16).toRadixString(16)).join();
      await _storage.write(key: _fallbackKey, value: id);
    }
  }
  return ThisDevice(id: id.trim(), name: name.length > 150 ? name.substring(0, 150) : name, platform: platform);
}
