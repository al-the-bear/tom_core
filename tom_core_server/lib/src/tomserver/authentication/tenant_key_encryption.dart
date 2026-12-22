/// A tenant's own key-encryption key ("bring your own key"): a second
/// wrapping of the tenant's keys by a key the tenant holds in its own key
/// service, reached with the installation's workload identity, cached for a
/// bounded time, checked, and re-wrapped when it rotates.
///
/// | Key | Raised when |
/// | --- | ----------- |
/// | `tenant_kek.not_enabled` | A sealed key of a tenant without a key-encryption key, or a re-wrap or check of one. |
/// | `tenant_kek.credential_in_reference` | A reference whose settings carry a credential; the installation's workload identity reaches the key. |
/// | `tenant_kek.unknown_kind` | A reference of a kind no provider package registered. |
/// | `tenant_kek.revoked` | The tenant's key refuses to unwrap: revoked, disabled or deleted, or access withdrawn. |
/// | `tenant_kek.unreachable` | The tenant's key service does not answer. |
/// | `tenant_kek.unreadable` | A sealed value that is not one, or does not open under the tenant's data key. |
/// | `tenant_kek.credential_not_accepted` | A credential for a key kind that is reached with the workload identity, not registered as taking one. |
/// | `tenant_kek.no_material_store` | A credential or an emergency key, with no `TomTenantKekMaterialStore` configured. |
/// | `tenant_kek.own_key_available` | An emergency key while the tenant's own key still answers. |
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:pointycastle/export.dart' as pc;
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';

import '../datasources/read_replicas.dart';
import '../little_things/server_exception.dart';
import '../object_persistence/crud_repository.dart';
import '../object_persistence/field_encryption.dart';
import '../object_persistence/persistence_annotations.dart';
import '../tenancy/tenancy.dart';
import 'sessions.dart';
import 'tenant_kek_material.dart';

/// A failure of a tenant's key-encryption key; the key says which.
class TomTenantKekException extends TomServerException {
  /// A failure keyed [key].
  TomTenantKekException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
    super.rootException,
  });
}

/// Where a tenant's key-encryption key is: its [kind] (a kind a provider
/// package registered with `TomKeyEncryptionKeyKinds`, e.g. `aws-kms`), the
/// [id] the tenant names it by, and the [settings] that locate it (`kmsKeyId`,
/// `region`, `vaultUrl`, …).
///
/// Never a credential: the key is reached with the installation's workload
/// identity, which the tenant grants wrap and unwrap on its key. A reference
/// whose settings carry one is refused (`tenant_kek.credential_in_reference`).
@immutable
class TomTenantKekReference {
  /// A reference; throws `tenant_kek.credential_in_reference` when
  /// [settings] carry a credential.
  TomTenantKekReference({
    required this.kind,
    required this.id,
    Map<String, Object?> settings = const {},
  }) : settings = Map.unmodifiable(settings),
       credential = null {
    for (final key in settings.keys) {
      final lower = key.toLowerCase();
      if (_credentialWords.any(lower.contains) ||
          _credentialEndings.any(lower.endsWith)) {
        throw TomTenantKekException(
          'tenant_kek.credential_in_reference',
          "The setting '$key' of a tenant key-encryption key looks like a "
              'credential; the installation reaches the key with its workload '
              'identity, and no credential is stored.',
          parameters: {'setting': key},
        );
      }
    }
  }

  static const List<String> _credentialWords = [
    'secret',
    'password',
    'credential',
    'accesskey',
    'privatekey',
    'apikey',
  ];

  // Words that name a credential only at the end of a setting's name:
  // `accessToken` and `userPin` are credentials, a PKCS #11 `tokenLabel` or
  // `pinPolicy` is not.
  static const List<String> _credentialEndings = ['token', 'pin'];

  /// The provider kind.
  final String kind;

  /// The tenant's name for the key.
  final String id;

  /// Where the key is.
  final Map<String, Object?> settings;

  /// The credential of an HSM that cannot trust the workload identity, handed
  /// to the key's factory when it is built ([withCredential]): never stored
  /// with the reference, never in [toJson].
  final TomProtectedValue? credential;

  TomTenantKekReference._withCredential(
    TomTenantKekReference of,
    this.credential,
  ) : kind = of.kind,
      id = of.id,
      settings = of.settings;

  /// This reference carrying [credential] for the build of its key.
  TomTenantKekReference withCredential(TomProtectedValue credential) =>
      TomTenantKekReference._withCredential(this, credential);

  /// As stored.
  Map<String, Object?> toJson() => {
    'kind': kind,
    'id': id,
    'settings': settings,
  };

  /// The reference [json] stores.
  static TomTenantKekReference fromJson(Map<String, Object?> json) =>
      TomTenantKekReference(
        kind: json['kind']! as String,
        id: json['id']! as String,
        settings: (json['settings'] as Map? ?? const {})
            .cast<String, Object?>(),
      );
}

/// What a tenant's key-encryption key holds: its reference and the tenant's
/// data key, wrapped by it.
@immutable
class TomTenantKekRecord {
  /// A record.
  const TomTenantKekRecord({
    required this.reference,
    required this.dataKeyId,
    required this.wrappedDataKey,
    required this.createdAt,
    this.rewrappedAt,
    this.standsInFor,
    this.temporarySince,
    this.ownKeyTriedAt,
    this.ownKeyAnsweringSince,
  });

  /// Where the key-encryption key is.
  final TomTenantKekReference reference;

  /// The data key's id, bound into its wrapping and into every sealed value.
  final String dataKeyId;

  /// The data key, wrapped by the key-encryption key.
  final List<int> wrappedDataKey;

  /// When the tenant's keys were first wrapped.
  final DateTime createdAt;

  /// When the data key was last re-wrapped, or `null`.
  final DateTime? rewrappedAt;

  /// While the emergency temporary key wraps the data key ([reference] then
  /// of kind [TomTenantKeyEncryption.temporaryKind]): the tenant's own key it
  /// stands in for; `null` otherwise.
  final TomTenantKekReference? standsInFor;

