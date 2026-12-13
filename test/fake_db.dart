import 'package:bridge_one/core/database.dart';

typedef FakeAnswer = List<Map<String, dynamic>> Function(String sql, Map<String, Object?> params);

/// A database that never connects: [answer] gives the rows for each query (none by default).
class FakeDb extends Database {
  FakeDb([FakeAnswer? answer])
      : _answer = answer ?? ((_, _) => const []),
        super(url: 'postgresql://test:test@db.test/test');

  final FakeAnswer _answer;
  final queries = <String>[];

  @override
  Future<List<Map<String, dynamic>>> query(String sql, [Map<String, Object?> params = const {}]) async {
    queries.add(sql);
    return _answer(sql, params);
  }

  /// The queries run one by one, as if in a transaction.
  @override
  Future<T> inTransaction<T>(Future<T> Function(Query q) fn) => fn(query);

  @override
  Future<bool> reachable() async => true;
}
