import '../core/api_client.dart';

/// The SR Attendance Config rules that apply to the signed-in employee (set in the ERP).
class CheckInRules {
  CheckInRules.fromJson(Map<String, dynamic> j)
      : inTime = j['inTime'] as String?,
        outTime = j['outTime'] as String?,
        checkInPlace = j['checkInPlace'] as String? ?? 'ANYWHERE',
        radiusM = (j['radiusM'] as num?)?.toInt(),
        outsideAction = j['outsideAction'] as String?,
        maxAccuracyM = (j['maxAccuracyM'] as num?)?.toInt(),
        selfieOnCheckIn = j['selfieOnCheckIn'] == true,
        selfieOnCheckOut = j['selfieOnCheckOut'] == true;

  final String? inTime;
  final String? outTime;

  /// ANYWHERE, FIXED_POINT or NEAR_OUTLET.
  final String checkInPlace;
  final int? radiusM;

  /// BLOCK or FLAG, outside the radius.
  final String? outsideAction;
  final int? maxAccuracyM;
  final bool selfieOnCheckIn;
  final bool selfieOnCheckOut;
}

/// A check-in or check-out made today.
class Punch {
  Punch.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        checkIn = j['kind'] == 'CHECK_IN',
        at = DateTime.parse(j['at'] as String).toLocal(),
        latitude = (j['latitude'] as num?)?.toDouble(),
        longitude = (j['longitude'] as num?)?.toDouble(),
        distanceM = (j['distanceM'] as num?)?.toInt(),
        outOfArea = j['outOfArea'] == true;

  final String id;
  final bool checkIn;
  final DateTime at;
  final double? latitude;
  final double? longitude;
  final int? distanceM;
  final bool outOfArea;
}

/// Today's attendance of the signed-in employee, from the ERP's My Field Day.
class FieldDay {
  FieldDay.fromJson(Map<String, dynamic> j)
      : linked = j['employee'] != null,
        checkedIn = j['checkIn'] != null,
        checkedOut = j['checkOut'] != null,
        punches = [for (final p in (j['punches'] as List? ?? const [])) Punch.fromJson(p as Map<String, dynamic>)],
        rules = j['rules'] == null ? null : CheckInRules.fromJson(j['rules'] as Map<String, dynamic>);

  /// False when this login is not linked to an employee in the ERP.
  final bool linked;
  final bool checkedIn;
  final bool checkedOut;
  final List<Punch> punches;
  final CheckInRules? rules;

  /// What the next punch is: check in, check out, or nothing (the day is done).
  bool get canCheckIn => linked && !checkedIn;
  bool get canCheckOut => linked && checkedIn && !checkedOut;
  bool get needsSelfie => canCheckIn ? (rules?.selfieOnCheckIn ?? false) : (rules?.selfieOnCheckOut ?? false);
}

/// Reads and records today's attendance through the ERP (`/api/ess/field-day`).
class FieldDayApi {
  FieldDayApi(this.api);
  final ApiClient api;

  static const _path = '/api/ess/field-day';

  Future<FieldDay> today() async => FieldDay.fromJson(await api.get(_path) as Map<String, dynamic>);

  /// Checks in or out at the given position; the ERP applies the accuracy, place and selfie rules.
  Future<FieldDay> punch({required bool checkIn, required double latitude, required double longitude, required double accuracy, List<int>? selfie}) async {
    final fields = {
      'kind': checkIn ? 'CHECK_IN' : 'CHECK_OUT',
      'latitude': '$latitude',
      'longitude': '$longitude',
      'accuracy': accuracy.toStringAsFixed(1),
    };
    final result = selfie == null
        ? await api.post(_path, body: fields)
        : await api.postMultipart(_path, fields: fields, fileField: 'photo', fileBytes: selfie, fileName: 'selfie.jpg');
    return FieldDay.fromJson(result as Map<String, dynamic>);
  }
}
