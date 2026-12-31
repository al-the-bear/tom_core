/// Snapshots of a schema taken before an invasive migration, and the restore
/// that undoes the migration when its run fails.
///
/// An invasive migration ([TomMigrationKind.invasive]) changes or removes what
/// the release before it uses, so a failure half-way through a run cannot be
/// repaired forward while the old release serves: every schema the run
/// migrated is put back as it was just before its migration
/// ([TomDbMigrations.migrateAll]). A restore has to undo DDL — a dropped or
/// changed column — so a snapshot holds each table's definition as well as its
/// rows.
///
/// [TomSchemaSnapshotter] is the plug-in point; [TomSqlSchemaSnapshotter], the
/// default, copies the schema inside the same database server:
///
/// * **MariaDB** — a database `<schema>__snap` holding a copy of every table's
///   rows, and the exact definitions (`SHOW CREATE TABLE`, `… TRIGGER`,
///   `… VIEW`, the `AUTO_INCREMENT` position included). A restore drops the
///   schema's tables and views, recreates them from those definitions, copies
///   the rows back with foreign-key checks off, and recreates the triggers.
///   Grants survive: MariaDB keeps table privileges by name.
/// * **PostgreSQL** — a schema `<schema>__snap` holding a copy of every table
///   (`LIKE … INCLUDING ALL`: columns, defaults, constraints, indexes,
///   identity), of every sequence at its position (the copies' defaults point
///   at the copied sequences), and the definitions of what a copy does not
///   carry: foreign keys, triggers, the schema's functions, views and grants.
///   A restore drops the schema and renames the snapshot in its place, in one
///   transaction, then recreates those. A schema with types of its own (an
///   enum, a domain, a composite type) is refused
///   (`db_migration.snapshot.unsupported`): dropping it would drop them with
///   the columns that use them.
/// * **SQLite** — copies `__tomsnap_<table>` in the same database and the
///   definitions from `sqlite_master`; a restore recreates every table, index,
///   trigger and view from them and copies the rows back.
///
/// A snapshot found already present is refused
/// (`db_migration.snapshot.exists`): it belongs to a run that died before it
/// restored or discarded it, and only an operator can tell which state the
/// schema should return to. [TomSchemaSnapshotter.discard] removes it.
library;

import 'package:mysql_client/mysql_client.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../datasources/datasource_initialization.dart';
import '../datasources/mariadb_datasource.dart';
import '../datasources/mariadb_sql_dialect.dart';
import '../datasources/postgres_sql_dialect.dart';
import '../datasources/sql_datasource.dart';
import '../datasources/sqlite_sql_dialect.dart';
import '../object_persistence/persistence_annotations.dart';
import '../transactions/transaction_manager.dart';
import 'db_migration.dart';

/// A snapshot of one schema, as [TomSchemaSnapshotter.snapshot] took it.
class TomSchemaSnapshot {
  /// A snapshot of [schema] of [target], kept at [location].
  const TomSchemaSnapshot({
    required this.target,
    required this.schema,
    required this.location,
    required this.takenAt,
  });

  /// The data source whose schema was snapshotted — the routed one of a
  /// tenant, the registered one of the system schema.
  final TomDataSourceInfo target;

  /// The schema: the database on MariaDB, the schema on PostgreSQL, `main` on
  /// SQLite.
  final String schema;

  /// Where the snapshot is: the snapshot database or schema, or the prefix of
  /// the copies on SQLite.
  final String location;

  /// When it was taken.
  final DateTime takenAt;

  @override
  String toString() => '${target.name}/$schema → $location';
}

/// Takes, restores and discards the snapshot of a schema before an invasive
/// migration. [TomDbMigrations.snapshotter] is the one the migration runs use.
abstract interface class TomSchemaSnapshotter {
  /// Snapshots the schema [target] speaks to: its tables' definitions and
  /// rows, and whatever else a restore must recreate.
  Future<TomSchemaSnapshot> snapshot(TomDataSourceInfo target);

  /// Puts [snapshot]'s schema back as it was when the snapshot was taken:
  /// what was added since is dropped, what was changed or removed is
  /// recreated. The snapshot stays until [discard].
  Future<void> restore(TomSchemaSnapshot snapshot);

  /// Removes [snapshot].
  Future<void> discard(TomSchemaSnapshot snapshot);
}

/// The default [TomSchemaSnapshotter]: a copy inside the same database server,
/// by engine — see the library documentation.
class TomSqlSchemaSnapshotter implements TomSchemaSnapshotter {
  /// The snapshotter.
  const TomSqlSchemaSnapshotter();

  /// The suffix of a snapshot database (MariaDB) or schema (PostgreSQL).
  static const String suffix = '__snap';

  /// The table each snapshot keeps its definitions in.
  static const String objectTable = 'tom_schema_snapshot_object';

