/// Shared MariaDB test-database fixture for the `tom_core_server` suite.
///
/// `dart test` runs every test *file* in its own isolate and the DB-backed
/// surfaces — the MariaDB [MariaDbDatasource] driver, the object-persistence
/// [TomSqlDatasourceRepository] CRUD/query paths, and the [TomDbMigrations]
/// orchestrator — cannot be exercised without a real server. This helper is the
/// single place those suites use to:
///
///  * discover the connection coordinates (env-overridable, with defaults that
///    match `docker-compose.test.yaml`);
///  * decide, *before declaring any group*, whether a server is reachable so
///    the group can be `skip:`ped when it is not — keeping the default
///    `testkit :test` run green on a machine with no database (the done
///    bar); and
///  * register the `tom_core_server_test` data source (the name the fixture
///    entity's `@TomDbTable` binds to) and provision / clean its schema.
///
/// It is deliberately reusable: nothing here is specific to a single test
/// file, so any suite that needs a live schema can share it.
///
/// **Every suite file gets a database of its own.** Many suites create,
/// truncate and drop the same fixture tables — `fixture_task` alone is used by
/// six — and two runs against one server (two sessions, or a run and a
/// developer's single file) interleave them. A shared schema lets one suite's
/// `setUp` truncate land in the middle of another's assertions, and the failure
/// lands in a different suite each time. [databaseName] is therefore unique to
/// the suite's isolate and to the run; [register] creates it and drops it again
/// when the group that registered it ends. (The package still runs its suite
/// files one at a time, for an unrelated reason `dart_test.yaml` states: two
/// suites change the process-wide working directory.) The data source *name* is unchanged — only the schema
/// behind it moves — so no suite had to change to be isolated.
///
/// The suite database itself — the coordinates, the per-suite name, creating
/// and dropping it, the reachability probe — is tom_core_test_support's
/// [TomTestDatabase], read under `TOM_CORE_SERVER_TEST_DB_*`; this file adds
/// the server suites' fixture tables and the helpers only they use.
library;

import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

/// Connection coordinates and schema helpers for the shared test database.
///
/// Every value is read from an environment variable with a default that matches
/// the bundled `docker-compose.test.yaml`, so a developer (or CI) can point the
/// suite at any MariaDB by exporting `TOM_CORE_SERVER_TEST_DB_*` without editing
/// code. The default port is **3309** — deliberately clear of the stock 3306
/// and the advanced sample's 3307/3308 — so a fixture database can run
/// alongside those without a clash.
class TestDatabase {
  TestDatabase._();

  /// The registered data source name. Must equal the `datasource` of the
  /// fixture entity's `@TomDbTable` (`FixtureTaskRecord`), because the
  /// repository resolves its data source by that name.
  static const String datasourceName = 'tom_core_server_test';

  /// This suite's database — tom_core_test_support's [TomTestDatabase], its
  /// coordinates read from `TOM_CORE_SERVER_TEST_DB_*` with the defaults of
  /// `docker-compose.test.yaml` (MariaDB on 3309) and
  /// `docker-compose.test.postgres.yaml` (PostgreSQL on 5439).
  static final TomTestDatabase suite = TomTestDatabase(
    datasourceName: datasourceName,
    envPrefix: 'TOM_CORE_SERVER_TEST_DB',
  );

  /// The database the suites run against (`TOM_CORE_SERVER_TEST_DB_ENGINE`):
  /// `mariadb` (the default), `postgresql` or `sqlite`. The same suites run
  /// against MariaDB and PostgreSQL; `tool/run_db_tests.sh` and
  /// `tool/run_db_tests_postgres.sh` start the one each needs. SQLite's driver
  /// is tom_core_datasource_sqlite's, whose suite runs the scenarios that
  /// apply to one database file — this package does not depend on it — and
  /// the helpers below answer for it as they do for the others.
  static String get engine => suite.engine;

  /// Whether the suites run against PostgreSQL.
  static bool get isPostgres => suite.isPostgres;

  /// Whether the suites run against a SQLite file.
  static bool get isSqlite => suite.isSqlite;

