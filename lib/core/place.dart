import 'dart:async';
import 'dart:math' as math;

import 'package:geocoding/geocoding.dart' show Geocoding, Placemark;
import 'package:geolocator/geolocator.dart';

/// A short street address for a position, from the phone's own geocoder; null when it has none.
Future<String?> placeOf(double lat, double lng) async {
  try {
    final marks = await Geocoding().placemarkFromCoordinates(lat, lng);
    return marks.isEmpty ? null : describePlace(marks.first);
  } catch (_) {
    return null;
  }
}

/// Up to three parts of a placemark: "House 12, Road 5, Uttara".
String? describePlace(Placemark m) {
  final parts = <String>[];
  for (final part in [m.name, m.street, m.subLocality, m.locality]) {
    final p = part?.trim() ?? '';
    // Skip plus codes ("7MJ9+QX") and repeats.
    if (p.isEmpty || p.contains('+') || parts.any((x) => x.contains(p) || p.contains(x))) continue;
    parts.add(p);
    if (parts.length == 3) break;
  }
  return parts.isEmpty ? null : parts.join(', ');
}

/// The phone's position (for a visit or a place): (lat, lng, accuracy m), or a message saying why there is none.
typedef Locator = Future<({double lat, double lng, double accuracy})> Function();

class LocationException implements Exception {
  LocationException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The phone's position. With [refuseMock], a fake (mock) location is refused.
Future<({double lat, double lng, double accuracy})> locateMe({bool refuseMock = false}) async {
  if (!await Geolocator.isLocationServiceEnabled()) throw LocationException('Location is off. Turn it on to continue.');
  var permission = await Geolocator.checkPermission();
  if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
  if (permission == LocationPermission.deniedForever) throw LocationException('Location permission is blocked. Allow it in the app settings to continue.');
  if (permission == LocationPermission.denied || permission == LocationPermission.unableToDetermine) throw LocationException('Allow location to continue.');
  try {
    final p = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 25)),
    );
    if (refuseMock && p.isMocked) throw LocationException('Your phone is using a fake (mock) location. Turn it off and try again.');
    return (lat: p.latitude, lng: p.longitude, accuracy: p.accuracy);
  } on LocationException {
    rethrow;
  } catch (_) {
    throw LocationException('Could not find your location. Move to an open place and try again.');
  }
}

/// One GPS reading: (lat, lng, accuracy m).
typedef Fix = ({double lat, double lng, double accuracy});

/// Listens to the GPS for up to [window] and returns the most accurate reading, stopping as
/// soon as one is within [goodEnough] m. A single reading can be ±15 m one moment and ±40 m
/// the next at the same spot; the best of several is steady. With [refuseMock], a fake
/// (mock) location is refused.
Future<Fix> locateBest({bool refuseMock = false, Duration window = const Duration(seconds: 12), double goodEnough = 10}) async {
  if (!await Geolocator.isLocationServiceEnabled()) throw LocationException('Location is off. Turn it on to continue.');
  var permission = await Geolocator.checkPermission();
  if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
  if (permission == LocationPermission.deniedForever) throw LocationException('Location permission is blocked. Allow it in the app settings to continue.');
  if (permission == LocationPermission.denied || permission == LocationPermission.unableToDetermine) throw LocationException('Allow location to continue.');
  final fixes = Geolocator.getPositionStream(locationSettings: const LocationSettings(accuracy: LocationAccuracy.best, distanceFilter: 0)).map((p) {
    if (refuseMock && p.isMocked) throw LocationException('Your phone is using a fake (mock) location. Turn it off and try again.');
    return (lat: p.latitude, lng: p.longitude, accuracy: p.accuracy);
  });
  try {
    return await bestFix(fixes, window: window, goodEnough: goodEnough);
  } on LocationException {
    rethrow;
  } catch (_) {
    throw LocationException('Could not find your location. Move to an open place and try again.');
  }
}

/// The most accurate of [fixes] within [window] (or the first within [goodEnough] m). With no
/// reading by then it waits up to [giveUp] for the first one.
Future<Fix> bestFix(Stream<Fix> fixes, {Duration window = const Duration(seconds: 12), double goodEnough = 10, Duration giveUp = const Duration(seconds: 25)}) async {
  Fix? best;
  final done = Completer<Fix>();
  void finish() {
    if (!done.isCompleted && best != null) done.complete(best);
  }

  final sub = fixes.listen(
    (f) {
      if (best == null || f.accuracy < best!.accuracy) best = f;
      if (f.accuracy <= goodEnough) finish();
    },
    onError: (Object e, StackTrace s) {
      if (!done.isCompleted) done.completeError(e, s);
    },
    onDone: () {
      if (best != null) {
        finish();
      } else if (!done.isCompleted) {
        done.completeError(LocationException('Could not find your location. Move to an open place and try again.'));
      }
    },
  );
  final soft = Timer(window, finish);
  final hard = Timer(giveUp, () {
    if (!done.isCompleted) done.completeError(LocationException('Could not find your location. Move to an open place and try again.'));
  });
  try {
    return await done.future;
  } finally {
    soft.cancel();
    hard.cancel();
    await sub.cancel();
  }
}

/// Meters between two points (haversine).
double fixDistance(Fix a, Fix b) {
  const r = 6371000.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(b.lat - a.lat), dLng = rad(b.lng - a.lng);
  final h = math.pow(math.sin(dLat / 2), 2) + math.cos(rad(a.lat)) * math.cos(rad(b.lat)) * math.pow(math.sin(dLng / 2), 2);
  return 2 * r * math.asin(math.sqrt(h));
}

/// A refreshed outlet pin: the new reading, unless it is less accurate than the one already
/// taken at the same spot (within both readings' error, or 50 m). Someone who walked to
/// another place gets the new reading.
Fix keepBetterFix(Fix? current, Fix next) {
  if (current == null || next.accuracy <= current.accuracy) return next;
  final samePlace = fixDistance(current, next) <= math.max(50, current.accuracy + next.accuracy);
  return samePlace ? current : next;
}

/// The GPS readings as they come, for a screen that keeps the best one while the user waits
/// at the outlet. With [refuseMock], a fake (mock) location is refused.
Stream<Fix> watchFixes({bool refuseMock = false}) async* {
  if (!await Geolocator.isLocationServiceEnabled()) throw LocationException('Location is off. Turn it on to continue.');
  var permission = await Geolocator.checkPermission();
  if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
  if (permission == LocationPermission.deniedForever) throw LocationException('Location permission is blocked. Allow it in the app settings to continue.');
  if (permission == LocationPermission.denied || permission == LocationPermission.unableToDetermine) throw LocationException('Allow location to continue.');
  yield* Geolocator.getPositionStream(locationSettings: const LocationSettings(accuracy: LocationAccuracy.best, distanceFilter: 0)).map((p) {
    if (refuseMock && p.isMocked) throw LocationException('Your phone is using a fake (mock) location. Turn it off and try again.');
    return (lat: p.latitude, lng: p.longitude, accuracy: p.accuracy);
  });
}

/// The division, district and localities (area, city) of a position, from the phone's own
/// geocoder ("Dhaka Division", "Dhaka", ["Gulshan", "Dhaka"]); null when it has none.
Future<({String? division, String? district, List<String?> localities})?> adminAreaOf(double lat, double lng) async {
  try {
    final marks = await Geocoding().placemarkFromCoordinates(lat, lng);
    if (marks.isEmpty) return null;
    final m = marks.first;
    return (division: m.administrativeArea, district: m.subAdministrativeArea, localities: [m.subLocality, m.locality, m.subAdministrativeArea]);
  } catch (_) {
    return null;
  }
}