  /// The prefix of SQLite's copies.
  static const String sqlitePrefix = '__tomsnap_';

  /// The snapshot name of [schema]: `<schema>__snap`, shortened with a digest
  /// of the full name to fit [maxLength].
  static String snapshotName(String schema, int maxLength) {
    final name = '$schema$suffix';
    if (name.length <= maxLength) return name;
    final digest = schema.hashCode.toUnsigned(32).toRadixString(16);
    final keep = maxLength - suffix.length - digest.length - 1;
    return '${schema.substring(0, keep)}_$digest$suffix';
  }

  @override
  Future<TomSchemaSnapshot> snapshot(TomDataSourceInfo target) async {
    final datasource = _sqlOf(target);
    final engine = _engineOf(target, datasource);
    final schema = datasource.schemaName;
    final location = engine.locationOf(schema);
    try {
      await engine.snapshot(datasource, schema, location);
    } on TomDbMigrationException {
      rethrow;
    } catch (error, stack) {
      throw TomDbMigrationException(
        'db_migration.snapshot.failed',
        'The snapshot of schema $schema of data source ${target.name} could '
            'not be taken: $error',
        parameters: {'datasource': target.name, 'schema': schema},
        rootException: error,
        stack: stack,
      );
    }
    return TomSchemaSnapshot(
      target: target,
      schema: schema,
      location: location,
      takenAt: tomNow(),
    );
  }

  @override
  Future<void> restore(TomSchemaSnapshot snapshot) async {
    final datasource = _sqlOf(snapshot.target);
    final engine = _engineOf(snapshot.target, datasource);
    try {
      await engine.restore(datasource, snapshot.schema, snapshot.location);
    } catch (error, stack) {
      throw TomDbMigrationException(
        'db_migration.snapshot.restore_failed',
        'Schema ${snapshot.schema} of data source ${snapshot.target.name} '
            'could not be restored from its snapshot ${snapshot.location}: '
            '$error. The snapshot is kept for a restore by hand.',
        parameters: {
          'datasource': snapshot.target.name,
          'schema': snapshot.schema,
          'snapshot': snapshot.location,
        },
        rootException: error,
        stack: stack,
      );
    }
  }

  @override
  Future<void> discard(TomSchemaSnapshot snapshot) async {
    final datasource = _sqlOf(snapshot.target);
    await _engineOf(
      snapshot.target,
      datasource,
    ).discard(datasource, snapshot.schema, snapshot.location);
  }

  static TomSqlDatasource _sqlOf(TomDataSourceInfo target) {
    final datasource = target.hasDatasource ? target.datasource : null;
    if (datasource is TomSqlDatasource) return datasource;
    throw _unsupported(target.name, 'it is not an opened SQL data source');
  }

  static _SnapshotEngine _engineOf(
    TomDataSourceInfo target,
    TomSqlDatasource datasource,
  ) {
    final dialect = datasource.sqlDialect;
    if (dialect is MariadbSqlDialect && datasource is MariaDbDatasource) {
      return const _MariaDbSnapshots();
    }
    if (dialect is PostgresSqlDialect) return const _PostgresSnapshots();
    if (dialect is SqliteSqlDialect) return const _SqliteSnapshots();
    throw _unsupported(target.name, 'no snapshot is built in for its engine');
  }

  static TomDbMigrationException _unsupported(String datasource, String why) =>
      TomDbMigrationException(
        'db_migration.snapshot.unsupported',
        'The schema of data source $datasource cannot be snapshotted before '
            'an invasive migration: $why. Install a TomSchemaSnapshotter that '
            'can (TomDbMigrations.snapshotter).',
        parameters: {'datasource': datasource, 'reason': why},
      );

  static TomDbMigrationException _exists(
    TomSqlDatasource datasource,
    String location,
  ) => TomDbMigrationException(
    'db_migration.snapshot.exists',
    'The snapshot $location of ${datasource.registeredName} is already '
        'there: a migration run died before it restored or discarded it. '
        'Restore it or remove it by hand before migrating again.',
    parameters: {'datasource': datasource.registeredName, 'snapshot': location},
  );
}

/// One engine's copy, restore and removal of a schema.
abstract class _SnapshotEngine {
  const _SnapshotEngine();

  String locationOf(String schema);

  Future<void> snapshot(
    TomSqlDatasource datasource,
    String schema,
    String location,
  );

  Future<void> restore(
    TomSqlDatasource datasource,
    String schema,
    String location,
  );

  Future<void> discard(
    TomSqlDatasource datasource,
    String schema,
    String location,
  );
}

// -----------------------------------------------------------------------------
// MariaDB
// -----------------------------------------------------------------------------

class _MariaDbSnapshots extends _SnapshotEngine {
  const _MariaDbSnapshots();

  static String _q(String name) => '`${name.replaceAll('`', '``')}`';