  /// Why a test of a MariaDB-only behaviour does not run here, or `null` on
  /// MariaDB — for the `skip:` of a test that exercises the MariaDB client's
  /// own protocol rather than anything the framework does on every database.
  static String? onlyOnMariaDb(String why) =>
      engine == 'mariadb' ? null : 'MariaDB only — $why';

  /// The directory a module keeps its reference migrations in for this
  /// engine: `migrations` (the canonical, MariaDB form), or
  /// `migrations_postgresql` / `migrations_sqlite` (generated from it by
  /// `tool/generate_reference_migrations.dart`).
  static String get referenceMigrations => isPostgres
      ? 'migrations_postgresql'
      : isSqlite
      ? 'migrations_sqlite'
      : 'migrations';

  /// A new migration adaptor for this engine.
  static TomSqlMigrationAdaptor migrationAdaptor() => isPostgres
      ? PostgresMigrationAdaptor()
      : isSqlite
      ? SqliteMigrationAdaptor()
      : MariadbMigrationAdaptor();

  /// The full key this engine's migration adaptor raises for [suffix] —
  /// `initialize.…` under its initialize prefix, anything else under its
  /// apply prefix.
  static String migrationKey(String suffix) {
    final engine = isPostgres
        ? 'postgres'
        : isSqlite
        ? 'sqlite'
        : 'mariadb';
    final prefix = suffix.startsWith('initialize.')
        ? '${engine}_migration_adapter'
        : '${engine}_migration';
    return '$prefix.$suffix';
  }

  /// Why the two-phase (XA) suites cannot run against this server, or `null`
  /// when they can.
  static Future<String?> twoPhaseSkipReason() => suite.twoPhaseSkipReason();

  /// Database host (`TOM_CORE_SERVER_TEST_DB_HOST`, default `127.0.0.1`).
  static String get host => suite.host;

  /// Database port (`TOM_CORE_SERVER_TEST_DB_PORT`, default `3309`, `5439`
  /// for PostgreSQL).
  static int get port => suite.port;

  /// Connection user (`TOM_CORE_SERVER_TEST_DB_USER`, default `root`,
  /// `postgres` for PostgreSQL).
  static String get username => suite.username;

  /// Connection password (`TOM_CORE_SERVER_TEST_DB_PASSWORD`, default
  /// `password`).
  static String get password => suite.password;

  /// The prefix every suite database is named from
  /// (`TOM_CORE_SERVER_TEST_DB_NAME`, default `tom_core_server_test`).
  static String get baseDatabaseName => suite.baseDatabaseName;

  /// This suite's own database: `<base>_<minutes since epoch>_<6 hex digits>`
  /// — per isolate, so no two suite files nor two runs share one.
  static String get databaseName => suite.databaseName;

  /// How old a suite database has to be before provisioning drops it as the
  /// leftover of a killed run.
  static Duration get staleAfter => suite.staleAfter;

  /// The datasource configuration map for [datasourceName].
  static Map<String, dynamic> get datasourceConfig => suite.datasourceConfig;

  /// Whether a server is listening on [host]:[port].
  static Future<bool> isReachable() => suite.isReachable();

  /// Provisions this suite's database, registers [datasourceName] over it and
  /// opens its connection. Call from a `setUpAll` after
  /// `initializeReflection()`; the database is dropped when that group ends.
  static Future<TomDataSourceInfo> register() => suite.register();

  /// Creates this suite's database, and drops it when the enclosing group
  /// ends — for a suite that builds its own data source config from
  /// [databaseName] instead of calling [register].
  static Future<void> provision() => suite.provision();

  /// Creates the database [name] beside the suite's own, through
  /// [datasource] — for a test of tenants isolated by database.
  static Future<void> createDatabase(TomDataSource datasource, String name) =>
      suite.createDatabase(datasource, name);

  /// Drops the database [name] [createDatabase] made.
  static Future<void> dropDatabase(TomDataSource datasource, String name) =>
      suite.dropDatabase(datasource, name);

  /// Drops the tenant schema [name] — a database on MariaDB, a schema inside
  /// the suite's database on PostgreSQL.
  static Future<void> dropSchema(TomDataSource datasource, String name) =>
      suite.dropSchema(datasource, name);

