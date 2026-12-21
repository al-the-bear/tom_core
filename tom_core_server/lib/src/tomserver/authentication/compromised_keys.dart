/// The platform's list of compromised key ids, refused whatever a tenant's
/// own data holds.
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../datasources/datasource_initialization.dart';
import '../datasources/framework_table.dart';
import '../datasources/sql_instant.dart';
import '../object_persistence/persistence_annotations.dart';
import '../transactions/transaction_manager.dart';

/// The default name of the compromised-key table.
const String defaultCompromisedKeyTable = 'tom_compromised_key';

/// The compromised-key [table], declared once: a system table, so the list
/// is the platform's and no tenant's restore, import or move brings a key back
/// past it.
///
/// One row per key id (a JWK thumbprint), with why and when it was marked.
TomFrameworkTable compromisedKeyTable(String table) => TomFrameworkTable(
  name: table,
  origin: 'compromisedKeyTable',
  kind: TomTableKind.system,
  columns: const [
    TomFrameworkColumn('key_id', 'VARCHAR(64)'),
    TomFrameworkColumn('reason', 'VARCHAR(255)'),
    TomFrameworkColumn('compromised_at', 'DATETIME(6)'),
  ],
  primaryKey: const ['key_id'],
);

/// The DDL for the compromised-key [table].
String compromisedKeyTableDdl(String table) =>
    compromisedKeyTable(table).createTableDdl;

/// Where the platform keeps the ids of compromised keys.
///
/// A key whose id is listed is refused for signing and verifying by
/// `TomTenantKeys`, whichever tenant holds it and however it got there.
abstract interface class TomCompromisedKeys {
  /// Lists [keyId] as compromised, with [reason]. Listing it again keeps the
  /// first entry.
  Future<void> mark(String keyId, {String reason = '', DateTime? at});

  /// Whether [keyId] is listed.
  Future<bool> isCompromised(String keyId);

  /// The listed key ids.
  Future<Set<String>> all();
}

/// [TomCompromisedKeys] in memory, for one process and tests.
class TomMemoryCompromisedKeys implements TomCompromisedKeys {
  final Map<String, String> _reasons = {};

  @override
  Future<void> mark(String keyId, {String reason = '', DateTime? at}) async =>
      _reasons.putIfAbsent(keyId, () => reason);

  @override
  Future<bool> isCompromised(String keyId) async => _reasons.containsKey(keyId);

  @override
  Future<Set<String>> all() async => _reasons.keys.toSet();
}

/// [TomCompromisedKeys] over [table] of a system data source every node
/// reads. Always read from the database, never cached: a key marked on one
/// node is refused on every node at its next use.
class TomSqlCompromisedKeys implements TomCompromisedKeys {
  /// The list in [table] of [datasource] (its system data source), created on
  /// first use unless [createSchema] is false.
  TomSqlCompromisedKeys(
    TomDataSource datasource, {
    this.table = defaultCompromisedKeyTable,
    this.createSchema = true,
  }) : datasource = TomFrameworkTable.systemOf(datasource);

  /// The data source the list lives in.
  final TomDataSource datasource;

  /// The table.
  final String table;

  /// Whether to create the table on first use.
  final bool createSchema;

  late final TomFrameworkTable _rows = compromisedKeyTable(table);
  final TomSchemaProvisioning _schema = TomSchemaProvisioning();

  /// Creates the table if it does not exist, never inside the caller's
  /// transaction. Idempotent.
  Future<void> ensureSchema() => _schema.ensure(
    () => TomTransactionManager.runInTransactionScope(() async {
      if (createSchema) await _rows.create(datasource);
    }),
  );

  @override
  Future<void> mark(String keyId, {String reason = '', DateTime? at}) async {
    await ensureSchema();
    if (await isCompromised(keyId)) return;
    await datasource.executeCommand(
      _rows.insertRow(datasource.sqlDialect, const {
        'key_id': ':keyId',
        'reason': ':reason',
        'compromised_at': ':at',
      }),
      {
        'keyId': keyId,
        'reason': reason.length > 255 ? reason.substring(0, 255) : reason,
        'at': sqlInstant(at ?? tomNow()),
      },
    );
  }

  @override
  Future<bool> isCompromised(String keyId) async {
    await ensureSchema();
    final rows = await datasource.executeQuery<TomCompromisedKeyRow>(
      'SELECT ${_rows.columnList} FROM $table WHERE key_id = :keyId',
      {'keyId': keyId},
    );
    return rows.isNotEmpty;
  }

  @override
  Future<Set<String>> all() async {
    await ensureSchema();
    final rows = await datasource.executeQuery<TomCompromisedKeyRow>(
      'SELECT ${_rows.columnList} FROM $table',
    );
    return {for (final row in rows) row.keyId};
  }
}

/// One row of the compromised-key table, as the SQL store reads it.
@tomReflector
@TomDbTable(
  datasource: "irrelevant",
  table: "irrelevant",
  primaryKeyFields: ["irrelevant"],
)
class TomCompromisedKeyRow {
  /// The compromised key's id.
  @TomDbColumn(columnName: "key_id")
  String keyId = "";

  /// Why it was listed.
  @TomDbColumn(columnName: "reason")
  String reason = "";

  /// When it was listed, as the stored `DATETIME(6)` text.
  @TomDbColumn(columnName: "compromised_at")
  String compromisedAt = "";
}
