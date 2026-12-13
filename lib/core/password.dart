import 'dart:convert';
import 'dart:isolate';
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

/// PHC strings use base64 without padding.
Uint8List _b64(String s) => base64.decode(s.padRight((s.length + 3) ~/ 4 * 4, '='));
