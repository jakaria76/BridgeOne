import 'dart:convert';
import 'dart:isolate';
import 'dart:math' show Random;
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// Checks a password against an ERP password hash: argon2 in PHC form, as the ERP's
/// `argon2` package writes it (`$argon2id$v=19$m=65536,t=3,p=4$<salt>$<hash>`).
///
/// The hash takes a second or two on a phone, so it runs on a separate isolate.
Future<bool> verifyPassword(String phc, String password) => Isolate.run(() => _verify(phc, password));

bool _verify(String phc, String password) {
  final parts = phc.split(r'$');
  // ['', 'argon2id', 'v=19', 'm=..,t=..,p=..', salt, hash]
  if (parts.length != 6) return false;
  final type = switch (parts[1]) {
    'argon2id' => Argon2Parameters.ARGON2_id,
    'argon2i' => Argon2Parameters.ARGON2_i,
    'argon2d' => Argon2Parameters.ARGON2_d,
    _ => null,
  };
  if (type == null) return false;
  final version = int.tryParse(parts[2].replaceFirst('v=', '')) ?? 0x13;
  final params = {
    for (final kv in parts[3].split(','))
      if (kv.contains('=')) kv.split('=')[0]: int.tryParse(kv.split('=')[1]) ?? 0,
  };
  final salt = _b64(parts[4]);
  final expected = _b64(parts[5]);

  final gen = Argon2BytesGenerator()
    ..init(Argon2Parameters(
      type,
      salt,
      version: version == 0x10 ? Argon2Parameters.ARGON2_VERSION_10 : Argon2Parameters.ARGON2_VERSION_13,
      iterations: params['t'] ?? 3,
      memory: params['m'] ?? 65536,
      lanes: params['p'] ?? 4,
      desiredKeyLength: expected.length,
    ));
  final actual = gen.process(Uint8List.fromList(utf8.encode(password)));

  // Constant-time compare.
  if (actual.length != expected.length) return false;
  var diff = 0;
  for (var i = 0; i < actual.length; i++) {
    diff |= actual[i] ^ expected[i];
  }
  return diff == 0;
}

/// An ERP password hash for [password], as the ERP's `argon2.hash` writes it: argon2id,
/// 64 MiB, 3 passes, 4 lanes, a 16-byte random salt and a 32-byte hash, in PHC form.
Future<String> hashPassword(String password) {
  final random = Random.secure();
  final salt = Uint8List.fromList([for (var i = 0; i < 16; i++) random.nextInt(256)]);
  return Isolate.run(() => _hash(password, salt));
}

String _hash(String password, Uint8List salt) {
  final gen = Argon2BytesGenerator()
    ..init(Argon2Parameters(Argon2Parameters.ARGON2_id, salt, version: Argon2Parameters.ARGON2_VERSION_13, iterations: 3, memory: 65536, lanes: 4, desiredKeyLength: 32));
  final hash = gen.process(Uint8List.fromList(utf8.encode(password)));
  String b64(Uint8List b) => base64.encode(b).replaceAll('=', '');
  return '\$argon2id\$v=19\$m=65536,t=3,p=4\$${b64(salt)}\$${b64(hash)}';
}

/// A short fingerprint of a password hash, kept on the phone to notice a password changed
/// elsewhere without keeping the hash itself.
String passwordStamp(String phc) {
  final digest = SHA256Digest().process(Uint8List.fromList(utf8.encode(phc)));
  return base64.encode(digest).substring(0, 22);
}

/// PHC strings use base64 without padding.
Uint8List _b64(String s) => base64.decode(s.padRight((s.length + 3) ~/ 4 * 4, '='));
