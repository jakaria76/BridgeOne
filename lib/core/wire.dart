// How query parameters and rows travel between the app and the database gateway (JSON).
//
// JSON alone would lose what the app relies on: a double that happens to be whole (2.0 would
// come back as the int 2), DateTimes, bytes, and JSON columns whose keys could look like tags.
// Those travel as small tagged objects: {"#": tag, "v": value}. Everything else is plain JSON.
import 'dart:convert';
import 'dart:typed_data';

import 'package:postgres/postgres.dart' show Interval, UndecodedBytes;

const _tag = '#';

/// [value] as plain JSON, tagging what JSON would change.
Object? toWire(Object? value) {
  if (value == null || value is bool || value is String || value is int) return value;
  if (value is double) return {_tag: 'f', 'v': value.isFinite ? value : value.toString()};
  if (value is DateTime) return {_tag: 't', 'v': value.microsecondsSinceEpoch, 'u': value.isUtc};
  if (value is Uint8List) return {_tag: 'b', 'v': base64Encode(value)};
  if (value is Duration) return {_tag: 'd', 'v': value.inMicroseconds};
  if (value is Interval) return {_tag: 'i', 'v': [value.months, value.days, value.microseconds]};
  if (value is Map) return {_tag: 'm', 'v': {for (final e in value.entries) '${e.key}': toWire(e.value)}};
  if (value is Iterable) return [for (final v in value) toWire(v)];
  // A type the driver does not decode (an enum column without ::text): its text.
  if (value is UndecodedBytes) return value.asString;
  // Anything else the database driver may hand back (an interval, a time, an unknown type).
  return value.toString();
}

/// The value [toWire] made.
Object? fromWire(Object? value) {
  if (value is List) return [for (final v in value) fromWire(v)];
  if (value is! Map) return value;
  final v = value['v'];
  return switch (value[_tag]) {
    'f' => v is num ? v.toDouble() : double.parse(v as String),
    't' => DateTime.fromMicrosecondsSinceEpoch((v as num).toInt(), isUtc: value['u'] == true),
    'b' => base64Decode(v as String),
    'd' => Duration(microseconds: (v as num).toInt()),
    'i' => Interval(months: ((v as List)[0] as num).toInt(), days: (v[1] as num).toInt(), microseconds: (v[2] as num).toInt()),
    'm' => <String, dynamic>{for (final e in (v as Map).entries) e.key as String: fromWire(e.value)},
    _ => throw FormatException('Unknown value on the wire: $value'),
  };
}

/// Lists of one type come back typed, as the database driver gives them (`List<String>` for a
/// text[] column), so casts like `as List<String>` keep working.
Object? typedList(Object? value) {
  if (value is! List || value.isEmpty) return value;
  if (value.every((e) => e is String)) return value.cast<String>();
  if (value.every((e) => e is int)) return value.cast<int>();
  if (value.every((e) => e is double)) return value.cast<double>();
  if (value.every((e) => e is bool)) return value.cast<bool>();
  if (value.every((e) => e is DateTime)) return value.cast<DateTime>();
  return value;
}

/// Parameters of one query, for the wire.
Map<String, Object?> paramsToWire(Map<String, Object?> params) => {for (final e in params.entries) e.key: toWire(e.value)};

/// Parameters of one query, from the wire.
Map<String, Object?> paramsFromWire(Map<String, dynamic>? params) => {for (final e in (params ?? const {}).entries) e.key: typedList(fromWire(e.value))};

/// Rows of one answer, for the wire: column names once, then each row's values.
Map<String, Object?> rowsToWire(List<Map<String, dynamic>> rows) {
  final columns = rows.isEmpty ? const <String>[] : rows.first.keys.toList();
  return {
    'c': columns,
    'r': [
      for (final row in rows) [for (final c in columns) toWire(row[c])],
    ],
  };
}

/// Rows of one answer, from the wire.
List<Map<String, dynamic>> rowsFromWire(Map<String, dynamic> body) {
  final columns = (body['c'] as List).cast<String>();
  return [
    for (final row in body['r'] as List)
      <String, dynamic>{for (var i = 0; i < columns.length; i++) columns[i]: typedList(fromWire((row as List)[i]))},
  ];
}
