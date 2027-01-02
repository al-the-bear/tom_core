/// The pending sign-ins in a table every node shares: `tom_pending_sign_in`,
/// a system table that records the tenant on its rows, beside the pending
/// external sign-ins of `tom_oauth_state`.
library;

import 'dart:convert';

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../datasources/datasource_initialization.dart';
import '../datasources/framework_table.dart';
import '../datasources/sql_instant.dart';
import '../little_things/server_exception.dart';
import '../object_persistence/persistence_annotations.dart';
import '../tenancy/tenant_data.dart';
import 'pending_sign_in.dart';

/// The default name of the pending sign-in table.
const String defaultPendingSignInTable = 'tom_pending_sign_in';

/// The pending sign-in table [table], declared once.
///
///  * `id` is the record's identity, the value the interim token names.
///  * `tenant` is the tenant the sign-in is in, `''` for none; every statement
///    carries `AND tenant = :tenant`, so another tenant's record is not found.
///  * `step` (`challenge`, `enrolment`), `attempts` and `version` are columns
///    because the statements read or compare them; `version` makes a spent
///    attempt a compare-and-swap, so two nodes cannot both spend the last one.
///  * `data` holds the rest as a JSON object: the challenge's mechanism and
///    verification data (for a sent code its salt and hash, never the code),
///    the enrolment offer, and what the policies and callouts decided.
///  * instants are `DATETIME(6)`, always written in UTC; `ix_..._expiry` is
///    what the sweep rides.
TomFrameworkTable pendingSignInTable(String table) => TomFrameworkTable(
  name: table,
  origin: 'pendingSignInTable',
  kind: TomTableKind.system,
  columns: const [
    TomFrameworkColumn('id', 'VARCHAR(64)'),
    TomFrameworkColumn('tenant', 'VARCHAR(32)'),
    TomFrameworkColumn('username', 'VARCHAR(255)'),
    TomFrameworkColumn('step', 'VARCHAR(16)'),
    TomFrameworkColumn('attempts', 'INT'),
    TomFrameworkColumn('version', 'BIGINT'),
    TomFrameworkColumn('data', 'TEXT'),
    TomFrameworkColumn('created_at', 'DATETIME(6)'),
    TomFrameworkColumn('expires_at', 'DATETIME(6)'),
  ],
  primaryKey: const ['id'],
  keys: const [
    TomFrameworkKey('expiry', ['expires_at']),
  ],
);

/// The DDL of the pending sign-in table [table].
String pendingSignInTableDdl(String table) =>
    pendingSignInTable(table).createTableDdl;

/// [TomPendingSignInStore] over `tom_pending_sign_in`, shared by every node.
/// Every hundredth write sweeps the records lapsed longer than
/// [TomPendingSignIns.sweepAfter]; a purged tenant's records go with it
/// ([TomTenantData]).
class TomSqlPendingSignInStore implements TomPendingSignInStore, TomTenantData {
  /// A store in [table] of [datasource], creating the table on first use
  /// unless [createSchema] is false.
  TomSqlPendingSignInStore(
    TomDataSource datasource, {
    this.table = defaultPendingSignInTable,
    this.createSchema = true,
  }) : datasource = TomFrameworkTable.systemOf(datasource);

  /// A store on the registered data source [datasourceName]; throws
  /// `pending_sign_in.store.unknown_datasource` for one not registered.
  factory TomSqlPendingSignInStore.named(
    String datasourceName, {
    String table = defaultPendingSignInTable,
    bool createSchema = true,
  }) {
    final info = TomDataSourceInfo.getBaseDataSourceInfo(datasourceName);
    if (info == null) {
      throw TomServerException(
        'pending_sign_in.store.unknown_datasource',
        'The pending sign-in store refers to a data source that is not '
            'registered.',
        parameters: {'datasource': datasourceName},
      );
    }
    return TomSqlPendingSignInStore(
      info.datasource,
      table: table,
      createSchema: createSchema,
    );
  }

  /// The data source the records live in.
  final TomDataSource datasource;

  /// The table's name.
  final String table;

  /// Whether the store creates its table on first use.
  final bool createSchema;

  final TomSchemaProvisioning _schema = TomSchemaProvisioning();
  late final TomFrameworkTable _rows = pendingSignInTable(table);
  int _writes = 0;

  static const Map<String, String> _columns = {
    'id': ':id',
    'tenant': ':tenant',
    'username': ':username',
    'step': ':step',
    'attempts': ':attempts',
    'version': ':version',
    'data': ':data',
    'created_at': ':createdAt',
    'expires_at': ':expiresAt',
  };

  /// Creates the table when [createSchema] asks for it; once per store.
  Future<void> ensureSchema() => _schema.ensure(() async {
    if (createSchema) await _rows.create(datasource);
  });

