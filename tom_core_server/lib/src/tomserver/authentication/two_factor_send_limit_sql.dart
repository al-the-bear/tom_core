/// The shared [Tom2FASendLimiter]: the run of second-factor codes sent to each
/// destination, in a table every node reads, so the pace holds across a
/// cluster instead of once per node.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../datasources/datasource_initialization.dart';
import '../datasources/framework_table.dart';
import '../datasources/sql_instant.dart';
import '../object_persistence/persistence_annotations.dart';
import 'two_factor_send_limit.dart';

/// The default name of the send table.
const String defaultTwoFactorSendTable = 'tom_two_factor_send';

/// The send table, named [table]: one row per run of codes sent to a
/// destination over a channel, keyed by a SHA-256 of channel and destination —
/// never the phone number or address itself — with the run's length, its last
/// send, when the run lapses, and a revision every write raises. A system
/// table.
TomFrameworkTable twoFactorSendTable(String table) => TomFrameworkTable(
  name: table,
  origin: 'twoFactorSendTable',
  kind: TomTableKind.system,
  columns: const [
    TomFrameworkColumn('run_key', 'VARCHAR(64)'),
    TomFrameworkColumn('sends', 'INT'),
    TomFrameworkColumn('last_sent', 'DATETIME(6)'),
    TomFrameworkColumn('not_after', 'DATETIME(6)'),
    TomFrameworkColumn('revision', 'BIGINT'),
  ],
  primaryKey: const ['run_key'],
  keys: const [
    TomFrameworkKey('not_after', ['not_after']),
  ],
);

/// A [Tom2FASendLimiter] over a shared data source.
///
/// The next send a run allows grows with the run's length
/// ([Tom2FASend.intervalAfter]), so [claim] reads the run, decides in Dart,
/// and records the send with one conditional statement: an insert a row of
/// the run refuses when there is none, else an update that names the revision
/// it read. Of two sends racing on one destination, on one node or on two, one
/// writes the row; the other reads the run again and is told to wait.
class TomSqlTwoFactorSendLimiter implements Tom2FASendLimiter {
  /// A limiter in [table] of [datasource], creating the table on first use
  /// unless [createSchema] is false; [clock] answers the time (the framework's
  /// clock by default).
  TomSqlTwoFactorSendLimiter(
    TomDataSource datasource, {
    this.table = defaultTwoFactorSendTable,
    this.createSchema = true,
    DateTime Function()? clock,
  }) : datasource = TomFrameworkTable.systemOf(datasource),
       _clock = clock ?? tomNow;

  /// The data source the runs live in.
  final TomDataSource datasource;

  /// The send table's name.
  final String table;

  /// Whether the limiter creates its table on first use.
  final bool createSchema;

  final DateTime Function() _clock;
  final TomSchemaProvisioning _schema = TomSchemaProvisioning();
  late final TomFrameworkTable _rows = twoFactorSendTable(table);
  int _writes = 0;

  /// How often a claim reads the run again after losing a race before it
  /// answers with the run's wait.
  static const int _attempts = 5;

  static const Map<String, String> _columns = {
    'run_key': ':key',
    'sends': ':sends',
    'last_sent': ':lastSent',
    'not_after': ':notAfter',
    'revision': ':revision',
  };

  /// Creates the table when [createSchema] asks for it; once per limiter.
  Future<void> ensureSchema() => _schema.ensure(() async {
    if (createSchema) await _rows.create(datasource);
  });