  /// Since when the emergency key stands in.
  final DateTime? temporarySince;

  /// When the tenant's own key was last tried while the emergency key stands
  /// in.
  final DateTime? ownKeyTriedAt;

  /// Since when the tenant's own key has answered without interruption while
  /// the emergency key stands in; `null` after a failed try.
  final DateTime? ownKeyAnsweringSince;

  /// Whether the emergency temporary key wraps the data key.
  bool get isTemporary => standsInFor != null;

  /// This record with the own key's last try at [triedAt], answering since
  /// [answeringSince] (`null`: it failed).
  TomTenantKekRecord tried(DateTime triedAt, DateTime? answeringSince) =>
      TomTenantKekRecord(
        reference: reference,
        dataKeyId: dataKeyId,
        wrappedDataKey: wrappedDataKey,
        createdAt: createdAt,
        rewrappedAt: rewrappedAt,
        standsInFor: standsInFor,
        temporarySince: temporarySince,
        ownKeyTriedAt: triedAt,
        ownKeyAnsweringSince: answeringSince,
      );
}

/// Where the tenants' key-encryption-key records are kept.
abstract interface class TomTenantKekStore {
  /// [tenant]'s record, or `null` when it holds no key-encryption key.
  Future<TomTenantKekRecord?> read(String tenant);

  /// Replaces [tenant]'s record.
  Future<void> write(String tenant, TomTenantKekRecord record);

  /// Removes [tenant]'s record.
  Future<void> remove(String tenant);
}

/// [TomTenantKekStore] in memory, for one process and tests.
class TomMemoryTenantKekStore implements TomTenantKekStore {
  final Map<String, TomTenantKekRecord> _records = {};

  @override
  Future<TomTenantKekRecord?> read(String tenant) async => _records[tenant];

  @override
  Future<void> write(String tenant, TomTenantKekRecord record) async =>
      _records[tenant] = record;

  @override
  Future<void> remove(String tenant) async => _records.remove(tenant);
}

/// A tenant's key-encryption-key record as stored: a row of
/// `tom_tenant_key_encryption_key`, a tenant table, so it is in the tenant's
/// own schema or database, or under its tenant id, and travels with it.
@tomReflector
@TomPrimaryReads()
@TomTenantTable()
@TomDbTable(
  datasource: 'main',
  table: 'tom_tenant_key_encryption_key',
  primaryKeyFields: ['id'],
)
class TomTenantKekRow {
  /// Surrogate primary key (`-1` until persisted).
  @TomEntityId()
  @TomDbColumn(columnName: 'id', isReadOnly: true)
  int id;

  /// The tenant (`@TomTenantTable`), filled by the repository.
  @TomDbColumn(columnName: 'tenant_id')
  String tenantId;

  /// The reference, JSON ([TomTenantKekReference.toJson]); no credential.
  @TomDbColumn(columnName: 'reference')
  String reference;

  /// The data key's id.
  @TomDbColumn(columnName: 'data_key_id')
  String dataKeyId;

  /// The wrapped data key, base64.
  @TomDbColumn(columnName: 'wrapped_data_key')
  String wrappedDataKey;

  /// When the tenant's keys were first wrapped.
  @TomDbColumn(columnName: 'created_at')
  DateTime? createdAt;

  /// When the data key was last re-wrapped.
  @TomDbColumn(columnName: 'rewrapped_at')
  DateTime? rewrappedAt;

  /// While the emergency key stands in: the own key's reference, JSON.
  @TomDbColumn(columnName: 'stands_in_for')
  String? standsInFor;

  /// Since when the emergency key stands in.
  @TomDbColumn(columnName: 'temporary_since')
  DateTime? temporarySince;

  /// When the own key was last tried meanwhile.
  @TomDbColumn(columnName: 'own_key_tried_at')
  DateTime? ownKeyTriedAt;

  /// Since when the own key has answered without interruption meanwhile.
  @TomDbColumn(columnName: 'own_key_answering_since')
  DateTime? ownKeyAnsweringSince;

  /// Creates a row; every field defaults for the repository.
  TomTenantKekRow({
    this.id = -1,
    this.tenantId = '',
    this.reference = '',
    this.dataKeyId = '',
    this.wrappedDataKey = '',
    this.createdAt,
    this.rewrappedAt,
    this.standsInFor,
    this.temporarySince,
    this.ownKeyTriedAt,
    this.ownKeyAnsweringSince,
  });

  /// The table's DDL; the reference migration
  /// `[6]-create_tom_tenant_key_encryption_key.sql` of the authentication
  /// module's tenant tree reproduces it.
  static const String createTableSql = '''
CREATE TABLE IF NOT EXISTS tom_tenant_key_encryption_key (
  id BIGINT NOT NULL AUTO_INCREMENT,
  tenant_id VARCHAR(32) NOT NULL DEFAULT 'default',
  reference TEXT NOT NULL,
  data_key_id VARCHAR(64) NOT NULL,
  wrapped_data_key TEXT NOT NULL,
  created_at DATETIME(6) NULL,
  rewrapped_at DATETIME(6) NULL,
  stands_in_for TEXT NULL,
  temporary_since DATETIME(6) NULL,
  own_key_tried_at DATETIME(6) NULL,
  own_key_answering_since DATETIME(6) NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uq_tom_tenant_key_encryption_key (tenant_id)
);''';
}

/// The repository for [TomTenantKekRow].
class TomTenantKekRowRepository
    extends TomSqlDatasourceRepository<TomTenantKekRow, int> {}

/// [TomTenantKekStore] over `tom_tenant_key_encryption_key`, read and written
/// in each tenant's own place under the installed [TomTenancy].
class TomSqlTenantKekStore implements TomTenantKekStore {
  /// The store over [repository].
  TomSqlTenantKekStore([TomTenantKekRowRepository? repository])
    : repository = repository ?? TomTenantKekRowRepository();

  /// The repository.
  final TomTenantKekRowRepository repository;

  Future<T> _in<T>(String tenant, Future<T> Function() body) {
    final tenancy = TomTenancy.current;
    if (tenancy == null || TomTenantContext.currentId == tenant) return body();
    return tenancy.runFor(tenant, body);
  }

