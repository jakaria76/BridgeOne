import 'package:bridge_one/core/password.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Made by the ERP's own `argon2` package (same settings as every user's hash).
  const hash = r'$argon2id$v=19$m=65536,p=4,t=3$0QOCsy1dtiNXy6JK/R5TvA$S6TLbUzaK9oid/p154UULYmCOWqqDQ2Irf7G0C6eou8';

  test('accepts the right password', () async {
    expect(await verifyPassword(hash, 'Test-pass 123'), isTrue);
  });

  test('refuses a wrong password', () async {
    expect(await verifyPassword(hash, 'Test-pass 124'), isFalse);
  });

  test('refuses a malformed hash', () async {
    expect(await verifyPassword('not-a-hash', 'x'), isFalse);
  });
}
