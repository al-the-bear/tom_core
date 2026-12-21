/// The public keys applications register for their authorization tokens to be
/// encrypted to (JWE).
library;

import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart' as pc;
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../datasources/datasource_initialization.dart';
import '../datasources/framework_table.dart';
import '../datasources/sql_instant.dart';
import '../object_persistence/persistence_annotations.dart';
import '../transactions/transaction_manager.dart';
import 'jwe.dart';

/// The default name of the application-key table.
const String defaultApplicationEncryptionKeyTable =
    'tom_application_encryption_key';

/// The application-key [table], declared once: a system table, one row per
/// application.
TomFrameworkTable applicationEncryptionKeyTable(String table) =>
    TomFrameworkTable(
      name: table,
      origin: 'applicationEncryptionKeyTable',
      kind: TomTableKind.system,
      columns: const [
        TomFrameworkColumn('application', 'VARCHAR(255)'),
        TomFrameworkColumn('key_id', 'VARCHAR(64)'),
        TomFrameworkColumn('public_jwk', 'TEXT'),
        TomFrameworkColumn('registered_at', 'DATETIME(6)'),
      ],
      primaryKey: const ['application'],
    );

/// The DDL for the application-key [table].
String applicationEncryptionKeyTableDdl(String table) =>
    applicationEncryptionKeyTable(table).createTableDdl;

/// An application's registered encryption key.
class TomApplicationEncryptionKey {
  /// [application]'s key [publicJwk].
  TomApplicationEncryptionKey(this.application, Map<String, Object?> publicJwk)
    : publicJwk = Map.unmodifiable(publicJwk),
      publicKey = TomJwe.publicKeyOfJwk(publicJwk),
      keyId = thumbprintOf(publicJwk);

  /// The application, as a login names it.
  final String application;

  /// The public key as a JWK (`kty: RSA`, `n`, `e`).
  final Map<String, Object?> publicJwk;

  /// The key, ready to encrypt to.
  final pc.RSAPublicKey publicKey;

  /// Its id, the RFC 7638 thumbprint of [publicJwk]; the JWE's `kid`.
  final String keyId;

  /// [token] encrypted to this key, as a JWE whose `cty` is `JWT`.
  String encryptToken(String token) =>
      TomJwe.encrypt(token, publicKey, keyId: keyId, contentType: 'JWT');

  /// The RFC 7638 thumbprint of an RSA [jwk].
  static String thumbprintOf(Map<String, Object?> jwk) => base64Url
      .encode(
        crypto.sha256
            .convert(
              utf8.encode('{"e":"${jwk['e']}","kty":"RSA","n":"${jwk['n']}"}'),
            )
            .bytes,
      )
      .replaceAll('=', '');
}

/// Where the applications' encryption keys are kept.
///
/// An application with a key has its authorization token encrypted to it when
/// it is minted (`TomAuthenticationServer`); an application without one is
/// issued the signed token as it is.
abstract interface class TomApplicationEncryptionKeys {
  static TomApplicationEncryptionKeys? _installed;

  /// The installed store, or `null`: no token is encrypted.
  static TomApplicationEncryptionKeys? get current => _installed;

  /// Installs [keys] as [current].
  static void install(TomApplicationEncryptionKeys keys) => _installed = keys;

  /// Forgets the installed store. Test support.
  static void reset() => _installed = null;

  /// Registers [publicJwk] as [application]'s key, replacing one it had.
  /// Throws `jwe.unsupported_key` for a key that is no RSA key of at least
  /// 2048 bits.
  Future<TomApplicationEncryptionKey> register(
    String application,
    Map<String, Object?> publicJwk,
  );

  /// [application]'s key, or `null`.
  Future<TomApplicationEncryptionKey?> keyFor(String application);

  /// Removes [application]'s key; its tokens are no longer encrypted.
  Future<void> remove(String application);
}

