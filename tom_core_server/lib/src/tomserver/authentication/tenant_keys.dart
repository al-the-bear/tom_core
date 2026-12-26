/// A tenant's own signing keys, kept in its own data source with the private
/// half encrypted under the field keyring.
///
/// | Key | Raised when |
/// | --- | ----------- |
/// | `tenant_keys.no_active_key` | A signing key is asked for and the tenant has no active one for the purpose. |
/// | `tenant_keys.compromised` | The key to sign or verify with is on the platform's compromised list. |
/// | `tenant_keys.unknown_key` | A key id the tenant does not hold is asked for. |
/// | `tenant_keys.unreadable_key` | A key to import or a stored key cannot be read. |
/// | `tenant_keys.unsupported_algorithm` | A key of HS256, which has no key pair, is asked for. |
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:meta/meta.dart';
import 'package:pointycastle/export.dart' as pc;
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../datasources/read_replicas.dart';
import '../little_things/server_exception.dart';
import '../object_persistence/crud_repository.dart';
import '../object_persistence/persistence_annotations.dart';
import '../transactions/transaction_manager.dart';
import 'compromised_keys.dart';
import 'jwt_keys.dart';
import 'tenant_key_encryption.dart';

/// A failure of the tenant key store; the key says which.
class TomTenantKeyException extends TomServerException {
  /// A failure keyed [key].
  TomTenantKeyException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
    super.rootException,
  });

  /// `tenant_keys.no_active_key`: the tenant has no active key for [purpose].
  TomTenantKeyException.noActiveKey(TomTenantKeyPurpose purpose)
    : this(
        'tenant_keys.no_active_key',
        'The tenant has no active ${purpose.wireName} key.',
        parameters: {'purpose': purpose.wireName},
      );

  /// `tenant_keys.compromised`: [keyId] is on the compromised list.
  TomTenantKeyException.compromised(String keyId)
    : this(
        'tenant_keys.compromised',
        'The key "$keyId" is on the compromised list.',
        parameters: {'keyId': keyId},
      );

  /// Whether this is [TomTenantKeyException.noActiveKey]'s refusal.
  bool get isNoActiveKey => key == 'tenant_keys.no_active_key';
}

/// What a tenant key is for. The SAML and JWE keys share the table with the
/// token signing keys, each under its own purpose.
enum TomTenantKeyPurpose {
  /// Signs the tenant's tokens.
  tokenSigning('token-signing'),

  /// Signs the tenant's SAML responses and metadata.
  samlSigning('saml-signing'),

  /// The tenant's SAML service-provider key: signs authentication requests,
  /// decrypts assertions.
  samlServiceProvider('saml-sp'),

  /// Decrypts what is encrypted to the tenant (JWE).
  encryption('encryption');

  const TomTenantKeyPurpose(this.wireName);

  /// The value stored in the `purpose` column.
  final String wireName;

  /// The purpose stored as [wireName].
  static TomTenantKeyPurpose parse(String wireName) =>
      values.firstWhere((p) => p.wireName == wireName);
}

/// Where a tenant key is in its life.
enum TomTenantKeyState {
  /// Generated and published ahead, not yet signing.
  next,

  /// The key that signs.
  active,

  /// No longer signing; verifies until its `notAfter`.
  retired,
}

/// One tenant key as stored: a row of `tom_tenant_signing_key`, a tenant
/// table, so it lives in the tenant's schema or database, or in the shared
/// schema under its tenant id.
///
/// [privateKeyJson] is a `@TomEncrypted` column: the row holds AES-256-GCM
/// ciphertext under the field keyring's data key, which the installation's
/// key-encryption key wraps. The private half is never stored in clear, and a
/// key-encryption-key change reaches it through `rewrap` and the
/// `object_persistence.reencrypt` job like every encrypted column.
@tomReflector
@TomPrimaryReads()
@TomTenantTable()
@TomDbTable(
  datasource: 'main',
  table: 'tom_tenant_signing_key',
  primaryKeyFields: ['id'],
)
class TomTenantSigningKey {
  /// Surrogate primary key (`-1` until persisted).
  @TomEntityId()
  @TomDbColumn(columnName: 'id', isReadOnly: true)
  int id;

