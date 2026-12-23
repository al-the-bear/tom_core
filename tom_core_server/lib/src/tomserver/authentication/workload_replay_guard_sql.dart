/// The shared [TomWorkloadReplayGuard]: the single-use workload identity
/// proofs already accepted, in a table every node reads, so an AWS signed
/// request one node accepted is refused by every other within its window.
library;

import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../datasources/datasource_initialization.dart';
import '../datasources/framework_table.dart';
import '../datasources/sql_instant.dart';

/// The default name of the spent-proof table.
const String defaultWorkloadProofTable = 'tom_workload_proof';

/// The spent-proof table, named [table]: one row per accepted single-use
/// proof, keyed by the id its verifier claims it under (`aws:<signature>` for
/// a signed `sts:GetCallerIdentity` request), until the proof can no longer
/// verify. A system table: a workload identity is the deployment's.
TomFrameworkTable workloadProofTable(String table) => TomFrameworkTable(
  name: table,
  origin: 'workloadProofTable',
  kind: TomTableKind.system,
  columns: const [
    TomFrameworkColumn('proof_id', 'VARCHAR(191)'),
    TomFrameworkColumn('not_after', 'DATETIME(6)'),
  ],
  primaryKey: const ['proof_id'],
  keys: const [
    TomFrameworkKey('not_after', ['not_after']),
  ],
);

/// Resolves the replay guard a workload identity verifier is built with.
abstract final class TomWorkloadReplayGuards {
  /// The process-wide guard [resolve] falls back to.
  static final TomMemoryWorkloadReplayGuard shared =
      TomMemoryWorkloadReplayGuard();

  /// The installed guard (`TomBean.withType<TomWorkloadReplayGuard>(...)`,
  /// as `TomSqlAuthenticationStores.install` does), or [shared]. Never
  /// `null`: pass it as `replayGuard` of `TomAwsCallerIdentityVerifier`.
  static TomWorkloadReplayGuard resolve() {
    final installed = TomBean.getBeanByType(TomWorkloadReplayGuard);
    return installed is TomWorkloadReplayGuard ? installed : shared;
  }
}

/// A [TomWorkloadReplayGuard] over a shared data source.
///
/// [claim] is one insert whose primary key is the proof id: of two
/// presentations of one proof, on one node or on two, one inserts the row and
/// the other's conflict is read as `false`. A row past its `not_after` is
/// taken over by one conditional update, so a lapsed record never refuses —
/// as the memory guard prunes it — and two takers cannot both win it.
class TomSqlWorkloadReplayGuard implements TomWorkloadReplayGuard {
  /// A guard in [table] of [datasource], creating the table on first use
  /// unless [createSchema] is false; [clock] answers the time (the
  /// framework's clock by default).
  TomSqlWorkloadReplayGuard(
    TomDataSource datasource, {
    this.table = defaultWorkloadProofTable,
    this.createSchema = true,
    DateTime Function()? clock,
  }) : datasource = TomFrameworkTable.systemOf(datasource),
       _clock = clock ?? tomNow;

  /// The data source the spent proofs live in.
  final TomDataSource datasource;

  /// The spent-proof table's name.
  final String table;

  /// Whether the guard creates its table on first use.
  final bool createSchema;

  final DateTime Function() _clock;
  final TomSchemaProvisioning _schema = TomSchemaProvisioning();
  late final TomFrameworkTable _rows = workloadProofTable(table);
  int _writes = 0;

  static const Map<String, String> _columns = {
    'proof_id': ':proofId',
    'not_after': ':notAfter',
  };

  /// Creates the table when [createSchema] asks for it; once per guard.
  Future<void> ensureSchema() => _schema.ensure(() async {
    if (createSchema) await _rows.create(datasource);
  });

  @override
  Future<bool> claim(String proofId, DateTime notAfter) async {
    await ensureSchema();
    await _sweepNow();
    final row = {'proofId': proofId, 'notAfter': sqlInstant(notAfter)};
    final inserted = await datasource.executeCommand(
      _rows.insertRow(datasource.sqlDialect, _columns, ignoreConflict: true),
      row,
    );
    if (inserted != BigInt.zero) return true;
    // Accepted before: only a record that lapsed is taken over.
    final taken = await datasource.executeCommand(
      'UPDATE $table SET not_after = :notAfter '
      'WHERE proof_id = :proofId AND not_after <= :now',
      {...row, 'now': sqlInstant(_clock())},
    );
    return taken != BigInt.zero;
  }

  /// Deletes the records that lapsed; answers how many.
  Future<int> expire() async {
    await ensureSchema();
    return (await datasource.executeCommand(
      'DELETE FROM $table WHERE not_after <= :now',
      {'now': sqlInstant(_clock())},
    )).toInt();
  }

  /// Every hundredth claim sweeps the lapsed records.
  Future<void> _sweepNow() async {
    if (++_writes % 100 != 0) return;
    try {
      await expire();
    } on TomException catch (e) {
      // A lapsed record refuses nothing; the next sweep retries.
      tomLog.warn('Sweeping the spent workload proofs failed: $e');
    }
  }

  /// Deletes every row. Test-support.
  Future<void> deleteAll() async {
    await ensureSchema();
    await datasource.executeCommand('DELETE FROM $table');
  }
}
