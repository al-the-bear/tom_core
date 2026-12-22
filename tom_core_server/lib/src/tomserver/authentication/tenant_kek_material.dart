/// The secret material of a tenant's own key arrangement that the
/// installation must hold itself: the emergency temporary key while it
/// stands in, and the credential of an HSM that cannot trust the
/// installation's workload identity. Kept in the tenant's own data source,
/// encrypted by the installation's field keyring, never shown.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../datasources/read_replicas.dart';
import '../object_persistence/crud_repository.dart';
import '../object_persistence/persistence_annotations.dart';
import '../tenancy/tenancy.dart';

/// What a [TomTenantKekMaterial] is.
enum TomTenantKekMaterialKind {
  /// The emergency temporary key: 32 bytes that wrap the tenant's data key
  /// while its own key-encryption key cannot be used.
  temporaryKey('temporaryKey'),

  /// The credential of a KMIP or PKCS #11 HSM (its user PIN, say) that
  /// reaches the tenant's key, where the HSM cannot trust a workload
  /// identity.
  hsmCredential('hsmCredential');

  const TomTenantKekMaterialKind(this.wireName);

  /// The value stored in the `kind` column.
  final String wireName;

  /// The kind stored as [wireName].
  static TomTenantKekMaterialKind parse(String wireName) =>
      values.firstWhere((k) => k.wireName == wireName);
}

/// One piece of a tenant's key material: its [value] in memory only, its
/// fingerprint (SHA-256 hex) and who set it when.
@immutable
class TomTenantKekMaterial {
  /// The material.
  const TomTenantKekMaterial({
    required this.kind,
    required this.value,
    required this.setAt,
    this.setBy,
  });

  /// What it is.
  final TomTenantKekMaterialKind kind;

  /// The secret; the reader disposes it.
  final TomProtectedValue value;

  /// The SHA-256 of [value], in hex.
  String get fingerprint => value.digest;

  /// Who set it, as the application names its actors.
  final String? setBy;

  /// When it was set.
  final DateTime setAt;

  @override
  String toString() =>
      'TomTenantKekMaterial(${kind.wireName}, ${TomProtectedValue.mask})';
}

/// Where a tenant's key material is kept: at most one of each kind per
/// tenant.
abstract interface class TomTenantKekMaterialStore {
  /// [tenant]'s material of [kind], or `null`.
  Future<TomTenantKekMaterial?> read(
    String tenant,
    TomTenantKekMaterialKind kind,
  );

  /// Sets [tenant]'s material of [kind] to [value], replacing the one before;
  /// [value] stays the caller's.
  Future<void> write(
    String tenant,
    TomTenantKekMaterialKind kind,
    TomProtectedValue value, {
    String? setBy,
  });

  /// Deletes [tenant]'s material of [kind], if any.
  Future<void> remove(String tenant, TomTenantKekMaterialKind kind);
}

/// [TomTenantKekMaterialStore] in memory, for one process and tests. Keeps
/// each value as a [TomProtectedValue] of its own.
class TomMemoryTenantKekMaterialStore implements TomTenantKekMaterialStore {
  final Map<(String, TomTenantKekMaterialKind), (Uint8List, String?, DateTime)>
  _entries = {};

  @override
  Future<TomTenantKekMaterial?> read(
    String tenant,
    TomTenantKekMaterialKind kind,
  ) async {
    final entry = _entries[(tenant, kind)];
    if (entry == null) return null;
    return TomTenantKekMaterial(
      kind: kind,
      value: TomProtectedValue.fromBytes(Uint8List.fromList(entry.$1)),
      setBy: entry.$2,
      setAt: entry.$3,
    );
  }

  @override
  Future<void> write(
    String tenant,
    TomTenantKekMaterialKind kind,
    TomProtectedValue value, {
    String? setBy,
  }) async {
    final before = _entries.remove((tenant, kind));
    before?.$1.fillRange(0, before.$1.length, 0);
    _entries[(tenant, kind)] = (
      value.withRevealed(Uint8List.fromList),
      setBy,
      tomNow(),
    );
  }

  @override
  Future<void> remove(String tenant, TomTenantKekMaterialKind kind) async {
    final removed = _entries.remove((tenant, kind));
    removed?.$1.fillRange(0, removed.$1.length, 0);
  }
}