  /// The tenant the key belongs to (`@TomTenantTable`), filled by the
  /// repository from the tenant in context.
  @TomDbColumn(columnName: 'tenant_id')
  String tenantId;

  /// The key id: the RFC 7638 JWK thumbprint of the public half.
  @TomDbColumn(columnName: 'key_id')
  String keyId;

  /// The purpose's [TomTenantKeyPurpose.wireName].
  @TomDbColumn(columnName: 'purpose')
  String purpose;

  /// The JWT algorithm name: `RS256`, `ES256` or `EdDSA`.
  @TomDbColumn(columnName: 'algorithm')
  String algorithm;

  /// The [TomTenantKeyState] name.
  @TomDbColumn(columnName: 'state')
  String state;

  /// From when the key signs; `null` until it is active.
  @TomDbColumn(columnName: 'not_before')
  DateTime? notBefore;

  /// Until when a retired key verifies; `null` while it is not retired.
  @TomDbColumn(columnName: 'not_after')
  DateTime? notAfter;

  /// When the key was generated or imported.
  @TomDbColumn(columnName: 'created_at')
  DateTime? createdAt;

  /// The public JWK, as JSON — what a JWKS publishes.
  @TomDbColumn(columnName: 'public_jwk')
  String publicJwk;

  /// The private key material, as JSON, encrypted at rest.
  @TomEncrypted()
  @TomDbColumn(columnName: 'private_key')
  String privateKeyJson;

  /// Creates a row. Every field defaults, because the repository instantiates
  /// the entity before it fills it.
  TomTenantSigningKey({
    this.id = -1,
    this.tenantId = '',
    this.keyId = '',
    this.purpose = '',
    this.algorithm = '',
    this.state = '',
    this.notBefore,
    this.notAfter,
    this.createdAt,
    this.publicJwk = '',
    this.privateKeyJson = '',
  });

  /// The table's DDL, for a deployment's migration to run; the reference
  /// migration `[5]-create_tom_tenant_signing_key.sql` of the authentication
  /// module's tenant tree reproduces it.
  static const String createTableSql = '''
CREATE TABLE IF NOT EXISTS tom_tenant_signing_key (
  id BIGINT NOT NULL AUTO_INCREMENT,
  tenant_id VARCHAR(32) NOT NULL DEFAULT 'default',
  key_id VARCHAR(64) NOT NULL,
  purpose VARCHAR(32) NOT NULL,
  algorithm VARCHAR(16) NOT NULL,
  state VARCHAR(16) NOT NULL,
  not_before DATETIME(6) NULL,
  not_after DATETIME(6) NULL,
  created_at DATETIME(6) NULL,
  public_jwk TEXT NOT NULL,
  private_key TEXT NOT NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uq_tom_tenant_signing_key (tenant_id, key_id),
  KEY idx_tom_tenant_signing_key_purpose (tenant_id, purpose, state)
);''';
}

/// The repository for [TomTenantSigningKey].
class TomTenantSigningKeyRepository
    extends TomSqlDatasourceRepository<TomTenantSigningKey, int> {}

/// A tenant key as the API answers it: everything but the private half.
@immutable
class TomTenantKeyInfo {
  /// A key's public description.
  const TomTenantKeyInfo({
    required this.keyId,
    required this.purpose,
    required this.algorithm,
    required this.state,
    required this.publicJwk,
    this.notBefore,
    this.notAfter,
    this.createdAt,
  });

  /// The key id (JWK thumbprint).
  final String keyId;

  /// What the key is for.
  final TomTenantKeyPurpose purpose;

  /// Its algorithm.
  final TomJwtAlgorithm algorithm;

  /// Where it is in its life.
  final TomTenantKeyState state;

  /// The public JWK.
  final Map<String, Object?> publicJwk;

  /// From when it signs.
  final DateTime? notBefore;

  /// Until when a retired key verifies.
  final DateTime? notAfter;

  /// When it was made.
  final DateTime? createdAt;

