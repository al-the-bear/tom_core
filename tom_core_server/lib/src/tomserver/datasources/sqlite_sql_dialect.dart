import 'canonical_ddl.dart';
import 'sql_datasource.dart';
import 'sql_dialects.dart';

/// The SQL dialect for SQLite (3.35 and later: `RETURNING`, `DROP COLUMN`).
///
/// Nothing looks it up: the SQLite driver — `SqliteDatasource` in
/// `tom_core_datasource_sqlite`, kept out of this package because the native
/// library it bundles would ride along in every server — returns an instance
/// from its `sqlDialect`, and everything that renders SQL asks its data
/// source. It lives here, beside the MariaDB and PostgreSQL dialects, so the
/// framework's reference migrations are generated in SQLite's words as well
/// (`migrations_sqlite`) and the dialect is tested without the driver.
///
/// ## The canonical types, in SQLite's words
///
/// SQLite stores any value in any column and reads a declared type only for
/// its affinity, so the canonical types are kept as declared — `VARCHAR(191)`,
/// `DATETIME(6)`, `TINYINT(1)` — and read back as declared by the catalogue,
/// which keeps the live schema check comparing the same names. What SQLite
/// cannot read is translated:
///
/// | Declared | Stored as | Why |
/// | -------- | --------- | --- |
/// | `ENUM(…)` | `VARCHAR(255)` with a `CHECK` | a type name takes no string arguments |
/// | `… AUTO_INCREMENT`, the primary key | `INTEGER PRIMARY KEY AUTOINCREMENT` | only the row id numbers itself; the separate `PRIMARY KEY (…)` is left out |
/// | `… AUTO_INCREMENT`, not the primary key | `NOT NULL DEFAULT 0`, numbered from the row id by a trigger ([rowNumbering]) | |
/// | `UNSIGNED`, `ZEROFILL`, `COMMENT`, `CHARACTER SET`, `COLLATE`, `ON UPDATE CURRENT_TIMESTAMP`, table options | dropped | SQLite compares text by code unit already — the binary collation |
/// | an inline `KEY` / `INDEX` | `CREATE INDEX IF NOT EXISTS` after the table | an index name is database-wide, so it is prefixed with its table unless it names it |
///
/// Instants are text in the `DATETIME(6)` convention (`sqlInstant`), which
/// sorts and compares as the instants do.
///
/// ## One database, one schema
///
/// A SQLite database is one file with one schema (`main`); there is no
/// server to hold a second database or schema beside it. Shared tenancy works
/// — the tenants' rows side by side in the one schema — while schema and
/// database isolation, and a tenant type's own shared schema, are refused:
/// the tenancy asks [supportsSchemas] before it provisions a tenant
/// (`tenancy.config.isolation_unsupported`), and [createSchema],
/// [dropSchema], [dropDatabase] and [schemaSetting] refuse with
/// `error.datasource.sqlite.no_schemas`.
///
/// ## Statements
///
/// Literals take single quotes doubled and a backslash as itself; truth values
/// are `1`/`0`. `ON CONFLICT … DO UPDATE` / `DO NOTHING` and `RETURNING`
/// render the conflicting writes; MariaDB's `REPLACE` and `INSERT IGNORE` are
/// SQLite's `INSERT OR REPLACE` / `INSERT OR IGNORE`, which supersede a row on
/// any unique key as MariaDB's do. A trigger's `BEGIN … END` body is one
/// statement ([triggerBlocks]).
class SqliteSqlDialect extends TomStandardSqlDialect {
  /// A string literal: single quotes doubled, a backslash as itself.
  @override
  SqlString text(String text) => "'${text.replaceAll("'", "''")}'";

  /// `1` or `0`: a truth value is bound as `1`/`0` on every database.
  @override
  SqlString boolOp(bool value) => value ? '1' : '0';

  @override
  bool get backslashEscapes => false;

  @override
  bool get triggerBlocks => true;