  static String _lit(String value) =>
      "'${value.replaceAll(r'\', r'\\').replaceAll("'", "''")}'";

  @override
  String locationOf(String schema) =>
      TomSqlSchemaSnapshotter.snapshotName(schema, 64);

  static Future<List<String>> _names(MySQLConnection c, String sql) async => [
    for (final row in (await c.execute(sql)).rows) row.colAt(0)!,
  ];

  static Future<String> _second(MySQLConnection c, String sql, int col) async =>
      (await c.execute(sql)).rows.first.colAt(col)!;

  /// The columns of [table] in [schema] a row copy names: every column but a
  /// generated one.
  static Future<String> _copyColumns(
    MySQLConnection c,
    String schema,
    String table,
  ) async {
    final names = await _names(
      c,
      'SELECT COLUMN_NAME FROM information_schema.COLUMNS '
      'WHERE TABLE_SCHEMA = ${_lit(schema)} AND TABLE_NAME = ${_lit(table)} '
      "AND IS_GENERATED = 'NEVER' ORDER BY ORDINAL_POSITION",
    );
    return names.map(_q).join(', ');
  }

  @override
  Future<void> snapshot(
    TomSqlDatasource datasource,
    String schema,
    String location,
  ) => (datasource as MariaDbDatasource).withDriverConnection((c) async {
    final present = await _names(
      c,
      'SELECT SCHEMA_NAME FROM information_schema.SCHEMATA '
      'WHERE SCHEMA_NAME = ${_lit(location)}',
    );
    if (present.isNotEmpty) {
      throw TomSqlSchemaSnapshotter._exists(datasource, location);
    }
    await c.execute('CREATE DATABASE ${_q(location)}');
    await c.execute(
      'CREATE TABLE ${_q(location)}.${TomSqlSchemaSnapshotter.objectTable} '
      '(ordinal INT NOT NULL, kind VARCHAR(16) NOT NULL, '
      'name VARCHAR(255) NOT NULL, ddl LONGTEXT NOT NULL)',
    );
    var ordinal = 0;
    Future<void> record(String kind, String name, String ddl) => c.execute(
      'INSERT INTO ${_q(location)}.${TomSqlSchemaSnapshotter.objectTable} '
      '(ordinal, kind, name, ddl) VALUES (:o, :k, :n, :d)',
      {'o': ordinal++, 'k': kind, 'n': name, 'd': ddl},
    );
    final tables = await _names(
      c,
      'SELECT TABLE_NAME FROM information_schema.TABLES '
      "WHERE TABLE_SCHEMA = ${_lit(schema)} AND TABLE_TYPE = 'BASE TABLE' "
      'ORDER BY TABLE_NAME',
    );
    for (final table in tables) {
      final ddl = await _second(
        c,
        'SHOW CREATE TABLE ${_q(schema)}.${_q(table)}',
        1,
      );
      await record('table', table, ddl);
      await c.execute(
        'CREATE TABLE ${_q(location)}.${_q(table)} '
        'LIKE ${_q(schema)}.${_q(table)}',
      );
      final columns = await _copyColumns(c, schema, table);
      await c.execute(
        'INSERT INTO ${_q(location)}.${_q(table)} ($columns) '
        'SELECT $columns FROM ${_q(schema)}.${_q(table)}',
      );
    }
    for (final trigger in await _names(
      c,
      'SELECT TRIGGER_NAME FROM information_schema.TRIGGERS '
      'WHERE TRIGGER_SCHEMA = ${_lit(schema)} ORDER BY ACTION_ORDER',
    )) {
      final ddl = await _second(
        c,
        'SHOW CREATE TRIGGER ${_q(schema)}.${_q(trigger)}',
        2,
      );
      await record('trigger', trigger, ddl);
    }
    for (final view in await _names(
      c,
      'SELECT TABLE_NAME FROM information_schema.VIEWS '
      'WHERE TABLE_SCHEMA = ${_lit(schema)} ORDER BY TABLE_NAME',
    )) {
      final ddl = await _second(
        c,
        'SHOW CREATE VIEW ${_q(schema)}.${_q(view)}',
        1,
      );
      await record('view', view, ddl);
    }
  });