  static TomTenantKeyInfo _of(TomTenantSigningKey row) => TomTenantKeyInfo(
    keyId: row.keyId,
    purpose: TomTenantKeyPurpose.parse(row.purpose),
    algorithm: TomJwtAlgorithm.parse(row.algorithm),
    state: TomTenantKeyState.values.byName(row.state),
    publicJwk: (jsonDecode(row.publicJwk) as Map).cast<String, Object?>(),
    notBefore: row.notBefore,
    notAfter: row.notAfter,
    createdAt: row.createdAt,
  );

  @override
  String toString() =>
      'TomTenantKeyInfo(${purpose.wireName} ${algorithm.jwtName} '
      '${state.name}, kid: $keyId)';
}

/// What [TomTenantKeys.checkTenantKey] finds about one purpose of a tenant's
/// keys.
@immutable
class TomTenantKeyCheck {
  /// A check's result.
  const TomTenantKeyCheck({
    required this.purpose,
    required this.active,
    required this.next,
    required this.retired,
    required this.compromised,
  });

  /// The purpose checked.
  final TomTenantKeyPurpose purpose;

  /// The active key, or `null` when there is none.
  final TomTenantKeyInfo? active;

  /// The key published ahead, or `null`.
  final TomTenantKeyInfo? next;

  /// The retired keys still held.
  final List<TomTenantKeyInfo> retired;

  /// The ids of the tenant's keys of this purpose that are on the platform's
  /// compromised list.
  final List<String> compromised;

  /// What is wrong, by name: `noActiveKey`, `activeCompromised`,
  /// `nextCompromised`. Empty when the tenant can sign.
  List<String> get problems => [
    if (active == null) 'noActiveKey',
    if (active != null && compromised.contains(active!.keyId))
      'activeCompromised',
    if (next != null && compromised.contains(next!.keyId)) 'nextCompromised',
  ];

  /// Whether the tenant can sign with a key that is not compromised.
  bool get ok => problems.isEmpty;
}

/// The private material of a tenant key: generated, imported from a PEM, or
/// read back from its stored JSON.
class TomTenantKeyMaterial {
  TomTenantKeyMaterial._(this.algorithm, this._json);

  /// The algorithm the key signs with.
  final TomJwtAlgorithm algorithm;

  final Map<String, String> _json;

  /// A new key pair: RSA 2048 for RS256, P-256 for ES256, Ed25519 for EdDSA.
  factory TomTenantKeyMaterial.generate(TomJwtAlgorithm algorithm) {
    final random = _secureRandom();
    switch (algorithm) {
      case TomJwtAlgorithm.rs256:
        final generator = pc.RSAKeyGenerator()
          ..init(
            pc.ParametersWithRandom(
              pc.RSAKeyGeneratorParameters(BigInt.from(65537), 2048, 64),
              random,
            ),
          );
        return _rsa(generator.generateKeyPair().privateKey);
      case TomJwtAlgorithm.es256:
        final generator = pc.ECKeyGenerator()
          ..init(
            pc.ParametersWithRandom(
              pc.ECKeyGeneratorParameters(pc.ECDomainParameters('secp256r1')),
              random,
            ),
          );
        final key = generator.generateKeyPair().privateKey;
        return TomTenantKeyMaterial._(algorithm, {
          'd': key.d!.toRadixString(16),
        });
      case TomJwtAlgorithm.eddsa:
        final seed = Uint8List.fromList([
          for (var i = 0; i < 32; i++) Random.secure().nextInt(256),
        ]);
        return TomTenantKeyMaterial._(algorithm, {
          'seed': base64Url.encode(seed),
        });
      case TomJwtAlgorithm.hs256:
        throw _noPair();
    }
  }