  @override
  bool get autoIncrementOnlyAsKey => true;

  /// SQLite declares no index inside `CREATE TABLE`; only uniqueness.
  @override
  bool get declaresIndexesInline => false;

  /// `TINYINT(1)` is a truth value, as on MariaDB, whose spelling the
  /// framework's tables keep here.
  @override
  TomSqlTypeFamily typeFamily(String sqlType) {
    if (baseTypeName(sqlType) == 'TINYINT') {
      final arguments = typeArguments(sqlType);
      if (arguments.length == 1 && arguments.first == '1') {
        return TomSqlTypeFamily.boolean;
      }
    }
    return super.typeFamily(sqlType);
  }

  @override
  String columnType(String canonicalType) =>
      baseTypeName(canonicalType) == 'ENUM' ? 'VARCHAR(255)' : canonicalType;

  /// An auto-increment column is the row id: `INTEGER PRIMARY KEY
  /// AUTOINCREMENT`, which never reuses a number.
  @override
  SqlString columnDefinition({
    required String name,
    required String type,
    required bool nullable,
    String? defaultValue,
    bool autoIncrement = false,
    int nameWidth = 0,
    int typeWidth = 0,
  }) {
    if (autoIncrement) {
      return '${name.padRight(nameWidth)} INTEGER PRIMARY KEY AUTOINCREMENT';
    }
    final buffer = StringBuffer()
      ..write(name.padRight(nameWidth))
      ..write(' ')
      ..write(columnType(type).padRight(typeWidth))
      ..write(' ')
      ..write(nullable ? 'NULL' : 'NOT NULL');
    if (defaultValue != null) buffer.write(' DEFAULT $defaultValue');
    return buffer.toString();
  }

  @override
  SqlString keyDefinition(
    String name,
    List<String> columns, {
    required bool unique,
  }) => 'CONSTRAINT $name UNIQUE (${columns.join(', ')})';

  /// A trigger numbering [column] from the row id after each insert that
  /// leaves it `0` — its default. A row id only grows while the table's
  /// newest row stands, so a later row gets a higher number, as MariaDB's
  /// `AUTO_INCREMENT` gives it.
  @override
  List<SqlString> rowNumbering(String table, String column) => [
    'CREATE TRIGGER IF NOT EXISTS ${table}_${column}_number '
        'AFTER INSERT ON $table FOR EACH ROW WHEN NEW.$column = 0 '
        'BEGIN UPDATE $table SET $column = NEW.rowid '
        'WHERE rowid = NEW.rowid; END',
  ];

  /// `INSERT OR IGNORE` for an ignored conflict.
  @override
  SqlString insertInto(
    String table,
    Map<String, String> values, {
    bool ignoreConflict = false,
  }) =>
      '${ignoreConflict ? 'INSERT OR IGNORE' : 'INSERT'} INTO $table '
      '(${values.keys.join(', ')}) VALUES (${values.values.join(', ')})';

  /// `INSERT OR REPLACE`: like MariaDB's `REPLACE`, it deletes every row the
  /// new one collides with on its primary key or any unique key, in one
  /// statement.
  @override
  List<SqlString> replaceInto(
    String table,
    Map<String, String> values, {
    required List<String> primaryKey,
    List<List<String>> uniqueKeys = const [],
  }) => [
    'INSERT OR REPLACE INTO $table (${values.keys.join(', ')}) '
        'VALUES (${values.values.join(', ')})',
  ];

  /// `INSERT … ON CONFLICT (<key>) DO UPDATE SET <column> = excluded.<column>`,
  /// with `RETURNING <key column>` when one is asked for.
  @override
  SqlString upsert(
    String table,
    Map<String, String> values, {
    required List<String> conflictKey,
    required List<String> updateColumns,
    String? keyColumn,
  }) {
    final update = updateColumns.isEmpty
        ? 'DO NOTHING'
        : 'DO UPDATE SET '
              '${updateColumns.map((c) => '$c = excluded.$c').join(', ')}';
    return 'INSERT INTO $table (${values.keys.join(', ')}) '
        'VALUES (${values.values.join(', ')}) '
        'ON CONFLICT (${conflictKey.join(', ')}) $update'
        '${keyColumn == null ? '' : ' RETURNING $keyColumn'}';
  }

