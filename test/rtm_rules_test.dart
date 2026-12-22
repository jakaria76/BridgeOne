import 'package:bridge_one/rtm/order_api.dart';
import 'package:flutter_test/flutter_test.dart';

/// RTM rules checked line by line against the ERP's code.
void main() {
  group('SR level layer (ERP layerRoles)', () {
    Map<String, dynamic> layer(String id, String code, String name, {bool territory = false, bool saved = false, bool sr = false}) => {
      'id': id,
      'code': code,
      'name': name,
      'isTerritory': territory,
      'saved': saved ? id : null,
      'isSrLevel': saved ? sr : null,
    };

    test('no roles saved: the Base Point layer, as the ERP works it out', () {
      expect(srLevelLayer([layer('n', 'NAT', 'National'), layer('t', 'TER', 'Territory', territory: true), layer('b', 'BP', 'Base Point'), layer('m', 'MKT', 'Market')]), 'b');
    });

    test('no roles saved and no Base Point: the customer (territory) layer', () {
      expect(srLevelLayer([layer('n', 'NAT', 'National'), layer('t', 'TER', 'Territory', territory: true), layer('m', 'MKT', 'Market')]), 't');
    });

    test('a Base Point found by its name too', () {
      expect(srLevelLayer([layer('n', 'NAT', 'National'), layer('x', 'X1', ' base point ')]), 'x');
    });

    test('roles saved: the first layer saved as SR level, never the worked-out one', () {
      expect(srLevelLayer([layer('n', 'NAT', 'National', saved: true), layer('b', 'BP', 'Base Point', saved: true), layer('r', 'RTE', 'Route', saved: true, sr: true)]), 'r');
    });

    test('roles saved but none at SR level: no SR layer', () {
      expect(srLevelLayer([layer('n', 'NAT', 'National', saved: true), layer('b', 'BP', 'Base Point')]), isNull);
    });

    test('no layers: none', () => expect(srLevelLayer(const []), isNull));
  });
}