  /// The key of [algorithm] in the private-key [pem] (PKCS 8, PKCS 1 or SEC 1).
  factory TomTenantKeyMaterial.fromPem(String pem, TomJwtAlgorithm algorithm) {
    try {
      return switch (algorithm) {
        TomJwtAlgorithm.rs256 => _rsa(jwt.RSAPrivateKey(pem).key),
        TomJwtAlgorithm.es256 => TomTenantKeyMaterial._(algorithm, {
          'd': jwt.ECPrivateKey(pem).key.d!.toRadixString(16),
        }),
        TomJwtAlgorithm.eddsa => TomTenantKeyMaterial._(algorithm, {
          'seed': base64Url.encode(jwt.EdDSAPrivateKey.fromPEM(pem).seed),
        }),
        TomJwtAlgorithm.hs256 => throw _noPair(),
      };
    } on TomTenantKeyException {
      rethrow;
    } catch (error) {
      throw TomTenantKeyException(
        'tenant_keys.unreadable_key',
        'The ${algorithm.jwtName} private key could not be read.',
        parameters: {'algorithm': algorithm.jwtName},
        rootException: error,
      );
    }
  }

  /// The key stored as [json] (see [toJson]).
  factory TomTenantKeyMaterial.fromJson(String json) {
    try {
      final map = (jsonDecode(json) as Map).cast<String, String>();
      return TomTenantKeyMaterial._(
        TomJwtAlgorithm.parse(map['alg']!),
        Map.of(map)..remove('alg'),
      );
    } catch (error) {
      throw TomTenantKeyException(
        'tenant_keys.unreadable_key',
        'A stored tenant key cannot be read.',
        rootException: error,
      );
    }
  }

  static TomTenantKeyMaterial _rsa(pc.RSAPrivateKey key) =>
      TomTenantKeyMaterial._(TomJwtAlgorithm.rs256, {
        'n': key.modulus!.toRadixString(16),
        'e': RsaKeyHelper.publicExponentOf(key).toRadixString(16),
        'd': key.privateExponent!.toRadixString(16),
        'p': key.p!.toRadixString(16),
        'q': key.q!.toRadixString(16),
      });

  static TomTenantKeyException _noPair() => TomTenantKeyException(
    'tenant_keys.unsupported_algorithm',
    'HS256 signs with a shared secret, which is no tenant key pair.',
    parameters: {'algorithm': 'HS256'},
  );

  static pc.SecureRandom _secureRandom() {
    final seed = Uint8List.fromList([
      for (var i = 0; i < 32; i++) Random.secure().nextInt(256),
    ]);
    return pc.FortunaRandom()..seed(pc.KeyParameter(seed));
  }

  /// The material as the JSON stored, encrypted, in the key's row.
  String toJson() => jsonEncode({'alg': algorithm.jwtName, ..._json});

  /// The key, ready to sign with; its public half names it.
  TomJwtSigningKey toSigningKey() {
    BigInt hex(String name) => BigInt.parse(_json[name]!, radix: 16);
    return switch (algorithm) {
      TomJwtAlgorithm.rs256 => TomJwtSigningKey.rsa(
        jwt.RSAPrivateKey.raw(
          pc.RSAPrivateKey(hex('n'), hex('d'), hex('p'), hex('q')),
        ),
      ),
      TomJwtAlgorithm.es256 => TomJwtSigningKey.ec(
        jwt.ECPrivateKey.raw(
          pc.ECPrivateKey(hex('d'), pc.ECDomainParameters('secp256r1')),
        ),
      ),
      TomJwtAlgorithm.eddsa => TomJwtSigningKey.ed25519(
        jwt.EdDSAPrivateKey(base64Url.decode(_json['seed']!)),
      ),
      TomJwtAlgorithm.hs256 => throw _noPair(),
    };
  }
}

/// What [TomTenantKeys.useTemporaryKey] did: the emergency key's
/// fingerprint and the keys made under it.
class TomTenantEmergencyKey {
  /// The result.
  const TomTenantEmergencyKey({
    required this.fingerprint,
    required this.newKeys,
  });

  /// The SHA-256 of the emergency key, in hex.
  final String fingerprint;

  /// The new active keys, one per purpose whose key could no longer be read.
  final List<TomTenantKeyInfo> newKeys;
}

