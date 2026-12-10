import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'config.dart';

/// An ERP answer that is not a success, with the message to show.
class ApiException implements Exception {
  ApiException(this.message, {this.status});
  final String message;
  final int? status;
  bool get unauthorized => status == 401;
  @override
  String toString() => message;
}

/// Talks to the Bridge One ERP API. Every call carries the login token as
/// `Authorization: Bearer <token>`, so the ERP applies the user's own permissions.
class ApiClient {
  ApiClient({String? baseUrl, http.Client? client}) : _base = baseUrl ?? AppConfig.erpUrl, _http = client ?? http.Client();

  final String _base;
  final http.Client _http;
  String? token;

  /// Called when the ERP says the login is no longer valid (expired or signed out elsewhere).
  void Function()? onUnauthorized;

  static const _timeout = Duration(seconds: 30);

  Uri _uri(String path, [Map<String, String>? query]) {
    final clean = Map.fromEntries((query ?? {}).entries.where((e) => e.value.isNotEmpty));
    return Uri.parse('$_base$path').replace(queryParameters: clean.isEmpty ? null : clean);
  }

  Map<String, String> get _headers => {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      };

  Future<dynamic> get(String path, {Map<String, String>? query}) => _send(() => _http.get(_uri(path, query), headers: _headers));

  Future<dynamic> post(String path, {Object? body}) => _send(() => _http.post(_uri(path), headers: _headers, body: jsonEncode(body ?? {})));

  Future<dynamic> put(String path, {Object? body}) => _send(() => _http.put(_uri(path), headers: _headers, body: jsonEncode(body ?? {})));

  /// A multipart POST: text [fields] plus one JPEG file (e.g. a check-in selfie).
  Future<dynamic> postMultipart(String path, {required Map<String, String> fields, required String fileField, required List<int> fileBytes, String fileName = 'photo.jpg'}) => _send(() async {
        final req = http.MultipartRequest('POST', _uri(path))
          ..headers.addAll({'Accept': 'application/json', if (token != null) 'Authorization': 'Bearer $token'})
          ..fields.addAll(fields)
          ..files.add(http.MultipartFile.fromBytes(fileField, fileBytes, filename: fileName));
        return http.Response.fromStream(await _http.send(req));
      });

  /// Whether the ERP answers at all (any HTTP reply counts, even "not signed in").
  Future<bool> reachable() async {
    try {
      await _http.get(_uri('/api/auth/me'), headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 8));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The ERP's address without the scheme, for display ("192.168.0.113:3000").
  String get host => Uri.parse(_base).authority;

  Future<dynamic> _send(Future<http.Response> Function() request) async {
    final http.Response res;
    try {
      res = await request().timeout(_timeout);
    } on TimeoutException {
      throw ApiException('The ERP did not answer in time. Check the internet and try again.');
    } on SocketException {
      throw ApiException('Cannot reach the ERP. Check the internet (or Wi-Fi) and try again.');
    } on http.ClientException {
      throw ApiException('Cannot reach the ERP. Check the internet (or Wi-Fi) and try again.');
    }

    final body = res.body.isEmpty ? null : _decode(res.body);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      // ERP list/detail routes wrap their result as { data: … }.
      return body is Map<String, dynamic> && body.length == 1 && body.containsKey('data') ? body['data'] : body;
    }
    if (res.statusCode == 401 && token != null) onUnauthorized?.call();
    throw ApiException(_messageOf(body) ?? 'Something went wrong (${res.statusCode}).', status: res.statusCode);
  }

  static dynamic _decode(String text) {
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }

  /// The ERP sends `{ error: "…" }` or `{ error: { message: "…" } }`.
  static String? _messageOf(dynamic body) {
    if (body is! Map) return null;
    final error = body['error'];
    if (error is String) return error;
    if (error is Map && error['message'] is String) return error['message'] as String;
    return null;
  }
}
