import 'package:bridge_one/access/designation_group.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_db.dart';

void main() {
  test('a designation names the sales role group, as on the ERP', () {
    expect(designationGroup('SR'), 'SR');
    expect(designationGroup('Sales Representative'), 'SR');
    expect(designationGroup('TSM'), 'TSM');
    expect(designationGroup('Territory Sales Manager'), 'TSM');
    expect(designationGroup('DSM'), 'DSM/RSM');
    expect(designationGroup('RSM'), 'DSM/RSM');
    expect(designationGroup('Regional Sales Manager'), 'DSM/RSM');
    expect(designationGroup('NSM'), 'NSM');
    expect(designationGroup('National Sales Manager'), 'NSM');
    expect(designationGroup('Sr. Executive'), isNull);
    expect(designationGroup('Officer'), isNull);
    expect(designationGroup(null), isNull);
  });

  FakeDb groupsDb() => FakeDb((sql, _) => sql.contains('FROM permission_groups')
      ? [
          {'id': 'g-sr', 'name': 'SR'},
          {'id': 'g-tsm', 'name': 'TSM'},
          {'id': 'g-dsm', 'name': 'DSM/RSM'},
          {'id': 'g-nsm', 'name': 'NSM'},
        ]
      : const []);

  test('a new SR goes into the SR group', () async {
    final db = groupsDb();
    expect(await syncDesignationGroup(db.query, 'u1', 'SR'), 'g-sr');
    expect(db.queries.where((s) => s.startsWith('INSERT INTO user_permission_groups')), hasLength(1));
    expect(db.queries.where((s) => s.startsWith('DELETE')), isEmpty);
  });

  test('a promoted SR leaves SR for TSM', () async {
    final db = groupsDb();
    expect(await syncDesignationGroup(db.query, 'u1', 'TSM', previous: 'SR', changed: true), 'g-tsm');
    expect(db.queries.where((s) => s.startsWith('DELETE FROM user_permission_groups')), hasLength(1));
  });

  test('another designation touches nothing', () async {
    final db = groupsDb();
    expect(await syncDesignationGroup(db.query, 'u1', 'Officer'), isNull);
    expect(db.queries, isEmpty);
  });
}