/// A tenant's own keys: generated, imported, rotated and checked, kept in the
/// tenant's own data source ([TomTenantSigningKey]) with the private half
/// encrypted under the field keyring, and refused once the platform lists
/// them as compromised ([TomCompromisedKeys]).
///
/// Works on the tenant in context (`TomTenantContext`): the repository binds
/// it into every statement, so a tenant sees and changes its own keys only.
/// The names follow Tom UAM's IFM: [setTenantKey], [rotateTenantKey],
/// [checkTenantKey].
class TomTenantKeys {
  /// The keys of [repository], refused when [compromised] lists them.
  /// A retired key verifies for [retiredVerificationWindow] after it was
  /// retired — at least the life of the tokens it signed.
  /// With [tenantEncryption], a tenant that holds a key-encryption key of
  /// its own has its private keys sealed under it too
  /// ([useTenantKeyEncryption]).
  TomTenantKeys(
    this.repository, {
    required this.compromised,
    this.retiredVerificationWindow = const Duration(days: 1),
    this.tenantEncryption,
  });

  /// Where the keys are read and written.
  final TomSqlDatasourceRepository<TomTenantSigningKey, int> repository;

  /// The platform's compromised-key list.
  final TomCompromisedKeys compromised;

  /// How long a retired key still verifies.
  final Duration retiredVerificationWindow;

  /// The tenants' own key-encryption keys, or `null`: the private halves are
  /// wrapped by the installation's keyring alone.
  final TomTenantKeyEncryption? tenantEncryption;

  /// Makes the key in [pem] the tenant's active key for [purpose]; the active
  /// one before it is retired. Answers the new key.
  Future<TomTenantKeyInfo> setTenantKey(
    String pem, {
    TomJwtAlgorithm algorithm = TomJwtAlgorithm.rs256,
    TomTenantKeyPurpose purpose = TomTenantKeyPurpose.tokenSigning,
  }) => _activate(TomTenantKeyMaterial.fromPem(pem, algorithm), purpose);

  /// Generates a key of [algorithm] (RS256 unless chosen) for [purpose]:
  /// published ahead as the `next` key, or made the active one with
  /// [activate]. A `next` key generated before is dropped.
  Future<TomTenantKeyInfo> generateTenantKey({
    TomJwtAlgorithm algorithm = TomJwtAlgorithm.rs256,
    TomTenantKeyPurpose purpose = TomTenantKeyPurpose.tokenSigning,
    bool activate = false,
  }) {
    final material = TomTenantKeyMaterial.generate(algorithm);
    if (activate) return _activate(material, purpose);
    return TomTransactionManager.runInTransaction((_) async {
      for (final old in await _rows(purpose, TomTenantKeyState.next)) {
        await repository.deleteByQuerySentence('DELETE BY id = :id', {
          'id': old.id,
        });
      }
      return TomTenantKeyInfo._of(
        await _store(material, purpose, TomTenantKeyState.next),
      );
    });
  }

  /// Rotates the tenant's key for [purpose]: the `next` key becomes active,
  /// or — with none, or with [algorithm] asking for another one — a new key
  /// of [algorithm] (the active key's, else RS256) does; the active key
  /// before it is retired and verifies for [retiredVerificationWindow].
  Future<TomTenantKeyInfo> rotateTenantKey({
    TomTenantKeyPurpose purpose = TomTenantKeyPurpose.tokenSigning,
    TomJwtAlgorithm? algorithm,
  }) async {
    final next = (await _rows(purpose, TomTenantKeyState.next)).firstOrNull;
    if (next != null &&
        (algorithm == null || algorithm.jwtName == next.algorithm) &&
        !await compromised.isCompromised(next.keyId)) {
      return TomTransactionManager.runInTransaction((_) async {
        await _retireActive(purpose);
        next
          ..state = TomTenantKeyState.active.name
          ..notBefore = tomNow();
        await repository.save(next);
        return TomTenantKeyInfo._of(next);
      });
    }
    final active = (await _rows(purpose, TomTenantKeyState.active)).firstOrNull;
    final chosen =
        algorithm ??
        (active == null
            ? TomJwtAlgorithm.rs256
            : TomJwtAlgorithm.parse(active.algorithm));
    return _activate(TomTenantKeyMaterial.generate(chosen), purpose);
  }