  /// Runs [sql] — the framework's canonical DDL — on [datasource], as the
  /// statements its database runs to the same effect. Every DDL statement a
  /// suite issues goes through here, so one fixture declaration serves both
  /// databases.
  static Future<void> execute(TomDataSource datasource, String sql) =>
      TomTestDatabase.execute(datasource, sql);

  /// The fixture entity's table DDL, matching [FixtureTaskRecord]'s
  /// `@TomDbColumn` mappings (an AUTO_INCREMENT surrogate key, a text column, an
  /// int column, and a `TINYINT(1)` boolean).
  static const String _fixtureTaskDdl = '''
CREATE TABLE IF NOT EXISTS fixture_task (
  id       BIGINT       NOT NULL AUTO_INCREMENT,
  title    VARCHAR(255) NULL,
  priority INT          NULL,
  done     TINYINT(1)   NULL,
  PRIMARY KEY (id)
)
''';

  /// Creates the `fixture_task` table if it does not already exist.
  static Future<void> ensureFixtureTaskTable(TomDataSourceInfo dsi) async {
    await execute(dsi.datasource, _fixtureTaskDdl);
  }

  /// Empties the `fixture_task` table so each test starts from a known state.
  ///
  /// Uses `TRUNCATE` so the AUTO_INCREMENT counter resets too, keeping the
  /// generated-key assertions independent of test ordering.
  static Future<void> truncateFixtureTask(TomDataSourceInfo dsi) async {
    await execute(dsi.datasource, 'TRUNCATE TABLE fixture_task');
  }

  /// The table of [FixtureSyncNote]: a client-chosen key, a version, an
  /// owner and a text.
  static const String _fixtureSyncNoteDdl = '''
CREATE TABLE IF NOT EXISTS fixture_sync_note (
  id       VARCHAR(64)  NOT NULL,
  version  BIGINT       NOT NULL,
  owner_id VARCHAR(191) NOT NULL,
  text     VARCHAR(255) NULL,
  PRIMARY KEY (id)
)
''';

  /// Creates the `fixture_sync_note` table if it does not already exist.
  static Future<void> ensureFixtureSyncNoteTable(TomDataSourceInfo dsi) =>
      execute(dsi.datasource, _fixtureSyncNoteDdl);

  /// Empties the `fixture_sync_note` table and the sync change log, and
  /// starts every sequence again at 1.
  ///
  /// The counter rows stay: `TomSync` creates a collection's row once per
  /// data source, outside any write, and a deleted row would be re-created
  /// inside one.
  static Future<void> truncateFixtureSyncNote(TomDataSourceInfo dsi) async {
    await execute(dsi.datasource, 'DELETE FROM fixture_sync_note');
    await execute(dsi.datasource, 'DELETE FROM tom_sync_change');
    await execute(
      dsi.datasource,
      'UPDATE tom_sync_sequence SET last_sequence = 0',
    );
  }

  /// The three tables the `@TomReference` fixture needs: the owner, the target
  /// and the join between them.
  ///
  /// Created and truncated together because the association is the thing under
  /// test: a link row pointing at a tag that no longer exists is not a state
  /// any of these tests means to produce, and truncating them apart is how one
  /// arrives.
  static const List<String> _fixtureAssociationDdl = [
    '''
CREATE TABLE IF NOT EXISTS fixture_tag (
  id   BIGINT       NOT NULL AUTO_INCREMENT,
  name VARCHAR(255) NULL,
  PRIMARY KEY (id)
)
''',
    '''
CREATE TABLE IF NOT EXISTS fixture_tagged (
  id    BIGINT       NOT NULL AUTO_INCREMENT,
  label VARCHAR(255) NULL,
  PRIMARY KEY (id)
)
''',
    '''
CREATE TABLE IF NOT EXISTS fixture_tag_link (
  id        BIGINT NOT NULL AUTO_INCREMENT,
  tagged_id BIGINT NULL,
  tag_id    BIGINT NULL,
  PRIMARY KEY (id)
)
''',
  ];