  @override
  Future<void> restore(
    TomSqlDatasource datasource,
    String schema,
    String location,
  ) => (datasource as MariaDbDatasource).withDriverConnection((c) async {
    final objects = [
      for (final row in (await c.execute(
        'SELECT kind, name, ddl FROM '
        '${_q(location)}.${TomSqlSchemaSnapshotter.objectTable} '
        'ORDER BY ordinal',
      )).rows)
        (kind: row.colAt(0)!, name: row.colAt(1)!, ddl: row.colAt(2)!),
    ];
    // The definitions are written unqualified; they must land in the
    // restored schema whatever database the connection last used.
    await c.execute('USE ${_q(schema)}');
    await c.execute('SET FOREIGN_KEY_CHECKS = 0');
    try {
      for (final view in await _names(
        c,
        'SELECT TABLE_NAME FROM information_schema.VIEWS '
        'WHERE TABLE_SCHEMA = ${_lit(schema)}',
      )) {
        await c.execute('DROP VIEW ${_q(schema)}.${_q(view)}');
      }
      for (final table in await _names(
        c,
        'SELECT TABLE_NAME FROM information_schema.TABLES '
        "WHERE TABLE_SCHEMA = ${_lit(schema)} AND TABLE_TYPE = 'BASE TABLE'",
      )) {
        await c.execute('DROP TABLE ${_q(schema)}.${_q(table)}');
      }
      for (final o in objects.where((o) => o.kind == 'table')) {
        await c.execute(o.ddl);
        final columns = await _copyColumns(c, location, o.name);
        await c.execute(
          'INSERT INTO ${_q(schema)}.${_q(o.name)} ($columns) '
          'SELECT $columns FROM ${_q(location)}.${_q(o.name)}',
        );
      }
      for (final o in objects.where((o) => o.kind == 'trigger')) {
        await c.execute(o.ddl);
      }
      await _createViews([
        for (final o in objects.where((o) => o.kind == 'view')) o.ddl,
      ], c.execute);
    } finally {
      await c.execute('SET FOREIGN_KEY_CHECKS = 1');
    }
  });

  @override
  Future<void> discard(
    TomSqlDatasource datasource,
    String schema,
    String location,
  ) => datasource.executeCommand('DROP DATABASE IF EXISTS ${_q(location)}');
}

/// Creates [views] in an order their dependencies allow: each pass creates the
/// views whose dependencies exist, until none is left or a pass makes no
/// progress (then the first failure is rethrown).
Future<void> _createViews(
  List<String> views,
  Future<Object?> Function(String sql) execute,
) async {
  var left = List.of(views);
  while (left.isNotEmpty) {
    final failed = <String>[];
    Object? firstError;
    for (final ddl in left) {
      try {
        await execute(ddl);
      } catch (error) {
        failed.add(ddl);
        firstError ??= error;
      }
    }
    if (failed.length == left.length) throw firstError!;
    left = failed;
  }
}

// -----------------------------------------------------------------------------
// PostgreSQL
// -----------------------------------------------------------------------------

class _PostgresSnapshots extends _SnapshotEngine {
  const _PostgresSnapshots();

  static String _q(String name) => '"${name.replaceAll('"', '""')}"';

  @override
  String locationOf(String schema) =>
      TomSqlSchemaSnapshotter.snapshotName(schema, 63);

  static Future<List<String>> _names(
    TomSqlDatasource ds,
    String sql, [
    Map<String, dynamic>? params,
  ]) async => [
    for (final row in await ds.executeQuery<TomSnapshotNameRow>(sql, params))
      row.name,
  ];

  static Future<String> _copyColumns(
    TomSqlDatasource ds,
    String schema,
    String table,
  ) async => (await _names(
    ds,
    'SELECT column_name AS name FROM information_schema.columns '
    'WHERE table_schema = :s AND table_name = :t '
    "AND is_generated <> 'ALWAYS' ORDER BY ordinal_position",
    {'s': schema, 't': table},
  )).map(_q).join(', ');