  @override
  SqlString incrementCounter(
    String table,
    Map<String, String> values,
    String counter, {
    required List<String> conflictKey,
  }) =>
      'INSERT INTO $table (${[...values.keys, counter].join(', ')}) '
      'VALUES (${[...values.values, '1'].join(', ')}) '
      'ON CONFLICT (${conflictKey.join(', ')}) '
      'DO UPDATE SET $counter = $table.$counter + 1 RETURNING $counter';

  /// [insert] with `RETURNING <key column>`, so the key comes back whether the
  /// row numbered itself or not.
  @override
  SqlString returningKey(String insert, String keyColumn) =>
      '$insert RETURNING $keyColumn';

  /// The refusal of a second schema or database on SQLite.
  static TomSqlDatasourceException noSchemas(String operation) =>
      TomSqlDatasourceException(
        'error.datasource.sqlite.no_schemas',
        'SQLite has one schema per database file, so $operation is not '
            'possible: a SQLite deployment serves shared tenants only, not '
            'schema- or database-isolated ones.',
        parameters: {'operation': operation},
      );

  @override
  bool get supportsSchemas => false;

  @override
  SqlString createSchema(String name) => throw noSchemas('creating a schema');

  @override
  SqlString dropSchema(String name) => throw noSchemas('dropping a schema');

  @override
  SqlString dropDatabase(String name) => throw noSchemas('dropping a database');

  @override
  String get schemaSetting => throw noSchemas('pointing at another schema');

  /// SQLite's one schema of the database file.
  @override
  SqlString get currentSchema => "'main'";

  /// The clock of the process SQLite runs in, in UTC, to the millisecond.
  @override
  SqlString get currentUtcInstantText => "strftime('%Y-%m-%d %H:%M:%f', 'now')";

  @override
  SqlString get tableExistsQuery =>
      "SELECT COUNT(*) AS count FROM sqlite_master "
      "WHERE type = 'table' AND LOWER(name) = :table";

  /// `pragma_table_info` in MariaDB's column shape: the declared type in
  /// lower case (`varchar(191)`), a column of the primary key `PRI` and not
  /// nullable.
  @override
  SqlString get tableColumnsQuery =>
      'SELECT name AS column_name, LOWER(type) AS column_type, '
      "CASE WHEN \"notnull\" = 1 OR pk > 0 THEN 'NO' ELSE 'YES' END "
      'AS is_nullable, '
      "CASE WHEN pk > 0 THEN 'PRI' ELSE '' END AS column_key "
      'FROM pragma_table_info(:table) ORDER BY cid';

  /// The declared type's name in lower case, without its arguments.
  @override
  SqlString get columnTypesQuery =>
      'SELECT name AS name, '
      "LOWER(CASE WHEN instr(type, '(') > 0 "
      "THEN substr(type, 1, instr(type, '(') - 1) ELSE type END) AS type "
      'FROM pragma_table_info(:table) ORDER BY cid';

  /// The triggers of the table from `sqlite_master`, their timing and event
  /// read from the statement that created them.
  @override
  SqlString get guardTriggersQuery =>
      'SELECT name AS trigger_name, '
      "CASE WHEN UPPER(sql) LIKE '%' || :timing || ' UPDATE%' THEN 'UPDATE' "
      "WHEN UPPER(sql) LIKE '%' || :timing || ' DELETE%' THEN 'DELETE' "
      "ELSE 'INSERT' END AS event_manipulation "
      "FROM sqlite_master WHERE type = 'trigger' AND tbl_name = :table "
      "AND UPPER(sql) LIKE '%' || :timing || ' %'";

