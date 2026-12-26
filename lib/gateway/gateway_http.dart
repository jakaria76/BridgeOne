// Serves the gateway over HTTP (dart:io): the VPS program and the tests.
import 'dart:convert';
import 'dart:io';

import 'gateway.dart';

/// Requests bigger than this are refused (the app's largest is a few hundred KB).
const maxGatewayBody = 8 * 1024 * 1024;

/// Answers one HTTP request.
Future<void> serveGateway(Gateway gateway, HttpRequest request) async {
  final started = DateTime.now();
  final response = request.response;
  GatewayAnswer answer;
  try {
    Map<String, dynamic>? body;
    if (request.method == 'POST') {
      final bytes = <int>[];
      await for (final chunk in request) {
        bytes.addAll(chunk);
        if (bytes.length > maxGatewayBody) throw const FormatException('The request is too big.');
      }
      body = bytes.isEmpty ? null : jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    }
    // nginx passes the phone's address on.
    final ip = request.headers.value('x-real-ip') ?? request.connectionInfo?.remoteAddress.address ?? '';
    answer = await gateway.handle(request.method, request.uri.path, body, authorization: request.headers.value('authorization'), ip: ip);
  } on FormatException catch (e) {
    answer = GatewayAnswer.error(400, 'Bad request: ${e.message}');
  } catch (e) {
    stderr.writeln('${DateTime.now().toIso8601String()} ${request.uri.path}: $e');
    answer = GatewayAnswer.error(500, 'The server had a problem. Try again.');
  }
  try {
    response.statusCode = answer.status;
    response.headers.contentType = ContentType.json;
    response.write(jsonEncode(answer.body));
    await response.close();
  } catch (_) {
    // The phone went away.
  }
  final ms = DateTime.now().difference(started).inMilliseconds;
  if (answer.status >= 500 || ms > 5000) stdout.writeln('${started.toIso8601String()} ${request.method} ${request.uri.path} ${answer.status} $ms ms');
}