  @override
  Future<void> insert(TomPendingSignIn record) async {
    await ensureSchema();
    await _sweepNow();
    await datasource
        .executeCommand(_rows.insertRow(datasource.sqlDialect, _columns), {
          'id': record.id,
          'tenant': record.tenant ?? '',
          'username': record.username,
          'step': record.step.name,
          'attempts': record.attempts,
          'version': record.version,
          'data': jsonEncode(record.toData()),
          'createdAt': sqlInstant(record.createdAt),
          'expiresAt': sqlInstant(record.expiresAt),
        });
  }

  @override
  Future<TomPendingSignIn?> read(String? tenant, String id) async {
    await ensureSchema();
    final rows = await datasource.executeQuery<TomPendingSignInRow>(
      'SELECT ${_rows.columnList} FROM $table '
      'WHERE id = :id AND tenant = :tenant',
      {'id': id, 'tenant': tenant ?? ''},
    );
    return rows.isEmpty ? null : _recordOf(rows.first);
  }

  @override
  Future<TomPendingSignIn?> update(TomPendingSignIn record) async {
    await ensureSchema();
    final changed = await datasource.executeCommand(
      'UPDATE $table SET attempts = :attempts, data = :data, '
      'version = :next '
      'WHERE id = :id AND tenant = :tenant AND version = :version',
      {
        'id': record.id,
        'tenant': record.tenant ?? '',
        'attempts': record.attempts,
        'data': jsonEncode(record.toData()),
        'version': record.version,
        'next': record.version + 1,
      },
    );
    return changed == BigInt.zero
        ? null
        : record.copyWith(version: record.version + 1);
  }

  @override
  Future<bool> take(String? tenant, String id) async {
    await ensureSchema();
    final removed = await datasource.executeCommand(
      'DELETE FROM $table WHERE id = :id AND tenant = :tenant',
      {'id': id, 'tenant': tenant ?? ''},
    );
    return removed != BigInt.zero;
  }

  @override
  Future<int> purgeExpired(DateTime before) async {
    await ensureSchema();
    return (await datasource.executeCommand(
      'DELETE FROM $table WHERE expires_at <= :before',
      {'before': sqlInstant(before)},
    )).toInt();
  }

  @override
  Future<int> purgeTenant(String tenant) async {
    await ensureSchema();
    return (await datasource.executeCommand(
      'DELETE FROM $table WHERE tenant = :tenant',
      {'tenant': tenant},
    )).toInt();
  }

  /// Deletes every row. Test support.
  Future<void> deleteAll() async {
    await ensureSchema();
    await datasource.executeCommand('DELETE FROM $table');
  }

  /// Every hundredth write sweeps the records lapsed a while ago.
  Future<void> _sweepNow() async {
    if (++_writes % 100 != 0) return;
    try {
      await purgeExpired(tomNow().subtract(TomPendingSignIns.sweepAfter));
    } on TomException catch (e) {
      // A lapsed record answers nothing; the next sweep retries.
      tomLog.warn('Sweeping the pending sign-ins failed: $e');
    }
  }

  static TomPendingSignIn _recordOf(TomPendingSignInRow row) =>
      TomPendingSignIn.fromParts(
        id: row.id,
        tenant: row.tenant.isEmpty ? null : row.tenant,
        username: row.username,
        step: TomPendingStep.tryParse(row.step) ?? TomPendingStep.challenge,
        createdAt: parseSqlInstant(row.createdAt),
        expiresAt: parseSqlInstant(row.expiresAt),
        version: row.version,
        attempts: row.attempts,
        data: (jsonDecode(row.data) as Map).cast<String, Object?>(),
      );
}

/// One pending sign-in row, as the mapper materialises it. The instants are
/// the stored text, converted with `parseSqlInstant` (see
/// `TomOAuthStateRow`). The mapper reads a class's columns only under a table
/// annotation; this row belongs to no repository, so its values are
/// placeholders.
@tomReflector
@TomDbTable(
  datasource: 'irrelevant',
  table: 'irrelevant',
  primaryKeyFields: ['irrelevant'],
)
class TomPendingSignInRow {
  /// An empty row, for the mapper.
  TomPendingSignInRow();

  /// The record's id.
  @TomDbColumn(columnName: 'id')
  String id = '';

  /// The tenant, or `''`.
  @TomDbColumn(columnName: 'tenant')
  String tenant = '';

  /// The account.
  @TomDbColumn(columnName: 'username')
  String username = '';

  /// [TomPendingStep.name].
  @TomDbColumn(columnName: 'step')
  String step = '';

  /// The attempts spent.
  @TomDbColumn(columnName: 'attempts')
  int attempts = 0;

  /// The compare-and-swap version.
  @TomDbColumn(columnName: 'version')
  int version = 0;

  /// The details, a JSON object.
  @TomDbColumn(columnName: 'data')
  String data = '{}';

  /// When it began, as the stored text.
  @TomDbColumn(columnName: 'created_at')
  String createdAt = '';

  /// When it lapses, as the stored text.
  @TomDbColumn(columnName: 'expires_at')
  String expiresAt = '';
}