  Future<TomTenantKekRow?> _row() async =>
      (await repository.findAll()).firstOrNull;

  @override
  Future<TomTenantKekRecord?> read(String tenant) => _in(tenant, () async {
    final row = await _row();
    if (row == null) return null;
    return TomTenantKekRecord(
      reference: TomTenantKekReference.fromJson(
        (jsonDecode(row.reference) as Map).cast<String, Object?>(),
      ),
      dataKeyId: row.dataKeyId,
      wrappedDataKey: base64.decode(row.wrappedDataKey),
      createdAt: row.createdAt ?? DateTime.utc(2026),
      rewrappedAt: row.rewrappedAt,
      standsInFor: row.standsInFor == null
          ? null
          : TomTenantKekReference.fromJson(
              (jsonDecode(row.standsInFor!) as Map).cast<String, Object?>(),
            ),
      temporarySince: row.temporarySince,
      ownKeyTriedAt: row.ownKeyTriedAt,
      ownKeyAnsweringSince: row.ownKeyAnsweringSince,
    );
  });

  @override
  Future<void> write(String tenant, TomTenantKekRecord record) =>
      _in(tenant, () async {
        final row = await _row() ?? TomTenantKekRow();
        row
          ..reference = jsonEncode(record.reference.toJson())
          ..dataKeyId = record.dataKeyId
          ..wrappedDataKey = base64.encode(record.wrappedDataKey)
          ..createdAt = record.createdAt
          ..rewrappedAt = record.rewrappedAt
          ..standsInFor = record.standsInFor == null
              ? null
              : jsonEncode(record.standsInFor!.toJson())
          ..temporarySince = record.temporarySince
          ..ownKeyTriedAt = record.ownKeyTriedAt
          ..ownKeyAnsweringSince = record.ownKeyAnsweringSince;
        await repository.save(row);
      });

  @override
  Future<void> remove(String tenant) => _in(tenant, () async {
    final row = await _row();
    if (row != null) {
      await repository.deleteByQuerySentence('DELETE BY id = :id', {
        'id': row.id,
      });
    }
  });
}

/// What a check of a tenant's key-encryption key found.
enum TomTenantKekStatus {
  /// The tenant holds no key-encryption key; its keys are wrapped by the
  /// installation alone.
  notEnabled,

  /// The key answers and unwraps the tenant's data key.
  available,

  /// The key refuses to unwrap: revoked, disabled or deleted, or the
  /// installation's access withdrawn.
  revoked,

  /// The key service does not answer.
  unreachable,
}

/// A tenant key-encryption key found unusable — reported to the listeners of
/// [TomTenantKeyEncryption.onUnavailable] so the administrators are told at
/// once.
@immutable
class TomTenantKekUnavailable {
  /// The report.
  const TomTenantKekUnavailable({
    required this.tenant,
    required this.status,
    required this.reason,
    required this.duringRenewal,
    required this.at,
  });

  /// The tenant.
  final String tenant;

  /// [TomTenantKekStatus.revoked] or [TomTenantKekStatus.unreachable].
  final TomTenantKekStatus status;

  /// What the key service answered.
  final String reason;

  /// Whether a background renewal found it (the cached key still serves until
  /// its time ends) rather than a use that needed the key.
  final bool duringRenewal;

  /// When.
  final DateTime at;
}

/// What [TomTenantKeyEncryption.check] answers.
@immutable
class TomTenantKekCheck {
  /// A check result.
  const TomTenantKekCheck({
    required this.tenant,
    required this.status,
    this.reference,
    this.reason,
    this.standsInFor,
    this.temporarySince,
  });

  /// The tenant.
  final String tenant;

  /// What was found.
  final TomTenantKekStatus status;

  /// The key's reference, when the tenant holds one.
  final TomTenantKekReference? reference;

  /// Why it is not available, when it is not.
  final String? reason;

  /// While the emergency temporary key stands in: the tenant's own key.
  final TomTenantKekReference? standsInFor;

  /// Since when the emergency temporary key stands in.
  final DateTime? temporarySince;

  /// Whether the emergency temporary key stands in for the tenant's own key.
  bool get isTemporary => standsInFor != null;

  /// Whether the tenant's keys can be used.
  bool get ok =>
      status == TomTenantKekStatus.available ||
      status == TomTenantKekStatus.notEnabled;
}

/// What [TomTenantKeyEncryption.tryReturn] did.
enum TomTenantKekReturn {
  /// No emergency key stands in for the tenant.
  notTemporary,

  /// The tenant's own key failed when tried; the stability period starts
  /// again at its next answer.
  ownKeyFailing,

  /// The tenant's own key answers, not yet for the stability period.
  waiting,

  /// The tenant's own key answered for the stability period: the data key is
  /// wrapped by it again and the emergency key is deleted.
  returned,
}

class _CachedDataKey {
  _CachedDataKey(this.dataKeyId, this.key, this.expiresAt, this.usedAt);

  final String dataKeyId;
  Uint8List key;
  DateTime expiresAt;
  DateTime usedAt;
}