  @override
  Future<void> snapshot(
    TomSqlDatasource ds,
    String schema,
    String location,
  ) async {
    final types = await _names(
      ds,
      'SELECT t.typname AS name FROM pg_type t '
      'JOIN pg_namespace n ON n.oid = t.typnamespace '
      "WHERE n.nspname = :s AND (t.typtype IN ('e', 'd', 'r', 'm') "
      "OR (t.typtype = 'c' AND EXISTS (SELECT 1 FROM pg_class c "
      "WHERE c.oid = t.typrelid AND c.relkind = 'c')))",
      {'s': schema},
    );
    if (types.isNotEmpty) {
      throw TomSqlSchemaSnapshotter._unsupported(
        ds.registeredName,
        'its schema $schema has types of its own (${types.join(', ')}), '
        'which a restore would drop with the columns that use them',
      );
    }
    if ((await _names(
      ds,
      'SELECT nspname AS name FROM pg_namespace WHERE nspname = :l',
      {'l': location},
    )).isNotEmpty) {
      throw TomSqlSchemaSnapshotter._exists(ds, location);
    }
    final s = _q(schema), l = _q(location);
    await ds.executeCommand('CREATE SCHEMA $l');
    await ds.executeCommand(
      'CREATE TABLE $l.${TomSqlSchemaSnapshotter.objectTable} '
      '(ordinal INT NOT NULL, kind VARCHAR(16) NOT NULL, '
      'name TEXT NOT NULL, ddl TEXT NOT NULL)',
    );
    var ordinal = 0;
    Future<void> record(String kind, String name, String ddl) =>
        ds.executeCommand(
          'INSERT INTO $l.${TomSqlSchemaSnapshotter.objectTable} '
          '(ordinal, kind, name, ddl) VALUES (:o, :k, :n, :d)',
          {'o': ordinal++, 'k': kind, 'n': name, 'd': ddl},
        );

    // The sequences a column owns as `serial` ('a') and those of identity
    // columns ('i'), by sequence name.
    final owned = {
      for (final row in await ds.executeQuery<TomSnapshotOwnedSequenceRow>(
        'SELECT s.relname AS sequence, t.relname AS tbl, a.attname AS col, '
        'd.deptype::text AS kind FROM pg_depend d '
        'JOIN pg_class s ON s.oid = d.objid '
        'JOIN pg_class t ON t.oid = d.refobjid '
        'JOIN pg_attribute a ON a.attrelid = t.oid AND a.attnum = d.refobjsubid '
        'JOIN pg_namespace n ON n.oid = s.relnamespace '
        "WHERE s.relkind = 'S' AND d.deptype IN ('a', 'i') AND n.nspname = :s",
        {'s': schema},
      ))
        row.sequence: row,
    };
    // Every sequence that is not an identity column's is copied at its
    // position; an identity column's comes with its table's copy.
    for (final seq in await ds.executeQuery<TomSnapshotSequenceRow>(
      'SELECT sequencename AS name, data_type::text AS data_type, '
      'start_value::text AS start_value, min_value::text AS min_value, '
      'max_value::text AS max_value, increment_by::text AS increment_by, '
      'cycle::text AS cycle, cache_size::text AS cache_size, '
      "COALESCE(last_value::text, '') AS last_value "
      'FROM pg_sequences WHERE schemaname = :s',
      {'s': schema},
    )) {
      if (owned[seq.name]?.kind == 'i') continue;
      await ds.executeCommand(
        'CREATE SEQUENCE $l.${_q(seq.name)} AS ${seq.dataType} '
        'INCREMENT BY ${seq.incrementBy} MINVALUE ${seq.minValue} '
        'MAXVALUE ${seq.maxValue} START WITH ${seq.startValue} '
        'CACHE ${seq.cacheSize} ${seq.cycle == 'true' ? 'CYCLE' : 'NO CYCLE'}',
      );
      if (seq.lastValue.isNotEmpty) {
        await _names(
          ds,
          "SELECT setval('$l.${_q(seq.name)}', ${seq.lastValue}, true)::text "
          'AS name',
        );
      }
    }
    for (final table in await _names(
      ds,
      'SELECT table_name AS name FROM information_schema.tables '
      "WHERE table_schema = :s AND table_type = 'BASE TABLE' "
      'ORDER BY table_name',
      {'s': schema},
    )) {
      final t = _q(table);
      await ds.executeCommand('CREATE TABLE $l.$t (LIKE $s.$t INCLUDING ALL)');
      // A copied default still calls the original's sequence; point it at
      // the copy, so the original can be dropped with its schema.
      for (final MapEntry(key: sequence, value: dep) in owned.entries) {
        if (dep.table != table) continue;
        if (dep.kind == 'a') {
          await ds.executeCommand(
            'ALTER TABLE $l.$t ALTER COLUMN ${_q(dep.column)} '
            "SET DEFAULT nextval('$l.${_q(sequence)}'::regclass)",
          );
          await ds.executeCommand(
            'ALTER SEQUENCE $l.${_q(sequence)} OWNED BY '
            '$l.$t.${_q(dep.column)}',
          );
        }
      }
      final columns = await _copyColumns(ds, schema, table);
      await ds.executeCommand(
        'INSERT INTO $l.$t ($columns) OVERRIDING SYSTEM VALUE '
        'SELECT $columns FROM $s.$t',
      );
      // An identity column's new sequence continues where the original's is.
      for (final MapEntry(key: sequence, value: dep) in owned.entries) {
        if (dep.table != table || dep.kind != 'i') continue;
        final last = await _names(
          ds,
          "SELECT COALESCE(last_value::text, '') AS name FROM pg_sequences "
          'WHERE schemaname = :s AND sequencename = :q',
          {'s': schema, 'q': sequence},
        );
        if (last.isNotEmpty && last.first.isNotEmpty) {
          await _names(
            ds,
            "SELECT setval(pg_get_serial_sequence('$l.$t', "
            "'${dep.column.replaceAll("'", "''")}'), ${last.first}, true)::text "
            'AS name',
          );
        }
      }
    }
    for (final ddl in await _names(
      ds,
      'SELECT pg_get_functiondef(p.oid) AS name FROM pg_proc p '
      'JOIN pg_namespace n ON n.oid = p.pronamespace '
      "WHERE n.nspname = :s AND p.prokind IN ('f', 'p') ORDER BY p.oid",
      {'s': schema},
    )) {
      await record('function', '', ddl);
    }
    for (final fk in await ds.executeQuery<TomSnapshotConstraintRow>(
      'SELECT c.conname AS name, t.relname AS tbl, '
      'pg_get_constraintdef(c.oid) AS def FROM pg_constraint c '
      'JOIN pg_class t ON t.oid = c.conrelid '
      'JOIN pg_namespace n ON n.oid = t.relnamespace '
      "WHERE c.contype = 'f' AND n.nspname = :s ORDER BY c.oid",
      {'s': schema},
    )) {
      await record(
        'foreign_key',
        fk.name,
        'ALTER TABLE $s.${_q(fk.table)} ADD CONSTRAINT ${_q(fk.name)} '
            '${fk.definition}',
      );
    }
    for (final view in await ds.executeQuery<TomSnapshotConstraintRow>(
      "SELECT c.relname AS name, '' AS tbl, "
      'pg_get_viewdef(c.oid, true) AS def FROM pg_class c '
      'JOIN pg_namespace n ON n.oid = c.relnamespace '
      "WHERE c.relkind = 'v' AND n.nspname = :s ORDER BY c.oid",
      {'s': schema},
    )) {
      await record(
        'view',
        view.name,
        'CREATE VIEW $s.${_q(view.name)} AS ${view.definition}',
      );
    }
    for (final ddl in await _names(
      ds,
      'SELECT pg_get_triggerdef(t.oid) AS name FROM pg_trigger t '
      'JOIN pg_class c ON c.oid = t.tgrelid '
      'JOIN pg_namespace n ON n.oid = c.relnamespace '
      'WHERE NOT t.tgisinternal AND n.nspname = :s ORDER BY t.oid',
      {'s': schema},
    )) {
      await record('trigger', '', ddl);
    }
    // Grants on the schema and on its tables, views and sequences, to roles
    // other than their owner.
    for (final grant in await ds.executeQuery<TomSnapshotConstraintRow>(
      "SELECT r.rolname AS name, 'schema' AS tbl, a.privilege_type AS def "
      'FROM pg_namespace n, aclexplode(n.nspacl) a '
      'JOIN pg_roles r ON r.oid = a.grantee '
      'WHERE n.nspname = :s AND a.grantee <> n.nspowner',
      {'s': schema},
    )) {
      await record(
        'grant',
        grant.name,
        'GRANT ${grant.definition} ON SCHEMA $s TO ${_q(grant.name)}',
      );
    }
    for (final grant in await ds.executeQuery<TomSnapshotGrantRow>(
      'SELECT r.rolname AS grantee, c.relname AS object, '
      'c.relkind::text AS kind, a.privilege_type AS privilege '
      'FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace, '
      'aclexplode(c.relacl) a JOIN pg_roles r ON r.oid = a.grantee '
      "WHERE n.nspname = :s AND c.relkind IN ('r', 'v', 'S') "
      'AND a.grantee <> c.relowner',
      {'s': schema},
    )) {
      final what = grant.kind == 'S' ? 'SEQUENCE' : 'TABLE';
      await record(
        'grant',
        grant.grantee,
        'GRANT ${grant.privilege} ON $what $s.${_q(grant.object)} '
            'TO ${_q(grant.grantee)}',
      );
    }
  }

  @override
  Future<void> restore(
    TomSqlDatasource ds,
    String schema,
    String location,
  ) async {
    final s = _q(schema), l = _q(location);
    final objects = await ds.executeQuery<TomSnapshotObjectRow>(
      'SELECT ordinal, kind, name, ddl FROM '
      '$l.${TomSqlSchemaSnapshotter.objectTable} ORDER BY ordinal',
    );
    // PostgreSQL's DDL is transactional: the schema is swapped back whole or
    // not at all.
    await TomTransactionManager.runInTransaction((_) async {
      await ds.executeCommand('DROP SCHEMA $s CASCADE');
      await ds.executeCommand('ALTER SCHEMA $l RENAME TO $s');
      await ds.executeCommand(
        'DROP TABLE $s.${TomSqlSchemaSnapshotter.objectTable}',
      );
      for (final kind in const ['function', 'foreign_key']) {
        for (final o in objects.where((o) => o.kind == kind)) {
          await ds.executeCommand(o.ddl);
        }
      }
      await _createViews([
        for (final o in objects.where((o) => o.kind == 'view')) o.ddl,
      ], ds.executeCommand);
      for (final kind in const ['trigger', 'grant']) {
        for (final o in objects.where((o) => o.kind == kind)) {
          await ds.executeCommand(o.ddl);
        }
      }
    });
  }

  @override
  Future<void> discard(TomSqlDatasource ds, String schema, String location) =>
      ds.executeCommand('DROP SCHEMA IF EXISTS ${_q(location)} CASCADE');
}