  /// Creates the three association tables if they do not already exist.
  static Future<void> ensureFixtureAssociationTables(
    TomDataSourceInfo dsi,
  ) async {
    for (final ddl in _fixtureAssociationDdl) {
      await execute(dsi.datasource, ddl);
    }
  }

  /// Empties all three, resetting their AUTO_INCREMENT counters.
  static Future<void> truncateFixtureAssociationTables(
    TomDataSourceInfo dsi,
  ) async {
    for (final table in const [
      'fixture_tag_link',
      'fixture_tagged',
      'fixture_tag',
    ]) {
      await execute(dsi.datasource, 'TRUNCATE TABLE $table');
    }
  }

  /// The DDL for `FixtureTaskLabel`, the entity keyed by two columns and no
  /// surrogate — the shape of a legacy join table.
  static const String _fixtureTaskLabelDdl = '''
CREATE TABLE IF NOT EXISTS fixture_task_label (
  task_id BIGINT       NOT NULL,
  label   VARCHAR(64)  NOT NULL,
  note    VARCHAR(255) NULL,
  PRIMARY KEY (task_id, label)
)
''';

  /// Creates the `fixture_task_label` table if it does not already exist.
  static Future<void> ensureFixtureTaskLabelTable(TomDataSourceInfo dsi) async {
    await execute(dsi.datasource, _fixtureTaskLabelDdl);
  }

  /// Empties the `fixture_task_label` table so each test starts from a known
  /// state.
  static Future<void> truncateFixtureTaskLabel(TomDataSourceInfo dsi) async {
    await execute(dsi.datasource, 'TRUNCATE TABLE fixture_task_label');
  }

  /// The DDL for `FixtureSecretRecord`, the entity carrying a column that the
  /// CE-LG audit trail redacts.
  static const String _fixtureSecretDdl = '''
CREATE TABLE IF NOT EXISTS fixture_secret (
  id     BIGINT       NOT NULL AUTO_INCREMENT,
  label  VARCHAR(255) NULL,
  secret VARCHAR(255) NULL,
  PRIMARY KEY (id)
)
''';

  /// Creates the `fixture_secret` table if it does not already exist.
  static Future<void> ensureFixtureSecretTable(TomDataSourceInfo dsi) async {
    await execute(dsi.datasource, _fixtureSecretDdl);
  }

  /// Empties the `fixture_secret` table so each test starts from a known state.
  static Future<void> truncateFixtureSecret(TomDataSourceInfo dsi) async {
    await execute(dsi.datasource, 'TRUNCATE TABLE fixture_secret');
  }

  /// The DDL for `FixtureDocumentRecord`, the entity whose two columns hold
  /// blob-storage keys rather than bytes.
  static const String _fixtureDocumentDdl = '''
CREATE TABLE IF NOT EXISTS fixture_document (
  id                BIGINT       NOT NULL AUTO_INCREMENT,
  title             VARCHAR(255) NULL,
  attachment        VARCHAR(512) NULL,
  secret_attachment VARCHAR(512) NULL,
  PRIMARY KEY (id)
)
''';

  /// Creates the `fixture_document` table if it does not already exist.
  static Future<void> ensureFixtureDocumentTable(TomDataSourceInfo dsi) async {
    await execute(dsi.datasource, _fixtureDocumentDdl);
  }

  /// Empties the `fixture_document` table so each test starts from a known
  /// state.
  static Future<void> truncateFixtureDocument(TomDataSourceInfo dsi) async {
    await execute(dsi.datasource, 'TRUNCATE TABLE fixture_document');
  }

  /// The DDL for `FixtureScopedDocumentRecord`, the row-scoped counterpart of
  /// `fixture_document`. `owner_id` is the `@TomDbScope` field, so it
  /// is the column the repository ANDs into every read's `WHERE`.
  static const String _fixtureScopedDocumentDdl = '''
CREATE TABLE IF NOT EXISTS fixture_scoped_document (
  id         BIGINT       NOT NULL AUTO_INCREMENT,
  owner_id   VARCHAR(255) NULL,
  title      VARCHAR(255) NULL,
  attachment VARCHAR(512) NULL,
  PRIMARY KEY (id)
)
''';