  /// The state of the tenant's keys for [purpose]: the active, next and
  /// retired keys and which of them the platform lists as compromised.
  Future<TomTenantKeyCheck> checkTenantKey({
    TomTenantKeyPurpose purpose = TomTenantKeyPurpose.tokenSigning,
  }) async {
    final rows = await _rows(purpose);
    final listed = await compromised.all();
    TomTenantKeyInfo? first(TomTenantKeyState state) => [
      for (final row in rows)
        if (row.state == state.name) TomTenantKeyInfo._of(row),
    ].firstOrNull;
    return TomTenantKeyCheck(
      purpose: purpose,
      active: first(TomTenantKeyState.active),
      next: first(TomTenantKeyState.next),
      retired: [
        for (final row in rows)
          if (row.state == TomTenantKeyState.retired.name)
            TomTenantKeyInfo._of(row),
      ],
      compromised: [
        for (final row in rows)
          if (listed.contains(row.keyId)) row.keyId,
      ],
    );
  }

  /// The key the tenant signs with for [purpose]. Throws
  /// `tenant_keys.no_active_key` when there is none and
  /// `tenant_keys.compromised` when the platform lists it.
  Future<TomJwtSigningKey> signingKey({
    TomTenantKeyPurpose purpose = TomTenantKeyPurpose.tokenSigning,
  }) async {
    final row = (await _rows(purpose, TomTenantKeyState.active)).firstOrNull;
    if (row == null) {
      throw TomTenantKeyException.noActiveKey(purpose);
    }
    await _refuseCompromised(row.keyId);
    return (await _material(row)).toSigningKey();
  }

  /// The tenant's key [keyId], to verify with. Throws
  /// `tenant_keys.unknown_key` for a key the tenant does not hold or a
  /// retired one past its window, and `tenant_keys.compromised` for a listed
  /// one.
  Future<TomJwtKey> verificationKey(String keyId) async {
    final rows = await repository.findByQuerySentence(
      'FIND BY key_id = :keyId',
      {'keyId': keyId},
    );
    final row = rows.where(_verifies).firstOrNull;
    if (row == null) {
      throw TomTenantKeyException(
        'tenant_keys.unknown_key',
        'The tenant holds no key "$keyId" that verifies.',
        parameters: {'keyId': keyId},
      );
    }
    await _refuseCompromised(keyId);
    return _publicOf(row);
  }

  /// The keys that verify the tenant's [purpose]: the active and next keys
  /// and the retired ones within their window, none the platform lists as
  /// compromised — what the tenant's JWKS publishes.
  Future<List<TomJwtKey>> verificationKeys({
    TomTenantKeyPurpose purpose = TomTenantKeyPurpose.tokenSigning,
  }) async {
    final listed = await compromised.all();
    return [
      for (final row in await _rows(purpose))
        if (_verifies(row) && !listed.contains(row.keyId)) _publicOf(row),
    ];
  }

  /// Every key of [purpose] that still verifies — the next and active keys
  /// and the retired ones within their window — with its private half, none
  /// the platform lists as compromised. What a roll-over publishes and what
  /// decrypts under either key.
  Future<List<(TomTenantKeyInfo, TomJwtSigningKey)>> keyPairs({
    TomTenantKeyPurpose purpose = TomTenantKeyPurpose.tokenSigning,
  }) async {
    final listed = await compromised.all();
    return [
      for (final row in await _rows(purpose))
        if (_verifies(row) && !listed.contains(row.keyId))
          (TomTenantKeyInfo._of(row), (await _material(row)).toSigningKey()),
    ];
  }

  /// Ends the window of every retired key of [purpose] now: they verify no
  /// more and are published no more — the end of a roll-over's overlap.
  /// Answers the ids withdrawn.
  Future<List<String>> withdrawRetiredKeys({
    TomTenantKeyPurpose purpose = TomTenantKeyPurpose.tokenSigning,
  }) => TomTransactionManager.runInTransaction((_) async {
    final now = tomNow();
    final withdrawn = <String>[];
    for (final row in await _rows(purpose, TomTenantKeyState.retired)) {
      if (!_verifies(row)) continue;
      row.notAfter = now;
      await repository.save(row);
      withdrawn.add(row.keyId);
    }
    return withdrawn;
  });