// -----------------------------------------------------------------------------
// SQLite
// -----------------------------------------------------------------------------

class _SqliteSnapshots extends _SnapshotEngine {
  const _SqliteSnapshots();

  static String _q(String name) => '"${name.replaceAll('"', '""')}"';

  static const String _objects =
      '${TomSqlSchemaSnapshotter.sqlitePrefix}objects';
  static const String _sequence =
      '${TomSqlSchemaSnapshotter.sqlitePrefix}sqlite_sequence';

  @override
  String locationOf(String schema) => TomSqlSchemaSnapshotter.sqlitePrefix;

  static Future<List<TomSnapshotObjectRow>> _liveObjects(
    TomSqlDatasource ds,
  ) => ds.executeQuery<TomSnapshotObjectRow>(
    'SELECT 0 AS ordinal, type AS kind, name, sql AS ddl FROM sqlite_master '
    "WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite\\_%' ESCAPE '\\' "
    "AND name NOT LIKE '${TomSqlSchemaSnapshotter.sqlitePrefix}%' "
    "ORDER BY CASE type WHEN 'table' THEN 0 WHEN 'index' THEN 1 "
    "WHEN 'trigger' THEN 2 ELSE 3 END, rowid",
  );

  static Future<String> _copyColumns(TomSqlDatasource ds, String table) async =>
      [
        for (final row in await ds.executeQuery<TomSnapshotNameRow>(
          'SELECT name FROM pragma_table_xinfo(:t) WHERE hidden = 0 '
          'ORDER BY cid',
          {'t': table},
        ))
          _q(row.name),
      ].join(', ');