  /// A trigger raising [message] — `SELECT RAISE(ABORT, …)` — on every
  /// [event] of [table].
  @override
  List<SqlString> rejectingTrigger({
    required String name,
    required String table,
    required String event,
    required String message,
  }) => [
    'CREATE TRIGGER IF NOT EXISTS $name BEFORE $event ON $table '
        "FOR EACH ROW BEGIN SELECT RAISE(ABORT, '${message.replaceAll("'", "''")}'); END",
  ];

  @override
  SqlString quoteIdentifier(String identifier) =>
      '"${identifier.replaceAll('"', '""')}"';

  /// The canonical [statement] in SQLite's words.
  ///
  /// * `CREATE TABLE`: each column as [columnType] reads it — an
  ///   `AUTO_INCREMENT` primary key as `INTEGER PRIMARY KEY AUTOINCREMENT`
  ///   (its `PRIMARY KEY (…)` clause left out), another `AUTO_INCREMENT`
  ///   column `NOT NULL DEFAULT 0` with [rowNumbering]'s trigger after the
  ///   table; `UNSIGNED`, `ZEROFILL`, `COMMENT`, `CHARACTER SET`, `COLLATE`
  ///   and `ON UPDATE CURRENT_TIMESTAMP` dropped; a `TRUE`/`FALSE` default as
  ///   `1`/`0`; an `ENUM` as a `VARCHAR(255)` with a `CHECK`; inline `UNIQUE
  ///   KEY`s as constraints, inline `KEY`/`INDEX`es as `CREATE INDEX IF NOT
  ///   EXISTS` after the table; the table options dropped.
  /// * `ALTER TABLE … ADD [COLUMN] …`: the column translated the same way.
  /// * `ALTER TABLE … MODIFY …`: refused (`error.datasource.sqlite.no_modify`)
  ///   — SQLite changes no column's type in place; a migration that needs it
  ///   rebuilds the table.
  /// * MariaDB's refusing `CREATE TRIGGER … SIGNAL SQLSTATE` guard: the trigger
  ///   [rejectingTrigger] renders.
  /// * `TRUNCATE TABLE …`: `DELETE FROM …`.
  ///
  /// Backtick quoting is removed throughout. Leading comment lines are kept on
  /// the first statement. Anything else runs as written.
  @override
  List<SqlString> translateCanonical(String statement) {
    final (:comments, :body) = TomCanonicalDdl.splitLeadingComments(statement);
    return TomCanonicalDdl.withComments(comments, _translateStatement(body));
  }

  List<SqlString> _translateStatement(String statement) {
    final sql = TomCanonicalDdl.normalized(statement);
    if (sql.isEmpty) return const [];
    final trigger = TomCanonicalDdl.signalTrigger.firstMatch(sql);
    if (trigger != null) {
      return rejectingTrigger(
        name: trigger.group(1)!,
        event: trigger.group(2)!.toUpperCase(),
        table: trigger.group(3)!,
        message: trigger.group(4)!.replaceAll("''", "'"),
      );
    }
    final create = TomCanonicalDdl.createTable.firstMatch(sql);
    if (create != null) return _translateCreate(create);
    final add = TomCanonicalDdl.alterAdd.firstMatch(sql);
    if (add != null) {
      final line = _columnLine(sql.substring(add.end).trim(), asKey: false);
      return ['${add.group(1)}${line.text}'];
    }
    if (TomCanonicalDdl.alterModify.hasMatch(sql)) {
      throw TomSqlDatasourceException(
        'error.datasource.sqlite.no_modify',
        'SQLite changes no column in place, so "$sql" has no SQLite form; '
            'a migration that needs it rebuilds the table.',
        parameters: {'statement': sql},
      );
    }
    final truncate = TomCanonicalDdl.truncate.firstMatch(sql);
    if (truncate != null) return ['DELETE FROM ${truncate.group(1)}'];
    return [sql];
  }

  List<String> _translateCreate(RegExpMatch create) {
    final sql = create.input;
    final ifNotExists = create.group(1) == null ? '' : 'IF NOT EXISTS ';
    final table = create.group(2)!;
    final open = create.end - 1;
    final close = TomCanonicalDdl.matching(sql, open);
    final items = TomCanonicalDdl.splitTopLevel(sql.substring(open + 1, close));
    final primary = [
      for (final item in items)
        if (TomCanonicalDdl.primaryKey.firstMatch(item) case final key?)
          ...TomCanonicalDdl.keyColumns(key.group(1)!),
    ];
    final lines = <String>[];
    final after = <String>[];
    var keyedByColumn = false;
    for (final item in items) {
      final key = TomCanonicalDdl.inlineKey.firstMatch(item);
      if (TomCanonicalDdl.tableConstraint.hasMatch(item)) {
        lines.add(item);
      } else if (key != null) {
        final columns = TomCanonicalDdl.keyColumns(key.group(3)!);
        final name = TomCanonicalDdl.indexName(
          table,
          key.group(2) ?? columns.join('_'),
        );
        if (key.group(1)!.toUpperCase().startsWith('UNIQUE')) {
          lines.add(keyDefinition(name, columns, unique: true));
        } else {
          after.add(createIndex(name, table, columns));
        }
      } else {
        final name = RegExp(r'^\S+').firstMatch(item)![0]!;
        final asKey = primary.length == 1 && primary.single == name;
        final line = _columnLine(item, asKey: asKey);
        lines.add(line.text);
        if (line.identity && asKey) keyedByColumn = true;
        if (line.identity && !asKey) after.addAll(rowNumbering(table, name));
      }
    }
    if (keyedByColumn) {
      lines.removeWhere(TomCanonicalDdl.primaryKey.hasMatch);
    }
    return [
      'CREATE TABLE $ifNotExists$table (\n'
          '${lines.map((l) => '  $l').join(',\n')}\n'
          ')',
      ...after,
    ];
  }

  /// One column definition, translated, and whether it numbers itself. An
  /// auto-increment column [asKey] is the row id; one that is not defaults to
  /// `0` for [rowNumbering].
  ({String text, bool identity}) _columnLine(
    String item, {
    required bool asKey,
  }) {
    final name = RegExp(r'^\S+').firstMatch(item)![0]!;
    var rest = item.substring(name.length).trim();
    final type = TomCanonicalDdl.columnType.firstMatch(rest)!;
    final declared =
        '${type.group(1)}${type.group(2)?.replaceAll(' ', '') ?? ''}';
    rest = rest.substring(type.end);
    final identity = TomCanonicalDdl.autoIncrement.hasMatch(rest);
    if (identity && asKey) {
      return (text: '$name INTEGER PRIMARY KEY AUTOINCREMENT', identity: true);
    }
    rest = rest
        .replaceAll(TomCanonicalDdl.autoIncrement, '')
        .replaceAll(TomCanonicalDdl.mariaDbOnlyAttributes, '');
    final translated = columnType(declared);
    if (typeFamily(declared) == TomSqlTypeFamily.boolean) {
      rest = rest
          .replaceAll(
            RegExp(r'\bDEFAULT\s+TRUE\b', caseSensitive: false),
            'DEFAULT 1',
          )
          .replaceAll(
            RegExp(r'\bDEFAULT\s+FALSE\b', caseSensitive: false),
            'DEFAULT 0',
          );
    }
    if (identity) rest = '$rest DEFAULT 0';
    rest = rest.replaceAll(RegExp(r'\s+'), ' ').trim();
    final enumValues = baseTypeName(declared) == 'ENUM'
        ? typeArguments(declared)
        : const <String>[];
    final line = [
      name,
      translated,
      if (rest.isNotEmpty) rest,
      if (enumValues.isNotEmpty) 'CHECK ($name IN (${enumValues.join(', ')}))',
    ].join(' ');
    return (text: line, identity: identity);
  }
}