  /// Creates the `fixture_scoped_document` table if it does not already exist.
  static Future<void> ensureFixtureScopedDocumentTable(
    TomDataSourceInfo dsi,
  ) async {
    await execute(dsi.datasource, _fixtureScopedDocumentDdl);
  }

  /// Empties the `fixture_scoped_document` table so each test starts from a
  /// known state.
  static Future<void> truncateFixtureScopedDocument(
    TomDataSourceInfo dsi,
  ) async {
    await execute(dsi.datasource, 'TRUNCATE TABLE fixture_scoped_document');
  }

  /// The DDL for `FixtureResourceRecord`, the entity the grant-driven row scope
  /// filters *without* an annotation. `resource_key` is what makes it
  /// scoped: the analyzer sees the column and synthesizes the scope.
  static const String _fixtureResourceDdl = '''
CREATE TABLE IF NOT EXISTS fixture_resource_document (
  id           BIGINT       NOT NULL AUTO_INCREMENT,
  resource_key VARCHAR(255) NULL,
  title        VARCHAR(255) NULL,
  PRIMARY KEY (id)
)
''';

  /// Creates the `fixture_resource_document` table if it does not already
  /// exist.
  static Future<void> ensureFixtureResourceTable(TomDataSourceInfo dsi) async {
    await execute(dsi.datasource, _fixtureResourceDdl);
  }

  /// Empties the `fixture_resource_document` table so each test starts from a
  /// known state.
  static Future<void> truncateFixtureResource(TomDataSourceInfo dsi) async {
    await execute(dsi.datasource, 'TRUNCATE TABLE fixture_resource_document');
  }

  /// The DDL for `FixtureAmountRecord`, the entity whose numeric columns are
  /// `DECIMAL` rather than `INT`/`DOUBLE`.
  ///
  /// `DECIMAL(10,2)` is what a money column actually is, and the driver reports
  /// it as protocol type `NEWDECIMAL` (246) — the type its `double` and `int`
  /// conversion whitelists both omit. `quantity` is `DECIMAL(10,0)`: the same
  /// protocol type with scale 0, which is an exact integer and must still map
  /// onto a Dart `int`.
  static const String _fixtureAmountDdl = '''
CREATE TABLE IF NOT EXISTS fixture_amount (
  id       BIGINT        NOT NULL AUTO_INCREMENT,
  label    VARCHAR(255)  NULL,
  amount   DECIMAL(10,2) NULL,
  quantity DECIMAL(10,0) NULL,
  PRIMARY KEY (id)
)
''';

  /// The DDL for the temporal-halves fixture.
  ///
  /// `DATE` and `TIME` are the two column types the framework maps
  /// `TomZonedDate` and `TomZonedTime` onto, and they are declared here without
  /// precision on purpose: that is what a migration derived from the type family
  /// produces, and it is the shape whose read-back the renderers have to agree
  /// with. A `TIME(6)` would hide the truncation `sqlTimeOfDay` performs.
  static const String _fixtureTemporalDdl = '''
CREATE TABLE IF NOT EXISTS fixture_temporal (
  id        BIGINT       NOT NULL AUTO_INCREMENT,
  label     VARCHAR(255) NULL,
  due_on    DATE         NULL,
  remind_at TIME         NULL,
  occurred_at DATETIME(6) NULL,
  PRIMARY KEY (id)
)
''';

  /// Creates the `fixture_temporal` table if it does not already exist.
  static Future<void> ensureFixtureTemporalTable(TomDataSourceInfo dsi) async {
    await execute(dsi.datasource, _fixtureTemporalDdl);
  }

  /// Empties the `fixture_temporal` table so each test starts from a known
  /// state.
  static Future<void> truncateFixtureTemporal(TomDataSourceInfo dsi) async {
    await execute(dsi.datasource, 'TRUNCATE TABLE fixture_temporal');
  }

  /// Creates the `fixture_amount` table if it does not already exist.
  static Future<void> ensureFixtureAmountTable(TomDataSourceInfo dsi) async {
    await execute(dsi.datasource, _fixtureAmountDdl);
  }