  bool _verifies(TomTenantSigningKey row) =>
      row.state != TomTenantKeyState.retired.name ||
      (row.notAfter != null && row.notAfter!.isAfter(tomNow()));

  // The stored public JWK: verifying and publishing never open the private
  // half, so they need neither the field keyring's nor the tenant's key.
  TomJwtKey _publicOf(TomTenantSigningKey row) => TomJwtKey.publicJwk(
    (jsonDecode(row.publicJwk) as Map).cast<String, Object?>(),
    TomJwtAlgorithm.parse(row.algorithm),
  );

  /// The private material of [row], opened with the tenant's own
  /// key-encryption key when it is sealed under it.
  Future<TomTenantKeyMaterial> _material(TomTenantSigningKey row) async {
    final stored = row.privateKeyJson;
    if (!TomTenantKeyEncryption.isSealed(stored)) {
      return TomTenantKeyMaterial.fromJson(stored);
    }
    final encryption = tenantEncryption;
    if (encryption == null) {
      throw TomTenantKekException(
        'tenant_kek.not_enabled',
        'The tenant key ${row.keyId} is sealed under a tenant key-encryption '
            'key and no TomTenantKeyEncryption is configured.',
        parameters: {'keyId': row.keyId},
      );
    }
    return TomTenantKeyMaterial.fromJson(
      await encryption.open(_tenant, row.keyId, stored),
    );
  }

  /// [material] as stored: sealed under the tenant's own key-encryption key
  /// when it holds one.
  Future<String> _sealed(TomTenantKeyMaterial material, String keyId) async {
    final encryption = tenantEncryption;
    final json = material.toJson();
    if (encryption == null || !await encryption.isEnabled(_tenant)) {
      return json;
    }
    return encryption.seal(_tenant, keyId, json);
  }

  String get _tenant => TomTenantContext.currentId ?? 'default';

  /// Wraps the tenant's keys a second time by its own key-encryption key
  /// [reference] ("bring your own key"): the reference is recorded, a data
  /// key of the tenant's is wrapped by the key — proving the installation
  /// reaches it — and every private key of the tenant is sealed under it, in
  /// one transaction. From then on the keys are used only while the tenant's
  /// key unwraps.
  ///
  /// [credential] is the credential of an HSM key kind that takes one
  /// (`TomTenantKeyEncryption.enable`).
  Future<void> useTenantKeyEncryption(
    TomTenantKekReference reference, {
    TomProtectedValue? credential,
    String? setBy,
  }) async {
    final encryption = _requireEncryption();
    await TomTransactionManager.runInTransaction((_) async {
      final plain = [
        for (final row in await _allRows()) (row, await _material(row)),
      ];
      await encryption.enable(
        _tenant,
        reference,
        credential: credential,
        setBy: setBy,
      );
      for (final (row, material) in plain) {
        row.privateKeyJson = await encryption.seal(
          _tenant,
          row.keyId,
          material.toJson(),
        );
        await repository.save(row);
      }
    });
  }

  /// Lets the emergency temporary key stand in while the tenant's own key
  /// cannot be used (`TomTenantKeyEncryption.setTemporaryKey`): [key], or one
  /// generated. The keys sealed under the own key can no longer be read, so
  /// every purpose whose active key does not open gets a new active key of
  /// the same algorithm, sealed under the temporary key and published at
  /// once; the unreadable keys of that purpose are withdrawn (no overlap: they
  /// can sign nothing). Set again while one stands in, the new key replaces
  /// the old and the keys stay. The caller ends the tenant's sessions and
  /// tells its partners of the new keys.
  Future<TomTenantEmergencyKey> useTemporaryKey({
    TomProtectedValue? key,
    String? setBy,
  }) async {
    final encryption = _requireEncryption();
    final fingerprint = await encryption.setTemporaryKey(
      _tenant,
      key: key,
      setBy: setBy,
    );
    final replaced = await TomTransactionManager.runInTransaction((_) async {
      final fresh = <TomTenantKeyInfo>[];
      for (final purpose in TomTenantKeyPurpose.values) {
        final unreadable = [
          for (final row in await _rows(purpose))
            if (!await _opens(row)) row,
        ];
        final active = unreadable.where(
          (row) => row.state == TomTenantKeyState.active.name,
        );
        final algorithm = active.isEmpty
            ? null
            : TomJwtAlgorithm.parse(active.first.algorithm);
        final now = tomNow();
        for (final row in unreadable) {
          if (row.state == TomTenantKeyState.next.name) {
            await repository.deleteByQuerySentence('DELETE BY id = :id', {
              'id': row.id,
            });
            continue;
          }
          row
            ..state = TomTenantKeyState.retired.name
            ..notAfter = now;
          await repository.save(row);
        }
        if (algorithm != null) {
          fresh.add(
            TomTenantKeyInfo._of(
              await _store(
                TomTenantKeyMaterial.generate(algorithm),
                purpose,
                TomTenantKeyState.active,
              ),
            ),
          );
        }
      }
      return fresh;
    });
    return TomTenantEmergencyKey(fingerprint: fingerprint, newKeys: replaced);
  }

