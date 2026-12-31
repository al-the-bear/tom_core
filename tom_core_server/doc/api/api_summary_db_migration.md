# Tom Core Server API Reference: Database Migration Module

Versioned, file-driven schema migrations. A directory tree describes the
migrations for each data source and schema; the orchestrator (`TomDbMigrations`)
walks it and applies each script through a database-specific migrator
(`TomDbMigrator`), which records what it applied so re-runs are idempotent and
edits to past migrations are detected. Three SQL implementations are provided,
all on one database-neutral base (`TomSqlMigrationAdaptor`): MariaDB
(`MariadbMigrationAdaptor`, for `mariadb` and `mariadb_xa`), PostgreSQL
(`PostgresMigrationAdaptor`, for `postgresql` and `postgresql_xa`) and SQLite
(`SqliteMigrationAdaptor`, for `sqlite`), the latter two on the transactional
base `TomTransactionalSqlMigrationAdaptor`. A migration
with a down script beside it can be rolled back.

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [TomMigrationRun](#tommigrationrun)
  - [TomMigrationResult](#tommigrationresult)
  - [TomMemoryDbMigrator](#tommemorydbmigrator)
  - [TomSchemaVersionCheck](#tomschemaversioncheck)
  - [TomChainVersion](#tomchainversion)
  - [TomSchemaSnapshotter](#tomschemasnapshotter)
  - [TomSchemaSnapshot](#tomschemasnapshot)
  - [TomSqlSchemaSnapshotter](#tomsqlschemasnapshotter)
  - [TomDbMigrations](#tomdbmigrations)
  - [TomDbMigrator](#tomdbmigrator)
  - [TomDbMigrationAdaptor](#tomdbmigrationadaptor)
  - [TomMigrationScript](#tommigrationscript)
  - [TomMigrationFileName](#tommigrationfilename)
  - [TomSqlMigrationAdaptor](#tomsqlmigrationadaptor)
  - [MariadbMigrationAdaptor](#mariadbmigrationadaptor)
  - [TomTransactionalSqlMigrationAdaptor](#tomtransactionalsqlmigrationadaptor)
  - [PostgresMigrationAdaptor](#postgresmigrationadaptor)
  - [SqliteMigrationAdaptor](#sqlitemigrationadaptor)
  - [TomDbVersion](#tomdbversion)
  - [TomSchemaColumn](#tomschemacolumn)
  - [TomSchemaTable](#tomschematable)
  - [TomSchemaModel](#tomschemamodel)
  - [TomSchemaBuilder](#tomschemabuilder)
  - [TomMigrationArtifact](#tommigrationartifact)
  - [TomDdlReplayError](#tomddlreplayerror)
  - [TomDdlReplayResult](#tomddlreplayresult)
  - [TomSchemaDdlReader](#tomschemaddlreader)
  - [TomEntitySchemaReader](#tomentityschemareader)
  - [TomLiveSchemaReader](#tomliveschemareader)
  - [TomSchemaDivergence](#tomschemadivergence)
  - [TomSchemaConvergenceReport](#tomschemaconvergencereport)
  - [TomSchemaConvergenceCheck](#tomschemaconvergencecheck)
  - [TomFrameworkSchemaCheck](#tomframeworkschemacheck)
  - [TomInformationSchemaColumnRow](#tominformationschemacolumnrow)
  - [Exceptions](#exceptions)
    - [TomDbMigrationException](#tomdbmigrationexception)
    - [TomSqlMigrationException](#tomsqlmigrationexception)
    - [MariadbMigrationException](#mariadbmigrationexception)
    - [PostgresMigrationException](#postgresmigrationexception)
    - [SqliteMigrationException](#sqlitemigrationexception)
- [Enums](#enums)
  - [TomMigrationRunState](#tommigrationrunstate)
  - [TomMigrationTargetKind](#tommigrationtargetkind)
  - [TomSchemaSkew](#tomschemaskew)
  - [TomMigrationRepair](#tommigrationrepair)
  - [TomSchemaDivergenceKind](#tomschemadivergencekind)
- [Extensions](#extensions)
  - [TomSqlTypeFamilyCompatibility](#tomsqltypefamilycompatibility)
- [Global Functions and Constants](#global-functions-and-constants)

## Overview

Sources: `lib/src/tomserver/db_migration/db_migration.dart`,
`lib/src/tomserver/db_migration/framework_convergence.dart`,
`lib/src/tomserver/db_migration/mariadb_migration_adapter.dart`,
`lib/src/tomserver/db_migration/memory_migrator.dart`,
`lib/src/tomserver/db_migration/migration_run.dart`,
`lib/src/tomserver/db_migration/postgres_migration_adapter.dart`,
`lib/src/tomserver/db_migration/schema_convergence.dart`,
`lib/src/tomserver/db_migration/schema_ddl_reader.dart`,
`lib/src/tomserver/db_migration/schema_model.dart`,
`lib/src/tomserver/db_migration/schema_snapshot.dart`,
`lib/src/tomserver/db_migration/schema_versions.dart`,
`lib/src/tomserver/db_migration/sql_migration_adaptor.dart`,
`lib/src/tomserver/db_migration/sqlite_migration_adapter.dart`. The SQL lexer both the
applier and the reader are written on, `TomSqlLexer`, is documented with the
[datasources](api_summary_datasources.md#tomsqllexer) module, where it lives.

`TomDbMigrations` is the orchestrator: `migrateAll(root)` applies
`<root>/system/<datasourceName>/<schemaName>/` to the system schema — fatal on
failure — then each tenant type's `<root>/tenant/<type>/<datasourceName>/` to
the type's shared schema and to each tenant with a schema or database of its
own, every `[<version>]-<description>[@<env>…].<ext>` file in ascending version
order through a migrator for the data source's `type`, found via the
`@TomDbMigrationAdaptor` annotation. A failing tenant is marked
`migration-failed` while the others go on; the `TomMigrationResult` lists every
target's `TomMigrationRun`. `migrateDataSource(migrator, dsi, dir, env)` is the
per-data-source half of the system walk and `migrateTree` the one chain of a
type tree, both taking the migrator as a parameter.
It runs every schema of the data source under the migrator's **migration lock**
(`TomDbMigrator.withMigrationLock`): one run per database at a time across every
process, released by the database when the holding process dies — the SQL
adaptors take it as a session lock (`TomSqlDatasource.withSessionLock`).
`TomDbMigrations.withMigrationLock` holds it for a caller's own work. A migration recorded as failed is resolved with
`TomDbMigrations.repair` and a `TomMigrationRepair` — removed, so the next run
applies it again, or marked resolved, so the next run skips it — or from a start
script's command line with `repairFromArgs`. A migration with a **down script**
beside it — `[3]-add_column.down.sql` for `[3]-add_column.sql` — can be undone:
`TomDbMigrations.rollback` undoes the migrations applied above a version, newest
first, under the same lock, and `rollbackFromArgs` does it from a start
script's command line (`--rollback-migrations=system/<datasource>/<schema>/<version>`
or `tenant:<id>/<datasource>/<version>`).
`collectMigrationFiles` never yields a down script, so the forward run and the
convergence check do not see them; `collectDownMigrationFiles` collects them.
`TomDbMigrator` is the per-database migrator contract (`initializeMigration` /
`applyMigration` / `reset`, `withMigrationLock` / `repair` / `rollback`), and a migrator serves **one `(data source, schema)`
pair at a time** — the orchestrator resets and re-initialises it once per schema,
because each schema keeps its own applied-version history. A migration file
name is parsed into a `TomMigrationFileName` (version, description, optional
environment tag). One migration's scripts, as a rollback reads them from the
tree, are a `TomMigrationScript`. `TomSqlMigrationAdaptor` is everything a SQL migrator does
that does not depend on the database: it maintains a `<schema>_versioning`
table whose rows are `TomDbVersion` records, verifies description/checksum
stability of already-applied versions, and refuses a schema whose history
records a failed script. The two adaptors differ in how a script — up or
down — runs.
`MariadbMigrationAdaptor` runs it statement by statement and records a failure
(`success = 0`), because MariaDB does not roll DDL back;
`PostgresMigrationAdaptor` and `SqliteMigrationAdaptor`
(`TomTransactionalSqlMigrationAdaptor`) run the script and its version row in
one transaction, so a failure is rolled back completely and nothing is
recorded; a down script and the deletion of its record are one transaction the
same way.
The checksum is a content digest (`TomSqlMigrationAdaptor.checksumOf`), because it
is written by one process and read back by every later one; a stored value that
is not such a digest (`isWellFormedChecksum`) is reported as unreadable rather
than as an edit.

Both the applier and the DDL reader walk raw SQL text, and both do it through
`TomSqlLexer` — the module's single quote/comment scanner and its single
statement splitter.

The module's second half answers a different question: not *what has been
applied*, but *whether what the migrations describe still matches what the code
expects*. It is built on one vocabulary — a `TomSchemaModel` of
`TomSchemaTable`s of `TomSchemaColumn`s, assembled by a `TomSchemaBuilder` — and
that vocabulary has **three producers**. `TomSchemaDdlReader.replay`
folds a list of `TomMigrationArtifact`s into the model the migration chain
describes, reporting anything it could not read as a `TomDdlReplayError` inside
a `TomDdlReplayResult` rather than throwing. `TomEntitySchemaReader.read` builds
the model the annotated entity classes expect. `TomLiveSchemaReader.read` builds
the model a connected database's catalogue describes, reading
`information_schema.COLUMNS` into `TomInformationSchemaColumnRow`s.
`TomSchemaConvergenceCheck` puts the entity model beside the chain (`verify`) or
beside the live database (`verifyLive`) and reports each disagreement as a `TomSchemaDivergence`
(kind, table, column, origin) in a `TomSchemaConvergenceReport`.
`TomFrameworkSchemaCheck` is the same comparison for the tables the framework
itself owns, with a live variant of its own (`verifyLive`) over the same reader.

**A `Future` in this module means a database is involved.** Reading migration
files is synchronous throughout: `checkAll`, `checkSchema`, `readChain`,
`verify`, `replay`, `verifyChain` and `verifyRowTypes` all return their result
directly, and refuse directly. Only `migrateAll`, `migrateDataSource`,
`migrateTree`, `migrateFromArgs`, `migrateOnStart`, `applyMigration`,
`initializeMigration`, `verifyLive`, `withMigrationLock`, `repair`,
`repairTenant`, `repairFromArgs`, `rollback`, `rollbackTenant`,
`rollbackDataSource` and `rollbackFromArgs` are asynchronous.

## Class Hierarchy

```text
TomDbMigrator  (abstract)
    └── TomSqlMigrationAdaptor  (implements)
            ├── MariadbMigrationAdaptor
            └── TomTransactionalSqlMigrationAdaptor
                    ├── PostgresMigrationAdaptor
                    └── SqliteMigrationAdaptor

TomDbMigrator  (abstract)
    └── TomMemoryDbMigrator  (implements; in memory, for tests)

TomDbMigrations
    ├── migrateAll → TomMigrationResult
    └── runs: List<TomMigrationRun>  (kind: TomMigrationTargetKind enum,
                                      state: TomMigrationRunState enum)
TomMigrationRepair  (enum — the action of TomDbMigrator.repair)
TomDbMigrationAdaptor  (annotation)
TomMigrationScript     (one migration's up and down scripts, for a rollback)
TomMigrationFileName
TomDbVersion

schema vocabulary
    TomSchemaModel
        └── TomSchemaTable
            └── TomSchemaColumn
    TomSchemaBuilder        (mutable accumulator → TomSchemaModel)

producers of a model
    TomSchemaDdlReader      (migration chain → TomDdlReplayResult)
        TomMigrationArtifact
        TomDdlReplayResult
            └── TomDdlReplayError
    TomEntitySchemaReader   (annotated entities → model + divergences)
    TomLiveSchemaReader     (a database's catalogue → model)
        TomInformationSchemaColumnRow

comparison
    TomSchemaConvergenceCheck   (migrations/live vs. entities)
    TomFrameworkSchemaCheck     (migrations/live vs. framework descriptors)
    TomSchemaConvergenceReport
        └── TomSchemaDivergence
            └── TomSchemaDivergenceKind  (enum)

TomServerException  (little_things)
    ├── TomDbMigrationException
    └── MariadbMigrationException
```

## Classes

### TomMigrationRun

One target of a `TomDbMigrations.migrateAll` call — the system schema, a
tenant type's shared schema or one tenant's own schema or database — with where
its run stands, the tenants it serves, when it started and finished, and the
error it failed with. Read through `TomDbMigrations.runs` and
`TomMigrationResult.runs`; the framework readiness check
(`TomFrameworkReadinessAnalyzer`) reports one check per target, and answers not
ready while the system schema's is `running` or `failed`.

- **Extends:** none

#### Constructors

| Constructor | Signature | Description |
| --- | --- | --- |
| `TomMigrationRun` | `const TomMigrationRun(String target, TomMigrationTargetKind kind, TomMigrationRunState state, {List<String> tenants = const [], DateTime? startedAt, DateTime? finishedAt, String? error})` | A run of `target`. |

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `systemTarget` | `static const String` | `system`: the name of the system schema's target. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `sharedTarget` | `static String sharedTarget(String type)` | `shared:<type>`: the name of tenant type `type`'s shared-schema target. |
| `tenantTarget` | `static String tenantTarget(String tenant)` | `tenant:<id>`: the name of tenant `tenant`'s target. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `target` | `String` | The target: `system`, `shared:<type>` or `tenant:<id>` (final). |
| `kind` | `TomMigrationTargetKind` | What the target is (final). |
| `state` | `TomMigrationRunState` | Where the run stands (final). |
| `tenants` | `List<String>` | The tenants the target serves: none for the system schema, every shared tenant of the type for a shared schema, the one tenant for its own (final). |
| `startedAt` | `DateTime?` | When it started; `null` when it has not (final). |
| `finishedAt` | `DateTime?` | When it ended, for a run that has (final). |
| `error` | `String?` | The error a failed run threw, as text (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `finished` | `TomMigrationRun finished(TomMigrationRunState state, {required DateTime at, String? error})` | This run with `state`, `finishedAt` and `error` replaced. |
| `toString` | `String toString()` | *(override)* `<target>: <state>` with the error in parentheses. |

### TomMigrationResult

The outcome of one `TomDbMigrations.migrateAll` call: every target's run, in
the order they started — the system schema first, then the shared schemas,
then the tenants.

- **Extends:** none

#### Constructors

| Constructor | Signature | Description |
| --- | --- | --- |
| `TomMigrationResult` | `TomMigrationResult(Iterable<TomMigrationRun> runs)` | A result of `runs`, kept unmodifiable. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `runs` | `List<TomMigrationRun>` | Every target's run (final). |
| `succeeded` | `bool` | *(getter)* Whether every target succeeded. |
| `rolledBack` | `bool` | *(getter)* Whether an invasive run failed and its schemas were restored: a target is `rolledBack`. |
| `failed` | `List<TomMigrationRun>` | *(getter)* The targets that failed. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `runOf` | `TomMigrationRun? runOf(String target)` | The run of `target`, or `null` when the call did not reach it. |
| `toString` | `String toString()` | *(override)* The runs, separated by `; `. |

### TomMemoryDbMigrator

A `TomDbMigrator` that records what it applies instead of running SQL — for
tests and examples of the orchestration, passed as `migrateAll`'s `migrators`.
Its history is kept per data source and history label (the `<schema>` of the
system tree, `tenant_<type>` of a type's tree) in `history`, which several
instances share as one database is shared by every migrator over it.

- **Implements:** `TomDbMigrator`

#### Constructors

| Constructor | Signature | Description |
| --- | --- | --- |
| `TomMemoryDbMigrator` | `TomMemoryDbMigrator({Map<String, List<int>>? history, Map<String, Map<int, String>>? scripts, Set<String> failing = const {}})` | A migrator over `history` and `scripts` that fails the migrations named in `failing` as `<datasource>/<label>/<version>`. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `history` | `Map<String, List<int>>` | The applied versions by `<datasource>/<label>`, in the order applied (final). |
| `failing` | `Set<String>` | The migrations that fail, as `<datasource>/<label>/<version>`; a failing one throws `db_migration.memory.apply_failed` and is not recorded (final). |
| `scripts` | `Map<String, Map<int, String>>` | The script each applied version was applied with, by `<datasource>/<label>` — what `appliedScripts` answers; shared like `history` (final). |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `keyOf` | `static String keyOf(TomDataSourceInfo dsi, String label)` | The key of `dsi` and `label` in `history`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `applied` | `List<int> applied(TomDataSourceInfo dsi, String label)` | The versions applied to `label` of `dsi`. |
| `initializeMigration` | `Future<void> initializeMigration(TomDataSourceInfo dsi, String schemaName)` | *(override)* Binds to `dsi` and `schemaName`. |
| `applyMigration` | `Future<void> applyMigration(TomDataSourceInfo dsi, String schemaName, int version, String description, String sql, {String? down})` | *(override)* Records `version` unless applied; a version named in `failing` throws `db_migration.memory.apply_failed`; an unbound pair throws `db_migration.memory.not_initialized`. |
| `reset` | `void reset()` | *(override)* Releases the binding. |
| `appliedScripts` | `Future<Map<int, String>> appliedScripts(TomDataSourceInfo dsi, String schemaName)` | *(override)* The applied versions of the pair with their recorded scripts (`''` for one applied without `scripts`). |
| `withMigrationLock` | `Future<R> withMigrationLock<R>(TomDataSourceInfo dsi, Future<R> Function() body)` | *(override)* Runs `body`. |
| `repair` | `Future<void> repair(TomDataSourceInfo dsi, String schemaName, int version, TomMigrationRepair action)` | *(override)* Stops failing `version`, and records it for `markResolved`. |
| `rollback` | `Future<List<int>> rollback(TomDataSourceInfo dsi, String schemaName, int toVersion, Map<int, TomMigrationScript> scripts)` | *(override)* Forgets the versions above `toVersion`, newest first; one without a down script in `scripts` throws `db_migration.memory.no_down_script`. |

### TomSchemaVersionCheck

The comparison of one target — the system schema's histories, or one tenant's —
with the code: per history (`<datasource>/<schema>` for the system schema,
`<datasource>` for a tenant), the code's highest version, the recorded one, and
the lowest code version the recorded schema still serves. Built by
`TomDbMigrations.checkSystemSchema` and `TomTenancy.checkSchemaVersions`.

- **Extends:** none

#### Constructors

| Constructor | Signature | Description |
| --- | --- | --- |
| `TomSchemaVersionCheck` | `const TomSchemaVersionCheck(String target, TomSchemaSkew skew, {Map<String, int> code = const {}, Map<String, int> recorded = const {}, Map<String, int> requires = const {}})` | A check of `target`. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `target` | `String` | `system` or `tenant:<id>` (final). |
| `skew` | `TomSchemaSkew` | How it stands: the worst of its histories (final). |
| `code` | `Map<String, int>` | The highest version the code's tree carries, per history (final). |
| `recorded` | `Map<String, int>` | The highest version the schema recorded, per history; a history never migrated is absent (final). |
| `requires` | `Map<String, int>` | The lowest code version the recorded schema serves, per history: its highest migration not marked expand (final). |
| `detail` | `String` | *(getter)* `current`, or the skew and each history that is not current with its versions — a log line or a readiness check's detail. |

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `expandMarker` | `static const String` | `-- tom:expand`: the leading comment line that declares a migration expand — it only adds, so the release before still works on the schema it leaves. |
| `invasiveMarker` | `static const String` | `-- tom:invasive`: the leading comment line that declares a migration invasive — it changes or removes what the release before uses. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `kindOf` | `static TomMigrationKind? kindOf(String script)` | The kind `script` declares — a leading comment line, before its first statement, that is `expandMarker` or `invasiveMarker` (case and the space after `--` aside; the first counts) — or `null`. |
| `isExpand` | `static bool isExpand(String script)` | Whether `kindOf(script)` is `TomMigrationKind.expand`. |
| `withoutKindMarker` | `static String withoutKindMarker(String script)` | `script` without the line declaring its kind: what the checksum is computed over, so declaring or changing a kind is no edit. Unchanged when it declares none. |
| `requiredCodeVersion` | `static int requiredCodeVersion(Map<int, String> scripts)` | The lowest code version a schema migrated by `scripts` (version → script) serves: the highest version not marked expand, `0` when every one is. |
| `skewOf` | `static TomSchemaSkew skewOf(int code, int? recorded, int? requires)` | How a history recorded at `recorded` (`null`: never migrated) that serves code from `requires` (`null`: only its own version) stands against `code`. |
| `worst` | `static TomSchemaSkew worst(Iterable<TomSchemaSkew> skews)` | The worst of `skews`: behind, then ahead-incompatible, then ahead-compatible, then current. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toString` | `String toString()` | *(override)* `<target>: <detail>`. |

### TomChainVersion

```dart
typedef TomChainVersion = ({int version, int requires});
```

The highest `version` of a migration chain, and the lowest code version a
schema at it serves (`requires`) — what `TomDbMigrations.migrateTree` and
`chainVersion` answer.

### TomSchemaSnapshotter

Takes, restores and discards the snapshot of a schema before an invasive
migration (`TomDbMigrations.snapshotter`). An `abstract interface class`.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `snapshot` | `Future<TomSchemaSnapshot> snapshot(TomDataSourceInfo target)` | Snapshots the schema `target` speaks to: its tables' definitions and rows, and whatever else a restore must recreate. |
| `restore` | `Future<void> restore(TomSchemaSnapshot snapshot)` | Puts the schema back as it was: what was added since is dropped, what was changed or removed recreated. The snapshot stays until `discard`. |
| `discard` | `Future<void> discard(TomSchemaSnapshot snapshot)` | Removes the snapshot. |

### TomSchemaSnapshot

One snapshot of a schema, as `TomSchemaSnapshotter.snapshot` took it.

#### Constructors

| Constructor | Signature | Description |
| --- | --- | --- |
| `TomSchemaSnapshot` | `const TomSchemaSnapshot({required TomDataSourceInfo target, required String schema, required String location, required DateTime takenAt})` | A snapshot of `schema` of `target`, kept at `location`. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `target` | `TomDataSourceInfo` | The data source whose schema was snapshotted — a tenant's routed one, the system schema's registered one (final). |
| `schema` | `String` | The schema: the database on MariaDB, the schema on PostgreSQL, `main` on SQLite (final). |
| `location` | `String` | Where the snapshot is: the snapshot database or schema, or the prefix of the copies on SQLite (final). |
| `takenAt` | `DateTime` | When it was taken (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toString` | `String toString()` | *(override)* `<data source>/<schema> → <location>`. |

### TomSqlSchemaSnapshotter

The default `TomSchemaSnapshotter`: a copy inside the same database server — on
MariaDB a database `<schema>__snap` with the rows and the exact definitions, on
PostgreSQL a schema `<schema>__snap` swapped back by rename, on SQLite
`__tomsnap_` copies and the `sqlite_master` definitions. A snapshot already
there is refused (`db_migration.snapshot.exists`), another engine or a
PostgreSQL schema with types of its own `db_migration.snapshot.unsupported`; a
failed copy is `db_migration.snapshot.failed`, a failed restore
`db_migration.snapshot.restore_failed`. See
[Snapshots](../db_migration.md#snapshots).

- **Implements:** `TomSchemaSnapshotter`

#### Constructors

| Constructor | Signature | Description |
| --- | --- | --- |
| `TomSqlSchemaSnapshotter` | `const TomSqlSchemaSnapshotter()` | The snapshotter. |

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `suffix` | `static const String` | `__snap`: the suffix of a snapshot database or schema. |
| `objectTable` | `static const String` | `tom_schema_snapshot_object`: the table a snapshot keeps its definitions in. |
| `sqlitePrefix` | `static const String` | `__tomsnap_`: the prefix of SQLite's copies. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `snapshotName` | `static String snapshotName(String schema, int maxLength)` | `<schema>__snap`, shortened with a digest of the full name to fit `maxLength` (64 on MariaDB, 63 on PostgreSQL). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `snapshot` | `Future<TomSchemaSnapshot> snapshot(TomDataSourceInfo target)` | *(override)* Copies the schema by its engine. |
| `restore` | `Future<void> restore(TomSchemaSnapshot snapshot)` | *(override)* Restores the schema by its engine. |
| `discard` | `Future<void> discard(TomSchemaSnapshot snapshot)` | *(override)* Drops the snapshot database, schema or copies. |

The catalogue rows it reads — `TomSnapshotNameRow` (`name`),
`TomSnapshotObjectRow` (`ordinal`, `kind`, `name`, `ddl`),
`TomSnapshotOwnedSequenceRow` (`sequence`, `table`, `column`, `kind`),
`TomSnapshotSequenceRow` (`name`, `dataType`, `startValue`, `minValue`,
`maxValue`, `incrementBy`, `cycle`, `cacheSize`, `lastValue`),
`TomSnapshotConstraintRow` (`name`, `table`, `definition`) and
`TomSnapshotGrantRow` (`grantee`, `object`, `kind`, `privilege`) — are
reflected result rows, every field a `String` but `ordinal` (`int`).

### TomDbMigrations

The migration orchestrator: discovers migrator adaptors by reflection and drives
migrations from a migration root — `system/<datasource>/<schema>/` for the
system schema, `tenant/<type>/<datasource>/` for each tenant type's targets.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `configurationKey` | `static const String` | `migrations`: the configuration path of the migration settings — `onStart`, `root`, `parallelism` (`migrateOnStart`). |
| `systemTreeName` | `static const String` | `system`: the folder of the system tree under a migration root. |
| `tenantTreesName` | `static const String` | `tenant`: the folder of the tenant types' trees under a migration root. |
| `migrateOption` | `static const String` | `migrate`: the command-line option asking for `migrateAll`, `--migrate`. |
| `migrateTenantOption` | `static const String` | `migrate-tenant`: the command-line option migrating one tenant, `--migrate-tenant=<id>`. |
| `migrateParallelismOption` | `static const String` | `migrate-parallelism`: the command-line option bounding the tenants migrated at once, `--migrate-parallelism=<n>`. |
| `repairMigrationOption` | `static const String` | `repair-migration`: the command-line option naming the record to repair, `--repair-migration=system/<datasource>/<schema>/<version>` or `--repair-migration=tenant:<id>/<datasource>/<version>`. |
| `repairActionOption` | `static const String` | `repair-action`: the command-line option choosing the repair, `--repair-action=remove` or `--repair-action=resolve`. |
| `rollbackMigrationsOption` | `static const String` | `rollback-migrations`: the command-line option asking for a rollback, `--rollback-migrations=system/<datasource>/<schema>/<version>` or `--rollback-migrations=tenant:<id>/<datasource>/<version>`, keeping the migrations up to `<version>` (`-1` for none). |
| `downSuffix` | `static const String` | `.down`: the suffix that marks a down script — `[3]-add_column.down.sql` undoes `[3]-add_column.sql`, `[3]-x@dev.down.sql` undoes `[3]-x@dev.sql`. |
| `systemSchemaCheck` | `static TomSchemaVersionCheck? get` | The last `checkSystemSchema` answer of this process, or `null`; the readiness check lists it while it is not current. |
| `runs` | `static List<TomMigrationRun> get` | Every target's run in this process's most recent `migrateAll` call, as it stands now — running ones included, in the order they started; empty before the first call. The fact the framework readiness check reads: a running, failed or rolled-back system schema keeps the server from traffic; a failed tenant is reported while the others are served. |
| `snapshotter` | `static TomSchemaSnapshotter` | What takes, restores and discards the snapshot of a schema before an invasive migration; `TomSqlSchemaSnapshotter` by default. Settable. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `requireMigrationsDirectory` | `static void requireMigrationsDirectory(Directory directory, String role)` | Asserts that `directory` — playing the role named by `role` — exists, throwing `db_migration.migration.migrations_directory_not_found` if it does not. A tree a tool is told to walk is an input, not content: absent, it means the configured path is wrong, and tolerating it makes both tools succeed vacuously (the engine reports migrations complete against an untouched database; `TomSchemaConvergenceCheck.checkAll` returns an empty report list no call site can tell apart from "every pair converged"). A relative path is reported with what it resolved to as well, since its usual cause is the right path read from the wrong working directory; an absolute one is not repeated. Shared with the convergence check so the two entry points cannot disagree about whether an absent tree is a failure. |
| `collectMigrationFiles` | `static Map<String, File> collectMigrationFiles(Iterable<FileSystemEntity> entries)` | Collects the files among `entries` keyed by basename without extension — the key everything downstream identifies a migration by — skipping non-file entries, the ones `isNotAMigrationFile` recognises and down scripts (`isDownMigration`). Two files whose basenames collide (`[3]-add_index.sql` and `[3]-add_index.ddl`, or a stray `[3]-add_index.orig`) throw `db_migration.migration.duplicate_migration_basename` naming both paths in a stable order. Keeping whichever the directory listing yielded last was not a tie-break but a silent coin toss, and an editor backup ending in `.orig` strips to the same key as the `.sql` it backed up — so the losing file could be the one meant to run. Shared with `TomSchemaConvergenceCheck.readChain`, so the check cannot accept a tree the engine refuses. |
| `isDownMigration` | `static bool isDownMigration(String basename)` | Whether `basename` (without its extension) names a down script — ends in `downSuffix`. `collectMigrationFiles` skips such names, so neither the forward run nor the convergence check sees a down script. |
| `collectDownMigrationFiles` | `static Map<String, File> collectDownMigrationFiles(Iterable<FileSystemEntity> entries)` | The down scripts among `entries`, keyed by the basename of the migration each undoes (`[3]-add_column` for `[3]-add_column.down.sql`), skipping non-file entries and what `isNotAMigrationFile` recognises. Two down scripts for one migration (`[3]-x.down.sql` and `[3]-x.down.ddl`) throw `db_migration.migration.duplicate_migration_basename`, naming both paths in a stable order, as two up files do. |
| `isNotAMigrationFile` | `static bool isNotAMigrationFile(String name)` | Whether a file's basename (with extension) is one a schema directory may hold without being a migration: a **dot-file** (`.DS_Store`, `.gitkeep`, an editor's swap file), or one of the fixed, case-insensitive list `readme.md` / `thumbs.db` / `desktop.ini`. Everything else is collected and so must parse — a mis-typed `[3]-add_index.sqll` and an editor's `[3]-add_index.orig` are both still reported, which an extension filter would have made invisible. The rule exists because the argument for refusing an unparseable name is about files a developer put there, and does not reach the ones an operating system or a file explorer writes without being asked, where the refusal is a startup failure whose fix is to delete a file the operator did not create. |
| `parseMigrationFileName` | `static TomMigrationFileName parseMigrationFileName(String basename)` | Parses a migration file's basename (without extension) into version, description and optional environment tag; throws `TomDbMigrationException` on a malformed name. |
| `orderMigrationNames` | `static List<({String basename, TomMigrationFileName parsed})> orderMigrationNames(Iterable<String> basenames)` | Parses `basenames` and returns them ordered by ascending numeric version, each paired with its parsed name. Two names claiming the **same version** throw `db_migration.migration.duplicate_migration_version`, naming both in a stable order. The version is the whole of a migration's recorded identity, so a pair sharing one applies twice on the first run — a migrator's applied-version list is an initialisation snapshot, so the second call cannot see the first — in an order the sort does not define, and leaves the versioning table holding two rows for one version; the next run matches the first of them against the other's script and reports a description/checksum mismatch, blaming an edit that never happened. Compared on the parsed integer, so `[1]` and `[001]` collide, and checked **before** environment selection, so a tagged and an untagged file cannot share a version either — a tag decides which of the pair runs *here*, not which row the shared history keeps, and a tree may not be valid on one box and broken on the next. Shared with `TomSchemaConvergenceCheck.readChain`, which has no environment to filter by at all. |
| `resolveActiveEnvironment` | `static String resolveActiveEnvironment()` | The environment name migrations are filtered against, via `TomRuntime` (falling back to the production-safe default). |
| `selectForEnvironment` | `static List<({String basename, TomMigrationFileName parsed})> selectForEnvironment(Iterable<({String basename, TomMigrationFileName parsed})> ordered, String environmentName)` | Filters an ordered migration list to those applying in `environmentName`, preserving order. |
| `migrateAll` | `static Future<TomMigrationResult> migrateAll(String root, {int parallelism = 1, String? tenant, TomDbMigrator Function(TomDataSourceInfo dsInfo)? migrators})` | Migrates the system schema, then every tenant by its type. Checks the whole tree first — the root exists (`db_migration.migration.migrations_directory_not_found`), holds only `system/` and `tenant/` (`db_migration.layout.unknown_entry`), every type folder is a declared type (`db_migration.tenant.undeclared_type`) and every data-source folder of a type tree is routed by the type (`db_migration.tenant.unrouted_datasource`). Then applies `system/` to the registered data sources, unrouted — **fatal**: a failure is recorded and rethrown; then each type's tree once to its shared schema (target `shared:<type>`) and to each tenant with a schema or database of its own (`tenant:<id>`), at most `parallelism` at once (below one: `db_migration.migration.invalid_parallelism`), each under its database's migration lock and `TomTenantRegistry.withMigrationLock` of the target, under the history `tenantHistoryLabel(type)`. Every migration must declare its kind (`db_migration.kind.undeclared`, before anything runs). A target with expand migrations only migrates while its tenants keep their status — `active` (a `suspended` one `suspended`) with `setMigrated(id, '<datasource>', highest version)` on success; on failure a served tenant stays served with the failure as its detail, one not yet served goes `migration-failed` — and a failing target does not stop the others. When an invasive migration is pending anywhere the run is one unit: each schema it is pending in is snapshotted (`snapshotter`) before its migration, its tenants are `migrating` until the run is settled; the first failure stops the run and restores every snapshot (targets `rolledBack`, tenants back to their status before), and success discards them and records and releases the tenants. Without a tenancy it applies `system/` and the type `default`'s tree to the registered data sources. `tenant` migrates that tenant's target alone, not the system schema (`tenancy.tenant.unknown` for one the deployment does not have). `migrators` replaces `newMigratorFor`. Records every target in `runs`. |
| `migrateTenant` | `static Future<TomMigrationRun?> migrateTenant(String tenantId, {String? root, TomTenancy? tenancy, TomDbMigrator Function(TomDataSourceInfo dsInfo)? migrators})` | Migrates one tenant's target by its type's tree — its own schema or database, or its type's shared schema — and answers the run, or `null` when the type has no tree. As `migrateAll` does for one target — an invasive change as a unit of its own, snapshotted and restored on failure —, recorded in `runs`; a failed migration is reported by the run, not thrown. `tenancy` is the installed one unless given. What `TomTenancy.addTenant` and `TomTenancy.migrateTenant` call. |
| `resetRuns` | `static void resetRuns()` | Forgets `runs` and `systemSchemaCheck`, as a fresh process starts. For tests. |
| `migrateTree` | `static Future<TomChainVersion?> migrateTree(TomDbMigrator migrator, TomDataSourceInfo dsInfo, Directory chain, String label, String environmentName)` | Applies the one chain in `chain` — a type tree's `<datasource>/` folder — to `dsInfo` under the history `label`, through `migrator` and under `dsInfo`'s migration lock; answers the highest version it holds for `environmentName` and the lowest code version that schema serves (`TomSchemaVersionCheck.requiredCodeVersion`), or `null` when it holds none. |
| `requireKinds` | `static Map<String, TomMigrationKind> requireKinds(Directory chain)` | The kind every migration of `chain` declares, by file basename, or `db_migration.kind.undeclared` naming the first that declares none. `migrateAll`, `migrateTenant` and every chain applied check it before anything runs. |
| `requiresKey` | `static String requiresKey(String datasource)` | `<datasource>/requires`: the registry key under which `migrateAll` records, beside a tenant's version of `datasource`, the lowest code version its schema serves. |
| `chainVersion` | `static TomChainVersion? chainVersion(Directory chain, String environmentName)` | The highest version of the one chain in `chain` that applies in `environmentName`, with the lowest code version a schema at it serves; `null` for a chain with none. |
| `treeVersions` | `static Map<String, int> treeVersions(Directory tree, String environmentName)` | The highest version of each `<datasource>/` chain of a tenant type's `tree` that applies in `environmentName` — what this code expects of a tenant of the type; empty for a missing tree. |
| `checkSystemSchema` | `static Future<TomSchemaVersionCheck> checkSystemSchema(String root, {TomDbMigrator Function(TomDataSourceInfo dsInfo)? migrators})` | Compares the system tree under `root` with the system schema, per `<datasource>/<schema>` history: behind when a version the code carries for the active environment is not applied (`TomDbMigrator.appliedScripts`) — a set comparison, so a gap below the history's highest counts; ahead when versions are applied above the code's highest, served when every one is marked expand (`requires`: the highest of them not marked expand, `0` for none). Several packages may contribute to one history; each is judged only by what lies above its own versions. Reads only; records the answer in `systemSchemaCheck`. |
| `guardSystemSchema` | `static Future<TomSchemaVersionCheck> guardSystemSchema(String root, {Duration wait = Duration.zero, Duration poll = const Duration(seconds: 2), TomDbMigrator Function(TomDataSourceInfo dsInfo)? migrators})` | `checkSystemSchema`, refusing a schema that does not serve this code: behind, `db_migration.schema.system_behind` — after waiting up to `wait`, checking every `poll` — and ahead by a migration not marked expand, `db_migration.schema.system_ahead`; both carry the versions (`code`, `recorded`, `requires`). Ahead by expand migrations only is logged and answered. |
| `guardOnStart` | `static Future<TomSchemaVersionCheck?> guardOnStart(Object? config, String defaultRoot, {TomDbMigrator Function(TomDataSourceInfo dsInfo)? migrators})` | `guardSystemSchema` as the `migrations` settings say — `guard` (default `true`), `onBehind: refuse \| wait` (default `refuse`), `waitSeconds` (default 300), `root` (else `defaultRoot`) — when the root exists; `null` when not run. A malformed setting throws `db_migration.config.invalid`. Called by `TomServer.start` after `migrateOnStart`. |
| `newMigratorFor` | `static TomDbMigrator newMigratorFor(TomDataSourceInfo dsInfo)` | A fresh migrator for `dsInfo`'s type from the scanned adaptors — one per target, so targets migrated at once share no binding. An unknown type throws `db_migration.migration.no_migrator_found_for_datasource_type`. |
| `tenantHistoryLabel` | `static String tenantHistoryLabel(String type)` | `tenant_<type>`: the history label of tenant type `type`'s tree — its versioning table is `tenant_<type>_versioning` in every target. |
| `tenantTreeOf` | `static String tenantTreeOf(String root, TomTenantType? type, String name)` | The directory of tenant type `name`'s tree: `type`'s own `TomTenantType.migrations`, else `<root>/tenant/<name>`. |
| `migrateFromArgs` | `static Future<TomMigrationResult?> migrateFromArgs(List<String> args, String root)` | Runs the migration `args` ask for against `root` — `--migrate` (`migrateAll`), `--migrate-tenant=<id>` (that tenant alone), `--migrate-parallelism=<n>` — and answers its result, or `null` when they ask for none. A start script exits on a result, non-zero when it did not succeed. A malformed request throws `db_migration.migration.invalid_arguments`. |
| `migrateOnStart` | `static Future<TomMigrationResult?> migrateOnStart(Object? config, String defaultRoot)` | Runs `migrateAll` when the `configurationKey` settings `config` say `onStart: true`, against their `root` or `defaultRoot` with their `parallelism`; answers the result, or `null` when not asked. A non-map or a parallelism that is not a whole number throws `db_migration.config.invalid`. Called by `TomServer.start`. |
| `migrateDataSource` | `static Future<void> migrateDataSource(TomDbMigrator migrator, TomDataSourceInfo dsInfo, Directory dataSourceDirectory, String environmentName)` | Applies every schema under `dataSourceDirectory` through `migrator`, resetting and re-initialising it **once per schema**, all under `migrator.withMigrationLock(dsInfo, …)` — a second process migrating the same database waits, then finds the migrations applied. Split out of `migrateAll` so the walk can be driven with a caller-supplied migrator. |
| `withMigrationLock` | `static Future<R> withMigrationLock<R>(String datasourceName, Future<R> Function() body)` | Runs `body` holding the migration lock of the registered data source `datasourceName`, unrouted — see `TomDbMigrator.withMigrationLock` — for a caller's own work that must not overlap a migration of that database. An unknown name or type throws `db_migration.migration.no_datasource_info_found` / `db_migration.migration.no_migrator_found_for_datasource_type`. |
| `repair` | `static Future<void> repair(String datasourceName, String schemaName, int version, TomMigrationRepair action)` | Resolves the failed record of migration `version` in the system history `schemaName` of the registered data source `datasourceName` by `action` — see `TomDbMigrator.repair`. Resolves the data source, unrouted, and its migrator as `migrateAll` does, with the same keys. |
| `repairTenant` | `static Future<void> repairTenant(String tenant, String datasource, int version, TomMigrationRepair action)` | Resolves the failed record of migration `version` of data source `datasource` in tenant `tenant`'s target — its own schema or database, or its type's shared schema — in the history `tenantHistoryLabel(type)`. `tenancy.tenant.unknown` for a tenant the installed tenancy does not have. |
| `repairFromArgs` | `static Future<bool> repairFromArgs(List<String> args)` | Runs the repair `args` ask for — `--repair-migration=system/<datasource>/<schema>/<version>` (`repair`) or `--repair-migration=tenant:<id>/<datasource>/<version>` (`repairTenant`) with `--repair-action=remove` (`TomMigrationRepair.remove`) or `--repair-action=resolve` (`TomMigrationRepair.markResolved`) — and answers whether they asked for one. A start script calls it once its data sources are registered and exits on `true`. Without `repairMigrationOption` it does nothing and answers `false`. A target of neither form — an empty part, a version that is not a whole number — or a missing or unknown action throws `db_migration.repair.invalid_arguments` before anything is looked up. |
| `rollback` | `static Future<List<int>> rollback(String root, {required String datasource, required String schema, required int toVersion})` | Undoes the migrations of the system history `schema` of the registered data source `datasource` applied above `toVersion` — every one for `-1` — newest first by installation order, with the down scripts beside them in `<root>/system/<datasource>/<schema>/`, under the migration lock, and answers the versions undone in the order they were. Resolves the data source and its migrator as `migrateAll` does, with the same keys; see `rollbackDataSource` for the rest. |
| `rollbackTenant` | `static Future<List<int>> rollbackTenant(String root, {required String tenant, required String datasource, required int toVersion})` | `rollback` for tenant `tenant`'s target — its own schema or database, or its type's shared schema — with the down scripts of its type's tree (`tenantTreeOf(root, …)/<datasource>/`), in the history `tenantHistoryLabel(type)`, under the migration lock and the registry's lock of the target. |
| `rollbackDataSource` | `static Future<List<int>> rollbackDataSource(TomDbMigrator migrator, TomDataSourceInfo dsInfo, Directory dataSourceDirectory, String schema, {required int toVersion})` | `rollback` with a caller-supplied `migrator`, for the schema directory `schema` under `dataSourceDirectory`. A `toVersion` below `-1` throws `db_migration.rollback.invalid_target`; a missing schema directory `db_migration.migration.migrations_directory_not_found`. Reads every migration of the tree with its down script — whatever its environment tag, since a rollback undoes what the history records — into `TomMigrationScript`s keyed by version, then calls `migrator.rollback` under `migrator.withMigrationLock`, after a `reset()`. |
| `rollbackFromArgs` | `static Future<bool> rollbackFromArgs(List<String> args, String root)` | Runs the rollback `args` ask for — `--rollback-migrations=system/<datasource>/<schema>/<version>` (`rollback`) or `--rollback-migrations=tenant:<id>/<datasource>/<version>` (`rollbackTenant`) — against the migration root `root`, logs the versions undone and answers whether they asked for one; the counterpart of `repairFromArgs`, called by a start script that exits on `true`. Without `rollbackMigrationsOption` it does nothing and answers `false`. A target of neither form — an empty part, a version that is not a whole number — throws `db_migration.rollback.invalid_arguments` before anything is looked up. |
| `instantiateMigrator` | `static TomDbMigrator instantiateMigrator(Object? candidate, Object? Function() construct)` | Builds one scanned adaptor candidate, turning a throwing constructor or a class that does not implement `TomDbMigrator` into a `TomDbMigrationException` naming `candidate`. A constructor error and its trace are forwarded as the raised exception's **root cause**. Parameterised by `construct` rather than the reflected class, because the scan's registry is a global no test can populate. |

### TomDbMigrator

The contract a database-specific migrator implements: binds to a
`(data source, schema)` pair and prepares its version tracking, applies (or
verifies) each migration script in ascending version order, and releases the
binding. The unit of state is the **pair**, not the data source — one data
source routinely holds several schemas, each with its own applied-version
history.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `initializeMigration` | `Future<void> initializeMigration(TomDataSourceInfo dsi, String schemaName)` | Binds this migrator to the `(dsi, schemaName)` pair — **rebinding**, so the loaded version state is replaced, not accumulated — and prepares that pair's version tracking. Returns nothing: the applied-version history it loads is the useful output, and no single number stands for it, so representing it is left to the implementation (see `MariadbMigrationAdaptor.versions`). |
| `applyMigration` | `Future<void> applyMigration(TomDataSourceInfo dsi, String schemaName, int version, String description, String sql, {String? down})` | Applies — or verifies, if already applied — the identified migration. `down` is its down script as the tree holds it (`null` without one): its checksum is recorded with the migration, so a `rollback` can refuse a down script edited since. |
| `reset` | `void reset()` | Releases the current `(data source, schema)` binding and its applied-version state, so this instance can serve the next pair. |
| `appliedScripts` | `Future<Map<int, String>> appliedScripts(TomDataSourceInfo dsi, String schemaName)` | The migrations applied successfully to `schemaName` in `dsi`, version to recorded script — empty when nothing was applied there. Read only: creates no versioning table, binds nothing. What the schema version guard compares with the code. |
| `withMigrationLock` | `Future<R> withMigrationLock<R>(TomDataSourceInfo dsi, Future<R> Function() body)` | Runs `body` holding `dsi`'s migration lock: one migration run per database at a time, across every process that migrates it. Released when `body` returns or throws, and by the database when the process holding it dies. Re-entrant, so a caller may hold it around several runs and the runs inside take it without waiting for themselves. |
| `repair` | `Future<void> repair(TomDataSourceInfo dsi, String schemaName, int version, TomMigrationRepair action)` | Resolves the failed record of migration `version` in `schemaName` — the record that makes `initializeMigration` refuse the schema — by `action`, under the migration lock. Changes the history only; never runs a script. The next run applies a `remove`d migration again and skips a `markResolved` one. |
| `rollback` | `Future<List<int>> rollback(TomDataSourceInfo dsi, String schemaName, int toVersion, Map<int, TomMigrationScript> scripts)` | Undoes every migration of `schemaName` applied above `toVersion` — all of them for `-1` — newest first by installation order, with the down scripts of `scripts` (keyed by version), and answers the versions it undid in that order. Checked before anything runs: every migration to undo has a down script and is recorded with the description and the up script `scripts` holds, and its down script is the one recorded when it was applied, where one was recorded. The caller holds the migration lock. |

### TomDbMigrationAdaptor

Annotation marking a `TomDbMigrator` implementation as the migrator for a named
data-source `type`, and for every type in `alsoServes` — the two-phase variant
of a database speaks the same SQL as the plain one. Migrators are discovered by
scanning `tomReflector`; one instance serves all of an adaptor's types, and a
type claimed by two adaptors is refused with
`db_migration.initialization.found_more_than_one_migration_adapter`.

#### Constructors

```dart
const TomDbMigrationAdaptor(String type, {List<String> alsoServes = const []})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `type` | `String` | The data-source type this migrator serves (matches `TomDataSourceInfo.type`). |
| `alsoServes` | `List<String>` | Further data-source types this migrator serves — `["mariadb_xa"]` on `MariadbMigrationAdaptor`, `["postgresql_xa"]` on `PostgresMigrationAdaptor`, none on `SqliteMigrationAdaptor`. |

### TomMigrationScript

One migration's scripts, as a rollback reads them from the tree: the
description and the up script it was applied with, and its down script — `null`
when the tree has none. `TomDbMigrations.rollbackDataSource` builds them;
`TomDbMigrator.rollback` reads them.

#### Constructors

```dart
const TomMigrationScript(String description, String up, [String? down])
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `description` | `String` | The description from the file name (final). |
| `up` | `String` | The script the migration was applied with (final). |
| `down` | `String?` | The script that undoes it, or `null` (final). |

### TomMigrationFileName

A migration file name parsed into its numeric `version`, `description` and
optional `environments` tag. An untagged migration applies in every environment;
a tagged one applies only when the active environment name is listed.

#### Constructors

```dart
const TomMigrationFileName(
  int version,
  String description, [
  List<String> environments = const [],
])
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `version` | `int` | The numeric version from the `[<version>]` prefix. |
| `description` | `String` | The `<description>` part (letters and underscores). |
| `environments` | `List<String>` | The environment names this migration is tagged for; empty means untagged (applies everywhere). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `appliesInEnvironment` | `bool appliesInEnvironment(String environmentName)` | Whether this migration applies when the active environment is `environmentName`. |

### TomSqlMigrationAdaptor

The part of a SQL `TomDbMigrator` that does not depend on the database. Per
schema it maintains a `<schema>_versioning` table recording every applied
migration and verifies description/checksum stability of already-applied
versions. `initializeMigration` binds the instance to one `(data source,
schema)` pair, creates that table if absent and loads the applied `versions`;
`applyMigration` skips a version already present — after verifying its
description and script checksum are unchanged — and otherwise hands the script
to the database's `applyScript`. `initializeMigration` refuses to run against a
schema whose history records a failed script, because a recorded failure left
a part-applied schema behind.

One instance serves every schema of every data source of its type in turn, so
`initializeMigration` **rebinds**: it replaces the loaded `versions` rather than
adding to them, and `applyMigration` refuses to run against a pair the instance
is not currently bound to.

It also holds the migration lock — the data source's session lock named
`migrationLockName(databaseName)`, waited for up to `lockWait` — repairs a
failed record, and rolls applied migrations back through the database's
`revertScript`.

Every key it raises carries the adaptor's prefix — `applyKeyPrefix` for
`applyMigration`, `recordMigration` and `rollback`, `initializeKeyPrefix` for
`initializeMigration`, `withMigrationLock` and `repair` — so a key names the
database it came from:
`mariadb_migration.apply_migration.checksum_mismatch`,
`postgres_migration_adapter.initialize.version_query_failed`.

- **Implements:** `TomDbMigrator`

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `adaptorLabel` | `String` | *(getter, protected, abstract)* How the adaptor names itself in messages — `MariadbMigrationAdaptor`, `PostgresMigrationAdaptor`. |
| `applyKeyPrefix` | `String` | *(getter, protected, abstract)* The prefix of the keys `applyMigration` raises — `mariadb_migration`, `postgres_migration`. |
| `initializeKeyPrefix` | `String` | *(getter, protected, abstract)* The prefix of the keys `initializeMigration` raises — `mariadb_migration_adapter`, `postgres_migration_adapter`. |
| `versions` | `List<TomDbVersion>` | The migrations already applied to the schema this instance is bound to — a snapshot taken by `initializeMigration`, **not** extended as `applyMigration` runs (an applied migration is written to the table, not added here). Ordered by **installation order, oldest first** (`installedRank`), which differs from version order whenever migrations were applied out of numeric order — ordinary once environment tags (C-16) are in play. Sort a copy by `version` if version order is what you need. |

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `lockWait` | `static Duration` | How long `withMigrationLock` waits for another process's run to finish before throwing `error.datasource.session_lock_timeout`; 10 minutes. Generous on purpose: the process holding the lock is migrating, and a long migration is not a dead process — a dead one releases at once. Settable. |
| `downChecksumColumnDdl` | `static const String` | `downChecksum VARCHAR(200) NOT NULL DEFAULT ''`: the down script checksum column, as `versioningTableDdl` and `upgradeVersioningTable` declare it. Empty for a migration applied without a down script, and for one applied before the column existed until a run sees its down script. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `migrationLockName` | `static String migrationLockName(String databaseName)` | The session-lock name of `databaseName`'s migration lock: `tom_db_migration:<databaseName>`. MariaDB's lock names are server-wide and at most 64 characters, so the name carries the database, and a name that would not fit carries the leading characters of the database name's `checksumOf` instead. |
| `checksumOf` | `static String checksumOf(String sql)` | The checksum recorded for a migration script: the lowercase hex SHA-256 of its UTF-8 bytes, without the line declaring its kind (`TomSchemaVersionCheck.withoutKindMarker`). Public because it *is* the definition of the stored value — a test pins it to a constant, and an operator repairing a row needs to compute what the adaptor expects. It replaced `String.hashCode`, which Dart guarantees only within one run. |
| `checksumMatches` | `static bool checksumMatches(String recorded, String sql)` | Whether `recorded` is `checksumOf(sql)`, or the digest of the whole script as an earlier release recorded it for a script that already carried its kind marker. |
| `isWellFormedChecksum` | `static bool isWellFormedChecksum(String checksum)` | Whether `checksum` is a value this adaptor could have written — exactly 64 lowercase hex characters, anchored. The counterpart of `checksumOf`: a stored value that fails it is not evidence of an edit but of a row written by something else (the column's `DEFAULT ''`, an older schema, a hand-written repair), and is reported as `checksum_unreadable` rather than `checksum_mismatch`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `migrationException` | `TomServerException migrationException(String key, String message, {Map<String, dynamic>? parameters, Object? rootException, bool autoLog = false})` | *(protected, abstract)* The exception this adaptor throws, carrying `key` — its own `TomSqlMigrationException` subtype. |
| `versioningTableDdl` | `String versioningTableDdl(String schemaName)` | *(abstract)* The `CREATE TABLE IF NOT EXISTS` of `schemaName`'s versioning table, in this database's words. |
| `upgradeVersioningTable` | `Future<void> upgradeVersioningTable(TomDataSourceInfo dsi, String schemaName)` | *(protected)* Adds `downChecksum` to a versioning table created before the column existed; run by every `initializeMigration` after the `CREATE TABLE IF NOT EXISTS`, a no-op on a table that has it. The default is `ALTER TABLE ... ADD COLUMN IF NOT EXISTS`, which MariaDB and PostgreSQL read. A failure is `<initializeKeyPrefix>.initialize.schema_creation_failed`. |
| `applyScript` | `Future<void> applyScript(TomDataSourceInfo dsi, String schemaName, int version, String description, String sql, {String? down})` | *(protected, abstract)* Runs `sql` — migration `version` of `schemaName` — and records it in the versioning table with the checksum of `down`, or throws `<applyKeyPrefix>.apply_migration.failed`, carrying the script's error as its root cause. |
| `revertScript` | `Future<void> revertScript(TomDataSourceInfo dsi, String schemaName, int version, String description, String downSql)` | *(protected, abstract)* Runs `downSql` — the down script of migration `version` of `schemaName` — and deletes the migration's record (`forgetMigration`), or throws `<applyKeyPrefix>.rollback_migration.failed`, carrying the script's error as its root cause. |
| `forgetMigration` | `Future<void> forgetMigration(TomDataSourceInfo dsi, String schemaName, int version)` | *(protected)* Deletes the record of migration `version` from `schemaName`'s versioning table, so a later forward run applies it again. |
| `recordMigration` | `Future<void> recordMigration(TomDataSourceInfo dsi, String schemaName, int version, String description, String sql, {String? down, required bool success, required int elapsedMs})` | *(protected)* Inserts migration `version`'s row, with the checksum of its `down` script (empty without one) — every value a bound parameter, since a script routinely contains quote characters. A failure is `<applyKeyPrefix>.apply_migration.update_version_table_failed`. |
| `reset` | `void reset()` | *(override)* Drops the `(data source, schema)` binding and the applied-versions list. |
| `appliedScripts` | `Future<Map<int, String>> appliedScripts(TomDataSourceInfo dsi, String schemaName)` | *(override)* The successful rows of `<schemaName>_versioning`, version to recorded script; empty when the table does not exist in the data source's current schema (checked in `information_schema.tables`, not created). |
| `applyMigration` | `Future<void> applyMigration(TomDataSourceInfo dsi, String schemaName, int version, String description, String sql, {String? down})` | *(override)* Throws `<applyKeyPrefix>.apply_migration.not_initialized_for_schema` unless bound to this exact pair; then skips (after verifying) an applied version, otherwise runs `applyScript`. Verification of an applied version fails with `description_mismatch`, `checksum_unreadable` (the stored value is not a digest this adaptor could have written) or `checksum_mismatch` (it is a digest, but a different one) — each message naming the data source, schema and version, since one instance walks them all. An applied row without a down script checksum gets `down`'s (a failure is `update_version_table_failed`); a `down` that differs from the recorded one is logged as a warning. |
| `withMigrationLock` | `Future<R> withMigrationLock<R>(TomDataSourceInfo dsi, Future<R> Function() body)` | *(override)* `TomSqlDatasource.withSessionLock(migrationLockName(databaseName), body, wait: lockWait)` on `dsi`'s data source. A data source that is not a `TomSqlDatasource` is refused with `<initializeKeyPrefix>.lock.not_a_sql_datasource`. |
| `repair` | `Future<void> repair(TomDataSourceInfo dsi, String schemaName, int version, TomMigrationRepair action)` | *(override)* Under the migration lock: `reset()`s the binding, so the next run reads the history again; reads `version`'s rows whose `success` is not `1` and refuses when there are none with `<initializeKeyPrefix>.repair.no_failed_record` (parameters `schema`, `datasource`, `version`); then deletes them (`remove`) or sets `success = 1` on them (`markResolved`) and logs the repair. A failed read or write is `<initializeKeyPrefix>.repair.failed`, carrying the database's error as its root cause. |
| `rollback` | `Future<List<int>> rollback(TomDataSourceInfo dsi, String schemaName, int toVersion, Map<int, TomMigrationScript> scripts)` | *(override)* `initializeMigration`s the pair — so a recorded failure still refuses the schema — and takes the `versions` above `toVersion`, newest installed first. Before any script runs, each must have a down script in `scripts` (`<applyKeyPrefix>.rollback_migration.no_down_script`) and be recorded with the description and up-script checksum `scripts` holds (`<applyKeyPrefix>.rollback_migration.script_changed`), and a recorded down script checksum must match the down script's (`<applyKeyPrefix>.rollback_migration.down_script_changed`); each carries the parameters `version` and `schema`. Then `revertScript` runs each in turn. Environment tags do not filter a rollback. `reset()`s the binding and answers the versions undone. |
| `initializeMigration` | `Future<void> initializeMigration(TomDataSourceInfo dsi, String schemaName)` | *(override)* Rebinds to `(dsi, schemaName)`, creating the versioning table if absent (`<initializeKeyPrefix>.initialize.schema_creation_failed`) and **replacing** `versions` with that schema's history, read `ORDER BY installedRank` (`<initializeKeyPrefix>.initialize.version_query_failed`). A history holding a row with `success` other than `1` is refused with `<initializeKeyPrefix>.initialize.failed_migration_recorded`, naming the versions and the repair, before any script is offered. `versions` is its whole output. |

### MariadbMigrationAdaptor

The MariaDB `TomDbMigrator` (registered for the `"mariadb"` and `"mariadb_xa"`
types). **MariaDB
does not roll DDL back**, so a script runs statement by statement and a failed
one is still recorded (with `success = 0`) before the error is rethrown — that
row is what makes `initializeMigration` refuse a schema the failure left
part-applied.

- **Extends:** `TomSqlMigrationAdaptor`

#### Constructors

```dart
MariadbMigrationAdaptor()
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `adaptorLabel` | `String` | *(override)* `MariadbMigrationAdaptor`. |
| `applyKeyPrefix` | `String` | *(override)* `mariadb_migration`. |
| `initializeKeyPrefix` | `String` | *(override)* `mariadb_migration_adapter`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `migrationException` | `TomServerException migrationException(String key, String message, {Map<String, dynamic>? parameters, Object? rootException, bool autoLog = false})` | *(override)* A `MariadbMigrationException`. |
| `versioningTableDdl` | `String versioningTableDdl(String schemaName)` | *(override)* The versioning table in MariaDB's words: `installedRank INTEGER(11) AUTO_INCREMENT PRIMARY KEY`, `script MEDIUMTEXT`, `success INTEGER(1)`. |
| `applyScript` | `Future<void> applyScript(TomDataSourceInfo dsi, String schemaName, int version, String description, String sql, {String? down})` | *(override)* Runs each statement of `sql` (`TomSqlLexer.splitStatements`), times it, and records the outcome — `success = 0` for a script that raised, with the time spent before the failure — before throwing `mariadb_migration.apply_migration.failed`. |
| `revertScript` | `Future<void> revertScript(TomDataSourceInfo dsi, String schemaName, int version, String description, String downSql)` | *(override)* Runs each statement of `downSql`, then deletes the record. MariaDB does not roll DDL back, so a down script that fails part-way leaves the statements it ran done and the migration recorded — the schema is between the two versions, as after a failed migration — and throws `mariadb_migration.rollback_migration.failed`. |

### TomTransactionalSqlMigrationAdaptor

A `TomSqlMigrationAdaptor` for a database that rolls DDL back — PostgreSQL,
SQLite — and relies on it: a migration's statements and the row recording it
run in one transaction, so a script that fails part-way is undone entirely,
nothing is recorded, and the next run applies it again from the start; a
rollback's down script and the deletion of its record are one transaction the
same way. A script is split by the data source's own dialect — its literal
rule, dollar quotes and trigger blocks — so a function or trigger body is sent
whole.

- **Extends:** `TomSqlMigrationAdaptor`

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `statementsOf` | `List<String> statementsOf(TomDataSourceInfo dsi, String sql)` | *(protected)* The statements of `sql` as the data source's database reads them (`TomSqlLexer.splitStatements` with its dialect's `backslashEscapes`, `dollarQuotes` and `triggerBlocks`). |
| `applyScript` | `Future<void> applyScript(TomDataSourceInfo dsi, String schemaName, int version, String description, String sql, {String? down})` | *(override)* Runs each statement of `sql` and `recordMigration` inside one `TomTransactionManager.runInTransaction`; any failure rolls all of it back and is thrown as `<applyKeyPrefix>.apply_migration.failed`. |
| `revertScript` | `Future<void> revertScript(TomDataSourceInfo dsi, String schemaName, int version, String description, String downSql)` | *(override)* Runs each statement of `downSql` and the deletion of the record inside one `TomTransactionManager.runInTransaction`; a failure undoes nothing — the migration stays applied and recorded — and is thrown as `<applyKeyPrefix>.rollback_migration.failed`. |

### PostgresMigrationAdaptor

The PostgreSQL `TomDbMigrator` (registered for the `"postgresql"` and
`"postgresql_xa"` types). **PostgreSQL rolls DDL back, and this adaptor relies
on it** (`TomTransactionalSqlMigrationAdaptor`). A statement PostgreSQL refuses
inside a transaction — `CREATE INDEX CONCURRENTLY`, `CREATE DATABASE`,
`VACUUM` — fails such a script with the server's own message; it belongs in a
separate, single-statement operation outside the migration chain.

- **Extends:** `TomTransactionalSqlMigrationAdaptor`

#### Constructors

```dart
PostgresMigrationAdaptor()
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `adaptorLabel` | `String` | *(override)* `PostgresMigrationAdaptor`. |
| `applyKeyPrefix` | `String` | *(override)* `postgres_migration`. |
| `initializeKeyPrefix` | `String` | *(override)* `postgres_migration_adapter`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `migrationException` | `TomServerException migrationException(String key, String message, {Map<String, dynamic>? parameters, Object? rootException, bool autoLog = false})` | *(override)* A `PostgresMigrationException`. |
| `versioningTableDdl` | `String versioningTableDdl(String schemaName)` | *(override)* The versioning table, column for column the MariaDB one, in PostgreSQL's words: `installedRank INTEGER GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY`, `script TEXT`, `installedBy VARCHAR(63)`, `success SMALLINT`. The camel-case column names fold to lower case and read back under the same names, because PostgreSQL results are matched without regard to case. |

### SqliteMigrationAdaptor

The SQLite `TomDbMigrator` (registered for the `"sqlite"` type, the driver
`SqliteDatasource` of the package `tom_core_datasource_sqlite`). **SQLite rolls
DDL back, and this adaptor relies on it** (`TomTransactionalSqlMigrationAdaptor`);
a script is split as SQLite reads it, a trigger's `BEGIN … END` body as one
statement. The reference migrations in SQLite's words are each module's
`migrations_sqlite` tree.

- **Extends:** `TomTransactionalSqlMigrationAdaptor`

#### Constructors

```dart
SqliteMigrationAdaptor()
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `adaptorLabel` | `String` | *(override)* `SqliteMigrationAdaptor`. |
| `applyKeyPrefix` | `String` | *(override)* `sqlite_migration`. |
| `initializeKeyPrefix` | `String` | *(override)* `sqlite_migration_adapter`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `migrationException` | `TomServerException migrationException(String key, String message, {Map<String, dynamic>? parameters, Object? rootException, bool autoLog = false})` | *(override)* A `SqliteMigrationException`. |
| `versioningTableDdl` | `String versioningTableDdl(String schemaName)` | *(override)* The versioning table, column for column the MariaDB one, in SQLite's words: `installedRank INTEGER PRIMARY KEY AUTOINCREMENT`, `installedBy` defaulting to `''` — a SQLite file has no database user. |
| `upgradeVersioningTable` | `Future<void> upgradeVersioningTable(TomDataSourceInfo dsi, String schemaName)` | *(override)* SQLite's `ALTER TABLE` has no `IF NOT EXISTS`: looks `downChecksum` up in the table's `pragma_table_info` and adds it when it is missing. |

### TomDbVersion

One row of a `<schema>_versioning` table: the record of a single applied (or
attempted) migration. Mapped from query results by reflection
(`@tomReflector` / `@TomDbTable` / `@TomDbColumn`).

#### Constructors

```dart
TomDbVersion()
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `installedRank` | `int` | Auto-incrementing insertion order (primary key). |
| `version` | `int` | The migration version number. |
| `description` | `String` | The migration description (from the file name). |
| `script` | `String` | The full migration script text. |
| `checksum` | `String` | The script's content digest — lowercase hex SHA-256, as produced by `TomSqlMigrationAdaptor.checksumOf` — used to detect later edits. |
| `downChecksum` | `String` | The down script's content digest when the migration was applied, as `checksum` for the up script, or empty when none was recorded; a rollback refuses a down script that does not match it. |
| `installedBy` | `String` | The database user that applied the migration. |
| `installedOn` | `DateTime` | When the migration was applied. |
| `executionTimeMs` | `int` | How long the script took, in milliseconds, as measured by `applyMigration`. Covers the script's statements only — the clock stops before this row is inserted — and a row recorded for a failed script carries the time spent before the failure. |
| `success` | `int` | `1` if the migration script succeeded, `0` if it failed. |

### TomSchemaColumn

One column of a `TomSchemaTable`, in the dialect-neutral vocabulary both sides of
the convergence check are reduced to before they are compared.

#### Constructors

```dart
const TomSchemaColumn({
  required String name,
  required TomSqlTypeFamily family,
  required String declaredType,
  required String origin,
  bool nullable = true,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `name` | `String` | The column name as written on the side it was read from. Lookups are case-insensitive (`TomSchemaTable.column`); this field keeps the original spelling so a report names the column the way its author wrote it. |
| `family` | `TomSqlTypeFamily` | The type class this column is compared in — the only type information the diff looks at. |
| `declaredType` | `String` | The type as declared on the source side: a SQL type (`VARCHAR(255)`) for a column read from DDL, a Dart or `TomDbType` name for one derived from an entity. **Reported, never compared** — the two sides spell the same type differently by nature. |
| `nullable` | `bool` | Whether the column accepts `NULL`. Parsed from DDL. The entity model declares nullability for one kind of column only — a `@TomVersion` column, which must hold a value and is read as `false` — so it is compared only there (`nullableVersionColumn`): every other mapped field is Dart-nullable so an unsaved record can exist, and says nothing about the column. Defaults to `true` on the entity side, where it is unknown. |
| `origin` | `String` | Where this column came from — the migration artifact basename that last defined it, or the entity type name that declares it. This is the locality a divergence points at: "column `x` is missing from `app_items`" is only actionable together with "and `UserRecord` expects it". |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `renamedTo` | `TomSchemaColumn renamedTo(String name, String origin)` | A copy under a new `name`, attributed to `origin` — the replay of a `RENAME COLUMN`. |

### TomSchemaTable

One table of a `TomSchemaModel`.

#### Constructors

```dart
const TomSchemaTable({
  required String name,
  required Map<String, TomSchemaColumn> columns,
  required List<String> primaryKey,
  required String origin,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `name` | `String` | The table name as written on the side it was read from. |
| `columns` | `Map<String, TomSchemaColumn>` | The columns keyed by **lower-cased** name, in declaration order. Order is preserved through renames because column order is what a reader compares against the DDL by eye. |
| `primaryKey` | `List<String>` | The primary-key column names in key order; empty when none is declared. |
| `origin` | `String` | The migration artifact or entity type that created this table. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `column` | `TomSchemaColumn? column(String name)` | The column called `name`, case-insensitively, or `null`. |

### TomSchemaModel

A whole schema — the tables of one `<datasource>/<schema>` pair. The single
vocabulary the diff runs in: the entity model and the cumulative DDL of a
migration chain describe the same schema from two sides in two vocabularies, and
neither can be compared to the other directly.

#### Constructors

```dart
const TomSchemaModel(Map<String, TomSchemaTable> tables)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `tables` | `Map<String, TomSchemaTable>` | The schema's tables keyed by **lower-cased** name, in creation order. |

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `empty` | `TomSchemaModel` | An empty schema — what a datasource with no migrations replays to. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `table` | `TomSchemaTable? table(String name)` | The table called `name`, case-insensitively, or `null`. |

### TomSchemaBuilder

The mutable accumulator both sides build their `TomSchemaModel` through. The DDL
side needs mutation by construction — replaying a chain means applying `CREATE`,
then `ALTER`, then `DROP` to a schema that is only complete at the tip. Rather
than give `TomSchemaModel` mutating members nothing may call after the build, the
mutation lives here and the model comes out immutable. The entity side uses the
same builder, so both halves of the check are assembled through one API and
cannot drift apart in shape.

Every mutation is a **silent no-op on a table or column the builder does not
have**, never an error: `addColumn`, `dropColumn`, `renameColumn` and
`setPrimaryKey` against an unknown table all return with the model unchanged.
The builder accumulates; it never reports.

That is a division of labour, not leniency. Whether a statement operating on
something absent is a *defect* depends on the statement text — `DROP TABLE IF
EXISTS` on a table the chain never created is the guard doing its job, the same
drop without the guard is a chain defect worth reporting — and the builder is
handed parsed names and columns, never the SQL, so it is the one participant
that cannot tell those two apart. `TomSchemaDdlReader` can, and does: it asks
`hasTable` / `hasColumn` *before* mutating, and the answer decides whether it
records a `TomDdlReplayError`, not whether the call is safe to make.

Two consequences follow, and both are why the checking is not moved down here.
The reader collects its errors and keeps replaying, so one run reports every
divergence in a chain rather than only the first; a builder that threw would end
the replay at the earliest defect. And the entity side builds from
`information_schema` rows, where there is no chain to contradict and nothing to
report — a builder that demanded a pre-check would impose guards on a caller
that cannot fail that way.

#### Constructors

```dart
TomSchemaBuilder()
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `tableNames` | `Iterable<String>` | *(read-only)* The table names currently in the builder, in creation order. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `hasTable` | `bool hasTable(String table)` | Whether a table called `table` exists (case-insensitively). |
| `hasColumn` | `bool hasColumn(String table, String column)` | Whether `table` exists and has a column called `column`. |
| `addTable` | `void addTable(String name, String origin)` | Creates an empty table called `name`, attributed to `origin`, replacing any table of that name. |
| `dropTable` | `void dropTable(String name)` | Removes `name` if present. |
| `renameTable` | `void renameTable(String from, String to)` | Renames table `from` to `to`; does nothing when `from` is absent. |
| `addColumn` | `void addColumn(String table, TomSchemaColumn column)` | Adds or replaces `column` on `table`; does nothing when `table` is absent. |
| `dropColumn` | `void dropColumn(String table, String column)` | Removes `column` from `table`; does nothing when either is absent. |
| `renameColumn` | `void renameColumn(String table, String from, String to, String origin)` | Renames column `from` to `to` on `table`, **preserving its position** and attributing the change to `origin`; does nothing when either is absent. |
| `setPrimaryKey` | `void setPrimaryKey(String table, List<String> columns)` | Declares `columns` as the primary key of `table`; does nothing when `table` is absent. |
| `build` | `TomSchemaModel build()` | Freezes the accumulated state into an immutable `TomSchemaModel`. **Every level is wrapped**, the table map included: a model whose tables could still be added to would let a consumer edit the very thing the check just compared. |

### TomMigrationArtifact

One migration artifact as the reader consumes it: the basename the chain orders
it by, the SQL it contains, and its down script when it has one. Deliberately **not** a `File` — the reader
replays a chain that has already been *read*, so it works the same over a
directory, over strings in a test, and over a generator's in-memory output.

#### Constructors

```dart
const TomMigrationArtifact(String basename, String sql, {String? down})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `basename` | `String` | The artifact basename (`[004]-auth_two_factor_columns`), used as the locality every schema element is attributed to. |
| `sql` | `String` | The artifact's SQL body. |
| `down` | `String?` | The SQL of its down script (`<basename>.down.<ext>`), or `null` without one. A replay never applies it; `TomSchemaConvergenceCheck.verifyDownScripts` replays it on its own. |

### TomDdlReplayError

Something in the chain that could not be replayed — a statement that contradicts
the schema built so far, or one the reader cannot parse. A chain problem is
**reported, never thrown**: the point of the convergence check is to hand back a
complete picture of what is wrong, and a throw would stop at the first artifact
and hide everything after it.

#### Constructors

```dart
const TomDdlReplayError({
  required String artifact,
  required String message,
  required String statement,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `artifact` | `String` | The basename of the artifact whose statement failed. |
| `message` | `String` | What went wrong, phrased for the person who has to fix the artifact. |
| `statement` | `String` | The offending statement, truncated for reporting. |

### TomDdlReplayResult

The outcome of replaying a migration chain: the schema it produces together with
whatever could not be replayed on the way.

#### Constructors

```dart
const TomDdlReplayResult(TomSchemaModel schema, List<TomDdlReplayError> errors)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `schema` | `TomSchemaModel` | The schema the chain cumulatively produces. |
| `errors` | `List<TomDdlReplayError>` | Statements that could not be replayed, in chain order. |

### TomSchemaDdlReader

Builds the schema a migration chain cumulatively produces, **without touching a
database**. This is the *actual* side of the convergence check: it applies each
artifact's DDL to an in-memory `TomSchemaBuilder` in the order the migration
engine would, so the result is the shape a fresh database would have after
`TomDbMigrations.migrateAll`. It reads the same artifacts the engine reads
and changes nothing about how the engine behaves.

**What it understands.** `CREATE TABLE <name> (<column list>)` — the one
`CREATE TABLE` form that spells its columns out, which is the whole of what the
reader is for — plus `DROP TABLE`, `ALTER TABLE`
(`ADD`/`DROP`/`MODIFY`/`CHANGE`/`RENAME` of columns, `ADD PRIMARY KEY`,
`RENAME TO`), and the `IF [NOT] EXISTS` guards that make an artifact idempotent.
Statements that do not shape the schema (`INSERT`, `UPDATE`, `DELETE`, `SET`,
`CREATE INDEX`, `CREATE VIEW`, …) are recognised and skipped rather than
reported, because seed data and secondary indexes are legitimate migration
content the check has no opinion on.

**What the guards mean.** A statement that would fail against a live server is a
chain defect and is reported; the `IF [NOT] EXISTS` guard is what says the author
meant it conditionally. One rule, applied the same way in every direction — a
`DROP` that stayed quiet would let a mistyped table name replay clean here and
then reappear far downstream as a table the entity model has no entity for.

**What it does not.** Stored routines and anything using a `DELIMITER` override;
the `CREATE TABLE` forms that derive their columns from elsewhere (`AS SELECT …`,
`LIKE other`); and vendor extensions beyond the above.

**Rejection is atomic at the level of the statement form.** A `CREATE TABLE`
whose header carries anything between the table name and the column list is
rejected before the builder is touched, so an unmodelled form leaves no trace: a
table committed with a fabricated column list turns every column its entity
declares into a `missingColumn` divergence, a second wave of findings caused by
the parse failure rather than by any real disagreement. *Within* a genuine column
list the opposite applies deliberately — an unreadable entry is reported on its
own and the rest of the table survives.

#### Constructors

```dart
TomSchemaDdlReader(TomStandardSqlDialect dialect)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `dialect` | `TomStandardSqlDialect` | The dialect that classifies column types (`TomStandardSqlDialect.typeFamily`). |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `splitStatements` | `static List<String> splitStatements(String sql)` | The statements of `sql` with comments removed first — `TomSqlLexer.splitStatements(stripComments(sql))`. The composition differs from the lexer's own splitter, which preserves comments because it feeds a *sender*: `/*!40101 … */` is executable, version-gated SQL. |
| `stripComments` | `static String stripComments(String sql)` | Replaces every comment with whitespace — a line comment with its newline, a block comment with a space, so tokens on either side stay separated. Executable `/*! … */` blocks are stripped too, which is right for a parser reading structure and wrong for anything that sends the SQL on. |
| `splitTopLevel` | `static List<String> splitTopLevel(String text)` | Splits `text` on commas that are outside parentheses and outside quoted runs — the split a column list, a key list and an `ALTER` action list all need, and the one a naive `split(',')` gets wrong on `DECIMAL(10,2)`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `replay` | `TomDdlReplayResult replay(List<TomMigrationArtifact> chain)` | Replays `chain` in order into a `TomDdlReplayResult`, collecting every unreadable statement as a `TomDdlReplayError` instead of stopping at the first. |

### TomEntitySchemaReader

The *expected* side of the convergence check: the schema the annotated entity
classes describe, read straight out of the reflection metadata.

The comparison scope is bounded by what the annotations actually declare, and the
boundary is deliberate rather than provisional. **Compared** — table existence,
column existence, column type family, the primary key, and that a `@TomVersion`
column is `NOT NULL`. **Not compared,
because the entity model does not declare it** — length and precision, defaults,
`AUTO_INCREMENT`, unique keys, secondary indexes, foreign keys, charset,
collation and engine. **Not compared, because the entity side carries no usable
signal** — the nullability of any other column. **Out of scope entirely** — seed data, generated
columns, partitioning and stored routines.

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `discoverEntityTypes` | `static List<Type> discoverEntityTypes()` | Every `@TomDbTable`-annotated type registered with `tomReflector`. The check discovers entities the same way the rest of the persistence layer does, so a type the repository can load is a type the check can see. |
| `selectFor` | `static List<Type> selectFor(Iterable<Type> entityTypes, String datasource, String schema)` | The entity types that map into `datasource` / `schema`. An entity matches on `TomDbTable.datasource` — the same name the migration engine resolves its directory by; `TomDbTable.schema` narrows further when declared, and an entity that declares none belongs to the datasource's only schema. |
| `read` | `static ({TomSchemaModel schema, List<TomSchemaDivergence> divergences}) read(Iterable<Type> entityTypes)` | Builds the model `entityTypes` expect. The **first** entity to declare a table fixes its primary key; a later entity that disagrees yields a `conflictingEntityPrimaryKey` divergence and the first key is kept — a contradiction inside the entity model, reported before the migration chain is consulted at all. |
| `primaryKeyOf` | `static List<String> primaryKeyOf(TomTypePersistenceInfo info)` | The primary-key column names an entity declares: its `@TomEntityId`-annotated columns, else the columns of the table's `primaryKeyFields`, in order. |

### TomLiveSchemaReader

The *live* side: the schema a connected database's tables actually have, read
from its catalogue — the only source that sees a table applied correctly once
and edited by hand afterwards. Both live checks read through it
(`TomSchemaConvergenceCheck.verifyLive`, `TomFrameworkSchemaCheck.verifyLive`),
so they cannot read the catalogue two ways.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `origin` | `String` | `information_schema`: what every live table and column is attributed to. |
| `built` | `String` | `the live database`: how a diff names the live side in its messages. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `read` | `static Future<TomSchemaModel> read(TomDataSource datasource, Iterable<String> tables)` | The tables named in `tables` as `datasource`'s catalogue describes them, through its dialect's `tableColumnsQuery` (the schema the connection is connected to), into `TomInformationSchemaColumnRow`s: the column type with its length, nullability, the primary key; types classified in the connected database's dialect. A table the catalogue has no columns for is left out, so a diff reports it missing. |

### TomSchemaDivergence

One disagreement between the two sides of a convergence check — the unit a
`TomSchemaConvergenceReport` is a list of.

#### Constructors

```dart
const TomSchemaDivergence({
  required TomSchemaDivergenceKind kind,
  required String table,
  required String origin,
  required String message,
  String? column,
  bool isError = true,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `kind` | `TomSchemaDivergenceKind` | What kind of disagreement this is. |
| `table` | `String` | The table it concerns; empty for a chain-level error that belongs to no table. |
| `column` | `String?` | The column it concerns, or `null` for a table-level disagreement. |
| `origin` | `String` | Both localities, so the reader knows where each side's claim came from — typically `'<entity> vs <artifact>'`. |
| `message` | `String` | The finding phrased for whoever has to fix it, naming what each side declares. |
| `isError` | `bool` | Whether this fails the check. `false` marks the findings that are legitimately common — an unexpected table, an unmapped column. |
| `subject` | `String` | *(read-only)* What the divergence is about: `table`, or `table.column` when a column is named. |

### TomSchemaConvergenceReport

The outcome of checking one `<datasource>/<schema>` pair: what was compared, and
every way the two sides disagreed.

#### Constructors

```dart
const TomSchemaConvergenceReport({
  required String datasource,
  required String schema,
  required List<String> chain,
  required List<TomSchemaDivergence> divergences,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `datasource` | `String` | The datasource name the pair was read under. |
| `schema` | `String` | The schema name the pair was read under. |
| `chain` | `List<String>` | The artifact basenames the actual side was replayed from, in order — so a report says which migrations it saw, not merely that it saw some. `['information_schema']` for a live check. |
| `divergences` | `List<TomSchemaDivergence>` | Every disagreement found, errors and warnings together. |
| `errors` | `List<TomSchemaDivergence>` | *(read-only)* The divergences with `isError` set. |
| `warnings` | `List<TomSchemaDivergence>` | *(read-only)* The divergences without it. |
| `converged` | `bool` | *(read-only)* Whether `errors` is empty. Warnings do not fail a check. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `describe` | `String describe()` | A multi-line, human-readable rendering — the pair, the chain, and each divergence — for a startup log or a failing test's message. |

### TomSchemaConvergenceCheck

Compares what the **entity model** declares against what the **migration chain**
builds, for every `<datasource>/<schema>` pair under a migrations directory, and
does it without a database.

Everything here is **synchronous**. Reading migration files is file I/O the check
performs eagerly, and the signatures say so: a future-returning check hands a
caller who forgets an `await` precisely the vacuous pass this guard exists to
prevent, with the refusal surfacing later as an unhandled rejection nothing is
watching.

#### Constructors

```dart
TomSchemaConvergenceCheck({
  TomStandardSqlDialect? dialect,
  String? environment,
})
```

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `checkName` | `String` | `'ce-mg.schema-convergence'` — the stable name this check is referred to by. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `dialect` | `TomStandardSqlDialect` | The dialect SQL types are classified with; defaults to `MariadbSqlDialect`. |
| `environment` | `String` | The environment migrations are filtered against, so the check replays the chain the engine would actually apply; defaults to `TomDbMigrations.resolveActiveEnvironment()`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `checkAll` | `List<TomSchemaConvergenceReport> checkAll(String migrationsDirectory, {Iterable<Type>? entityTypes})` | One report per `system/<datasource>/<schema>` pair under the migration root `migrationsDirectory` — checked against the system tables among `entityTypes` — and per `tenant/<type>/<datasource>` chain — checked against the tenant tables, under the schema name `tenant_<type>`; the root must exist — an absent tree throws (via `TomDbMigrations.requireMigrationsDirectory`) rather than yielding an empty list no caller could tell apart from "every pair converged". `entityTypes` defaults to every `@TomDbTable` type known to `tomReflector`. |
| `checkSchema` | `TomSchemaConvergenceReport checkSchema(String migrationsDirectory, String datasource, String schema, {Iterable<Type>? entityTypes})` | The same check for one named system pair, `system/<datasource>/<schema>`. |
| `readChain` | `List<TomMigrationArtifact> readChain(String schemaDirectory)` | The migration artifacts of one schema directory, ordered and environment-filtered exactly as the engine would order and filter them — it shares `collectMigrationFiles` and `orderMigrationNames` with `TomDbMigrations`, so the check cannot accept a tree the engine refuses. Each artifact carries its down script (`collectDownMigrationFiles`). A **missing** schema directory yields an empty chain rather than an error: unlike the root, it is a pair that has no migrations yet, which the diff then reports as missing tables. |
| `verify` | `TomSchemaConvergenceReport verify({required String datasource, required String schema, required List<TomMigrationArtifact> chain, required Iterable<Type> entityTypes, bool reportUnschemedEntitiesAsAmbiguous = false})` | The pure core: compares an already-read `chain` against `entityTypes` with no file system and no database involved, which is what makes the comparison testable over string literals. Set `reportUnschemedEntitiesAsAmbiguous` when the datasource has more than one schema directory, so an entity that declares no `schema` is reported as `ambiguousEntitySchema` instead of being silently attributed. Adds the findings of `verifyDownScripts`. |
| `verifyDownScripts` | `List<TomSchemaDivergence> verifyDownScripts(List<TomMigrationArtifact> chain)` | Replays each down script of `chain` in memory: the schema the chain builds before a migration is compared with the schema it builds with the migration and its down script after it. A table or column left behind or dropped, a column whose declared type or nullability differs, a primary key not restored, and a statement of the down script that cannot be replayed are each a `downScriptMismatch`, its origin `<basename>.down`. Column order is not compared, and what the reader skips (data, indexes, views) is not either. |
| `verifyLive` | `Future<TomSchemaConvergenceReport> verifyLive(TomDataSourceInfo dsi, {required String schema, Iterable<Type>? entityTypes})` | The live half of `verify`: compares the entities of `entityTypes` (default every `@TomDbTable` type) that map into data source `dsi.name` and `schema` (`TomEntitySchemaReader.selectFor`) with the tables the connected database actually has (`TomLiveSchemaReader.read`), classified in its own dialect. A table or column dropped by hand is `missingTable` / `missingColumn`, a type family the column cannot hold `columnTypeMismatch`, a nullable version column `nullableVersionColumn`; a column no entity maps is the `unmappedColumn` warning. Only the entities' tables are read. Needs a server. The report's `chain` is `[information_schema]`. |
| `diff` | `List<TomSchemaDivergence> diff(TomSchemaModel expected, TomSchemaModel actual, {String built = 'the migration chain'})` | Every way `actual` fails to satisfy `expected`, in the one vocabulary both sides were reduced to; `built` names the actual side in the messages (`TomLiveSchemaReader.built` for a live check). Public because `TomFrameworkSchemaCheck` runs the *same* comparison over different inputs — one diff, so the two checks cannot come to disagree about what counts as convergence. |

### TomFrameworkSchemaCheck

The convergence check for the tables the **framework itself** owns
(`frameworkOwnedTables`): scheduling, file storage, audit, saved audit
questions, OAuth state, SCIM resources, messaging delivery reports and
suppressions, the messaging inbox, the
cache-invalidation log, the idempotency keys, the sagas, the field-encryption
data keys, the privacy module's subject keys, the transaction decision log, the
export register, the sync change log with its counters, the tenant registry,
the API keys with their service accounts and the rate-limit counters. A
sibling of `TomSchemaConvergenceCheck` rather than the same class, because the
application check can only run where an application's entities and migrations
exist, while this one holds for the framework and is meaningful in an empty
project.

#### Constructors

```dart
TomFrameworkSchemaCheck({TomStandardSqlDialect? dialect})
```

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `checkName` | `String` | `'ce-fw.schema-convergence'` — deliberately a sibling of `TomSchemaConvergenceCheck.checkName`, not the same name. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `dialect` | `TomStandardSqlDialect` | The dialect column types are classified with in `modelOf`, `verifyChain` and `verifyRowTypes`; defaults to `MariadbSqlDialect`, the dialect of the canonical DDL the descriptors are declared in, whose `TINYINT(1)` spelling of a truth value the classification has to know about. `verifyLive` classifies with the connected data source's own dialect instead. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `modelOf` | `TomSchemaModel modelOf(Iterable<TomFrameworkTable> tables)` | The schema `tables` declare, in the vocabulary the diff compares in — rendered as DDL and replayed through `TomSchemaDdlReader`, so the descriptors are classified by the same reader as everything else rather than by a second, drifting one. A descriptor that will not replay is a defect in the framework's own DDL rendering, so it **throws** a `StateError` rather than being reported as a divergence of the subject under test. |
| `verifyChain` | `TomSchemaConvergenceReport verifyChain({required String datasource, required String schema, required Iterable<TomFrameworkTable> tables, required List<TomMigrationArtifact> chain})` | Checks `tables` against the migration `chain` that also builds them. The chain is narrowed to the descriptors' tables before the diff, so a chain that legitimately creates others — an application's own, or the engine's version table — does not produce a warning per table. |
| `verifyTree` | `TomSchemaConvergenceReport verifyTree({required TomTableKind kind, required String datasource, required String schema, required List<TomMigrationArtifact> chain, Iterable<TomFrameworkTable>? tables, Iterable<Type> entities = const []})` | Checks one migration tree of `kind` — a module's `system/` tree or a tenant type's `tenant/` tree: `chain` builds the descriptors of that kind among `tables` (by default `frameworkOwnedTables`) exactly, as `verifyChain` does, and creates no table of the other kind — a descriptor's or one of `entities`', classified by `@TomTenantTable` — which it reports as `misplacedTable`. |
| `verifyRowTypes` | `List<TomSchemaDivergence> verifyRowTypes(TomFrameworkTable table, Iterable<Type> rowTypes)` | Checks the reflected row types that read `table` against the columns it declares: a column a row type maps but the table does not declare is an **error**, a column the table declares that no row type maps is a **warning**. A `String` field is exempt from the type check — every SQL driver hands the mapper each column value as text, so a `String` field is the driver's raw form and claims nothing; a field of any other type *is* a coercion claim, and is checked. |
| `verifyLive` | `Future<TomSchemaConvergenceReport> verifyLive(TomDataSource datasource, Iterable<TomFrameworkTable> tables, {String datasourceName = 'live', String schema = 'DATABASE()'})` | Checks `tables` against the schema `datasource` is actually connected to, reading the data source's `sqlDialect.tableColumnsQuery` through `TomLiveSchemaReader`. Both sides are classified in that dialect: the descriptors' canonical `TINYINT(1)` is a truth value to MariaDB, and the `smallint` PostgreSQL stores it as is an integer to PostgreSQL, so each side is read the way the other one will be. The only variant that needs a server, and the only one that catches a database whose schema was applied correctly once and then edited outside the migration chain. The catalogue query asks the connection which schema it is in (`currentSchema`) instead of being told, so it cannot be pointed at the wrong schema by a stale setting; `schema` only labels the report. The column type is read with its length, which distinguishes `tinyint(1)` from `tinyint(4)`. |

### TomInformationSchemaColumnRow

One `information_schema.COLUMNS` row, as `TomLiveSchemaReader` reads it. Mapped by reflection (`@tomReflector` / `@TomDbTable` /
`@TomDbColumn`); the columns are aliased to lower case in the query because the
mapper matches by name and `information_schema` spells its own columns in upper
case.

#### Constructors

```dart
TomInformationSchemaColumnRow()
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `columnName` | `String` | The column's name. |
| `columnType` | `String` | The full type including length — `varchar(191)`, `tinyint(1)`. |
| `isNullable` | `String` | `YES` when the column accepts `NULL`. |
| `columnKey` | `String` | `PRI` when the column is part of the primary key. |

### Exceptions

#### TomDbMigrationException

Thrown when a database migration cannot be discovered, parsed, or applied
(missing adaptor or data source, a malformed migration filename, a failed
script, …).

- **Extends:** `TomServerException`

##### Constructors

```dart
TomDbMigrationException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  StackTrace? stack,
  Object? rootException,
  bool autoLog = false,
})
```

#### TomSqlMigrationException

Thrown for SQL migration failures — versioning-table creation, version query, a
changed description/checksum for an already-applied version, a recorded failed
script, a failed migration script, or a rollback refused or failed. Each adaptor throws its own subtype.

- **Extends:** `TomServerException`

##### Constructors

```dart
TomSqlMigrationException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  StackTrace? stack,
  Object? rootException,
  bool autoLog = false,
})
```

#### MariadbMigrationException

Thrown for MariaDB migration failures; its keys are prefixed
`mariadb_migration.` and `mariadb_migration_adapter.`.

- **Extends:** `TomSqlMigrationException`

##### Constructors

```dart
MariadbMigrationException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  StackTrace? stack,
  Object? rootException,
  bool autoLog = false,
})
```

#### PostgresMigrationException

Thrown for PostgreSQL migration failures; its keys are prefixed
`postgres_migration.` and `postgres_migration_adapter.`.

- **Extends:** `TomSqlMigrationException`

##### Constructors

```dart
PostgresMigrationException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  StackTrace? stack,
  Object? rootException,
  bool autoLog = false,
})
```

#### SqliteMigrationException

Thrown for SQLite migration failures; its keys are prefixed
`sqlite_migration.` and `sqlite_migration_adapter.`.

- **Extends:** `TomSqlMigrationException`

##### Constructors

```dart
SqliteMigrationException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  StackTrace? stack,
  Object? rootException,
  bool autoLog = false,
})
```

## Enums

### TomMigrationRunState

Where a migration target's run stands — the `state` of a `TomMigrationRun`.

| Value | Meaning |
| --- | --- |
| `notRun` | Not run in this process. |
| `running` | Being applied now. Not ready, for the system schema. |
| `succeeded` | Every migration applied. |
| `failed` | A migration failed; `TomMigrationRun.error` says why. Not ready, for the system schema. A tenant of an expand-only target stays served, its failure as its status detail; in an invasive run, every schema the run migrated is restored. |
| `rolledBack` | The target's migrations succeeded, but another target of the same invasive run failed, so its schema was restored from its snapshot; `error` names the failure. Not ready, for the system schema. |

### TomMigrationKind

What a migration declares it does, by a leading comment line
(`TomSchemaVersionCheck.kindOf`). Every migration declares one; one that does
not is refused (`db_migration.kind.undeclared`).

| Value | Meaning |
| --- | --- |
| `expand` | `-- tom:expand`: only expands the schema, so the release before and after both run on it. Migrated without downtime or snapshot; a failure leaves its tenants served. |
| `invasive` | `-- tom:invasive`: changes or removes what the release before uses. Each schema is snapshotted before its migration, its tenants are in maintenance until the run is settled, and a failure restores every schema the run migrated. |

### TomMigrationTargetKind

What a migration target is — the `kind` of a `TomMigrationRun`.

| Value | Meaning |
| --- | --- |
| `system` | The system schema, migrated by `<root>/system/`. |
| `shared` | A tenant type's shared schema, migrated once by the type's tree for every shared-isolation tenant of the type. |
| `tenant` | One tenant's own schema or database, migrated by its type's tree. |

### TomSchemaSkew

How a schema's recorded versions stand against the code's — the `skew` of a
`TomSchemaVersionCheck`.

| Value | Meaning |
| --- | --- |
| `current` | Every history is at the code's version. Served. |
| `behind` | A history is below the code's version, or was never migrated. Not served: the system schema refuses the start (`db_migration.schema.system_behind`), a tenant's requests are refused (`tenancy.tenant.schema_behind`). |
| `aheadCompatible` | A history is above the code's version and every migration in between is marked expand. Served. |
| `aheadIncompatible` | A history is above the code's version and a migration in between is not marked expand. Not served (`db_migration.schema.system_ahead`, `tenancy.tenant.schema_ahead`). |

The getter `isServed` answers whether a schema in the state is served.

### TomMigrationRepair

What `TomDbMigrator.repair` does with a migration recorded as failed. The
operator chooses by what was done to the schema the failed script left
part-applied.

| Value | Meaning |
| --- | --- |
| `remove` | Deletes the failed record, so the next run applies the migration again — after the operator undid what the script left behind, and perhaps corrected the script. `--repair-action=remove`. |
| `markResolved` | Marks the failed record applied, so the next run skips the migration — after the operator finished by hand what the script set out to do. The script file must stay as recorded: a changed one fails the next run's checksum check. `--repair-action=resolve`. |

### TomSchemaDivergenceKind

What kind of disagreement a `TomSchemaDivergence` reports. The kinds are not
graded by severity — each names a *different culprit*, and so a different fix.

| Value | Severity | Meaning |
| --- | --- | --- |
| `missingTable` | error | The entity model declares a table the migration chain never creates. |
| `unexpectedTable` | warning | The chain creates a table no entity maps to. Version-tracking tables, join tables and tables read only through raw SQL legitimately have no entity. |
| `missingColumn` | error | The entity model declares a column the chain never adds to the table. |
| `unmappedColumn` | warning | The chain creates a column the entity does not map. An entity may deliberately project a subset of its table. |
| `columnTypeMismatch` | error | Both sides have the column, in incompatible type families (see `TomSqlTypeFamilyCompatibility.accepts`). |
| `primaryKeyMismatch` | error | The two sides disagree on which columns form the primary key. |
| `nullableVersionColumn` | error | An entity's `@TomVersion` column is nullable in the chain. A versioned update matches its row by `version = ?` and `NULL` equals nothing, so every save of such a row would be refused as a conflict; the column is added `NOT NULL` with a default. |
| `conflictingEntityPrimaryKey` | error | Two entities map to the same table but declare different primary keys — a contradiction *within* the entity model, reported before the chain is consulted at all. Distinct from `primaryKeyMismatch`, which is the entity model disagreeing with the chain: reporting this one as that would send the reader to the migration scripts to correct something no migration script did. |
| `chainError` | error | A statement in the chain could not be replayed, so the actual side is incomplete and everything downstream of it is unreliable. |
| `ambiguousEntitySchema` | error | An entity declares no `TomDbTable.schema` in a datasource that has more than one schema directory, so which schema it belongs to is unknowable. |
| `misplacedTable` | error | A migration tree of one kind — `system/` or `tenant/` — creates a table of the other kind: a system table in a tenant type's tree would be built in every tenant's schema, a tenant table in the system tree only once. |
| `downScriptMismatch` | error | A down script does not undo its migration: replayed after it, it leaves a schema other than the one before the migration, or a statement of it cannot be replayed (`verifyDownScripts`). |

## Extensions

### TomSqlTypeFamilyCompatibility

- **On:** `TomSqlTypeFamily`

How tolerantly the two sides of the convergence check compare their type-family
classifications. The families themselves are the *dialect's* vocabulary (a
dialect decides that `TINYINT(1)` is a truth value); how much difference between
two families still counts as *agreement* is the *check's* policy, and so lives
here rather than on the dialect.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `accepts` | `bool accepts(TomSqlTypeFamily actual)` | Whether a column of this (expected) family may be stored as `actual`. The direction matters — the receiver is what the entity model declares, `actual` what the DDL creates. `integer` ↔ `boolean` both ways: a truth value stored as `TINYINT(1)` is the normal MariaDB spelling, and an entity reading that column as an `int` is equally valid. `decimal` accepts `integer` but **not** the reverse — reading a whole number as a `double` is lossless, while declaring an `int` over a `DECIMAL` column truncates. `dateTime` ↔ `date` both ways, since whether the time-of-day part is stored is a storage decision the entity model leaves open. `unknown` on either side is compatible with everything. |

## Global Functions and Constants

| Name | Signature | Description |
| --- | --- | --- |
| `frameworkOwnedTables` | `List<TomFrameworkTable> frameworkOwnedTables({String jobRun = defaultJobRunTable, String lease = defaultLeaseTable, String schedulerNode = defaultSchedulerNodeTable, String jobPause = defaultJobPauseTable, String jobRunArchive = defaultJobRunArchiveTable, String blobManifest = defaultBlobManifestTable, String blobChunk = defaultBlobChunkTable, String blobLedger = defaultBlobLedgerTable, String blobContent = defaultBlobContentTable, String auditTrail = defaultAuditTrailTable, String auditQuestion = defaultAuditQuestionTable, String oauthState = defaultOAuthStateTable, String deliveryReport = defaultDeliveryReportTable, String suppression = defaultSuppressionTable, String invalidation = defaultInvalidationTable, String scimResource = defaultScimResourceTable, String inbox = defaultInboxTable, String idempotency = defaultIdempotencyTable, String saga = defaultSagaTable, String encryptionKey = defaultEncryptionKeyTable, String subjectKey = defaultSubjectKeyTable, String decision = defaultDecisionTable, String exportRegister = defaultExportRegisterTable, String syncChange = defaultSyncChangeTable, String syncSequence = defaultSyncSequenceTable, String tenant = defaultTenantTable, String serviceAccount = defaultServiceAccountTable, String apiKey = defaultApiKeyTable, String rateLimit = defaultRateLimitTable})` | Every table the framework owns, each declaring its `TomTableKind`, at the names it uses when nothing overrides them — so that "all of them" is a thing a caller can name rather than a list each caller assembles and each forgets to extend. A deployment that renames a table passes the corresponding argument. The dependency runs one way: this module reads the descriptors of `scheduling/`, `file_storage/`, `audit/`, `audit_reports/`, `authentication/`, `messaging/`, `cache/`, `endpoints/`, `transactions/`, `object_persistence/`, `privacy/`, `export/`, `sync/`, `tenancy/` and `ratelimit/`, and none of them reads back, so the scheduler runs without loading a migration. |
| `frameworkSystemTables` | `List<TomFrameworkTable> frameworkSystemTables()` | The framework's system tables (`TomTableKind.system`), at their default names: the deployment's, in the system schema, shipped in the modules' `system/` trees. |
| `frameworkTenantTables` | `List<TomFrameworkTable> frameworkTenantTables()` | The framework's tenant tables (`TomTableKind.tenant`), at their default names: where each tenant's data lives, shipped in the modules' `tenant/` trees. |

The signature names the defaulting constants rather than their values, and each
is declared by the module that owns the table — so the twenty-nine names the check
actually covers in a deployment that renames nothing are spread across fifteen other
modules. They are, parameter → constant → table name (owner):

- `jobRun` → `defaultJobRunTable` → `tom_job_run` (Scheduling)
- `lease` → `defaultLeaseTable` → `tom_lease` (Scheduling)
- `schedulerNode` → `defaultSchedulerNodeTable` → `tom_scheduler_node` (Scheduling)
- `jobPause` → `defaultJobPauseTable` → `tom_job_pause` (Scheduling)
- `jobRunArchive` → `defaultJobRunArchiveTable` → `tom_job_run_archive` (Scheduling)
- `blobManifest` → `defaultBlobManifestTable` → `tom_blob` (File Storage)
- `blobChunk` → `defaultBlobChunkTable` → `tom_blob_chunk` (File Storage)
- `blobLedger` → `defaultBlobLedgerTable` → `tom_blob_ledger` (File Storage)
- `blobContent` → `defaultBlobContentTable` → `tom_blob_content` (File Storage)
- `auditTrail` → `defaultAuditTrailTable` → `tom_audit_trail` (Audit)
- `auditQuestion` → `defaultAuditQuestionTable` → `tom_audit_question` (Audit Reports)
- `oauthState` → `defaultOAuthStateTable` → `tom_oauth_state` (Authentication)
- `deliveryReport` → `defaultDeliveryReportTable` → `tom_delivery_report` (Messaging)
- `suppression` → `defaultSuppressionTable` → `tom_message_suppression` (Messaging)
- `invalidation` → `defaultInvalidationTable` → `tom_cache_invalidation` (Cache)
- `scimResource` → `defaultScimResourceTable` → `tom_scim_resource` (Authentication)
- `inbox` → `defaultInboxTable` → `tom_message_inbox` (Messaging)
- `idempotency` → `defaultIdempotencyTable` → `tom_idempotency_key` (Endpoints)
- `saga` → `defaultSagaTable` → `tom_saga` (Transactions)
- `encryptionKey` → `defaultEncryptionKeyTable` → `tom_encryption_key` (Object Persistence)
- `subjectKey` → `defaultSubjectKeyTable` → `tom_subject_key` (Privacy)
- `decision` → `defaultDecisionTable` → `tom_transaction_decision` (Transactions)
- `exportRegister` → `defaultExportRegisterTable` → `tom_export` (Export)
- `syncChange` → `defaultSyncChangeTable` → `tom_sync_change` (Sync)
- `syncSequence` → `defaultSyncSequenceTable` → `tom_sync_sequence` (Sync)
- `tenant` → `defaultTenantTable` → `tom_tenant` (Tenancy)
- `serviceAccount` → `defaultServiceAccountTable` → `tom_service_account` (Authentication)
- `apiKey` → `defaultApiKeyTable` → `tom_api_key` (Authentication)
- `rateLimit` → `defaultRateLimitTable` → `tom_rate_limit` (Rate Limiting)