  /// Empties the `fixture_amount` table so each test starts from a known state.
  static Future<void> truncateFixtureAmount(TomDataSourceInfo dsi) async {
    await execute(dsi.datasource, 'TRUNCATE TABLE fixture_amount');
  }

  /// The DDL for the nullable-observable fixtures.
  ///
  /// Every column is deliberately a **plain, long-supported SQL type** — no
  /// `DECIMAL`, no aggregate, no driver quirk. The defect this table exists to
  /// expose is in the mapper's own type matching, so the columns must be ones
  /// the driver converts without complaint; anything exotic here would make a
  /// red step ambiguous between this defect and the driver's `NEWDECIMAL` gap.
  ///
  /// `active` is `TINYINT(1)` rather than `INT` because the driver's `bool`
  /// conversion requires protocol type `Tiny` *and* a column length of 1: an
  /// `INT` column would come back unconvertible and, again, blur the red.
  ///
  /// Every value column is `NULL`-able, because a nullable observable's second
  /// obligation — after mapping at all — is to carry an actual SQL `NULL`
  /// through as `null`.
  static const String _fixtureNullableDdl = '''
CREATE TABLE IF NOT EXISTS fixture_nullable (
  id          BIGINT       NOT NULL AUTO_INCREMENT,
  name        VARCHAR(255) NULL,
  ratio       DOUBLE       NULL,
  quantity    INT          NULL,
  active      TINYINT(1)   NULL,
  occurred_at DATETIME     NULL,
  PRIMARY KEY (id)
)
''';

  /// Creates the `fixture_nullable` table if it does not already exist.
  static Future<void> ensureFixtureNullableTable(TomDataSourceInfo dsi) async {
    await execute(dsi.datasource, _fixtureNullableDdl);
  }

  /// Empties the `fixture_nullable` table so each test starts from a known
  /// state.
  static Future<void> truncateFixtureNullable(TomDataSourceInfo dsi) async {
    await execute(dsi.datasource, 'TRUNCATE TABLE fixture_nullable');
  }

  /// Drops the blob store's two tables, so a `TomDatabaseBlobStore` test starts
  /// from an empty store regardless of what an earlier run left behind.
  ///
  /// Dropped rather than truncated because the store creates them on first use:
  /// a run that changed the schema would otherwise keep the previous shape.
  static Future<void> dropBlobTables(
    TomDataSourceInfo dsi, {
    String manifestTable = defaultBlobManifestTable,
    String chunkTable = defaultBlobChunkTable,
  }) async {
    await execute(dsi.datasource, 'DROP TABLE IF EXISTS $chunkTable');
    await execute(dsi.datasource, 'DROP TABLE IF EXISTS $manifestTable');
  }

  /// Whether [table] currently exists in the fixture schema.
  ///
  /// Answered by running a statement that selects no rows and seeing whether
  /// the server accepts it: MariaDB resolves the table name before it discovers
  /// that the `WHERE` matches nothing, so a rejection means the table is
  /// missing rather than that the probe went wrong. The exception is not being
  /// swallowed — it **is** the answer, the same arrangement as
  /// `TomSqlAuditSink._permits`.
  ///
  /// Exists so a test can assert that a store left the schema alone. A store
  /// built with `createSchema: false` must issue no DDL, and the only honest
  /// evidence for that is the database still not having the table afterwards.
  static Future<bool> tableExists(TomDataSourceInfo dsi, String table) async {
    try {
      await execute(dsi.datasource, 'SELECT 1 FROM $table WHERE 1 = 0');
      return true;
    } on Object {
      return false;
    }
  }

  /// Creates the blob store's two tables from the module's own shipped DDL.
  ///
  /// The migration-owned arrangement, expressed the way a deployment expresses
  /// it: the schema arrives from somewhere that is not the store. Built from
  /// [blobManifestTableDdl] / [blobChunkTableDdl] rather than from a copy of
  /// the `CREATE TABLE` text, so a test running against tables the framework
  /// did not create is still running against the framework's own shape.
  static Future<void> createBlobTables(
    TomDataSourceInfo dsi, {
    String manifestTable = defaultBlobManifestTable,
    String chunkTable = defaultBlobChunkTable,
  }) async {
    await execute(dsi.datasource, blobManifestTableDdl(manifestTable));
    await execute(dsi.datasource, blobChunkTableDdl(chunkTable));
  }