  static Future<bool> _exists(TomSqlDatasource ds, String table) async =>
      (await ds.executeQuery<TomSnapshotNameRow>(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = :t",
        {'t': table},
      )).isNotEmpty;

  @override
  Future<void> snapshot(
    TomSqlDatasource ds,
    String schema,
    String location,
  ) async {
    if (await _exists(ds, _objects)) {
      throw TomSqlSchemaSnapshotter._exists(ds, location);
    }
    final objects = await _liveObjects(ds);
    await ds.executeCommand(
      'CREATE TABLE $_objects (ordinal INTEGER NOT NULL, kind TEXT NOT NULL, '
      'name TEXT NOT NULL, ddl TEXT NOT NULL)',
    );
    var ordinal = 0;
    for (final o in objects) {
      await ds.executeCommand(
        'INSERT INTO $_objects (ordinal, kind, name, ddl) '
        'VALUES (:o, :k, :n, :d)',
        {'o': ordinal++, 'k': o.kind, 'n': o.name, 'd': o.ddl},
      );
      if (o.kind != 'table') continue;
      await ds.executeCommand(
        'CREATE TABLE ${_q('$location${o.name}')} AS '
        'SELECT * FROM ${_q(o.name)}',
      );
    }
    if (await _exists(ds, 'sqlite_sequence')) {
      await ds.executeCommand(
        'CREATE TABLE $_sequence AS SELECT * FROM sqlite_sequence',
      );
    }
  }

  @override
  Future<void> restore(
    TomSqlDatasource ds,
    String schema,
    String location,
  ) async {
    final saved = await ds.executeQuery<TomSnapshotObjectRow>(
      'SELECT ordinal, kind, name, ddl FROM $_objects ORDER BY ordinal',
    );
    final enforced =
        (await ds.executeQuery<TomSnapshotNameRow>(
          'SELECT foreign_keys AS name FROM pragma_foreign_keys',
        )).firstOrNull?.name ==
        '1';
    if (enforced) await ds.executeCommand('PRAGMA foreign_keys = OFF');
    try {
      final live = await _liveObjects(ds);
      for (final kind in const ['view', 'trigger', 'table']) {
        for (final o in live.where((o) => o.kind == kind)) {
          await ds.executeCommand('DROP ${kind.toUpperCase()} ${_q(o.name)}');
        }
      }
      for (final o in saved.where((o) => o.kind == 'table')) {
        await ds.executeCommand(o.ddl);
        final columns = await _copyColumns(ds, o.name);
        await ds.executeCommand(
          'INSERT INTO ${_q(o.name)} ($columns) '
          'SELECT $columns FROM ${_q('$location${o.name}')}',
        );
      }
      for (final kind in const ['index', 'trigger']) {
        for (final o in saved.where((o) => o.kind == kind)) {
          await ds.executeCommand(o.ddl);
        }
      }
      await _createViews([
        for (final o in saved.where((o) => o.kind == 'view')) o.ddl,
      ], ds.executeCommand);
      if (await _exists(ds, _sequence) &&
          await _exists(ds, 'sqlite_sequence')) {
        await ds.executeCommand('DELETE FROM sqlite_sequence');
        await ds.executeCommand(
          'INSERT INTO sqlite_sequence SELECT * FROM $_sequence',
        );
      }
    } finally {
      if (enforced) await ds.executeCommand('PRAGMA foreign_keys = ON');
    }
  }

