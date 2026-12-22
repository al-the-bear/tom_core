/// The shared [Tom2FAAttemptStore]: the interim two-factor tokens already
/// answered, in a table every node reads, so a token answered on one node is
/// refused on every other and a chain admits its attempts once across the
/// cluster.
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../datasources/datasource_initialization.dart';
import '../datasources/framework_table.dart';
import '../datasources/sql_instant.dart';
import 'two_factor_attempts.dart';

/// The default name of the attempt table.
const String defaultTwoFactorAttemptTable = 'tom_two_factor_attempt';

/// The attempt table, named [table]: one row per answered interim token, keyed
/// by its fingerprint ([tom2FATokenFingerprint], a SHA-256 — never the token),
/// until its challenge lapses. A system table, as the device-key challenges
/// are.
TomFrameworkTable twoFactorAttemptTable(String table) => TomFrameworkTable(
  name: table,
  origin: 'twoFactorAttemptTable',
  kind: TomTableKind.system,
  columns: const [
    TomFrameworkColumn('fingerprint', 'VARCHAR(64)'),
    TomFrameworkColumn('not_after', 'DATETIME(6)'),
  ],
  primaryKey: const ['fingerprint'],
  keys: const [
    TomFrameworkKey('not_after', ['not_after']),
  ],
);

/// A [Tom2FAAttemptStore] over a shared data source.
///
/// [spend] is one insert whose primary key is the token's fingerprint: of two
/// presentations of one token, on one node or on two, one inserts the row and
/// the other's conflict is read as `false`. A row whose challenge lapsed is
/// taken over by one conditional update, so a lapsed record never refuses —
/// as the memory store prunes it — and two takers cannot both win it.
class TomSqlTwoFactorAttemptStore implements Tom2FAAttemptStore {
  /// A store in [table] of [datasource], creating the table on first use
  /// unless [createSchema] is false.
  TomSqlTwoFactorAttemptStore(
    TomDataSource datasource, {
    this.table = defaultTwoFactorAttemptTable,
    this.createSchema = true,
  }) : datasource = TomFrameworkTable.systemOf(datasource);

  /// The data source the attempts live in.
  final TomDataSource datasource;

  /// The attempt table's name.
  final String table;

  /// Whether the store creates its table on first use.
  final bool createSchema;

  final TomSchemaProvisioning _schema = TomSchemaProvisioning();
  late final TomFrameworkTable _rows = twoFactorAttemptTable(table);
  int _writes = 0;

  static const Map<String, String> _columns = {
    'fingerprint': ':fingerprint',
    'not_after': ':notAfter',
  };

  /// Creates the table when [createSchema] asks for it; once per store.
  Future<void> ensureSchema() => _schema.ensure(() async {
    if (createSchema) await _rows.create(datasource);
  });

  @override
  Future<bool> spend(Tom2FAAttempt attempt) async {
    await ensureSchema();
    await _sweepNow();
    final row = {
      'fingerprint': attempt.fingerprint,
      'notAfter': sqlInstant(attempt.notAfter),
    };
    final inserted = await datasource.executeCommand(
      _rows.insertRow(datasource.sqlDialect, _columns, ignoreConflict: true),
      row,
    );
    if (inserted != BigInt.zero) return true;
    // Answered before: only a record whose challenge lapsed is taken over.
    final taken = await datasource.executeCommand(
      'UPDATE $table SET not_after = :notAfter '
      'WHERE fingerprint = :fingerprint AND not_after <= :now',
      {...row, 'now': sqlInstant(tomNow())},
    );
    return taken != BigInt.zero;
  }

  /// Deletes the records whose challenge lapsed; answers how many.
  Future<int> expire() async {
    await ensureSchema();
    return (await datasource.executeCommand(
      'DELETE FROM $table WHERE not_after <= :now',
      {'now': sqlInstant(tomNow())},
    )).toInt();
  }

  /// Every hundredth answer sweeps the lapsed records.
  Future<void> _sweepNow() async {
    if (++_writes % 100 != 0) return;
    try {
      await expire();
    } on TomException catch (e) {
      // A lapsed record bounds nothing; the next sweep retries.
      tomLog.warn('Sweeping the two-factor attempts failed: $e');
    }
  }

  /// Deletes every row. Test-support.
  Future<void> deleteAll() async {
    await ensureSchema();
    await datasource.executeCommand('DELETE FROM $table');
  }
}
