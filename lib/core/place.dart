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