/// The tenants' own key-encryption keys ("bring your own key").
///
/// A tenant that holds one has a data key of its own (AES-256), wrapped by
/// its key-encryption key and stored with the key's reference
/// ([TomTenantKekStore]); the tenant's keys (`TomTenantKeys`) are sealed under
/// that data key before the installation's field keyring encrypts them, so
/// they are wrapped twice and cannot be used without the tenant's key. The
/// key-encryption key is built from its reference by the factory its provider
/// package registered for its kind (`TomKeyEncryptionKeyKinds`), which reaches
/// the key service with the installation's workload identity. The operator
/// never holds the tenant's key: the tenant grants the installation wrap and
/// unwrap on it, and can withdraw them.
///
/// **The cache.** The unwrapped data key is kept in memory for [cacheTime];
/// a use within it calls no key service. [renewDue] — run every
/// [renewalInterval] by [startRenewal] — unwraps it again in the background
/// for a tenant in use once less than [renewBefore] is left, so a sign-in
/// never waits for the key service. A failed renewal keeps the cached key
/// until its time ends and reports it ([onUnavailable]); a revocation
/// therefore takes effect within [cacheTime]. Once the time has ended, the
/// tenant's keys are refused (`tenant_kek.revoked` or `.unreachable`) and the
/// refusal is reported.
///
/// **A key cannot be lost, only revoked:** the wrapped data key is stored,
/// and the tenant's key service holds the key; when the tenant grants access
/// again, the keys open again.
///
/// **A credential.** A key of a kind registered as taking a credential
/// (`TomKeyEncryptionKeyKinds.register(..., takesCredential: true)`: a KMIP
/// or PKCS #11 HSM that cannot trust a workload identity) is reached with a
/// credential the tenant grants, kept in [materials] — the tenant's own data
/// source, encrypted by the installation's field keyring — and handed to the
/// key's factory only when it is built. Any other kind refuses one.
///
/// **The emergency temporary key.** While the tenant's own key cannot be
/// used, [setTemporaryKey] lets a temporary key — given, or generated —
/// stand in: kept in [materials] as well, it wraps a new data key of the
/// tenant (whose keys sealed under the old one stay unreadable until the own
/// key answers; the caller makes new keys, `TomTenantKeys.useTemporaryKey`).
/// [tryReturn] tries the own key on every call and goes back to it once it
/// has answered for a stability period without interruption: the data key is
/// re-wrapped by it and the temporary key deleted. A [rewrap] to a key of
/// the tenant's own ends the temporary key at once.
class TomTenantKeyEncryption {
  /// The tenants' key-encryption keys, recorded in [store].
  TomTenantKeyEncryption({
    required this.store,
    this.materials,
    this.cacheTime = const Duration(minutes: 15),
    this.renewBefore = const Duration(minutes: 2),
    this.renewalInterval = const Duration(seconds: 30),
    Future<TomKeyEncryptionKey> Function(TomTenantKekReference reference)?
    keyFor,
    DateTime Function()? clock,
  }) : _keyFor = keyFor ?? _registeredKey,
       _clock = clock ?? TomClock.system.now;

  static TomTenantKeyEncryption? _installed;

  /// The installed key encryption, or `null`: no tenant holds a key of its
  /// own.
  static TomTenantKeyEncryption? get current => _installed;

  /// Installs [encryption] as [current].
  static void install(TomTenantKeyEncryption encryption) =>
      _installed = encryption;

  /// Forgets the installed key encryption (stopping its renewal). Test
  /// support.
  static void reset() {
    _installed?.stopRenewal();
    _installed = null;
  }

  /// The prefix of a value sealed under a tenant's data key.
  static const String sealedPrefix = 'tkek:v1:';

  /// The default name of the re-wrap job.
  static const String rewrapJobName = 'authentication.tenant_kek_rewrap';

  /// The default name of the job returning from emergency keys.
  static const String returnJobName = 'authentication.tenant_kek_return';

  /// The kind of the reference that names the emergency temporary key; no
  /// provider package registers it.
  static const String temporaryKind = 'tom-temporary';

  /// Where the records are.
  final TomTenantKekStore store;

  /// Where credentials and emergency keys are kept, or `null`: neither can be
  /// used (`tenant_kek.no_material_store`).
  final TomTenantKekMaterialStore? materials;

  /// How long an unwrapped data key is used before it is unwrapped again.
  final Duration cacheTime;

  /// How much of [cacheTime] may be left when a background renewal starts.
  final Duration renewBefore;

  /// How often [startRenewal] runs [renewDue].
  final Duration renewalInterval;

  final Future<TomKeyEncryptionKey> Function(TomTenantKekReference) _keyFor;
  final DateTime Function() _clock;

  final Map<String, _CachedDataKey> _cache = {};
  final Map<String, Future<_CachedDataKey>> _loading = {};
  final List<void Function(TomTenantKekUnavailable)> _listeners = [];
  Timer? _timer;
  static final Random _random = Random.secure();