  /// Drops the relational scheduler's tables.
  ///
  /// Dropped rather than truncated for the same reason as the blob tables: the
  /// stores create them on first use, so a run that changed the DDL would
  /// otherwise keep the previous shape. Dropping also resets `tom_lease`, whose
  /// rows *are* the fencing counters — a contract group that expects tokens to
  /// start at 1 needs the counter gone, not merely the leases.
  static Future<void> dropSchedulingTables(
    TomDataSourceInfo dsi, {
    String jobRunTable = defaultJobRunTable,
    String leaseTable = defaultLeaseTable,
    String nodeTable = defaultSchedulerNodeTable,
    String pauseTable = defaultJobPauseTable,
    String archiveTable = defaultJobRunArchiveTable,
  }) async {
    for (final table in [
      jobRunTable,
      leaseTable,
      nodeTable,
      pauseTable,
      archiveTable,
    ]) {
      await execute(dsi.datasource, 'DROP TABLE IF EXISTS $table');
    }
  }

  /// Drops the relational audit trail's table and its optional guard triggers.
  ///
  /// The triggers are dropped explicitly even though MariaDB drops a table's
  /// triggers with it: a test that installs a guard and then fails part-way
  /// would otherwise leave an `UPDATE`-rejecting trigger behind for whatever
  /// runs next, and the failure it caused would look like a different bug.
  static Future<void> dropAuditTrailTable(
    TomDataSourceInfo dsi, {
    String table = defaultAuditTrailTable,
  }) async {
    if (isPostgres) {
      // A PostgreSQL trigger goes with its table; the function each guard
      // calls does not, and is dropped by name.
      await execute(dsi.datasource, 'DROP TABLE IF EXISTS $table CASCADE');
      for (final trigger in [
        auditTrailNoUpdateTriggerName(table),
        auditTrailNoDeleteTriggerName(table),
      ]) {
        await execute(
          dsi.datasource,
          'DROP FUNCTION IF EXISTS ${trigger}_reject()',
        );
      }
      return;
    }
    await execute(
      dsi.datasource,
      'DROP TRIGGER IF EXISTS ${auditTrailNoUpdateTriggerName(table)}',
    );
    await execute(
      dsi.datasource,
      'DROP TRIGGER IF EXISTS ${auditTrailNoDeleteTriggerName(table)}',
    );
    await execute(dsi.datasource, 'DROP TABLE IF EXISTS $table');
  }

  /// Drops the relational OAuth state store's table.
  ///
  /// Dropped rather than truncated for the same reason as the scheduling
  /// tables: the store creates it on first use, so a run that changed the DDL
  /// would otherwise keep the previous shape.
  static Future<void> dropOAuthStateTable(
    TomDataSourceInfo dsi, {
    String table = defaultOAuthStateTable,
  }) async {
    await execute(dsi.datasource, 'DROP TABLE IF EXISTS $table');
  }

  /// Drops the delivery-correlation table, for the same reason.
  static Future<void> dropDeliveryReportTable(
    TomDataSourceInfo dsi, {
    String table = defaultDeliveryReportTable,
  }) async {
    await execute(dsi.datasource, 'DROP TABLE IF EXISTS $table');
  }

  /// Drops the `<schemaName>_versioning` table the migration orchestrator keeps.
  ///
  /// The orchestrator is idempotent by design: it skips a version it has already
  /// recorded. So a test that drops the tables a migration created must drop
  /// that record too — otherwise the second run finds nothing to apply and
  /// leaves the schema missing, and the test passes or fails depending only on
  /// whether the database was fresh.
  static Future<void> dropMigrationVersioning(
    TomDataSourceInfo dsi,
    String schemaName,
  ) async {
    await execute(
      dsi.datasource,
      'DROP TABLE IF EXISTS ${schemaName}_versioning',
    );
  }

