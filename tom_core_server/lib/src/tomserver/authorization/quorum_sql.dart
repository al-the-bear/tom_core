/// The shared quorum store: proposals and the approver set in the system table
/// `tom_quorum_proposal`, so a request held on one node is signed and run on
/// another, and a restart loses no proposal.
library;

import 'dart:convert';

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../datasources/datasource_initialization.dart';
import '../datasources/framework_table.dart';
import '../datasources/sql_instant.dart';
import '../object_persistence/persistence_annotations.dart';
import 'quorum_policy.dart';
import 'quorum_proposal.dart';

/// The default name of the proposal table.
const String defaultQuorumProposalTable = 'tom_quorum_proposal';

/// The proposal table, named [table]: one row per proposal — its status,
/// requester and expiry as columns, the whole proposal as JSON in `document`
/// — and one row of kind `approver_set` holding the approver set a quorum
/// recorded. A system table: the quorum is the deployment's.
TomFrameworkTable quorumProposalTable(String table) => TomFrameworkTable(
  name: table,
  origin: 'quorumProposalTable',
  kind: TomTableKind.system,
  columns: const [
    TomFrameworkColumn('id', 'VARCHAR(64)'),
    TomFrameworkColumn('kind', 'VARCHAR(16)'),
    TomFrameworkColumn('status', 'VARCHAR(16)'),
    TomFrameworkColumn('requester', 'VARCHAR(191)', nullable: true),
    TomFrameworkColumn('created_at', 'DATETIME(6)'),
    TomFrameworkColumn('expires_at', 'DATETIME(6)', nullable: true),
    TomFrameworkColumn('version', 'INT'),
    TomFrameworkColumn('document', 'LONGTEXT'),
  ],
  primaryKey: const ['id'],
  keys: const [
    TomFrameworkKey('status', ['status', 'expires_at']),
  ],
);

/// A [TomQuorumStore] over a shared data source.
class TomSqlQuorumStore implements TomQuorumStore {
  /// A store in [table] of [datasource], creating the table on first use
  /// unless [createSchema] is false.
  TomSqlQuorumStore(
    TomDataSource datasource, {
    this.table = defaultQuorumProposalTable,
    this.createSchema = true,
  }) : datasource = TomFrameworkTable.systemOf(datasource);

  /// The id of the row holding the approver set.
  static const String approverSetId = 'approver-set';

  /// The data source the proposals live in.
  final TomDataSource datasource;

  /// The proposal table's name.
  final String table;

  /// Whether the store creates its table on first use.
  final bool createSchema;

  final TomSchemaProvisioning _schema = TomSchemaProvisioning();
  late final TomFrameworkTable _rows = quorumProposalTable(table);

  static const Map<String, String> _columns = {
    'id': ':id',
    'kind': ':kind',
    'status': ':status',
    'requester': ':requester',
    'created_at': ':createdAt',
    'expires_at': ':expiresAt',
    'version': ':version',
    'document': ':document',
  };

  /// Creates the table when [createSchema] asks for it; once per store.
  Future<void> ensureSchema() => _schema.ensure(() async {
    if (createSchema) await _rows.create(datasource);
  });

  Map<String, Object?> _row(TomQuorumProposal p) => {
    'id': p.id,
    'kind': p.kind.name,
    'status': p.status.name,
    'requester': p.requester,
    'createdAt': sqlInstant(p.createdAt),
    'expiresAt': sqlInstant(p.expiresAt),
    'version': p.version,
    'document': jsonEncode(p.toJson()),
  };

  @override
  Future<void> insert(TomQuorumProposal proposal) async {
    await ensureSchema();
    await datasource.executeCommand(
      _rows.insertRow(datasource.sqlDialect, _columns),
      _row(proposal),
    );
  }

  @override
  Future<TomQuorumProposal?> find(String id) async {
    await ensureSchema();
    final rows = await datasource.executeQuery<TomQuorumProposalRow>(
      "SELECT id, document FROM $table WHERE id = :id AND kind <> "
      "'approver_set'",
      {'id': id},
    );
    return rows.isEmpty ? null : _proposalOf(rows.first);
  }

  @override
  Future<List<TomQuorumProposal>> list({TomQuorumStatus? status}) async {
    await ensureSchema();
    final rows = await datasource.executeQuery<TomQuorumProposalRow>(
      "SELECT id, document FROM $table WHERE kind <> 'approver_set'"
      "${status == null ? '' : ' AND status = :status'} "
      'ORDER BY created_at DESC',
      {if (status != null) 'status': status.name},
    );
    return rows.map(_proposalOf).toList(growable: false);
  }

  @override
  Future<bool> replace(TomQuorumProposal proposal, int expectedVersion) async {
    await ensureSchema();
    final written = await datasource.executeCommand(
      'UPDATE $table SET status = :status, version = :version, '
      'document = :document WHERE id = :id AND version = :expected',
      {
        'id': proposal.id,
        'status': proposal.status.name,
        'version': proposal.version,
        'document': jsonEncode(proposal.toJson()),
        'expected': expectedVersion,
      },
    );
    return written != BigInt.zero;
  }

  @override
  Future<TomQuorumApproverSet?> approvers() async {
    await ensureSchema();
    final rows = await datasource.executeQuery<TomQuorumProposalRow>(
      'SELECT id, document FROM $table WHERE id = :id',
      {'id': approverSetId},
    );
    return rows.isEmpty
        ? null
        : TomQuorumApproverSet.fromJson(jsonDecode(rows.first.document));
  }

  @override
  Future<void> setApprovers(TomQuorumApproverSet set) async {
    await ensureSchema();
    await _rows.replaceRow(datasource, _columns, {
      'id': approverSetId,
      'kind': 'approver_set',
      'status': 'current',
      'requester': null,
      'createdAt': sqlInstant(tomNow()),
      'expiresAt': null,
      'version': 0,
      'document': jsonEncode(set.toJson()),
    });
  }

  /// Deletes every row. Test-support.
  Future<void> deleteAll() async {
    await ensureSchema();
    await datasource.executeCommand('DELETE FROM $table');
  }

  static TomQuorumProposal _proposalOf(TomQuorumProposalRow row) =>
      TomQuorumProposal.fromJson(jsonDecode(row.document) as Map);
}

/// One proposal row, as the data source maps it.
@tomReflector
@TomDbTable(
  datasource: "irrelevant",
  table: "irrelevant",
  primaryKeyFields: ["irrelevant"],
)
class TomQuorumProposalRow {
  /// `id`.
  @TomDbColumn(columnName: "id")
  String id = "";

  /// `document`.
  @TomDbColumn(columnName: "document")
  String document = "";
}