/// A tenant's key material as stored: a row of `tom_tenant_key_material`, a
/// tenant table — in the tenant's own schema or database, or under its tenant
/// id — whose [material] is a `@TomEncrypted` column, so the row holds only
/// ciphertext under the installation's field keyring.
@tomReflector
@TomPrimaryReads()
@TomTenantTable()
@TomDbTable(
  datasource: 'main',
  table: 'tom_tenant_key_material',
  primaryKeyFields: ['id'],
)
class TomTenantKekMaterialRow {
  /// Surrogate primary key (`-1` until persisted).
  @TomEntityId()
  @TomDbColumn(columnName: 'id', isReadOnly: true)
  int id;

  /// The tenant (`@TomTenantTable`), filled by the repository.
  @TomDbColumn(columnName: 'tenant_id')
  String tenantId;

  /// [TomTenantKekMaterialKind.wireName].
  @TomDbColumn(columnName: 'kind')
  String kind;

  /// The material, base64, encrypted by the field keyring.
  @TomEncrypted()
  @TomDbColumn(columnName: 'material')
  String material;

  /// The SHA-256 of the material, hex: what may be shown of it.
  @TomDbColumn(columnName: 'fingerprint')
  String fingerprint;

  /// Who set it.
  @TomDbColumn(columnName: 'set_by')
  String? setBy;

  /// When it was set.
  @TomDbColumn(columnName: 'set_at')
  DateTime? setAt;

  /// Creates a row; every field defaults for the repository.
  TomTenantKekMaterialRow({
    this.id = -1,
    this.tenantId = '',
    this.kind = '',
    this.material = '',
    this.fingerprint = '',
    this.setBy,
    this.setAt,
  });

  /// The table's DDL; the reference migration
  /// `[7]-create_tom_tenant_key_material.sql` of the authentication module's
  /// tenant tree reproduces it.
  static const String createTableSql = '''
CREATE TABLE IF NOT EXISTS tom_tenant_key_material (
  id BIGINT NOT NULL AUTO_INCREMENT,
  tenant_id VARCHAR(32) NOT NULL DEFAULT 'default',
  kind VARCHAR(32) NOT NULL,
  material TEXT NOT NULL,
  fingerprint VARCHAR(128) NOT NULL,
  set_by VARCHAR(128) NULL,
  set_at DATETIME(6) NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uq_tom_tenant_key_material (tenant_id, kind)
);''';
}

/// The repository for [TomTenantKekMaterialRow].
class TomTenantKekMaterialRowRepository
    extends TomSqlDatasourceRepository<TomTenantKekMaterialRow, int> {}

/// [TomTenantKekMaterialStore] over `tom_tenant_key_material`, read and
/// written in each tenant's own place under the installed `TomTenancy`.
class TomSqlTenantKekMaterialStore implements TomTenantKekMaterialStore {
  /// The store over [repository].
  TomSqlTenantKekMaterialStore([TomTenantKekMaterialRowRepository? repository])
    : repository = repository ?? TomTenantKekMaterialRowRepository();

  /// The repository.
  final TomTenantKekMaterialRowRepository repository;

  Future<T> _in<T>(String tenant, Future<T> Function() body) {
    final tenancy = TomTenancy.current;
    if (tenancy == null || TomTenantContext.currentId == tenant) return body();
    return tenancy.runFor(tenant, body);
  }

  Future<TomTenantKekMaterialRow?> _row(TomTenantKekMaterialKind kind) async =>
      (await repository.findByQuerySentence('FIND BY kind = :kind', {
        'kind': kind.wireName,
      })).firstOrNull;

  @override
  Future<TomTenantKekMaterial?> read(
    String tenant,
    TomTenantKekMaterialKind kind,
  ) => _in(tenant, () async {
    final row = await _row(kind);
    if (row == null) return null;
    final bytes = base64.decode(row.material);
    return TomTenantKekMaterial(
      kind: kind,
      value: TomProtectedValue.fromBytes(bytes),
      setBy: row.setBy,
      setAt: row.setAt ?? DateTime.utc(2026),
    );
  });

  @override
  Future<void> write(
    String tenant,
    TomTenantKekMaterialKind kind,
    TomProtectedValue value, {
    String? setBy,
  }) => _in(tenant, () async {
    final row = await _row(kind) ?? TomTenantKekMaterialRow();
    row
      ..kind = kind.wireName
      ..material = value.withRevealed(base64.encode)
      ..fingerprint = value.digest
      ..setBy = setBy
      ..setAt = tomNow();
    await repository.save(row);
  });

  @override
  Future<void> remove(String tenant, TomTenantKekMaterialKind kind) =>
      _in(tenant, () async {
        final row = await _row(kind);
        if (row != null) {
          await repository.deleteByQuerySentence('DELETE BY id = :id', {
            'id': row.id,
          });
        }
      });
}
