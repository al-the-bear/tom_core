import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../datasources/datasource_initialization.dart';
import '../little_things/server_exception.dart';
import '../object_persistence/crud_repository.dart';
import 'db_migration.dart';
import 'sql_migration_adaptor.dart';

/// Thrown for SQLite migration failures; see [TomSqlMigrationException].
class SqliteMigrationException extends TomSqlMigrationException {
  /// Creates the exception with a message [key] and [defaultUserMessage]; the
  /// remaining parameters mirror [TomSqlMigrationException].
  SqliteMigrationException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
    super.stack,
    super.rootException,
    super.autoLog,
  });
}

/// The SQLite [TomDbMigrator] (registered for the `"sqlite"` type, the driver
/// `SqliteDatasource` of `tom_core_datasource_sqlite`); see
/// [TomSqlMigrationAdaptor] for the history, checksum and rebinding rules
/// every SQL adaptor shares.
///
/// **SQLite rolls DDL back, and this adaptor relies on it**
/// ([TomTransactionalSqlMigrationAdaptor]): a script that fails part-way is
/// undone entirely, nothing is recorded, and the next run applies it again.
/// A script is split as SQLite reads it, a trigger's `BEGIN … END` body as one
/// statement.
///
/// The reference migrations in SQLite's words are each module's
/// `migrations_sqlite` tree, generated from the canonical `migrations` tree by
/// `tool/generate_reference_migrations.dart`.
@TomDbMigrationAdaptor("sqlite")
@tomReflector
class SqliteMigrationAdaptor extends TomTransactionalSqlMigrationAdaptor {
  @override
  String get adaptorLabel => "SqliteMigrationAdaptor";

  @override
  String get applyKeyPrefix => "sqlite_migration";

  @override
  String get initializeKeyPrefix => "sqlite_migration_adapter";

  @override
  TomServerException migrationException(
    String key,
    String message, {
    Map<String, dynamic>? parameters,
    Object? rootException,
    bool autoLog = false,
  }) => SqliteMigrationException(
    key,
    message,
    parameters: parameters,
    rootException: rootException,
    autoLog: autoLog,
  );

  /// The versioning table, column for column the MariaDB one, in SQLite's
  /// words: the rank is the row id, and an install records no database user —
  /// a SQLite file has none.
  @override
  String versioningTableDdl(String schemaName) =>
      '''
CREATE TABLE IF NOT EXISTS ${schemaName}_versioning (
  installedRank INTEGER PRIMARY KEY AUTOINCREMENT,
  version INTEGER NOT NULL DEFAULT -1,
  description VARCHAR(500) NOT NULL DEFAULT '',
  script TEXT NOT NULL DEFAULT '',
  checksum VARCHAR(200) NOT NULL DEFAULT '',
  downChecksum VARCHAR(200) NOT NULL DEFAULT '',
  installedBy VARCHAR(63) NOT NULL DEFAULT '',
  installedOn DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  executionTimeMs INTEGER NOT NULL DEFAULT 0,
  success INTEGER NOT NULL DEFAULT 0
)''';

  /// SQLite's `ALTER TABLE` has no `IF NOT EXISTS`, so the column is looked
  /// up in the table's `pragma_table_info` and added when it is missing.
  @override
  Future<void> upgradeVersioningTable(
    TomDataSourceInfo dsi,
    String schemaName,
  ) async {
    final table = '${schemaName}_versioning';
    final found = await dsi.datasource.executeQuery<TomCountResult>(
      'SELECT COUNT(*) AS count FROM pragma_table_info(:table) '
      "WHERE name = 'downChecksum'",
      {'table': table},
    );
    if (found.single.count > 0) return;
    await dsi.datasource.executeCommand(
      'ALTER TABLE $table ADD COLUMN '
      '${TomSqlMigrationAdaptor.downChecksumColumnDdl}',
    );
  }
}