  /// Aliases the framework's conventional `main` data source onto this
  /// fixture's connection.
  ///
  /// Framework entities — [TomUserTwoFactorEnrolment], the authorization grant
  /// tables — declare `@TomDbTable(datasource: 'main')`, because that is the
  /// name a deployment configures. A test cannot rename them without diverging
  /// from what ships, and must not open a second connection to answer to the
  /// second name, so it registers `main` as a *delegate* of the fixture source:
  /// one connection, reachable under both names.
  static Future<void> registerMainAlias() async {
    await TomDataSourceInfo.initializeDatasourceInfo(<String, dynamic>{
      'main': <String, Object?>{'delegateTo': datasourceName},
    });
  }

  /// Runs a framework entity's own `createTableSql`.
  ///
  /// Every framework table below is created from the entity's constant rather
  /// than from a copy of its DDL, so a test and the shipped migration cannot
  /// describe different tables. The statement terminator belongs to a migration
  /// *file*, where several statements have to be told apart; the driver takes
  /// one statement and rejects the trailing `;`.
  static Future<void> _ensureEntityTable(
    TomDataSourceInfo dsi,
    String createTableSql,
  ) async {
    final ddl = createTableSql.trim();
    await execute(
      dsi.datasource,
      ddl.endsWith(';') ? ddl.substring(0, ddl.length - 1) : ddl,
    );
  }

  /// Creates the `tom_user_two_factor_enrolment` table from the entity's own
  /// DDL.
  static Future<void> ensureTwoFactorEnrolmentTable(
    TomDataSourceInfo dsi,
  ) async => _ensureEntityTable(dsi, TomUserTwoFactorEnrolment.createTableSql);

  /// Empties `tom_user_two_factor_enrolment` between tests.
  static Future<void> truncateTwoFactorEnrolment(TomDataSourceInfo dsi) async {
    await execute(
      dsi.datasource,
      'TRUNCATE TABLE tom_user_two_factor_enrolment',
    );
  }

  /// Creates the `tom_user_preference` table from the entity's own DDL.
  static Future<void> ensureUserPreferenceTable(TomDataSourceInfo dsi) async =>
      _ensureEntityTable(dsi, TomUserPreference.createTableSql);

  /// Empties `tom_user_preference` between tests.
  static Future<void> truncateUserPreference(TomDataSourceInfo dsi) async {
    await execute(dsi.datasource, 'TRUNCATE TABLE tom_user_preference');
  }

  /// Creates the `tom_preference_default` table from the entity's own DDL.
  static Future<void> ensurePreferenceDefaultTable(TomDataSourceInfo dsi) =>
      _ensureEntityTable(dsi, TomPreferenceDefault.createTableSql);

  /// Empties `tom_preference_default` between tests.
  static Future<void> truncatePreferenceDefault(TomDataSourceInfo dsi) =>
      execute(dsi.datasource, 'TRUNCATE TABLE tom_preference_default');

  /// Creates the `tom_external_identity` link table from the entity's own DDL.
  static Future<void> ensureExternalIdentityTable(
    TomDataSourceInfo dsi,
  ) async => _ensureEntityTable(dsi, TomExternalIdentityLink.createTableSql);

  /// Empties `tom_external_identity` between tests.
  static Future<void> truncateExternalIdentity(TomDataSourceInfo dsi) async {
    await execute(dsi.datasource, 'TRUNCATE TABLE tom_external_identity');
  }

  /// Creates the `tom_external_identity_token` table from the entity's own DDL.
  static Future<void> ensureExternalIdentityTokenTable(
    TomDataSourceInfo dsi,
  ) async => _ensureEntityTable(dsi, TomExternalIdentityToken.createTableSql);

  /// Empties `tom_external_identity_token` between tests.
  static Future<void> truncateExternalIdentityToken(
    TomDataSourceInfo dsi,
  ) async {
    await execute(dsi.datasource, 'TRUNCATE TABLE tom_external_identity_token');
  }

  /// Closes every registered data source and clears the process-wide registry,
  /// so a torn-down suite leaves no open connection or stale registration for
  /// the next one.
  static Future<void> reset() async {
    await TomDataSourceInfo.closeAll();
    TomDataSourceInfo.datasources.clear();
  }
}
