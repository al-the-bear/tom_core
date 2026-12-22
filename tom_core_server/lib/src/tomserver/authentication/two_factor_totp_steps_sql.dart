/// The shared [TomTotpStepStore]: the TOTP time step each account last signed
/// in with, in a table every node reads, so a code used on one node is refused
/// on every other.
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../datasources/datasource_initialization.dart';
import '../datasources/framework_table.dart';
import '../datasources/sql_instant.dart';
import 'two_factor_totp_steps.dart';

/// The default name of the TOTP step table.
const String defaultTotpStepTable = 'tom_totp_step';

/// The TOTP step table, named [table]: one row per account (its qualified
/// principal id), holding the highest step it signed in with and when that
/// step leaves the verifier's window. A system table, as the device-key
/// challenges are: the accounts' keys are tenant-qualified.
TomFrameworkTable totpStepTable(String table) => TomFrameworkTable(
  name: table,
  origin: 'totpStepTable',
  kind: TomTableKind.system,
  columns: const [
    TomFrameworkColumn('account', 'VARCHAR(191)'),
    TomFrameworkColumn('step', 'BIGINT'),
    TomFrameworkColumn('not_after', 'DATETIME(6)'),
  ],
  primaryKey: const ['account'],
  keys: const [
    TomFrameworkKey('not_after', ['not_after']),
  ],
);

/// A [TomTotpStepStore] over a shared data source.
///
/// [claim] is two statements, each deciding on its own, so two requests
/// racing with one code cannot both win: an insert that a row of the account
/// refuses, then a conditional update that only a higher step — or any step
/// once the recorded one left the window — makes change a row. One row
/// written means the code is the first of its step.
class TomSqlTotpStepStore implements TomTotpStepStore {
  /// A store in [table] of [datasource], creating the table on first use
  /// unless [createSchema] is false.
  TomSqlTotpStepStore(
    TomDataSource datasource, {
    this.table = defaultTotpStepTable,
    this.createSchema = true,
  }) : datasource = TomFrameworkTable.systemOf(datasource);

  /// The data source the steps live in.
  final TomDataSource datasource;

  /// The step table's name.
  final String table;

  /// Whether the store creates its table on first use.
  final bool createSchema;

  final TomSchemaProvisioning _schema = TomSchemaProvisioning();
  late final TomFrameworkTable _rows = totpStepTable(table);
  int _writes = 0;

  static const Map<String, String> _columns = {
    'account': ':account',
    'step': ':step',
    'not_after': ':notAfter',
  };

  /// Creates the table when [createSchema] asks for it; once per store.
  Future<void> ensureSchema() => _schema.ensure(() async {
    if (createSchema) await _rows.create(datasource);
  });

  @override
  Future<bool> claim(String account, int step, DateTime notAfter) async {
    await ensureSchema();
    await _sweepNow();
    final row = {
      'account': account,
      'step': step,
      'notAfter': sqlInstant(notAfter),
    };
    final inserted = await datasource.executeCommand(
      _rows.insertRow(datasource.sqlDialect, _columns, ignoreConflict: true),
      row,
    );
    if (inserted != BigInt.zero) return true;
    // The account signed in before: only a higher step, or any step once the
    // recorded one left the window, moves the record.
    final moved = await datasource.executeCommand(
      'UPDATE $table SET step = :step, not_after = :notAfter '
      'WHERE account = :account AND (step < :step OR not_after <= :now)',
      {...row, 'now': sqlInstant(tomNow())},
    );
    return moved != BigInt.zero;
  }

  /// Deletes the records whose step left the window; answers how many.
  Future<int> expire() async {
    await ensureSchema();
    return (await datasource.executeCommand(
      'DELETE FROM $table WHERE not_after <= :now',
      {'now': sqlInstant(tomNow())},
    )).toInt();
  }

  /// Every hundredth claim sweeps the lapsed records.
  Future<void> _sweepNow() async {
    if (++_writes % 100 != 0) return;
    try {
      await expire();
    } on TomException catch (e) {
      // A lapsed record refuses nothing the window accepts; the next sweep
      // retries.
      tomLog.warn('Sweeping the TOTP steps failed: $e');
    }
  }

  /// Deletes every row. Test-support.
  Future<void> deleteAll() async {
    await ensureSchema();
    await datasource.executeCommand('DELETE FROM $table');
  }
}
