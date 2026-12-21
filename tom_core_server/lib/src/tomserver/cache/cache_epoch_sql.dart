/// The schema of the cache-epoch table.
///
/// Declared **once**, as a [TomFrameworkTable], for the same reason the
/// invalidation log is: the DDL the epoch store issues, the column lists its
/// statements interpolate and the schema model the convergence guard compares
/// are all derived from this one declaration. The shipped migration under
/// `example/cache/migrations/` stays hand-written, and
/// `test/framework_schema_test.dart` fails if the two drift apart.
library;

import '../datasources/framework_table.dart';

/// The default name of the cache-epoch table.
const String defaultCacheEpochTable = 'tom_cache_epoch';

/// The cache-epoch [table], declared once.
///
/// Notes on the shape:
///
///  * one row per epoch, keyed by its `namespace` and `epoch_key` — the
///    namespace a kind of cached data (`rights`), the key the part of it that
///    changed (a tenant id). A row exists once the epoch was first raised; an
///    epoch never raised is 0.
///  * `epoch` only ever grows: a raise adds one in the transaction of the
///    change, so a rolled-back change leaves it as it was.
///  * every node reads the rows of the namespaces it uses with one query per
///    interval; the primary key starts with `namespace`, which is what that
///    query filters by, so no further index is needed.
///  * `namespace` and `epoch_key` together stay within the 3,072-byte key of
///    MariaDB's InnoDB at four bytes a character.
TomFrameworkTable cacheEpochTable(String table) => TomFrameworkTable(
  name: table,
  origin: 'cacheEpochTable',
  kind: TomTableKind.system,
  columns: const [
    TomFrameworkColumn('namespace', 'VARCHAR(64)'),
    TomFrameworkColumn('epoch_key', 'VARCHAR(191)'),
    TomFrameworkColumn('epoch', 'BIGINT'),
  ],
  primaryKey: const ['namespace', 'epoch_key'],
);

/// The DDL for the cache-epoch [table].
String cacheEpochTableDdl(String table) =>
    cacheEpochTable(table).createTableDdl;
