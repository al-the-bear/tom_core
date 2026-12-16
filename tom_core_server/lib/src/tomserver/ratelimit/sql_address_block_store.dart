/// The shared address block store: the block records in a table every node
/// reads, so a block taken on one node holds on all of them and a restart lifts
/// none.
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../datasources/datasource_initialization.dart';
import '../datasources/framework_table.dart';
import '../datasources/sql_instant.dart';
import '../object_persistence/persistence_annotations.dart';
import 'address_blocks.dart';

/// The default name of the block table.
const String defaultAddressBlockTable = 'tom_rate_limit_block';

/// The block table, named [table]: one row per address, its canonical text
/// the key. A system table — a blocked address is blocked for every tenant.
TomFrameworkTable addressBlockTable(String table) => TomFrameworkTable(
  name: table,
  origin: 'addressBlockTable',
  kind: TomTableKind.system,
  columns: const [
    TomFrameworkColumn('address', 'VARCHAR(64)'),
    TomFrameworkColumn('block_count', 'INT'),
    TomFrameworkColumn('blocked_until', 'DATETIME(6)'),
    TomFrameworkColumn('blocked_at', 'DATETIME(6)'),
    TomFrameworkColumn('rule', 'VARCHAR(64)', nullable: true),
  ],
  primaryKey: const ['address'],
  keys: const [
    TomFrameworkKey('blocked_at', ['blocked_at']),
  ],
);

/// A [TomAddressBlockStore] over a shared data source.
class TomSqlAddressBlockStore implements TomAddressBlockStore {
  /// A store keeping the blocks in [table] of [datasource], creating the
  /// table on first use unless [createSchema] is false.
  TomSqlAddressBlockStore(
    TomDataSource datasource, {
    this.table = defaultAddressBlockTable,
    this.createSchema = true,
  }) : datasource = TomFrameworkTable.systemOf(datasource);

  /// The data source the blocks live in.
  final TomDataSource datasource;

  /// The block table's name.
  final String table;

  /// Whether the store creates its table on first use.
  final bool createSchema;

  final TomSchemaProvisioning _schema = TomSchemaProvisioning();
  late final TomFrameworkTable _rows = addressBlockTable(table);

  static const Map<String, String> _writeColumns = {
    'address': ':address',
    'block_count': ':count',
    'blocked_until': ':until',
    'blocked_at': ':blockedAt',
    'rule': ':rule',
  };

  /// Creates the table when [createSchema] asks for it; once per store.
  Future<void> ensureSchema() => _schema.ensure(() async {
    if (createSchema) await _rows.create(datasource);
  });

  @override
  Future<TomAddressBlock?> find(String address) async {
    await ensureSchema();
    final rows = await datasource.executeQuery<TomAddressBlockRow>(
      'SELECT ${_rows.columnList} FROM $table WHERE address = :address',
      {'address': address},
    );
    return rows.isEmpty ? null : _blockOf(rows.first);
  }

  @override
  Future<void> put(TomAddressBlock block) async {
    await ensureSchema();
    await _rows.replaceRow(datasource, _writeColumns, {
      'address': block.address,
      'count': block.count,
      'until': sqlInstant(block.until),
      'blockedAt': sqlInstant(block.blockedAt),
      'rule': block.rule,
    });
  }

  @override
  Future<bool> remove(String address) async {
    await ensureSchema();
    // Read before the delete rather than trusting its count: what a database
    // reports for a delete differs, and the read is what the answer means.
    if (await find(address) == null) return false;
    await datasource.executeCommand(
      'DELETE FROM $table WHERE address = :address',
      {'address': address},
    );
    return true;
  }

  @override
  Future<List<TomAddressBlock>> all() async {
    await ensureSchema();
    final rows = await datasource.executeQuery<TomAddressBlockRow>(
      'SELECT ${_rows.columnList} FROM $table ORDER BY blocked_at DESC',
    );
    return rows.map(_blockOf).toList(growable: false);
  }

  @override
  Future<int> expire({
    required DateTime endedBefore,
    required DateTime blockedBefore,
  }) async {
    await ensureSchema();
    return (await datasource.executeCommand(
      'DELETE FROM $table WHERE blocked_until <= :ended '
      'AND blocked_at < :blocked',
      {'ended': sqlInstant(endedBefore), 'blocked': sqlInstant(blockedBefore)},
    )).toInt();
  }

  /// Deletes every record. Test-support.
  Future<void> deleteAll() async {
    await ensureSchema();
    await datasource.executeCommand('DELETE FROM $table');
  }

  static TomAddressBlock _blockOf(TomAddressBlockRow row) => TomAddressBlock(
    address: row.address,
    count: row.blockCount,
    until: parseSqlInstant(row.blockedUntil),
    blockedAt: parseSqlInstant(row.blockedAt),
    rule: row.rule,
  );
}

/// One block row, as the data source maps it.
@tomReflector
@TomDbTable(
  datasource: "irrelevant",
  table: "irrelevant",
  primaryKeyFields: ["irrelevant"],
)
class TomAddressBlockRow {
  /// `address`.
  @TomDbColumn(columnName: "address")
  String address = "";

  /// `block_count`.
  @TomDbColumn(columnName: "block_count")
  int blockCount = 0;

  /// `blocked_until`.
  @TomDbColumn(columnName: "blocked_until")
  String blockedUntil = "";

  /// `blocked_at`.
  @TomDbColumn(columnName: "blocked_at")
  String blockedAt = "";

  /// `rule`.
  @TomDbColumn(columnName: "rule")
  String? rule;
}
