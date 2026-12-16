/// The shared [TomKeyChallengeStore]: the challenges and the nonces of signed
/// requests in a table every node reads, so a challenge issued by one node is
/// spent on another and a nonce seen by one is refused by all.
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../datasources/datasource_initialization.dart';
import '../datasources/framework_table.dart';
import '../datasources/sql_instant.dart';
import 'key_challenge_sign_in.dart';

/// The default name of the challenge table.
const String defaultKeyChallengeTable = 'tom_key_challenge';

/// The challenge table, named [table]: one row per issued challenge
/// (`kind` `challenge`) and per seen nonce (`nonce`), keyed by kind, key id
/// and value. A system table — a device key is the deployment's.
TomFrameworkTable keyChallengeTable(String table) => TomFrameworkTable(
  name: table,
  origin: 'keyChallengeTable',
  kind: TomTableKind.system,
  columns: const [
    TomFrameworkColumn('kind', 'VARCHAR(16)'),
    TomFrameworkColumn('key_id', 'VARCHAR(191)'),
    TomFrameworkColumn('token', 'VARCHAR(191)'),
    TomFrameworkColumn('not_after', 'DATETIME(6)'),
  ],
  primaryKey: const ['kind', 'key_id', 'token'],
  keys: const [
    TomFrameworkKey('not_after', ['not_after']),
  ],
);

/// A [TomKeyChallengeStore] over a shared data source.
class TomSqlKeyChallengeStore implements TomKeyChallengeStore {
  /// A store in [table] of [datasource], creating the table on first use
  /// unless [createSchema] is false.
  TomSqlKeyChallengeStore(
    TomDataSource datasource, {
    this.table = defaultKeyChallengeTable,
    this.createSchema = true,
  }) : datasource = TomFrameworkTable.systemOf(datasource);

  /// The data source the challenges live in.
  final TomDataSource datasource;

  /// The challenge table's name.
  final String table;

  /// Whether the store creates its table on first use.
  final bool createSchema;

  static const String _challenge = 'challenge';
  static const String _nonce = 'nonce';

  final TomSchemaProvisioning _schema = TomSchemaProvisioning();
  late final TomFrameworkTable _rows = keyChallengeTable(table);
  int _writes = 0;

  static const Map<String, String> _columns = {
    'kind': ':kind',
    'key_id': ':keyId',
    'token': ':token',
    'not_after': ':notAfter',
  };

  /// Creates the table when [createSchema] asks for it; once per store.
  Future<void> ensureSchema() => _schema.ensure(() async {
    if (createSchema) await _rows.create(datasource);
  });

  @override
  Future<void> issue(String challenge, String keyId, DateTime notAfter) async {
    await ensureSchema();
    await _sweepNow();
    await _rows.replaceRow(datasource, _columns, {
      'kind': _challenge,
      'keyId': keyId,
      'token': challenge,
      'notAfter': sqlInstant(notAfter),
    });
  }

  @override
  Future<bool> spend(String challenge, String keyId) async {
    await ensureSchema();
    // One statement: of two answers racing on one challenge, one deletes it.
    final deleted = await datasource.executeCommand(
      'DELETE FROM $table WHERE kind = :kind AND key_id = :keyId '
      'AND token = :token AND not_after > :now',
      {
        'kind': _challenge,
        'keyId': keyId,
        'token': challenge,
        'now': sqlInstant(tomNow()),
      },
    );
    return deleted != BigInt.zero;
  }

  @override
  Future<bool> claimNonce(String nonce, String keyId, DateTime notAfter) async {
    await ensureSchema();
    await _sweepNow();
    final row = {
      'kind': _nonce,
      'keyId': keyId,
      'token': nonce,
      'notAfter': sqlInstant(notAfter),
    };
    final inserted = await datasource.executeCommand(
      _rows.insertRow(datasource.sqlDialect, _columns, ignoreConflict: true),
      row,
    );
    if (inserted != BigInt.zero) return true;
    // Seen before: new again only once its window lapsed, by one conditional
    // statement, so two requests reusing a lapsed nonce cannot both win it.
    final renewed = await datasource.executeCommand(
      'UPDATE $table SET not_after = :notAfter WHERE kind = :kind '
      'AND key_id = :keyId AND token = :token AND not_after <= :now',
      {...row, 'now': sqlInstant(tomNow())},
    );
    return renewed != BigInt.zero;
  }

  /// Deletes the challenges and nonces that lapsed; answers how many.
  Future<int> expire() async {
    await ensureSchema();
    return (await datasource.executeCommand(
      'DELETE FROM $table WHERE not_after <= :now',
      {'now': sqlInstant(tomNow())},
    )).toInt();
  }

  /// Every hundredth write sweeps the lapsed rows.
  Future<void> _sweepNow() async {
    if (++_writes % 100 != 0) return;
    try {
      await expire();
    } on TomException catch (e) {
      // Lapsed rows are merely unread; the next sweep retries.
      tomLog.warn('Sweeping the key challenges failed: $e');
    }
  }

  /// Deletes every row. Test-support.
  Future<void> deleteAll() async {
    await ensureSchema();
    await datasource.executeCommand('DELETE FROM $table');
  }
}