  @override
  Future<Duration?> claim(Tom2FASend send) async {
    await ensureSchema();
    await _sweepNow();
    final key = runKeyOf(send.channel, send.destination);
    for (var attempt = 0; attempt < _attempts; attempt++) {
      final now = _clock().toUtc();
      final notAfter = sqlInstant(now.add(send.lapse));
      final run = await _read(key);
      if (run == null) {
        final inserted = await datasource.executeCommand(
          _rows.insertRow(
            datasource.sqlDialect,
            _columns,
            ignoreConflict: true,
          ),
          {
            'key': key,
            'sends': 1,
            'lastSent': sqlInstant(now),
            'notAfter': notAfter,
            'revision': 1,
          },
        );
        if (inserted != BigInt.zero) return null;
        continue;
      }
      final lapsed = !now.isBefore(run.notAfter);
      if (!lapsed) {
        final allowedAt = run.lastSent.add(send.intervalAfter(run.sends));
        if (now.isBefore(allowedAt)) return allowedAt.difference(now);
      }
      final written = await datasource.executeCommand(
        'UPDATE $table SET sends = :sends, last_sent = :lastSent, '
        'not_after = :notAfter, revision = :next '
        'WHERE run_key = :key AND revision = :revision',
        {
          'key': key,
          'sends': lapsed ? 1 : run.sends + 1,
          'lastSent': sqlInstant(now),
          'notAfter': notAfter,
          'revision': run.revision,
          'next': run.revision + 1,
        },
      );
      if (written != BigInt.zero) return null;
    }
    // Lost every race: another send to the destination was recorded just now,
    // so this one waits the run's next interval.
    final run = await _read(key);
    if (run == null) return send.baseInterval;
    final allowedAt = run.lastSent.add(send.intervalAfter(run.sends));
    final wait = allowedAt.difference(_clock().toUtc());
    return wait > Duration.zero ? wait : send.baseInterval;
  }

  @override
  Future<void> reset(String channel, String destination) async {
    await ensureSchema();
    await datasource.executeCommand('DELETE FROM $table WHERE run_key = :key', {
      'key': runKeyOf(channel, destination),
    });
  }

  /// The key of the run of [destination] over [channel]: a SHA-256 of both,
  /// the destination trimmed and in lower case, as the memory limiter keys it.
  static String runKeyOf(String channel, String destination) => sha256
      .convert(utf8.encode('$channel\u0000${destination.trim().toLowerCase()}'))
      .toString();

  Future<_Run?> _read(String key) async {
    final rows = await datasource.executeQuery<TomTwoFactorSendRow>(
      'SELECT sends, last_sent, not_after, revision FROM $table '
      'WHERE run_key = :key',
      {'key': key},
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    return _Run(
      row.sends,
      parseSqlInstant(row.lastSent),
      parseSqlInstant(row.notAfter),
      row.revision,
    );
  }

  /// Deletes the runs that lapsed; answers how many.
  Future<int> expire() async {
    await ensureSchema();
    return (await datasource.executeCommand(
      'DELETE FROM $table WHERE not_after <= :now',
      {'now': sqlInstant(_clock())},
    )).toInt();
  }

  /// Every hundredth claim sweeps the lapsed runs.
  Future<void> _sweepNow() async {
    if (++_writes % 100 != 0) return;
    try {
      await expire();
    } on TomException catch (e) {
      // A lapsed run allows the next send anyway; the next sweep retries.
      tomLog.warn('Sweeping the two-factor sends failed: $e');
    }
  }

  /// Deletes every row. Test-support.
  Future<void> deleteAll() async {
    await ensureSchema();
    await datasource.executeCommand('DELETE FROM $table');
  }
}

class _Run {
  _Run(this.sends, this.lastSent, this.notAfter, this.revision);

  final int sends;
  final DateTime lastSent;
  final DateTime notAfter;
  final int revision;
}

/// One run row, as the data source maps it.
@tomReflector
@TomDbTable(
  datasource: "irrelevant",
  table: "irrelevant",
  primaryKeyFields: ["irrelevant"],
)
class TomTwoFactorSendRow {
  /// `sends`.
  @TomDbColumn(columnName: "sends")
  int sends = 0;

  /// `last_sent`.
  @TomDbColumn(columnName: "last_sent")
  String lastSent = "";

  /// `not_after`.
  @TomDbColumn(columnName: "not_after")
  String notAfter = "";

  /// `revision`.
  @TomDbColumn(columnName: "revision")
  int revision = 0;
}