/// [TomApplicationEncryptionKeys] in memory, for one process and tests.
class TomMemoryApplicationEncryptionKeys
    implements TomApplicationEncryptionKeys {
  final Map<String, TomApplicationEncryptionKey> _keys = {};

  @override
  Future<TomApplicationEncryptionKey> register(
    String application,
    Map<String, Object?> publicJwk,
  ) async =>
      _keys[application] = TomApplicationEncryptionKey(application, publicJwk);

  @override
  Future<TomApplicationEncryptionKey?> keyFor(String application) async =>
      _keys[application];

  @override
  Future<void> remove(String application) async => _keys.remove(application);
}

/// [TomApplicationEncryptionKeys] over [table] of a system data source every
/// node reads; read at every use, never cached.
class TomSqlApplicationEncryptionKeys implements TomApplicationEncryptionKeys {
  /// The keys in [table] of [datasource] (its system data source), created
  /// on first use unless [createSchema] is false.
  TomSqlApplicationEncryptionKeys(
    TomDataSource datasource, {
    this.table = defaultApplicationEncryptionKeyTable,
    this.createSchema = true,
  }) : datasource = TomFrameworkTable.systemOf(datasource);

  /// The data source the keys live in.
  final TomDataSource datasource;

  /// The table.
  final String table;

  /// Whether to create the table on first use.
  final bool createSchema;

  late final TomFrameworkTable _rows = applicationEncryptionKeyTable(table);
  final TomSchemaProvisioning _schema = TomSchemaProvisioning();

  /// Creates the table if it does not exist, never inside the caller's
  /// transaction. Idempotent.
  Future<void> ensureSchema() => _schema.ensure(
    () => TomTransactionManager.runInTransactionScope(() async {
      if (createSchema) await _rows.create(datasource);
    }),
  );

  @override
  Future<TomApplicationEncryptionKey> register(
    String application,
    Map<String, Object?> publicJwk,
  ) async {
    final key = TomApplicationEncryptionKey(application, publicJwk);
    await ensureSchema();
    await TomTransactionManager.runInTransaction((_) async {
      await datasource.executeCommand(
        'DELETE FROM $table WHERE application = :application',
        {'application': application},
      );
      await datasource.executeCommand(
        _rows.insertRow(datasource.sqlDialect, const {
          'application': ':application',
          'key_id': ':keyId',
          'public_jwk': ':jwk',
          'registered_at': ':at',
        }),
        {
          'application': application,
          'keyId': key.keyId,
          'jwk': jsonEncode(key.publicJwk),
          'at': sqlInstant(tomNow()),
        },
      );
    });
    return key;
  }

  @override
  Future<TomApplicationEncryptionKey?> keyFor(String application) async {
    await ensureSchema();
    final rows = await datasource.executeQuery<TomApplicationEncryptionKeyRow>(
      'SELECT ${_rows.columnList} FROM $table '
      'WHERE application = :application',
      {'application': application},
    );
    if (rows.isEmpty) return null;
    return TomApplicationEncryptionKey(
      application,
      (jsonDecode(rows.first.publicJwk) as Map).cast<String, Object?>(),
    );
  }

  @override
  Future<void> remove(String application) async {
    await ensureSchema();
    await datasource.executeCommand(
      'DELETE FROM $table WHERE application = :application',
      {'application': application},
    );
  }
}

/// One row of the application-key table, as the SQL store reads it.
@tomReflector
@TomDbTable(
  datasource: "irrelevant",
  table: "irrelevant",
  primaryKeyFields: ["irrelevant"],
)
class TomApplicationEncryptionKeyRow {
  /// The application.
  @TomDbColumn(columnName: "application")
  String application = "";

  /// The key's thumbprint.
  @TomDbColumn(columnName: "key_id")
  String keyId = "";

  /// The public key as a JWK, JSON.
  @TomDbColumn(columnName: "public_jwk")
  String publicJwk = "";

  /// When it was registered, as the stored `DATETIME(6)` text.
  @TomDbColumn(columnName: "registered_at")
  String registeredAt = "";
}
