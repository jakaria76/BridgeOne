import 'dart:math';

import '../core/database.dart';
import 'outlet_api.dart';

/// How close the phone must be to the outlet to take its order.
const orderRadiusM = 50;

/// How accurate the GPS must be when an outlet's location is saved, so the 50 m rule is fair.
const outletPinAccuracyM = 25;

/// Great-circle distance in meters (as the ERP's field-day.service metersBetween).
double metersBetween(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371000.0;
  double rad(double d) => d * pi / 180;
  final dLat = rad(lat2 - lat1), dLng = rad(lng2 - lng1);
  final a = pow(sin(dLat / 2), 2) + cos(rad(lat1)) * cos(rad(lat2)) * pow(sin(dLng / 2), 2);
  return 2 * r * asin(sqrt(a));
}

/// Where the phone is relative to an outlet.
class OutletDistance {
  const OutletDistance({required this.outletName, required this.meters});
  final String outletName;
  final int meters;
  bool get inside => meters <= orderRadiusM;
}

/// The rule for taking an order: the phone must be within [orderRadiusM] of the outlet's
/// saved location. Retail Order calls [check] before an order is saved.
class OutletGeofence {
  OutletGeofence(this.db);
  final Database db;

  /// The distance to the outlet, or throws [OutletException] with what to do when the
  /// order cannot be taken here.
  Future<OutletDistance> check(String outletId, ({double lat, double lng, double accuracy}) at) async {
    final Map<String, dynamic>? o;
    try {
      o = (await db.query('SELECT name, latitude::float8 AS latitude, longitude::float8 AS longitude FROM rtm_outlets WHERE id = @id', {'id': outletId})).firstOrNull;
    } on DbException catch (e) {
      throw OutletException(e.message);
    }
    if (o == null) throw OutletException('Outlet not found.');
    return distance(o['name'] as String, o['latitude'] as double?, o['longitude'] as double?, at);
  }

  static OutletDistance distance(String name, double? lat, double? lng, ({double lat, double lng, double accuracy}) at) {
    if (lat == null || lng == null) throw OutletException('$name has no saved location. Set its location at the outlet first.');
    if (at.accuracy > orderRadiusM) throw OutletException('Your GPS is not accurate enough (±${at.accuracy.round()} m). Move to an open place and try again.');
    final d = OutletDistance(outletName: name, meters: metersBetween(lat, lng, at.lat, at.lng).round());
    if (!d.inside) throw OutletException('You are ${d.meters} m from $name. Go within $orderRadiusM m of the outlet to take its order.');
    return d;
  }
}
