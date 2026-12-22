import '../core/database.dart';
import 'access_api.dart' show AccessException;

/// A table of the ERP database, as the data editor lists it.
typedef DbTable = ({String name, int rows, bool keyed});

/// A column: its type as Postgres writes it, and what the form needs to know.
class DbColumn {
  const DbColumn({required this.name, required this.type, required this.category, this.required = false, this.defaultSql, this.auto = false, this.options, this.key = false});
  final String name;

  /// format_type(): `character varying(150)`, `timestamp(3) with time zone`, `"UserRole"`…
  final String type;

  /// pg_type.typcategory: B bool, N number, D date/time, S text, E enum, A array, U uuid/json…
  final String category;
  final bool required, auto, key;
  final String? defaultSql;

  /// The values of an enum.
  final List<String>? options;

  bool get isBool => category == 'B';
  bool get isNumber => category == 'N';
  bool get isDate => type == 'date';
  bool get isTime => category == 'D' && !isDate;
  bool get isJson => type == 'json' || type == 'jsonb';
  bool get isUuid => type == 'uuid';
  bool get long => isJson || category == 'A' || type == 'text';

  /// Shown, never changed here: passwords have their own pages.
  bool get secret => name.toLowerCase().contains('password') || name.toLowerCase().contains('secret') || name.toLowerCase().contains('token');
}

/// One page of rows: every value as text (null stays null).
typedef DataRows = ({List<DbColumn> columns, List<Map<String, String?>> rows, bool more});

/// The developer's data editor: any table of the ERP database, its rows read, added, changed and
/// deleted. Only a master login (a developer signed in to the CPanel) may use it; every change is
/// one transaction with its line in the ERP's audit log.
class DataApi {
  DataApi(this.db, {required this.userId, required this.userName});
  final Database db;
  final String userId, userName;

  static const pageSize = 50;

  /// Kept as they are: the ERP's own history and its migrations.
  static const readOnly = {'_prisma_migrations', 'audit_logs', 'user_access_history'};