  @override
  Future<void> discard(
    TomSqlDatasource ds,
    String schema,
    String location,
  ) async {
    for (final row in await ds.executeQuery<TomSnapshotNameRow>(
      "SELECT name FROM sqlite_master WHERE type = 'table' "
      "AND name LIKE '$location%'",
    )) {
      await ds.executeCommand('DROP TABLE ${_q(row.name)}');
    }
  }
}

// -----------------------------------------------------------------------------
// Catalogue rows
// -----------------------------------------------------------------------------

/// One name read from a catalogue (`name`).
@tomReflector
@TomDbTable(
  datasource: "irrelevant",
  table: "irrelevant",
  primaryKeyFields: ["irrelevant"],
)
class TomSnapshotNameRow {
  /// The name.
  @TomDbColumn(columnName: "name")
  String name = "";
}

/// One definition a snapshot keeps.
@tomReflector
@TomDbTable(
  datasource: "irrelevant",
  table: "irrelevant",
  primaryKeyFields: ["irrelevant"],
)
class TomSnapshotObjectRow {
  /// Its place in the restore order.
  @TomDbColumn(columnName: "ordinal")
  int ordinal = 0;

  /// What it defines: `table`, `index`, `trigger`, `view`, `function`,
  /// `foreign_key` or `grant`.
  @TomDbColumn(columnName: "kind")
  String kind = "";

  /// The object's name.
  @TomDbColumn(columnName: "name")
  String name = "";

  /// The statement that creates it.
  @TomDbColumn(columnName: "ddl")
  String ddl = "";
}

/// A sequence a PostgreSQL column owns: its table, column and dependency kind
/// (`a`: `serial`, `i`: identity).
@tomReflector
@TomDbTable(
  datasource: "irrelevant",
  table: "irrelevant",
  primaryKeyFields: ["irrelevant"],
)
class TomSnapshotOwnedSequenceRow {
  /// The sequence.
  @TomDbColumn(columnName: "sequence")
  String sequence = "";

  /// The table owning it.
  @TomDbColumn(columnName: "tbl")
  String table = "";

  /// The column owning it.
  @TomDbColumn(columnName: "col")
  String column = "";

  /// `a` for `serial`, `i` for identity.
  @TomDbColumn(columnName: "kind")
  String kind = "";
}

/// A PostgreSQL sequence's options and position, as text.
@tomReflector
@TomDbTable(
  datasource: "irrelevant",
  table: "irrelevant",
  primaryKeyFields: ["irrelevant"],
)
class TomSnapshotSequenceRow {
  /// The sequence.
  @TomDbColumn(columnName: "name")
  String name = "";

  /// Its type.
  @TomDbColumn(columnName: "data_type")
  String dataType = "";

  /// Its start value.
  @TomDbColumn(columnName: "start_value")
  String startValue = "";

  /// Its lowest value.
  @TomDbColumn(columnName: "min_value")
  String minValue = "";

  /// Its highest value.
  @TomDbColumn(columnName: "max_value")
  String maxValue = "";

  /// Its increment.
  @TomDbColumn(columnName: "increment_by")
  String incrementBy = "";

  /// `true` when it cycles.
  @TomDbColumn(columnName: "cycle")
  String cycle = "";

  /// Its cache size.
  @TomDbColumn(columnName: "cache_size")
  String cacheSize = "";

  /// Its last value, empty when never called.
  @TomDbColumn(columnName: "last_value")
  String lastValue = "";
}

/// A named definition on a table: a constraint, a view, a schema grant.
@tomReflector
@TomDbTable(
  datasource: "irrelevant",
  table: "irrelevant",
  primaryKeyFields: ["irrelevant"],
)
class TomSnapshotConstraintRow {
  /// Its name.
  @TomDbColumn(columnName: "name")
  String name = "";

  /// The table it is on.
  @TomDbColumn(columnName: "tbl")
  String table = "";

  /// Its definition.
  @TomDbColumn(columnName: "def")
  String definition = "";
}

/// A privilege granted on a PostgreSQL relation.
@tomReflector
@TomDbTable(
  datasource: "irrelevant",
  table: "irrelevant",
  primaryKeyFields: ["irrelevant"],
)
class TomSnapshotGrantRow {
  /// The role it is granted to.
  @TomDbColumn(columnName: "grantee")
  String grantee = "";

  /// The table, view or sequence.
  @TomDbColumn(columnName: "object")
  String object = "";

  /// Its relation kind: `r`, `v` or `S`.
  @TomDbColumn(columnName: "kind")
  String kind = "";

  /// The privilege.
  @TomDbColumn(columnName: "privilege")
  String privilege = "";
}
