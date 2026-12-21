/// Cache epochs kept in a table every node can read.
library;

import 'dart:async';

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../datasources/datasource_initialization.dart';
import '../datasources/framework_table.dart';
import '../object_persistence/persistence_annotations.dart';
import '../transactions/transaction_manager.dart';
import 'cache_epoch_sql.dart';
import 'cache_epochs.dart';
import 'server_cache.dart';

/// [TomCacheEpochs] over a database every node already has.
///
/// [raise] adds one to the epoch's row in the caller's transaction — on the
/// transaction's own connection, also for a tenant whose business writes go
/// to a schema of the same server ([TomFrameworkTable.transactionTarget]) —
/// so it commits with the change it stands for and a rollback leaves it as it
/// was. Every [pollInterval] each node reads the epochs of all the namespaces
/// it uses with one query and drops the entries a raised epoch retired.
///
/// The [stalenessBound] is the poll interval: a value retired by a raise
/// committed on any node — this one included — is dropped here within
/// [pollInterval] plus one query. A raise made outside a transaction is known
/// on this node at once; one made inside is known at the next read, which a
/// caller that must see its own raise at once makes with [refresh] after the
/// transaction.
///
/// On one node the store works as on many: the node reads its own table. A
/// read that fails is logged and tried again at the next interval; meanwhile
/// [age] grows, which [tomCacheEpochAgeMetric] reports.
class TomSqlCacheEpochs extends TomCacheEpochs {
  /// Epochs kept in [table] of [datasource].
  ///
  /// With [createSchema] left `true` the table is created on first use; set
  /// it `false` when the migration module owns the schema.
  TomSqlCacheEpochs(
    TomDataSource datasource, {
    this.table = defaultCacheEpochTable,
    this.pollInterval = const Duration(seconds: 2),
    this.createSchema = true,
  }) : datasource = TomFrameworkTable.systemOf(datasource);

  /// Epochs kept in [table] of the registered data source named
  /// [datasourceName].
  ///
  /// Throws a [TomCacheException] keyed `cache.epoch.unknown_datasource` when
  /// no such data source is registered — a configuration error far better
  /// caught at start-up.
  factory TomSqlCacheEpochs.named(
    String datasourceName, {
    String table = defaultCacheEpochTable,
    Duration pollInterval = const Duration(seconds: 2),
    bool createSchema = true,
  }) {
    final info = TomDataSourceInfo.getBaseDataSourceInfo(datasourceName);
    if (info == null) {
      throw TomCacheException(
        'cache.epoch.unknown_datasource',
        'The cache epochs refer to a data source that is not registered.',
        parameters: {'datasource': datasourceName},
      );
    }
    return TomSqlCacheEpochs(
      info.datasource,
      table: table,
      pollInterval: pollInterval,
      createSchema: createSchema,
    );
  }

  /// The data source the table lives in.
  final TomDataSource datasource;

  /// The epoch table.
  final String table;

  /// How often the epochs are read; also the [stalenessBound].
  final Duration pollInterval;

  /// Whether to create the table on first use.
  final bool createSchema;

  late final TomFrameworkTable _rows = cacheEpochTable(table);
  final TomSchemaProvisioning _schema = TomSchemaProvisioning();
  Timer? _timer;
  bool _reading = false;

  @override
  Duration get stalenessBound => pollInterval;

  /// Whether the store is reading the epochs periodically.
  bool get isRunning => _timer != null;

  /// Creates the table if it does not exist. Idempotent.
  ///
  /// Never inside the caller's transaction: on MariaDB a `CREATE TABLE`
  /// commits the transaction its connection holds, so the first raise made in
  /// a transaction would otherwise commit the caller's work.
  Future<void> ensureSchema() => _schema.ensure(
    () => TomTransactionManager.runInTransactionScope(() async {
      if (createSchema) await _rows.create(datasource);
    }),
  );

  @override
  Future<int> raise(String namespace, String key) async {
    checkNames(namespace, key);
    await ensureSchema();
    final target = TomFrameworkTable.transactionTarget(datasource, table);
    final where = {'namespace': namespace, 'key': key};
    await target.datasource.executeCommand(
      target.datasource.sqlDialect.incrementCounter(
        target.table,
        const {'namespace': ':namespace', 'epoch_key': ':key'},
        'epoch',
        conflictKey: _rows.primaryKey,
      ),
      where,
    );
    // Read back on the same connection: in a transaction the row is locked
    // by this raise until it ends, so the value read is the one it made.
    final rows = await target.datasource.executeQuery<TomCacheEpochRow>(
      'SELECT ${_rows.columnList} FROM ${target.table} '
      'WHERE namespace = :namespace AND epoch_key = :key',
      where,
    );
    if (rows.isEmpty) {
      throw TomCacheException(
        'cache.epoch.raise_unreported',
        'The raised cache epoch could not be read back.',
        parameters: {'table': table, 'namespace': namespace, 'key': key},
      );
    }
    final epoch = rows.single.epoch;
    final transaction = TomTransactionManager.getCurrentTransaction();
    if (transaction == null || !transaction.isRunning) {
      learn({
        namespace: {key: epoch},
      });
    }
    return epoch;
  }

  @override
  Future<void> start() async {
    await ensureSchema();
    await refresh();
    _timer?.cancel();
    // In the root zone, so the request or start-up flow that happens to
    // install the store does not end up owning process-lifetime work.
    _timer = Zone.root.createPeriodicTimer(pollInterval, (_) => _poll());
  }

  Future<void> _poll() async {
    try {
      await refresh();
    } catch (error) {
      tomLog.warn(
        'TomSqlCacheEpochs: reading $table failed, retrying at the next '
        'poll: $error',
      );
    }
  }

  /// Reads the epochs of every namespace in use with one query and drops the
  /// entries a raised epoch retired.
  ///
  /// Runs on the timer; callable directly, which is what a node does after its
  /// own transaction and what a test does. A read still running when the next
  /// is due is not overlapped. Outside the caller's transaction, so it reads
  /// what is committed.
  @override
  Future<void> refresh() async {
    if (_reading) return;
    _reading = true;
    try {
      final used = namespaces.toList()..sort();
      if (used.isEmpty) {
        recordRead(const {});
        return;
      }
      await ensureSchema();
      final rows = await TomTransactionManager.runInTransactionScope(
        () => datasource.executeQuery<TomCacheEpochRow>(
          'SELECT ${_rows.columnList} FROM $table WHERE namespace IN '
          '(${[for (var i = 0; i < used.length; i++) ':n$i'].join(', ')})',
          {for (var i = 0; i < used.length; i++) 'n$i': used[i]},
        ),
      );
      final read = <String, Map<String, int>>{};
      for (final row in rows) {
        read.putIfAbsent(row.namespace, () => {})[row.epochKey] = row.epoch;
      }
      recordRead(read);
    } finally {
      _reading = false;
    }
  }

  @override
  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
  }
}

/// One row of the cache-epoch table, as the store reads it.
@tomReflector
@TomDbTable(
  datasource: "irrelevant",
  table: "irrelevant",
  primaryKeyFields: ["irrelevant"],
)
class TomCacheEpochRow {
  /// The kind of cached data the epoch covers.
  @TomDbColumn(columnName: "namespace")
  String namespace = "";

  /// The part of it the epoch covers.
  @TomDbColumn(columnName: "epoch_key")
  String epochKey = "";

  /// The epoch.
  @TomDbColumn(columnName: "epoch")
  int epoch = 0;
}
