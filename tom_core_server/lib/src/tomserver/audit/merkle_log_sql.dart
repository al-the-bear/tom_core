/// The shared Merkle log store: the leaves of every log in the system table
/// `tom_merkle_leaf`, so every node appends to and proves from one log.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../datasources/datasource_initialization.dart';
import '../datasources/framework_table.dart';
import '../datasources/sql_instant.dart';
import '../object_persistence/persistence_annotations.dart';
import 'audit_sink.dart';
import 'merkle_log.dart';

/// The default name of the leaf table.
const String defaultMerkleLeafTable = 'tom_merkle_leaf';

/// The leaf table, named [table]: one row per leaf of each log — its index,
/// its hash (hex), its lookup key and its data (base64). The primary key
/// `(log_id, leaf_index)` is what lets two nodes race for one position and
/// exactly one win. A system table: a log is the deployment's.
TomFrameworkTable merkleLeafTable(String table) => TomFrameworkTable(
  name: table,
  origin: 'merkleLeafTable',
  kind: TomTableKind.system,
  columns: const [
    TomFrameworkColumn('log_id', 'VARCHAR(64)'),
    TomFrameworkColumn('leaf_index', 'BIGINT'),
    TomFrameworkColumn('leaf_hash', 'VARCHAR(64)'),
    TomFrameworkColumn('leaf_key', 'VARCHAR(191)', nullable: true),
    TomFrameworkColumn('leaf_data', 'LONGTEXT'),
    TomFrameworkColumn('created_at', 'DATETIME(6)'),
  ],
  primaryKey: const ['log_id', 'leaf_index'],
  keys: const [
    TomFrameworkKey('key', ['log_id', 'leaf_key']),
  ],
);

/// A [TomMerkleLogStore] for the log [logId] over a shared data source.
class TomSqlMerkleLogStore implements TomMerkleLogStore {
  /// The store of [logId] in [table] of [datasource], creating the table on
  /// first use unless [createSchema] is false.
  TomSqlMerkleLogStore(
    TomDataSource datasource, {
    required this.logId,
    this.table = defaultMerkleLeafTable,
    this.createSchema = true,
  }) : datasource = TomFrameworkTable.systemOf(datasource);

  /// The data source the leaves live in.
  final TomDataSource datasource;

  /// The log whose leaves this store holds.
  final String logId;

  /// The leaf table's name.
  final String table;

  /// Whether the store creates its table on first use.
  final bool createSchema;

  final TomSchemaProvisioning _schema = TomSchemaProvisioning();
  late final TomFrameworkTable _rows = merkleLeafTable(table);

  static const Map<String, String> _columns = {
    'log_id': ':logId',
    'leaf_index': ':leafIndex',
    'leaf_hash': ':leafHash',
    'leaf_key': ':leafKey',
    'leaf_data': ':leafData',
    'created_at': ':createdAt',
  };

  /// Creates the table when [createSchema] asks for it; once per store.
  Future<void> ensureSchema() => _schema.ensure(() async {
    if (createSchema) await _rows.create(datasource);
  });

  @override
  Future<List<Uint8List>> leafHashes({int from = 0}) async {
    await ensureSchema();
    final rows = await datasource.executeQuery<TomMerkleLeafHashRow>(
      'SELECT leaf_index, leaf_hash FROM $table '
      'WHERE log_id = :logId AND leaf_index >= :from ORDER BY leaf_index',
      {'logId': logId, 'from': from},
    );
    final hashes = <Uint8List>[];
    for (final row in rows) {
      if (row.leafIndex != from + hashes.length) {
        throw TomAuditException(
          'audit.merkle.gap',
          'Merkle log $logId has no leaf ${from + hashes.length} in $table.',
        );
      }
      hashes.add(_unhex(row.leafHash));
    }
    return hashes;
  }

  @override
  Future<bool> append(TomMerkleLeaf leaf) async {
    await ensureSchema();
    if (leaf.index > 0) {
      final before = await datasource.executeQuery<TomMerkleLeafHashRow>(
        'SELECT leaf_index, leaf_hash FROM $table '
        'WHERE log_id = :logId AND leaf_index = :index',
        {'logId': logId, 'index': leaf.index - 1},
      );
      if (before.isEmpty) return false;
    }
    final written = await datasource.executeCommand(
      _rows.insertRow(datasource.sqlDialect, _columns, ignoreConflict: true),
      {
        'logId': logId,
        'leafIndex': leaf.index,
        'leafHash': _hex(leaf.hash),
        'leafKey': leaf.key,
        'leafData': base64.encode(leaf.data),
        'createdAt': sqlInstant(tomNow()),
      },
    );
    return written != BigInt.zero;
  }

  @override
  Future<TomMerkleLeaf?> leaf(int index) async {
    await ensureSchema();
    final rows = await datasource.executeQuery<TomMerkleLeafRow>(
      'SELECT leaf_index, leaf_key, leaf_data FROM $table '
      'WHERE log_id = :logId AND leaf_index = :index',
      {'logId': logId, 'index': index},
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    return TomMerkleLeaf(
      index: row.leafIndex,
      data: base64.decode(row.leafData),
      key: row.leafKey,
    );
  }

  @override
  Future<int?> indexOfKey(String key) async {
    await ensureSchema();
    final rows = await datasource.executeQuery<TomMerkleLeafHashRow>(
      'SELECT leaf_index, leaf_hash FROM $table '
      'WHERE log_id = :logId AND leaf_key = :key ORDER BY leaf_index',
      {'logId': logId, 'key': key},
    );
    return rows.isEmpty ? null : rows.first.leafIndex;
  }

  /// Deletes every leaf of [logId]. Test support.
  Future<void> deleteAll() async {
    await ensureSchema();
    await datasource.executeCommand(
      'DELETE FROM $table WHERE log_id = :logId',
      {'logId': logId},
    );
  }

  static String _hex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static Uint8List _unhex(String hex) => Uint8List.fromList([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}

/// A leaf's position and hash, as the data source maps them.
@tomReflector
@TomDbTable(
  datasource: "irrelevant",
  table: "irrelevant",
  primaryKeyFields: ["irrelevant"],
)
class TomMerkleLeafHashRow {
  /// `leaf_index`.
  @TomDbColumn(columnName: "leaf_index")
  int leafIndex = 0;

  /// `leaf_hash`, hex.
  @TomDbColumn(columnName: "leaf_hash")
  String leafHash = "";
}

/// A leaf's position, key and data, as the data source maps them.
@tomReflector
@TomDbTable(
  datasource: "irrelevant",
  table: "irrelevant",
  primaryKeyFields: ["irrelevant"],
)
class TomMerkleLeafRow {
  /// `leaf_index`.
  @TomDbColumn(columnName: "leaf_index")
  int leafIndex = 0;

  /// `leaf_key`.
  @TomDbColumn(columnName: "leaf_key")
  String? leafKey;

  /// `leaf_data`, base64.
  @TomDbColumn(columnName: "leaf_data")
  String leafData = "";
}