  /// "name" with any quote doubled.
  static String ident(String name) => '"${name.replaceAll('"', '""')}"';
  static String table(String name) => 'public.${ident(name)}';

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DbException catch (e) {
      throw AccessException(e.message);
    }
  }

  Future<void> _needMaster(Query q) async {
    final r = (await q('SELECT "isMaster" AND "isActive" AS ok FROM users WHERE id::text = @id', {'id': userId})).firstOrNull;
    if (r?['ok'] != true) throw AccessException('Only a developer signed in to the CPanel can use the data editor.');
  }

  Future<List<DbTable>> tables() => _guard(() async {
        await _needMaster(db.query);
        return [
          for (final r in await db.query('''
            SELECT c.relname AS name, greatest(c.reltuples, 0)::bigint AS rows,
                   EXISTS (SELECT 1 FROM pg_index i WHERE i.indrelid = c.oid AND i.indisprimary) AS keyed
              FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
             WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p') ORDER BY c.relname'''))
            (name: r['name'] as String, rows: (r['rows'] as num).toInt(), keyed: r['keyed'] == true),
        ];
      });

  Future<List<DbColumn>> _columns(Query q, String name) async {
    final rows = await q('''
      SELECT a.attname AS name, format_type(a.atttypid, a.atttypmod) AS type, t.typcategory::text AS cat, a.attnotnull AS required,
             pg_get_expr(d.adbin, d.adrelid) AS def, (a.attidentity <> '' OR a.attgenerated <> '') AS auto,
             CASE WHEN t.typtype = 'e' THEN (SELECT string_agg(e.enumlabel, E'\\n' ORDER BY e.enumsortorder) FROM pg_enum e WHERE e.enumtypid = t.oid) END AS options,
             EXISTS (SELECT 1 FROM pg_index i WHERE i.indrelid = a.attrelid AND i.indisprimary AND a.attnum = ANY(i.indkey)) AS key
        FROM pg_attribute a JOIN pg_type t ON t.oid = a.atttypid
        LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
       WHERE a.attrelid = @t::text::regclass AND a.attnum > 0 AND NOT a.attisdropped ORDER BY a.attnum''', {'t': table(name)});
    if (rows.isEmpty) throw AccessException('There is no table $name.');
    return [
      for (final r in rows)
        DbColumn(
          name: r['name'] as String,
          type: r['type'] as String,
          category: r['cat'] as String? ?? 'S',
          required: r['required'] == true,
          defaultSql: r['def'] as String?,
          auto: r['auto'] == true,
          options: (r['options'] as String?)?.split('\n'),
          key: r['key'] == true,
        ),
    ];
  }

  /// A page of [name]'s rows, the last changed first when it keeps that; [search] looks in every column.
  Future<DataRows> rows(String name, {String search = '', int offset = 0}) => _guard(() async {
        await _needMaster(db.query);
        final columns = await _columns(db.query, name);
        final keys = [for (final c in columns) if (c.key) ident(c.name)];
        final order = [
          if (columns.any((c) => c.name == 'updatedAt')) '"updatedAt" DESC NULLS LAST',
          if (columns.any((c) => c.name == 'createdAt')) '"createdAt" DESC NULLS LAST',
          ...keys,
        ];
        final found = await db.query(
          'SELECT ${[for (final c in columns) '${ident(c.name)}::text AS ${ident(c.name)}'].join(', ')} FROM ${table(name)} t '
          "WHERE @q = '' OR t::text ILIKE '%' || @q || '%' ORDER BY ${order.isEmpty ? '1' : order.join(', ')} LIMIT ${pageSize + 1} OFFSET @offset",
          {'q': search.trim(), 'offset': offset},
        );
        return (
          columns: columns,
          rows: [for (final r in found.take(pageSize)) {for (final c in columns) c.name: r[c.name]?.toString()}],
          more: found.length > pageSize,
        );
      });

  static void _canChange(String name, List<DbColumn> columns) {
    if (readOnly.contains(name)) throw AccessException('$name is kept as it is: it is the ERP\'s own history.');
    if (!columns.any((c) => c.key)) throw AccessException('$name has no primary key, so a row cannot be picked out to change.');
  }

  /// `"id" = @k0::text::uuid AND …` for the row [row].
  static (String, Map<String, Object?>) _where(List<DbColumn> columns, Map<String, String?> row) {
    final keys = [for (final c in columns) if (c.key) c];
    return (
      [for (final (i, c) in keys.indexed) '${ident(c.name)} = @k$i::text::${c.type}'].join(' AND '),
      {for (final (i, c) in keys.indexed) 'k$i': row[c.name]},
    );
  }

  static String _keyText(List<DbColumn> columns, Map<String, String?> row) => [for (final c in columns) if (c.key) row[c.name] ?? ''].join('/');

  /// The UPDATE for the columns in [changes] (null: NULL); `updatedAt` is moved on when it is not one of them.
  static (String, Map<String, Object?>) updateSql(String name, List<DbColumn> columns, Map<String, String?> row, Map<String, String?> changes) {
    final byName = {for (final c in columns) c.name: c};
    final sets = <String>[], params = <String, Object?>{};
    for (final (i, MapEntry(:key, :value)) in changes.entries.indexed) {
      final c = byName[key];
      if (c == null || c.key || c.auto || c.secret) throw AccessException('$key cannot be changed here.');
      if (value == null) {
        sets.add('${ident(key)} = NULL');
      } else {
        sets.add('${ident(key)} = @v$i::text::${c.type}');
        params['v$i'] = value;
      }
    }
    final stamp = byName['updatedAt'];
    if (stamp != null && stamp.isTime && !changes.containsKey('updatedAt')) sets.add('"updatedAt" = now()');
    final (where, keys) = _where(columns, row);
    return ('UPDATE ${table(name)} SET ${sets.join(', ')} WHERE $where', {...params, ...keys});
  }

  /// The INSERT for [values] (null: left empty): an empty field takes the column's default; a uuid key without one
  /// gets a new id and createdAt/updatedAt the time now, as the ERP sets them.
  static (String, Map<String, Object?>) insertSql(String name, List<DbColumn> columns, Map<String, String?> values) {
    final cols = <String>[], vals = <String>[], params = <String, Object?>{};
    for (final c in columns) {
      final v = values[c.name];
      if (c.auto) continue;
      if (v != null) {
        cols.add(ident(c.name));
        vals.add('@v${params.length}::text::${c.type}');
        params['v${params.length}'] = v;
      } else if (c.defaultSql != null) {
        continue;
      } else if (c.key && c.isUuid) {
        cols.add(ident(c.name));
        vals.add('gen_random_uuid()');
      } else if ((c.name == 'createdAt' || c.name == 'updatedAt') && c.isTime) {
        cols.add(ident(c.name));
        vals.add('now()');
      } else if (c.required) {
        throw AccessException('Fill ${c.name}: it cannot be empty.');
      }
    }
    final keys = [for (final c in columns) if (c.key) '${ident(c.name)}::text AS ${ident(c.name)}'];
    return ('INSERT INTO ${table(name)} (${cols.join(', ')}) VALUES (${vals.join(', ')}) RETURNING ${keys.join(', ')}', params);
  }

  Future<void> _audit(Query q, String action, String name, String key) => q('''
        INSERT INTO audit_logs (id, feature, "actionType", "userId", "userName", method, path, "entityId", status, "userAgent")
        VALUES (gen_random_uuid(), 'CPanel Data', @action, @user, @userName, @method, @path, @key, 200, 'Bridge One Mobile (CPanel)')''', {
        'action': action,
        'user': userId,
        'userName': userName,
        'method': switch (action) { 'CREATE' => 'POST', 'DELETE' => 'DELETE', _ => 'PATCH' },
        'path': '/mobile-app/cpanel/data/$name',
        'key': key,
      });

  /// Saves [changes] to the row [row] of [name].
  Future<void> update(String name, Map<String, String?> row, Map<String, String?> changes) => _guard(() async {
        if (changes.isEmpty) return;
        await db.inTransaction((q) async {
          await _needMaster(q);
          final columns = await _columns(q, name);
          _canChange(name, columns);
          final (sql, params) = updateSql(name, columns, row, changes);
          final hit = await q('$sql RETURNING 1 AS hit', params);
          if (hit.length != 1) throw AccessException('This row is gone or was changed meanwhile. Open it again.');
          await _audit(q, 'UPDATE', name, _keyText(columns, row));
        });
      });

  /// Adds a row; gives its key.
  Future<String> insert(String name, Map<String, String?> values) => _guard(() async {
        return db.inTransaction((q) async {
          await _needMaster(q);
          final columns = await _columns(q, name);
          _canChange(name, columns);
          final (sql, params) = insertSql(name, columns, values);
          final r = (await q(sql, params)).single;
          final key = _keyText(columns, {for (final e in r.entries) e.key: e.value?.toString()});
          await _audit(q, 'CREATE', name, key);
          return key;
        });
      });

  /// Deletes the row [row] of [name]; rows of other tables that point to it stop it.
  Future<void> delete(String name, Map<String, String?> row) => _guard(() async {
        await db.inTransaction((q) async {
          await _needMaster(q);
          final columns = await _columns(q, name);
          _canChange(name, columns);
          final (where, params) = _where(columns, row);
          final hit = await q('DELETE FROM ${table(name)} WHERE $where RETURNING 1 AS hit', params);
          if (hit.length != 1) throw AccessException('This row is gone already.');
          await _audit(q, 'DELETE', name, _keyText(columns, row));
        });
      });
}