  /// Calls [listener] for every tenant key found unusable — in use or during
  /// a renewal — so the administrators can be told at once. Answers a
  /// function that removes it.
  void Function() onUnavailable(
    void Function(TomTenantKekUnavailable report) listener,
  ) {
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  /// Whether [value] was sealed under a tenant's data key.
  static bool isSealed(String value) => value.startsWith(sealedPrefix);

  /// Whether [tenant] holds a key-encryption key.
  Future<bool> isEnabled(String tenant) async =>
      await store.read(tenant) != null;

  /// Gives [tenant] the key-encryption key [reference]: a new data key,
  /// wrapped by it — which proves the installation can reach it — and
  /// unwrapped again to prove it can open it. The caller re-seals the
  /// tenant's keys (`TomTenantKeys.useTenantKeyEncryption`).
  ///
  /// [credential] is the credential of an HSM key kind that takes one; it is
  /// kept in [materials] (and the caller disposes its copy). Throws
  /// `tenant_kek.credential_not_accepted` for any other kind.
  Future<void> enable(
    String tenant,
    TomTenantKekReference reference, {
    TomProtectedValue? credential,
    String? setBy,
  }) async {
    _acceptCredential(reference, credential);
    final dataKeyId = _hex(16);
    final dataKey = _bytes(32);
    final kek = await _buildNew(tenant, reference, credential);
    final wrapped = await _guard(
      tenant,
      () => kek.wrap(dataKey, keyId: _binding(tenant, dataKeyId)),
      report: false,
    );
    await _guard(
      tenant,
      () => kek.unwrap(wrapped, keyId: _binding(tenant, dataKeyId)),
      report: false,
    );
    await store.write(
      tenant,
      TomTenantKekRecord(
        reference: reference,
        dataKeyId: dataKeyId,
        wrappedDataKey: wrapped,
        createdAt: tomNow(),
      ),
    );
    await _keepCredential(tenant, reference, credential, setBy);
    _cache[tenant] = _CachedDataKey(
      dataKeyId,
      dataKey,
      _clock().add(cacheTime),
      _clock(),
    );
    await _keyChanged(tenant);
  }

  /// [tenant]'s own key was set, replaced, removed, stood in for or returned
  /// to: every session and token of the tenant ends, on every node, with the
  /// cause [TomSessionEndCause.tenantKeyChanged] handed on to the
  /// applications — a key-recovery session included.
  Future<void> _keyChanged(String tenant) async {
    await TomSessions.current?.endAllForTenant(
      tenant,
      TomSessionEndCause.tenantKeyChanged,
    );
  }

  /// Removes [tenant]'s key-encryption key; the caller has opened its keys
  /// first (`TomTenantKeys.stopTenantKeyEncryption`).
  Future<void> disable(String tenant) async {
    await store.remove(tenant);
    _cache.remove(tenant);
    final kept = materials;
    if (kept != null) {
      for (final kind in TomTenantKekMaterialKind.values) {
        await kept.remove(tenant, kind);
      }
    }
    await _keyChanged(tenant);
  }

  /// [plaintext] sealed under [tenant]'s data key for [keyId]: AES-256-GCM,
  /// the tenant, its data key and [keyId] bound as associated data.
  Future<String> seal(String tenant, String keyId, String plaintext) async {
    final cached = await _dataKey(tenant);
    final iv = _bytes(12);
    final gcm = pc.GCMBlockCipher(pc.AESEngine())
      ..init(
        true,
        pc.AEADParameters(
          pc.KeyParameter(cached.key),
          128,
          iv,
          _aad(tenant, cached.dataKeyId, keyId),
        ),
      );
    final sealed = gcm.process(Uint8List.fromList(utf8.encode(plaintext)));
    return '$sealedPrefix${cached.dataKeyId}:'
        '${base64.encode([...iv, ...sealed])}';
  }

  /// The plaintext [sealed] holds, opened with [tenant]'s data key — from the
  /// cache while it lasts, else unwrapped by the tenant's key. Throws
  /// `tenant_kek.revoked` / `.unreachable` (and reports it) when the key
  /// cannot unwrap, `tenant_kek.unreadable` when [sealed] does not open.
  Future<String> open(String tenant, String keyId, String sealed) async {
    final parts = sealed.split(':');
    if (!isSealed(sealed) || parts.length != 4) {
      throw TomTenantKekException(
        'tenant_kek.unreadable',
        'The value is not sealed under a tenant data key.',
      );
    }
    final cached = await _dataKey(tenant);
    try {
      final value = base64.decode(parts[3]);
      final gcm = pc.GCMBlockCipher(pc.AESEngine())
        ..init(
          false,
          pc.AEADParameters(
            pc.KeyParameter(cached.key),
            128,
            value.sublist(0, 12),
            _aad(tenant, parts[2], keyId),
          ),
        );
      return utf8.decode(gcm.process(value.sublist(12)));
    } on Object catch (error) {
      throw TomTenantKekException(
        'tenant_kek.unreadable',
        "A key of tenant '$tenant' does not open under its data key.",
        parameters: {'tenant': tenant, 'keyId': keyId},
        rootException: error,
      );
    }
  }

  /// Whether [tenant]'s key-encryption key answers and unwraps its data key,
  /// asked of the key service now, past the cache. A revoked or unreachable
  /// key is reported to [onUnavailable] as well.
  Future<TomTenantKekCheck> check(String tenant) async {
    final record = await store.read(tenant);
    if (record == null) {
      return TomTenantKekCheck(
        tenant: tenant,
        status: TomTenantKekStatus.notEnabled,
      );
    }
    try {
      await _unwrap(tenant, record, report: true);
      return TomTenantKekCheck(
        tenant: tenant,
        status: TomTenantKekStatus.available,
        reference: record.reference,
        standsInFor: record.standsInFor,
        temporarySince: record.temporarySince,
      );
    } on TomTenantKekException catch (error) {
      return TomTenantKekCheck(
        tenant: tenant,
        status: error.key == 'tenant_kek.unreachable'
            ? TomTenantKekStatus.unreachable
            : TomTenantKekStatus.revoked,
        reference: record.reference,
        standsInFor: record.standsInFor,
        temporarySince: record.temporarySince,
        // What the key service answered, as the report carries it.
        reason: '${error.rootException ?? error.key}',
      );
    }
  }

  /// Re-wraps [tenant]'s data key: unwrapped by its key-encryption key and
  /// wrapped again — by the same key, which takes its current version after
  /// the tenant rotated it, or by [to], the key the tenant moves to (with
  /// [credential] when [to] is an HSM key that takes one; a credential kept
  /// for the key before is deleted when [to] takes none). The tenant's sealed
  /// keys stay as they are: only the wrapping changes.
  ///
  /// While the emergency temporary key stands in, the data key is re-wrapped
  /// by [to], or else by the own key it stands in for, and the temporary key
  /// is deleted: the tenant is back on a key of its own.
  Future<void> rewrap(
    String tenant, {
    TomTenantKekReference? to,
    TomProtectedValue? credential,
    String? setBy,
  }) async {
    final record = await store.read(tenant);
    if (record == null) {
      throw TomTenantKekException(
        'tenant_kek.not_enabled',
        "Tenant '$tenant' holds no key-encryption key to re-wrap.",
        parameters: {'tenant': tenant},
      );
    }
    final reference = to ?? record.standsInFor ?? record.reference;
    _acceptCredential(reference, credential);
    final dataKey = await _unwrap(tenant, record, report: true);
    final kek = await _buildNew(tenant, reference, credential);
    final wrapped = await _guard(
      tenant,
      () => kek.wrap(dataKey, keyId: _binding(tenant, record.dataKeyId)),
      report: true,
    );
    await store.write(
      tenant,
      TomTenantKekRecord(
        reference: reference,
        dataKeyId: record.dataKeyId,
        wrappedDataKey: wrapped,
        createdAt: record.createdAt,
        rewrappedAt: tomNow(),
      ),
    );
    if (record.isTemporary) {
      await materials?.remove(tenant, TomTenantKekMaterialKind.temporaryKey);
    }
    // The credential of the key before served the unwrap; the new one (or
    // none) is kept only once the data key is wrapped by its key.
    if (credential != null) {
      await _keepCredential(tenant, reference, credential, setBy);
    } else if (!TomKeyEncryptionKeyKinds.takesCredential(reference.kind)) {
      await materials?.remove(tenant, TomTenantKekMaterialKind.hsmCredential);
    }
    final cached = _cache[tenant];
    if (cached != null) {
      cached
        ..key = dataKey
        ..expiresAt = _clock().add(cacheTime);
    }
    // Following the same key's rotation (the re-wrap job) is no change of
    // key; a new key, or the way back from the emergency key, is.
    if (record.isTemporary ||
        reference.id != record.reference.id ||
        reference.kind != record.reference.kind) {
      await _keyChanged(tenant);
    }
  }

  /// Lets an emergency temporary key stand in for [tenant]'s own key, which
  /// cannot be used: [key] (32 bytes), or a key generated here. It is kept in
  /// [materials] and wraps a new data key of the tenant — the keys sealed
  /// under the old one stay unreadable, and the caller makes new ones
  /// (`TomTenantKeys.useTemporaryKey`). Set again while one stands in, the new
  /// key replaces the old and wraps the same data key. Answers the temporary
  /// key's fingerprint (SHA-256 hex); [key] stays the caller's.
  ///
  /// Throws `tenant_kek.not_enabled` for a tenant without a key of its own,
  /// `tenant_kek.own_key_available` while the own key still answers, and
  /// `tenant_kek.no_material_store` without [materials].
  Future<String> setTemporaryKey(
    String tenant, {
    TomProtectedValue? key,
    String? setBy,
  }) async {
    final kept = _requireMaterials();
    final record = await store.read(tenant);
    if (record == null) {
      throw TomTenantKekException(
        'tenant_kek.not_enabled',
        "Tenant '$tenant' holds no key of its own for an emergency key to "
            'stand in for.',
        parameters: {'tenant': tenant},
      );
    }
    if (key != null && key.length != 32) {
      throw TomTenantKekException(
        'tenant_kek.unreadable',
        'An emergency key has 32 bytes; this has ${key.length}.',
        parameters: {'tenant': tenant},
      );
    }
    final List<int> dataKey;
    final String dataKeyId;
    if (record.isTemporary) {
      dataKey = await _unwrap(tenant, record, report: false);
      dataKeyId = record.dataKeyId;
    } else {
      if (await _answers(tenant, record.reference)) {
        throw TomTenantKekException(
          'tenant_kek.own_key_available',
          "The key of tenant '$tenant' answers; an emergency key stands in "
              'only while it cannot be used.',
          parameters: {'tenant': tenant},
        );
      }
      dataKey = _bytes(32);
      dataKeyId = _hex(16);
    }
    final temporary = key ?? TomProtectedValue.fromBytes(_bytes(32));
    try {
      await kept.write(
        tenant,
        TomTenantKekMaterialKind.temporaryKey,
        temporary,
        setBy: setBy,
      );
      final reference = TomTenantKekReference(
        kind: temporaryKind,
        id: 'temporary-${temporary.digest.substring(0, 16)}',
      );
      final kek = await _build(tenant, reference);
      final wrapped = await kek.wrap(
        dataKey,
        keyId: _binding(tenant, dataKeyId),
      );
      final now = tomNow();
      await store.write(
        tenant,
        TomTenantKekRecord(
          reference: reference,
          dataKeyId: dataKeyId,
          wrappedDataKey: wrapped,
          createdAt: record.createdAt,
          rewrappedAt: now,
          standsInFor: record.standsInFor ?? record.reference,
          temporarySince: record.temporarySince ?? now,
        ),
      );
      _cache[tenant] = _CachedDataKey(
        dataKeyId,
        Uint8List.fromList(dataKey),
        _clock().add(cacheTime),
        _clock(),
      );
      await _keyChanged(tenant);
      return temporary.digest;
    } finally {
      if (key == null) temporary.dispose();
    }
  }

  /// While an emergency key stands in for [tenant]: tries the tenant's own
  /// key (a wrap and an unwrap), records when and since when it has answered
  /// without interruption, and once it has answered for [stability] goes back
  /// to it — the data key re-wrapped by it, the emergency key deleted. The
  /// caller ends the tenant's sessions on [TomTenantKekReturn.returned].
  Future<TomTenantKekReturn> tryReturn(
    String tenant, {
    required Duration stability,
  }) async {
    final record = await store.read(tenant);
    if (record == null || !record.isTemporary) {
      return TomTenantKekReturn.notTemporary;
    }
    final now = _clock();
    if (!await _answers(tenant, record.standsInFor!)) {
      await store.write(tenant, record.tried(now, null));
      return TomTenantKekReturn.ownKeyFailing;
    }
    final since = record.ownKeyAnsweringSince ?? now;
    if (now.difference(since) < stability) {
      await store.write(tenant, record.tried(now, since));
      return TomTenantKekReturn.waiting;
    }
    await rewrap(tenant);
    return TomTenantKekReturn.returned;
  }

  /// A scheduler job running [tryReturn] for every tenant on [schedule] —
  /// every `keys.tenantKeyCacheMinutes`, say —, with the stability period
  /// [stabilityFor] answers for the tenant (its own setting). [onReturned]
  /// is called for each tenant that went back to its own key, to end its
  /// sessions.
  TomJobDefinition returnJob({
    required TomSchedule schedule,
    required Duration Function(String tenant) stabilityFor,
    Future<void> Function(String tenant)? onReturned,
    String name = returnJobName,
    Duration timeout = const Duration(minutes: 10),
  }) => TomJobDefinition(
    name: name,
    schedule: schedule,
    body: (_) => _TomTenantKekReturnCommand(this, stabilityFor, onReturned),
    tenants: schedule.isClockDriven ? const TomJobTenants() : null,
    timeout: timeout,
    requestsRecovery: true,
  );

  /// A scheduler job re-wrapping every tenant's data key on [schedule]: it is
  /// planned once per tenant and re-wraps the tenant in context when it holds
  /// a key-encryption key — the installation's schedule for following the
  /// tenants' key rotations.
  TomJobDefinition rewrapJob({
    required TomSchedule schedule,
    String name = rewrapJobName,
    Duration timeout = const Duration(minutes: 10),
  }) => TomJobDefinition(
    name: name,
    schedule: schedule,
    body: (_) => _TomTenantKekRewrapCommand(this),
    tenants: schedule.isClockDriven ? const TomJobTenants() : null,
    timeout: timeout,
    requestsRecovery: true,
  );

  /// Unwraps again, in the background, the cached data key of every tenant
  /// in use whose time ends within [renewBefore]. A failure keeps the cached
  /// key until its time ends and is reported. Drops the keys whose time has
  /// ended.
  Future<void> renewDue() async {
    final now = _clock();
    _cache.removeWhere((_, cached) => !now.isBefore(cached.expiresAt));
    for (final MapEntry(key: tenant, value: cached) in [..._cache.entries]) {
      final left = cached.expiresAt.difference(now);
      // In use: used since its time began, the instant it was cached
      // included.
      final used = !cached.usedAt.isBefore(
        cached.expiresAt.subtract(cacheTime),
      );
      if (left > renewBefore || !used) continue;
      try {
        final record = await store.read(tenant);
        if (record == null) {
          _cache.remove(tenant);
          continue;
        }
        cached
          ..key = await _unwrap(tenant, record, report: true, renewal: true)
          ..expiresAt = _clock().add(cacheTime);
      } on TomTenantKekException {
        // Reported; the cached key serves until its time ends.
      }
    }
  }

  /// Runs [renewDue] every [renewalInterval] until [stopRenewal].
  void startRenewal() {
    _timer?.cancel();
    _timer = Timer.periodic(renewalInterval, (_) => unawaited(renewDue()));
  }

  /// Stops the background renewal.
  void stopRenewal() {
    _timer?.cancel();
    _timer = null;
  }

  /// Forgets the cached data key of [tenant], or of every tenant.
  void forget([String? tenant]) =>
      tenant == null ? _cache.clear() : _cache.remove(tenant);

  Future<_CachedDataKey> _dataKey(String tenant) async {
    final cached = _cache[tenant];
    final now = _clock();
    if (cached != null && now.isBefore(cached.expiresAt)) {
      cached.usedAt = now;
      return cached;
    }
    return _loading[tenant] ??= _load(tenant).whenComplete(() {
      // A block, not an arrow: `remove` answers the future being completed,
      // and a callback answering a future is waited for — by itself.
      unawaited(_loading.remove(tenant));
    });
  }

  Future<_CachedDataKey> _load(String tenant) async {
    final record = await store.read(tenant);
    if (record == null) {
      throw TomTenantKekException(
        'tenant_kek.not_enabled',
        "Tenant '$tenant' holds no key-encryption key.",
        parameters: {'tenant': tenant},
      );
    }
    final key = await _unwrap(tenant, record, report: true);
    final now = _clock();
    return _cache[tenant] = _CachedDataKey(
      record.dataKeyId,
      key,
      now.add(cacheTime),
      now,
    );
  }

  Future<Uint8List> _unwrap(
    String tenant,
    TomTenantKekRecord record, {
    required bool report,
    bool renewal = false,
  }) async {
    final kek = await _build(tenant, record.reference);
    return Uint8List.fromList(
      await _guard(
        tenant,
        () => kek.unwrap(
          record.wrappedDataKey,
          keyId: _binding(tenant, record.dataKeyId),
        ),
        report: report,
        renewal: renewal,
      ),
    );
  }

  Future<List<int>> _guard(
    String tenant,
    Future<List<int>> Function() call, {
    required bool report,
    bool renewal = false,
  }) async {
    try {
      return await call();
    } on Object catch (error) {
      final status = classify(error);
      final refusal = TomTenantKekException(
        status == TomTenantKekStatus.unreachable
            ? 'tenant_kek.unreachable'
            : 'tenant_kek.revoked',
        status == TomTenantKekStatus.unreachable
            ? "The key service of tenant '$tenant' does not answer."
            : "The key-encryption key of tenant '$tenant' refuses to unwrap: "
                  'it was revoked, disabled or deleted, or access to it was '
                  'withdrawn.',
        parameters: {'tenant': tenant},
        rootException: error,
      );
      if (report) _report(tenant, status, '$error', renewal);
      throw refusal;
    }
  }

  void _report(
    String tenant,
    TomTenantKekStatus status,
    String reason,
    bool renewal,
  ) {
    const whileRenewing =
        ' (found while renewing; the cached key serves until its time ends)';
    final when = renewal ? whileRenewing : '';
    tomLog.error(
      "URGENT: the key-encryption key of tenant '$tenant' is "
      '${status.name}$when: $reason',
    );
    final report = TomTenantKekUnavailable(
      tenant: tenant,
      status: status,
      reason: reason,
      duringRenewal: renewal,
      at: tomNow(),
    );
    for (final listener in [..._listeners]) {
      try {
        listener(report);
      } on Object catch (error) {
        tomLog.error('A tenant key-encryption-key listener failed: $error');
      }
    }
  }

  /// Whether [error] says the key service did not answer
  /// ([TomTenantKekStatus.unreachable]) or answered with a refusal
  /// ([TomTenantKekStatus.revoked]): an HTTP status of 500 or more, or a
  /// network failure, anywhere in its chain is the former; a status below
  /// 500, or a key that does not open what it wrapped, the latter.
  static TomTenantKekStatus classify(Object error) {
    Object? current = error;
    for (var depth = 0; current != null && depth < 8; depth++) {
      if (current is SocketException ||
          current is TimeoutException ||
          current is HandshakeException ||
          '${current.runtimeType}' == 'ClientException') {
        return TomTenantKekStatus.unreachable;
      }
      if (current is TomBaseException) {
        final status = current.parameters?['status'];
        if (status is int) {
          return status >= 500
              ? TomTenantKekStatus.unreachable
              : TomTenantKekStatus.revoked;
        }
        current = current.rootException;
        continue;
      }
      break;
    }
    return TomTenantKekStatus.revoked;
  }

  /// The key [reference] names for [tenant]: the emergency key from
  /// [materials]; a key of a kind that takes a credential with the
  /// credential kept for the tenant; any other through [_keyFor].
  Future<TomKeyEncryptionKey> _build(
    String tenant,
    TomTenantKekReference reference,
  ) async {
    if (reference.kind == temporaryKind) {
      final temporary = await _requireMaterials().read(
        tenant,
        TomTenantKekMaterialKind.temporaryKey,
      );
      if (temporary == null) {
        throw TomTenantKekException(
          'tenant_kek.revoked',
          "The emergency key of tenant '$tenant' is gone.",
          parameters: {'tenant': tenant},
        );
      }
      try {
        return temporary.value.withRevealed<TomKeyEncryptionKey>(
          (bytes) => TomAesKeyEncryptionKey(reference.id, bytes),
        );
      } finally {
        temporary.value.dispose();
      }
    }
    if (!TomKeyEncryptionKeyKinds.takesCredential(reference.kind)) {
      return _keyFor(reference);
    }
    final credential = await materials?.read(
      tenant,
      TomTenantKekMaterialKind.hsmCredential,
    );
    if (credential == null) return _keyFor(reference);
    return _keyFor(reference.withCredential(credential.value));
  }

  /// The key [reference] names for [tenant], built with [credential] when
  /// one is given (the credential of a key not yet kept), else as [_build]
  /// builds it.
  Future<TomKeyEncryptionKey> _buildNew(
    String tenant,
    TomTenantKekReference reference,
    TomProtectedValue? credential,
  ) => credential == null
      ? _build(tenant, reference)
      : _keyFor(reference.withCredential(credential));

  /// Refuses [credential] for a [reference] of a kind that takes none, and
  /// any credential without [materials] to keep it in.
  void _acceptCredential(
    TomTenantKekReference reference,
    TomProtectedValue? credential,
  ) {
    if (credential == null) return;
    if (!TomKeyEncryptionKeyKinds.takesCredential(reference.kind)) {
      throw TomTenantKekException(
        'tenant_kek.credential_not_accepted',
        "The key kind '${reference.kind}' is reached with the installation's "
            'workload identity and takes no credential.',
        parameters: {'kind': reference.kind},
      );
    }
    _requireMaterials();
  }

  /// Keeps [credential] for [tenant]'s key [reference].
  Future<void> _keepCredential(
    String tenant,
    TomTenantKekReference reference,
    TomProtectedValue? credential,
    String? setBy,
  ) async {
    if (credential == null) return;
    await _requireMaterials().write(
      tenant,
      TomTenantKekMaterialKind.hsmCredential,
      credential,
      setBy: setBy,
    );
  }

  /// Whether the key [reference] answers for [tenant]: a fresh key wrapped
  /// and unwrapped under it.
  Future<bool> _answers(String tenant, TomTenantKekReference reference) async {
    try {
      final kek = await _build(tenant, reference);
      final probe = _bytes(32);
      final binding = _binding(tenant, 'probe');
      final back = await kek.unwrap(
        await kek.wrap(probe, keyId: binding),
        keyId: binding,
      );
      return tomConstantTimeBytesEquals(back, probe);
    } on Object {
      return false;
    }
  }

  TomTenantKekMaterialStore _requireMaterials() {
    final kept = materials;
    if (kept == null) {
      throw TomTenantKekException(
        'tenant_kek.no_material_store',
        'No TomTenantKekMaterialStore is configured: a credential or an '
            'emergency key has nowhere to be kept.',
      );
    }
    return kept;
  }

  static Future<TomKeyEncryptionKey> _registeredKey(
    TomTenantKekReference reference,
  ) {
    final factory = TomKeyEncryptionKeyKinds.factoryFor(reference.kind);
    if (factory == null) {
      throw TomTenantKekException(
        'tenant_kek.unknown_kind',
        "No provider package registered the key kind '${reference.kind}'.",
        parameters: {'kind': reference.kind},
      );
    }
    final credential = reference.credential;
    return factory(reference.id, {
      ...reference.settings,
      TomKeyEncryptionKeyKinds.credentialSetting: ?credential,
    });
  }

  static String _binding(String tenant, String dataKeyId) =>
      'tenant:$tenant/$dataKeyId';

  static Uint8List _aad(String tenant, String dataKeyId, String keyId) =>
      Uint8List.fromList(utf8.encode('$tenant|$dataKeyId|$keyId'));

  static Uint8List _bytes(int length) => Uint8List.fromList([
    for (var i = 0; i < length; i++) _random.nextInt(256),
  ]);

  static String _hex(int length) => [
    for (final b in _bytes(length)) b.toRadixString(16).padLeft(2, '0'),
  ].join();
}

class _TomTenantKekReturnCommand extends TomCommand {
  _TomTenantKekReturnCommand(
    this._encryption,
    this._stabilityFor,
    this._onReturned,
  );

  final TomTenantKeyEncryption _encryption;
  final Duration Function(String tenant) _stabilityFor;
  final Future<void> Function(String tenant)? _onReturned;

  @override
  Future<Object?> execute() async {
    final tenant = TomTenantContext.currentId;
    if (tenant == null) return {'returned': false};
    final outcome = await _encryption.tryReturn(
      tenant,
      stability: _stabilityFor(tenant),
    );
    if (outcome == TomTenantKekReturn.returned) {
      await _onReturned?.call(tenant);
    }
    return {'tenant': tenant, 'outcome': outcome.name};
  }
}

class _TomTenantKekRewrapCommand extends TomCommand {
  _TomTenantKekRewrapCommand(this._encryption);

  final TomTenantKeyEncryption _encryption;

  @override
  Future<Object?> execute() async {
    final tenant = TomTenantContext.currentId;
    if (tenant == null || !await _encryption.isEnabled(tenant)) {
      return {'rewrapped': false};
    }
    await _encryption.rewrap(tenant);
    return {'rewrapped': true, 'tenant': tenant};
  }
}