  Future<bool> _opens(TomTenantSigningKey row) async {
    try {
      await _material(row);
      return true;
    } on TomTenantKekException {
      return false;
    }
  }

  /// Ends the tenant's own key-encryption key: every private key is opened
  /// (which needs the key once more) and stored wrapped by the installation
  /// alone, and the reference is removed.
  Future<void> stopTenantKeyEncryption() async {
    final encryption = _requireEncryption();
    await TomTransactionManager.runInTransaction((_) async {
      for (final row in await _allRows()) {
        row.privateKeyJson = (await _material(row)).toJson();
        await repository.save(row);
      }
      await encryption.disable(_tenant);
    });
  }

  TomTenantKeyEncryption _requireEncryption() {
    final encryption = tenantEncryption;
    if (encryption == null) {
      throw TomTenantKekException(
        'tenant_kek.not_enabled',
        'No TomTenantKeyEncryption is configured for the tenant keys.',
      );
    }
    return encryption;
  }

  Future<List<TomTenantSigningKey>> _allRows() async => [
    ...await repository.findAll(),
  ];

  Future<void> _refuseCompromised(String keyId) async {
    if (!await compromised.isCompromised(keyId)) return;
    throw TomTenantKeyException.compromised(keyId);
  }

  Future<List<TomTenantSigningKey>> _rows(
    TomTenantKeyPurpose purpose, [
    TomTenantKeyState? state,
  ]) async => [
    ...await (state == null
        ? repository.findByQuerySentence('FIND BY purpose = :purpose', {
            'purpose': purpose.wireName,
          })
        : repository.findByQuerySentence(
            'FIND BY purpose = :purpose AND state = :state',
            {'purpose': purpose.wireName, 'state': state.name},
          )),
  ];

  Future<TomTenantKeyInfo> _activate(
    TomTenantKeyMaterial material,
    TomTenantKeyPurpose purpose,
  ) => TomTransactionManager.runInTransaction((_) async {
    await _retireActive(purpose);
    return TomTenantKeyInfo._of(
      await _store(material, purpose, TomTenantKeyState.active),
    );
  });

  Future<void> _retireActive(TomTenantKeyPurpose purpose) async {
    for (final row in await _rows(purpose, TomTenantKeyState.active)) {
      row
        ..state = TomTenantKeyState.retired.name
        ..notAfter = tomNow().add(retiredVerificationWindow);
      await repository.save(row);
    }
  }

  Future<TomTenantSigningKey> _store(
    TomTenantKeyMaterial material,
    TomTenantKeyPurpose purpose,
    TomTenantKeyState state,
  ) async {
    final public = material.toSigningKey().publicKey;
    final now = tomNow();
    final stored = await _sealed(material, public.keyId!);
    final row = TomTenantSigningKey(
      keyId: public.keyId!,
      purpose: purpose.wireName,
      algorithm: material.algorithm.jwtName,
      state: state.name,
      notBefore: state == TomTenantKeyState.active ? now : null,
      createdAt: now,
      publicJwk: jsonEncode(public.jwk),
      privateKeyJson: stored,
    );
    await repository.save(row);
    return row;
  }
}
